"""跨来源汇总（对应 Mac 版 PastSessions / Projects / Digest / UsageReport）：
问每个在线来源的 watcher，合并结果；每条带上 key（来源#会话 id）和是否还在运行。
"""

import json
import os
import re
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta

from . import config


def number(value):
    try:
        return float(value)
    except (TypeError, ValueError):
        return 0.0


def _live_sources(store):
    with store.lock:
        return [s for s in store.sources.values() if s.live]


def _offline_errors(store):
    with store.lock:
        return ["%s：%s" % (s.name, s.short_label()) for s in store.sources.values() if not s.live]


def _ask_all(sources, request, timeout):
    """并行问各来源，返回 [(来源, 应答 or None, 错误 or None)]"""
    def one(source):
        try:
            return source, source.request(request(source) if callable(request) else request, timeout=timeout), None
        except Exception as exc:  # noqa: BLE001
            return source, None, "%s：%s" % (source.name, exc)
    if not sources:
        return []
    with ThreadPoolExecutor(max_workers=max(1, len(sources))) as pool:
        return list(pool.map(one, sources))


def _gather(store, request, field, timeout, only=None):
    items, errors, truncated = [], [], False
    sources = [s for s in _live_sources(store) if only is None or s.id == only]
    hidden = [] if request.get("cwd") else hidden_list(store)
    for source, response, error in _ask_all(sources, request, timeout):
        if error:
            errors.append(error)
            continue
        truncated = truncated or bool(response.get("truncated"))
        for item in response.get(field) or []:
            if hidden_covers(hidden, source.id, item.get("cwd") or ""):
                continue   # 隐藏的项目的历史会话、搜索结果也不列（点名要某个目录的除外）
            key = "%s#%s" % (source.id, item.get("sessionId", ""))
            item.update({"key": key, "sourceId": source.id, "sourceName": source.name, "sourceKind": source.kind})
            record = store.record(key)
            item["live"] = record is not None
            if record:
                item["activity"] = record.activity
            items.append(item)
    return items, errors, truncated


def past_sessions(store, source_id=None, cwd=None, project=None):
    """project（项目名 = 目录最后一级）给定时列各机器上这个项目的会话，多取一些（历史会话按项目筛时补全）"""
    request = {"cmd": "sessions_list", "limit": 120}
    if cwd:
        request.update({"cwd": cwd, "limit": 40})
    if project:
        request.update({"project": project, "limit": 300})
    items, errors, _ = _gather(store, request, "sessions", 40, only=source_id)
    items.sort(key=lambda i: -number(i.get("lastActive")))
    return {"ok": True, "sessions": items, "errors": errors}


def search(store, query):
    items, errors, truncated = _gather(store, {"cmd": "search", "q": query}, "results", 40)

    def newest(item):
        hits = [number(h.get("ts")) for h in item.get("hits") or []]
        return max(hits) if hits else number(item.get("lastActive"))
    items.sort(key=lambda i: -newest(i))
    return {"ok": True, "query": query, "results": items, "errors": errors, "truncated": truncated}


# 各台机器上次回的项目（键：(来源 id, 简版 / 详细版)）。项目不常变，新任务、项目页每次打开都去问每台机器、等最慢的那台太慢（11-20）：
# 有缓存先用缓存马上回，超过 PROJECTS_FRESH 秒的顺手在后台再问一次换掉；没缓存或超过一天的才当场等（同 Mac 版 Projects.collect）
PROJECTS_FRESH = 60
PROJECTS_MAX_AGE = 24 * 3600
_PROJECTS_CACHE = {}
_PROJECTS_REFRESHING = set()
_PROJECTS_LOCK = threading.Lock()
_PROJECTS_SEEDED = [False]


def _projects_file():
    return config.path("projects-cache.json")


