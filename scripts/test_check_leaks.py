"""Unit and integration tests for scripts/check_leaks.py."""

from __future__ import annotations

import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPT_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(SCRIPT_DIR))

import check_leaks  # noqa: E402


class LeakGuardTests(unittest.TestCase):
    def test_forbidden_filenames_and_extensions(self) -> None:
        blocked = [
            "client/android/key.properties",
            "client/android/local.properties",
            ".env",
            ".env.local",
            "secrets/signing.dpapi",
            "secrets/release.p12",
            "certs/private.pem",
            "certs/app.jks",
            "devices.local.json",
            ".local-private/notes.txt",
            "bugreport-device-2026.zip",
            "config/cookies.txt",
        ]
        for path in blocked:
            findings = check_leaks.check_path_rules(path)
            self.assertTrue(findings, f"Expected {path} to be blocked")

        allowed = [
            "config/gallery-dl.conf.example",
            "devices.local.json.template",
            "scripts/check_leaks.py",
            "README.md",
        ]
        for path in allowed:
            self.assertEqual(check_leaks.check_path_rules(path), [], f"Unexpected block on {path}")

    def test_detects_private_key_pem_without_echoing_secret(self) -> None:
        header = "-----BEGIN " + "RSA PRIVATE KEY-----"
        findings = check_leaks.scan_bytes("notes.txt", (header + "\nbody\n").encode(), {})
        self.assertTrue(any(f.rule == "private-key-pem" for f in findings))

    def test_detects_provider_tokens(self) -> None:
        gh_tok = "ghp_" + "A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6Q7r8"
        aws_tok = "AKIA" + "1234567890ABCDEF"
        g_tok = "AIza" + "SyA1234567890abcdefGHIJKLMN_1234567"
        for tok, expected_rule in (
            (gh_tok, "github-token"),
            (aws_tok, "aws-access-key"),
            (g_tok, "google-api-key"),
        ):
            findings = check_leaks.scan_bytes("src/demo.dart", f"const v = '{tok}';\n".encode(), {})
            self.assertTrue(
                any(f.rule == expected_rule for f in findings),
                f"Expected {expected_rule} for synthetic token",
            )

    def test_hardcoded_secret_assignment_and_placeholder_allowlist(self) -> None:
        real_like = "const client_secret = '" + "9z8Y7x6W5v4U3t2S1r0Q9p8O" + "';\n"
        map_like = "final m = {'client_secret': '" + "9z8Y7x6W5v4U3t2S1r0Q9p8O" + "'};\n"
        camel_like = "const apiKey = '" + "aB1cD2eF3gH4iJ5kL6mN7oP8" + "';\n"
        for sample in (real_like, map_like, camel_like):
            findings = check_leaks.scan_bytes("plugins/demo/entry.dart", sample.encode(), {})
            self.assertTrue(
                any(f.rule == "hardcoded-secret" for f in findings),
                f"Expected hardcoded-secret on {sample!r}",
            )

        placeholders = [
            "const client_secret = 'example_placeholder_value_1234';\n",
            "const api_key = 'synthetic_test_key_for_unit_test';\n",
            "const access_token = 'mock_access_token_value';\n",
            "const refresh_token = 'refresh_token_expired_key';\n",
        ]
        for line in placeholders:
            findings = check_leaks.scan_bytes("test/demo_test.dart", line.encode(), {})
            self.assertEqual(findings, [], f"False positive on placeholder: {line!r}")

    def test_detects_local_user_paths(self) -> None:
        win_path = "C:\\" + "Users\\" + "alice123\\Documents\\sample.png\n"
        unix_path = "/" + "Users/" + "alice123/Documents/sample.png\n"
        safe_doc = "C:\\" + "Users\\" + "<user>\\Documents\\sample.png\n"

        self.assertTrue(
            any(f.rule == "windows-user-path" for f in check_leaks.scan_bytes("doc.md", win_path.encode(), {}))
        )
        self.assertTrue(
            any(f.rule == "unix-user-path" for f in check_leaks.scan_bytes("doc.md", unix_path.encode(), {}))
        )
        self.assertEqual(check_leaks.scan_bytes("doc.md", safe_doc.encode(), {}), [])

    def test_local_marker_sha256_matching(self) -> None:
        serial = "SYNTH-DEV-99887766"
        digest = hashlib.sha256(serial.encode("utf-8")).hexdigest()
        with tempfile.TemporaryDirectory() as tmp:
            markers_file = Path(tmp) / "local-markers.json"
            markers_file.write_text(
                json.dumps({"schema": 1, "deviceSerialSha256": [digest]}),
                encoding="utf-8",
            )
            loaded = check_leaks.load_local_markers(override_path=markers_file, enabled=True)
            findings = check_leaks.scan_bytes("docs/run.md", f"adb -s {serial} devices\n".encode(), loaded)
            self.assertTrue(any(f.rule == "local-marker-deviceSerialSha256" for f in findings))

    def test_staged_mode_blocks_secret_in_temp_git_repo(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            subprocess.check_call(["git", "init", "-q"], cwd=repo)
            (repo / "clean.txt").write_text("hello world\n", encoding="utf-8")
            subprocess.check_call(["git", "add", "clean.txt"], cwd=repo)
            rc_clean = check_leaks.main(["--staged", "--root", str(repo), "--no-local-markers"])
            self.assertEqual(rc_clean, 0)

            bad = "ghp_" + "Z9y8X7w6V5u4T3s2R1q0P9o8N7m6L5k4J3i2"
            (repo / "leak.txt").write_text(f"token={bad}\n", encoding="utf-8")
            subprocess.check_call(["git", "add", "leak.txt"], cwd=repo)
            rc_bad = check_leaks.main(["--staged", "--root", str(repo), "--no-local-markers"])
            self.assertEqual(rc_bad, 1)


if __name__ == "__main__":
    unittest.main()
