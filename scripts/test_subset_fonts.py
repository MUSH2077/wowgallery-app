"""Unit tests for scripts/subset_fonts.py."""

from __future__ import annotations

from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import subset_fonts  # noqa: E402


class SubsetFontsTest(unittest.TestCase):
    def test_missing_dir_passes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(
                subset_fonts.check_bundled_fonts(Path(tmp) / "nonexistent"),
                [],
            )

    def test_detects_oversized_bundled_font(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            fonts_dir = Path(tmp) / "fonts"
            fonts_dir.mkdir()
            (fonts_dir / "DisplaySubset.ttf").write_bytes(b"0" * 50_000)
            (fonts_dir / "FullNotoCJK.otf").write_bytes(b"1" * 300_000)
            (fonts_dir / "OFL.txt").write_bytes(b"2" * 300_000)

            issues = subset_fonts.check_bundled_fonts(fonts_dir, max_font_bytes=200 * 1024)
            self.assertEqual(len(issues), 1)
            self.assertIn("FullNotoCJK.otf", issues[0])

    def test_cli_check_dir_exit_codes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            fonts_dir = Path(tmp) / "fonts"
            fonts_dir.mkdir()
            (fonts_dir / "Small.ttf").write_bytes(b"0" * 10_000)
            self.assertEqual(
                subset_fonts.main(["--check-dir", str(fonts_dir)]),
                0,
            )
            (fonts_dir / "TooBig.ttf").write_bytes(b"1" * 250_000)
            self.assertEqual(
                subset_fonts.main(["--check-dir", str(fonts_dir)]),
                1,
            )


if __name__ == "__main__":
    unittest.main()
