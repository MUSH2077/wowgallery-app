"""Shared identity, provenance and draft checks. Never publishes a release."""
import argparse
from dataclasses import dataclass
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import tarfile
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from delivery import Gate

REPO = "MUSH2077/wowgallery-app"
PACKAGE = "io.wowgallery.wowgallery"
CERT = "fcdb45c985b4091e6061c0b45aa02e616cd593ad378927d31507fc032313ed92"
ABIS = ("arm64-v8a", "armeabi-v7a")
ABI_VERSION_OFFSET = {"armeabi-v7a": 1000, "arm64-v8a": 2000}
NUM = r"(0|[1-9][0-9]*)"
VERSION = re.compile(rf"{NUM}\.{NUM}\.{NUM}(?:-beta\.([1-9][0-9]*))?\+([1-9][0-9]*)")


def require(ok, message):
    if not ok:
        raise ValueError(message)


@dataclass(frozen=True)
class Version:
    name: str
    code: int
    core: tuple
    beta: int

    @classmethod
    def parse(cls, value):
        match = VERSION.fullmatch(value)
        require(match, "Expected X.Y.Z[‑beta.N]+C with canonical decimal numbers")
        major, minor, patch, beta, code = (int(x or 0) for x in match.groups())
        require(code <= 2100000000, "versionCode out of range")
        return cls(value.split("+")[0], code, (major, minor, patch), beta)

    @property
    def tag(self):
        return "v" + self.name

    @property
    def channel(self):
        return "beta" if self.beta else "stable"

    @property
    def stem(self):
        return f"WowGallery-{self.name}-{self.code}"

    @property
    def rank(self):
        return self.core, not self.beta, self.beta

    def accepts(self, installed, *, previews, compatible):
        # A newer code alone cannot establish database compatibility.
        return (compatible is True and (not self.beta or previews is True)
                and self.code > installed.code and self.rank > installed.rank)

    def abi_code(self, abi=None):
        if abi is None:
            return self.code
        require(abi in ABI_VERSION_OFFSET, f"Unsupported ABI: {abi}")
        return ABI_VERSION_OFFSET[abi] + self.code

    def apk_name(self, abi=None):
        if abi is None:
            return self.stem + "-release.apk"
        require(abi in ABI_VERSION_OFFSET, f"Unsupported ABI: {abi}")
        return f"{self.stem}-{abi}-release.apk"

    def manifest(self):
        return dict(version=self.name, versionCode=self.code, tag=self.tag,
                    channel=self.channel, package=PACKAGE, certificate=CERT,
                    apks={abi: self.apk_name(abi) for abi in ABIS},
                    abiVersionCodes={abi: self.abi_code(abi) for abi in ABIS},
                    source=self.stem+"-source.tar.gz")


def checkout(tag=None):
    lines = Path("client/pubspec.yaml").read_text(encoding="utf-8").splitlines()
    versions = [s for s in lines if re.match(r"^version\s*:", s)]
    require(len(versions) == 1 and versions[0].startswith("version: "), "Ambiguous version")
    v = Version.parse(versions[0][9:])
    require(tag is None or tag == v.tag, "Wrong release tag")
    return v


def run(*args):
    return subprocess.check_output(args, encoding="utf-8").strip()


def clean():
    require(not run("git", "status", "--porcelain", "--untracked-files=all"),
            "A clean committed checkout is required")
    return run("git", "rev-parse", "HEAD")


