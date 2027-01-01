"""Unit tests for scripts/apk_size_budget.py."""

from __future__ import annotations

import json
from pathlib import Path
import sys
import tempfile
import unittest
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
import apk_size_budget  # noqa: E402


def _write_synthetic_apk(
    path: Path,
    entries: list[tuple[str, bytes, int]],
) -> None:
    with zipfile.ZipFile(path, "w") as zf:
        for name, data, compress_type in entries:
            zf.writestr(
                zipfile.ZipInfo(name),
                data,
                compress_type=compress_type,
            )


class ApkSizeBudgetTest(unittest.TestCase):
    def test_analyzes_abis_store_detection_and_categories(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            apk = Path(tmp) / "sample-fat.apk"
            _write_synthetic_apk(
                apk,
                [
                    ("lib/arm64-v8a/libapp.so", b"A" * 200_000, zipfile.ZIP_STORED),
                    ("lib/x86_64/libapp.so", b"B" * 150_000, zipfile.ZIP_DEFLATED),
                    ("classes.dex", b"D" * 100_000, zipfile.ZIP_DEFLATED),
                    (
                        "assets/flutter_assets/fonts/MaterialIcons-Regular.otf",
                        bytes(range(256)) * 200,
                        zipfile.ZIP_STORED,
                    ),
                    (
                        "assets/flutter_assets/shaders/glass_surface.frag",
                        b"void main(){}" * 200,
                        zipfile.ZIP_DEFLATED,
                    ),
                    ("res/a.png", b"P" * 50_000, zipfile.ZIP_STORED),
                    ("resources.arsc", b"R" * 20_000, zipfile.ZIP_STORED),
                ],
            )
            report = apk_size_budget.analyze_apk(apk)

            self.assertEqual(report["apk_name"], "sample-fat.apk")
            self.assertNotIn(tmp, json.dumps(report))
            self.assertEqual(set(report["abis"].keys()), {"arm64-v8a", "x86_64"})
            self.assertEqual(
                report["abis"]["arm64-v8a"]["uncompressed_so_files"],
                ["libapp.so"],
            )
            self.assertEqual(
                report["abis"]["x86_64"]["uncompressed_so_files"],
                [],
            )
            self.assertLess(report["abis"]["x86_64"]["compression_ratio"], 0.1)
            self.assertEqual(report["asset_checks"]["shader_count"], 1)
            self.assertEqual(
                report["asset_checks"]["material_icons_compressed_bytes"],
                51_200,
            )

    def test_budget_check_flags_fat_uncompressed_and_large_assets(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            apk = Path(tmp) / "fat.apk"
            _write_synthetic_apk(
                apk,
                [
                    ("lib/arm64-v8a/libapp.so", b"A" * 500_000, zipfile.ZIP_STORED),
                    ("lib/x86_64/libapp.so", b"B" * 500_000, zipfile.ZIP_STORED),
                    (
                        "assets/flutter_assets/assets/icon/huge.png",
                        bytes(range(256)) * 2000,
                        zipfile.ZIP_STORED,
                    ),
                    (
                        "assets/flutter_assets/fonts/MaterialIcons-Regular.otf",
                        bytes(range(256)) * 200,
                        zipfile.ZIP_STORED,
                    ),
                ],
            )
            report = apk_size_budget.analyze_apk(apk)
            profile = {
                "max_total_bytes": 500_000,
                "max_abi_count": 1,
                "forbidden_abis": ["x86_64"],
                "require_compressed_jni_libs": True,
                "max_material_icons_bytes": 32_768,
                "max_single_asset_bytes": 262_144,
            }
            violations = apk_size_budget.evaluate_budget(
                report, profile, "split_arm64_pre_mpv"
            )
            joined = "\n".join(violations)
            self.assertIn("exceeds budget", joined)
            self.assertIn("bundles 2 ABIs", joined)
            self.assertIn("forbidden ABIs present: x86_64", joined)
            self.assertIn("uncompressed (STORE) .so files", joined)
            self.assertIn("MaterialIcons-Regular.otf", joined)
            self.assertIn("huge.png", joined)

    def test_split_compressed_apk_passes_strict_profile(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            apk = Path(tmp) / "arm64-clean.apk"
            _write_synthetic_apk(
                apk,
                [
                    ("lib/arm64-v8a/libapp.so", b"A" * 200_000, zipfile.ZIP_DEFLATED),
                    ("classes.dex", b"D" * 100_000, zipfile.ZIP_DEFLATED),
                    (
                        "assets/flutter_assets/fonts/MaterialIcons-Regular.otf",
                        b"I" * 2_000,
                        zipfile.ZIP_DEFLATED,
                    ),
                    (
                        "assets/flutter_assets/assets/icon/logo.webp",
                        b"W" * 12_000,
                        zipfile.ZIP_STORED,
                    ),
                ],
            )
            budget_path = Path(__file__).resolve().parent / "apk_size_budget.json"
            rc = apk_size_budget.main(
                [
                    "--apk",
                    str(apk),
                    "--budget",
                    str(budget_path),
                    "--profile",
                    "split_arm64_pre_mpv",
                    "--check",
                ]
            )
            self.assertEqual(rc, 0)

    def test_size_warnings_do_not_hide_packaging_errors(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            apk = Path(folder) / "sample.apk"
            budget = apk.with_suffix(".json")
            output = apk.with_suffix(".report")
            budget.write_text(json.dumps({"profiles": {"test": {
                "max_total_bytes": 1, "max_assets_bytes": 1,
                "forbidden_abis": ["x86"],
            }}}), encoding="utf-8")
            args = ["--apk", str(apk), "--budget", str(budget),
                    "--profile", "test", "--check", "--json-out", str(output)]
            entries = [("assets/a.png", b"large", zipfile.ZIP_STORED)]
            _write_synthetic_apk(apk, entries)
            self.assertEqual(apk_size_budget.main(args), 0)
            result = json.loads(output.read_text(encoding="utf-8"))
            self.assertEqual(len(result["warnings"]), 2)
            self.assertEqual(result["violations"], [])
            _write_synthetic_apk(apk, entries + [
                ("lib/x86/libapp.so", b"app", zipfile.ZIP_DEFLATED),
            ])
            self.assertEqual(apk_size_budget.main(args), 1)
            result = json.loads(output.read_text(encoding="utf-8"))
            self.assertEqual(len(result["warnings"]), 2)
            self.assertIn("forbidden ABIs", result["violations"][0])

    def test_compare_regression_threshold(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base_apk = Path(tmp) / "base.apk"
            new_apk = Path(tmp) / "new.apk"
            _write_synthetic_apk(
                base_apk,
                [("lib/arm64-v8a/libapp.so", bytes(range(256)) * 100, zipfile.ZIP_STORED)],
            )
            _write_synthetic_apk(
                new_apk,
                [("lib/arm64-v8a/libapp.so", bytes(range(256)) * 500, zipfile.ZIP_STORED)],
            )
            base_report = apk_size_budget.analyze_apk(base_apk)
            new_report = apk_size_budget.analyze_apk(new_apk)

            diff_fail, violations_fail = apk_size_budget.compare_reports(
                new_report, base_report, max_regression_bytes=10_000
            )
            self.assertGreater(diff_fail["total_delta_bytes"], 10_000)
            self.assertEqual(len(violations_fail), 1)
            self.assertIn("[compare] APK grew", violations_fail[0])

            _, violations_pass = apk_size_budget.compare_reports(
                new_report, base_report, max_regression_bytes=200_000
            )
            self.assertEqual(violations_pass, [])


if __name__ == "__main__":
    unittest.main()
