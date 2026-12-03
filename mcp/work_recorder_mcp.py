#!/usr/bin/env python3
"""
Work Recorder MCP Server (zero external dependencies, JSON-RPC 2.0 over stdio).

Connects Claude Code, Cursor, Codex, Windsurf, or any MCP client directly to
local Work Recorder captures so agents can list recordings, extract keyframes,
and turn recorded workflows into reusable SKILL.md files or bug reports.
"""

from __future__ import annotations

import base64
import datetime as dt
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from typing import Any

SERVER_NAME = "work-recorder"
SERVER_VERSION = "1.2.0"
DEFAULT_RECORDINGS_DIR = Path.home() / "Movies" / "WorkRecorder"
VIDEO_EXTS = {".mp4", ".mov", ".m4v", ".webm"}
AUDIO_EXTS = {".mp3", ".m4a", ".wav", ".aac", ".ogg"}


def load_recordings_dir() -> Path:
    env_dir = os.environ.get("WORKREC_RECORDINGS_DIR", "").strip()
    if env_dir:
        return Path(os.path.expanduser(env_dir))

    candidates = [
        Path.home() / ".config" / "work-recorder" / "config.json",
        Path(__file__).resolve().parent.parent / "config.json",
    ]
    for cfg in candidates:
        if cfg.is_file():
            try:
                data = json.loads(cfg.read_text(encoding="utf-8"))
                rdir = str(data.get("recordings_dir", "")).strip()
                if rdir:
                    return Path(os.path.expanduser(rdir))
            except Exception:
                pass
    return DEFAULT_RECORDINGS_DIR


def classify_file(path: Path) -> str | None:
    ext = path.suffix.lower()
    if ext in VIDEO_EXTS:
        return "video"
    if ext in AUDIO_EXTS:
        return "audio"
    return None


def file_record(path: Path) -> dict[str, Any]:
    st = path.stat()
    kind = classify_file(path) or "unknown"
    mtime = dt.datetime.fromtimestamp(st.st_mtime, tz=dt.timezone.utc).astimezone()
    return {
        "path": str(path),
        "filename": path.name,
        "kind": kind,
        "size_bytes": st.st_size,
        "size_mb": round(st.st_size / (1024 * 1024), 2),
        "modified_at": mtime.isoformat(timespec="seconds"),
    }


def scan_recordings(limit: int = 10, kind: str = "all") -> list[dict[str, Any]]:
    rec_dir = load_recordings_dir()
    if not rec_dir.is_dir():
        return []
    entries: list[tuple[float, Path]] = []
    for p in rec_dir.iterdir():
        if not p.is_file() or p.name.startswith("."):
            continue
        k = classify_file(p)
        if not k:
            continue
        if kind != "all" and k != kind:
            continue
        try:
            entries.append((p.stat().st_mtime, p))
        except OSError:
            continue
    entries.sort(key=lambda x: x[0], reverse=True)
    capped = max(1, min(int(limit), 50))
    return [file_record(p) for _, p in entries[:capped]]


def find_video_shrinker() -> str | None:
    env_bin = os.environ.get("WORKREC_VIDEO_SHRINKER", "").strip()
    if env_bin and os.access(env_bin, os.X_OK):
        return env_bin
    here = Path(__file__).resolve().parent
    for cand in [
        here.parent / "bin" / "video-shrinker",
        here.parent / "dist" / "Work Recorder.app" / "Contents" / "Resources" / "bin" / "video-shrinker",
        Path("/Applications/Work Recorder.app/Contents/Resources/bin/video-shrinker"),
    ]:
        if cand.is_file() and os.access(cand, os.X_OK):
            return str(cand)
    return None


def cleanup_old_frame_dirs(max_age_sec: int = 86400) -> None:
    tmp_root = Path(tempfile.gettempdir())
    now = time.time()
    try:
        for entry in tmp_root.glob("workrec-frames-*"):
            if entry.is_dir():
                try:
                    if now - entry.stat().st_mtime > max_age_sec:
                        shutil.rmtree(entry, ignore_errors=True)
                except OSError:
                    pass
    except OSError:
        pass


