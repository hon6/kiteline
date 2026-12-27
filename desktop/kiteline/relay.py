"""换个 Agent 接力（同 Mac 版 Relay.swift）：会话停下了（额度用完、登录失效、接口出错……）时，
在同一台电脑、同一个项目里后台开另一家 agent 接着做，对话还在原来那个会话里往下走。

两家 agent 不能共用一份记录，所以实际是后台新开了一个会话；电脑端把它们记成一条「接力链」（relay.json：
{"chains": {原会话 key: {"title", "name", "segs": [{"key", "agent", "from", "at", "prompt", "sourceId", "cwd"}]}}}，head 是原会话），对各端：
  · 会话列表里只出现原会话那一行（key 是原会话的），状态、agent、模型取链上最后一个会话的；接手的会话不单独出现；
  · 对话记录（/api/history?key=原会话）把几段接起来：第 k 段（原会话是第 0 段）的行偏移、图片引用都加上 k << 40，
    段与段之间插一行「以下由 某某 接着做」（t = event，带 relay 字段；老版本当普通提示显示），接手会话的第一句交接提示不显示；
  · 发消息、按键、确认、中断、终端这些操作（key 是原会话的）转给链上最后一个会话；
  · 接手会话的对话增量、正在生成的文字、推送，同时按原会话的 key 再发一份。
watcher 写交接文件时只取用户的话和 agent 的文字回复（不带会话编号、账号信息、签名），见 watcher 的 write_handoff。"""

import json
import re
import threading
import time

from . import config, delivery, log


def _same_dir(a, b):
    """两个目录写法不同也算同一个：反斜杠、末尾斜杠、Windows 盘符和大小写（Windows 上目录不分大小写）"""
    def norm(path):
        path = str(path or "").replace("\\", "/")
        path = path.rstrip("/") or path[:1]
        return path.lower() if path[1:2] == ":" else path
    return bool(a) and norm(a) == norm(b)


SHIFT = 40                      # 第 k 段的行偏移加 k << 40（JSON 数字在 2^53 以内都精确，够 8000 多段）
SEG = 1 << SHIFT
HANDOFF_MARK = "接手一项做到一半的工作"   # 交接提示的开头：接手会话里这一句不显示（放进分隔行里）
HANDOFF_PROMPT = ("接手一项做到一半的工作：上一个 agent（%s）在这个项目里做到一半停下了。"
                  "交接文件 {handoff} 里先是现状整理（改过的文件、任务清单、目录的 git 状态、它压缩上下文时写的总结），后面是用户说过的话和它的回复。"
                  "先读交接文件，再检查目录现状、git status 和测试，确认已经做到哪一步、哪些改动是它留下的；"
                  "用几句话告诉用户你理解的进度和接下来要做什么，然后接着把用户的要求做完。不要撤掉或覆盖已有的改动，拿不准的先问用户。")
# 交接回前面干过的会话：恢复的是它自己（之前的上下文都在），只带中间别人做的那几段。开头要和 HANDOFF_MARK 一样（对话里不显示这句）
BACK_PROMPT = ("接手一项做到一半的工作：你之前做到一半，这件事转交给了%s，现在交接回给你。"
               "交接文件 %s 里是中间这段的内容：先是现状整理（改过的文件、任务清单、目录的 git 状态），后面是用户说过的话和它的回复，其中的路径是它那台电脑上的。"
               "先读交接文件，再检查目录现状、git status 和测试，以现在的文件为准（你记得的内容可能已经被改过）；"
               "用几句话告诉用户中间做了什么、接下来要做什么，然后接着把用户的要求做完。不要撤掉或覆盖已有的改动，拿不准的先问用户。")
# 带着内容另开一个会话：原会话不动，新会话先看一遍、等用户安排（两个会话可能在同一个目录里，别抢着动手）。开头带原标题，新会话的自动标题才认得出
FORK_PROMPT = ("「%s」这个会话的内容带到了这个新会话里：原来的 agent 是 %s，它那边的会话照常保留。"
               "内容整理在文件 {handoff} 里：先是现状整理（改过的文件、任务清单、目录的 git 状态），后面是用户说过的话和它的回复，其中的路径是它那台电脑上的，同一份项目在这里就是当前目录。"
               "先读这个文件，用几句话告诉用户你了解到的情况，然后等用户安排。原来的会话可能还在改这个项目，用户没说之前不要改动文件。")
# 这些接口按原会话自己处理（拼接记录、按偏移找段、管接力本身），其余带 ?key=原会话 的转给链上最后一个会话
OWN_PATHS = {"/api/history", "/api/media", "/api/rewind", "/api/relay", "/api/viewed"}
ADOPT_MS = 10 * 60 * 1000       # 后台启动没回会话编号时：十分钟内在同一项目里新出现的那家 agent 的会话就是它
SETTLE_MS = 2 * 60 * 1000   # 刚接力的这段时间里，接手的会话还没出现在列表里不算它关了
_ID = re.compile(r"^(-?\d+)\.(\d+)$")


