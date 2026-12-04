from __future__ import annotations

import json
import os
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent


class TestInstallerEndToEnd(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.fake_home = Path(self._tmp.name)
        self.env = dict(os.environ)
        self.env["HOME"] = str(self.fake_home)
        self.env.pop("ANTIGRAVITY_APPSHOT_DIR", None)

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def test_install_capture_mcp_and_uninstall_in_isolated_home(self) -> None:
        # 1. Install into isolated HOME without touching host LaunchAgents
        install_proc = subprocess.run(
            ["/bin/bash", str(REPO_ROOT / "install.sh"), "--no-launch-agent"],
            cwd=str(REPO_ROOT),
            env=self.env,
            text=True,
            capture_output=True,
            check=True,
        )
        self.assertIn("Installation complete!", install_proc.stdout)

        app_path = self.fake_home / "Applications" / "Antigravity Appshot.app"
        app_bin = app_path / "Contents" / "MacOS" / "AntigravityAppshot"
        cli_bin = self.fake_home / ".local" / "bin" / "agy-appshot"
        plugin_dir = self.fake_home / ".gemini" / "config" / "plugins" / "antigravity-appshot"
        captures_dir = self.fake_home / ".gemini" / "appshots"

        self.assertTrue(app_bin.is_file())
        self.assertTrue(cli_bin.is_file())
        self.assertTrue((plugin_dir / "plugin.json").is_file())
        self.assertTrue((plugin_dir / "mcp_config.json").is_file())
        self.assertTrue((plugin_dir / ".managed-by").is_file())
        self.assertTrue((plugin_dir / "assets" / "logo.svg").is_file())
        self.assertTrue((plugin_dir / "skills" / "appshot" / "SKILL.md").is_file())
        self.assertTrue((plugin_dir / "scripts" / "appshot_mcp.py").is_file())

        # Verify 0700 privacy permissions on ~/.gemini/appshots
        mode = stat.S_IMODE(captures_dir.stat().st_mode)
        self.assertEqual(mode, 0o700)

        # 2. Verify bundle check and CLI flags
        bundle_check = subprocess.run(
            [str(cli_bin), "--check-bundle"],
            env=self.env,
            text=True,
            capture_output=True,
            check=True,
        )
        bundle_json = json.loads(bundle_check.stdout)
        self.assertTrue(bundle_json["ok"])
        self.assertEqual(bundle_json["bundle_id"], "io.github.anopows.antigravity-appshot")

        version_out = subprocess.run(
            [str(cli_bin), "--version"],
            env=self.env,
            text=True,
            capture_output=True,
            check=True,
        )
        self.assertIn("antigravity-appshot", version_out.stdout)

        # 3. Verify --doctor JSON reports plugin installed & writable storage
        doctor_proc = subprocess.run(
            [str(cli_bin), "--doctor", "--json"],
            env=self.env,
            text=True,
            capture_output=True,
        )
        doctor_json = json.loads(doctor_proc.stdout)
        self.assertTrue(doctor_json["plugin_installed"])
        self.assertTrue(doctor_json["storage_dir_writable"])
        self.assertEqual(doctor_json["hotkey"], "⌃⌥S")

        # 4. Run a real capture via CLI into the isolated HOME (no clipboard side effects)
        cap_proc = subprocess.run(
            [str(cli_bin), "--capture", "--no-clipboard", "--json"],
            env=self.env,
            text=True,
            capture_output=True,
            check=True,
        )
        cap_meta = json.loads(cap_proc.stdout)
        self.assertTrue(cap_meta["timestamp"])
        self.assertTrue((captures_dir / "latest.json").is_file())

        # 5. Invoke the exact MCP server command generated in mcp_config.json
        mcp_cfg = json.loads((plugin_dir / "mcp_config.json").read_text(encoding="utf-8"))
        server_cfg = mcp_cfg["mcpServers"]["antigravity-appshot"]
        cmd = [server_cfg["command"], *server_cfg["args"]]
        reqs = (
            json.dumps({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2024-11-05"}})
            + "\n"
            + json.dumps({"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": "appshot_latest", "arguments": {}}})
            + "\n"
        )
        mcp_proc = subprocess.run(
            cmd,
            input=reqs,
            env=self.env,
            text=True,
            capture_output=True,
            check=True,
        )
        mcp_lines = [json.loads(line) for line in mcp_proc.stdout.splitlines() if line.strip()]
        latest_payload = json.loads(mcp_lines[1]["result"]["content"][0]["text"])
        self.assertTrue(latest_payload["ok"])
        self.assertEqual(latest_payload["appshot"]["timestamp"], cap_meta["timestamp"])

        # 6. Uninstall (default keeps captures; --no-launch-agent keeps host launchd untouched)
        subprocess.run(
            ["/bin/bash", str(REPO_ROOT / "uninstall.sh"), "--no-launch-agent"],
            cwd=str(REPO_ROOT),
            env=self.env,
            text=True,
            capture_output=True,
            check=True,
        )
        self.assertFalse(app_path.exists())
        self.assertFalse(plugin_dir.exists())
        self.assertFalse(cli_bin.exists())
        self.assertTrue(captures_dir.exists(), "Captures should be preserved without --purge-captures")

        # 7. Uninstall with --purge-captures removes captures too
        subprocess.run(
            ["/bin/bash", str(REPO_ROOT / "uninstall.sh"), "--no-launch-agent", "--purge-captures"],
            cwd=str(REPO_ROOT),
            env=self.env,
            text=True,
            capture_output=True,
            check=True,
        )
        self.assertFalse(captures_dir.exists())

    def test_install_refuses_unrelated_existing_app_plugin_or_cli(self) -> None:
        # Unrelated app
        fake_app = self.fake_home / "Applications" / "Antigravity Appshot.app" / "Contents"
        fake_app.mkdir(parents=True)
        (fake_app / "Info.plist").write_text(
            '<?xml version="1.0" encoding="UTF-8"?>\n'
            '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
            '<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.other.unrelated</string></dict></plist>\n',
            encoding="utf-8",
        )
        proc = subprocess.run(
            ["/bin/bash", str(REPO_ROOT / "install.sh"), "--no-launch-agent"],
            cwd=str(REPO_ROOT),
            env=self.env,
            text=True,
            capture_output=True,
        )
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn("--replace-existing", proc.stderr)
        (fake_app / "Info.plist").unlink()
        fake_app.rmdir()
        fake_app.parent.rmdir()

        # Unmanaged CLI symlink (must not overwrite or follow symlink!)
        cli_dir = self.fake_home / ".local" / "bin"
        cli_dir.mkdir(parents=True)
        target_script = self.fake_home / "user_script.sh"
        target_script.write_text("#!/bin/bash\necho untouched\n", encoding="utf-8")
        (cli_dir / "agy-appshot").symlink_to(target_script)
        proc_cli = subprocess.run(
            ["/bin/bash", str(REPO_ROOT / "install.sh"), "--no-launch-agent"],
            cwd=str(REPO_ROOT),
            env=self.env,
            text=True,
            capture_output=True,
        )
        self.assertNotEqual(proc_cli.returncode, 0)
        self.assertIn("unmanaged CLI", proc_cli.stderr)
        self.assertIn("untouched", target_script.read_text(encoding="utf-8"))
        (cli_dir / "agy-appshot").unlink()

        # Unmanaged plugin directory must be refused by install and preserved by uninstall
        plugin_dir = self.fake_home / ".gemini" / "config" / "plugins" / "antigravity-appshot"
        plugin_dir.mkdir(parents=True)
        user_file = plugin_dir / "custom.txt"
        user_file.write_text("keep me", encoding="utf-8")
        proc_plugin = subprocess.run(
            ["/bin/bash", str(REPO_ROOT / "install.sh"), "--no-launch-agent"],
            cwd=str(REPO_ROOT),
            env=self.env,
            text=True,
            capture_output=True,
        )
        self.assertNotEqual(proc_plugin.returncode, 0)
        self.assertIn("unmanaged Antigravity plugin", proc_plugin.stderr)

        subprocess.run(
            ["/bin/bash", str(REPO_ROOT / "uninstall.sh"), "--no-launch-agent"],
            cwd=str(REPO_ROOT),
            env=self.env,
            text=True,
            capture_output=True,
            check=True,
        )
        self.assertTrue(user_file.is_file(), "uninstall must not delete unmanaged plugin directory")


if __name__ == "__main__":
    unittest.main()