def _seed_projects():
    """重启后内存里的缓存是空的，头一次要当场等每台电脑回话（刚启动时它们还忙着算用量、战绩，要等几十秒）：
    拿上次存盘的垫上，记成「该刷新了」——马上能用，同时后台问新的（同 Mac 版 Projects.seed，11-29 反馈：每次打开加载好久）。拿着锁调"""
    if _PROJECTS_SEEDED[0]:
        return
    _PROJECTS_SEEDED[0] = True
    saved = config.read_json(_projects_file(), {})
    at = time.time() - PROJECTS_FRESH - 1
    for source_id, listing in (saved.items() if isinstance(saved, dict) else ()):
        if isinstance(listing, list):
            _PROJECTS_CACHE.setdefault((source_id, "detail"), (at, listing))
            _PROJECTS_CACHE.setdefault((source_id, "brief"), (at, listing))


def _save_projects():
    """各台电脑最近一次的项目总览存盘（重启后垫底用）"""
    with _PROJECTS_LOCK:
        saved = {key[0]: hit[1] for key, hit in _PROJECTS_CACHE.items() if key[1] == "detail"}
    try:
        config.write_private(_projects_file(), json.dumps(saved, ensure_ascii=False))
    except (OSError, TypeError, ValueError):
        pass


def projects_refreshing(detail):
    kind = "detail" if detail else "brief"
    with _PROJECTS_LOCK:
        return any(key[1] == kind for key in _PROJECTS_REFRESHING)


def _field(reply, field):
    """要记下的那部分：field 为 "*" 时整个回复"""
    if field == "*":
        return dict(reply or {})
    return reply.get(field) or []


def cached_request(cache_key, source, payload, field, timeout, fresh=False):
    """问某台机器、记下结果里的 field；有新鲜的缓存直接用，旧一点的先用着、后台再问一次。当场问失败照常抛错"""
    now = time.time()
    with _PROJECTS_LOCK:
        _seed_projects()
        hit = None if fresh else _PROJECTS_CACHE.get(cache_key)
        if hit and now - hit[0] < PROJECTS_MAX_AGE:
            stale = now - hit[0] > PROJECTS_FRESH and cache_key not in _PROJECTS_REFRESHING
            if stale:
                _PROJECTS_REFRESHING.add(cache_key)
        else:
            hit = None
    if hit:
        if stale:
            def refresh():
                try:
                    reply = source.request(payload, timeout=timeout)
                    with _PROJECTS_LOCK:
                        _PROJECTS_CACHE[cache_key] = (time.time(), _field(reply, field))
                    if cache_key[1] == "detail":
                        _save_projects()
                except Exception:  # noqa: BLE001
                    pass
                finally:
                    with _PROJECTS_LOCK:
                        _PROJECTS_REFRESHING.discard(cache_key)
            threading.Thread(target=refresh, daemon=True, name="projects-refresh").start()
        return hit[1]
    reply = source.request(payload, timeout=timeout)
    value = _field(reply, field)
    with _PROJECTS_LOCK:
        _PROJECTS_CACHE[cache_key] = (time.time(), value)
    if cache_key[1] == "detail":
        _save_projects()
    return value


_WT_SIBLING = re.compile(r"^(.*[\\/])([^\\/]+)-worktrees[\\/][^\\/]+(?=$|[\\/])")
_WT_CLAUDE = re.compile(r"^(.+?)[\\/]\.claude[\\/]worktrees[\\/][^\\/]+(?=$|[\\/])")


def project_root(cwd):
    """会话目录在 worktree 里时归到原项目（同 watcher 的 project_root）：<父>/<仓库>-worktrees/<名>[/子] → <父>/<仓库>[/子]；
    <仓库>/.claude/worktrees/<名>[/子] → <仓库>[/子]"""
    if not isinstance(cwd, str) or not cwd:
        return cwd
    m = _WT_SIBLING.match(cwd)
    if m:
        return m.group(1) + m.group(2) + cwd[m.end():]
    m = _WT_CLAUDE.match(cwd)
    if m:
        return m.group(1) + cwd[m.end():]
    return cwd


