#!/usr/bin/env python3
"""Zero-dependency stdio MCP server exposing local macOS Appshot captures to Antigravity.

Compatible with macOS built-in Python 3.9+ (standard library only).
"""
from __future__ import annotations

import json
import os
import re
import sys
import time
from pathlib import Path
from typing import Any

SERVER_NAME = "antigravity-appshot"
SERVER_VERSION = "0.1.0"
VALID_ID_RE = re.compile(r"^[A-Za-z0-9._-]+$")
MANAGED_MARKER = ".appshot-managed"


def get_appshots_dir() -> Path:
    override = os.environ.get("ANTIGRAVITY_APPSHOT_DIR", "").strip()
    if override:
        return Path(os.path.expanduser(override))
    return Path.home() / ".gemini" / "appshots"


def _is_contained_regular_file(path: Path, expected_parent: Path) -> bool:
    try:
        if path.is_symlink() or not path.is_file():
            return False
        resolved_parent = expected_parent.resolve(strict=True)
        resolved_file = path.resolve(strict=True)
        return resolved_file.parent == resolved_parent
    except OSError:
        return False


def _is_contained_capture_dir(capture_dir: Path, base_dir: Path) -> bool:
    try:
        if capture_dir.is_symlink() or not capture_dir.is_dir():
            return False
        resolved_base = base_dir.resolve(strict=True)
        resolved_dir = capture_dir.resolve(strict=True)
        if resolved_dir.parent != resolved_base:
            return False
        meta_path = capture_dir / "meta.json"
        if not _is_contained_regular_file(meta_path, capture_dir):
            return False
        return True
    except OSError:
        return False


def _read_meta(path: Path) -> dict[str, Any]:
    data = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(data, dict):
        raise ValueError("Metadata JSON must be an object")
    return data


def _format_capture(
    data: dict[str, Any],
    *,
    include_text: bool = True,
    max_text_chars: int = 14000,
    now: float | None = None,
) -> dict[str, Any]:
    out = dict(data)
    now_ts = time.time() if now is None else now
    raw_text = out.get("ax_text")
    if isinstance(raw_text, str):
        out["ax_text_length"] = len(raw_text)
        if not include_text:
            del out["ax_text"]
        elif max_text_chars > 0 and len(raw_text) > max_text_chars:
            out["ax_text"] = raw_text[:max_text_chars] + "\n...[truncated]"
            out["ax_text_truncated"] = True

    ts_epoch = out.get("captured_epoch")
    if isinstance(ts_epoch, (int, float)):
        out["age_seconds"] = round(max(0.0, now_ts - ts_epoch), 1)
    return out


def _list_capture_dirs(base_dir: Path) -> list[Path]:
    if not base_dir.is_dir() or base_dir.is_symlink():
        return []
    dirs = [
        d for d in base_dir.iterdir()
        if VALID_ID_RE.match(d.name) and _is_contained_capture_dir(d, base_dir)
    ]
    dirs.sort(key=lambda d: d.name, reverse=True)
    return dirs


def _summarize_dir(capture_dir: Path, now_ts: float) -> dict[str, Any] | None:
    try:
        meta = _read_meta(capture_dir / "meta.json")
    except Exception:
        return None
    ts_epoch = meta.get("captured_epoch")
    age = round(max(0.0, now_ts - ts_epoch), 1) if isinstance(ts_epoch, (int, float)) else None
    ax_text = meta.get("ax_text")
    return {
        "id": capture_dir.name,
        "timestamp": meta.get("timestamp"),
        "age_seconds": age,
        "app_name": meta.get("app_name"),
        "bundle_id": meta.get("bundle_id"),
        "window_title": meta.get("window_title"),
        "url": meta.get("url"),
        "image_path": meta.get("image_path"),
        "ax_trusted": meta.get("ax_trusted"),
        "ax_text_length": len(ax_text) if isinstance(ax_text, str) else 0,
    }


