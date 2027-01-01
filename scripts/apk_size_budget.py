"""APK size reporting and packaging checks for WowGallery.

Stdlib-only CLI compatible with `python3 -I`. Inspects an Android APK (ZIP)
and reports:
1. Total file size and compressed/uncompressed category totals (lib, assets,
   dex, res, resources.arsc, other).
2. Per-ABI native library (`lib/<abi>/*.so`) totals, compression ratio, and
   uncompressed (ZIP_STORED) shared objects.
3. Top non-native entries and key asset checks (e.g. MaterialIcons tree-shake
   health and largest single asset).
4. Size thresholds produce advisory warnings. With `--check`, packaging
   violations and an explicitly requested baseline regression limit still fail.

Never writes absolute local filesystem paths into generated reports.
"""

from __future__ import annotations

import argparse
from collections import defaultdict
import json
from pathlib import Path, PurePosixPath
import sys
from typing import Any
import zipfile

MIB = 1024 * 1024
KIB = 1024
MATERIAL_ICONS_SUFFIX = "fonts/MaterialIcons-Regular.otf"


def _fmt_mib(num_bytes: int) -> str:
    return f"{num_bytes / MIB:.2f} MiB"


def _fmt_kib(num_bytes: int) -> str:
    return f"{num_bytes / KIB:.1f} KiB"


def _classify_entry(name: str) -> str:
    if name.startswith("lib/"):
        return "lib"
    if name.startswith("assets/"):
        return "assets"
    if name.endswith(".dex") and "/" not in name:
        return "dex"
    if name.startswith("res/"):
        return "res"
    if name == "resources.arsc":
        return "resources_arsc"
    return "other"


def analyze_apk(apk_path: Path, top_n: int = 15) -> dict[str, Any]:
    """Analyze an APK archive and return a portable, path-safe JSON dict."""
    if not apk_path.is_file():
        raise FileNotFoundError(f"APK file not found: {apk_path.name}")

    total_bytes = apk_path.stat().st_size
    categories: dict[str, dict[str, int]] = defaultdict(
        lambda: {"files": 0, "compressed_bytes": 0, "uncompressed_bytes": 0}
    )
    abis: dict[str, dict[str, Any]] = {}
    non_lib_entries: list[dict[str, Any]] = []
    compressed_total = 0
    uncompressed_total = 0

    material_icons_bytes: int | None = None
    largest_asset: dict[str, Any] | None = None
    flutter_shaders_compressed = 0
    flutter_shaders_count = 0

    with zipfile.ZipFile(apk_path, "r") as zf:
        for info in zf.infolist():
            if info.is_dir():
                continue
            name = info.filename
            comp = info.compress_size
            uncomp = info.file_size
            compressed_total += comp
            uncompressed_total += uncomp

            cat = _classify_entry(name)
            cat_bucket = categories[cat]
            cat_bucket["files"] += 1
            cat_bucket["compressed_bytes"] += comp
            cat_bucket["uncompressed_bytes"] += uncomp

            if cat == "lib":
                parts = PurePosixPath(name).parts
                abi = parts[1] if len(parts) >= 3 else "unknown"
                lib_name = parts[-1]
                abi_bucket = abis.setdefault(
                    abi,
                    {
                        "files": 0,
                        "compressed_bytes": 0,
                        "uncompressed_bytes": 0,
                        "uncompressed_so_files": [],
                        "libraries": [],
                    },
                )
                abi_bucket["files"] += 1
                abi_bucket["compressed_bytes"] += comp
                abi_bucket["uncompressed_bytes"] += uncomp
                stored = info.compress_type == zipfile.ZIP_STORED and uncomp > 0
                if stored and lib_name.endswith(".so"):
                    abi_bucket["uncompressed_so_files"].append(lib_name)
                abi_bucket["libraries"].append(
                    {
                        "name": lib_name,
                        "compressed_bytes": comp,
                        "uncompressed_bytes": uncomp,
                        "stored": stored,
                    }
                )
            else:
                entry_record = {
                    "name": name,
                    "compressed_bytes": comp,
                    "uncompressed_bytes": uncomp,
                }
                non_lib_entries.append(entry_record)
                if cat == "assets":
                    if name.endswith(MATERIAL_ICONS_SUFFIX):
                        material_icons_bytes = comp
                    if name.endswith(".frag"):
                        flutter_shaders_count += 1
                        flutter_shaders_compressed += comp
                    if (
                        largest_asset is None
                        or comp > largest_asset["compressed_bytes"]
                    ):
                        largest_asset = entry_record

    for abi_bucket in abis.values():
        uncomp = abi_bucket["uncompressed_bytes"]
        comp = abi_bucket["compressed_bytes"]
        abi_bucket["compression_ratio"] = (
            round(comp / uncomp, 4) if uncomp > 0 else 1.0
        )
        abi_bucket["uncompressed_so_files"].sort()
        abi_bucket["libraries"].sort(
            key=lambda item: (-item["compressed_bytes"], item["name"])
        )

    ordered_categories = {
        key: categories[key]
        for key in sorted(
            categories,
            key=lambda k: (-categories[k]["compressed_bytes"], k),
        )
    }
    ordered_abis = {
        key: abis[key]
        for key in sorted(
            abis,
            key=lambda k: (-abis[k]["compressed_bytes"], k),
        )
    }
    non_lib_entries.sort(
        key=lambda item: (-item["compressed_bytes"], item["name"])
    )

    return {
        "schema_version": 1,
        "apk_name": apk_path.name,
        "total_bytes": total_bytes,
        "compressed_entries_bytes": compressed_total,
        "uncompressed_entries_bytes": uncompressed_total,
        "categories": ordered_categories,
        "abis": ordered_abis,
        "asset_checks": {
            "material_icons_compressed_bytes": material_icons_bytes,
            "largest_asset": largest_asset,
            "shader_count": flutter_shaders_count,
            "shaders_compressed_bytes": flutter_shaders_compressed,
        },
        "top_non_lib_entries": non_lib_entries[: max(0, top_n)],
    }


