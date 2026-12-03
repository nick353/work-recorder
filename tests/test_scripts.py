#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Unit & integration tests for Work Recorder scripts (stdlib + optional ffmpeg)."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "scripts"))

import i18n  # noqa: E402
import rec  # noqa: E402


class TestWorkRecorderScripts(unittest.TestCase):
    def test_shell_scripts_syntax(self):
        scripts = [
            "install.sh",
            "uninstall.sh",
            "doctor.sh",
            "scripts/rec-run.sh",
            "scripts/ingest.sh",
            "scripts/audio-run.sh",
            "scripts/ingest-audio.sh",
            "scripts/build-app.sh",
            "scripts/lang.sh",
        ]
        for rel in scripts:
            p = os.path.join(ROOT, rel)
            self.assertTrue(os.path.isfile(p), f"Missing script: {rel}")
            r = subprocess.run(["bash", "-n", p], capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, f"bash -n failed for {rel}: {r.stderr}")

    def test_config_example_valid_json(self):
        with open(os.path.join(ROOT, "config.example.json"), encoding="utf-8") as f:
            cfg = json.load(f)
        self.assertIn("recordings_dir", cfg)
        self.assertGreater(cfg["max_size_mb"], 0)
        self.assertGreater(cfg["audio_max_size_mb"], 0)
        self.assertGreater(cfg["audio_bitrate_kbps"], 0)

    def test_rec_helpers_and_ledger_isolation(self):
        self.assertEqual(rec.mmss(0), "0:00")
        self.assertEqual(rec.mmss(125), "2:05")
        self.assertEqual(rec.ALIASES["pending"], "未相談")
        self.assertEqual(rec.ALIASES["done"], "スキル化済み")

        with tempfile.TemporaryDirectory() as td:
            orig_root = rec.ROOT
            try:
                rec.ROOT = td
                rdir = os.path.join(td, "2026-12-01_10-00-00")
                os.makedirs(rdir)
                rec.save(rdir, {"id": "2026-12-01_10-00-00", "status": "未相談", "duration": 42, "voice": False})
                rows = rec.all_recs()
                self.assertEqual(len(rows), 1)
                self.assertEqual(rows[0][1]["duration"], 42)
            finally:
                rec.ROOT = orig_root

    def test_i18n_switch(self):
        orig = i18n.LANG
        try:
            i18n.LANG = "en"
            self.assertEqual(i18n.t("日本語", "English"), "English")
            i18n.LANG = "ja"
            self.assertEqual(i18n.t("日本語", "English"), "日本語")
        finally:
            i18n.LANG = orig

    @unittest.skipUnless(shutil.which("ffmpeg") and shutil.which("ffprobe"), "ffmpeg not installed")
    def test_ingest_audio_dual_track_pcm_to_mp3(self):
        with tempfile.TemporaryDirectory() as td:
            tmp_dir = os.path.join(td, "tmp")
            out_dir = os.path.join(td, "out")
            os.makedirs(tmp_dir)
            os.makedirs(out_dir)

            # Generate 2 seconds of 48kHz mono s16le sine tone for mic & sys
            for name, freq in (("mic.pcm", 440), ("sys.pcm", 660)):
                subprocess.run(
                    [
                        "ffmpeg", "-y", "-loglevel", "error",
                        "-f", "lavfi", "-i", f"sine=frequency={freq}:sample_rate=48000:duration=2",
                        "-f", "s16le", "-acodec", "pcm_s16le", "-ar", "48000", "-ac", "1",
                        os.path.join(tmp_dir, name),
                    ],
                    check=True,
                )
            with open(os.path.join(tmp_dir, "capture_meta.json"), "w", encoding="utf-8") as f:
                json.dump({"sys_peak": 12000, "mic_peak": 10000}, f)

            out_base = os.path.join(out_dir, "meeting_test")
            r = subprocess.run(
                ["bash", os.path.join(ROOT, "scripts/ingest-audio.sh"), tmp_dir, out_base, "--max-mb", "9.5", "--bitrate", "16"],
                capture_output=True,
                text=True,
            )
            self.assertEqual(r.returncode, 0, f"ingest-audio.sh failed: {r.stderr}")
            last_line = r.stdout.strip().splitlines()[-1]
            self.assertTrue(last_line.startswith("OK\t"), f"Unexpected output: {last_line}")
            parts = last_line.split("\t")
            mp3_path = parts[1]
            self.assertTrue(os.path.isfile(mp3_path))
            self.assertGreater(os.path.getsize(mp3_path), 1000)
            self.assertEqual(parts[4], "1")

    @unittest.skipUnless(shutil.which("ffmpeg") and shutil.which("ffprobe"), "ffmpeg not installed")
    def test_ingest_video_under_size_limit(self):
        with tempfile.TemporaryDirectory() as td:
            tmp_dir = os.path.join(td, "tmp")
            out_dir = os.path.join(td, "out")
            os.makedirs(tmp_dir)
            os.makedirs(out_dir)

            raw_mov = os.path.join(tmp_dir, "raw.mov")
            subprocess.run(
                [
                    "ffmpeg", "-y", "-loglevel", "error",
                    "-f", "lavfi", "-i", "testsrc=duration=2:size=640x360:rate=15",
                    "-c:v", "libx264", "-pix_fmt", "yuv420p", raw_mov,
                ],
                check=True,
            )
            out_mp4 = os.path.join(out_dir, "screen_test.mp4")
            r = subprocess.run(
                ["bash", os.path.join(ROOT, "scripts/ingest.sh"), tmp_dir, out_mp4, "--no-voice", "--max-mb", "4.5"],
                capture_output=True,
                text=True,
            )
            self.assertEqual(r.returncode, 0, f"ingest.sh failed: {r.stderr}")
            last_line = r.stdout.strip().splitlines()[-1]
            self.assertTrue(last_line.startswith("OK\t"), f"Unexpected output: {last_line}")
            self.assertTrue(os.path.isfile(out_mp4))
            self.assertLess(os.path.getsize(out_mp4), int(4.5 * 1024 * 1024))


if __name__ == "__main__":
    unittest.main()