def hidden_covers(entries, source_id, cwd):
    """这个目录是不是落在隐藏的项目里（项目本身、子目录、worktree）。entries：配置里的 hiddenProjects（「来源 id\n项目目录」）"""
    if not entries or not cwd:
        return False
    root = project_root(cwd)
    for entry in entries:
        sid, _, path = str(entry).partition("\n")
        if sid == source_id and path and (root == path or root.startswith(path + "/") or root.startswith(path + "\\")):
            return True
    return False


def hidden_roots(entries, source_id):
    """这台来源上隐藏了的项目目录（发给 watcher 让它统计用量时跳过）"""
    out = []
    for entry in entries or []:
        sid, _, path = str(entry).partition("\n")
        if sid == source_id and path:
            out.append(path)
    return out


def reset_caches():
    """隐藏 / 取消隐藏项目后：动态、用量重新汇总"""
    with _digest_lock:
        _digest_cache.clear()
    _usage_cache.clear()


def hidden_list(store):
    """配置里隐藏的项目（「来源 id\n项目目录」）"""
    cfg = getattr(store, "cfg", None)
    return list((getattr(cfg, "mobile", None) or {}).get("hiddenProjects") or [])


def hidden_payload(store):
    """项目列表「已隐藏」一节：隐藏的项目（名字、哪台电脑）"""
    out = []
    for entry in hidden_list(store):
        sid, _, path = str(entry).partition("\n")
        if not path:
            continue
        source = store.sources.get(sid)
        out.append({"sourceId": sid, "sourceName": source.name if source else sid, "kind": source.kind if source else "",
                    "cwd": path, "name": re.split(r"[\\/]", path.rstrip("/\\"))[-1] or path, "hidden": True})
    return out


def projects(store, detail=False, fresh=False):
    """fresh：不用缓存，每台机器都当场问（日报要最新的 git 状态）"""
    items, order, errors = {}, [], []

    def upsert(source, cwd):
        cwd = project_root(cwd)   # worktree 归到原项目
        key = "%s\n%s" % (source.id, cwd)
        if key not in items:
            items[key] = {"sourceId": source.id, "sourceName": source.name, "kind": source.kind, "cwd": cwd,
                          "name": os.path.basename(cwd.rstrip("/\\")) or cwd, "exists": True, "lastActive": 0,
                          "live": 0, "open": False}
            order.append(key)
        return items[key]

    start = config.start_of_day_ms()
    sources = _live_sources(store)
    with store.lock:
        records = list(store.records)
    requests = {}
    for source in sources:
        if detail:
            live_cwds = sorted({r.snap.get("cwd") for r in records if r.source_id == source.id and r.snap.get("cwd")})
            requests[source.id] = {"cmd": "project_overview", "limit": 40, "since": start, "extra": live_cwds}
        else:
            requests[source.id] = {"cmd": "projects"}

    def one(source):
        try:
            listing = cached_request((source.id, "detail" if detail else "brief"), source, requests[source.id],
                                        "projects", 30, fresh)
            return source, {"projects": listing}, None
        except Exception as exc:  # noqa: BLE001
            return source, None, "%s：%s" % (source.name, exc)
    results = []
    if sources:
        with ThreadPoolExecutor(max_workers=len(sources)) as pool:
            results = list(pool.map(one, sources))
    for source, response, error in results:
        if error:
            errors.append(error)
            continue
        for project in response.get("projects") or []:
            cwd = project.get("cwd")
            if not cwd:
                continue
            item = upsert(source, cwd)
            if number(project.get("lastActive")) > number(item["lastActive"]):
                item["lastActive"] = project.get("lastActive")
            item["exists"] = project.get("exists", True)
            if project.get("title"):
                item["title"] = project["title"]
            for field in ("sessionId", "sessions", "today", "git"):
                if project.get(field) is not None:
                    item[field] = project[field]
    by_id = {s.id: s for s in sources}
    for record in records:
        source = by_id.get(record.source_id)
        cwd = record.snap.get("cwd")
        if not source or not cwd:
            continue
        item = upsert(source, cwd)
        item["live"] = item.get("live", 0) + 1
        if record.activity == "waiting":
            item["waiting"] = item.get("waiting", 0) + 1
        if record.activity == "busy":
            item["busy"] = item.get("busy", 0) + 1
        updated = record.snap.get("transcriptUpdatedAt") or record.snap.get("updatedAt") or 0
        if updated > number(item["lastActive"]):
            item["lastActive"] = updated
        item.setdefault("title", record.snap.get("title") or record.snap.get("name"))
    # 隐藏的项目不放进列表，另给一份 hiddenProjects 让项目页能取消隐藏
    hidden = hidden_list(store)
    listing = [items[k] for k in order if not hidden_covers(hidden, items[k]["sourceId"], items[k]["cwd"])]
    listing.sort(key=lambda x: (-((2 if x.get("live") else 0) + (1 if x.get("open") else 0)), -number(x.get("lastActive"))))
    # answered：这次给出了项目的电脑（没连上、超时的不在里面，客户端据此留着它们上次的项目）；
    # refreshing：用的是缓存、后台还在问新的（客户端过几秒再读一次）
    return {"ok": True, "projects": listing, "hiddenProjects": hidden_payload(store), "errors": errors,
            "answered": [source.id for source, _, error in results if not error],
            "refreshing": projects_refreshing(detail)}


