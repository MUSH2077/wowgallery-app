"""Shared one-maintainer delivery controls. Python 3.11+, standard library only.

Run only on the trusted station. A decision records the owner's out-of-band
authorization. Neither a hash nor a locally writable file authenticates a person.
"""
import argparse
import base64
from datetime import datetime, timedelta, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import zipfile

HOST = "MUSH2077/wowgallery-app"
SITES = "MUSH2077/wowgallery-plugins"
TARGET = "MUSH2077/wowgallery-plugin-repo"
PINS = {
    "base": "4ec3e8ef3975e0e1f14c54a9a5bcfd8e323f70d839d67202255561e2f4053e75",
    "sites": "d9e3850d0b48f272ee35628f8f1f2fa71f319f4a2e393f94662bddb37f877f16",
}
CERT = "fcdb45c985b4091e6061c0b45aa02e616cd593ad378927d31507fc032313ed92"
# Restricted to exact operational actions. Policy, keys, trust roots, signing
# access and destructive work have NO approval path through this tool.
ACTIONS = {
    "sign-apk": (HOST, 2), "sign-base": (HOST, 2),
    "tag-host": (HOST, 2), "upload-draft": (HOST, 2), "publish-host": (HOST, 2),
    "sign-sites": (SITES, 2), "migrate-sites": (SITES, 3),
    "publish-sites": (SITES, 2), "first-sites": (SITES, 3),
}
PROOFS = ("owner-request", "scope", "validation", "recovery")
SPECIAL = ("platform", "privacy", "consent", "withdrawal")
BASE = Path(__file__).resolve().parents[2]


def require(test, reason):
    if not test:
        raise ValueError(reason)


def encode(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"),
                      ensure_ascii=False, allow_nan=False).encode("utf-8")


def sha(data):
    return hashlib.sha256(data).hexdigest()