def evaluate_budget(
    report: dict[str, Any],
    profile_config: dict[str, Any],
    profile_name: str,
    *,
    warnings: list[str] | None = None,
) -> list[str]:
    """Return packaging errors. Without a separate sink, include size findings."""
    violations: list[str] = []
    size_findings = violations if warnings is None else warnings
    total_bytes = report["total_bytes"]
    categories = report["categories"]
    abis = report["abis"]
    asset_checks = report["asset_checks"]

    max_total = profile_config.get("max_total_bytes")
    if max_total is not None and total_bytes > max_total:
        size_findings.append(
            f"[{profile_name}] total APK size {_fmt_mib(total_bytes)} "
            f"exceeds budget {_fmt_mib(max_total)}"
        )

    category_limits = (
        ("dex", "max_dex_bytes"),
        ("assets", "max_assets_bytes"),
        ("res", "max_res_bytes"),
    )
    for cat_key, limit_key in category_limits:
        limit = profile_config.get(limit_key)
        actual = categories.get(cat_key, {}).get("compressed_bytes", 0)
        if limit is not None and actual > limit:
            size_findings.append(
                f"[{profile_name}] category '{cat_key}' {_fmt_mib(actual)} "
                f"exceeds budget {_fmt_mib(limit)}"
            )

    max_abi_count = profile_config.get("max_abi_count")
    if max_abi_count is not None and len(abis) > max_abi_count:
        violations.append(
            f"[{profile_name}] APK bundles {len(abis)} ABIs "
            f"({', '.join(abis.keys())}), max allowed is {max_abi_count}"
        )

    forbidden_abis = set(profile_config.get("forbidden_abis", []))
    present_forbidden = sorted(forbidden_abis & set(abis.keys()))
    if present_forbidden:
        violations.append(
            f"[{profile_name}] forbidden ABIs present: "
            f"{', '.join(present_forbidden)}"
        )

    if profile_config.get("require_compressed_jni_libs"):
        for abi_name, abi_data in abis.items():
            uncomp_sos = abi_data.get("uncompressed_so_files", [])
            if uncomp_sos:
                sample = ", ".join(uncomp_sos[:5])
                suffix = f" (+{len(uncomp_sos) - 5} more)" if len(uncomp_sos) > 5 else ""
                violations.append(
                    f"[{profile_name}] ABI '{abi_name}' has {len(uncomp_sos)} "
                    f"uncompressed (STORE) .so files: {sample}{suffix}"
                )

    max_icons = profile_config.get("max_material_icons_bytes")
    actual_icons = asset_checks.get("material_icons_compressed_bytes")
    if (
        max_icons is not None
        and actual_icons is not None
        and actual_icons > max_icons
    ):
        size_findings.append(
            f"[{profile_name}] MaterialIcons-Regular.otf is "
            f"{_fmt_kib(actual_icons)} (limit {_fmt_kib(max_icons)}); "
            f"check --tree-shake-icons"
        )

    max_single_asset = profile_config.get("max_single_asset_bytes")
    allowlist = set(profile_config.get("single_asset_allowlist", []))
    if max_single_asset is not None:
        for entry in report.get("top_non_lib_entries", []):
            name = entry["name"]
            if not name.startswith("assets/"):
                continue
            if name in allowlist:
                continue
            if entry["compressed_bytes"] > max_single_asset:
                size_findings.append(
                    f"[{profile_name}] asset '{name}' is "
                    f"{_fmt_kib(entry['compressed_bytes'])} "
                    f"(limit {_fmt_kib(max_single_asset)})"
                )

    max_shaders = profile_config.get("max_shaders_bytes")
    actual_shaders = asset_checks.get("shaders_compressed_bytes", 0)
    if max_shaders is not None and actual_shaders > max_shaders:
        size_findings.append(
            f"[{profile_name}] bundled .frag shaders total "
            f"{_fmt_kib(actual_shaders)} (limit {_fmt_kib(max_shaders)})"
        )

    return violations


