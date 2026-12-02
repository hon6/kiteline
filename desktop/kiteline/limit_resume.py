"""额度用完后的接续（同 Mac 版 LimitResume.swift）：
会话因为订阅额度用完停下（watcher 认出的 error.kind = limit，带恢复时间 resetAt），
  · 默认到恢复时间过一分钟自动发「继续」（设置里能关；每个会话能单独取消 / 改成现在就继续）；
  · 或者移交给另一家 agent：在同一台电脑、同一个项目里后台开它，watcher 先把原会话里用户说的话和 agent 的回复写成交接文件，
    新 agent 先读交接文件、检查目录、git 状态和测试，再接着做。
不碰任何 agent 的凭证和登录：只是到点往会话里发一句话、或者开一个新会话。"""

import json
import threading
import time

from . import config, delivery, log

AFTER_RESET_MS = 60 * 1000   # 恢复时间过一分钟再发：服务端的额度窗口不一定准点放开
STALE_MS = 30 * 60 * 1000    # 第一次看到时已经过了恢复时间半小时以上的，不自动继续
CONTINUE_TEXT = "继续"
HANDOFF_PROMPT = ("接手一项做到一半的工作：上一个 agent（%s）在这个项目里做到一半，额度用完停下了。"
                  "交接文件 {handoff} 里是用户说过的话和它的回复（用户看得到的那些）。"
                  "先读交接文件，再检查目录现状、git status 和测试，确认已经做到哪一步、哪些改动是它留下的；"
                  "然后接着把用户的要求做完。不要撤掉或覆盖已有的改动，拿不准的先问用户。")


