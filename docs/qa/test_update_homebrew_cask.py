import copy
import hashlib
import re
import tempfile
import unittest
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / ".github/scripts"))
from update_homebrew_cask import (
    REPO, published_dmg, update_text, guard_existing_binaries,
)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def release(tag, *, dmg=b"installer", zip_bytes=b"archive", draft=False, prerelease=False):
    files = {
        f"Finder-X-{tag}-macOS-universal.dmg": dmg,
        f"Finder-X-{tag}-macOS-universal.zip": zip_bytes,
        "FinderX-update.json": b"{}",
    }
    sums = "".join(f"{sha(body)}  {name}\n" for name, body in files.items()
                   if name.endswith((".dmg", ".zip"))).encode()
    files["SHA256SUMS.txt"] = sums
    return {
        "tag_name": tag, "draft": draft, "prerelease": prerelease,
        "assets": [
            {"name": name, "digest": "sha256:" + sha(body), "size": len(body),
             "state": "uploaded",
             "browser_download_url": f"https://github.com/{REPO}/releases/download/{tag}/{name}"}
            for name, body in files.items()
        ]
    }, sums, files


class HomebrewCaskTests(unittest.TestCase):
    def setUp(self):
        # The release workflow advances the real Cask after publishing. Use
        # its current stanzas but a stable, synthetic pre-release baseline;
        # otherwise every successful release invalidates these fixtures.
        source = (Path(__file__).resolve().parents[2] / "Casks/finder-x.rb").read_text()
        self.cask, versions = re.subn(r'(?m)^  version "[0-9]+\.[0-9]+\.[0-9]+"$',
                                     '  version "0.7.0"', source)
        self.cask, hashes = re.subn(r'(?m)^  sha256 "[0-9a-f]{64}"$',
                                   f'  sha256 "{sha(b"old fixture installer")}"', self.cask)
        self.assertEqual((versions, hashes), (1, 1), "Live Cask must pin one version and real checksum")

    def test_update_preserves_all_other_stanzas_and_verified_digest(self):
        pub, sums, files = release("v0.7.1")
        new, digest = published_dmg(pub, sums)
        self.assertEqual(new, "0.7.1")
        self.assertEqual(digest, sha(files["Finder-X-v0.7.1-macOS-universal.dmg"]))
        changed = update_text(self.cask, pub, sums)
        self.assertIn('version "0.7.1"', changed)
        self.assertIn(f'sha256 "{digest}"', changed)
        self.assertIn('depends_on macos: :ventura', changed)
        self.assertIn('app "Finder X.app"', changed)
        self.assertIn('uninstall quit: "com.local.FinderX"', changed)
        self.assertNotIn('sha256 :no_check', changed)
        self.assertNotIn('"~/Library/Application Support/FinderX"', changed)
        self.assertEqual(update_text(changed,pub,sums),changed)

    def test_version_monotonicity_and_same_version_digest_mutation_rejected(self):
        pub, sums, _ = release("v0.6.9")
        self.assertEqual(update_text(self.cask,pub,sums),self.cask)
        pub, sums, _ = release("v0.7.0")
        with self.assertRaisesRegex(ValueError, "publish a new version"):
            update_text(self.cask,pub,sums)
        pub, sums, _ = release("v0.10.0")
        self.assertIn('version "0.10.0"',update_text(self.cask,pub,sums))

    def test_missing_draft_prerelease_and_non_semver_ignored_or_fail_closed(self):
        for options in ({"draft":True},{"prerelease":True}):
            pub,sums,_=release("v0.7.1",**options)
            with self.assertRaises(ValueError): published_dmg(pub,sums)
        pub,sums,_=release("nightly")
        with self.assertRaises(ValueError): published_dmg(pub,sums)
        pub,sums,_=release("v0.7.1")
        pub["assets"] = [a for a in pub["assets"] if a["name"]!="FinderX-update.json"]
        with self.assertRaisesRegex(ValueError,"incomplete"): published_dmg(pub,sums)

    def test_mismatch_bad_manifest_or_noncanonical_url_cannot_update(self):
        pub,sums,_=release("v0.7.1")
        with self.assertRaisesRegex(ValueError,"manifest"): published_dmg(pub,sums+b"bad")
        no_digest=copy.deepcopy(pub)
        no_digest["assets"][0]["digest"]=None
        with self.assertRaises(ValueError): published_dmg(no_digest,sums)
        wrong=copy.deepcopy(pub)
        wrong["assets"][0]["digest"]="sha256:"+"ab"*32
        with self.assertRaisesRegex(ValueError,"disagrees"): published_dmg(wrong,sums)
        wrong_url=copy.deepcopy(pub)
        wrong_url["assets"][0]["browser_download_url"]="https://example.invalid/dmg"
        with self.assertRaisesRegex(ValueError,"Unexpected public asset URL"): published_dmg(wrong_url,sums)
        wrong_state=copy.deepcopy(pub)
        wrong_state["assets"][0]["state"]="starter"
        with self.assertRaises(ValueError): published_dmg(wrong_state,sums)

    def test_duplicate_checksums_or_assets_are_rejected(self):
        pub,sums,_=release("v0.7.1")
        duplicate=sums+sums.splitlines()[0]+b"\n"
        next(a for a in pub["assets"] if a["name"]=="SHA256SUMS.txt").update(size=len(duplicate),digest="sha256:"+sha(duplicate))
        with self.assertRaisesRegex(ValueError,"Duplicate checksum"): published_dmg(pub,duplicate)
        pub,sums,_=release("v0.7.1")
        pub["assets"].append(pub["assets"][0])
        with self.assertRaisesRegex(ValueError,"Duplicate release asset"): published_dmg(pub,sums)

    def test_guard_public_binary_never_clobbers_new_bytes_but_drafts_can_repair(self):
        pub,sums,files=release("v0.7.1")
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            for name,data in files.items():
                (root/name).write_bytes(data)
            guard_existing_binaries(pub,root,"v0.7.1")
            (root/"Finder-X-v0.7.1-macOS-universal.dmg").write_bytes(b"repackaged")
            with self.assertRaisesRegex(ValueError,"cannot be replaced"):
                guard_existing_binaries(pub,root,"v0.7.1")
            pub["draft"]=True
            guard_existing_binaries(pub,root,"v0.7.1")
            with self.assertRaisesRegex(ValueError,"mismatch"):
                guard_existing_binaries(pub,root,"v0.7.2")


if __name__ == "__main__":
    unittest.main()