def compare_reports(
    current: dict[str, Any],
    baseline: dict[str, Any],
    max_regression_bytes: int,
) -> tuple[dict[str, Any], list[str]]:
    """Compare current report against a baseline report."""
    total_delta = current["total_bytes"] - baseline["total_bytes"]
    cat_deltas: dict[str, int] = {}
    all_cats = sorted(
        set(current["categories"].keys()) | set(baseline["categories"].keys())
    )
    for cat in all_cats:
        cur_val = current["categories"].get(cat, {}).get("compressed_bytes", 0)
        base_val = baseline["categories"].get(cat, {}).get("compressed_bytes", 0)
        delta = cur_val - base_val
        if delta != 0:
            cat_deltas[cat] = delta

    abi_deltas: dict[str, int] = {}
    all_abis = sorted(set(current["abis"].keys()) | set(baseline["abis"].keys()))
    for abi in all_abis:
        cur_val = current["abis"].get(abi, {}).get("compressed_bytes", 0)
        base_val = baseline["abis"].get(abi, {}).get("compressed_bytes", 0)
        delta = cur_val - base_val
        if delta != 0:
            abi_deltas[abi] = delta

    violations: list[str] = []
    if total_delta > max_regression_bytes:
        violations.append(
            f"[compare] APK grew by +{_fmt_kib(total_delta)} "
            f"({_fmt_mib(baseline['total_bytes'])} -> "
            f"{_fmt_mib(current['total_bytes'])}), exceeding allowed "
            f"+{_fmt_kib(max_regression_bytes)}"
        )

    diff = {
        "baseline_total_bytes": baseline["total_bytes"],
        "current_total_bytes": current["total_bytes"],
        "total_delta_bytes": total_delta,
        "category_deltas_bytes": cat_deltas,
        "abi_deltas_bytes": abi_deltas,
    }
    return diff, violations