def extract_keyframes(video_path: str, max_frames: int = 6, include_images: bool = True) -> dict[str, Any]:
    cleanup_old_frame_dirs()
    p = Path(os.path.expanduser(video_path)).resolve()
    if not p.is_file():
        raise FileNotFoundError(f"Recording not found: {p}")
    if classify_file(p) != "video":
        raise ValueError(f"Not a video recording: {p.name}")

    max_frames = max(1, min(int(max_frames), 16))
    out_dir = Path(tempfile.mkdtemp(prefix="workrec-frames-"))

    shrinker = find_video_shrinker()
    if shrinker:
        res = subprocess.run(
            [shrinker, "keyframes", str(p), str(out_dir), "--max-frames", str(max_frames)],
            capture_output=True,
            text=True,
            timeout=45,
        )
        if res.returncode == 0 and res.stdout.strip():
            try:
                data = json.loads(res.stdout.strip().splitlines()[-1])
                data["extractor"] = "video-shrinker"
                data["include_images"] = bool(include_images)
                return data
            except json.JSONDecodeError:
                pass

    ffmpeg = shutil.which("ffmpeg")
    ffprobe = shutil.which("ffprobe")
    if not ffmpeg:
        raise RuntimeError("Neither bundled video-shrinker nor ffmpeg was found to extract keyframes.")

    duration = 10.0
    if ffprobe:
        pr = subprocess.run(
            [ffprobe, "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(p)],
            capture_output=True,
            text=True,
            timeout=15,
        )
        try:
            duration = max(0.5, float(pr.stdout.strip().splitlines()[0]))
        except Exception:
            duration = 10.0

    fps = max(0.05, max_frames / max(duration, 1.0))
    pattern = str(out_dir / "frame_%02d.jpg")
    fr = subprocess.run(
        [
            ffmpeg,
            "-nostdin",
            "-y",
            "-loglevel",
            "error",
            "-i",
            str(p),
            "-vf",
            f"fps={fps:.4f},scale='min(1280,iw)':-2",
            "-frames:v",
            str(max_frames),
            "-q:v",
            "4",
            pattern,
        ],
        capture_output=True,
        text=True,
        timeout=45,
    )
    if fr.returncode != 0:
        raise RuntimeError(f"ffmpeg keyframe extraction failed: {fr.stderr.strip()}")

    frames = sorted(str(f) for f in out_dir.glob("frame_*.jpg"))
    return {
        "recording": str(p),
        "duration_sec": round(duration, 2),
        "output_dir": str(out_dir),
        "frames": frames,
        "extractor": "ffmpeg",
        "include_images": bool(include_images),
    }


def slugify(name: str) -> str:
    s = re.sub(r"[^a-zA-Z0-9_-]+", "-", name.strip().lower()).strip("-_")
    return s or "recorded-workflow"


def build_skill_markdown(
    skill_name: str,
    description: str,
    recording_path: str,
    steps: list[str] | None = None,
    triggers: list[str] | None = None,
) -> str:
    slug = slugify(skill_name)
    desc = description.strip() or f"Automate the workflow demonstrated in {Path(recording_path).name}."
    trigger_list = [t.strip() for t in (triggers or []) if t.strip()]
    step_list = [s.strip() for s in (steps or []) if s.strip()]
    if not step_list:
        step_list = [
            "Inspect the source recording and extracted keyframes to verify exact UI elements and inputs.",
            "Confirm prerequisites (accounts, active window, environment variables, target URL or project).",
            "Execute each observed step deterministically while logging key checkpoints.",
            "Verify the final output state before reporting completion.",
        ]

    lines = [
        "---",
        f"name: {slug}",
        f"description: {desc}",
        "---",
        "",
        f"# {slug}",
        "",
        f"Derived from Work Recorder capture: `{recording_path}`",
        "",
        "## When to use",
    ]
    if trigger_list:
        for t in trigger_list:
            lines.append(f"- {t}")
    else:
        lines.append(f"- When the user asks to repeat or automate `{slug}`.")

    lines.extend(["", "## Procedure"])
    for idx, st in enumerate(step_list, 1):
        lines.append(f"{idx}. {st}")

    lines.extend(
        [
            "",
            "## Verification",
            "- Confirm every expected artifact, state transition, or UI confirmation succeeded.",
            "- Ask for explicit confirmation before any irreversible external send, publish, payment, or delete action.",
            "",
        ]
    )
    return "\n".join(lines)


def build_bug_report(
    recording_path: str,
    title: str,
    expected: str = "",
    actual: str = "",
    steps: list[str] | None = None,
) -> str:
    p = Path(os.path.expanduser(recording_path))
    rec_meta = f"`{p.name}`"
    if p.is_file():
        mb = round(p.stat().st_size / (1024 * 1024), 2)
        rec_meta = f"`{p.name}` ({mb} MB, path: `{p}`)"

    step_lines = [s.strip() for s in (steps or []) if s.strip()]
    if not step_lines:
        step_lines = ["See attached Work Recorder capture."]

    lines = [
        f"## Bug: {title.strip() or 'UI / Workflow Issue'}",
        "",
        "### Screen Recording",
        f"- Capture: {rec_meta}",
        "",
        "### Steps to Reproduce",
    ]
    for idx, st in enumerate(step_lines, 1):
        lines.append(f"{idx}. {st}")

    lines.extend(
        [
            "",
            "### Expected Behavior",
            expected.strip() or "_Describe expected behavior._",
            "",
            "### Actual Behavior",
            actual.strip() or "_Describe actual behavior observed in the recording._",
            "",
        ]
    )
    return "\n".join(lines)


TOOLS: list[dict[str, Any]] = [
    {
        "name": "list_recordings",
        "description": "List recent Work Recorder screen videos (<5MB MP4) and meeting audio captures (<10MB MP3/M4A) newest first.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "limit": {"type": "integer", "minimum": 1, "maximum": 50, "default": 10},
                "kind": {"type": "string", "enum": ["all", "video", "audio"], "default": "all"},
            },
        },
    },
    {
        "name": "get_latest_recording",
        "description": "Get the most recent Work Recorder capture with metadata and next-step guidance for turning it into a Skill or bug report.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "kind": {"type": "string", "enum": ["all", "video", "audio"], "default": "all"},
            },
        },
    },
    {
        "name": "extract_keyframes",
        "description": "Extract evenly spaced JPEG keyframes from a recorded video and return both file paths and inline MCP image blocks so any vision-capable AI agent (Claude Desktop, Claude Code, Cursor) can inspect the workflow frame by frame.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "path": {"type": "string", "description": "Absolute path to the MP4/MOV recording."},
                "max_frames": {"type": "integer", "minimum": 1, "maximum": 16, "default": 6},
                "include_images": {
                    "type": "boolean",
                    "default": True,
                    "description": "Attach up to 6 base64 JPEG image blocks inline for MCP clients without direct local file access.",
                },
            },
            "required": ["path"],
        },
    },
    {
        "name": "generate_skill_draft",
        "description": "Generate a ready-to-use SKILL.md (compatible with Claude Code, Cursor, Codex) from a Work Recorder capture and observed workflow steps.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "recording_path": {"type": "string"},
                "skill_name": {"type": "string"},
                "description": {"type": "string"},
                "steps": {"type": "array", "items": {"type": "string"}},
                "triggers": {"type": "array", "items": {"type": "string"}},
            },
            "required": ["recording_path", "skill_name"],
        },
    },
    {
        "name": "generate_bug_report",
        "description": "Generate a concise GitHub Issue / Slack bug report Markdown referencing a Work Recorder screen capture.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "recording_path": {"type": "string"},
                "title": {"type": "string"},
                "expected": {"type": "string"},
                "actual": {"type": "string"},
                "steps": {"type": "array", "items": {"type": "string"}},
            },
            "required": ["recording_path", "title"],
        },
    },
]