def checked(path):
    for entry in (path, *path.parents):
        attrs = entry.lstat()
        require(not stat.S_ISLNK(attrs.st_mode) and
                not getattr(attrs, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT,
                "Linked release input")
    require(path.is_file(), "Expected a regular file")
    return path


def digest(path):
    with checked(path).open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def unique(pairs):
    require(len(dict(pairs)) == len(pairs), "Duplicate field")
    return dict(pairs)


def load(path):
    return json.loads(checked(path).read_text(encoding="utf-8-sig"), object_pairs_hook=unique)


def utc(value):
    require(isinstance(value, str) and re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ", value),
            "Use UTC seconds")
    return datetime.fromisoformat(value)


def now():
    return datetime.now(timezone.utc)


def checkout():
    def git(*args):
        return subprocess.check_output(["git", *args], encoding="utf-8").strip()

    require(Path(git("rev-parse", "--show-toplevel")).resolve() == BASE and
            Path.cwd().resolve() == BASE, "Run from the reviewed checkout root")
    require(not git("status", "--porcelain", "--untracked-files=all"), "Dirty checkout")
    return git("rev-parse", "HEAD")


def write_once(path, value):
    with path.open("xb") as f:
        f.write(encode(value) + b"\n")
        f.flush()
        os.fsync(f.fileno())


def verified_push(repo, revision, ref):
    """Bind a public push check to the request. Never query a private staging revision."""
    require(re.fullmatch(r"[0-9a-f]{40}", revision) and
            re.fullmatch(r"main|v[0-9]+\.[0-9]+\.[0-9]+(?:-beta\.[0-9]+)?", ref),
            "Invalid public revision or ref")

    def api(path):
        return json.loads(subprocess.check_output(
            ["gh", "api", "--hostname", "github.com", f"repos/{repo}/actions/{path}"],
            timeout=30, encoding="utf-8"))

    # A main push may legitimately skip release-only steps. A version tag
    # must pass every push workflow, including the tag-only artifact upload.
    tag = ref != "main"
    endpoint = "runs" if tag else "workflows/verify.yml/runs"
    page = api(f"{endpoint}?event=push&branch={ref}&head_sha={revision}&per_page=100")
    runs = page["workflow_runs"]
    require(page["total_count"] == len(runs) and
            sum(run["path"] == ".github/workflows/verify.yml" for run in runs) == 1,
            f"Incomplete or ambiguous verify runs for {ref}")

    def passed(item):
        return item["status"] == "completed" and item["conclusion"] == "success"

    evidence = []
    receipt = None
    for run in sorted(runs, key=lambda item: item["id"]):
        require(run["repository"]["full_name"] == repo and run["event"] == "push"
                and run["head_branch"] == ref and run["head_sha"] == revision and passed(run),
                f"Unverified push for {ref}: {run['path']}")
        run_id, attempt = run["id"], run["run_attempt"]
        page = api(f"runs/{run_id}/attempts/{attempt}/jobs?per_page=100")
        jobs = page["jobs"]
        require(jobs and page["total_count"] == len(jobs),
                f"Incomplete job list for {ref} run {run_id}")
        for job in jobs:
            require(job["run_id"] == run_id and job["run_attempt"] == attempt
                    and job["head_sha"] == revision and passed(job),
                    f"Unsuccessful job for {ref}: {job['name']}")
            if tag:
                require(job["steps"] and all(passed(step) for step in job["steps"]),
                        f"Incomplete tag steps for {ref}: {job['name']}")
        if run["path"] == ".github/workflows/verify.yml":
            checks = [job for job in jobs if job["name"] == "verify"]
            require(len(checks) == 1, f"Missing or ambiguous verify job for {ref}")
            if tag:
                required = {"Check release identity and retry policy", "Analyze and test Flutter",
                            "Build APKs and run Android native regressions with JDK 17",
                            "Check actual APK", "Upload unsigned host APKs for tag"}
                missing = required - {step["name"] for step in checks[0]["steps"]}
                require(not missing, f"Missing tag checks for {ref}: {sorted(missing)}")
            receipt = dict(ref=ref, revision=revision, run=run_id, attempt=attempt, job=checks[0]["id"])
        evidence.append(dict(path=run["path"], run=run_id, attempt=attempt,
                             jobs=sorted(job["id"] for job in jobs)))
    require(receipt is not None, f"Missing verify evidence for {ref}")
    if tag:
        receipt["workflows"] = evidence
    return receipt


class Gate:
    def __init__(self, review, action, inputs, *, minimum=2):
        repo, floor = ACTIONS[action]
        require((BASE/"client/pubspec.yaml").is_file() == (repo == HOST), "Wrong source repository")
        self.root = Path(review).absolute()
        require(not self.root.resolve().is_relative_to(BASE), "Use a private review outside Git")
        window = load(self.root/"review.json")
        require(isinstance(window, dict) and set(window) == {"tier", "from", "until"},
                "Unexpected review fields")
        tier = window["tier"]
        require(tier in ("L2", "L3") and int(tier[1]) >= max(floor, minimum),
                "Insufficient scope or separate change decision required")
        start, self.end = utc(window["from"]), utc(window["until"])
        require(start <= now() < self.end <= start + timedelta(hours=24), "Review window closed")
        if "evidenceUntil" in inputs:
            require(self.end <= utc(inputs["evidenceUntil"]), "Technical evidence expires first")
        topics = PROOFS + (SPECIAL if tier == "L3" else ())
        if action in ("first-sites", "migrate-sites"):
            topics += ("continuity",)
        evidence = {}
        for name in topics:
            path = self.root/(name+".md")
            require(checked(path).read_text(encoding="utf-8-sig").strip(), "Empty evidence")
            evidence[name] = digest(path)
        self.action = action
        self.inputs = json.loads(encode(inputs))
        self.minimum = minimum
        # Bind both locations without exposing private paths in a preview.
        locations = [os.path.normcase(str(path.resolve())) for path in (BASE, self.root)]
        self.request = dict(schema=3, locationsSha256=sha(encode(locations)),
                            repository=repo, revision=checkout(), operation=action,
                            inputs=self.inputs, review=window, evidence=evidence)
        # Signing stays offline. Rebuilding the gate also rechecks the live run
        # and invalidates a previous decision if the run has been retried.
        if action in ("tag-host", "upload-draft", "publish-host"):
            refs = ["main"]
            if action != "tag-host":
                tag = self.inputs["identity"]["tag"]
                require(tag != "main", "Expected a version tag")
                refs.append(tag)
            self.request["checks"] = [verified_push(repo, self.request["revision"], ref)
                                      for ref in refs]
        elif action in ("publish-sites", "first-sites"):
            commits = self.inputs.get("sourceCommits")
            require(isinstance(commits, dict) and commits
                    and commits.keys() == self.inputs["versions"].keys(),
                    "Missing public source commits")
            self.request["checks"] = [verified_push(repo, commit, "main")
                                      for commit in sorted(set(commits.values()))]
        self.key = sha(encode(self.request))
        self.station = Path.home()/".wowgallery"/"delivery-v3"
        self.attempt = self.station/(self.key+".attempt.json")
        self.result = self.station/(self.key+".result.json")

    def proposal(self):
        return dict(request=self.request, requestSha256=self.key, authorized=False)

    def verify(self, confirmation):
        require(not os.environ.get("CI"), "CI cannot operate the release station")
        require(confirmation == self.key and not os.path.lexists(self.root/"STOP")
                and not os.path.lexists(self.station/(self.key+".STOP")),
                "Missing, withdrawn or mismatched confirmation")
        decision = load(self.root/"decision.json")
        require(decision == {"decision": "approve", "intent": "owner-requested-release",
                             "requestSha256": self.key,
                             "operation": self.action, "schema": 3} and type(decision["schema"]) is int,
                "Decision does not match the exact request")
        require(not os.path.lexists(self.result), "Completed operation")
        require(now() < self.end, "Expired decision")

    def claim(self, confirmation):
        self.verify(confirmation)
        self.station.mkdir(mode=0o700, parents=True, exist_ok=True)
        # A crash or an uncertain response leaves the claim consumed. A retry
        # requires reconciliation and a fresh decision, never deleting a file.
        write_once(self.attempt, self.request)
        self.recheck(confirmation)

    def recheck(self, confirmation):
        current = Gate(self.root, self.action, self.inputs, minimum=self.minimum)
        require(current.key == self.key and load(self.attempt) == self.request, "Attempt drift")
        current.verify(confirmation)

    def finish(self, observed):
        finish(self.key, self.action, observed)


def finish(key, action, observed):
    require(re.fullmatch("[a-f0-9]{64}", key), "Invalid request digest")
    station = Path.home()/".wowgallery"/"delivery-v3"
    claim = load(station/(key+".attempt.json"))
    require(sha(encode(claim)) == key and claim["operation"] == action, "Wrong attempt")
    write_once(station/(key+".result.json"),
               dict(requestSha256=key, operation=action, utc=now().isoformat(), observed=observed))


def catalog(role, source, previous):
    """Compare the actual manifests with their verified predecessor archives."""
    envelope = load(previous/"index.json")
    require(sha(base64.b64decode(envelope["publicKey"], validate=True)) == PINS[role],
            "Unexpected publisher key")
    before = json.loads(envelope["payload"], object_pairs_hook=unique)
    publisher = "wowgallery."+role
    require(before["publisher"] == publisher, "Publisher change requires separate review")
    ids = load(source/"catalog.json")
    require(isinstance(ids, list) and ids and len(ids) == len(set(ids)), "Bad selection")
    old = {p["id"]: p for p in before["plugins"]}
    require(len(old) == len(before["plugins"]), "Ambiguous predecessor")
    minimum = 3 if set(ids) != set(old) else 2
    rows, versions = [], {}
    for name in ids:
        require(re.fullmatch("[a-z][a-z0-9_-]*", name), "Invalid plugin ID")
        manifest, entry = [checked(source/name/file).read_bytes().decode("utf-8").replace("\r\n", "\n")
                           for file in ("manifest.json", "main.dart")]
        model = json.loads(manifest, object_pairs_hook=unique)
        require(model["id"] == name and model["publisher"] == publisher, "Invalid plugin identity")
        versions[name] = model["version"]
        rows.append([name, manifest, entry])
        if name in old:
            prior = old[name]
            require(re.fullmatch(r"packages/[a-z0-9_.-]+\.wgp", prior["url"]), "Bad URL")
            path = previous/prior["url"]
            require(digest(path) == prior["sha256"], "Changed predecessor")
            with zipfile.ZipFile(path) as package:
                require(package.getinfo("manifest.json").file_size <= 4*1024**2, "Invalid manifest")
                original = json.loads(package.read("manifest.json"), object_pairs_hook=unique)
            # Treat any change to grants, destinations, role or capabilities as L3.
            for field in ("permissions", "domains", "role", "requiredHostCapabilities"):
                if original.get(field) != model.get(field):
                    minimum = 3
    inputs = dict(publisher=publisher, keySha256=PINS[role], versions=versions,
                  predecessor=digest(previous/"index.json"), signingSha256=sha(encode(rows)))
    return inputs, minimum


def site_limits(action, inputs, parent):
    # Dart verifies each mode receipt through the corresponding release date.
    # Do not let a review window straddle the first evidence expiry.
    data = load(BASE/"review/admission.json")
    active = {p["id"]: p for p in data["plugins"] if p["distribution"] == "approved"}
    require(active.keys() == inputs["versions"].keys(), "Selection changed")
    dates = [row["release"]["expiresOn"] for row in active.values()]
    if action == "migrate-sites":
        dates.append(load(BASE/"review/migration.json")["expiresOn"])
    if action == "publish-sites":
        require(parent and re.fullmatch("[a-f0-9]{40}", parent), "Missing distribution parent")
        inputs["parent"] = parent
        inputs["sourceCommits"] = {k: row["release"]["sourceCommit"] for k, row in active.items()}
    expires = min(utc(day+"T00:00:00Z") for day in dates) + timedelta(days=1)
    inputs["evidenceUntil"] = expires.strftime("%Y-%m-%dT%H:%M:%SZ")


def device_qa(qa_dir, revision):
    """Require passing isolated real-device QA receipts (including Release R8 AOT) bound to the exact revision."""
    require(qa_dir is not None, "Missing real-device QA receipt directory (--device-qa-dir)")
    root = Path(qa_dir).resolve()
    require(root.is_dir(), "Real-device QA directory does not exist")
    receipts = {}
    suites = (
        ("smoke", "qa-isolation", False),
        ("download-commit", "download-commit", False),
        ("release-smoke", "release-smoke", True),
    )
    for suite, report, require_release_r8 in suites:
        suite_dir = root / suite
        require(suite_dir.is_dir(), f"Missing real-device QA suite: {suite}")
        matched = None
        for run_dir in sorted(suite_dir.glob("run-*"), reverse=True):
            if not run_dir.is_dir():
                continue
            verified_path = run_dir / "verified.json"
            protection_path = run_dir / "protection.json"
            results_path = run_dir / f"{report}-results.json"
            if not (verified_path.is_file() and protection_path.is_file() and results_path.is_file()):
                continue
            verified = load(verified_path)
            protection = load(protection_path)
            results = load(results_path)
            if (verified.get("revision") != revision
                    or verified.get("package") != "io.wowgallery.wowgallery.qa"
                    or protection.get("unchanged") is not True
                    or results.get("suite") != report
                    or results.get("completed") is not True):
                continue
            if require_release_r8 and (
                verified.get("mode") != "release"
                or verified.get("r8Minified") is not True
                or not re.fullmatch(r"[a-f0-9]{64}", str(verified.get("r8MappingSha256") or ""))
            ):
                continue
            if suite in ("smoke", "release-smoke") and not (
                results.get("creatorWorker") is True
                and results.get("d4rtBridge") is True
                and results.get("secureStorage") is True
                and results.get("webviewInit") is True
            ):
                continue
            matched = dict(
                verifiedSha256=digest(verified_path),
                protectionSha256=digest(protection_path),
                resultsSha256=digest(results_path),
            )
            break
        require(matched is not None, f"Missing passing real-device QA receipt for {suite} at {revision}")
        receipts[suite] = matched
    return receipts


def command(args):
    action = args.action
    if args.phase == "finish":
        if action == "sign-apk":
            require(args.output_arm64 and args.output_arm32, "Missing signed split APK outputs")
            finish(args.confirm, action, dict(sha256={
                "arm64-v8a": digest(args.output_arm64),
                "armeabi-v7a": digest(args.output_arm32),
            }))
        else:
            finish(args.confirm, action, dict(sha256=digest(args.output)))
        return
    if action == "sign-apk":
        require(args.apk_arm64 and args.apk_arm32 and args.expected_arm64 and args.expected_arm32,
                "Missing split APK inputs or digests")
        apks = {
            "arm64-v8a": digest(args.apk_arm64),
            "armeabi-v7a": digest(args.apk_arm32),
        }
        expected = {
            "arm64-v8a": args.expected_arm64.lower(),
            "armeabi-v7a": args.expected_arm32.lower(),
        }
        require(apks == expected, "Wrong APK")
        require(args.previous_code >= 2 and args.tag, "Missing release identity")
        qa_receipts = device_qa(args.device_qa_dir, checkout())
        inputs = dict(unsignedSha256=apks, previousCode=args.previous_code,
                      tag=args.tag, certificate=CERT, package="io.wowgallery.wowgallery",
                      deviceQa=qa_receipts)
        minimum = 2
    else:
        role = "base" if action == "sign-base" else "sites"
        inputs, minimum = catalog(role, args.source, args.previous)
        if role == "sites":
            site_limits(action, inputs, args.parent)
        if action == "publish-sites":
            inputs.update(indexSha256=digest(args.index), target=TARGET, branch="main",
                          steps=["packages", "anonymous-readback", "index"])
    gate = Gate(args.review, action, inputs, minimum=minimum)
    if args.phase == "claim":
        gate.claim(args.confirm)
    elif args.phase == "check":
        gate.recheck(args.confirm)
    print(encode(gate.proposal()).decode())


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=["sign-apk", "sign-base", "sign-sites",
                                           "migrate-sites", "publish-sites"])
    parser.add_argument("phase", choices=["plan", "claim", "check", "finish"])
    for flag in ("review", "source", "previous", "index", "apk", "output",
                 "apk-arm64", "apk-arm32", "output-arm64", "output-arm32",
                 "device-qa-dir"):
        parser.add_argument("--"+flag, type=Path)
    parser.add_argument("--parent")
    parser.add_argument("--confirm")
    parser.add_argument("--expected")
    parser.add_argument("--expected-arm64")
    parser.add_argument("--expected-arm32")
    parser.add_argument("--tag")
    parser.add_argument("--previous-code", type=int)
    command(parser.parse_args())
