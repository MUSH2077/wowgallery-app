"""Font subsetting and bundled font guard for WowGallery (T-03).

Stdlib-only guard mode (`--check-dir`) verifies that no oversized full CJK
font files are committed into bundled Flutter assets. Optional subsetting mode
(`--input` / `--output`) uses `fontTools` when installed to produce compact
display-font subsets capped at <= 200 KiB.
"""

from __future__ import annotations

import argparse
from pathlib import Path
import sys

KIB = 1024
DEFAULT_MAX_FONT_BYTES = 200 * KIB
FONT_EXTENSIONS = frozenset({".ttf", ".otf", ".ttc", ".woff", ".woff2"})
DEFAULT_SUBSET_CHARS = (
    "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
    " !\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~·—…「」『』（）【】《》，。、：；！？"
)


def check_bundled_fonts(
    fonts_dir: Path,
    max_font_bytes: int = DEFAULT_MAX_FONT_BYTES,
) -> list[str]:
    """Return violations for any bundled font exceeding max_font_bytes."""
    if not fonts_dir.exists():
        return []
    violations: list[str] = []
    for path in sorted(fonts_dir.rglob("*")):
        if not path.is_file():
            continue
        if path.suffix.lower() not in FONT_EXTENSIONS:
            continue
        size = path.stat().st_size
        if size > max_font_bytes:
            rel = path.relative_to(fonts_dir).as_posix()
            violations.append(
                f"Bundled font '{rel}' is {size / KIB:.1f} KiB "
                f"(limit {max_font_bytes / KIB:.1f} KiB); subset it or "
                f"deliver full CJK fonts via on-demand download."
            )
    return violations


def subset_font(
    input_path: Path,
    output_path: Path,
    text: str,
    max_font_bytes: int = DEFAULT_MAX_FONT_BYTES,
) -> int:
    """Create a compact subset of input_path containing characters in text."""
    try:
        from fontTools.subset import Options, Subsetter, load_font, save_font
    except ImportError as exc:
        raise RuntimeError(
            "fontTools is required for font subsetting (`pip install fonttools`)."
        ) from exc

    options = Options()
    options.layout_features = ["kern", "liga"]
    options.hinting = False
    options.desubroutinize = True
    font = load_font(str(input_path), options)
    subsetter = Subsetter(options=options)
    subsetter.populate(text=text)
    subsetter.subset(font)
    output_path.parent.mkdir(parents=True, exist_ok=True)
    save_font(font, str(output_path), options)
    out_size = output_path.stat().st_size
    if out_size > max_font_bytes:
        raise ValueError(
            f"Subset output is {out_size / KIB:.1f} KiB, exceeding "
            f"{max_font_bytes / KIB:.1f} KiB limit."
        )
    return out_size


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Check bundled font size limits or generate compact font subsets."
    )
    parser.add_argument(
        "--check-dir",
        type=Path,
        default=None,
        help="Directory to scan for oversized bundled fonts.",
    )
    parser.add_argument("--input", type=Path, default=None, help="Source font path.")
    parser.add_argument("--output", type=Path, default=None, help="Subset output path.")
    parser.add_argument(
        "--chars-file",
        type=Path,
        default=None,
        help="Optional UTF-8 file of characters to keep in the subset.",
    )
    parser.add_argument(
        "--max-bytes",
        type=int,
        default=DEFAULT_MAX_FONT_BYTES,
        help="Maximum allowed font size in bytes (default: 200 KiB).",
    )
    args = parser.parse_args(argv)

    if args.check_dir is not None:
        issues = check_bundled_fonts(args.check_dir, max_font_bytes=args.max_bytes)
        if issues:
            for item in issues:
                sys.stderr.write(f"FAIL {item}\n")
            return 1
        sys.stdout.write(
            f"PASS bundled font guard ({args.check_dir.as_posix()} <= "
            f"{args.max_bytes / KIB:.1f} KiB)\n"
        )
        return 0

    if args.input and args.output:
        text = DEFAULT_SUBSET_CHARS
        if args.chars_file is not None:
            text += args.chars_file.read_text(encoding="utf-8")
        out_size = subset_font(
            args.input, args.output, text=text, max_font_bytes=args.max_bytes
        )
        sys.stdout.write(
            f"Wrote subset {args.output.name} ({out_size / KIB:.1f} KiB)\n"
        )
        return 0

    parser.error("Specify either --check-dir or both --input and --output.")
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
