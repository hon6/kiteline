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

    def mode_card(self, mode="full-access"):
        self.snap.update(caps=["mode", "reply"], agentOptions={"mode": "workspace"})
        result = self.w.handle(dict(cmd="agent_send", sessionId="s1", kitelineQueue=True, text="/permissions " + mode))
        self.assertFalse(result["ok"])
        card = self.w.modes.display(self.snap)
        self.assertEqual(card["activity"], "waiting")
        self.assertEqual(self.snap["activity"], "busy")
        self.assertEqual(len(card["pendingOptions"]), 3)
        return {item["key"].split(":")[-1]: item["key"] for item in card["pendingOptions"]}

    def choose(self, key):
        return self.w.handle(dict(cmd="agent_key", sessionId="s1", key=key))

    def question_setup(self):
        self.path = Path(self.snap["cwd"]) / "rollout.jsonl"
        self.snap["transcriptPath"] = str(self.path)
        self.path.touch()
        self.questions = [{"title": "选择一个", "options": ["A", "B"]}, {"title": "其他说明"}]
        self.call = dict(type="function_call", name="request_user_input_async", call_id="call_x",
                         arguments=json.dumps(dict(questions=self.questions)))
        self.message = dict(type="AgentMessage", id="call_x", delivery="async", phase="final_answer",
                            content=[dict(type="Text", text="选择一个\n- A\n- B")], questions=self.questions)
        self.payload = [dict(question=q["title"], asyncId="call_x", picked=["B"] if i == 0 else [],
                             other="" if i == 0 else "自定义\n说明") for i, q in enumerate(self.questions)]

    def add_row(self, row):
        event = row["type"] in ("AgentMessage", "UserMessage")
        obj = dict(type="event_msg" if event else "response_item",
                   payload=dict(type="item_completed", item=row) if event else row)
        with self.path.open("ab") as f:
            offset = f.tell()
            f.write(json.dumps(obj).encode() + b"\n")
        return offset, obj

    def question(self):
        self.w.track([self.snap])
        return self.snap.get("agentOptions", {}).get("asyncQuestion")

    def submit_question(self):
        return delivery.answer("不能回退为普通文本", self.record, self.source, 0, self.payload)

    def test_codex_async_question_round_trip(self):
        self.question_setup()
        rows = [self.add_row(self.call), self.add_row(self.message)]
        self.add_row(dict(type="function_call_output", call_id="call_x", output='{"accepted":true}'))
        self.add_row(dict(type="function_call", name="exec_command", call_id="next", arguments="{}"))
        normal = W.codex_dedup_normalizer(str(self.path))
        items = [item for row in rows for item in normal(*row)]
        self.assertEqual([(i["t"], i["name"]) for i in items], [("tool", "AskUserQuestion")])
        card = self.question()
        self.assertEqual(self.snap["activity"], "busy")
        self.assertEqual(card["input"]["questions"][0]["options"][1]["label"], "B")
        self.assertEqual(card["input"]["questions"][1]["options"], [])
        self.plugins.handle.return_value = dict(message="queued", later=True)
        out = self.submit_question()
        self.assertTrue(out.ok)
        self.assertFalse(out["submitted"])
        agent, req = self.plugins.handle.call_args[0]
        self.assertEqual((agent, req["cmd"], req["sessionId"]), ("codex", "agent_send", "s1"))
        rows = W._codex_reply_rows(req["text"])
        self.assertEqual([json.loads(it["questionItemId"]) for it in rows],
                         [["request_user_input_async", "call_x", i] for i in range(2)])
        self.assertEqual([it["answer"] for it in rows], ["B", "自定义\n说明"])
        self.assertIsNone(self.question())
        self.assertFalse(self.submit_question().ok)
        self.plugins.handle.assert_called_once()
        self.add_row(dict(type="message", role="user", content=[dict(type="input_text", text=req["text"])]))
        self.restart()
        self.assertIsNone(self.question())

    def test_codex_async_event_only_and_external_answer(self):
        self.question_setup()
        row = self.add_row(self.message)
        history = W.normalize_codex_line(*row)
        self.assertEqual(history[0]["name"], "AskUserQuestion")
        self.assertEqual(history[1]["t"], "result")
        self.assertEqual(self.question()["toolId"], "call_x")
        self.add_row(dict(type="function_call_output", call_id="call_x", output="ok"))
        self.add_row(dict(type="message", role="assistant", content=[dict(type="output_text", text="继续")]))
        self.assertEqual(self.question()["toolId"], "call_x")
        for call in ("other", "call_x"):
            reply = [{"questionItemId": json.dumps(["request_user_input_async", call, i]),
                      "question": q["title"], "answer": "B"} for i, q in enumerate(self.questions)]
            body = "<send_user_message_question_reply>\n%s\n</send_user_message_question_reply>" % json.dumps(reply)
            self.add_row(dict(type="UserMessage", content=[dict(type="Text", text=body)]))
            self.assertEqual(self.question() is None, call == "call_x")
        self.assertFalse(self.submit_question().ok)
        self.plugins.handle.assert_not_called()

    def test_codex_async_stale_approval_retry(self):
        self.question_setup()
        self.add_row(self.call)
        self.question()
        self.snap.update(activity="waiting", pendingTool="Bash")
        self.assertFalse(self.submit_question().ok)
        self.snap.update(activity="busy", pendingTool=None)
        self.payload[0]["picked"] = ["wrong"]
        self.assertFalse(self.submit_question().ok)
        self.payload[0]["picked"] = ["B"]
        self.plugins.handle.assert_not_called()
        self.plugins.handle.side_effect = RuntimeError("offline")
        self.assertFalse(self.submit_question().ok)
        self.plugins.handle.assert_called_once()
        self.assertIsNotNone(self.question())
        self.add_row(dict(self.call, call_id="call_y"))
        self.assertFalse(self.submit_question().ok)
        self.assertEqual(self.question()["toolId"], "call_y")
        self.add_row(dict(type="function_call_output", call_id="call_y", output='{"accepted":false}'))
        self.assertIsNone(self.question())

    def test_mode_defer_and_idle(self):
        card = self.mode_card()
        self.plugins.handle.assert_not_called()
        self.choose(card["later"])
        self.assertIs(self.w.modes.display(self.snap), self.snap)
        for state in ["busy", "waiting", "busy"]:
            self.snap.update(activity=state)
            self.w.modes.tick()
            self.plugins.handle.assert_not_called()
        self.snap.update(activity="idle")
        self.w.modes.tick()
        self.w.modes.tick()
        self.plugins.handle.assert_called_once()
        self.assertEqual(self.plugins.handle.call_args[0][1]["text"], "/permissions full-access")
        self.assertTrue(self.send("/permissions read-only").ok)
        self.assertEqual(self.plugins.handle.call_count, 2)

    def test_mode_cancel_replace_and_real_approval(self):
        first = self.mode_card()
        second = self.mode_card("auto-review")
        with self.assertRaises(RuntimeError):
            self.choose(first["now"])
        self.choose(second["cancel"])
        third = self.mode_card()
        self.snap.update(activity="waiting", pendingOptions=[{"key": "1", "label": "允许"}])
        self.w.modes.tick()
        self.assertIs(self.w.modes.display(self.snap), self.snap)
        with self.assertRaises(RuntimeError):
            self.choose(third["now"])
        self.plugins.handle.assert_not_called()
        self.plugins.get.return_value.switch_now.assert_not_called()

    def test_plugin_declared_mode(self):
        self.snap.update(agent="other", caps=["reply", "mode"], agentOptions={"mode":"ask", "modes":["ask", "auto"]})
        self.restart()
        req = dict(cmd="agent_send", sessionId="s1", text="/permissions auto")
        self.assertFalse(self.w.handle(req)["ok"])
        card = self.w.modes.display(self.snap)
        self.plugins.handle.assert_not_called()
        self.choose(next(o["key"] for o in card["pendingOptions"] if o["key"].endswith(":now")))
        self.assertEqual(self.plugins.handle.call_args[0][1]["text"], req["text"])
        self.w.handle(dict(req, text="/permissions unknown"))
        self.assertEqual(self.plugins.handle.call_count, 2)

    def test_mode_changed_session(self):
        card = self.mode_card()
        self.choose(card["later"])
        self.snap.update(pid=999, activity="idle")
        self.w.modes.tick()
        self.plugins.handle.assert_not_called()
        self.assertFalse(self.w.modes.pending)

    def test_mode_immediate_codex_daemon(self):
        plugin = W.CodexPlugin()
        plugin.overrides = {}
        plugin._terminal = Mock(return_value=None)
        plugin.ipc.owns = Mock(return_value=False)
        plugin.daemon.threads["s1"] = {"status": {"type": "active"}}
        plugin.daemon.ensure_subscribed = Mock()
        plugin.daemon.active_turn = Mock(return_value="turn1")
        plugin.daemon.call = Mock(side_effect=[{}, {"data": [{"id": "turn1", "status": "interrupted"}]}, {}])
        self.plugins.get.return_value = plugin
        with patch.object(W, "_codex_overrides_save"):
            card = self.mode_card()
            self.choose(card["now"])
            calls = [c[0] for c in plugin.daemon.call.call_args_list]
            self.assertEqual([a[0] for a in calls], ["turn/interrupt", "thread/turns/list", "turn/start"])
            self.assertEqual(calls[-1][1]["sandboxPolicy"], {"type": "dangerFullAccess"})
            self.assertEqual(calls[-1][1]["input"][0]["text"], "继续")
            with self.assertRaises(RuntimeError):
                self.choose(card["now"])
            card = self.mode_card()
            plugin.daemon.active_turn.return_value = "turn2"
            with self.assertRaises(RuntimeError):
                self.choose(card["now"])
            self.assertEqual(plugin.daemon.call.call_count, 3)

    def test_mode_deferred_codex_updates_daemon(self):
        plugin = W.CodexPlugin()
        plugin.overrides = {}
        plugin.ipc.owns = Mock(return_value=False)
        plugin._terminal = Mock(return_value=None)
        plugin.daemon.threads["s1"] = {"status": {"type": "active"}}
        plugin.daemon.ensure_subscribed = Mock()
        plugin.daemon.active_turn = Mock(return_value="turn1")
        plugin.daemon.call = Mock()
        self.plugins = W.AgentPlugins(plugins=[plugin], off=[])
        self.restart()
        with patch.object(W, "_codex_overrides_save"):
            card = self.mode_card("read-only")
            with self.assertRaises(RuntimeError):
                self.choose("1")
            self.choose(card["later"])
            plugin.daemon.call.assert_not_called()
            self.snap.update(activity="idle")
            self.w.modes.tick()
            plugin.daemon.call.assert_called_once_with("thread/settings/update",
                                                      dict(W.CODEX_MODE_TURN["read-only"], threadId="s1"), timeout=5)
            self.assertFalse(plugin.overrides["s1"].get("_turn"))
            plugin.daemon.call.side_effect = RuntimeError("Method not found")
            plugin.tune("s1", "mode", "workspace")
            self.assertTrue(plugin.overrides["s1"]["_turn"])

    def test_mode_immediate_codex_terminal(self):
        path = Path(self.snap["cwd"]) / "rollout.jsonl"
        path.write_text('{"type":"event_msg","payload":{"type":"task_started"}}\n')
        self.snap.update(transcriptPath=str(path))
        plugin = W.CodexPlugin()
        self.plugins.get.return_value = plugin
        plugin._terminal = Mock(return_value="hosted:test")
        plugin.tune = Mock()
        def interrupt(pane, key):
            self.assertEqual((pane, key), ("hosted:test", "Escape"))
            with path.open("a") as out:
                out.write('{"type":"event_msg","payload":{"type":"turn_aborted"}}\n')
        with patch.object(W, "term_screen", return_value="prompt"), patch.object(W, "term_keys", interrupt), \
             patch.object(W, "_codex_type") as send:
            self.choose(self.mode_card()["now"])
            plugin.tune.assert_called_once_with("s1", "mode", "full-access", restarting=True)
            send.assert_called_once_with("hosted:test", "继续")

    def test_mode_claude_host(self):
        self.snap.update(agent="claude-code", hosted="h", pid=456, effort={"mode":"default"})
        self.restart()
        self.source.features = {"mode_prompt"}
        requests = []
        def request(req, timeout):
            if req["cmd"] == "tmux_send":
                requests.append(req["keys"])
                return {}
            return self.w.handle(req)
        self.source.request = request
        def pick(action):
            result = delivery.press("shift+tab", 3, self.record, self.source, 0)
            self.assertFalse(result.ok)
            card = self.w.modes.display(self.snap)
            self.assertIn("自动", card["waitingFor"])
            key = next(o["key"] for o in card["pendingOptions"] if o["key"].endswith(":" + action))
            self.assertTrue(delivery.press(key, 1, self.record, self.source, 0).ok)
        with patch.object(delivery, "LOOKUP", return_value=self.record):
            pick("cancel")
            self.assertFalse(requests)
            pick("now")
            self.assertEqual(requests, [["shift+tab"] * 3])
            pick("later")
            self.assertEqual(len(requests), 1)
            self.snap.update(activity="idle")
            for _ in range(40):
                if len(requests) == 2:
                    break
                time.sleep(0.05)
            self.assertEqual(requests, [["shift+tab"] * 3] * 2)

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

    def test_codex_async_vscode_queue(self):
        db = self.native_fixture("task_started")
        self.question_setup()
        self.path.write_text("")
        self.add_row(self.call)
        self.add_row(self.message)
        self.assertIsNotNone(self.question())
        reply = self.submit_question()
        self.assertTrue(reply.ok, reply)
        self.assertTrue(reply.get("later"))
        [(thread, payload)] = db.execute("SELECT thread_id, payload_json FROM queued_items")
        self.assertEqual(thread, "s1")
        text = json.loads(payload)["UserInput"]["content"][0]["text"]
        self.assertEqual([row["answer"] for row in W._codex_reply_rows(text)], ["B", "自定义\n说明"])
        self.restart()
        self.assertIsNone(self.question())
        self.assertFalse(self.submit_question().ok)
        self.assertEqual(db.execute("SELECT count(*) FROM queued_items").fetchone()[0], 1)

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
