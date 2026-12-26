"""Offline policy tests. No production key, account, network or user ledger."""
import base64
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import delivery as d


class TagCiTest(unittest.TestCase):
    revision = "a"*40
    tag = "v1.0.0-beta.2"

    def setUp(self):
        self.push = dict(id=10, run_attempt=2, repository=dict(full_name=d.HOST),
                        event="push", path=".github/workflows/verify.yml",
                        head_branch=self.tag, head_sha=self.revision,
                        status="completed", conclusion="success")
        self.steps = [dict(name=name, status="completed", conclusion="success") for name in (
            "Check release identity and retry policy",
            "Analyze and test Flutter",
            "Build APKs and run Android native regressions with JDK 17",
            "Check actual APK", "Upload unsigned host APKs for tag",
        )]
        self.job = dict(id=12, run_id=10, run_attempt=2, head_sha=self.revision,
                        name="verify", status="completed", conclusion="success", steps=self.steps)

    def check(self, *, runs=None, jobs=None, count=None):
        runs = [self.push] if runs is None else runs
        jobs = [self.job] if jobs is None else jobs
        def api(command, **kwargs):
            path = command[-1]
            self.assertEqual(command[:-1], ["gh", "api", "--hostname", "github.com"])
            self.assertTrue(path.startswith("repos/"+d.HOST+"/actions/"))
            if "/runs?" in path:
                self.assertIn("event=push", path)
                self.assertIn("branch="+self.tag, path)
                self.assertIn("head_sha="+self.revision, path)
                return json.dumps(dict(total_count=len(runs), workflow_runs=runs))
            if "/runs/11/attempts/1/jobs" in path:
                extra = dict(self.job, id=13, run_id=11, run_attempt=1, name="additional")
                return json.dumps(dict(total_count=1, jobs=[extra]))
            self.assertIn("/runs/10/attempts/2/jobs", path)
            return json.dumps(dict(total_count=len(jobs) if count is None else count, jobs=jobs))

        with patch.object(d.subprocess, "check_output", side_effect=api):
            return d.verified_push(d.HOST, self.revision, self.tag)

    def test_tag_steps_exist_in_the_workflow(self):
        workflow = (d.BASE/".github/workflows/verify.yml").read_text(encoding="utf-8").splitlines()
        for step in self.steps:
            self.assertIn("      - name: "+step["name"], workflow)

    def test_only_complete_tag_checks_count(self):
        receipt = self.check()
        self.assertEqual(receipt["attempt"], 2)
        for changes in (dict(head_branch="main"), dict(head_sha="b"*40), dict(event="pull_request"),
                        dict(status="in_progress"), dict(conclusion="cancelled"), dict(conclusion="failure")):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                self.check(runs=[dict(self.push, **changes)])
        for bad in ([], [self.push, self.push]):
            with self.assertRaises(ValueError):
                self.check(runs=bad)
        with self.assertRaises(ValueError):
            self.check(count=2)
        for changes in (dict(run_attempt=1), dict(status="queued"), dict(conclusion="skipped"),
                        dict(steps=[]), dict(steps=self.steps[:-1])):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                self.check(jobs=[dict(self.job, **changes)])
        for state in ("skipped", "failure", "cancelled", "neutral", None):
            with self.subTest(state=state), self.assertRaises(ValueError):
                self.check(jobs=[self.job, dict(self.job, id=13, name="extra", conclusion=state)])
            with self.subTest(step=state), self.assertRaises(ValueError):
                self.check(jobs=[dict(self.job, steps=[*self.steps, dict(self.steps[0], conclusion=state)])])

    def test_other_tag_workflows_are_required_and_bound(self):
        extra = dict(self.push, id=11, run_attempt=1, path=".github/workflows/extra.yml")
        with self.assertRaises(ValueError):
            self.check(runs=[self.push, dict(extra, status="queued", conclusion=None)])
        self.assertNotEqual(self.check(), self.check(runs=[extra, self.push]))
        self.assertEqual(self.check(runs=[extra, self.push]), self.check(runs=[self.push, extra]))


class DeliveryTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.repo = self.root/"repo"
        self.repo.mkdir()
        self.clock = d.utc("2031-01-01T00:00:00Z")
        for stub in [patch.object(d, "verified_push", return_value={"run": 1}),
                     patch.object(d, "BASE", self.repo), patch.object(d, "checkout", return_value="1"*40),
                     patch.object(Path, "home", return_value=self.root),
                     patch.object(os, "environ", dict(os.environ, CI="")), patch.object(d, "now", lambda: self.clock)]:
            stub.start()
            self.addCleanup(stub.stop)
        self.window = dict(tier="L3", **{"from": "2031-01-01T00:00:00Z"},
                           until="2031-01-02T00:00:00Z")
        self.save()
        for field in (*d.PROOFS, *d.SPECIAL, "continuity"):
            (self.root/(field+".md")).write_text("synthetic")
        self.inputs = dict(index="e"*64, version="1.0.0", target=d.TARGET,
                           identity={"tag": "v1.0.0"}, versions={"test": "1.0.0"},
                           sourceCommits={"test": "b"*40})

    def save(self):
        (self.root/"review.json").write_bytes(d.encode(self.window))

    def gate(self, op="first-sites"):
        return d.Gate(self.root, op, self.inputs)

    def approve(self, gate):
        (self.root/"decision.json").write_bytes(d.encode(
            dict(operation=gate.action, decision="approve", intent="owner-requested-release",
                 requestSha256=gate.key, schema=3)))

    def test_selection(self):
        for action in d.ACTIONS:
            if d.ACTIONS[action][0] == d.HOST:
                with self.assertRaises(ValueError):
                    self.gate(action)
        (self.repo/"client").mkdir()
        (self.repo/"client/pubspec.yaml").touch()
        for action in ("sign-apk", "sign-base", "upload-draft", "tag-host", "publish-host"):
            with self.subTest(action=action):
                gate = self.gate(action)
                self.approve(gate)
                gate.claim(gate.key)
                gate.finish({"ok": True})
        with self.assertRaises(ValueError):
            self.gate("sign-sites")

    def test_host_draft_and_publication_recheck_tag_attempt(self):
        (self.repo/"client").mkdir()
        (self.repo/"client/pubspec.yaml").touch()
        for action in ("upload-draft", "publish-host"):
            with self.subTest(action=action), patch.object(d, "verified_push") as verify:
                verify.return_value = {"attempt": 1}
                gate = self.gate(action)
                self.assertEqual([c.args for c in verify.call_args_list],
                                 [(d.HOST, "1"*40, ref) for ref in ("main", "v1.0.0")])
                self.approve(gate)
                gate.claim(gate.key)
                verify.side_effect = [{"attempt": 1}, {"attempt": 2}]
                with self.assertRaisesRegex(ValueError, "Attempt drift"):
                    gate.recheck(gate.key)
                self.assertFalse(gate.result.exists())
                verify.side_effect = [{"attempt": 1}, ValueError("tag failed")]
                with self.assertRaisesRegex(ValueError, "tag failed"):
                    self.gate(action)
        with patch.dict(self.inputs, identity={"tag": "main"}), self.assertRaises(ValueError):
            self.gate("publish-host")

    def test_l2_l3_l4(self):
        self.window["tier"] = "L2"
        self.save()
        (self.root/"privacy.md").unlink()
        self.gate("sign-sites")
        for action in ("migrate-sites", "first-sites"):
            with self.assertRaises(ValueError):
                self.gate(action)
        with self.assertRaises(ValueError):
            d.Gate(self.root, "publish-sites", self.inputs, minimum=3)
        for tier in ("L1", "L3", "L4", 4):
            self.window["tier"] = tier
            self.save()
            with self.assertRaises((ValueError, OSError)):
                self.gate()

    def test_missing_and_changed_evidence(self):
        gate = self.gate()
        self.approve(gate)
        for field in (*d.PROOFS, *d.SPECIAL, "continuity"):
            path = self.root/(field+".md")
            with self.subTest(field=field):
                path.write_text(" ")
                with self.assertRaises(ValueError):
                    self.gate()
                path.write_text("changed")
                with self.assertRaises(ValueError):
                    self.gate().claim(gate.key)
                path.write_text("synthetic")
        self.assertFalse(gate.attempt.exists())

    def test_locations_and_station_stop(self):
        gate = self.gate()
        self.approve(gate)
        import shutil
        with tempfile.TemporaryDirectory() as folder:
            other = Path(folder).resolve()
            for f in self.root.iterdir():
                if f.is_file():
                    shutil.copyfile(f, other/f.name)
            with self.assertRaises(ValueError):
                d.Gate(other, gate.action, self.inputs).verify(gate.key)
            with patch.object(d, "BASE", other):
                with self.assertRaises(ValueError):
                    self.gate().verify(gate.key)
        gate.claim(gate.key)
        (gate.station/(gate.key+".STOP")).touch()
        with self.assertRaisesRegex(ValueError, "withdrawn"):
            gate.recheck(gate.key)

    def test_parent_and_evidence_window(self):
        review = self.repo/"review"
        review.mkdir()
        row = dict(id="test", distribution="approved", release=dict(expiresOn="2031-01-01", sourceCommit="b"*40))
        (review/"admission.json").write_bytes(d.encode(dict(plugins=[row])))
        fields = dict(versions={"test": "1.0.0"})
        with self.assertRaises(ValueError):
            d.site_limits("publish-sites", fields, None)
        d.site_limits("publish-sites", fields, "a"*40)
        first = d.Gate(self.root, "publish-sites", fields)
        self.approve(first)
        d.site_limits("publish-sites", fields, "b"*40)
        with self.assertRaises(ValueError):
            d.Gate(self.root, "publish-sites", fields).verify(first.key)
        (review/"migration.json").write_bytes(d.encode(dict(expiresOn="2030-12-31")))
        d.site_limits("migrate-sites", fields, None)
        with self.assertRaisesRegex(ValueError, "expires first"):
            d.Gate(self.root, "migrate-sites", fields)

    def test_request_drift(self):
        gate = self.gate()
        self.approve(gate)
        for field in self.inputs:
            replacement = {"test": "c"*40} if field in ("versions", "sourceCommits") else "other"
            with patch.dict(self.inputs, {field: replacement}), self.assertRaises(ValueError):
                self.gate().claim(gate.key)
        with patch.object(d, "checkout", return_value="2"*40), self.assertRaises(ValueError):
            self.gate().claim(gate.key)
        with self.assertRaises(ValueError):
            self.gate("publish-sites").claim(gate.key)
        self.assertFalse(gate.attempt.exists())

    def test_time(self):
        for expiry in ("2031-01-01T00:00:00Z", "2031-01-02T00:00:01Z", "2031-01-01T23:00:00"):
            self.window["until"] = expiry
            self.save()
            with self.assertRaises(ValueError):
                self.gate()
        self.window.update({"from": "2031-01-01T00:00:01Z", "until": "2031-01-01T23:00:00Z"})
        self.save()
        with self.assertRaises(ValueError):
            self.gate()

    def test_no_implicit_grant(self):
        gate = self.gate()
        self.assertFalse(gate.proposal()["authorized"])
        with self.assertRaises(FileNotFoundError):
            gate.claim(gate.key)
        for data in ('{"decision":"approve","decision":"approve"}', '{"schema":2}', '{}'):
            (self.root/"decision.json").write_text(data)
            with self.assertRaises(ValueError):
                gate.claim(gate.key)
        self.approve(gate)
        with patch.dict(os.environ, {"CI": "true"}), self.assertRaises(ValueError):
            gate.claim(gate.key)
        self.assertFalse(gate.attempt.exists())

    def test_revoke_and_expire(self):
        gate = self.gate()
        self.approve(gate)
        gate.claim(gate.key)
        path = self.root/"STOP"
        path.touch()
        with self.assertRaises(ValueError):
            gate.recheck(gate.key)
        path.unlink()
        self.clock = gate.end
        with self.assertRaises(ValueError):
            gate.recheck(gate.key)

    def test_one_use_after_interrupt(self):
        gate = self.gate()
        self.approve(gate)
        gate.claim(gate.key)
        with self.assertRaises(FileExistsError):
            self.gate().claim(gate.key)
        with self.assertRaises(ValueError):
            d.finish(gate.key, "sign-sites", {})
        gate.finish({"readback": "ok"})
        with self.assertRaises(ValueError):
            gate.recheck(gate.key)
        with self.assertRaises(FileExistsError):
            gate.finish({})

    def test_catalog(self):
        package = self.root/"packages/test.wgp"
        package.parent.mkdir()
        plugin = self.root/"test"
        plugin.mkdir()
        meta = dict(id="test", version="1.0.0", publisher="wowgallery.sites", permissions=["http"])
        (plugin/"manifest.json").write_bytes(d.encode(meta))
        (plugin/"main.dart").write_bytes(b"test\r\n")
        (self.root/"catalog.json").write_text('["test"]')
        with zipfile.ZipFile(package, "w") as z:
            z.writestr("manifest.json", d.encode(meta))
        index = dict(publisher=meta["publisher"], plugins=[
            dict(id="test", sha256=d.digest(package), url="packages/test.wgp")])
        (self.root/"index.json").write_bytes(d.encode(dict(
            publicKey=base64.b64encode(b"test").decode(), payload=json.dumps(index))))
        with patch.dict(d.PINS, {"sites": d.sha(b"test")}):
            source, risk = d.catalog("sites", self.root, self.root)
            self.assertEqual(risk, 2)
            self.assertEqual(source["signingSha256"], d.sha(d.encode(
                [["test", d.encode(meta).decode(), "test\n"]])))
            for field in ("permissions", "domains", "role", "requiredHostCapabilities"):
                (plugin/"manifest.json").write_bytes(d.encode(dict(meta, **{field: ["new"]})))
                self.assertEqual(d.catalog("sites", self.root, self.root)[1], 3)
            package.write_bytes(b"corrupt")
            with self.assertRaises(ValueError):
                d.catalog("sites", self.root, self.root)
        with self.assertRaises(ValueError):
            d.catalog("sites", self.root, self.root)


    def test_split_apk_sign_command(self):
        import argparse
        from contextlib import redirect_stdout
        import io
        (self.repo/"client").mkdir()
        (self.repo/"client/pubspec.yaml").touch()
        arm64 = self.root/"app-arm64-v8a-release.apk"
        arm32 = self.root/"app-armeabi-v7a-release.apk"
        arm64.write_bytes(b"arm64-bytes")
        arm32.write_bytes(b"arm32-bytes")
        qa_dir = self.root/"device-qa"
        smoke_run = qa_dir/"smoke/run-test1"
        dl_run = qa_dir/"download-commit/run-test1"
        rel_run = qa_dir/"release-smoke/run-test1"
        smoke_run.mkdir(parents=True)
        dl_run.mkdir(parents=True)
        rel_run.mkdir(parents=True)
        profile_verified = d.encode(dict(
            revision="1"*40, package="io.wowgallery.wowgallery.qa", mode="profile",
        ))
        release_verified = d.encode(dict(
            revision="1"*40, package="io.wowgallery.wowgallery.qa",
            mode="release", r8Minified=True, r8MappingSha256="a"*64,
        ))
        for run_dir in (smoke_run, dl_run):
            (run_dir/"verified.json").write_bytes(profile_verified)
            (run_dir/"protection.json").write_bytes(d.encode(dict(unchanged=True)))
        (rel_run/"verified.json").write_bytes(release_verified)
        (rel_run/"protection.json").write_bytes(d.encode(dict(unchanged=True)))
        (smoke_run/"qa-isolation-results.json").write_bytes(d.encode(dict(
            suite="qa-isolation", completed=True, creatorWorker=True,
            d4rtBridge=True, secureStorage=True, webviewInit=True,
        )))
        (dl_run/"download-commit-results.json").write_bytes(d.encode(dict(
            suite="download-commit", completed=True,
        )))
        (rel_run/"release-smoke-results.json").write_bytes(d.encode(dict(
            suite="release-smoke", completed=True, creatorWorker=True,
            d4rtBridge=True, secureStorage=True, webviewInit=True,
        )))
        args = argparse.Namespace(
            action="sign-apk", phase="plan", review=self.root, source=None,
            previous=None, index=None, apk=None, output=None,
            apk_arm64=arm64, apk_arm32=arm32, output_arm64=None, output_arm32=None,
            device_qa_dir=None, parent=None, confirm=None, expected=None,
            expected_arm64=d.digest(arm64), expected_arm32=d.digest(arm32),
            tag="v0.5.1", previous_code=6,
        )
        # Missing device QA directory must block signing plan.
        with self.assertRaisesRegex(ValueError, "device-qa-dir"):
            d.command(args)
        # Profile-mode / unminified release-smoke receipt must block signing plan.
        args.device_qa_dir = qa_dir
        (rel_run/"verified.json").write_bytes(d.encode(dict(
            revision="1"*40, package="io.wowgallery.wowgallery.qa",
            mode="profile", r8Minified=False,
        )))
        with self.assertRaisesRegex(ValueError, "release-smoke"):
            d.command(args)
        # Revision mismatch in device QA receipt must block signing plan.
        (rel_run/"verified.json").write_bytes(release_verified)
        (smoke_run/"verified.json").write_bytes(d.encode(dict(
            revision="2"*40, package="io.wowgallery.wowgallery.qa", mode="profile",
        )))
        with self.assertRaisesRegex(ValueError, "smoke"):
            d.command(args)
        # Incomplete smoke bridge/storage/webview checks must block signing plan.
        (smoke_run/"verified.json").write_bytes(profile_verified)
        (rel_run/"release-smoke-results.json").write_bytes(d.encode(dict(
            suite="release-smoke", completed=True, creatorWorker=True,
            d4rtBridge=False, secureStorage=True, webviewInit=True,
        )))
        with self.assertRaisesRegex(ValueError, "release-smoke"):
            d.command(args)
        # Restore passing receipt and verify full sign-apk lifecycle.
        (rel_run/"release-smoke-results.json").write_bytes(d.encode(dict(
            suite="release-smoke", completed=True, creatorWorker=True,
            d4rtBridge=True, secureStorage=True, webviewInit=True,
        )))
        with redirect_stdout(io.StringIO()) as out:
            d.command(args)
        plan = json.loads(out.getvalue())
        self.assertFalse(plan["authorized"])
        self.assertEqual(plan["request"]["inputs"]["unsignedSha256"], {
            "arm64-v8a": d.digest(arm64),
            "armeabi-v7a": d.digest(arm32),
        })
        self.assertIn("smoke", plan["request"]["inputs"]["deviceQa"])
        self.assertIn("download-commit", plan["request"]["inputs"]["deviceQa"])
        self.assertIn("release-smoke", plan["request"]["inputs"]["deviceQa"])
        key = plan["requestSha256"]
        (self.root/"decision.json").write_bytes(d.encode(
            dict(operation="sign-apk", decision="approve", intent="owner-requested-release",
                 requestSha256=key, schema=3)))
        args.phase = "claim"
        args.confirm = key
        with redirect_stdout(io.StringIO()):
            d.command(args)
        out64 = self.root/"signed-arm64.apk"
        out32 = self.root/"signed-arm32.apk"
        out64.write_bytes(b"signed-64")
        out32.write_bytes(b"signed-32")
        args.phase = "finish"
        args.output_arm64 = out64
        args.output_arm32 = out32
        d.command(args)
        result = d.load(self.root/".wowgallery/delivery-v3"/(key+".result.json"))
        self.assertEqual(result["observed"]["sha256"], {
            "arm64-v8a": d.digest(out64),
            "armeabi-v7a": d.digest(out32),
        })


if __name__ == "__main__":
    unittest.main()
