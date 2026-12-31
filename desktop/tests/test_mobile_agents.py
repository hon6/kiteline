"""手机接口到各家 Agent 的路由回归。运行 python desktop/tests/test_mobile_agents.py。

用真实的电脑端会话列表、手机登记、路由和投递代码，模拟 watcher 回执。
不启动网络监听、真实 Agent 或桌面按键。插件自身的协议和终端交互另测。
"""
import json
import os
from pathlib import Path
import sys
import tempfile
import time
from urllib.parse import quote
from unittest.mock import patch

DESKTOP = Path(__file__).resolve().parents[1]


def capabilities(platform):
    full = ["view", "reply", "answer", "approve", "interrupt"]
    for agent in ("codex", "opencode", "deepseek-harness", "claude-code"):
        yield agent, "cli", full
    yield "claude-code", "vscode", full
    yield "codex", "vscode", ["view", "reply"]
    if platform == "windows":
        yield "codex", "desktop", ["view", "reply"]
        yield "deepseek-harness", "desktop", full
    yield "proma", "desktop", ["view"]
    for path in sorted((DESKTOP.parent / "plugins").glob("*/plugin.json")):
        manifest = json.loads(path.read_text(encoding="utf-8"))
        for form, spec in manifest["support"].get(platform, {}).items():
            if "view" in spec["abilities"]:
                yield manifest["id"], form, spec["abilities"]