def tool_appshot_latest(args: dict[str, Any]) -> dict[str, Any]:
    include_text = bool(args.get("include_text", True))
    max_text_chars = int(args.get("max_text_chars") or 14000)
    list_recent = max(0, min(50, int(args.get("list_recent") or 0)))

    base_dir = get_appshots_dir()
    latest_path = base_dir / "latest.json"
    if base_dir.is_symlink() or not _is_contained_regular_file(latest_path, base_dir):
        return {
            "ok": False,
            "error": (
                f"No Appshot found yet in {base_dir}. Press Control+Option+S (⌃⌥S), "
                "click the Antigravity Appshot menu bar icon, or run `agy-appshot` first."
            ),
        }

    try:
        raw = _read_meta(latest_path)
    except Exception as exc:
        return {"ok": False, "error": f"Failed to read {latest_path}: {exc}"}

    now_ts = time.time()
    formatted = _format_capture(
        raw,
        include_text=include_text,
        max_text_chars=max_text_chars,
        now=now_ts,
    )

    if list_recent > 0:
        recent = []
        for d in _list_capture_dirs(base_dir)[:list_recent]:
            summary = _summarize_dir(d, now_ts)
            if summary is not None:
                recent.append(summary)
        formatted["recent_appshots"] = recent

    return {"ok": True, "appshot": formatted}


def tool_appshot_list(args: dict[str, Any]) -> dict[str, Any]:
    limit = max(1, min(50, int(args.get("limit") or 10)))
    base_dir = get_appshots_dir()
    now_ts = time.time()
    dirs = _list_capture_dirs(base_dir)
    items = []
    for d in dirs[:limit]:
        summary = _summarize_dir(d, now_ts)
        if summary is not None:
            items.append(summary)
    return {
        "ok": True,
        "storage_dir": str(base_dir),
        "total_available": len(dirs),
        "returned": len(items),
        "appshots": items,
    }


def tool_appshot_get(args: dict[str, Any]) -> dict[str, Any]:
    capture_id = str(args.get("id") or "").strip()
    if not capture_id:
        return {"ok": False, "error": "id is required (get valid IDs from appshot_list)."}
    if not VALID_ID_RE.match(capture_id) or capture_id in (".", ".."):
        return {"ok": False, "error": f"Invalid appshot id: {capture_id!r}"}

    include_text = bool(args.get("include_text", True))
    max_text_chars = int(args.get("max_text_chars") or 14000)

    base_dir = get_appshots_dir()
    if base_dir.is_symlink() or not base_dir.is_dir():
        return {"ok": False, "error": f"Appshot storage directory not found: {base_dir}"}

    target_dir = base_dir / capture_id
    if not _is_contained_capture_dir(target_dir, base_dir):
        return {"ok": False, "error": f"Appshot not found: {capture_id}"}

    meta_path = target_dir / "meta.json"
    try:
        raw = _read_meta(meta_path)
    except Exception as exc:
        return {"ok": False, "error": f"Failed to read {meta_path}: {exc}"}

    formatted = _format_capture(
        raw,
        include_text=include_text,
        max_text_chars=max_text_chars,
    )
    formatted["id"] = capture_id
    return {"ok": True, "appshot": formatted}


