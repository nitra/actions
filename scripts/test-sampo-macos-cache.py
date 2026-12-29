#!/usr/bin/env python3
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import tempfile
import unittest
import sys
from unittest.mock import patch

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("bridge", ROOT / "sampo-macos-cache" / "bridge.py")
bridge = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bridge)


class CacheBridgeTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        base = Path(self.temp.name)
        self.workspace = base / "workspace"
        self.runner = base / "runner"
        self.home = self.runner / "cargo"
        self.workspace.mkdir()
        (self.home / "bin").mkdir(parents=True)
        self.binary = self.home / "bin" / bridge.BIN_NAME
        self.binary.write_bytes(b"trusted sample binary")
        self.binary.chmod(0o755)
        self.digest = hashlib.sha256(self.binary.read_bytes()).hexdigest()
        self.key = bridge.package_key("0.25.1")
        self.info = {"version_req": "=0.25.1", "bins": [bridge.BIN_NAME], "target": "aarch64-apple-darwin", "profile": "release"}
        (self.home / ".crates2.json").write_text(json.dumps({"installs": {self.key: self.info, "unrelated": {"token": "must-not-cache"}}}))
        self.out = base / "output"
        self.path = base / "path"
        self.env = patch.dict(os.environ, {
            "GITHUB_WORKSPACE": str(self.workspace), "RUNNER_TEMP": str(self.runner),
            "GITHUB_OUTPUT": str(self.out), "GITHUB_PATH": str(self.path),
            "SAMPO_VERSION": "0.25.1", "EXPECTED_SHA256": self.digest,
            "CARGO_HOME_TO_USE": str(self.home), "INPUT_CARGO_HOME": str(self.home),
            "GITHUB_REF": "refs/heads/main", "GITHUB_EVENT_NAME": "workflow_dispatch",
            "CACHE_HIT": "false", "MODE": "save",
        }, clear=False)
        self.env.start()
        self.machine = patch.object(bridge.os, "uname", return_value=type("Machine", (), {"sysname": "Darwin", "machine": "arm64"})())
        self.machine.start()
        self.addCleanup(self.env.stop)
        self.addCleanup(self.machine.stop)
        self.addCleanup(self.temp.cleanup)

    def stage(self):
        bridge.init()
        bridge.stage_save()
        self.assertIn("eligible=true", self.out.read_text())
        stage = bridge.stage_path()
        self.assertEqual(list(json.loads((stage / ".crates2.json").read_text())["installs"]), [self.key])
        self.assertNotIn("must-not-cache", (stage / ".crates2.json").read_text())
        return stage

    def empty_home(self):
        home = self.runner / "empty"
        (home / "bin").mkdir(parents=True)
        os.environ["CARGO_HOME_TO_USE"] = str(home)
        os.environ["CACHE_HIT"] = "true"
        return home

    def test_trusted_cache_is_sanitized_and_restored(self):
        self.stage()
        home = self.empty_home()
        bridge.restore()
        self.assertEqual((home / "bin" / bridge.BIN_NAME).read_bytes(), self.binary.read_bytes())
        self.assertIn("cache-hit=true", self.out.read_text())
        bridge.cleanup()
        self.assertFalse(bridge.stage_path().exists())

    def test_corrupt_binary_fails_before_copy(self):
        stage = self.stage()
        (stage / "bin" / bridge.BIN_NAME).write_bytes(b"modified")
        home = self.empty_home()
        with self.assertRaisesRegex(ValueError, "checksum"):
            bridge.restore()
        self.assertFalse((home / "bin" / bridge.BIN_NAME).exists())

    def test_extra_metadata_is_rejected(self):
        stage = self.stage()
        file = stage / ".crates2.json"
        data = json.loads(file.read_text())
        data["installs"]["extra"] = {}
        file.write_text(json.dumps(data))
        home = self.empty_home()
        with self.assertRaisesRegex(ValueError, "extra packages"):
            bridge.restore()
        self.assertFalse((home / "bin" / bridge.BIN_NAME).exists())

    def test_symlink_binary_directory_is_rejected(self):
        stage = self.stage()
        import shutil
        shutil.rmtree(stage / "bin")
        (stage / "bin").symlink_to(self.home / "bin", target_is_directory=True)
        self.empty_home()
        with self.assertRaisesRegex(ValueError, "directory"):
            bridge.restore()

    def test_symlink_staging_root_is_rejected(self):
        stage = self.stage()
        import shutil
        shutil.rmtree(stage)
        stage.symlink_to(self.home, target_is_directory=True)
        self.empty_home()
        with self.assertRaisesRegex(ValueError, "staging directory"):
            bridge.restore()
        self.assertTrue(self.binary.exists())

    def test_miss_leaves_home_empty(self):
        bridge.init()
        home = self.empty_home()
        os.environ["CACHE_HIT"] = "false"
        bridge.restore()
        self.assertFalse((home / "bin" / bridge.BIN_NAME).exists())
        self.assertIn("cache-hit=false", self.out.read_text())

    def test_pull_request_cannot_seed_cache(self):
        bridge.init()
        os.environ["GITHUB_EVENT_NAME"] = "pull_request"
        bridge.stage_save()
        self.assertIn("eligible=false", self.out.read_text())
        self.assertFalse((bridge.stage_path() / "bin").exists())

    def test_fresh_mismatched_binary_does_not_seed_cache(self):
        bridge.init()
        self.binary.write_bytes(b"valid fresh build with a different digest")
        bridge.stage_save()
        self.assertIn("eligible=false", self.out.read_text())
        self.assertFalse((bridge.stage_path() / "bin").exists())

    def test_refuses_to_overwrite_and_rejects_outside_home(self):
        self.stage()
        os.environ["CACHE_HIT"] = "true"
        with self.assertRaisesRegex(ValueError, "overwrite"):
            bridge.restore()
        with self.assertRaisesRegex(ValueError, "RUNNER_TEMP"):
            bridge.safe_home(str(self.workspace))

    def test_preexisting_stage_not_removed(self):
        bridge.stage_path().mkdir()
        (bridge.stage_path() / "user-file").write_text("preserve")
        with self.assertRaisesRegex(ValueError, "already exists"):
            bridge.init()
        self.assertTrue((bridge.stage_path() / "user-file").exists())


if __name__ == "__main__":
    unittest.main()