def verify(home):
    from kiteline import app
    from kiteline.httpd import Request

    platform = "windows" if sys.platform == "win32" else "linux"
    cases = list(capabilities(platform))
    assert len(cases) > 5, "没有读到外置插件"
    host = app.App()
    source = app.LocalSource({"id": "local", "name": "QA", "kind": "local"}, lambda *_: None, lambda *_: None)
    source.state = "live"
    host.store.add_source(source)
    calls = []

    def watcher(payload, timeout=None):
        cmd = payload["cmd"]
        sid = payload.get("sessionId")
        if cmd == "machine_info":
            return {"claude": {"forms": {}}}
        if cmd == "plugins":
            return {"plugins": [{"id": a} for a in sorted({a for a, _, _ in cases} - {"claude-code"})]}
        if cmd == "history":
            return {"items": [{"t": "text", "id": "1", "text": sid}]}
        if cmd in ("agent_send", "agent_key", "agent_answer", "agent_queue", "bridge"):
            calls.append((cmd, sid))
            if cmd == "bridge":
                return {"ok": True, "bridged": True}
            if cmd == "agent_send" and payload.get("text") == "busy":
                return {"ok": True, "later": True, "qid": "kq-" + sid}
            if cmd == "agent_queue":
                assert payload["qid"] == "kq-" + sid
                queue_actions.append(payload["action"])
        return {"ok": True}

    source.request = watcher
    def snapshot(agent, form, ops):
        sid = agent + "-" + form
        entry = {"claude-code": "claude-" + form, "deepseek-harness": "dsh",
                 "opencode": "opencode", "proma": "proma"}.get(agent, sid)
        snap = dict(sessionId=sid, agent=agent, entrypoint=entry, name=agent, title=agent, cwd=home,
                    startedAt=int(time.time() * 1000), activity="idle", bridge=agent == "claude-code",
                    readOnly="reply" not in ops)
        if agent == "codex":
            snap["agentOptions"] = {"model": "qa-" + form, "effort": "high"}
            if form == "cli":
                snap.update(entrypoint="codex", caps=["model", "mode", "goal", "goal-pause"])
            else:
                # 模拟装有 CLI 的电脑。Windows 上不能从编辑器复制到终端。
                snap["caps"] = [] if platform == "windows" else ["codex-fork"]
        return snap

    host.store.apply_snapshots(source, [snapshot(*case) for case in cases])

    def request(path, body=None):
        req = Request("POST" if body is not None else "GET", "/api/" + path,
                      {"x-ccp-token": token, "content-type": "application/json"},
                      json.dumps(body).encode() if body is not None else b"", "127.0.0.1")
        response = host.server.route(req)
        assert response.status == 200, (path, response.status)
        return json.loads(response.body)

    token = host.new_link_token()
    token = request("devices/register", {"name": "QA phone"})["token"]
    # 关闭后旧编号恢复，核对手机 → 主机 → watcher 两次传递都没有丢设置。
    source.features.update(("hosted_opts", "hosted_agents"))
    launched = []
    def resume_watcher(payload, timeout=None):
        if payload["cmd"] == "session_info":
            return {"session": {"agent": "codex", "cwd": home}}
        if payload["cmd"] == "hosted_start":
            launched.append(payload)
            return {"submitted": True, "sessionId": payload["sessionId"]}
        return watcher(payload, timeout)
    launch = {"model": "qa-model", "mode": "workspace", "effort": "ultra"}
    with patch.object(source, "request", resume_watcher), patch.object(app.editor_windows, "settle"):
        reply = request("resume?key=local%23old-codex", {"text": "continue", "launch": launch, "submit": True})
        assert len(launched) == 1 and launched[0]["agent"] == "codex" and launched[0]["sessionId"] == "old-codex"
        assert launched[0].get("launch") == launch and reply.get("launched"), "Codex 恢复时未带上设置"
    rows = {row["sessionId"]: row for row in request("state")["sessions"]}
    assert len(rows) == len(cases)
    for agent, form, ops in cases:
        sid = agent + "-" + form
        row = rows[sid]
        assert row["agent"] == agent and row["canReply"] == ("reply" in ops), sid
        if agent == "codex":
            assert row["entrypoint"] == ("codex" if form == "cli" else sid), sid
            assert row["agentOptions"] == {"model": "qa-" + form, "effort": "high"}, sid
            expected = {"model", "mode", "goal", "goal-pause"} if form == "cli" else (
                {"codex-fork"} if platform != "windows" else set())
            assert set(row["caps"]) == expected | {"term"}, (sid, row["caps"])
        suffix = "?key=" + quote(row["key"])
        assert request("history" + suffix)["items"][0]["text"] == sid, sid
        assert request("agent-info" + suffix)["plugin"]["id"] == agent, sid
        if "reply" not in ops:
            assert row["readOnly"], sid
            continue

        def deliver(action, body):
            before = len(calls)
            result = request(action + suffix, body)
            cmd = "bridge" if agent == "claude-code" else "agent_" + action
            assert result["ok"] and calls[before:] == [(cmd, sid)], (sid, action, calls[before:])
            return result

        # 故意在不同会话复用 cid，只应在同一会话内去重。
        message = {"text": sid, "submit": True, "cid": "retry"}
        deliver("send", message)
        count = len(calls)
        assert request("send" + suffix, message)["duplicate"] and len(calls) == count, sid
        if agent == "claude-code":  # Claude 的按键与确认由 plugin_matrix 的真实进程测试
            continue
        queued = deliver("send", {"text": "busy", "submit": True})
        assert queued["later"] and queued["qid"] == "kq-" + sid, sid
        queue_actions = []
        for op in ({"action": "hold", "on": True}, {"action": "edit", "text": "updated"},
                   {"action": "move", "dir": -1}, {"action": "delete"}):
            deliver("queue", dict(op, id=queued["qid"]))
        assert queue_actions == ["hold", "edit", "move", "delete"], sid
        if "approve" in ops:
            for key in ("1", "2"):
                deliver("key", {"key": key})
        if "answer" in ops:
            deliver("answer", {"answers": [{"question": "Q", "picked": ["Y"]}]})
        if "interrupt" in ops:
            deliver("key", {"key": "escape"})
    print("通过 %d 个 Agent，%d 种会话，%d 次投递" % (len({a for a, _, _ in cases}), len(rows), len(calls)))


if __name__ == "__main__":
    sys.path.insert(0, str(DESKTOP))
    with tempfile.TemporaryDirectory() as root:
        os.environ.update(HOME=root, USERPROFILE=root, KITELINE_CONFIG_DIR=root, CCPULSE_DATA_DIR=root,
                          CLAUDE_CONFIG_DIR=root, CODEX_HOME=root, XDG_CONFIG_HOME=root, APPDATA=root, LOCALAPPDATA=root)
        Path(root, "config.json").write_text(json.dumps({"sources": [], "mobile": {
            "remoteEnabled": False, "mpEnabled": False, "installAgentSkill": False}}), encoding="utf-8")
        from kiteline import delivery
        with patch.object(delivery, "DRY_RUN", False), patch.object(delivery, "_backend", side_effect=AssertionError):
            verify(root)