def agent_name(agent, cards=None):
    if not agent or agent == "claude-code":
        return "Claude Code"
    for card in cards or []:
        if card.get("id") == agent and card.get("name"):
            return card["name"]
    return {"codex": "Codex", "opencode": "OpenCode", "gemini": "Gemini CLI", "cursor": "Cursor"}.get(agent, agent)


def shift_id(value, k):
    """「行偏移.序号」加上第 k 段的基数；别的（o 开头的图、插件自己的编号）原样"""
    m = _ID.match(str(value or "")) if k else None
    return "%d.%s" % (int(m.group(1)) + (k << SHIFT), m.group(2)) if m else value


def split_offset(value):
    """拼接后的行偏移 → (第几段, 段里的偏移)"""
    value = int(value)
    if value < 0:   # 第一段是 Codex 副本时，继承的历史在副本自己的记录之前
        return 0, value
    return value >> SHIFT, value & (SEG - 1)


def shift_items(items, k):
    """第 k 段的对话项改成拼接后的样子：行偏移、图片引用加基数；交接提示那句不显示"""
    if not k:
        return list(items)
    out = []
    for item in items:
        if item.get("t") == "user" and str(item.get("text") or "").lstrip().startswith(HANDOFF_MARK):
            continue
        item = dict(item, id=shift_id(item.get("id"), k))
        for field in ("images", "userImages", "refs"):
            if isinstance(item.get(field), list):
                item[field] = [dict(x, ref=shift_id(x.get("ref"), k)) if isinstance(x, dict) and x.get("ref") else x for x in item[field]]
        out.append(item)
    return out


def last_index(keys, key):
    """key 在链上最后一次出现的位置（交接回来的会话会出现不止一次）"""
    return len(keys) - 1 - keys[::-1].index(key)


def offset_of(item):
    """对话项的行偏移；没有的（o 开头的图、插件自己的编号）None"""
    m = _ID.match(str(item.get("id") or ""))
    return int(m.group(1)) if m else None