_digest_cache = {}
_digest_lock = threading.Lock()


def digest(store, since, until=None, fresh=False):
    cache_key = "%s-%s" % (since, until or 0)
    with _digest_lock:
        hit = _digest_cache.get(cache_key)
        if not fresh and hit and time.time() - hit[0] < 30:
            return hit[1]
    errors = _offline_errors(store)
    complete = not errors
    request = {"cmd": "digest", "since": since}
    if until:
        request["until"] = until
    sessions = []
    hidden = hidden_list(store)
    for source, response, error in _ask_all(_live_sources(store), request, 60):
        if error:
            errors.append(error)
            continue
        for item in response.get("sessions") or []:
            if hidden_covers(hidden, source.id, item.get("cwd") or ""):   # 隐藏的项目不进动态
                continue
            item["sourceId"], item["sourceName"] = source.id, source.name
            key = "%s#%s" % (source.id, item.get("sessionId", ""))
            record = store.record(key)
            if record:
                item["key"], item["activity"] = key, record.activity
            sessions.append(item)
    sessions.sort(key=lambda i: -number(i.get("lastAt")))
    payload = {"ok": True, "since": since, "until": until or 0, "generatedAt": int(time.time() * 1000),
               "sessions": sessions, "totals": digest_totals(sessions), "errors": errors}
    if complete and not errors:
        with _digest_lock:
            _digest_cache[cache_key] = (time.time(), payload)
    return payload


def digest_totals(sessions):
    def total(key):
        return int(sum(number(s.get(key)) for s in sessions))

    def tests(key):
        return int(sum(number((s.get("tests") or {}).get(key)) for s in sessions))
    return {"sessions": len(sessions), "projects": len({s.get("cwd") for s in sessions if s.get("cwd")}),
            "prompts": total("prompts"), "replies": total("replies"), "requests": total("requests"),
            "outputTokens": total("outputTokens"), "files": total("fileCount"), "images": total("images"),
            "testRuns": tests("runs"), "testPassed": tests("passed"), "testFailed": tests("failed")}


USAGE_FIELDS = ("input", "output", "cacheRead", "cacheWrite", "requests", "cost", "estimated")
_usage_cache = {}


def _blank(extra=None):
    item = dict(extra or {})
    for field in USAGE_FIELDS:
        item[field] = 0.0
    return item


def _add(base, other):
    out = dict(base)
    for field in USAGE_FIELDS:
        out[field] = number(base.get(field)) + number(other.get(field))
    return out