class LimitResume:
    def __init__(self, app):
        self.app = app
        self._lock = threading.RLock()
        self._file = config.path("limit-resume.json")
        data = config.read_json(self._file, {})
        data = data if isinstance(data, dict) else {}
        self.on = data.get("on", True) is not False
        self.items = {k: v for k, v in (data.get("items") or {}).items() if isinstance(v, dict)}
        self._timer = None

    def start(self):
        def loop():
            while True:
                time.sleep(15)
                try:
                    self.scan()
                except Exception as exc:  # noqa: BLE001
                    log.write("额度接续：检查出错 %s" % exc)
        threading.Thread(target=loop, daemon=True, name="limit-resume").start()

    def _save(self):
        with self._lock:
            data = {"on": self.on, "items": self.items}
        config.write_private(self._file, json.dumps(data, ensure_ascii=False))

    @staticmethod
    def _limit(record):
        """会话停在额度用完上：返回恢复时间（毫秒），否则 None"""
        error = record.snap.get("error") or {}
        if record.activity != "idle" or error.get("kind") != "limit":
            return None
        reset = error.get("resetAt")
        return float(reset) if reset else None

    def scan(self):
        """看一遍：新停在额度上的排上（开着自动继续时），到点的发「继续」，已经不停在额度上的（你说过话了、会话关了）撤掉"""
        now = time.time() * 1000
        due, changed = [], False
        with self.app.store.lock:
            records = {r.key: r for r in self.app.store.records}
        with self._lock:
            for key in list(self.items):
                record = records.get(key)
                reset = self._limit(record) if record else None
                if reset is None or reset != self.items[key].get("resetAt"):
                    self.items.pop(key)   # 不停在这次额度上了（你说过话了、又跑起来了、会话关了）
                    changed = True
            for key, record in records.items():
                reset = self._limit(record)
                if reset is None or key in self.items:
                    continue
                # 第一次看到时恢复时间早就过了（电脑刚开机、Kiteline 刚启动看到的旧错误）：不自动发，免得一开机把一堆旧会话都叫起来
                fresh = now < reset + STALE_MS
                self.items[key] = {"resetAt": reset, "at": reset + AFTER_RESET_MS, "state": "waiting" if self.on and fresh else "off"}
                changed = True
            for key, item in self.items.items():
                if item.get("state") == "waiting" and now >= item["at"]:
                    item["state"] = "sent"
                    due.append(key)
                    changed = True
        if changed:
            self._save()
        for key in due:
            self._continue(key, records.get(key))
        if changed:
            self.app.server.publish_state()   # 会话列表里的「到点自动继续」跟着变

    def _continue(self, key, record):
        if not record:
            return
        source = self.app.store.source(record.source_id)
        log.write("额度接续：「%s」额度已恢复，自动发「继续」" % record.snap.get("name"))
        threading.Thread(target=lambda: delivery.send(CONTINUE_TEXT, [], record, source, True, self.app.server.siblings(record)),
                         daemon=True).start()

    def payload_for(self, key):
        """会话列表里的一项带上：{at, state}（waiting 到点自动继续 / off 没排 / sent 已发 / handoff 已移交）"""
        with self._lock:
            item = self.items.get(key)
            return {"at": item["at"], "state": item["state"], **({"to": item["to"]} if item.get("to") else {})} if item else None

    # MARK: 接口 /api/limit-resume

    def handle(self, method, body):
        status, out = self._handle(method, body)
        if method != "GET" and status == 200:
            self.app.server.publish_state()   # 会话列表里的额度条跟着变
        return status, out

    def _handle(self, method, body):
        if method == "GET":
            self.scan()
            with self._lock:
                return 200, {"ok": True, "on": self.on, "items": [dict(v, key=k) for k, v in self.items.items()]}
        body = body or {}
        if isinstance(body.get("on"), bool):
            with self._lock:
                self.on = body["on"]
                for item in self.items.values():
                    if item.get("state") in ("waiting", "off"):
                        item["state"] = "waiting" if self.on else "off"
            self._save()
            return 200, {"ok": True, "on": self.on}
        key, action = str(body.get("key") or ""), body.get("action")
        self.scan()
        record = self.app.store.record(key)
        with self._lock:
            item = self.items.get(key)
        if not record or not item:
            return 400, {"ok": False, "error": "这个会话没有停在额度上"}
        if action in ("cancel", "schedule"):
            with self._lock:
                item["state"] = "off" if action == "cancel" else "waiting"
            self._save()
            return 200, {"ok": True, "item": dict(item, key=key)}
        if action == "now":
            with self._lock:
                item["state"] = "sent"
            self._save()
            self._continue(key, record)
            return 200, {"ok": True, "item": dict(item, key=key)}
        if action == "handoff":
            agent = str(body.get("agent") or "")
            problem = self._handoff(record, agent)
            if problem:
                return 400, {"ok": False, "error": problem}
            with self._lock:
                item["state"], item["to"] = "handoff", agent
            self._save()
            return 200, {"ok": True, "item": dict(item, key=key)}
        return 400, {"ok": False, "error": "不认识的操作"}

    def _handoff(self, record, agent):
        """在同一台电脑、同一个项目里后台开另一家 agent，watcher 先写好交接文件。返回出错原因"""
        from .app import agent_failure, launch_hosted
        source = self.app.store.source(record.source_id)
        cwd = record.snap.get("cwd") or ""
        sid = record.snap.get("sessionId") or record.key.split("#", 1)[-1]
        mine = record.snap.get("agent") or "claude-code"
        if not agent or agent == mine:
            return "请选择另一家 agent"
        if not source or not cwd:
            return "找不到会话所在的电脑或项目"
        if "handoff" not in (getattr(source, "features", None) or ()) and not delivery.DRY_RUN:
            return "该电脑上的 Kiteline 组件版本较旧，请更新后重试"
        name = record.snap.get("agentName") or {"claude-code": "Claude Code"}.get(mine, mine)
        prompt = HANDOFF_PROMPT % name
        extra = {"handoffFrom": sid, "handoffAgent": mine}
        if delivery.DRY_RUN:
            log.write("[dry-run] 额度移交：%s:%s 交给 %s（交接自 %s）：%s" % (getattr(source, "name", ""), cwd, agent, sid, prompt))
            return None
        result, reason = launch_hosted(cwd, prompt, True, None, source, None if agent == "claude-code" else agent, extra=extra)
        if not result:
            return agent_failure(reason) or "未能在后台启动"
        log.write("额度接续：「%s」移交给 %s（%s）" % (record.snap.get("name"), agent, result.get("sessionId")))
        return None
