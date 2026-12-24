"""会话群的任务板（同 Mac 版 Sources/Groups.swift 末尾的 Board 部分，一套逻辑、一样的文字）。

负责人用 watcher 的 group task / plan / note / invite 管任务板（对话里 t=group_op，op = task / plan / note / invite），这里照做：
- 任务 tasks：{id "T1", title, detail?, owner?(成员 key), after?[任务 id], state, note?, at, updatedAt, sent?}
  state：todo 还没派 / doing 已派给执行者 / review 交付了等负责人验收 / done 验收通过 / blocked 受阻 / dropped 取消。
- 派发：计划确认过（plan.state = approved）或用户关了「计划先给我确认」（confirmPlan = False），任务有执行者、前置任务都完成了，
  就把任务连同前置任务的交付说明、群约定送给执行者（群里一行「T2 派给 后端」）。执行者 done → 等负责人验收（负责人自己的直接算完成）；
  accept → 完成并派发等着它的任务；reject → 退回执行者；block → 告诉负责人、推送给用户。全部完成推送给用户、告诉负责人汇报。
- 计划 plan：负责人 group plan 提交 → 群里一张计划卡片并推送，用户「确认派发」或「提意见」（意见作为用户的话只发给负责人）。
- 约定 agreements：接口、目录、规范这类全员要守的，名单说明里带上（改了记 rosterRev，下次投递带给各成员）。
- 拉人 invites：负责人 group invite 请用户拉新 agent，每次都要用户允许，允许了照用户自己拉人开席位。
"""

import re
import threading
import time

from . import log
from .records import now_ms

TASK_LIMIT = 60
AGREEMENT_LIMIT = 30
INVITE_LIMIT = 10
_TASK_ID = re.compile(r"^T(\d{1,4})$")
_STATES = ("todo", "doing", "review", "done", "blocked", "dropped")
_LEAD_ONLY = ("add", "accept", "reject", "assign", "drop")


_INVISIBLE = re.compile("[\u200b-\u200f\u202a-\u202e\u2060-\u2064\u2066-\u2069\ufeff]")


def _defang(text):
    """agent 写的文字送进别的会话前：【】换成［］，去掉零宽、双向控制这类看不见的字符。
    群里只有主机写的抬头用【】，成员就没法在正文里另起一行「【群「x」· 用户】」冒充用户或群提示（同 Mac 版 defang）"""
    return _INVISIBLE.sub("", str(text or "")).replace("【", "［").replace("】", "］")


def _clip(value, limit):
    text = re.sub(r"[ \t]+", " ", str(value or "")).strip()
    return _defang(text[:limit])


