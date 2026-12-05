from __future__ import annotations

import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
MCP_SCRIPT = REPO_ROOT / "plugin" / "scripts" / "appshot_mcp.py"
PLUGIN_DIR = REPO_ROOT / "plugin"

SPEC = importlib.util.spec_from_file_location("appshot_mcp", MCP_SCRIPT)
assert SPEC is not None and SPEC.loader is not None
appshot_mcp = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(appshot_mcp)


def write_capture(
    base_dir: Path,
    folder_id: str,
    *,
    app_name: str = "Google Chrome",
    window_title: str = "Antigravity Docs",
    url: str = "https://antigravity.google/",
    ax_text: str = "Hello from Appshot",
    selected_text: str | None = None,
    focused_element: str | None = None,
    captured_epoch: int | None = None,
    write_latest: bool = False,
) -> dict:
    cap_dir = base_dir / folder_id
    cap_dir.mkdir(parents=True, exist_ok=True)
    img_path = cap_dir / "window.png"
    img_path.write_bytes(b"\x89PNG\r\n\x1a\n")
    meta = {
        "app_name": app_name,
        "bundle_id": "com.google.Chrome",
        "pid": 1234,
        "window_id": 42,
        "window_title": window_title,
        "url": url,
        "ax_trusted": True,
        "ax_text": ax_text,
        "timestamp": folder_id,
        "captured_epoch": int(time.time() - 5) if captured_epoch is None else captured_epoch,
        "image_path": str(img_path),
        "captured_window_only": True,
    }
    if selected_text is not None:
        meta["selected_text"] = selected_text
    if focused_element is not None:
        meta["focused_element"] = focused_element
    payload = json.dumps(meta, indent=2)
    (cap_dir / "meta.json").write_text(payload, encoding="utf-8")
    if write_latest:
        (base_dir / "latest.json").write_text(payload, encoding="utf-8")
        (base_dir / "latest.png").write_bytes(b"\x89PNG\r\n\x1a\n")
    return meta


class TestPluginManifest(unittest.TestCase):
    def test_plugin_json_schema(self) -> None:
        manifest_path = PLUGIN_DIR / "plugin.json"
        data = json.loads(manifest_path.read_text(encoding="utf-8"))
        allowed_keys = {
            "name",
            "displayName",
            "description",
            "logo",
            "suggestedPrompts",
            "version",
            "author",
            "homepage",
            "repository",
            "disabled",
        }
        self.assertTrue(set(data.keys()).issubset(allowed_keys))
        self.assertEqual(data["name"], "antigravity-appshot")
        self.assertTrue((PLUGIN_DIR / data["logo"]).is_file())
        self.assertEqual(len(data["suggestedPrompts"]), 3)
        for prompt in data["suggestedPrompts"]:
            self.assertTrue(isinstance(prompt, str) and prompt.strip())

    def test_skill_frontmatter(self) -> None:
        skill_path = PLUGIN_DIR / "skills" / "appshot" / "SKILL.md"
        text = skill_path.read_text(encoding="utf-8")
        self.assertTrue(text.startswith("---\n"))
        self.assertIn("name: appshot", text)
        self.assertIn("description:", text)
        self.assertIn("untrusted", text.lower())