TOOLS: list[dict[str, Any]] = [
    {
        "name": "appshot_latest",
        "description": (
            "Read the latest macOS Appshot captured via Antigravity Appshot (frontmost app name, "
            "window title, active browser URL, Accessibility text, age in seconds, and PNG image_path "
            "for visual inspection)."
        ),
        "annotations": {
            "readOnlyHint": True,
            "destructiveHint": False,
            "openWorldHint": False,
        },
        "inputSchema": {
            "type": "object",
            "properties": {
                "include_text": {
                    "type": "boolean",
                    "default": True,
                    "description": "Include extracted Accessibility UI text (ax_text).",
                },
                "max_text_chars": {
                    "type": "integer",
                    "default": 14000,
                    "description": "Maximum characters of ax_text to return before truncating.",
                },
                "list_recent": {
                    "type": "integer",
                    "default": 0,
                    "description": "Optionally include summaries of the N most recent Appshots.",
                },
            },
        },
    },
    {
        "name": "appshot_list",
        "description": (
            "List recent macOS Appshots saved locally (timestamp ID, age, app name, window title, "
            "URL, and image_path). Use with appshot_get to inspect or compare earlier captures."
        ),
        "annotations": {
            "readOnlyHint": True,
            "destructiveHint": False,
            "openWorldHint": False,
        },
        "inputSchema": {
            "type": "object",
            "properties": {
                "limit": {
                    "type": "integer",
                    "default": 10,
                    "description": "Maximum number of recent Appshots to list (1-50).",
                },
            },
        },
    },
    {
        "name": "appshot_get",
        "description": (
            "Read a specific earlier macOS Appshot by its capture ID (obtained from appshot_list)."
        ),
        "annotations": {
            "readOnlyHint": True,
            "destructiveHint": False,
            "openWorldHint": False,
        },
        "inputSchema": {
            "type": "object",
            "properties": {
                "id": {
                    "type": "string",
                    "description": "Capture folder ID returned by appshot_list (e.g. 20261204T180500Z).",
                },
                "include_text": {
                    "type": "boolean",
                    "default": True,
                    "description": "Include extracted Accessibility UI text (ax_text).",
                },
                "max_text_chars": {
                    "type": "integer",
                    "default": 14000,
                    "description": "Maximum characters of ax_text to return before truncating.",
                },
            },
            "required": ["id"],
        },
    },
]

HANDLERS = {
    "appshot_latest": tool_appshot_latest,
    "appshot_list": tool_appshot_list,
    "appshot_get": tool_appshot_get,
}


def handle_request(req: dict[str, Any]) -> dict[str, Any] | None:
    req_id = req.get("id")
    method = req.get("method")
    params = req.get("params") or {}

    if method == "initialize":
        proto = params.get("protocolVersion") or "2024-11-05"
        return {
            "jsonrpc": "2.0",
            "id": req_id,
            "result": {
                "protocolVersion": proto,
                "capabilities": {"tools": {}},
                "serverInfo": {"name": SERVER_NAME, "version": SERVER_VERSION},
            },
        }
    if method == "notifications/initialized":
        return None
    if method == "ping":
        return {"jsonrpc": "2.0", "id": req_id, "result": {}}
    if method == "tools/list":
        return {"jsonrpc": "2.0", "id": req_id, "result": {"tools": TOOLS}}
    if method == "tools/call":
        name = params.get("name")
        arguments = params.get("arguments") or {}
        if not isinstance(arguments, dict):
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "isError": True,
                    "content": [{"type": "text", "text": json.dumps({"ok": False, "error": "arguments must be an object"})}],
                },
            }
        handler = HANDLERS.get(name)
        if not handler:
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "isError": True,
                    "content": [{"type": "text", "text": f"Unknown tool: {name}"}],
                },
            }
        try:
            out = handler(arguments)
            is_err = not out.get("ok", True)
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "isError": is_err,
                    "content": [{"type": "text", "text": json.dumps(out, ensure_ascii=False, indent=2)}],
                },
            }
        except Exception as exc:
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "isError": True,
                    "content": [{"type": "text", "text": json.dumps({"ok": False, "error": str(exc)})}],
                },
            }
    if req_id is not None:
        return {
            "jsonrpc": "2.0",
            "id": req_id,
            "error": {"code": -32601, "message": f"Method not found: {method}"},
        }
    return None


def main() -> None:
    for raw in sys.stdin:
        raw = raw.strip()
        if not raw:
            continue
        try:
            req = json.loads(raw)
        except json.JSONDecodeError as exc:
            sys.stderr.write(f"[{SERVER_NAME}] invalid JSON: {exc}\n")
            sys.stderr.flush()
            continue

        resp = handle_request(req)
        if resp is not None:
            sys.stdout.write(json.dumps(resp, ensure_ascii=False) + "\n")
            sys.stdout.flush()


if __name__ == "__main__":
    main()
