"""Relay consent tests with a real watcher and no agent launch."""
import importlib.util
import os
from pathlib import Path
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "desktop"))
from kiteline import limit_resume, relay


class RelayProjectTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        base = Path(tmp.name)
        self.cwd = base / "project"
        self.cwd.mkdir()
        self.marker = self.cwd / ".kiteline" / "project.json"
        env = patch.dict(os.environ, KITELINE_CONFIG_DIR=str(base / "config"), CCPULSE_DATA_DIR=str(base / "watch"))
        env.start()
        self.addCleanup(env.stop)
        spec = importlib.util.spec_from_file_location("watch", ROOT / "watcher/kiteline-watch.py")
        self.w = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.w)
        self.record = SimpleNamespace(snap={"cwd": str(self.cwd), "sessionId": "abc", "name": "demo"},
                                      source_id="local", activity="idle")
        self.key = "local#abc"
        self.source = SimpleNamespace(id="local", name="test", live=True, features=self.w.FEATURES, request=self.request)
        self.app = SimpleNamespace(store=SimpleNamespace(record=lambda key: self.record, source=lambda name: self.source),
                                   server=Mock(), groups=Mock())
        self.app.relay = relay.Relay(self.app)
        self.request_body = {"agent": "codex", "projectConsent": {}}
        dry = patch.object(relay.delivery, "DRY_RUN", False)
        dry.start()
        self.addCleanup(dry.stop)
        self.launch = Mock(return_value=({"sessionId": "next"}, None))
        launch = patch.dict(sys.modules, {"kiteline.app": SimpleNamespace(launch_hosted=self.launch, agent_failure=str)})
        launch.start()
        self.addCleanup(launch.stop)

    def request(self, body, timeout):
        self.assertEqual(body["cmd"], "relay_project")
        stub = SimpleNamespace(agents={}, sessions={}, live=set())
        return self.w.Watcher.handle(stub, body)

    def post(self):
        return self.app.relay.handle("POST", self.key, self.request_body)

    def test_cancel_and_accept(self):
        status, result = self.post()
        self.assertEqual(status, 200)
        self.assertEqual(result["projectRequired"], {"session": self.key, "cwd": str(self.cwd)})
        self.assertFalse(self.marker.parent.exists())
        self.assertFalse(self.app.relay.chains)
        self.launch.assert_not_called()
        self.request_body["projectConsent"] = result["projectRequired"]
        status, result = self.post()
        self.assertEqual(status, 200, result)
        self.assertTrue(self.marker.is_file())
        self.launch.assert_called_once()
        self.assertEqual(result["to"], "local#next")

    def test_preexisting(self):
        saved = self.w.project_id(str(self.cwd), create=True)
        status, result = self.post()
        self.assertEqual(status, 200, result)
        self.assertNotIn("projectRequired", result)
        self.assertEqual(self.w.project_id(str(self.cwd)), saved)
        self.launch.assert_called_once()

    def test_invalid_or_stale(self):
        for consent in (None, True, {"session": self.key, "cwd": "elsewhere"}, {"session": "other", "cwd": str(self.cwd)}):
            self.request_body["projectConsent"] = consent
            self.assertGreaterEqual(self.post()[0], 400)
        self.assertFalse(self.marker.parent.exists())
        self.marker.parent.mkdir()
        self.marker.write_text("not a project marker")
        self.request_body["projectConsent"] = {"session": self.key, "cwd": str(self.cwd)}
        self.assertGreaterEqual(self.post()[0], 400)
        self.assertEqual(self.marker.read_text(), "not a project marker")
        self.launch.assert_not_called()

    def test_limit(self):
        limits = limit_resume.LimitResume(self.app)
        limits.scan = Mock()
        limits.items[self.key] = {"state": "waiting", "at": 1}
        body = dict(self.request_body, key=self.key, action="handoff")
        status, result = limits.handle("POST", body)
        self.assertEqual(status, 200)
        self.assertEqual(limits.items[self.key]["state"], "waiting")
        self.assertFalse(self.marker.parent.exists())
        body["projectConsent"] = result["projectRequired"]
        status, result = limits.handle("POST", body)
        self.assertEqual(result["item"]["state"], "handoff")
        self.assertTrue(self.marker.exists())

    def test_back_and_cross(self):
        self.request_body["sourceId"] = "other"
        self.assertIn("projectRequired", self.post()[1])
        self.app.relay.chains[self.key] = {"segs": [{"key": "local#next", "cwd": str(self.cwd)}]}
        self.request_body = {"backTo": self.key, "projectConsent": {}}
        self.assertEqual(self.post()[1]["projectRequired"]["session"], "local#next")
        self.assertFalse(self.marker.parent.exists())
        self.launch.assert_not_called()


if __name__ == "__main__":
    unittest.main()