def usage(store, days, fresh=False):
    days = max(1, min(int(days or 7), 90))
    hit = _usage_cache.get(days)
    if not fresh and hit and time.time() - hit[0] < 60:
        return hit[1]
    since = config.start_of_day_ms() - (days - 1) * 86_400_000
    tz = int(-time.altzone / 60) if time.localtime().tm_isdst else int(-time.timezone / 60)
    by_day, by_model, by_project, by_agent, by_source, unpriced = {}, {}, {}, {}, [], set()
    totals = _blank()
    errors = _offline_errors(store)
    complete = not errors
    hidden = hidden_list(store)

    def ask(source):
        # skip：这台电脑上隐藏了的项目，watcher 统计时整个跳过；老版本 watcher 不认，下面至少去掉按项目那一栏里的
        return {"cmd": "usage_report", "since": since, "tz": tz, "skip": hidden_roots(hidden, source.id)}
    for source, r, error in _ask_all(_live_sources(store), ask, 90):
        if error:
            errors.append(error)
            continue
        for day in r.get("days") or []:
            key = day.get("day", "")
            by_day[key] = _add(by_day.get(key) or _blank({"day": key}), day)
        for model in r.get("models") or []:
            key = model.get("model") or "unknown"
            by_model[key] = _add(by_model.get(key) or _blank({"model": key}), model)
        for project in r.get("projects") or []:
            cwd = project.get("cwd", "")
            if hidden_covers(hidden, source.id, cwd):
                continue
            key = "%s\n%s" % (source.id, cwd)
            by_project[key] = _add(by_project.get(key) or _blank({"cwd": cwd, "name": os.path.basename(cwd.rstrip("/\\")),
                                                                  "sourceName": source.name, "sourceId": source.id}), project)
        source_totals = r.get("totals") or {}
        # 按 agent：旧版 watcher 没有这一项，它只统计 Claude Code
        for agent in r.get("agents") if isinstance(r.get("agents"), list) else [dict(source_totals, agent="claude", name="Claude Code")]:
            key = agent.get("agent") or "unknown"
            merged = _add(by_agent.get(key) or _blank({"agent": key, "name": agent.get("name") or key, "unpriced": True}), agent)
            merged["unpriced"] = merged["unpriced"] and bool(agent.get("unpriced"))   # 哪台电脑上记了花费就不算「仅 token」
            by_agent[key] = merged
        totals = _add(totals, source_totals)
        by_source.append(_add(_blank({"name": source.name}), source_totals))
        unpriced.update(r.get("unpriced") or [])
    start = datetime.fromtimestamp(since / 1000)
    day_list = []
    for offset in range(days):
        key = (start + timedelta(days=offset)).strftime("%Y-%m-%d")
        day_list.append(by_day.get(key) or _blank({"day": key}))

    def rank(item):
        return (-number(item.get("cost")), -number(item.get("output")))
    payload = {"ok": True, "days": day_list, "range": days, "since": since,
               "models": sorted(by_model.values(), key=rank), "projects": sorted(by_project.values(), key=rank)[:20],
               "agents": sorted((a for a in by_agent.values() if number(a.get("requests")) or number(a.get("output"))), key=rank),
               "sources": sorted(by_source, key=rank), "totals": totals, "unpriced": sorted(unpriced), "errors": errors,
               "generatedAt": int(time.time() * 1000)}
    if complete and not errors:
        _usage_cache[days] = (time.time(), payload)
    return payload


# 战绩（分享卡片）：问每台在线电脑的 watcher（brag），按天合并（同 Mac 版 Brag.collect）。只有数字，不带对话内容
_brag_cache = {}
_BRAG_SUMS = ("linesAdded", "linesRemoved", "files", "edits", "prompts", "toolCalls", "sessions",
              "input", "output", "cacheRead", "cacheWrite", "requests", "cost")


def brag_merge(lanes):
    """各会话时间段（分钟）→ (并起来的分钟数, 加起来的分钟数, 最多同时几个)；同 watcher 的 brag_merge"""
    points, union, total = [], [], 0
    spans = [(int(s), int(e)) for lane in lanes for s, e in lane if int(e) > int(s)]
    for start, end in spans:
        total += end - start
        points += [(start, 1), (end, -1)]
    points.sort()
    peak = current = 0
    for _, step in points:
        current += step
        peak = max(peak, current)
    for start, end in sorted(spans):
        if union and start <= union[-1][1]:
            union[-1][1] = max(union[-1][1], end)
        else:
            union.append([start, end])
    return sum(e - s for s, e in union), total, peak


