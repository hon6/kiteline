"""Mac 会话群实测。两段同时在线，接力编号要到下一次扫描才认出，期间没有新的群消息。"""
import json
import os
from pathlib import Path
import socket
import sqlite3
import subprocess
import sys
import tempfile
import time
import unittest
import uuid

APP = Path(__file__).resolve().parents[1] / "dist/Kiteline.app/Contents"


@unittest.skipUnless(sys.platform == "darwin" and APP.is_dir(), "先在 Mac 上构建 Kiteline")
class GroupRelayMacTest(unittest.TestCase):
    def launch(self, args, **kw):
        proc = subprocess.Popen(args, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, **kw)

        def stop():
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()

        self.addCleanup(stop)
        return proc

    def session(self, project):
        cwd = self.root / project
        cwd.mkdir()
        sid = str(uuid.uuid4())
        holder = self.launch(["/bin/sleep", "100"])
        folder = self.root / "projects" / "".join(c if c.isalnum() else "-" for c in str(cwd))
        folder.mkdir(parents=True)
        rows = [dict(type="ai-title", aiTitle=project, sessionId=sid),
                dict(type="user", cwd=str(cwd), timestamp=time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime()),
                     message=dict(role="user", content="test"))]
        (folder / (sid + ".jsonl")).write_text("".join(json.dumps(row) + "\n" for row in rows))
        rec = dict(pid=holder.pid, sessionId=sid, cwd=str(cwd), name=project, status="idle", entrypoint="claude-vscode",
                   kind="interactive", startedAt=self.now, updatedAt=self.now, statusUpdatedAt=self.now)
        (self.root / "sessions" / ("%d.json" % holder.pid)).write_text(json.dumps(rec))
        return sid

    def test_adoption_updates_watcher(self):
        temp = tempfile.TemporaryDirectory(dir="/tmp")
        self.addCleanup(temp.cleanup)
        self.root = root = Path(temp.name).resolve()
        self.now = int(time.time() * 1000)
        cfg, data = root / "config", root / "data"
        for path in [cfg, data, root / "sessions", root / "bin", root / "claude", root / "home"]:
            path.mkdir()
        old, new, peer = self.session("source"), self.session("target"), self.session("other")
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        source = dict(id="local", name="Local", kind="local", remoteWatcherPath=str(root / "bin/ccpulse-watch.py"))
        mobile = dict(enabled=False, port=port, bindAddress="127.0.0.1", installAgentSkill=False,
                      installTestSkill=False, installTodoSkill=False, installOpenCodePlugin=False)
        (cfg / "config.json").write_text(json.dumps(dict(sources=[source], mobile=mobile, connectOnLaunch=True)))
        members = [dict(key="local#" + sid, title="member", machine="old", joinedAt=self.now, briefed=True) for sid in [old, peer]]
        team = dict(id="g-b0b0b0", name="Demo", autoName=False, createdAt=self.now, updatedAt=self.now,
                    lead=members[0]["key"], messages=[], members=members)
        # 模拟退出时还在排队、期间被另一台电脑取消或送达的两条同文消息。
        with sqlite3.connect(data / "agent-queue.sqlite") as db:
            db.execute("CREATE TABLE queues (scope TEXT PRIMARY KEY, items TEXT NOT NULL)")
            db.execute("CREATE TABLE receipts (seq INTEGER PRIMARY KEY AUTOINCREMENT, qid TEXT UNIQUE, state TEXT, at INTEGER)")
            for status in ("sent", "cancelled"):
                qid = "kq-" + status
                key = members[1]["key"]
                team["messages"].append(dict(id="m-" + status, ts=self.now, text="same", fromTitle="User",
                                             states={key: "pending"}, queueIDs={key: qid}, **{"from": "me"}))
                db.execute("INSERT INTO receipts(qid,state,at) VALUES (?,?,?)", (qid, status, self.now // 1000))
        db.close()
        (cfg / "groups.json").write_text(json.dumps({"groups": [team]}))
        seg = {"agent": "claude-code", "at": self.now, "prompt": "sample", "sourceId": "local",
               "cwd": str(root / "target"), "from": "codex"}
        (cfg / "relay.json").write_text(json.dumps({"chains": {members[0]["key"]: {"title": "source", "segs": [seg]}}}))
        env = dict(os.environ, HOME=str(root / "home"), CCPULSE_CONFIG_DIR=str(cfg), CCPULSE_DRY_RUN="1",
                   CCPULSE_SESSIONS_DIR=str(root / "sessions"), CCPULSE_DATA_DIR=str(data), CLAUDE_CONFIG_DIR=str(root / "claude"),
                   CODEX_HOME=str(root / "codex"), DSH_HOME=str(root / "dsh"), CCPULSE_PROMA_DIR=str(root / "proma"),
                   XDG_CONFIG_HOME=str(root / "xdg-conf"), XDG_DATA_HOME=str(root / "xdg-data"))
        app = self.launch([str(APP / "MacOS/Kiteline"), "--selftest-exit", "65"], env=env)
        observed = []
        for _ in range(120):
            time.sleep(0.35)
            self.assertIsNone(app.poll())
            try:
                owners = json.loads((data / "groups.json").read_text())["owners"]
                saved = next(g for o in owners.values() for g in o["items"] if g["id"] == team["id"])
            except (FileNotFoundError, ValueError, StopIteration):
                continue
            m = saved["members"][0]
            if m["live"] and (not observed or observed[-1] != m["sessionId"]):
                observed.append(m["sessionId"])
                if observed[-1] == new:
                    break
        self.assertEqual(observed, [old, new])
        self.assertEqual((m["key"], m["machine"], m["project"]), (members[0]["key"], "Local", "target"))

        def group(sid, *args):
            return subprocess.check_output([sys.executable, str(APP / "Resources/ccpulse-watch.py"), "group", *args,
                                            "--session", sid], env=env, encoding="utf-8", timeout=10)

        self.assertIn("Demo", group(new, "info"))
        self.assertNotIn("Demo", group(old, "info"))
        self.assertEqual(m["title"], "source")
        # 只操作隔离实例的临时群。按界面上的原会话标题点名，确认接手者收到且能回复。
        # 旧名单点过名，收到 outbox 时成员已退群。后面一条正常定向消息用来确认这一批已经处理。
        (data / "outbox").mkdir(exist_ok=True)
        with (data / "outbox" / (peer + ".jsonl")).open("a") as f:
            f.write(json.dumps(dict(kind="group", ts=int(time.time() * 1000), group=team["id"],
                                    text="private", to=["local#removed"])) + "\n")
        group(peer, "say", "question", "--to", "source")

        def received(text):
            for _ in range(70):
                time.sleep(0.2)
                saved = json.loads((cfg / "groups.json").read_text())["groups"][0]
                for msg in saved["messages"]:
                    if msg["text"] == text and "sent" in (msg.get("states") or {}).values():
                        return msg
            self.fail("群消息未送达：" + text)

        self.assertEqual(received("question")["states"], {"local#" + old: "sent"})
        log = (cfg / "ccpulse.log").read_text()
        restored = json.loads((cfg / "groups.json").read_text())["groups"][0]["messages"]
        self.assertFalse(any(m["text"] == "private" for m in restored))
        self.assertIn("收件成员已失效", log)
        self.assertEqual(restored[0]["states"][members[1]["key"]], "sent")
        self.assertEqual(restored[1]["states"][members[1]["key"]], "failed")
        self.assertEqual(restored[1]["notes"][members[1]["key"]], "已取消")
        self.assertNotIn("same", log)
        self.assertIn("[dry-run] 投递到 target", log)
        self.assertNotIn("[dry-run] 投递到 source", log)
        group(new, "say", "reply", "--to", "other")
        reply = received("reply")
        self.assertEqual((reply["from"], reply["fromTitle"]), ("local#" + old, "source"))
        self.assertEqual(reply["states"], {"local#" + peer: "sent"})


if __name__ == "__main__":
    unittest.main()
