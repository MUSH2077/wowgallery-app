"""Compare public contract bytes without importing or running code from the peer."""
import argparse
from hashlib import sha256
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]
PATHS = ("packages/source_plugin_sdk", "plugins/sdk", "PLUGIN_CONTRACT.md")
VERSION = "1.24.0"
EXPECTED = "f1f49847d9e7bd7ce357246baeaeeba0b844f261fe0689c5cc2c88aea882c1e0"


def snapshot(root):
    # Include untracked additions during local development. Exclude only the
    # repository's ignored outputs. Never follow symlinks into other trees.
    names = subprocess.check_output(
        ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard",
         "--", *PATHS], cwd=root
    ).decode("utf-8").split("\0")
    result = {}
    for name in filter(None, names):
        path = root / name
        if path.is_symlink() or not path.resolve().is_relative_to(root.resolve()):
            raise ValueError("SDK inputs must be ordinary files inside the checkout")
        if name in result:
            raise ValueError("Unmerged SDK input")
        result[name] = path.read_bytes()
    return result


def fingerprint(files):
    digest = sha256()
    for name, data in sorted(files.items()):
        digest.update(name.encode("utf-8") + b"\0" + sha256(data).digest())
    return digest.hexdigest()


def check(files):
    spec = files.get("packages/source_plugin_sdk/pubspec.yaml", b"").decode()
    if f"version: {VERSION}" not in spec.splitlines() or fingerprint(files) != EXPECTED:
        raise ValueError(f"Unexpected SDK inputs for {VERSION}: {fingerprint(files)}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--peer", type=Path)
    args = parser.parse_args()
    files = snapshot(ROOT)
    check(files)
    if args.peer:
        other = snapshot(args.peer.resolve())
        check(other)
        if other != files:
            raise ValueError("Different SDK inputs in the peer")
    for path in ("PLUGIN_CONTRACT.md", "plugins/sdk/entry.dart",
                 "packages/source_plugin_sdk/lib/source_plugin_sdk.dart"):
        missing = files.copy()
        del missing[path]
        for invalid in (missing, dict(files, extra=b""), files | {path: files[path] + b"\n"}):
            try:
                check(invalid)
            except ValueError:
                continue
            raise AssertionError("Unreviewed SDK change was accepted")
    print(f"Verified SDK {VERSION}, {len(files)} files, SHA-256 {EXPECTED}")


if __name__ == "__main__":
    main()