class Relay:
    def __init__(self, app):
        self.app = app
        self._lock = threading.RLock()
        self._file = config.path("relay.json")
        data = config.read_json(self._file, {})
        data = data if isinstance(data, dict) else {}
        self.chains = {k: v for k, v in (data.get("chains") or {}).items() if isinstance(v, dict) and isinstance(v.get("segs"), list)}

    def _save(self):
        with self._lock:
            data = {"chains": self.chains}
        config.write_private(self._file, json.dumps(data, ensure_ascii=False))
        # 接力认领编号或交接回时，在线会话列表可能没有变化。
        self.app.groups.sessions_changed()

    # MARK: 链

    def head_of(self, key):
        """key 所在接力链的原会话（key 本身是原会话也返回它）；不在任何链上 None"""
        with self._lock:
            if key in self.chains:
                return key
            for head, chain in self.chains.items():
                if any(seg.get("key") == key for seg in chain["segs"]):
                    return head
        return None

    def keys(self, head):
        """链上的会话 key，按先后（第 0 个是原会话）；还没认出编号的段占位 None"""
        with self._lock:
            chain = self.chains.get(head)
            return [head] + [seg.get("key") for seg in chain["segs"]] if chain else [head]

    def current(self, head):
        """链上现在接着干活的会话：最后一个有编号的，关掉了也是它（发消息是恢复它，不会又发回交出去的那台）。
        刚接力、它还没出现在会话列表里时，先算前一个还在列表里的"""
        keys = [k for k in self.keys(head) if k]
        if self._settling(head):
            for key in reversed(keys):
                if self.app.store.record(key):
                    return key
        return keys[-1]

    def _settling(self, head):
        """刚发起接力（SETTLE_MS 内），接手的会话可能还没出现在列表里"""
        with self._lock:
            segs = (self.chains.get(head) or {}).get("segs") or []
            return bool(segs) and time.time() * 1000 - (segs[-1].get("at") or 0) < SETTLE_MS

    # MARK: 标题

    def original_title(self, key, title=None):
        """接手的会话对外都用原会话的标题（它自己的标题是从交接提示起的，「接手未完成的任务」之类，认不出是哪件事）。
        key 不是接手的会话时原样返回 title"""
        head = self.head_of(key)
        if not head or head == key:
            return title
        with self._lock:
            chain = self.chains.get(head) or {}
            return chain.get("title") or chain.get("name") or title

    def relist(self, items):
        """历史会话列表（「最近的会话」）：一条链只留一行，用原会话的 key 和标题，时间、所在电脑取最后一段的"""
        by_key = {i.get("key"): i for i in items}
        best = {}
        for item in items:
            head = self.head_of(item.get("key"))
            if head:
                at = last_index(self.keys(head), item["key"])
                if head not in best or at > best[head][0]:
                    best[head] = (at, item)
        out = []
        for item in items:
            head = self.head_of(item.get("key"))
            if not head:
                out.append(item)
            elif best[head][1] is item:
                row = dict(item, key=head, title=self.original_title(item["key"], item.get("title")))
                if item["key"] != head:   # 接手会话的第一句是交接提示，换成原会话的；这次没列到原会话就不写
                    row["firstPrompt"] = (by_key.get(head) or {}).get("firstPrompt") or ""
                out.append(row)
        return out

    def target(self, key):
        """操作要发给谁：key 是接力过的原会话就换成链上现在那个，否则原样"""
        with self._lock:
            known = key in self.chains
        return self.current(key) if known else key

    def handed_at(self, key):
        """key 交出去的时间（毫秒）：链上它后面还有一段就是那段的发起时间，否则 None。
        交出去以后原会话还可能自己冒出东西（12-17 实测：.10 上登录失效的 Claude Code 进程还在，会话里的定时任务每 20 分钟触发一次、
        每次报「登录已失效」），这些不再显示、不再推送"""
        with self._lock:
            for head, chain in self.chains.items():
                keys = [head] + [seg.get("key") for seg in chain["segs"]]
                if key in keys:
                    k = last_index(keys, key)   # 交回来过的会话按最后一次算
                    return chain["segs"][k].get("at") if k < len(keys) - 1 else None
        return None

    def after_handoff(self, key, items):
        """去掉 key 交出去以后才有的条目（见 handed_at）"""
        at = self.handed_at(key)
        if not at:
            return items
        return [i for i in items if not (isinstance(i.get("ts"), (int, float)) and i["ts"] > at)]

    def superseded(self, key):
        """已经交出去了的会话（链上不是最后那个）：额度恢复后不再自动发「继续」"""
        head = self.head_of(key)
        return bool(head) and self.current(head) != key

    # MARK: 发起

    def _project(self, source, current, cwd, consent):
        """只使用主机查到的当前目录。首次缺少 id 时返回确认信息，不启动接力。"""
        if not source or "relayProject" not in (getattr(source, "features", None) or ()):
            return 400, {"ok": False, "error": "电脑上的 Kiteline 组件版本较旧，请更新后重试"}
        expected = {"session": current, "cwd": cwd}
        if consent and consent != expected:
            return 409, {"ok": False, "error": "会话或项目已变化，请重新接力"}
        create = bool(cwd) and consent == expected
        try:
            result = source.request({"cmd": "relay_project", "cwd": cwd, "create": create}, timeout=20)
        except Exception as exc:  # noqa: BLE001
            return 400, {"ok": False, "error": str(exc)}
        if result.get("projectId"):
            return None
        if not cwd or create or "projectId" not in result:
            return 400, {"ok": False, "error": "无法读取或创建项目标识，请检查项目目录及写入权限"}
        if consent != {}:
            return 400, {"ok": False, "error": "请更新客户端后确认创建项目标识"}
        return 200, {"ok": True, "projectRequired": expected}

    def start(self, key, agent, test_key=None, source_id=None, consent=None):
        """把 key（或它所在链上现在那个会话）交给 agent。source_id：交给哪台电脑上的（不给 = 同一台）。返回 (状态码, 回复)
        跨电脑时：原电脑的 watcher 整理交接内容和目录指纹（handoff_export），目标电脑按挂载点找到同一份文件的目录（locate_dir），
        交接内容随 hosted_start 带过去、存在目标电脑上"""
        head = self.head_of(key) or key
        current = self.current(head)
        record = self.app.store.record(current)
        if not record:
            return 400, {"ok": False, "error": "会话已结束，无法接力"}
        if record.activity != "idle":
            return 400, {"ok": False, "error": "会话正在运行，请等它停下或先中断"}
        if record.snap.get("queue"):
            return 400, {"ok": False, "error": "会话中还有排队消息，请等它们送达或取消后再接力"}
        mine = record.snap.get("agent") or "claude-code"
        target_id = source_id or record.source_id
        cross = target_id != record.source_id
        if not agent or (agent == mine and not cross):
            return 400, {"ok": False, "error": "请选择另一家 agent"}
        source = self.app.store.source(record.source_id)
        target = self.app.store.source(target_id)
        cwd = record.snap.get("cwd") or ""
        if not source or not cwd:
            return 400, {"ok": False, "error": "找不到会话所在的电脑或项目"}
        if not target or not getattr(target, "live", False):
            return 400, {"ok": False, "error": "要接手的电脑当前离线"}
        cards = self._cards()
        prompt = HANDOFF_PROMPT % (agent_name(mine, cards) + ("，在另一台电脑上，同一份项目在这台电脑上就是当前目录" if cross else ""))
        sid = record.snap.get("sessionId") or current.split("#", 1)[-1]
        new_key, target_cwd, at = None, cwd, int(time.time() * 1000)
        earlier = len({k for k in self.keys(head) if k}) > 1   # 前面已经换过人：前几段也一起带上，不然接手的只看得到最后一段
        if delivery.DRY_RUN:
            log.write("[dry-run] 接力：%s:%s 交给 %s:%s（交接自 %s）：%s" % (getattr(source, "name", ""), cwd, getattr(target, "name", ""), agent, sid, prompt))
            if not test_key:
                return 200, {"ok": True, "key": head, "to": None, "agent": agent}   # 测试没给接手的会话：只记日志
            new_key = test_key
        else:
            from .app import agent_failure, launch_hosted
            pending = self._project(source, current, cwd, consent)
            if pending:
                return pending
            if cross or earlier:
                if "handoff2" not in (getattr(source, "features", None) or ()) or "handoff2" not in (getattr(target, "features", None) or ()):
                    return 400, {"ok": False, "error": "两台电脑上的 Kiteline 组件要更新到最新版才能跨电脑接力"}
                try:
                    text, exported = self._collect(head, 0)
                    found = target.request({"cmd": "locate_dir", "path": exported.get("cwd") or cwd, "fingerprint": exported.get("fingerprint"),
                                            "projectId": exported.get("projectId")},
                                           timeout=60) if cross else {"path": cwd}
                except Exception as exc:  # noqa: BLE001
                    return 400, {"ok": False, "error": "整理交接内容失败：%s" % exc}
                if not found.get("path"):
                    log.write("接力没找到目录（%s）：原目录 %s，项目 id %s" % (getattr(target, "name", ""), exported.get("cwd") or cwd, exported.get("projectId") or "没读到"))
                    return 400, {"ok": False, "error": "在「%s」上找不到这个项目的目录：两台电脑要能看到同一份文件（例如都挂载了同一台电脑的文件夹）"
                                 % getattr(target, "name", "")}
                target_cwd = found["path"]
                extra = {"handoffText": text}
            else:
                if "handoff" not in (getattr(source, "features", None) or ()):
                    return 400, {"ok": False, "error": "该电脑上的 Kiteline 组件版本较旧，请更新后重试"}
                extra = {"handoffFrom": sid, "handoffAgent": mine}
            result, reason = launch_hosted(target_cwd, prompt, True, None, target, None if agent == "claude-code" else agent, extra=extra)
            if not result:
                return 400, {"ok": False, "error": agent_failure(reason) or "未能在后台启动"}
            if result.get("sessionId"):
                new_key = "%s#%s" % (target.id, result["sessionId"])
        seg = {"key": new_key, "agent": agent, "from": mine, "at": at, "prompt": prompt, "sourceId": target_id, "cwd": target_cwd}
        with self._lock:
            chain = self.chains.setdefault(head, {"segs": []})
            if not chain.get("title"):
                head_record = self.app.store.record(head)
                if head_record:
                    from .store import display_title
                    chain["title"] = display_title(head_record.snap)
                    chain["name"] = head_record.snap.get("name") or ""
            chain["segs"].append(seg)
        self._save()
        log.write("接力：「%s」交给 %s（%s）" % (record.snap.get("name"), agent, new_key or "编号待认"))
        self.app.server.publish_state()
        return 200, {"ok": True, "key": head, "to": new_key, "agent": agent}

    def _cards(self):
        return self.app.plugins.agent_cards() if getattr(self.app, "plugins", None) else []

    def _agent_at(self, head, k):
        """第 k 段是哪家 agent"""
        with self._lock:
            segs = self.chains.get(head, {}).get("segs") or []
            if k == 0:
                return (segs[0].get("from") if segs else None) or ((self.app.store.record(head).snap.get("agent") if self.app.store.record(head) else None)) or "claude-code"
            return segs[k - 1].get("agent") or "claude-code"

    def _label(self, agent, source_id):
        source = self.app.store.source(source_id)
        device = getattr(source, "name", "") if source else ""
        return agent_name(agent, self._cards()) + (" · " + device if device else "")

    def _collect(self, head, start, info=None):
        """把链上第 start 段到最后一段整理成一份交接内容。返回 (全文, 最后一段那台电脑的回复)。
        info：最后那个会话已经关了时，它的目录和 agent（session_info 的）。最后一段取不到算失败；更早的取不到（那台电脑离线）写一句说明，不拦着"""
        keys = self.keys(head)
        with self._lock:
            segs = [dict(s) for s in (self.chains.get(head, {}).get("segs") or [])]
        parts = []
        for k in range(start, len(keys)):
            if keys[k] and keys[k] not in [p[1] for p in parts]:
                parts.append((k, keys[k]))
        parts.sort(key=lambda p: last_index(keys, p[1]))
        texts, last = [], {}
        for n, (k, key) in enumerate(parts):
            final = n == len(parts) - 1
            source_id, sid = key.split("#", 1)
            record, source, agent = self.app.store.record(key), self.app.store.source(source_id), self._agent_at(head, k)
            agent = (record.snap.get("agent") or "claude-code") if record else agent
            cwd = (record.snap.get("cwd") if record else "") or (segs[k - 1].get("cwd") if k else "") or ""
            if final and info:
                agent, cwd = info.get("agent") or "claude-code", info.get("cwd") or cwd
            ask = {"cmd": "handoff_export", "sessionId": sid, "agent": agent, "cwd": cwd, "limit": 60000 if final else 30000, "git": final}
            if k and key in keys[:k]:
                ask["after"] = segs[k - 1].get("base") or 0   # 它更早的那一段对方已经有了：只要交回来以后的
            try:
                if not source or not source.live:
                    raise RuntimeError("「%s」当前离线" % (getattr(source, "name", "") or source_id))
                if "relayProject" not in (getattr(source, "features", None) or ()):
                    raise RuntimeError("电脑上的 Kiteline 组件版本较旧，请更新后重试")
                reply = source.request(ask, timeout=60)
            except Exception as exc:  # noqa: BLE001
                if final:
                    raise
                texts.append("（%s 做的那一段没有取到：%s）\n" % (self._label(agent, source_id), exc))
                continue
            texts.append(reply.get("text") or "")
            last = reply
        if len(texts) > 1:
            return "下面按先后顺序是 %d 段交接记录，最后一段最新，目录现状以最后一段为准。\n\n" % len(texts) + "\n\n---\n\n".join(texts), last
        return (texts[0] if texts else ""), last

    # MARK: 带着内容另开会话

    def fork(self, key, agent, source_id=None):
        """带着这个会话（接力过的连同前几段）的内容，在 source_id 那台电脑上给 agent 另开一个会话。
        不进接力链：原会话照旧，新会话在列表里单独一行。原会话正在干活、已经关了都可以"""
        head = self.head_of(key) or key
        keys = [k for k in self.keys(head) if k]
        tail = keys[-1]
        mine, sid = tail.split("#", 1) if "#" in tail else ("", "")
        record, source = self.app.store.record(tail), self.app.store.source(mine)
        target = self.app.store.source(source_id or mine)
        if not agent or not sid:
            return 400, {"ok": False, "error": "请选择一个 Agent"}
        if not source or not source.live:
            return 400, {"ok": False, "error": "会话不存在，或其所在机器离线"}
        if not target or not target.live:
            return 400, {"ok": False, "error": "要接手的电脑当前离线"}
        if any("handoff3" not in (getattr(s, "features", None) or ()) for s in (source, target)):
            return 400, {"ok": False, "error": "电脑上的 Kiteline 组件版本较旧，请更新后重试"}
        try:
            info = {} if record else (source.request({"cmd": "session_info", "sessionId": sid}, timeout=20).get("session") or {})
            text, exported = self._collect(head, 0, info)
            cwd = exported.get("cwd") or ""
            if cwd and target.id != source.id:
                cwd = target.request({"cmd": "locate_dir", "path": cwd, "fingerprint": exported.get("fingerprint"),
                                      "projectId": exported.get("projectId")}, timeout=60).get("path")
        except Exception as exc:  # noqa: BLE001
            return 400, {"ok": False, "error": "整理交接内容失败：%s" % exc}
        if not cwd:
            return 400, {"ok": False, "error": "在「%s」上找不到这个项目的目录：两台电脑要能看到同一份文件（例如都挂载了同一台电脑的文件夹）"
                         % getattr(target, "name", "")}
        from .store import display_title
        head_record = self.app.store.record(head)
        title = self.original_title(tail) or (display_title(head_record.snap) if head_record else "") or info.get("title") or "原会话"
        mine_agent = (record.snap.get("agent") if record else info.get("agent")) or "claude-code"
        prompt = FORK_PROMPT % (title, self._label(mine_agent, source.id))
        if delivery.DRY_RUN:
            log.write("[dry-run] 带内容新开会话：%s:%s 用 %s（%d 字）：%s" % (getattr(target, "name", ""), cwd, agent, len(text), prompt))
            return 200, {"ok": True, "to": None, "agent": agent, "sourceId": target.id, "cwd": cwd}
        from .app import agent_failure, launch_hosted
        result, reason = launch_hosted(cwd, prompt, True, None, target, None if agent == "claude-code" else agent, extra={"handoffText": text})
        if not result:
            return 400, {"ok": False, "error": agent_failure(reason) or "未能在后台启动"}
        log.write("带内容新开会话：「%s」→ %s 上的 %s" % (title, getattr(target, "name", ""), agent))
        return 200, {"ok": True, "to": "%s#%s" % (target.id, result["sessionId"]) if result.get("sessionId") else None,
                     "sessionId": result.get("sessionId"), "agent": agent, "sourceId": target.id, "cwd": cwd}

    # MARK: 交接回

    def back_targets(self, head):
        """这条链能交接回去的会话：前面干过、现在不是它在干、所在电脑连着的，最近干过的在前"""
        keys = self.keys(head)
        out = []
        for k in range(len(keys) - 2, -1, -1):
            key = keys[k]
            if not key or key == keys[-1] or any(x["key"] == key for x in out):
                continue
            source = self.app.store.source(key.split("#", 1)[0])
            if not source or not source.live:
                continue
            agent = self._agent_at(head, k)
            out.append({"key": key, "agent": agent, "sourceId": source.id, "label": self._label(agent, source.id)})
        return out

    def back(self, key, to, consent=None):
        """交接回前面干过的会话 to：它自己恢复过来接着做（之前的上下文都在），中间别人做的那几段整理成交接文件带给它"""
        head = self.head_of(key)
        keys = self.keys(head) if head else []
        if not head or to not in keys[:-1] or to == keys[-1]:
            return 400, {"ok": False, "error": "找不到要交接回的会话"}
        if not keys[-1]:
            return 400, {"ok": False, "error": "接手的会话还在启动，请稍后再试"}
        record, mine = self.app.store.record(keys[-1]), self.app.store.record(to)
        if record and record.activity != "idle":
            return 400, {"ok": False, "error": "会话正在运行，请等它停下或先中断"}
        if mine and mine.activity != "idle":
            return 400, {"ok": False, "error": "要交接回的会话正在运行，请等它停下"}
        if any(r and r.snap.get("queue") for r in (record, mine)):
            return 400, {"ok": False, "error": "会话中还有排队消息，请等它们送达或取消后再接力"}
        source_id, sid = to.split("#", 1)
        target = self.app.store.source(source_id)
        if not target or not target.live:
            return 400, {"ok": False, "error": "要接手的电脑当前离线"}
        tail_source = self.app.store.source(keys[-1].split("#", 1)[0])
        if any("handoff3" not in (getattr(s, "features", None) or ()) for s in (target, tail_source) if s and s.live):
            return 400, {"ok": False, "error": "电脑上的 Kiteline 组件版本较旧，请更新后重试"}
        if not delivery.DRY_RUN:
            with self._lock:
                cwd = (record.snap.get("cwd") if record else None) or self.chains[head]["segs"][-1].get("cwd") or ""
            pending = self._project(tail_source, keys[-1], cwd, consent)
            if pending:
                return pending
        k = last_index(keys, to)
        try:
            text, _ = self._collect(head, k + 1)
            path = target.request({"cmd": "handoff_save", "text": text}, timeout=30).get("path") or ""
            # 它的记录现在写到哪了：这以后的算交回来以后的一段（前后两段在同一个文件里，按位置分，不靠两台电脑的钟）
            base = int(target.request({"cmd": "history", "sessionId": sid, "limit": 1}, timeout=30).get("end") or 0)
        except Exception as exc:  # noqa: BLE001
            return 400, {"ok": False, "error": "整理交接内容失败：%s" % exc}
        between = []
        for n in range(k + 1, len(keys)):
            label = self._label(self._agent_at(head, n), keys[n].split("#", 1)[0]) if keys[n] else ""
            if label and label not in between:
                between.append(label)
        prompt = BACK_PROMPT % ("、".join(between), path)
        agent = self._agent_at(head, k)
        with self._lock:
            segs = self.chains[head]["segs"]
            cwd = (mine.snap.get("cwd") if mine else "") or (segs[k - 1].get("cwd") if k else "") or ""
            seg = {"key": to, "agent": agent, "from": self._agent_at(head, len(keys) - 1), "at": int(time.time() * 1000), "prompt": prompt,
                   "sourceId": source_id, "cwd": cwd, "base": base}
            segs.append(seg)   # 先记上再发：它一动起来的对话增量就算新的一段
        self._save()
        status, reply = self.app.server.relay_resume(to, prompt)
        if status != 200 or reply.get("ok") is False:
            with self._lock:
                if seg in self.chains.get(head, {}).get("segs", []):
                    self.chains[head]["segs"].remove(seg)
            self._save()
            self.app.server.publish_state()
            return 400, {"ok": False, "error": reply.get("error") or reply.get("message") or "未能恢复原会话"}
        log.write("接力：「%s」交接回 %s" % (self.chains[head].get("title") or head, to))
        self.app.server.publish_state()
        self.app.server.publish("reset", {"key": head})   # 各端重新读一次记录：多了一段、一条分隔行
        return 200, {"ok": True, "key": head, "to": to, "agent": agent}

    def scan(self):
        """后台启动没回会话编号的段：认领同一项目里新出现的那家 agent 的会话"""
        now = time.time() * 1000
        changed = False
        with self.app.store.lock:
            records = list(self.app.store.records)
        with self._lock:
            used = {k for head in self.chains for k in self.keys(head) if k}
            for head, chain in list(self.chains.items()):
                # 十分钟还没认出来的（起来了又马上退了、开到别处去了）：不再等，从链上去掉
                stale = [seg for seg in chain["segs"] if not seg.get("key") and now - seg.get("at", 0) > ADOPT_MS]
                if stale:
                    chain["segs"] = [seg for seg in chain["segs"] if seg not in stale]
                    changed = True
                    if not chain["segs"]:
                        self.chains.pop(head)
                        continue
                for seg in chain["segs"]:
                    if seg.get("key"):
                        continue
                    for r in records:
                        started = r.snap.get("startedAt") or 0
                        if (r.key not in used and r.source_id == seg.get("sourceId") and _same_dir(r.snap.get("cwd"), seg.get("cwd"))
                                and (r.snap.get("agent") or "claude-code") == seg["agent"] and started >= seg["at"] - 5000):
                            seg["key"] = r.key
                            used.add(r.key)
                            changed = True
                            break
        if changed:
            self._save()
            self.app.server.publish_state()

    # MARK: 会话列表

    def merge(self, sessions):
        """会话列表：每条链只留原会话那一行，内容取链上现在那个会话的"""
        with self._lock:
            chains = {head: dict(chain, segs=list(chain["segs"])) for head, chain in self.chains.items()}
        if not chains:
            return sessions
        by_key = {s.get("key"): s for s in sessions}
        hidden, replaced = set(), {}
        for head, chain in chains.items():
            keys = [head] + [seg.get("key") for seg in chain["segs"]]
            present = [k for k in keys if k and k in by_key]
            if not present:
                continue
            if keys[-1] and keys[-1] not in by_key and not self._settling(head):
                hidden.update(present)   # 接手的会话关了：整条算结束，到「最近的会话」里找；原会话的进程还开着也不单独冒出来
                continue
            live = by_key[present[-1]]
            base = by_key.get(head) or live
            item = dict(live, key=head)
            for field in ("name", "title", "startedAt", "viewedAt", "seatOf"):
                if field in base:
                    item[field] = base[field]
                elif field in item and base is not live:
                    item.pop(field)
            if head not in by_key:   # 原会话已经关了：标题用接力时记下的
                item["title"] = chain.get("title") or item.get("title")
                item["name"] = chain.get("name") or item.get("name")
            item["relay"] = {"agents": [chain["segs"][0].get("from") or "claude-code"] + [seg.get("agent") for seg in chain["segs"]],
                             "at": chain["segs"][-1].get("at"), "current": present[-1], "back": self.back_targets(head)}
            replaced[present[-1]] = item
            hidden.update(k for k in present if k != present[-1])
        out = []
        for s in sessions:
            if s.get("key") in hidden:
                continue
            out.append(replaced.get(s.get("key"), s))
        return out

    # MARK: 对话记录

    def divider(self, head, k):
        """第 k 段开头那一行：「以下由 某某 接着做」"""
        with self._lock:
            segs = self.chains.get(head, {}).get("segs") or []
            seg = dict(segs[k - 1]) if 0 < k <= len(segs) else {}
            devices = {head.split("#", 1)[0]} | {s.get("sourceId") for s in segs}
        name = agent_name(seg.get("agent"), self._cards())
        if len(devices) > 1:   # 换过电脑的：写上是哪台电脑上的
            name = self._label(seg.get("agent"), seg.get("sourceId"))
        return {"id": "%d.0" % ((k << SHIFT) - 1), "t": "event", "level": "info", "ts": seg.get("at"),
                "text": "以下由 %s 接着做" % name,
                "relay": {"agent": seg.get("agent"), "from": seg.get("from"), "name": name, "prompt": seg.get("prompt") or ""}}

    def _page(self, head, k, local, before_ts, limit, fetch):
        """第 k 段的一页（原始偏移）：返回 (条目, 这一段里前面还有没有)。
        交接回来的会话前后两段在同一个记录文件里：后一段从 base 开始，前一段到下一次交回来的 base 为止；
        交出去以后它自己冒出来的（晚于下一段的发起时间，见 handed_at）去掉。一整页都被去掉时接着往前取"""
        keys = self.keys(head)
        with self._lock:
            segs = [dict(s) for s in (self.chains.get(head, {}).get("segs") or [])]
        key = keys[k]
        if not key:
            return [], False
        returned = k > 0 and key in keys[:k]
        low = (segs[k - 1].get("base") or 0) if returned else 0
        low_ts = segs[k - 1].get("at") if returned else None
        high_ts = segs[k].get("at") if k < len(segs) else None
        again = next((n for n in range(k + 1, len(keys)) if keys[n] == key), None)
        if local is None and again is not None and segs[again - 1].get("base"):
            local, before_ts = segs[again - 1]["base"], int(high_ts or 0) + 1

        def inside(item):
            offset, ts = offset_of(item), item.get("ts")
            ts = ts if isinstance(ts, (int, float)) else None
            if k and item.get("t") == "user" and str(item.get("text") or "").lstrip().startswith(HANDOFF_MARK):
                return False   # 交接提示那句不显示：在这里就去掉，整页只有它时会接着往前取
            if high_ts and ts is not None and ts > high_ts:
                return False
            if returned and low and offset is not None:
                return offset >= low
            return not (returned and ts is not None and ts < low_ts)

        for _ in range(60):
            page = fetch(key, local, before_ts if local is not None else None, limit)
            raw = page.get("items") or []
            kept = [i for i in raw if inside(i)]
            offsets = [offset_of(i) for i in raw if offset_of(i) is not None]
            oldest = min(offsets) if offsets else None
            stamps = [i["ts"] for i in raw if isinstance(i.get("ts"), (int, float)) and i["ts"]]
            reached = returned and (oldest <= low if low and oldest is not None else bool(stamps) and min(stamps) < low_ts)
            more = bool(page.get("hasMore")) and not reached
            if kept or not more or oldest is None:
                return kept, more
            local, before_ts, limit = oldest, int(min(stamps)) if stamps else None, 400
        return [], True

    def history(self, head, before, before_ts, limit, fetch):
        """拼接的对话记录：从最后一段往前，一段取完了插分隔行、接着取前一段，凑够 limit 为止。
        fetch(会话 key, before, beforeTs, limit) → watcher 的 {items, hasMore}"""
        keys = self.keys(head)
        if before is None:
            k, local = len(keys) - 1, None
        else:
            k, local = split_offset(before)
            k = min(k, len(keys) - 1)
            if k and local == 0:            # 这一段已经翻到头
                k, local = k - 1, None
            elif local == SEG - 1:          # 分隔行的位置：前一段的最新一页
                local = None
        items, more, remaining = [], False, max(1, limit)
        while True:
            try:
                page, page_more = self._page(head, k, local, before_ts, remaining, fetch)
            except Exception:  # noqa: BLE001
                if not items:
                    raise
                more = True   # 前一段所在的电脑离线：已经取到的照常给，往前翻时再试
                break
            got = shift_items(page, k)
            items += got
            if page_more:
                more = True
                break
            if k == 0:
                break
            mark = self.divider(head, k)
            first = min((i["ts"] for i in got if isinstance(i.get("ts"), (int, float)) and i["ts"]), default=None)
            if first is not None and (not mark.get("ts") or mark["ts"] >= first):
                mark["ts"] = first - 1   # 各端按时间排序：分隔行一定排在这一段最早那条前面
            items.append(mark)
            remaining -= len(got)
            if remaining < 10:
                more = True
                break
            k, local = k - 1, None
        return items, more

    def media_target(self, head, ref):
        """拼接后的图片引用 → (会话 key, 原引用)"""
        m = _ID.match(ref or "")
        keys = self.keys(head)
        if not m:
            return self.current(head), ref   # f: 开头的（手机发来的图，按路径取）、o 开头的：哪一段都能取，交给现在那个
        k, local = split_offset(int(m.group(1)))
        k = min(k, len(keys) - 1)
        return keys[k] or self.current(head), "%d.%s" % (local, m.group(2))

    def offset_target(self, head, offset):
        """撤回改动这类带行偏移的操作 → (会话 key, 段里的偏移)"""
        try:
            k, local = split_offset(offset)
        except (TypeError, ValueError):
            return self.current(head), offset
        keys = self.keys(head)
        k = min(k, len(keys) - 1)
        return keys[k] or self.current(head), local

    # MARK: 推送

    def own_items(self, key, items):
        """按会话自己的 key 发的增量：交接回原会话以后，它现在是链上靠后的一段，偏移也要加那一段的基数（历史记录里就是这么给的）"""
        with self._lock:
            if key not in self.chains:
                return items
        return shift_items(items, last_index(self.keys(key), key))

    def mirror(self, kind, key, payload):
        """接手会话的增量、正在生成的文字、重置：按原会话的 key 再发一份。返回要多发的 (事件, 内容) 或 None"""
        head = self.head_of(key)
        if not head or head == key:
            return None
        keys = self.keys(head)
        k = last_index(keys, key) if key in keys else 0
        out = dict(payload, key=head)
        if kind == "entries":
            out["items"] = shift_items(payload.get("items") or [], k)
            if not out["items"]:
                return None
        return kind, out

    # MARK: 接口 /api/relay?key=

    def handle(self, method, key, body):
        if method == "GET":
            head = self.head_of(key)
            with self._lock:
                chain = dict(self.chains.get(head) or {})
            return 200, {"ok": True, "key": head, "chain": chain, "current": self.current(head) if head else key}
        body = body or {}
        if body.get("backTo"):
            return self.back(key, str(body["backTo"]), body.get("projectConsent"))
        if body.get("fork") is True:
            return self.fork(key, str(body.get("agent") or ""), str(body.get("sourceId") or "") or None)
        return self.start(key, str(body.get("agent") or ""), body.get("testKey") if delivery.DRY_RUN else None,
                          str(body.get("sourceId") or "") or None, body.get("projectConsent"))