def call_tool(name: str, args: dict[str, Any]) -> dict[str, Any]:
    if name == "list_recordings":
        items = scan_recordings(
            limit=int(args.get("limit", 10)),
            kind=str(args.get("kind", "all")),
        )
        return {
            "recordings_dir": str(load_recordings_dir()),
            "count": len(items),
            "recordings": items,
        }

    if name == "get_latest_recording":
        kind = str(args.get("kind", "all"))
        items = scan_recordings(limit=1, kind=kind)
        if not items:
            return {
                "recordings_dir": str(load_recordings_dir()),
                "recording": None,
                "message": "No recordings found yet. Click the screen-edge tab in Work Recorder to capture one.",
            }
        rec = items[0]
        return {
            "recordings_dir": str(load_recordings_dir()),
            "recording": rec,
            "recommended_next": (
                "Call extract_keyframes on recording.path, inspect the frames, then call generate_skill_draft or generate_bug_report."
                if rec["kind"] == "video"
                else "Transcribe or summarize the audio file, then draft action items or a reusable skill."
            ),
        }

    if name == "extract_keyframes":
        return extract_keyframes(
            video_path=str(args["path"]),
            max_frames=int(args.get("max_frames", 6)),
            include_images=bool(args.get("include_images", True)),
        )

    if name == "generate_skill_draft":
        md = build_skill_markdown(
            skill_name=str(args["skill_name"]),
            description=str(args.get("description", "")),
            recording_path=str(args["recording_path"]),
            steps=args.get("steps"),
            triggers=args.get("triggers"),
        )
        slug = slugify(str(args["skill_name"]))
        return {
            "skill_name": slug,
            "suggested_path": str(Path.home() / ".claude" / "skills" / slug / "SKILL.md"),
            "markdown": md,
        }

    if name == "generate_bug_report":
        md = build_bug_report(
            recording_path=str(args["recording_path"]),
            title=str(args["title"]),
            expected=str(args.get("expected", "")),
            actual=str(args.get("actual", "")),
            steps=args.get("steps"),
        )
        return {"markdown": md}

    raise KeyError(f"Unknown tool: {name}")