def brag(store, days, fresh=False):
    days = max(1, min(int(days or 30), 60))
    hit = _brag_cache.get(days)
    if not fresh and hit and time.time() - hit[0] < 60:
        return hit[1]
    since = config.start_of_day_ms() - (days - 1) * 86_400_000
    tz = int(-time.altzone / 60) if time.localtime().tm_isdst else int(-time.timezone / 60)
    by_day, lanes, machines = {}, {}, 0
    errors = _offline_errors(store)
    complete = not errors
    for source, r, error in _ask_all(_live_sources(store), {"cmd": "brag", "since": since, "tz": tz}, 100):
        if error:
            errors.append(error)
            continue
        machines += 1
        for day in r.get("days") or []:
            key = day.get("day", "")
            row = by_day.setdefault(key, {"day": key, "agents": []})
            for field in _BRAG_SUMS:
                row[field] = number(row.get(field)) + number(day.get(field))
            row["agents"] = sorted(set(row["agents"]) | set(day.get("agents") or []))
            for field, pick in (("firstAt", min), ("lastAt", max)):
                if day.get(field):
                    row[field] = pick(row[field], day[field]) if row.get(field) else day[field]
            for field in ("agentTokens", "models"):   # 阵容逐项相加
                merged = row.setdefault(field, {})
                for name, value in (day.get(field) or {}).items():
                    merged[name] = merged.get(name, 0) + number(value)
            curve = day.get("curve") or []
            if len(curve) == 96:   # 24 小时曲线逐格相加
                row["curve"] = [a + number(b) for a, b in zip(row.get("curve") or [0] * 96, curve)]
            lanes.setdefault(key, []).extend(day.get("lanes") or [])
    start = datetime.fromtimestamp(since / 1000)
    day_list = []
    for offset in range(days):
        key = (start + timedelta(days=offset)).strftime("%Y-%m-%d")
        row = by_day.get(key) or {"day": key, "agents": []}
        for field in _BRAG_SUMS:
            row.setdefault(field, 0)
        row["activeMinutes"], row["agentMinutes"], row["peak"] = brag_merge(lanes.get(key) or [])
        day_list.append(row)
    payload = {"ok": True, "days": day_list, "range": days, "since": since, "machines": machines, "errors": errors,
               "generatedAt": int(time.time() * 1000)}
    if complete and not errors:
        _brag_cache[days] = (time.time(), payload)
    return payload


def today_cost(store):
    report = usage(store, 1)
    return number((report.get("totals") or {}).get("cost"))


# 订阅额度（5 小时 / 每周）：问每台在线电脑的 watcher（limits），按电脑分组（同 Mac 版 Limits.collect）
_limits_cache = [0.0, None]
_limits_last = {}   # 每台电脑最近一次的读数：来源断开时照样给出


def limits(store, fresh=False):
    if not fresh and _limits_cache[1] is not None and time.time() - _limits_cache[0] < 30:
        return _limits_cache[1]
    live = _live_sources(store)
    with store.lock:
        order = list(store.sources.values())
    # 旧版 watcher 不认这个命令：当这台电脑没有读数
    for source, r, error in _ask_all(live, {"cmd": "limits"}, 20):
        if error:
            continue
        agents = (r or {}).get("agents") or []
        if agents:
            _limits_last[source.id] = {"sourceId": source.id, "name": source.name, "local": source.kind == "local", "agents": agents}
        else:
            _limits_last.pop(source.id, None)
    # 电脑的顺序同设置里来源的顺序；暂时连不上的电脑给它最近一次的读数（卡片上写着是多久前的）
    payload = {"ok": True, "devices": [_limits_last[s.id] for s in order if s.id in _limits_last],
               "generatedAt": int(time.time() * 1000)}
    # 有来源还没连上（刚启动、断线重连中）：这次不缓存，连上后马上能拿到完整的
    if len(live) == len(order):
        _limits_cache[:] = [time.time(), payload]
    return payload