class BoardMixin:
    """混进 Groups：用到它的 _lock、_group、_append、_event、_changed、_jobs、_resume、_resolve、_who、_tell、_open_seat、_seat_problem、_user_says"""

    # MARK: 小工具

    @staticmethod
    def _task(group, tid):
        return next((t for t in group.get("tasks") or [] if t["id"] == tid), None)

    def _member_of(self, group, key):
        return next((m for m in group["members"] if m["key"] == key), None)

    def _owner_label(self, group, key):
        member = self._member_of(group, key) if key else None
        return self._who(member) if member else ("负责人" if key and key == group.get("lead") else "未指派")

    @staticmethod
    def _ready(group):
        """任务能不能派了：用户确认过计划，或关了「计划先给我确认」"""
        return group.get("confirmPlan") is False or (group.get("plan") or {}).get("state") == "approved"

    def _command_for(self, key):
        from .groups import DEFAULT_COMMAND
        return self.commands.get(self._live_key(key).split("#", 1)[0]) or DEFAULT_COMMAND

    def _post(self, group, keys, text, code, args, brief=None, extra=None):
        """群里加一条提示（调用方持锁），只送给 keys 里的成员：brief = 送进会话的那段（没有就送 text）。
        转发暂停时先记着，关了的成员返回出去由调用方恢复"""
        message = self._event(text, code, args)
        if brief:
            message["brief"] = brief
        if extra:
            message.update(extra)
        message["to"] = [k for k in keys if self._member_of(group, k)]
        message["states"] = {}
        ended = []
        for key in message["to"]:
            if group.get("paused"):
                message["states"][key] = "paused"
            elif self.app.store.record(key):
                message["states"][key] = "pending"
                self._jobs.put((group["id"], message["id"], key, time.time()))
            else:
                message["states"][key] = "ended"
                ended.append(key)
        if not message["to"]:
            message.pop("to")
            message.pop("states")
        self._append(group, message)
        return message["id"], ended

    def _wake(self, gid, pending):
        """_post 返回的关着的成员：恢复它，连同没看到的群消息一起送进去"""
        for mid, keys in pending:
            if keys:
                threading.Thread(target=self._resume, args=(gid, keys, mid), daemon=True).start()

    # MARK: 派发、验收

    def _dispatch(self, group):
        """把能派的任务派出去（调用方持锁）。返回 [(消息 id, 关着的成员)]"""
        out = []
        if not self._ready(group):
            return out
        tasks = group.get("tasks") or []
        finished = {t["id"] for t in tasks if t["state"] in ("done", "dropped")}
        for task in tasks:
            if task["state"] != "todo" or not task.get("owner") or not self._member_of(group, task["owner"]):
                continue
            if any(dep not in finished for dep in task.get("after") or []):
                continue
            task["state"], task["sent"], task["updatedAt"] = "doing", True, now_ms()
            brief = self._task_brief(group, task)
            task["sentAt"] = now_ms()   # 这次派出的时间：以后重新打开时数这之后群里过了几条
            who = self._owner_label(group, task["owner"])
            out.append(self._post(group, [task["owner"]], "%s %s 派给 %s" % (task["id"], task["title"], who), "task_sent",
                                  [task["id"], task["title"], who], brief))
        return out

    def _task_brief(self, group, task):
        command = self._command_for(task["owner"])
        lines = ["【群「%s」· 任务 %s，派给你】%s" % (group["name"], task["id"], task["title"])]
        if task.get("detail"):
            lines.append("说明：" + task["detail"])
        if task.get("reopen"):
            lines.append("（重新打开：%s）" % task["reopen"])
        if task.get("sentAt"):
            # 之前派出去过（中断、受阻、被退回后重新打开）：说清楚中间群里过了几条，先查现状再接着做
            since = [m for m in group.get("messages") or [] if m.get("ts", 0) > task["sentAt"] and m.get("from") != "system"]
            lines.append("这项任务之前派出去过、做到一半%s。接着做之前先看现状：%s group info 看最新群消息，git status 和改过的文件看已经做了什么、"
                         "别人在这期间改了什么；在现有基础上继续，不要撤掉或覆盖别人的改动，和分工冲突的先在群里说。"
                         % ("，之后群里又有 %d 条消息" % len(since) if since else "", self._command_for(task["owner"])))
        deps = [self._task(group, d) for d in task.get("after") or []]
        deps = [d for d in deps if d and d["state"] == "done"]
        if deps:
            lines.append("前置任务的交付：")
            lines += ["· %s %s：%s" % (d["id"], d["title"], d.get("note") or "（没写交付说明）") for d in deps]
        if group.get("agreements"):
            lines.append("群约定：")
            lines += ["· " + a["text"] for a in group["agreements"]]
        lines.append("做完后：%s group task done %s \"交付说明（做了什么、结果在哪）\"；卡住了：%s group task block %s \"原因\"。不用另外发群消息。"
                     % (command, task["id"], command, task["id"]))
        return "\n".join(lines)

    def _finish(self, group, task):
        """任务验收通过（调用方持锁）：派发等着它的；全部完成了推送、告诉负责人。返回要恢复的成员"""
        task["state"], task["updatedAt"] = "done", now_ms()
        self._append(group, self._event("%s %s 已完成" % (task["id"], task["title"]), "task_done", [task["id"], task["title"]]))
        return self._dispatch(group) + self._all_done(group)

    def _all_done(self, group):
        """没取消的任务都完成了（调用方持锁）：群里一行、推送给用户，请负责人向用户汇报（只给用户看，不转给成员）"""
        live = [t for t in group.get("tasks") or [] if t["state"] != "dropped"]
        if not live or any(t["state"] != "done" for t in live):
            return []
        count = str(len(live))
        text = "全部 %s 项任务已完成" % count
        lead = group.get("lead")
        name, gid = group["name"], group["id"]
        threading.Thread(target=lambda: self.app.server.notify("group", name, text, None, route="group:" + gid), daemon=True).start()
        if lead and self._member_of(group, lead):
            return [self._post(group, [lead], text, "board_done", [count],
                               "【群「%s」· 全部任务已完成】请用 %s group say --to 用户 \"汇报内容\" 向用户简要汇报交付结果（只给用户看，不会转给成员）。"
                               % (group["name"], self._command_for(lead)))]
        self._append(group, self._event(text, "board_done", [count]))
        return []

    # MARK: agent 的操作（watcher：group task / plan / note / invite）

    def _agent_board(self, key, item):
        op = item.get("op")
        with self._lock:
            group = self._group_of(key, item.get("group") or "")
            if not group:
                return
            gid = group["id"]
            seen = group.setdefault("seenOps", [])
            mark = "%s|%s" % (key, item.get("id") or "")
            if item.get("id") and mark in seen:
                return   # 重连后 watcher 又吐了一遍
            if item.get("id"):
                seen.append(mark)
                del seen[:-200]
            lead = group.get("lead")
            is_lead = bool(lead) and lead == key
            action = item.get("action") or ""
            if op == "task" and action in ("start", "done", "block"):
                problem, pending = self._task_progress(group, key, is_lead, action, item)
            elif not lead:
                problem, pending = "这个群还没有负责人，由用户在 Kiteline 里指定后才能用任务板", []
            elif not is_lead:
                problem, pending = "只有群负责人可以这样做", []
            elif op == "task":
                problem, pending = self._task_lead(group, key, action, item)
            elif op == "plan":
                problem, pending = self._submit_plan(group, item)
            elif op == "note":
                problem, pending = self._add_agreement(group, item)
            elif op == "invite":
                problem, pending = self._add_invite(group, key, item)
            else:
                problem, pending = "不认识的操作", []
        if problem:
            log.write("会话群：%s 的任务板操作没成：%s" % (key, problem))
            self._tell(gid, [key], "没有生效：%s" % problem)
        self._changed()
        self._wake(gid, pending)

    def _task_lead(self, group, key, action, item):
        tasks = group.setdefault("tasks", [])
        if action == "add":
            if len(tasks) >= TASK_LIMIT:
                return "任务板最多 %d 项" % TASK_LIMIT, []
            title = _clip(item.get("title"), 80)
            if not title:
                return "任务没有标题", []
            want = str(item.get("task") or "")
            numbers = [int(_TASK_ID.match(t["id"]).group(1)) for t in tasks if _TASK_ID.match(t["id"])]
            tid = want if _TASK_ID.match(want) and not self._task(group, want) else "T%d" % (max(numbers or [0]) + 1)
            task = {"id": tid, "title": title, "state": "todo", "at": now_ms(), "updatedAt": now_ms()}
            if item.get("detail"):
                task["detail"] = _clip(item["detail"], 1000)
            owner = self._resolve([item["owner"]], group, None) if item.get("owner") else []
            if item.get("owner") and len(owner) != 1:
                return "群里找不到「%s」（任务没有加上）" % item["owner"], []
            if owner:
                task["owner"] = owner[0]
            after = [d for d in item.get("after") or [] if isinstance(d, str) and _TASK_ID.match(d) and d != tid]
            missing = [d for d in after if not self._task(group, d)]
            if missing:
                return "没有任务 %s（任务没有加上）" % "、".join(missing), []
            if after:
                task["after"] = after
            tasks.append(task)
            if want and want != tid:
                self._tell(group["id"], [key], "任务编号 %s 已被占用，「%s」记为 %s" % (want, title, tid))
            return None, self._dispatch(group)
        task = self._task(group, str(item.get("task") or ""))
        if not task:
            return "没有任务 %s" % item.get("task"), []
        if action == "accept":
            if task["state"] in ("done", "dropped"):
                return None, []
            if item.get("note") and not task.get("note"):
                task["note"] = _clip(item["note"], 1000)
            return None, self._finish(group, task)
        if action == "reject":
            if not task.get("owner") or not self._member_of(group, task["owner"]):
                return "%s 没有执行者，先用 group task assign 指派" % task["id"], []
            reason = _clip(item.get("note"), 1000) or "（没写原因）"
            task["state"], task["updatedAt"], task["sent"] = "doing", now_ms(), True
            brief = "【群「%s」· %s 被打回】%s\n原因：%s\n改完后再 %s group task done %s \"交付说明\"。" % (
                group["name"], task["id"], task["title"], reason, self._command_for(task["owner"]), task["id"])
            return None, [self._post(group, [task["owner"]], "%s %s 被打回：%s" % (task["id"], task["title"], reason), "task_reject",
                                     [task["id"], task["title"], reason], brief)]
        if action == "assign":
            owner = self._resolve([item.get("owner")], group, None) if item.get("owner") else []
            if len(owner) != 1:
                return "群里找不到「%s」" % item.get("owner"), []
            if task.get("owner") == owner[0]:
                return None, []
            task["owner"], task["updatedAt"] = owner[0], now_ms()
            if task["state"] in ("doing", "blocked", "review"):
                task["state"] = "todo"   # 换了人：按新执行者重新派
            return None, self._dispatch(group)
        if action == "drop":
            return None, self._drop(group, task, _clip(item.get("note"), 300))
        return "不认识的任务操作 %s" % action, []

    def _drop(self, group, task, reason=""):
        if task["state"] == "dropped":
            return []
        was = task["state"]
        task["state"], task["updatedAt"] = "dropped", now_ms()
        pending = []
        if was in ("doing", "blocked", "review") and task.get("owner") and self._member_of(group, task["owner"]) and task["owner"] != group.get("lead"):
            pending.append(self._post(group, [task["owner"]], "%s %s 已取消" % (task["id"], task["title"]), "task_dropped", [task["id"], task["title"]],
                                      "【群「%s」· %s 已取消】%s%s\n这项不用再做了，停下手上和它有关的工作。" % (
                                          group["name"], task["id"], task["title"], "\n原因：" + reason if reason else "")))
        else:
            self._append(group, self._event("%s %s 已取消" % (task["id"], task["title"]), "task_dropped", [task["id"], task["title"]]))
        # 等着它的任务：不再等（取消的算前置完成）；取消的是最后一项没做完的，剩下的都完成了也算全部完成
        return pending + self._dispatch(group) + ([] if was == "done" else self._all_done(group))

    def _task_progress(self, group, key, is_lead, action, item):
        task = self._task(group, str(item.get("task") or ""))
        if not task:
            return "没有任务 %s" % item.get("task"), []
        if task.get("owner") != key and not is_lead:
            return "%s 不是派给你的" % task["id"], []
        if task["state"] in ("done", "dropped"):
            return "%s 已经%s" % (task["id"], "完成" if task["state"] == "done" else "取消"), []
        who = self._owner_label(group, task.get("owner") or key)
        note = _clip(item.get("note"), 1000)
        task["updatedAt"] = now_ms()
        if action == "start":
            task["state"] = "doing"
            return None, []
        if action == "block":
            task["state"], task["note"] = "blocked", note or "（没写原因）"
            lead = group.get("lead")
            pending = []
            text = "%s %s 受阻：%s" % (task["id"], task["title"], task["note"])
            if lead and lead != key and self._member_of(group, lead):
                brief = "【群「%s」· %s 受阻】%s（%s）\n原因：%s\n可以 group say --to %s 回复它、group task assign %s 换人，或在群里请用户决定。" % (
                    group["name"], task["id"], task["title"], who, task["note"], who, task["id"])
                pending.append(self._post(group, [lead], text, "task_blocked", [task["id"], task["title"], who, task["note"]], brief))
            else:
                self._append(group, self._event(text, "task_blocked", [task["id"], task["title"], who, task["note"]]))
            name, gid = group["name"], group["id"]
            threading.Thread(target=lambda: self.app.server.notify("group", name, text, None, route="group:" + gid), daemon=True).start()
            return None, pending
        # done：交付。负责人自己的、或群里没有负责人了，直接算完成；不然等负责人验收
        task["note"] = note or task.get("note") or ""
        lead = group.get("lead")
        if not lead or lead == key or not self._member_of(group, lead):
            return None, self._finish(group, task)
        task["state"] = "review"
        command = self._command_for(lead)
        brief = "【群「%s」· %s 已交付，等你验收】%s（%s）\n交付说明：%s\n验收通过：%s group task accept %s；要返工：%s group task reject %s \"原因\"。" % (
            group["name"], task["id"], task["title"], who, task["note"] or "（没写）", command, task["id"], command, task["id"])
        return None, [self._post(group, [lead], "%s %s 已交付，等负责人验收" % (task["id"], task["title"]), "task_review",
                                 [task["id"], task["title"], who], brief)]

    def _submit_plan(self, group, item):
        tasks = [t for t in group.get("tasks") or [] if t["state"] == "todo"]
        if not tasks:
            return "任务板上没有待派发的任务：先用 group task add 加任务，再提交计划", []
        note = _clip(item.get("note"), 1000)
        if group.get("confirmPlan") is False:
            group["plan"] = {"state": "approved", "at": now_ms()}
            return None, self._dispatch(group)
        group["plan"] = {"state": "pending", "at": now_ms()}
        if note:
            group["plan"]["note"] = note
        count = str(len(tasks))
        self._append(group, dict(self._event("负责人提交了计划（%s 项任务），等你确认" % count, "plan_pending", [count]), plan=True))
        name, gid = group["name"], group["id"]
        threading.Thread(target=lambda: self.app.server.notify("group", name, "负责人提交了计划（%s 项任务），请确认后派发" % count, None,
                                                               route="group:" + gid), daemon=True).start()
        return None, []

    def _add_agreement(self, group, item):
        text = _clip(item.get("text"), 300)
        if not text:
            return "约定是空的", []
        agreements = group.setdefault("agreements", [])
        if any(a["text"] == text for a in agreements):
            return None, []
        numbers = [int(a["id"][1:]) for a in agreements if a["id"][1:].isdigit()]
        agreements.append({"id": "A%d" % (max(numbers or [0]) + 1), "text": text, "at": now_ms()})
        del agreements[:-AGREEMENT_LIMIT]
        group["rosterRev"] = group.get("rosterRev", 0) + 1   # 下次给各成员投递时带上
        self._append(group, self._event("新约定：%s" % text, "agreement", [text]))
        return None, []

    def _add_invite(self, group, key, item):
        invites = group.setdefault("invites", [])
        if len(invites) >= INVITE_LIMIT:
            return "还有 %d 个拉人请求等用户处理" % len(invites), []
        agent = _clip(item.get("agent"), 40).lower() or "claude-code"
        lead_record = self.app.store.record(key)
        lead_member = self._member_of(group, key) or {}
        source = None
        machine = _clip(item.get("machine"), 80)
        if machine:
            sources = [s for s in list(self.app.store.sources.values()) if (s.name or "").lower() == machine.lower()]
            source = sources[0] if len(sources) == 1 else None
            if not source:
                return "找不到电脑「%s」" % machine, []
        else:
            source = self.app.store.source(key.split("#", 1)[0])
        cwd = _clip(item.get("cwd"), 1024) or lead_member.get("cwd") or (lead_record.snap.get("cwd") if lead_record else "") or ""
        invite = {"id": "i-%d" % now_ms(), "agent": agent, "sourceId": source.id if source else "", "machine": source.name if source else machine,
                  "cwd": cwd, "project": cwd.replace("\\", "/").rstrip("/").rsplit("/", 1)[-1] if cwd else "", "at": now_ms()}
        for field, limit in (("role", 12), ("duty", 120), ("why", 300)):
            if item.get(field):
                invite[field] = _clip(item[field], limit)
        for field in ("model", "effort"):
            if isinstance(item.get(field), str) and item[field]:
                invite[field] = item[field]
        problem = self._seat_problem({"sourceId": invite["sourceId"], "agent": agent, "cwd": cwd})
        if problem:
            return "拉不了这个 agent：%s" % problem, []
        invites.append(invite)
        label = self._invite_label(invite)
        self._append(group, dict(self._event("负责人想拉 %s 进群，等你允许" % label, "invite", [label]), invite=invite["id"]))
        name, gid = group["name"], group["id"]
        threading.Thread(target=lambda: self.app.server.notify("group", name, "负责人想拉 %s 进群，请确认" % label, None, route="group:" + gid),
                         daemon=True).start()
        return None, []

    @staticmethod
    def _invite_label(invite):
        names = {"claude-code": "Claude Code", "codex": "Codex"}
        parts = [names.get(invite["agent"], invite["agent"])] + [x for x in (invite.get("role"), invite.get("machine"), invite.get("project")) if x]
        return " · ".join(parts)

    # MARK: 用户的操作（各端：计划卡片、拉人卡片、任务板）

    def board_request(self, path, gid, body):
        """/api/groups/plan、task、board、invite：返回出错原因，成了返回 None"""
        pending, after = [], None
        with self._lock:
            group = self._group(gid)
            if not group:
                return "会话群不存在"
            if path == "/api/groups/plan":
                plan = group.get("plan") or {}
                if plan.get("state") != "pending":
                    return "没有等待确认的计划"
                if body.get("approve") is True:
                    group["plan"] = {"state": "approved", "at": now_ms()}
                    self._append(group, self._event("你确认了计划，任务开始派发", "plan_ok"))
                    pending = self._dispatch(group)
                else:
                    note = _clip(body.get("note"), 2000)
                    group["plan"] = dict(plan, state="revise")
                    self._append(group, self._event("你对计划提了意见", "plan_revise"))
                    lead = group.get("lead")
                    if lead and note:
                        after = ("对计划的意见：%s\n改好后再用 group plan 提交。" % note, [lead])
            elif path == "/api/groups/task":
                task = self._task(group, str(body.get("task") or ""))
                if not task:
                    return "没有这项任务"
                action = body.get("action")
                if action == "done":
                    if task["state"] != "done":
                        pending = self._finish(group, task)
                elif action == "drop":
                    pending = self._drop(group, task, "用户取消")
                elif action == "reopen":
                    if task["state"] not in ("done", "dropped", "blocked", "review"):
                        return None
                    task["state"], task["updatedAt"] = "todo", now_ms()
                    task["reopen"] = _clip(body.get("note"), 300) or "用户重新打开"
                    self._append(group, self._event("%s %s 重新打开" % (task["id"], task["title"]), "task_reopen", [task["id"], task["title"]]))
                    pending = self._dispatch(group)
                    task.pop("reopen", None)
                else:
                    return "不认识的操作"
            elif path == "/api/groups/board":
                if "confirmPlan" in body:
                    if body["confirmPlan"] is False:
                        group["confirmPlan"] = False
                        pending = self._dispatch(group)
                    else:
                        group.pop("confirmPlan", None)
            elif path == "/api/groups/invite":
                invite = next((x for x in group.get("invites") or [] if x["id"] == body.get("invite")), None)
                if not invite:
                    return "这个请求已经处理过了"
                group["invites"] = [x for x in group["invites"] if x["id"] != invite["id"]]
                label = self._invite_label(invite)
                if body.get("allow") is True:
                    self._append(group, self._event("你允许拉 %s 进群" % label, "invite_ok", [label]))
                    after = ("seat", invite)
                else:
                    self._append(group, self._event("你没有同意拉 %s 进群" % label, "invite_no", [label]))
                    if group.get("lead"):
                        after = ("tell", "用户没有同意拉 %s 进群，请换个办法或在群里问用户。" % label)
            else:
                return "未知的会话群接口"
        self._changed()
        self._wake(gid, pending)
        if after and after[0] == "seat":
            seat = {k: after[1][k] for k in ("agent", "sourceId", "cwd", "role", "duty", "model", "effort") if after[1].get(k)}
            seat.update(self._lead_cap(gid))   # 负责人拉的人：权限不超过负责人
            problem = self._seat_problem(seat) or self._open_seat(gid, seat)
            if problem:
                with self._lock:
                    group = self._group(gid)
                    if group:
                        self._append(group, self._event("%s 未能加入：%s" % (self._invite_label(after[1]), problem), "seat_failed",
                                                        [self._invite_label(after[1]), problem]))
                self._changed()
                return problem
        elif after and after[0] == "tell":
            self._tell(gid, [(self._group(gid) or {}).get("lead")], after[1])
        elif after:
            self._user_says(gid, after[0], after[1])
        return None

    # MARK: 给各端、给 watcher 的

    @staticmethod
    def board_summary(group, out):
        """群摘要里带上任务板（各端画进度条、任务板、计划和拉人卡片）"""
        if group.get("tasks"):
            out["tasks"] = [{k: t[k] for k in ("id", "title", "detail", "owner", "after", "state", "note", "at", "updatedAt") if t.get(k) is not None}
                            for t in group["tasks"]]
        if group.get("agreements"):
            out["agreements"] = [dict(a) for a in group["agreements"]]
        if group.get("plan"):
            out["plan"] = dict(group["plan"])
        out["confirmPlan"] = group.get("confirmPlan") is not False
        if group.get("invites"):
            out["invites"] = [dict(x) for x in group["invites"]]

    @staticmethod
    def board_snapshot(group, row):
        """推给 watcher 的：group task list / info 看任务板，核对编号、谁能操作"""
        if group.get("tasks"):
            row["tasks"] = [{k: t[k] for k in ("id", "title", "owner", "after", "state", "note") if t.get(k)} for t in group["tasks"]]
            for task in row["tasks"]:
                if task.get("note"):
                    task["note"] = task["note"][:300]
        if group.get("agreements"):
            row["agreements"] = [a["text"] for a in group["agreements"]]
        if group.get("plan"):
            row["plan"] = group["plan"].get("state")
        if group.get("confirmPlan") is False:
            row["confirmPlan"] = False

    def board_roster(self, group, member, command):
        """名单说明里关于任务板的几行：负责人怎么用、成员怎么交付，再加群约定"""
        lines = []
        if group.get("lead") == member["key"]:
            lines.append("任务板：拆好的任务用 %s group task add \"标题\" --to 角色 [--after T1,T2] [--detail \"说明\"] 记下（编号 T1、T2……）；"
                         "拆完用 %s group plan \"一句话说明\" 提交%s，之后 Kiteline 按依赖自动把任务派给执行者，前置任务的交付说明会一起带过去。"
                         "成员交付后你验收：group task accept T1 / group task reject T1 \"原因\"；换人 group task assign T1 角色；取消 group task drop T1；"
                         "看任务板 group task list。接口、目录、规范这类全员要守的用 group note \"约定\" 记下。"
                         "缺人时用 group invite agent [--on 电脑] [--cwd 目录] [--role 角色] [--why \"理由\"] 请用户拉人（每次都要用户允许）。"
                         % (command, command, "给用户确认" if group.get("confirmPlan") is not False else "（用户已设为不用确认）"))
        elif group.get("lead"):
            lines.append("派给你的任务做完用 %s group task done 编号 \"交付说明\"，卡住了用 %s group task block 编号 \"原因\"（不用另外发群消息）。" % (command, command))
        if group.get("agreements"):
            lines.append("群约定：")
            lines += ["· " + a["text"] for a in group["agreements"]]
        return lines