def render_markdown(
    report: dict[str, Any],
    profile_name: str | None = None,
    violations: list[str] | None = None,
    diff: dict[str, Any] | None = None,
    warnings: list[str] | None = None,
) -> str:
    """Render a concise Markdown summary suitable for CLI or CI Job Summary."""
    lines: list[str] = []
    lines.append(f"## APK Size Report: `{report['apk_name']}`")
    lines.append("")
    lines.append(
        f"- **Total APK size**: `{_fmt_mib(report['total_bytes'])}` "
        f"(`{report['total_bytes']:,}` bytes)"
    )
    lines.append(
        f"- **Entries compressed / uncompressed**: "
        f"`{_fmt_mib(report['compressed_entries_bytes'])}` / "
        f"`{_fmt_mib(report['uncompressed_entries_bytes'])}`"
    )
    if profile_name:
        status = f"FAIL ({len(violations)} issues)" if violations else ("WARN" if warnings else "PASS")
        lines.append(f"- **Budget profile**: `{profile_name}` - **{status}**")

    if diff is not None:
        sign = "+" if diff["total_delta_bytes"] >= 0 else ""
        lines.append(
            f"- **Baseline delta**: `{sign}{_fmt_kib(diff['total_delta_bytes'])}` "
            f"(`{_fmt_mib(diff['baseline_total_bytes'])}` -> "
            f"`{_fmt_mib(diff['current_total_bytes'])}`)"
        )

    lines.append("")
    lines.append("### Top-Level Categories")
    lines.append("| Category | Files | Compressed | Uncompressed |")
    lines.append("| :--- | ---: | ---: | ---: |")
    for cat, data in report["categories"].items():
        lines.append(
            f"| `{cat}` | {data['files']} | "
            f"{_fmt_mib(data['compressed_bytes'])} | "
            f"{_fmt_mib(data['uncompressed_bytes'])} |"
        )

    if report["abis"]:
        lines.append("")
        lines.append("### Native Libraries by ABI")
        lines.append("| ABI | Files | Compressed | Uncompressed | Ratio | STORE `.so` |")
        lines.append("| :--- | ---: | ---: | ---: | ---: | ---: |")
        for abi, data in report["abis"].items():
            ratio_pct = f"{data['compression_ratio'] * 100:.1f}%"
            lines.append(
                f"| `{abi}` | {data['files']} | "
                f"{_fmt_mib(data['compressed_bytes'])} | "
                f"{_fmt_mib(data['uncompressed_bytes'])} | "
                f"{ratio_pct} | {len(data['uncompressed_so_files'])} |"
            )

    top_entries = report.get("top_non_lib_entries", [])[:10]
    if top_entries:
        lines.append("")
        lines.append("### Largest Non-Native Entries (Top 10)")
        lines.append("| Entry | Compressed | Uncompressed |")
        lines.append("| :--- | ---: | ---: |")
        for item in top_entries:
            lines.append(
                f"| `{item['name']}` | "
                f"{_fmt_kib(item['compressed_bytes'])} | "
                f"{_fmt_kib(item['uncompressed_bytes'])} |"
            )

    if warnings:
        lines.extend(["", "### Size warnings (advisory)"])
        lines.extend(f"- {issue}" for issue in warnings)

    if violations:
        lines.append("")
        lines.append("### Budget Violations")
        for issue in violations:
            lines.append(f"- {issue}")

    lines.append("")
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Analyze Android APK size breakdown and enforce size budgets."
    )
    parser.add_argument("--apk", required=True, type=Path, help="Path to APK file.")
    parser.add_argument(
        "--budget",
        type=Path,
        default=None,
        help="Path to apk_size_budget.json.",
    )
    parser.add_argument(
        "--profile",
        default=None,
        help="Budget profile key inside --budget JSON.",
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="Fail on packaging errors or an explicit comparison threshold. Size budgets are advisory.",
    )
    parser.add_argument(
        "--compare",
        type=Path,
        default=None,
        help="Baseline JSON report generated by a prior run.",
    )
    parser.add_argument(
        "--max-regression-bytes",
        type=int,
        default=512 * KIB,
        help="Maximum allowed total size growth vs --compare baseline (default: 512 KiB).",
    )
    parser.add_argument(
        "--top",
        type=int,
        default=15,
        help="Number of largest non-lib entries to keep in report.",
    )
    parser.add_argument("--json-out", type=Path, default=None, help="Write JSON report.")
    parser.add_argument(
        "--markdown-out", type=Path, default=None, help="Write Markdown report."
    )
    args = parser.parse_args(argv)

    report = analyze_apk(args.apk, top_n=args.top)
    violations: list[str] = []
    profile_name: str | None = args.profile

    warnings: list[str] = []
    if args.budget is not None:
        budget_doc = json.loads(args.budget.read_text(encoding="utf-8"))
        profiles = budget_doc.get("profiles", {})
        if profile_name is None:
            profile_name = budget_doc.get("default_profile")
        if not profile_name or profile_name not in profiles:
            available = ", ".join(sorted(profiles.keys()))
            raise SystemExit(
                f"Unknown budget profile '{profile_name}'. Available: {available}"
            )
        violations.extend(
            evaluate_budget(report, profiles[profile_name], profile_name, warnings=warnings)
        )

    diff: dict[str, Any] | None = None
    if args.compare is not None:
        baseline = json.loads(args.compare.read_text(encoding="utf-8"))
        diff, cmp_violations = compare_reports(
            report, baseline, args.max_regression_bytes
        )
        violations.extend(cmp_violations)

    if args.json_out is not None:
        args.json_out.parent.mkdir(parents=True, exist_ok=True)
        payload = dict(report)
        if profile_name:
            payload["budget_profile"] = profile_name
        if diff is not None:
            payload["baseline_diff"] = diff
        payload["violations"] = violations
        payload["warnings"] = warnings
        args.json_out.write_text(
            json.dumps(payload, indent=2, ensure_ascii=False) + "\n",
            encoding="utf-8",
        )

    md = render_markdown(
        report,
        profile_name=profile_name,
        violations=violations,
        warnings=warnings,
        diff=diff,
    )
    if args.markdown_out is not None:
        args.markdown_out.parent.mkdir(parents=True, exist_ok=True)
        args.markdown_out.write_text(md, encoding="utf-8")

    sys.stdout.write(md)
    if args.check and violations:
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
