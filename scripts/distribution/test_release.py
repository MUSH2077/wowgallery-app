import hashlib
import io
from pathlib import Path
import sys
import tarfile
import tempfile
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import release as r


class ChannelTest(unittest.TestCase):
    old = r.Version.parse("0.2.0+2")
    beta = r.Version.parse("0.3.0-beta.1+3")
    stable = r.Version.parse("0.3.0+4")

    def test_names(self):
        self.assertEqual(self.stable.manifest()["apks"], {
            "arm64-v8a": "WowGallery-0.3.0-4-arm64-v8a-release.apk",
            "armeabi-v7a": "WowGallery-0.3.0-4-armeabi-v7a-release.apk",
        })
        self.assertEqual(self.stable.manifest()["abiVersionCodes"], {
            "arm64-v8a": 2004,
            "armeabi-v7a": 1004,
        })
        self.assertEqual(self.beta.manifest()["source"], "WowGallery-0.3.0-beta.1-3-source.tar.gz")
        for bad in ["0.2.0", "01.0.0+1", "0.3.0-rc.1+4", "0.3.0-beta.0+3",
                    "0.3.0-beta.01+3", "0.3.0+03", "0.3.0+2100000001", "0.3.0+0"]:
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                r.Version.parse(bad)

    def test_channels(self):
        for incoming, installed, opt_in, verified, result in [
            (self.beta, self.old, True, True, True),
            (self.beta, self.old, False, True, False),
            (self.stable, self.beta, False, True, True),
            (self.stable, self.old, False, True, True),
            (self.stable, self.old, True, None, False),
            (r.Version.parse("0.2.1+6"), self.beta, True, True, False),
            (r.Version.parse("0.3.0-beta.2+3"), self.beta, True, True, False),
            (r.Version.parse("0.3.0-beta.10+11"), self.beta, True, True, True),
            (r.Version.parse("0.3.0-beta.10+12"), self.stable, True, True, False),
            (r.Version.parse("0.3.0+8"), self.stable, True, True, False),
        ]:
            self.assertEqual(incoming.accepts(installed, previews=opt_in, compatible=verified), result)

    def test_latest_and_compatibility_matrix(self):
        r.check_latest(self.stable, self.stable.tag)
        r.check_latest(self.beta, self.old.tag)
        for v, tag in [(self.stable, self.old.tag), (self.beta, self.beta.tag)]:
            with self.assertRaises(ValueError):
                r.check_latest(v, tag)
        self.assertFalse(r.compatible(self.beta, "0.2.0+2", True, []))
        self.assertFalse(r.compatible(self.beta, "0.2.0+2", False, ["0.2.0+2"]))
        self.assertTrue(r.compatible(self.beta, "0.2.0+2", True, ["0.2.0+2"]))

    def test_tag(self):
        v = r.checkout()
        self.assertEqual(v, r.checkout(v.tag))
        with self.assertRaises(ValueError):
            r.checkout("v"+v.name+".1")

    def test_package(self):
        good = f"package: name='{r.PACKAGE}' versionCode='3' versionName='0.3.0-beta.1'"
        r.identity(self.beta, good)
        r.identity(self.beta, good.replace("'3'", "'2003'"), abi="arm64-v8a")
        r.identity(self.beta, good.replace("'3'", "'1003'"), abi="armeabi-v7a")
        self.assertEqual(r.native_abis(["native-code: 'arm64-v8a'"]), ["arm64-v8a"])
        self.assertEqual(r.native_abis(["native-code: 'arm64-v8a' 'armeabi-v7a'"]),
                         ["arm64-v8a", "armeabi-v7a"])
        for bad in [good.replace("'3'", "'4'"), good.replace("-beta.1", ""),
                    good.replace(r.PACKAGE, r.PACKAGE+".qa")]:
            with self.assertRaises(ValueError):
                r.identity(self.beta, bad)
        with self.assertRaises(ValueError):
            r.identity(self.beta, good, abi="arm64-v8a")
        with self.assertRaises(ValueError):
            r.identity(self.beta, good, True)

    def test_cert(self):
        line = "Signer #1 certificate SHA-256 digest: "+r.CERT
        r.certificate(line)
        r.certificate("V3.0 Signer: certificate SHA-256 digest: "+r.CERT)
        for bad in [line+"\n"+line, line[:-2]+"00", "Android Debug\n"+line, ""]:
            with self.assertRaises(ValueError):
                r.certificate(bad)

    def test_draft_retry(self):
        for v in [self.stable, self.beta]:
            cmd = r.draft_args(v, [], "notes.md")
            self.assertIn("--draft", cmd)
            self.assertIn("--latest=false", cmd)
            self.assertEqual("--prerelease" in cmd, bool(v.beta))
            doc = f"# WowGallery {v.tag} (+{v.code}) [{v.channel}]\n\n## 中文\n内容\n## English\nNotes"
            r.notes_text(v, doc)
            with self.assertRaises(ValueError):
                r.notes_text(v, doc.split("## English")[0])
            names = [v.apk_name(abi) for abi in r.ABIS] + [v.manifest()["source"], "checksums.txt"]
            files = {name: (1, "sha256:abc") for name in names}
            rows = [dict(name=k, size=size, digest=h, state="uploaded") for k, (size,h) in files.items()]
            row = dict(name="WowGallery "+v.tag, tag_name=v.tag, draft=True,
                       prerelease=bool(v.beta), assets=rows, body=doc)
            r.readback(v, row, files, doc, draft=True)
            # A stale seven-file plan must fail even if the remote exactly matches it.
            sidecars = {k+".sha256": files[k] for k in names[:-1]}
            stale = rows + [dict(name=k, size=s, digest=h, state="uploaded")
                            for k, (s, h) in sidecars.items()]
            with self.assertRaises(ValueError):
                r.readback(v, row | dict(assets=stale), files | sidecars, doc, draft=True)
            for change in [dict(draft=False), dict(prerelease=not v.beta), dict(body="other"),
                           dict(tag_name="v0.0.0"), dict(assets=rows[:-1]),
                           dict(assets=rows+[rows[0]]), dict(assets=rows[1:]+[dict(rows[0], digest="bad")])]:
                with self.assertRaises(ValueError):
                    r.readback(v, row | change, files, doc, draft=True)

    def test_files(self):
        with tempfile.TemporaryDirectory() as d:
            path = Path(d)/"check.apk"
            path.write_bytes(b"test")
            side = Path(str(path)+".sha256")
            side.write_text(r.digest(path)+"  check.apk\n")
            r.checksum(path)
            path.write_bytes(b"modified")
            with self.assertRaises(ValueError):
                r.checksum(path)
            side.write_text(r.digest(path)+"  wrong.apk\n")
            with self.assertRaises(ValueError):
                r.checksum(path)

    def test_aggregate_requires_exact_hashes_names_and_order(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            v = self.beta
            kit = root/v.manifest()["source"]
            apks = {abi: root/v.apk_name(abi) for abi in r.ABIS}
            lines = []
            for path in [*apks.values(), kit]:
                path.write_bytes(path.name.encode())
                line = f"{r.digest(path)}  {path.name}\n".encode("ascii")
                Path(str(path)+".sha256").write_bytes(line)
                lines.append(line)
            manifest = root/"checksums.txt"
            valid = b"".join(lines)
            with self.assertRaises(ValueError):
                r.release_paths(v, apks, kit)
            for bad in (valid.replace(b"  ", b" "), valid.replace(b"\n", b"\r\n"),
                        valid[1:], b"".join(reversed(lines)), valid+lines[0],
                        valid.replace(b"arm64-v8a", b"arm64-v8b"), b"".join(lines[:2])):
                manifest.write_bytes(bad)
                with self.assertRaises(ValueError):
                    r.release_paths(v, apks, kit)
            manifest.write_bytes(valid)
            paths = r.release_paths(v, dict(reversed(list(apks.items()))), kit)
            self.assertEqual(paths, [*apks.values(), kit, manifest])
            side = Path(str(kit)+".sha256")
            side.write_bytes(b"stale")
            with self.assertRaisesRegex(ValueError, "Invalid checksum"):
                r.release_paths(v, apks, kit)
            kit.write_bytes(b"replacement")
            Path(str(kit)+".sha256").write_bytes(f"{r.digest(kit)}  {kit.name}\n".encode())
            with self.assertRaises(ValueError):
                r.release_paths(v, apks, kit)

    def test_source_export_matches_committed_bytes(self):
        head = r.run("git", "rev-parse", "HEAD")
        with tempfile.TemporaryDirectory() as directory:
            stage = Path(directory) / "source"
            r.run("pwsh", "-NoProfile", "-File", "scripts/distribution/export_source.ps1",
                  "-Revision", head, "-Stage", str(stage))
            for row in r.run("git", "ls-tree", "-r", "-z", head).split("\0"):
                if not row:
                    continue
                meta, name = row.split("\t", 1)
                data = (stage / name).read_bytes()
                oid = hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()
                self.assertEqual(oid, meta.split()[2], name)


    def test_scoped_draft_and_publish_handoff(self):
        import argparse
        from contextlib import redirect_stdout
        import json
        import os
        import delivery

        v = self.stable
        with tempfile.TemporaryDirectory() as d, patch.object(Path, "home", return_value=Path(d)), \
                patch.object(os, "environ", dict(os.environ, CI="")):
            root = Path(d).resolve()
            start = delivery.now().replace(microsecond=0)
            window = {"from": start.strftime("%Y-%m-%dT%H:%M:%SZ"), "tier": "L2",
                      "until": (start+delivery.timedelta(minutes=15)).strftime("%Y-%m-%dT%H:%M:%SZ")}
            (root/"review.json").write_text(json.dumps(window))
            for topic in delivery.PROOFS:
                (root/(topic+".md")).write_text("fixture")
            apks = [root/v.manifest()["apks"][abi] for abi in r.ABIS]
            kit = root/v.manifest()["source"]
            for asset in (*apks, kit):
                asset.write_bytes(b"fixture")
                Path(str(asset)+".sha256").write_bytes(f"{r.digest(asset)}  {asset.name}\n".encode())
            notes = root/"notes"
            notes.write_text("# WowGallery v0.3.0 (+4) [stable]\n## 中文\n验证\n## English\nTest", encoding="utf-8")
            opts = argparse.Namespace(repo=r.REPO, apk=apks, source=kit, notes=notes, tools=None,
                                      review=root, upload=True, confirm=None, audit=False,
                                      publish_handoff=False, tag_handoff=False)
            head = r.clean()
            (root/"checksums.txt").write_bytes(b"".join(
                Path(str(p)+".sha256").read_bytes() for p in [*apks, kit]))
            all_paths = r.release_paths(v, r.match_apks(v, apks), kit)
            rows = r.assets(all_paths)
            draft = dict(id=123, tag_name=v.tag, draft=True, prerelease=False,
                         name="WowGallery "+v.tag, body=notes.read_text(encoding="utf-8"),
                         assets=[dict(name=k, size=s, digest=h, state="uploaded")
                                 for k, (s, h) in rows.items()])

            def api(*args):
                if "commits/" in args[-1]:
                    self.assertTrue(args[-1].endswith("/commits/refs/tags/"+v.tag))
                    return json.dumps({"sha": head})
                if "--slurp" in args:
                    return json.dumps([[draft]] if upload.called else [[]])
                return json.dumps(draft)

            with patch.object(r, "source"), patch.object(r, "inspect"), \
                    patch.object(r, "run", side_effect=api), patch.object(r, "clean", return_value=head), \
                    patch.object(delivery, "verified_push", return_value={"run": 1}), \
                    patch.object(delivery, "checkout", return_value=head), \
                    patch.object(r.subprocess, "run") as upload, redirect_stdout(io.StringIO()) as out:
                r.draft(v, opts)
                plan = json.loads(out.getvalue())
                opts.confirm = plan["requestSha256"]
                with self.assertRaises(FileNotFoundError):
                    r.draft(v, opts)
                decision = dict(operation="upload-draft", requestSha256=opts.confirm,
                                decision="approve", intent="owner-requested-release", schema=3)
                (root/"decision.json").write_text(json.dumps(decision))
                with patch.object(r, "assets", return_value={"other": [1, "bad"]}), \
                        self.assertRaises(ValueError):
                    r.draft(v, opts)
                upload.assert_not_called()
                r.draft(v, opts)
                r.draft(v, opts)  # existing draft permits readback only
                opts.upload = False
                opts.publish_handoff = True
                with self.assertRaises(ValueError):
                    r.draft(v, opts)
                opts.confirm = None
                out.seek(0)
                out.truncate()
                r.draft(v, opts)
                opts.confirm = json.loads(out.getvalue())["requestSha256"]
                decision.update(operation="publish-host", requestSha256=opts.confirm)
                (root/"decision.json").write_text(json.dumps(decision))
                r.draft(v, opts)
                receipt = delivery.load(root/".wowgallery/delivery-v3"/(opts.confirm+".result.json"))
                self.assertEqual(receipt["observed"], dict(handoff=True, published=False, tag=v.tag))
                upload.assert_called_once()
                args = upload.call_args.args[0]
                self.assertIn("--draft", args)
                self.assertEqual([Path(arg).name for arg in args[-4:]],
                                 [p.name for p in apks] + [kit.name, "checksums.txt"])
                self.assertFalse(any(str(arg).endswith(".sha256") for arg in args))

    def test_draft_freezes_and_rechecks_after_lookup(self):
        from types import SimpleNamespace
        from unittest.mock import Mock
        with tempfile.TemporaryDirectory() as folder, patch.object(r.subprocess, "run") as send:
            root = Path(folder)
            apk = root/"fixture.apk"
            notes = root/"release.md"
            apk.write_bytes(b"input")
            notes.write_bytes(b"notes")
            opts = SimpleNamespace(notes=notes, confirm="sample")
            gate = Mock(root=root, inputs={"notesSha256": r.digest(notes)})
            entries = r.assets([apk])

            for file in (apk, notes):
                before = file.read_bytes()
                def modify():
                    file.write_bytes(b"drift")
                with self.assertRaisesRegex(ValueError, "changed"):
                    r.upload_frozen(self.stable, gate, opts, [apk], entries, modify)
                file.write_bytes(before)
            send.assert_not_called()

            def verify_snapshot(command, check):
                package = Path(command[-1])
                description = Path(command[command.index("--notes-file")+1])
                self.assertNotEqual(package, apk)
                self.assertNotEqual(description, notes)
                apk.write_bytes(b"changed after verification")
                self.assertEqual(package.read_bytes(), b"input")
                self.assertEqual(description.read_bytes(), b"notes")
                self.assertTrue(check)
            send.side_effect = verify_snapshot
            r.upload_frozen(self.stable, gate, opts, [apk], entries, lambda: None)
            send.assert_called_once()
            gate.recheck.assert_called_once_with("sample")

    def test_archive(self):
        with tempfile.TemporaryDirectory() as d:
            path = Path(d)/"kit.tar.gz"
            oid = hashlib.sha1(b"blob 1\0a").hexdigest()
            for name in ["../file", "README.md", "file"]:
                with tarfile.open(path, "w:gz") as archive:
                    item = tarfile.TarInfo(name)
                    item.size = 1
                    archive.addfile(item, io.BytesIO(b"b"))
                with patch.object(r, "run", return_value=f"100644 blob {oid}\tfile"), self.assertRaises(ValueError):
                    r.source(self.beta, path, "HEAD", "bad")


if __name__ == "__main__":
    unittest.main()
