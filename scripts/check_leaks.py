"""Offline leak and secret prevention guard for WowGallery repositories.

Checks staged index blobs (--staged), outgoing commits on push (--pre-push),
or tracked repository files (--repo) for:
1. Forbidden secret, keystore, credential, local config, and raw dump filenames.
2. High-confidence secret patterns (private keys, provider tokens, hardcoded secrets).
3. Absolute local user home paths.
4. Optional local-only SHA-256 personal markers stored outside Git
   (%LOCALAPPDATA%\\WowGallery\\LocalPrivate\\guard\\local-markers.json).

Never prints matched secret values to stdout or stderr.
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import subprocess
import sys


FORBIDDEN_EXACT_NAMES = frozenset({
    "local.properties",
    "key.properties",
    ".env",
    "cookies.txt",
    "gallery-dl.conf",
    "local-markers.json",
    "devices.local.json",
    "samples.local.json",
})

FORBIDDEN_SUFFIXES = (
    ".key",
    ".pem",
    ".p12",
    ".pfx",
    ".jks",
    ".keystore",
    ".jceks",
    ".dpapi",
    ".secret",
    ".mobileprovision",
    ".wgbackup",
    ".claim.json",
    ".draft-attempt",
    ".har",
    ".hprof",
    ".sqlite",
    ".sqlite3",
    ".db",
    ".local.json",
)

FORBIDDEN_NAME_PATTERNS = (
    re.compile(r"^\.env\..+", re.IGNORECASE),
    re.compile(r"^bugreport-.*\.zip$", re.IGNORECASE),
    re.compile(r"\.dpapi\.", re.IGNORECASE),
    re.compile(r"\.jks\.", re.IGNORECASE),
)

FORBIDDEN_DIR_SEGMENTS = frozenset({
    ".local-private",
    "tickets",
    "graphify",
    "graphify-out",
})

SAFE_TEMPLATE_SUFFIXES = (".example", ".template", ".sample")

PEM_PRIVATE_KEY_RE = re.compile(
    r"-----BEGIN (?:RSA |EC |DSA |OPENSSH |PGP |ENCRYPTED )?PRIVATE KEY-----"
)

PROVIDER_TOKEN_PATTERNS: tuple[tuple[str, re.Pattern[str], str], ...] = (
    (
        "github-token",
        re.compile(
            r"\b(?:ghp_[A-Za-z0-9]{36}|gho_[A-Za-z0-9]{36}|ghu_[A-Za-z0-9]{36}"
            r"|ghs_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{22,})\b"
        ),
        "GitHub personal or app access token detected",
    ),
    (
        "aws-access-key",
        re.compile(r"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"),
        "AWS access key ID detected",
    ),
    (
        "google-api-key",
        re.compile(r"\bAIza[0-9A-Za-z\-_]{35}\b"),
        "Google API key detected",
    ),
    (
        "slack-token",
        re.compile(r"\bxox[baprs]-[0-9A-Za-z-]{10,}\b"),
        "Slack token detected",
    ),
    (
        "stripe-live-key",
        re.compile(r"\bsk_live_[0-9A-Za-z]{16,}\b"),
        "Stripe live secret key detected",
    ),
)

HARDCODED_SECRET_ASSIGN_RE = re.compile(
    r"""(?i)(?:['"])?\b(?:client_?secret|api_?key|access_?token|refresh_?token"""
    r"""|store_?password|key_?password|signing_?password|private_?key|hash_?salt)\b(?:['"])?"""
    r"""\s*(?:[:=])\s*['"]([A-Za-z0-9_\-+/=.]{16,})['"]"""
)

PLACEHOLDER_SUBSTRINGS = (
    "example",
    "placeholder",
    "dummy",
    "fixture",
    "synthetic",
    "redacted",
    "invalid",
    "test_",
    "_test",
    "mock",
    "fake",
    "sample",
    "your_",
    "replace_",
    "changeme",
    "xxxx",
    "00000000",
    "11111111",
    "abcdef",
)

LOCAL_USER_PATH_PATTERNS: tuple[tuple[str, re.Pattern[str], str], ...] = (
    (
        "windows-user-path",
        re.compile(
            r"(?i)(?<![A-Za-z0-9_])[A-Z]:[/\\]{1,2}Users[/\\]{1,2}"
            r"(?!(?:<|your|user\b|example|runner|runneradmin|ci\b|test\b|alice\b|bob\b|default\b|public\b))"
            r"([A-Za-z0-9._-]{2,32})[/\\]"
        ),
        "Absolute Windows user home path detected",
    ),
    (
        "unix-user-path",
        re.compile(
            r"(?<![A-Za-z0-9_])(?:/Users/|/home/)"
            r"(?!(?:<|your|user\b|example|runner|ci\b|test\b|alice\b|bob\b|default\b))"
            r"([A-Za-z0-9._-]{2,32})/"
        ),
        "Absolute Unix user home path detected",
    ),
)

TOKEN_RE = re.compile(r"[A-Za-z0-9._:-]{4,}")
MAX_TEXT_BYTES = 2 * 1024 * 1024


@dataclass(frozen=True)
class Finding:
    path: str
    line: int
    rule: str
    message: str

    def to_dict(self) -> dict[str, object]:
        return {
            "path": self.path,
            "line": self.line,
            "rule": self.rule,
            "message": self.message,
        }


def _sha256_hex(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def _is_placeholder_literal(value: str) -> bool:
    low = value.lower()
    if any(marker in low for marker in PLACEHOLDER_SUBSTRINGS):
        return True
    if len(set(low)) <= 4:
        return True
    # Plain snake_case / camelCase identifiers without digits (e.g. JSON field names
    # or localization keys like "accessTokenExpired") are not secrets.
    if re.fullmatch(r"[A-Za-z_]+", value) and ("_" in value or value.islower()):
        return True
    return False


def check_path_rules(rel_path: str) -> list[Finding]:
    norm = rel_path.replace("\\", "/")
    pure = PurePosixPath(norm)
    name = pure.name
    low = name.lower()
    findings: list[Finding] = []

    for part in pure.parts[:-1]:
        if part.lower() in FORBIDDEN_DIR_SEGMENTS:
            findings.append(
                Finding(
                    norm,
                    0,
                    "forbidden-directory",
                    f"Path is inside forbidden private directory '{part}'",
                )
            )
            return findings

    if low.endswith(SAFE_TEMPLATE_SUFFIXES):
        return findings

    if low in FORBIDDEN_EXACT_NAMES:
        findings.append(
            Finding(norm, 0, "forbidden-filename", "Sensitive or local-only file must not be committed")
        )
        return findings

    for suffix in FORBIDDEN_SUFFIXES:
        if low.endswith(suffix):
            findings.append(
                Finding(
                    norm,
                    0,
                    "forbidden-extension",
                    f"Sensitive or local-only extension '{suffix}' must not be committed",
                )
            )
            return findings

    for pattern in FORBIDDEN_NAME_PATTERNS:
        if pattern.search(name):
            findings.append(
                Finding(norm, 0, "forbidden-filename", "Sensitive or local-only filename pattern matched")
            )
            return findings

    return findings


def load_local_markers(override_path: Path | None = None, enabled: bool = True) -> dict[str, set[str]]:
    if not enabled:
        return {}
    candidate = override_path
    if candidate is None:
        env_path = os.environ.get("WOWGALLERY_LOCAL_MARKERS", "").strip()
        if env_path:
            candidate = Path(env_path)
        else:
            local_app_data = os.environ.get("LOCALAPPDATA", "").strip()
            if local_app_data:
                candidate = Path(local_app_data) / "WowGallery" / "LocalPrivate" / "guard" / "local-markers.json"
    if candidate is None or not candidate.is_file():
        return {}
    raw = json.loads(candidate.read_text(encoding="utf-8-sig"))
    categories = (
        "usernameSha256",
        "deviceSerialSha256",
        "sampleNameSha256",
        "sampleDigestSha256",
        "customTokenSha256",
    )
    loaded: dict[str, set[str]] = {}
    for category in categories:
        values = raw.get(category, [])
        if isinstance(values, list):
            digests = {
                str(v).strip().lower()
                for v in values
                if isinstance(v, str) and re.fullmatch(r"[0-9a-fA-F]{64}", v.strip())
            }
            if digests:
                loaded[category] = digests
    return loaded


def scan_bytes(rel_path: str, data: bytes, local_markers: dict[str, set[str]]) -> list[Finding]:
    findings = check_path_rules(rel_path)
    if not data or len(data) > MAX_TEXT_BYTES or b"\x00" in data[:8192]:
        return findings
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError:
        return findings

    norm = rel_path.replace("\\", "/")
    username_hashes = local_markers.get("usernameSha256", set())
    token_hash_rules = [
        (cat, digests)
        for cat, digests in local_markers.items()
        if cat != "usernameSha256" and digests
    ]

    for lineno, line in enumerate(text.splitlines(), start=1):
        if PEM_PRIVATE_KEY_RE.search(line):
            findings.append(Finding(norm, lineno, "private-key-pem", "Private key PEM block detected"))

        for rule_id, pattern, message in PROVIDER_TOKEN_PATTERNS:
            if pattern.search(line):
                findings.append(Finding(norm, lineno, rule_id, message))

        for match in HARDCODED_SECRET_ASSIGN_RE.finditer(line):
            value = match.group(1)
            if not _is_placeholder_literal(value):
                findings.append(
                    Finding(
                        norm,
                        lineno,
                        "hardcoded-secret",
                        "Possible hardcoded credential or secret assignment detected",
                    )
                )

        for rule_id, pattern, message in LOCAL_USER_PATH_PATTERNS:
            for match in pattern.finditer(line):
                findings.append(Finding(norm, lineno, rule_id, message))
                if username_hashes and _sha256_hex(match.group(1).lower()) in username_hashes:
                    findings.append(
                        Finding(norm, lineno, "local-username-path", "Local maintainer username path detected")
                    )

        if token_hash_rules:
            seen_categories: set[str] = set()
            for token_match in TOKEN_RE.finditer(line):
                tok = token_match.group(0)
                exact_h = _sha256_hex(tok)
                lower_h = _sha256_hex(tok.lower())
                for cat, digests in token_hash_rules:
                    if cat in seen_categories:
                        continue
                    if exact_h in digests or lower_h in digests:
                        seen_categories.add(cat)
                        findings.append(
                            Finding(
                                norm,
                                lineno,
                                f"local-marker-{cat}",
                                f"Matched local personal marker fingerprint ({cat})",
                            )
                        )

    return findings


def _git_bytes(root: Path, *args: str) -> bytes:
    return subprocess.check_output(["git", *args], cwd=root)


def collect_staged_files(root: Path) -> list[tuple[str, bytes]]:
    raw = _git_bytes(root, "diff", "--cached", "--name-only", "-z", "--diff-filter=ACMR")
    names = [os.fsdecode(item) for item in raw.split(b"\0") if item]
    result: list[tuple[str, bytes]] = []
    for name in names:
        blob = _git_bytes(root, "show", f":{name}")
        result.append((name, blob))
    return result


def collect_repo_files(root: Path) -> list[tuple[str, bytes]]:
    raw = _git_bytes(root, "ls-files", "-z")
    names = [os.fsdecode(item) for item in raw.split(b"\0") if item]
    result: list[tuple[str, bytes]] = []
    for name in names:
        path = root / name
        if path.is_symlink() or not path.is_file():
            continue
        result.append((name, path.read_bytes()))
    return result


ZERO_OID = "0" * 40


def _rev_list(root: Path, args: list[str]) -> list[str]:
    out = _git_bytes(root, "rev-list", *args).decode("utf-8").splitlines()
    return [line.strip() for line in out if line.strip()]


def _collect_commit_blobs(root: Path, commits: list[str]) -> list[tuple[str, str, bytes]]:
    """Return (display_label, rel_path, blob_bytes) for every added/modified file in commits."""
    items: list[tuple[str, str, bytes]] = []
    seen: set[tuple[str, str]] = set()
    for commit in commits:
        short = commit[:10]
        raw = _git_bytes(
            root,
            "diff-tree",
            "--no-commit-id",
            "--name-only",
            "-r",
            "-z",
            "--diff-filter=ACMR",
            "--root",
            commit,
        )
        names = [os.fsdecode(item) for item in raw.split(b"\0") if item]
        for name in names:
            blob_oid = _git_bytes(root, "rev-parse", f"{commit}:{name}").decode("utf-8").strip()
            key = (name, blob_oid)
            if key in seen:
                continue
            seen.add(key)
            blob = _git_bytes(root, "cat-file", "blob", blob_oid)
            items.append((f"{short}:{name}", name, blob))
    return items


def _commit_exists(root: Path, oid: str) -> bool:
    proc = subprocess.run(
        ["git", "cat-file", "-e", f"{oid}^{{commit}}"],
        cwd=root,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    return proc.returncode == 0


def collect_pre_push_blobs(root: Path, ref_lines: list[str]) -> list[tuple[str, str, bytes]]:
    commits: list[str] = []
    seen_commits: set[str] = set()
    for raw_line in ref_lines:
        parts = raw_line.strip().split()
        if len(parts) < 4:
            continue
        _local_ref, local_sha, _remote_ref, remote_sha = parts[:4]
        if local_sha == ZERO_OID:
            continue
        if remote_sha == ZERO_OID or not _commit_exists(root, remote_sha):
            rev_args = [local_sha, "--not", "--remotes"]
        else:
            rev_args = [f"{remote_sha}..{local_sha}"]
        for commit in _rev_list(root, rev_args):
            if commit not in seen_commits:
                seen_commits.add(commit)
                commits.append(commit)
    return _collect_commit_blobs(root, commits)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--staged", action="store_true", help="Scan staged Git index blobs")
    mode.add_argument("--pre-push", action="store_true", help="Scan outgoing commit blobs read from pre-push stdin")
    mode.add_argument("--repo", action="store_true", help="Scan all tracked Git files (default)")
    parser.add_argument("--root", type=Path, default=None, help="Repository root (defaults to git top-level)")
    parser.add_argument("--markers", type=Path, default=None, help="Override path to local-markers.json")
    parser.add_argument("--no-local-markers", action="store_true", help="Disable loading local personal marker hashes")
    parser.add_argument("--json", action="store_true", help="Print machine-readable JSON report")
    args = parser.parse_args(argv)

    if args.root is not None:
        root = args.root.resolve()
    else:
        top = _git_bytes(Path.cwd(), "rev-parse", "--show-toplevel").decode("utf-8").strip()
        root = Path(top).resolve()

    local_markers = load_local_markers(
        override_path=args.markers,
        enabled=not args.no_local_markers,
    )

    findings: list[Finding] = []
    if args.pre_push:
        mode_label = "pre-push"
        ref_lines = sys.stdin.read().splitlines()
        blob_items = collect_pre_push_blobs(root, ref_lines)
        scanned_count = len(blob_items)
        for display_label, rel_path, data in blob_items:
            for f in scan_bytes(rel_path, data, local_markers):
                findings.append(Finding(display_label, f.line, f.rule, f.message))
    else:
        mode_label = "staged" if args.staged else "repo"
        items = collect_staged_files(root) if args.staged else collect_repo_files(root)
        scanned_count = len(items)
        for rel_path, data in items:
            findings.extend(scan_bytes(rel_path, data, local_markers))

    if args.json:
        payload = {
            "root": str(root),
            "mode": mode_label,
            "scannedFiles": scanned_count,
            "localMarkerCategories": sorted(local_markers.keys()),
            "findingCount": len(findings),
            "findings": [f.to_dict() for f in findings],
        }
        print(json.dumps(payload, indent=2, ensure_ascii=False))
    else:
        if findings:
            print(f"FAIL leak guard found {len(findings)} issue(s) across {scanned_count} item(s):", file=sys.stderr)
            for f in findings:
                loc = f"{f.path}:{f.line}" if f.line else f.path
                print(f"  - {loc} [{f.rule}] {f.message}", file=sys.stderr)
        else:
            print(f"PASS leak guard ({mode_label}): {scanned_count} item(s) clean.")

    return 1 if findings else 0


if __name__ == "__main__":
    raise SystemExit(main())
