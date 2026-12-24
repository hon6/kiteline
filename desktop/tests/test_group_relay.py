"""会话群接力。保持前后两个会话在线，确认只换收件人、不换成员身份。"""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import unittest
from types import SimpleNamespace
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "desktop"))
from kiteline import config, groups, relay


class GroupRelayTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.old = "vm#11111111-1111-4111-8111-111111111111"
        self.new = "desk#22222222-2222-4222-8222-222222222222"
        self.records = {
            self.old: SimpleNamespace(source_name="VM", snap=dict(title="original", cwd="/project/base")),
            self.new: SimpleNamespace(source_name="Desk", snap=dict(title="next", cwd="/project/work", agent="codex")),
        }
        self.app = app = SimpleNamespace(store=SimpleNamespace(record=self.records.get, source=lambda _: None), server=Mock())
        logger = patch.object(groups.log, "write")
        logger.start()
        self.addCleanup(logger.stop)
        with patch.object(config, "path", side_effect=lambda f: str(self.home / f)), patch.object(threading.Thread, "start"):
            app.relay = relay.Relay(app)
            app.groups = groups.Groups(app)
        self.gs = app.groups
        self.gs.commands = {"vm": "python vm.py", "desk": "python desk.py"}
        self.member = dict(self.gs._member(self.old), role="owner", briefed=True)
        self.team = {"id": "g-001122", "name": "Demo", "members": [self.member], "messages": [], "lead": self.old}
        self.gs._groups = [self.team]
        self.gs._changed = Mock(side_effect=self.publish)
        self.gs.sessions_changed()
        self.gs._changed.reset_mock()

    def publish(self):
        self.snapshot = self.gs._agent_snapshot()
        (self.home / "groups.json").write_text(json.dumps({"items": self.snapshot}), encoding="utf-8")

    def info(self, key):
        sid = key.split("#")[1]
        env = dict(os.environ, HOME=str(self.home), USERPROFILE=str(self.home), CCPULSE_DATA_DIR=str(self.home), PYTHONUTF8="1")
        return subprocess.check_output([sys.executable, str(ROOT / "watcher/kiteline-watch.py"), "group", "info", "--session", sid],
                                       env=env, encoding="utf-8", timeout=30)

    def handoff(self):
        self.app.relay.chains[self.old] = {"title": "original", "segs": [{"key": self.new}]}
        self.app.relay._save()

    def post(self, path, **body):
        status, answer = self.gs.handle("POST", "/api/groups/" + path, body, {})
        self.assertEqual(status, 200, answer)
        return answer

    def test_history_before_fork(self):
        self.handoff()
        fetch = Mock(return_value={"items": [{"id": "-250.0", "t": "user", "text": "before fork"}], "hasMore": False})
        page, more = self.app.relay.history(self.old, -120, None, 50, fetch)
        self.assertEqual([(i["id"], i["text"]) for i in page], [("-250.0", "before fork")])
        self.assertFalse(more)
        self.assertEqual(fetch.call_args.args[:2], (self.old, -120))
        self.assertEqual(self.app.relay.media_target(self.old, "-250.1"), (self.old, "-250.1"))

    def test_invalid_target_never_broadcasts(self):
        self.handoff()
        peer = "desk#33333333-3333-4333-8333-333333333333"
        self.records[peer] = SimpleNamespace(source_name="Desk", snap=dict(title="desk#removed", cwd="/project"))
        self.team["members"].append(self.gs._member(peer))
        gid = self.team["id"]
        for to in (["desk#removed"], [peer, "desk#removed"], "bad", [""], [None]):
            self.gs.agent_said(self.new, dict(group=gid, text="private", to=to))
            self.assertEqual(self.team["messages"], [])
            code, _ = self.gs.handle("POST", "/api/groups/send", dict(id=gid, text="private", to=to), {})
            self.assertEqual(code, 400)
        self.assertTrue(self.gs._jobs.empty())
        self.gs.agent_said(self.new, dict(group=gid, text="report", to=["user"]))
        self.assertEqual(self.team["messages"][-1]["states"], {})
        self.gs.agent_said(self.new, dict(group=gid, text="public", to=["all"]))
        self.assertEqual(self.team["messages"][-1]["states"], {peer: "pending"})

    def test_queue_blocks_handoff_both_ways(self):
        for record in self.records.values():
            record.activity = "idle"
        self.records[self.old].snap["queue"] = [{"id": "kq-first"}]
        code, reply = self.app.relay.start(self.old, "codex")
        self.assertEqual(code, 400)
        self.assertIn("排队", reply["error"])
        self.handoff()
        for key in (self.old, self.new):
            self.records[key].snap["queue"] = [{"id": "kq-wait"}]
            code, reply = self.app.relay.back(self.new, self.old)
            self.assertEqual(code, 400)
            self.assertIn("排队", reply["error"])
            self.records[key].snap["queue"] = []

    def test_queue_receipts_match_individual_messages(self):
        self.handoff()
        self.records[self.new].source_id = "desk"
        self.member["briefed"] = False
        for qid in ("kq-a", "kq-b"):
            self.post("send", id=self.team["id"], text="same", to=[self.new])
            result = groups.delivery.Outcome(True, True)
            result.update(later=True, qid=qid)
            with patch.object(groups.delivery, "send", return_value=result):
                self.gs._deliver(*self.gs._jobs.get_nowait())
        a, b = self.team["messages"][-2:]
        self.assertEqual(a["states"][self.old], "pending")
        self.assertFalse(self.member["briefed"])
        self.gs.queue_results({"kq-a": "cancelled", "kq-b": "retry"})
        self.assertEqual(a["notes"][self.old], "已取消")
        self.assertEqual(b["notes"][self.old], "待重试")
        self.gs.queue_results({"kq-b": "pending"})
        self.assertEqual(b["states"][self.old], "pending")
        self.gs.queue_results({"kq-b": "sent", "kq-a": "sent"})
        self.assertEqual(a["states"][self.old], "failed")
        self.assertEqual(b["states"][self.old], "sent")
        self.assertTrue(self.member["briefed"])

    def test_restart_only_resumes_unclaimed_messages(self):
        self.handoff()
        self.records[self.new].source_id = "desk"
        gid = self.team["id"]
        self.post("send", id=gid, text="first")
        result = groups.delivery.Outcome(True, True)
        result.update(later=True, qid="kq-held")
        with patch.object(groups.delivery, "send", return_value=result):
            self.gs._deliver(*self.gs._jobs.get_nowait())
        self.post("send", id=gid, text="second")
        self.gs._save()
        with patch.object(config, "path", return_value=self.gs._file), patch.object(threading.Thread, "start"):
            resumed = groups.Groups(self.app)
        self.assertEqual(resumed._jobs.qsize(), 1)
        self.assertEqual(resumed._jobs.get_nowait()[1], self.team["messages"][1]["id"])
        resumed.queue_results({"kq-held": "cancelled"})
        first = resumed._group(gid)["messages"][0]
        self.assertEqual(first["notes"][self.old], "已取消")
        self.assertNotIn("queueIDs", first)

    def test_receipt_during_send_updates_whole_batch(self):
        self.handoff()
        self.records[self.new].source_id = "desk"
        self.post("send", id=self.team["id"], text="older")
        self.gs._jobs.get_nowait()
        self.team["messages"][0]["states"][self.old] = "ended"
        self.post("send", id=self.team["id"], text="newer")

        def send(*args):
            self.gs.queue_results({"kq-early": "cancelled"})
            result = groups.delivery.Outcome(True, True)
            result.update(later=True, qid="kq-early")
            return result

        with patch.object(groups.delivery, "send", side_effect=send):
            self.gs._deliver(*self.gs._jobs.get_nowait())
        for message in self.team["messages"]:
            self.assertEqual(message["notes"][self.old], "已取消")
            self.assertNotIn("queueIDs", message)

    def queue_fixture(self):
        self.handoff()
        self.records[self.new].source_id = "desk"
        self.team.update(autoName=False, createdAt=1, updatedAt=1)
        self.source = SimpleNamespace(id="desk", kind="kiteline", live=True, request=Mock())
        self.app.store.source = lambda src: self.source if src == "desk" else None
        self.post("send", id=self.team["id"], text="queued", to=[self.new])
        result = groups.delivery.Outcome(True, True)
        result.update(later=True, qid="kq-1")
        with patch.object(groups.delivery, "send", return_value=result):
            self.gs._deliver(*self.gs._jobs.get_nowait())
        self.source.request.return_value = {"results": {"kq-1": "cancelled"}}
        return self.team["messages"][-1]

    def test_remove_cancels_queue_before_changing_roster(self):
        message = self.queue_fixture()
        self.post("remove", id=self.team["id"], key=self.new)
        self.source.request.assert_called_once_with({"cmd": "agent_queue_sync", "qids": ["kq-1"], "cancel": True}, timeout=15)
        self.assertFalse(self.team["members"])
        self.assertEqual(message["notes"][self.old], "已取消")

    def test_offline_or_claimed_does_not_disband(self):
        message = self.queue_fixture()
        self.source.live = False
        for op in ("delete", "remove"):
            code, _ = self.gs.handle("POST", "/api/groups/" + op, {"id": self.team["id"], "key": self.old}, {})
            self.assertEqual(code, 409)
        self.source.request.assert_not_called()
        self.source.live = True
        self.source.request.return_value = {"results": {"kq-1": "pending"}}
        code, _ = self.gs.handle("POST", "/api/groups/delete", {"id": self.team["id"]}, {})
        self.assertEqual(code, 409)
        self.assertEqual(message["states"][self.old], "pending")
        self.source.request.return_value = {"results": {"kq-1": "cancelled"}}
        self.post("delete", id=self.team["id"])
        self.assertFalse(self.gs._groups)

    def test_reconnect_checks_missing_results(self):
        message = self.queue_fixture()
        with patch.dict(os.environ, CCPULSE_DATA_DIR=str(self.home)), patch.object(threading.Thread, "start", lambda t: t.run()), \
                patch.dict(sys.modules, {"kiteline.peers": SimpleNamespace(self_id=lambda: "peer")}):
            self.gs.push_to_agents(only=self.source)
        self.assertEqual(message["notes"][self.old], "已取消")
        self.assertEqual(self.source.request.call_args_list[0][0][0], {"cmd": "agent_queue_sync", "qids": ["kq-1"], "cancel": False})
        self.assertEqual(self.source.request.call_args_list[-1][0][0]["cmd"], "groups_peer")

    def test_removal_during_delivery_is_blocked(self):
        self.handoff()
        self.records[self.new].source_id = "desk"
        self.post("send", id=self.team["id"], text="first")
        def send(*args):
            code, _ = self.gs.handle("POST", "/api/groups/remove", {"id": self.team["id"], "key": self.new}, {})
            self.assertEqual(code, 409)
            return groups.delivery.Outcome(True, True)
        with patch.object(groups.delivery, "send", side_effect=send):
            self.gs._deliver(*self.gs._jobs.get_nowait())
        self.assertEqual(self.team["messages"][-1]["states"][self.old], "sent")

    def test_create_and_add_after_handoff(self):
        self.handoff()
        self.records.pop(self.old)
        peer = "desk#33333333-3333-4333-8333-333333333333"
        self.records[peer] = SimpleNamespace(source_name="Desk", snap=dict(title="peer", cwd="/project/work"))
        self.records[self.new].source_id = "desk"
        status, _ = self.gs.handle("POST", "/api/groups/create", {"keys": [self.new, self.old]}, {})
        self.assertEqual(status, 400)
        team = self.post("create", keys=[self.new, self.old, peer], name="Second")["group"]
        gid = team["id"]
        self.assertEqual([m["key"] for m in team["members"]], [self.old, peer])
        self.assertEqual(team["members"][0]["title"], "original")
        self.assertIn("Second", self.info(self.new))
        self.assertNotIn("Second", self.info(self.old))
        self.post("add", id=gid, keys=[self.new])
        self.assertEqual(len(self.gs._group(gid)["members"]), 2)
        msg = self.post("send", id=gid, text="hello", to=[self.new, self.old])["message"]
        self.assertEqual(msg["to"], [self.old])
        with patch.object(groups.delivery, "send", return_value=groups.delivery.Outcome(True, True)) as send:
            self.gs._deliver(*self.gs._jobs.get_nowait())
            send.assert_called_once()
            self.assertIs(send.call_args[0][2], self.records[self.new])
            self.assertIn("python desk.py group info", send.call_args[0][0])
            self.assertTrue(self.gs._jobs.empty())
        self.gs.sessions_changed()
        self.assertTrue(self.gs._group(gid)["members"][0]["briefed"])
        self.gs.agent_said(self.new, dict(group=gid, text="answer", id="reply", to=[peer]))
        reply = self.gs._group(gid)["messages"][-1]
        self.assertEqual((reply["from"], reply["fromTitle"], reply["to"]), (self.old, "original", [peer]))
        self.assertEqual(self.team["messages"], [])

    def test_old_member_key_is_resolved_within_requested_group(self):
        self.handoff()
        legacy = dict(self.team, id="g-003344", name="legacy", lead=self.new, members=[dict(self.member, key=self.new)],
                      messages=[], updatedAt=1)
        self.gs._groups.append(legacy)
        self.gs.agent_said(self.new, dict(group=legacy["id"], text="mine", id="one", to=["user"]))
        self.assertEqual(legacy["messages"][-1]["from"], self.new)
        self.gs.agent_said(self.new, dict(group="g-missing", text="gone", id="two"))
        self.assertEqual(len(legacy["messages"]), 1)
        self.assertEqual(self.team["messages"], [])

    def test_add_to_existing_group_by_either_id(self):
        self.handoff()
        peers = ["desk#33333333-3333-4333-8333-333333333333", "desk#44444444-4444-4444-8444-444444444444"]
        for key in peers:
            self.records[key] = SimpleNamespace(source_name="Desk", snap=dict(title=key, cwd="/project/work"))
        gid = self.post("create", keys=peers, name="Existing")["group"]["id"]
        for key in (self.new, self.old):
            result = self.post("add", id=gid, keys=[key])["group"]["members"]
            self.assertEqual([m["key"] for m in result], peers + [self.old])
            self.assertEqual((result[-1]["title"], result[-1]["machine"]), ("original", "Desk"))
        team = self.post("member", id=gid, key=self.new, role="review")["group"]
        self.assertEqual(team["members"][-1]["role"], "review")
        self.assertIn("Existing", self.info(self.new))
        self.post("remove", id=gid, key=self.new)
        self.assertNotIn("Existing", self.info(self.new))
        self.assertIn("Demo", self.info(self.new))

    def test_live_handoff_and_return(self):
        self.assertIn("Demo", self.info(self.old))
        self.handoff()
        self.gs.sessions_changed()
        self.gs._changed.assert_called_once()
        moved = self.snapshot[0]["members"][0]
        self.assertEqual((moved["key"], moved["machine"], moved["project"], moved["agent"]),
                         (self.old, "Desk", "work", "codex"))
        self.assertEqual(self.gs._command_for(self.old), "python desk.py")
        self.assertEqual(self.gs._member_key(self.new), self.old)
        self.assertFalse(self.member["briefed"])
        self.assertIn("Demo", self.info(self.new))
        self.assertNotIn("Demo", self.info(self.old))
        self.member["briefed"] = True
        self.app.relay.chains[self.old]["segs"].append({"key": self.old})
        self.app.relay._save()
        self.assertIn("Demo", self.info(self.old))
        self.assertNotIn("Demo", self.info(self.new))
        self.assertEqual(self.member["machine"], "VM")
        self.assertEqual(self.team["rosterRev"], 2)
        self.assertEqual(self.team["lead"], self.old)
        self.assertEqual(self.member["role"], "owner")
        self.assertFalse(self.member["briefed"])

    def test_delayed_id_and_reconnect(self):
        self.app.relay.chains[self.old] = {"segs": [{"key": None}]}
        self.gs.sessions_changed()
        self.gs._changed.assert_not_called()
        self.handoff()
        self.assertIn("Demo", self.info(self.new))
        self.member["briefed"] = True
        paused = self.records.pop(self.new)
        self.gs.sessions_changed()
        self.assertFalse(self.snapshot[0]["members"][0]["live"])
        self.records[self.new] = paused
        self.gs.sessions_changed()
        self.assertTrue(self.member["briefed"])
        self.assertEqual(self.team["rosterRev"], 1)
        self.assertEqual(len(self.team["members"]), 1)


if __name__ == "__main__":
    unittest.main()
