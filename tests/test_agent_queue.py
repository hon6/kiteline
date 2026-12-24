"""Kiteline 队列：真实电脑端投递 + watcher，插件边界使用可控制的回执。"""
import importlib.util
import json
from pathlib import Path
import sqlite3
import sys
import tempfile
import threading
import time
import unittest
from types import SimpleNamespace
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "desktop"))
from kiteline import delivery

spec = importlib.util.spec_from_file_location("watcher", ROOT / "watcher/kiteline-watch.py")
W = importlib.util.module_from_spec(spec)
spec.loader.exec_module(W)


class AgentQueueTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        for obj, key, value in [(W, "DATA_DIR", temp.name), (W, "emit", Mock()), (delivery, "DRY_RUN", False)]:
            m = patch.object(obj, key, value)
            m.start()
            self.addCleanup(m.stop)
        self.plugins = Mock()
        self.plugins.handle.return_value = {"message": "sent"}
        self.snap = dict(agent="codex", sessionId="s1", activity="busy", cwd=temp.name,
                         entrypoint="codex-vscode", queueSend=True)
        self.record = SimpleNamespace(kind="local", snap=self.snap, key="local#s1")
        self.restart()

    def restart(self):
        self.w = W.Watcher(self.plugins)
        self.w.sessions["s1"] = self.snap
        self.w.live = {"s1"}
        self.w.agents["s1"] = self.snap["agent"]
        self.source = SimpleNamespace(request=lambda req, timeout: self.w.handle(req))

    def send(self, text):
        return delivery.send(text, [], self.record, self.source, True, 0)

    def act(self, qid, action, **kwargs):
        return delivery.queue(action, qid, kwargs.get("text"), kwargs.get("dir"), self.record, self.source, on=kwargs.get("on"))

    def rows(self):
        self.w.agent_queue.annotate([self.snap])
        return [q["text"] for q in self.snap.get("queue", [])]

    def test_vscode_priority_then_idle(self):
        a, b = self.send("first"), self.send("second")
        self.assertTrue(a["later"] and a["qid"] != b["qid"])
        self.assertEqual(self.rows(), ["first", "second"])
        self.assertTrue(self.act(b["qid"], "now")["later"])
        self.assertEqual(self.rows(), ["second", "first"])
        self.plugins.handle.assert_not_called()
        self.snap["activity"] = "idle"
        self.rows()
        W.emit.assert_called_once_with({"event": "agent_queue_ready", "sessionId": "s1", "qid": b["qid"]})
        self.act(a["qid"], "flush")  # 过期的顺序
        self.plugins.handle.assert_not_called()
        self.assertTrue(self.act(b["qid"], "flush").ok)
        self.assertEqual(self.rows(), ["first"])
        self.assertTrue(self.act(b["qid"], "now")["gone"])
        self.act(a["qid"], "flush")  # 刚发出，不在同一个空闲快照里再发第二条
        self.plugins.handle.assert_called_once()
        self.assertEqual(self.plugins.handle.call_args[0][1]["text"], "second")

    def test_vscode_native_handoff(self):
        # Kiteline 排队时不写 Codex 的队列。模拟扩展在第一次轮询时取走消息。
        db = sqlite3.connect(str(Path(W.DATA_DIR) / "queue_1.sqlite"))
        self.addCleanup(db.close)
        db.execute("CREATE TABLE queued_items (id TEXT PRIMARY KEY, thread_id TEXT, payload_json TEXT,"
                   "queue_order INTEGER, created_at_ms INTEGER, updated_at_ms INTEGER)")
        taken = []

        def consume(_):
            with db:
                taken.extend(db.execute("SELECT thread_id, payload_json FROM queued_items"))
                db.execute("DELETE FROM queued_items")

        with patch.object(W, "CODEX_HOME", W.DATA_DIR):
            codex = W.CodexPlugin()
            codex.queued = {"s1": self.snap}
            self.plugins = W.AgentPlugins(plugins=[codex], off=[])
            self.restart()
            qid = self.send("original")["qid"]
            self.assertTrue(self.act(qid, "now")["later"])
            self.assertTrue(self.act(qid, "edit", text="corrected").ok)
            self.assertEqual(db.execute("SELECT COUNT(*) FROM queued_items").fetchone()[0], 0)
            self.snap.update(activity="idle")
            with patch.object(codex, "_terminal", return_value=None), \
                    patch.object(W, "time", SimpleNamespace(time=time.time, sleep=consume)):
                self.assertTrue(self.act(qid, "flush").ok)
            self.assertEqual(self.rows(), [])
        self.assertEqual(len(taken), 1)
        self.assertEqual(taken[0][0], "s1")
        self.assertEqual(json.loads(taken[0][1])["UserInput"]["content"][0]["text"], "corrected")

    def native_fixture(self, marker="turn_aborted"):
        path = Path(W.DATA_DIR) / "rollout.jsonl"
        path.write_text(json.dumps({"type": marker}) + "\n" + "x" * 310000)
        self.snap["transcriptPath"] = str(path)
        db = sqlite3.connect(str(Path(W.DATA_DIR) / "queue_1.sqlite"))
        self.addCleanup(db.close)
        db.execute("CREATE TABLE queued_items (id TEXT PRIMARY KEY, thread_id TEXT, payload_json TEXT,"
                   "queue_order INTEGER, created_at_ms INTEGER, updated_at_ms INTEGER)")
        codex = W.CodexPlugin()
        for m in (patch.object(W, "CODEX_HOME", W.DATA_DIR), patch.object(W, "CODEX_QUEUE_WAIT", 0),
                  patch.object(codex, "_terminal", return_value=None)):
            m.start()
            self.addCleanup(m.stop)
        codex.queued = {"s1": self.snap}
        self.plugins = W.AgentPlugins(plugins=[codex], off=[])
        self.restart()
        return db

    def sync(self, *ids, cancel=False):
        return self.w.handle(dict(cmd="agent_queue_sync", qids=list(ids), cancel=cancel))["results"]

    def test_long_turn_state(self):
        path = Path(W.DATA_DIR) / "rollout.jsonl"
        for marker, state in [("task_started", "open"), ("task_complete", "done"), ("turn_aborted", "aborted")]:
            # 标记位于两个 4MB 读取块之间。
            path.write_bytes(json.dumps({"type": marker}).encode() + b"x" * (4 * 1024 * 1024 - 7))
            self.assertEqual(W.codex_rollout_turn_state(str(path)), state)

    def test_codex_delayed_native_send(self):
        db = self.native_fixture("task_started")
        qid = self.send("queued")["qid"]
        self.snap.update(activity="idle")
        self.assertTrue(self.act(qid, "flush")["later"])
        self.restart()
        for _ in range(2):
            self.assertEqual(self.rows(), ["queued"])
            self.assertTrue(self.act(qid, "flush").ok)
        self.assertEqual(self.sync(qid), {qid: "pending"})
        self.assertEqual(db.execute("SELECT count(*) FROM queued_items").fetchone()[0], 1)
        self.assertFalse(self.act(qid, "now").ok)
        with db:
            db.execute("DELETE FROM queued_items")
        self.assertEqual(self.rows(), [])
        self.assertEqual(self.sync(qid), {qid: "sent"})

    def test_edit_and_move_after_codex_defers(self):
        db = self.native_fixture()
        self.snap.update(activity="idle")
        first = self.send("first")["qid"]
        self.assertTrue(self.act(first, "hold").ok)
        self.assertEqual(db.execute("SELECT count(*) FROM queued_items").fetchone()[0], 0)
        self.assertTrue(self.act(first, "edit", text="edited").ok)
        self.assertEqual(self.rows(), ["edited"])
        self.assertTrue(self.act(first, "flush")["later"])
        second = self.send("second")["qid"]
        self.assertTrue(self.act(second, "move", dir=-1).ok)
        self.assertEqual(self.rows(), ["second", "edited"])
        self.assertEqual(db.execute("SELECT count(*) FROM queued_items").fetchone()[0], 0)
        self.assertTrue(self.act(second, "flush")["later"])
        with db:
            db.execute("DELETE FROM queued_items")
        self.assertTrue(self.act(second, "edit", text="too late").get("gone"))
        self.assertEqual(self.rows(), ["edited"])

    def test_codex_cancel_native(self):
        db = self.native_fixture()
        self.snap.update(activity="idle")
        result = self.send("same")
        self.assertTrue(result["later"])
        self.assertIn("暂停", result["message"])
        qid = result["qid"]
        with db:
            db.execute("INSERT INTO queued_items SELECT 'other',thread_id,payload_json,1,1,1 FROM queued_items")
        self.assertEqual(self.rows(), ["same"])
        self.assertEqual(self.sync(qid, cancel=True), {qid: "cancelled"})
        self.assertEqual(self.rows(), [])
        self.assertEqual(db.execute("SELECT id FROM queued_items").fetchall(), [("other",)])
        self.assertEqual(self.sync(qid), {qid: "cancelled"})
        next_id = self.send("second")["qid"]
        self.assertTrue(self.act(next_id, "delete").ok)
        self.assertEqual(self.sync(next_id), {next_id: "cancelled"})

    def test_cancel_closed_session_and_reconnect(self):
        ids = [self.send("duplicate")["qid"] for _ in range(3)]
        self.w.live.clear()
        self.assertEqual(self.sync(*ids[:2], cancel=True), {qid: "cancelled" for qid in ids[:2]})
        self.rows()
        W.emit.reset_mock()
        self.rows()
        W.emit.assert_not_called()
        self.assertEqual(self.sync(*ids), {ids[0]: "cancelled", ids[1]: "cancelled", ids[2]: "pending"})
        self.assertEqual([q["id"] for q in self.snap["queue"]], ids[2:])

    def test_receipt_expired_after_long_disconnect(self):
        old, waiting = [self.send("same")["qid"] for _ in range(2)]
        self.act(old, "delete")
        future = time.time() + 15 * 86400
        with patch.object(W, "time", SimpleNamespace(time=lambda: future)):
            self.act(self.send("new")["qid"], "delete")
        self.assertEqual(self.sync(old, waiting), {old: "unknown", waiting: "pending"})
        self.assertEqual(self.rows(), ["same"])
        self.plugins.handle.assert_not_called()

    def test_claim_blocks_cancellation(self):
        qid = self.send("claimed")["qid"]
        self.snap["activity"] = "idle"
        def sending(*args):
            self.assertEqual(self.sync(qid, cancel=True), {qid: "pending"})
            return {"message": "ok"}
        self.plugins.handle.side_effect = sending
        self.assertTrue(self.act(qid, "flush").ok)
        self.assertEqual(self.sync(qid), {qid: "sent"})

    def test_untracked_plugin_later_is_not_sent_or_retried(self):
        qid = self.send("later")["qid"]
        self.snap["activity"] = "idle"
        self.plugins.handle.return_value = {"later": True}
        self.assertTrue(self.act(qid, "flush")["later"])
        self.assertEqual(self.sync(qid), {qid: "unknown"})
        self.assertEqual(self.rows(), [])
        self.plugins.handle.assert_called_once()

    def test_edit_hold_delete_restart(self):
        a, b = [self.send("same")["qid"] for _ in range(2)]
        self.act(b, "move", dir=-1)
        self.act(b, "hold")
        self.restart()
        self.snap["activity"] = "idle"
        self.rows()
        W.emit.assert_not_called()
        self.act(b, "flush")
        self.plugins.handle.assert_not_called()
        self.act(b, "edit", text="edited")
        self.assertEqual(self.rows(), ["edited", "same"])
        self.act(a, "delete")
        self.assertEqual(self.rows(), ["edited"])
        self.act(b, "flush")
        self.assertEqual(self.plugins.handle.call_args[0][1]["text"], "edited")
        self.assertEqual(self.rows(), [])

    def test_waiting_and_images(self):
        self.snap.update(activity="waiting", queueSend=False)
        reply = self.w.handle(dict(cmd="agent_send", kitelineQueue=True, sessionId="s1", text="qa", images=["qa.png"]))
        self.assertTrue(self.act(reply["qid"], "now")["later"])
        self.plugins.handle.assert_not_called()
        self.snap.update(activity="busy")
        self.act(reply["qid"], "now")
        self.assertEqual(self.plugins.handle.call_args[0][1]["images"], ["qa.png"])

    def test_queue_receipts_survive_restart(self):
        a, b = [self.send("same")["qid"] for _ in range(2)]
        self.act(b, "delete")
        self.snap["activity"] = "idle"
        self.plugins.handle.side_effect = RuntimeError("uncertain")
        self.act(a, "flush")
        self.rows()
        W.emit.assert_called_once_with({"event": "agent_queue_results", "results": {a: "retry", b: "cancelled"}})
        W.emit.reset_mock()
        self.rows()
        W.emit.assert_not_called()
        self.plugins.handle.side_effect = None
        self.assertTrue(self.act(a, "now").ok)
        self.restart()
        self.assertEqual(self.rows(), [])
        W.emit.assert_called_once_with({"event": "agent_queue_results", "results": {a: "sent", b: "cancelled"}})

    def test_two_hosts(self):
        self.snap["queueSend"] = False
        qid = self.send("once")["qid"]
        entered, release = threading.Event(), threading.Event()

        def slow(*args):
            entered.set()
            release.wait(5)
            return {"message": "sent"}

        self.plugins.handle.side_effect = slow
        thread = threading.Thread(target=self.act, args=(qid, "now"))
        thread.start()
        try:
            self.assertTrue(entered.wait(3))
            self.restart()
            self.assertFalse(self.act(qid, "now").ok)
            self.assertFalse(self.act(qid, "delete").ok)
        finally:
            release.set()
            thread.join(5)
        self.plugins.handle.assert_called_once()
        self.assertEqual(self.rows(), [])

    def test_failure_does_not_retry(self):
        qid = self.send("fail")["qid"]
        self.plugins.handle.side_effect = RuntimeError("uncertain")
        self.snap.update(activity="idle")
        self.assertFalse(self.act(qid, "flush").ok)
        self.assertEqual(self.rows(), ["fail"])
        self.assertTrue(self.snap["queue"][0]["paused"])
        self.restart()
        self.act(qid, "flush")
        self.plugins.handle.assert_called_once()
        self.act(qid, "delete")
        self.assertEqual(self.rows(), [])

    def test_plugin_ui_and_scope(self):
        self.snap.update(agent="kimi-code", queueSend=False)
        self.restart()
        qid = self.send("with UI")["qid"]
        old = self.snap["cwd"]
        self.snap["cwd"] = old + "-other"
        self.assertTrue(self.act(qid, "now")["gone"])
        self.snap.update(cwd=old, activity="idle")
        self.plugins.handle.return_value = {"message": "ui", "ui": [{"do": "keys"}]}
        with patch.object(delivery, "_backend") as backend:
            backend.return_value.run_ui.return_value = "failed"
            self.assertFalse(self.act(qid, "flush").ok)
            self.assertEqual(self.rows(), ["with UI"])
            backend.return_value.run_ui.return_value = None
            self.assertTrue(self.act(qid, "now").ok)
            self.assertEqual(self.rows(), [])

    def test_commands_and_legacy(self):
        self.assertFalse(self.send("/model test").get("later"))
        self.plugins.handle.assert_called_once()
        self.assertFalse(self.act("legacy", "now").ok)
        self.plugins.handle.assert_called_once()
        self.assertTrue(self.send("/Users/test/code")["later"])

    def test_plugin_queue_boundary(self):
        # 只测主机与 watcher 的通用投递路径，插件自身是否能写入由各家的测试覆盖。
        for manifest in sorted((ROOT / "plugins").glob("*/plugin.json")):
            agent = manifest.parent.name
            with self.subTest(agent=agent):
                self.snap.update(agent=agent, activity="busy", queueSend=False)
                self.restart()
                self.plugins.handle.reset_mock()
                qid = self.send(agent)["qid"]
                self.plugins.handle.assert_not_called()
                self.snap.update(activity="idle")
                self.assertTrue(self.act(qid, "flush").ok)
                self.plugins.handle.assert_called_once()
                target, request = self.plugins.handle.call_args[0]
                self.assertEqual((target, request["text"]), (agent, agent))
                self.assertEqual(self.rows(), [])


if __name__ == "__main__":
    unittest.main()