def send_response(obj: dict[str, Any]) -> None:
    sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def handle_message(msg: dict[str, Any]) -> None:
    req_id = msg.get("id")
    method = msg.get("method", "")
    params = msg.get("params") or {}

    if method == "notifications/initialized" or req_id is None:
        return

    if method == "initialize":
        proto = str(params.get("protocolVersion") or "2024-11-05")
        send_response(
            {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "protocolVersion": proto,
                    "capabilities": {"tools": {}},
                    "serverInfo": {"name": SERVER_NAME, "version": SERVER_VERSION},
                },
            }
        )
        return

    if method == "ping":
        send_response({"jsonrpc": "2.0", "id": req_id, "result": {}})
        return

    if method == "tools/list":
        send_response({"jsonrpc": "2.0", "id": req_id, "result": {"tools": TOOLS}})
        return

    if method == "tools/call":
        tool_name = str(params.get("name", ""))
        tool_args = params.get("arguments") or {}
        try:
            payload = call_tool(tool_name, tool_args)
            text = (
                payload["markdown"]
                if isinstance(payload, dict) and set(payload.keys()) == {"markdown"}
                else json.dumps(payload, ensure_ascii=False, indent=2)
            )
            content: list[dict[str, Any]] = [{"type": "text", "text": text}]
            if (
                tool_name == "extract_keyframes"
                and isinstance(payload, dict)
                and payload.get("include_images", True)
            ):
                for fp in (payload.get("frames") or [])[:6]:
                    try:
                        raw_bytes = Path(fp).read_bytes()
                        if len(raw_bytes) <= 1_500_000:
                            content.append(
                                {
                                    "type": "image",
                                    "data": base64.b64encode(raw_bytes).decode("ascii"),
                                    "mimeType": "image/jpeg",
                                }
                            )
                    except OSError:
                        continue
            send_response(
                {
                    "jsonrpc": "2.0",
                    "id": req_id,
                    "result": {
                        "content": content,
                        "isError": False,
                    },
                }
            )
        except Exception as exc:
            send_response(
                {
                    "jsonrpc": "2.0",
                    "id": req_id,
                    "result": {
                        "content": [{"type": "text", "text": f"Error: {exc}"}],
                        "isError": True,
                    },
                }
            )
        return

    send_response(
        {
            "jsonrpc": "2.0",
            "id": req_id,
            "error": {"code": -32601, "message": f"Method not found: {method}"},
        }
    )


def main() -> int:
    for raw in sys.stdin:
        line = raw.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except json.JSONDecodeError:
            continue
        if isinstance(msg, dict):
            handle_message(msg)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
