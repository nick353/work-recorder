import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MCP_SCRIPT = ROOT / "mcp" / "work_recorder_mcp.py"


class TestWorkRecorderMcp(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.rec_dir = Path(self.tmp.name) / "recordings"
        self.rec_dir.mkdir(parents=True, exist_ok=True)
        # Create sample video and audio files with distinct mtimes
        self.vid = self.rec_dir / "2026-12-03_10-00-00.mp4"
        self.vid.write_bytes(b"\x00" * 2048)
        self.aud = self.rec_dir / "audio_2026-12-03_10-05-00.mp3"
        self.aud.write_bytes(b"\x00" * 4096)
        os.utime(self.vid, (1700000100, 1700000100))
        os.utime(self.aud, (1700000200, 1700000200))

    def tearDown(self):
        self.tmp.cleanup()

    def _rpc(self, messages):
        env = os.environ.copy()
        env["WORKREC_RECORDINGS_DIR"] = str(self.rec_dir)
        payload = "\n".join(json.dumps(m) for m in messages) + "\n"
        res = subprocess.run(
            [sys.executable, str(MCP_SCRIPT)],
            input=payload,
            capture_output=True,
            text=True,
            env=env,
            timeout=15,
        )
        self.assertEqual(res.returncode, 0, msg=res.stderr)
        return [json.loads(line) for line in res.stdout.strip().splitlines() if line.strip()]

    def test_initialize_and_tools_list(self):
        out = self._rpc([
            {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2024-11-05"}},
            {"jsonrpc": "2.0", "method": "notifications/initialized"},
            {"jsonrpc": "2.0", "id": 2, "method": "tools/list"},
        ])
        self.assertEqual(len(out), 2)
        self.assertEqual(out[0]["result"]["serverInfo"]["name"], "work-recorder")
        tool_names = {t["name"] for t in out[1]["result"]["tools"]}
        self.assertIn("list_recordings", tool_names)
        self.assertIn("get_latest_recording", tool_names)
        self.assertIn("extract_keyframes", tool_names)
        self.assertIn("generate_skill_draft", tool_names)
        self.assertIn("generate_bug_report", tool_names)

    def test_list_and_latest_recordings(self):
        out = self._rpc([
            {"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": "list_recordings", "arguments": {"limit": 5}}},
            {"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": "get_latest_recording", "arguments": {"kind": "video"}}},
        ])
        listed = json.loads(out[0]["result"]["content"][0]["text"])
        self.assertEqual(listed["count"], 2)
        self.assertEqual(listed["recordings"][0]["filename"], self.aud.name)

        latest_vid = json.loads(out[1]["result"]["content"][0]["text"])
        self.assertEqual(latest_vid["recording"]["filename"], self.vid.name)
        self.assertEqual(latest_vid["recording"]["kind"], "video")

    def test_generate_skill_draft_and_bug_report(self):
        out = self._rpc([
            {
                "jsonrpc": "2.0",
                "id": 1,
                "method": "tools/call",
                "params": {
                    "name": "generate_skill_draft",
                    "arguments": {
                        "recording_path": str(self.vid),
                        "skill_name": "Deploy Staging",
                        "description": "Deploy staging build via dashboard",
                        "steps": ["Open dashboard", "Click Deploy Staging"],
                    },
                },
            },
            {
                "jsonrpc": "2.0",
                "id": 2,
                "method": "tools/call",
                "params": {
                    "name": "generate_bug_report",
                    "arguments": {
                        "recording_path": str(self.vid),
                        "title": "Save button freezes",
                        "expected": "Modal closes",
                        "actual": "Spinner stays forever",
                    },
                },
            },
        ])
        skill_data = json.loads(out[0]["result"]["content"][0]["text"])
        self.assertEqual(skill_data["skill_name"], "deploy-staging")
        self.assertIn("name: deploy-staging", skill_data["markdown"])
        self.assertIn("Click Deploy Staging", skill_data["markdown"])

        bug_md = out[1]["result"]["content"][0]["text"]
        self.assertIn("## Bug: Save button freezes", bug_md)
        self.assertIn("Modal closes", bug_md)

    def test_extract_keyframes_attaches_inline_images(self):
        demo_mp4 = ROOT / "docs" / "demo.mp4"
        if not demo_mp4.is_file():
            self.skipTest("demo.mp4 not present")
        out = self._rpc([
            {
                "jsonrpc": "2.0",
                "id": 1,
                "method": "tools/call",
                "params": {
                    "name": "extract_keyframes",
                    "arguments": {"path": str(demo_mp4), "max_frames": 2, "include_images": True},
                },
            }
        ])
        res = out[0]["result"]
        self.assertFalse(res["isError"])
        content = res["content"]
        self.assertEqual(content[0]["type"], "text")
        meta = json.loads(content[0]["text"])
        self.assertGreaterEqual(len(meta["frames"]), 1)
        image_blocks = [c for c in content[1:] if c.get("type") == "image"]
        self.assertEqual(len(image_blocks), len(meta["frames"]))
        self.assertEqual(image_blocks[0]["mimeType"], "image/jpeg")
        self.assertGreater(len(image_blocks[0]["data"]), 100)


if __name__ == "__main__":
    unittest.main()