class TestAppshotMCP(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.base_dir = Path(self._tmp.name)
        self._old_env = os.environ.get("ANTIGRAVITY_APPSHOT_DIR")
        os.environ["ANTIGRAVITY_APPSHOT_DIR"] = str(self.base_dir)

    def tearDown(self) -> None:
        if self._old_env is None:
            os.environ.pop("ANTIGRAVITY_APPSHOT_DIR", None)
        else:
            os.environ["ANTIGRAVITY_APPSHOT_DIR"] = self._old_env
        self._tmp.cleanup()

    def test_latest_when_empty(self) -> None:
        res = appshot_mcp.tool_appshot_latest({})
        self.assertFalse(res["ok"])
        self.assertIn("No Appshot found", res["error"])

    def test_latest_and_truncation_and_list_recent(self) -> None:
        write_capture(self.base_dir, "20261204T100001Z", window_title="Older Window")
        write_capture(
            self.base_dir,
            "20261204T100002Z",
            window_title="Latest Window",
            ax_text="A" * 500,
            write_latest=True,
        )

        res = appshot_mcp.tool_appshot_latest({"max_text_chars": 100, "list_recent": 2})
        self.assertTrue(res["ok"])
        snap = res["appshot"]
        self.assertEqual(snap["window_title"], "Latest Window")
        self.assertTrue(snap["ax_text_truncated"])
        self.assertEqual(snap["ax_text_length"], 500)
        self.assertIn("...[truncated]", snap["ax_text"])
        self.assertGreaterEqual(snap["age_seconds"], 0.0)
        self.assertEqual(len(snap["recent_appshots"]), 2)
        self.assertEqual(snap["recent_appshots"][0]["id"], "20261204T100002Z")

        no_text = appshot_mcp.tool_appshot_latest({"include_text": False})
        self.assertTrue(no_text["ok"])
        self.assertNotIn("ax_text", no_text["appshot"])
        self.assertEqual(no_text["appshot"]["ax_text_length"], 500)

    def test_list_and_get_and_path_traversal_blocked(self) -> None:
        write_capture(self.base_dir, "20261204T090000Z", window_title="First")
        write_capture(self.base_dir, "20261204T090500Z", window_title="Second", write_latest=True)
        # Corrupt folder should be skipped cleanly
        bad_dir = self.base_dir / "20261204T090100Z"
        bad_dir.mkdir()
        (bad_dir / "meta.json").write_text("{not valid json", encoding="utf-8")

        listed = appshot_mcp.tool_appshot_list({"limit": 10})
        self.assertTrue(listed["ok"])
        ids = [item["id"] for item in listed["appshots"]]
        self.assertEqual(ids, ["20261204T090500Z", "20261204T090000Z"])

        fetched = appshot_mcp.tool_appshot_get({"id": "20261204T090000Z"})
        self.assertTrue(fetched["ok"])
        self.assertEqual(fetched["appshot"]["window_title"], "First")

        for bad_id in ("", "..", "../etc", "/etc/passwd", "a/b", "20261204T090000Z/../x"):
            res = appshot_mcp.tool_appshot_get({"id": bad_id})
            self.assertFalse(res["ok"], f"Expected failure for bad id: {bad_id!r}")

        # Symlink escaping base_dir must be rejected by BOTH appshot_get and appshot_list
        outside = Path(tempfile.mkdtemp())
        try:
            (outside / "meta.json").write_text('{"timestamp":"20261204T999999Z","app_name":"Secret"}', encoding="utf-8")
            (self.base_dir / "escape-link").symlink_to(outside)
            res = appshot_mcp.tool_appshot_get({"id": "escape-link"})
            self.assertFalse(res["ok"])
            listed_after = appshot_mcp.tool_appshot_list({"limit": 10})
            self.assertNotIn("escape-link", [item["id"] for item in listed_after["appshots"]])

            # Real directory containing a symlinked meta.json escaping outside must also be rejected
            symlink_meta_dir = self.base_dir / "20261204T091000Z"
            symlink_meta_dir.mkdir()
            (symlink_meta_dir / "meta.json").symlink_to(outside / "meta.json")
            res_meta_link = appshot_mcp.tool_appshot_get({"id": "20261204T091000Z"})
            self.assertFalse(res_meta_link["ok"])
            listed_after2 = appshot_mcp.tool_appshot_list({"limit": 10})
            self.assertNotIn("20261204T091000Z", [item["id"] for item in listed_after2["appshots"]])
        finally:
            (outside / "meta.json").unlink(missing_ok=True)
            outside.rmdir()

    def test_diff_default_and_explicit_ids(self) -> None:
        # Less than 2 captures returns clear error
        write_capture(
            self.base_dir,
            "20261204T110000Z",
            window_title="Step 1",
            ax_text="[Window] Step 1\n  [Button] Start\n  Status: Idle",
            selected_text="Idle",
            focused_element="[Button] Start [focused]",
        )
        only_one = appshot_mcp.tool_appshot_diff({})
        self.assertFalse(only_one["ok"])

        write_capture(
            self.base_dir,
            "20261204T110500Z",
            window_title="Step 2",
            ax_text="[Window] Step 2\n  [Button] Stop\n  Status: Running",
            selected_text="Running",
            focused_element="[Button] Stop [focused]",
            write_latest=True,
        )

        diff = appshot_mcp.tool_appshot_diff({})
        self.assertTrue(diff["ok"])
        self.assertTrue(diff["has_changes"])
        self.assertEqual(diff["before"]["id"], "20261204T110000Z")
        self.assertEqual(diff["after"]["id"], "20261204T110500Z")
        self.assertEqual(diff["metadata_changes"]["window_title"], {"before": "Step 1", "after": "Step 2"})
        self.assertEqual(diff["metadata_changes"]["selected_text"], {"before": "Idle", "after": "Running"})
        self.assertIn("-[Button] Start", diff["ax_text_diff"].replace("  ", ""))
        self.assertIn("+[Button] Stop", diff["ax_text_diff"].replace("  ", ""))

        # Path traversal blocked on diff
        bad = appshot_mcp.tool_appshot_diff({"id_a": "../etc", "id_b": "20261204T110500Z"})
        self.assertFalse(bad["ok"])

    def test_stdio_jsonrpc_protocol_with_system_python(self) -> None:
        write_capture(self.base_dir, "20261204T120000Z", window_title="Live RPC Test", write_latest=True)
        messages = [
            {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2024-11-05"}},
            {"jsonrpc": "2.0", "method": "notifications/initialized"},
            {"jsonrpc": "2.0", "id": 2, "method": "ping"},
            {"jsonrpc": "2.0", "id": 3, "method": "tools/list"},
            {"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "appshot_latest", "arguments": {}}},
            {"jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": {"name": "nonexistent", "arguments": {}}},
            {"jsonrpc": "2.0", "id": 6, "method": "unknown/method"},
        ]
        stdin_text = "\n".join(json.dumps(m) for m in messages) + "\n{broken json\n"
        env = dict(os.environ, ANTIGRAVITY_APPSHOT_DIR=str(self.base_dir))
        proc = subprocess.run(
            ["/usr/bin/python3", str(MCP_SCRIPT)],
            input=stdin_text,
            text=True,
            capture_output=True,
            env=env,
            check=True,
        )
        responses = [json.loads(line) for line in proc.stdout.splitlines() if line.strip()]
        by_id = {r["id"]: r for r in responses}
        self.assertEqual(set(by_id.keys()), {1, 2, 3, 4, 5, 6})
        self.assertEqual(by_id[1]["result"]["serverInfo"]["name"], "antigravity-appshot")
        self.assertEqual(by_id[2]["result"], {})
        tool_names = [t["name"] for t in by_id[3]["result"]["tools"]]
        self.assertEqual(tool_names, ["appshot_latest", "appshot_list", "appshot_get", "appshot_diff"])
        self.assertFalse(by_id[4]["result"]["isError"])
        payload = json.loads(by_id[4]["result"]["content"][0]["text"])
        self.assertEqual(payload["appshot"]["window_title"], "Live RPC Test")
        self.assertTrue(by_id[5]["result"]["isError"])
        self.assertEqual(by_id[6]["error"]["code"], -32601)


if __name__ == "__main__":
    unittest.main()