def digest(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def identity(v, line, debug=False, *, abi=None):
    expected = f"package: name='{PACKAGE}' versionCode='{v.abi_code(abi)}' versionName='{v.name}'"
    require(not debug and (line == expected or line.startswith(expected+" ")), "Wrong APK identity")


def native_abis(lines):
    found = []
    for line in lines:
        if line.startswith("native-code:"):
            found.extend(re.findall(r"'([^']+)'", line[len("native-code:"):]))
    return found


def certificate(text):
    pins = re.findall(
        r"^(?:Signer #[0-9]+|V[0-9.]+ Signer:) certificate SHA-256 digest: (\S+)$",
        text,
        re.M,
    )
    require(pins == [CERT] and "Android Debug" not in text, "Wrong release signer")


def inspect(v, apk, tools, signed=True, *, abi=None):
    lines = run(str(tools/("aapt2.exe" if sys.platform == "win32" else "aapt2")), "dump", "badging", str(apk)).splitlines()
    identity(v, lines[0], any(s.startswith("application-debuggable") for s in lines), abi=abi)
    if abi is not None:
        require(native_abis(lines) == [abi], f"Unexpected APK native ABIs for {abi}")
    if signed:
        certificate(run("java", "-jar", str(tools/"lib/apksigner.jar"),
                        "verify", "--print-certs", str(apk)))


def checksum(path):
    require(path.is_file() and not path.is_symlink(), "Missing or linked asset")
    side = Path(str(path)+".sha256")
    require(not side.is_symlink() and side.read_text(encoding="ascii") ==
            f"{digest(path)}  {path.name}\n", "Invalid checksum or filename")


def release_paths(v, apk_map, kit):
    """Validate the aggregate against the payloads, independently of sidecars."""
    require(kit.name == v.manifest()["source"], "Noncanonical source file name")
    payloads = [apk_map[abi] for abi in ABIS] + [kit]
    # Sidecars are local build evidence. Publish only the aggregate manifest.
    for path in payloads:
        checksum(path)
    manifest = kit.with_name("checksums.txt")
    expected = "".join(f"{digest(p)}  {p.name}\n" for p in payloads).encode("ascii")
    require(manifest.is_file() and not manifest.is_symlink()
            and manifest.stat().st_size == len(expected)
            and manifest.read_bytes() == expected, "Missing or invalid checksums.txt")
    return [*payloads, manifest]


def source(v, kit, head, apk_hashes):
    tracked = {}
    for row in run("git", "ls-tree", "-r", "-z", head).split("\0"):
        if row:
            meta, name = row.split("\t", 1)
            mode, kind, oid = meta.split()
            require(kind == "blob" and mode in {"100644", "100755"}, "Unsupported tree")
            tracked[name] = oid
    sums = Path("scripts/distribution/ffmpeg.sha256").read_text(encoding="ascii")
    native = {"third_party/ffmpeg/"+line[66:]: line[:64] for line in sums.splitlines()}
    native["third_party/ffmpeg/SHA256SUMS"] = hashlib.sha256(sums.encode()).hexdigest()
    required = set(tracked) | set(native) | {"BUILD.json", "SBOM.cdx.json"}
    received = set()
    extra = {}
    with tarfile.open(kit, "r:gz") as archive:
        for item in archive:
            name = item.name.removeprefix("./")
            require(not name.startswith("/") and ".." not in name.split("/")
                    and "\\" not in name, "Invalid archive path")
            if item.isdir():
                continue
            require(item.isfile() and name in required and name not in received
                    and item.size <= 256 * 1024**2, "Unexpected archive entry")
            received.add(name)
            data = archive.extractfile(item).read()
            if name in tracked:
                blob = hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()
                require(blob == tracked[name], "Source drift at "+name)
            elif name in native:
                require(hashlib.sha256(data).hexdigest() == native[name], "Native source drift")
            else:
                extra[name] = data
    require(received == required, "Incomplete corresponding source")
    record = json.loads(extra["BUILD.json"])
    expected = dict(v.manifest(), revision=head, apkSha256=apk_hashes,
                    flutter=Path(".flutter-version").read_text().strip(),
                    lock=digest(Path("client/pubspec.lock")),
                    sbom=hashlib.sha256(extra["SBOM.cdx.json"]).hexdigest())
    require(record == expected, "Source record mismatch")
    inventory = json.loads(extra["SBOM.cdx.json"])
    require(inventory.get("bomFormat") == "CycloneDX" and inventory.get("components"),
            "Missing component inventory")


def notes_text(v, text):
    require(text.splitlines()[0] == f"# WowGallery {v.tag} (+{v.code}) [{v.channel}]"
            and re.search(r"^## 中文\n+.*[\u4e00-\u9fff]", text, re.M)
            and re.search(r"^## English\n+.*[A-Za-z]", text, re.M),
            "Provide matching Chinese and English release notes")
    return text.strip()


def assets(files):
    return {p.name: (p.stat().st_size, "sha256:"+digest(p)) for p in files}


def readback(v, remote, files, notes, *, draft):
    require(remote.get("tag_name") == v.tag and remote.get("draft") is draft
            and remote.get("prerelease") is bool(v.beta)
            and remote.get("name") == "WowGallery "+v.tag
            and (remote.get("body") or "").replace("\r\n", "\n").strip() == notes,
            "Unexpected draft, channel, title or notes")
    rows = remote["assets"]
    expected = {v.apk_name(abi) for abi in ABIS} | {v.manifest()["source"], "checksums.txt"}
    require(files.keys() == expected and len(rows) == len(expected)
            and all(r["state"] == "uploaded" for r in rows)
            and {r["name"]: (r["size"], r["digest"]) for r in rows} == files,
            "Remote assets incomplete or changed")


def draft_args(v, paths, notes):
    args = ["gh", "release", "create", v.tag, "--repo", "github.com/"+REPO, "--verify-tag",
            "--draft", "--latest=false", "--title", "WowGallery "+v.tag,
            "--notes-file", str(notes)]
    if v.beta:
        args.append("--prerelease")
    return args + [str(p) for p in paths]


def compatible(v, installed, previews, accepted):
    before = Version.parse(installed)
    return v.accepts(before, previews=previews, compatible=installed in accepted)


def check_latest(v, latest):
    require((latest == v.tag) == (not v.beta), "Unexpected latest channel")


def download_check(v, expected):
    # No GitHub credentials. Re-read every publicly served byte against the
    # local, signed and source-verified originals, including checksums.txt.
    import urllib.request
    for name, (size, digest_value) in expected.items():
        url = f"https://github.com/{REPO}/releases/download/{v.tag}/{name}"
        h = hashlib.sha256()
        count = 0
        with urllib.request.urlopen(url, timeout=90) as response:
            require(response.status == 200 and response.url.startswith("https://"),
                    "Unexpected download response")
            while block := response.read(1024 * 1024):
                count += len(block)
                require(count <= size, "Unexpected download size")
                h.update(block)
        require(count == size and "sha256:"+h.hexdigest() == digest_value,
                "Published bytes differ from the approved local assets")


def upload_frozen(v, gate, args, paths, files, remote):
    # Do not reopen operator-managed files from gh after a network round trip.
    with tempfile.TemporaryDirectory(dir=gate.root, prefix="draft-") as temp:
        frozen = [Path(temp)/p.name for p in paths]
        description = Path(temp)/"notes.md"
        for original, snapshot in zip(paths, frozen):
            shutil.copyfile(original, snapshot)
        shutil.copyfile(args.notes, description)
        require(not remote(), "Changed tag or destination")
        require(assets(paths) == files == assets(frozen)
                and digest(args.notes) == gate.inputs["notesSha256"] == digest(description),
                "Draft inputs changed during remote checks")
        gate.recheck(args.confirm)
        subprocess.run(draft_args(v, frozen, description), check=True)


def match_apks(v, apk_paths):
    require(apk_paths and len(apk_paths) == len(ABIS), "Expected one APK per supported ABI")
    expected_names = {v.apk_name(abi): abi for abi in ABIS}
    matched = {}
    for raw in apk_paths:
        resolved = raw.resolve()
        abi = expected_names.get(resolved.name)
        require(abi is not None and abi not in matched, "Noncanonical or duplicate APK file name")
        matched[abi] = resolved
    require(set(matched) == set(ABIS), "Missing required ABI APK")
    return {abi: matched[abi] for abi in ABIS}


def draft(v, args):
    require(args.repo == REPO, "Wrong repository")
    head = clean()
    apk_map = match_apks(v, args.apk)
    kit = args.source.resolve()
    paths = release_paths(v, apk_map, kit)
    files = assets(paths)
    for abi in ABIS:
        inspect(v, apk_map[abi], args.tools, abi=abi)
    source(v, kit, head, {abi: digest(apk_map[abi]) for abi in ABIS})
    notes_hash = digest(args.notes)
    notes = notes_text(v, args.notes.read_text(encoding="utf-8-sig"))
    require(digest(args.notes) == notes_hash, "Changed release notes")
    require(assets(paths) == files and clean() == head, "Inputs changed during preflight")
    def authorize(action):
        require(digest(args.notes) == notes_hash and assets(paths) == files, "Changed release inputs")
        request = dict(identity=v.manifest(), assets=files, notesSha256=notes_hash,
                       target=REPO, latest=action == "publish-host" and not v.beta)
        if action == "publish-host":
            request["draftId"] = row["id"]
        gate = Gate(args.review, action, request)
        require(gate.request["revision"] == head, "Revision changed during review")
        if not args.confirm:
            print(json.dumps(gate.proposal()))
            return None
        gate.claim(args.confirm)
        return gate

    def handoff(action):
        # This CLI never creates a tag or publishes. The receipt authorizes
        # only a manual handoff and must not be reported as publication.
        gate = authorize(action)
        if gate:
            if action == "publish-host":
                current = remote()
                require(current and current["id"] == gate.inputs["draftId"], "Draft changed")
                readback(v, current, files, notes, draft=True)
            gate.recheck(args.confirm)
            gate.finish(dict(handoff=True, published=False, tag=v.tag))
            print("Manual handoff recorded. No remote write.")

    if args.tag_handoff:
        handoff("tag-host")
        return
    if not args.upload and not args.audit and not args.publish_handoff:
        print("Offline preflight passed for", v.tag)
        return

    def api(path):
        return json.loads(run("gh", "api", "--hostname", "github.com", f"repos/{REPO}/"+path))

    def remote():
        require(api("commits/refs/tags/"+v.tag)["sha"] == head, "Wrong tag target")
        pages = json.loads(run("gh", "api", "--hostname", "github.com", "--paginate",
                               "--slurp", f"repos/{REPO}/releases?per_page=100"))
        matches = [row for page in pages for row in page if row["tag_name"] == v.tag]
        require(len(matches) <= 1, "Ambiguous releases")
        return api("releases/"+str(matches[0]["id"])) if matches else None

    row = remote()
    if args.audit:
        require(row, "Release not found")
        readback(v, row, files, notes, draft=False)
        check_latest(v, api("releases/latest")["tag_name"])
        download_check(v, files)
        print("Published release and anonymous downloads verified.")
        return
    if args.publish_handoff:
        require(row, "No existing draft")
        readback(v, row, files, notes, draft=True)
        handoff("publish-host")
        return
    gate = None
    if not row:
        gate = authorize("upload-draft")
        if not gate:
            return
        # Persist the attempt before sending. Never blindly repeat an ambiguous POST.
        marker = kit.with_suffix(".draft-attempt")
        with marker.open("x", encoding="utf-8") as f:
            json.dump(dict(revision=head, assets=files, notes=digest(args.notes)), f)
        upload_frozen(v, gate, args, paths, files, remote)
        row = remote()
    require(row, "Draft not visible. Inspect manually without replay.")
    readback(v, row, files, notes, draft=True)
    if gate:
        gate.finish(dict(draftId=row["id"], published=False))
    print("Verified draft only. No publication.")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--tag")
    parser.add_argument("--installed")
    parser.add_argument("--compatible-from", action="append", default=[])
    parser.add_argument("--previews", action="store_true")
    parser.add_argument("--repo")
    parser.add_argument("--tools", type=Path)
    parser.add_argument("--apk", action="append", type=Path)
    parser.add_argument("--abi", choices=ABIS)
    parser.add_argument("--unsigned", action="store_true")
    parser.add_argument("--source", type=Path)
    parser.add_argument("--notes", type=Path)
    parser.add_argument("--review", type=Path)
    parser.add_argument("--confirm")
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--tag-handoff", action="store_true")
    group.add_argument("--publish-handoff", action="store_true")
    group.add_argument("--upload", action="store_true")
    group.add_argument("--audit", action="store_true")
    args = parser.parse_args()
    decision = args.upload or args.tag_handoff or args.publish_handoff
    if decision:
        require(args.review and args.repo, "Missing private review or repository")
    else:
        require(not args.review and not args.confirm, "Unexpected release authorization")
    v = checkout(args.tag)
    if args.installed:
        require(compatible(v, args.installed, args.previews, args.compatible_from),
                "No verified compatible upgrade for this channel and starting version")
    if args.repo is not None:
        require(not args.unsigned, "Signed inputs required")
        draft(v, args)
    else:
        require(not args.upload and not args.audit, "Missing repository")
        if args.apk:
            require(len(args.apk) == 1, "Provide a single --apk for standalone inspection")
            inspect(v, args.apk[0], args.tools, signed=not args.unsigned, abi=args.abi)
        print(json.dumps(v.manifest()))


if __name__ == "__main__":
    main()
