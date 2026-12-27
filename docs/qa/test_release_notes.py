import hashlib
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / ".github/scripts"))
from release_notes import expected_assets, generate, previous_binary_release, render_notes


def published(tag, *, draft=False, prerelease=False, missing=None):
    return {"tag_name": tag, "draft": draft, "prerelease": prerelease,
            "assets": [{"name": name, "state": "uploaded", "size": 200}
                       for name in sorted(expected_assets(tag)) if name != missing]}


class ReleaseNotesTests(unittest.TestCase):
    def test_skips_failed_unreleased_and_partial_tags(self):
        releases = [published("v0.6.8"), published("v0.6.9"),
                    published("v0.7.0", missing="FinderX-update.json")]
        self.assertEqual(previous_binary_release("v0.7.1", releases), "v0.6.9")
        self.assertEqual(previous_binary_release("v0.7.1", releases[:2]), "v0.6.9")

    def test_ignores_drafts_prereleases_future_and_current(self):
        releases = [published("v0.7.0", draft=True), published("v0.7.0", prerelease=True),
                    published("v0.7.1"), published("v0.8.0"), published("v0.6.9")]
        self.assertEqual(previous_binary_release("v0.7.1", releases), "v0.6.9")

    def test_semantic_order_and_no_previous(self):
        self.assertEqual(previous_binary_release("v0.10.0", [published("v0.9.9"), published("v0.9.10")]), "v0.9.10")
        self.assertIsNone(previous_binary_release("v0.1.0", []))
        with self.assertRaises(ValueError):
            previous_binary_release("next", [])

    def test_literal_cli_newline_keeps_release_bullets_separate(self):
        raw = "abc123\x1fPolish UI\x1f" + r"- Keep vinyl\n- Improve sidebar" + "\x1e"
        notes = render_notes("v0.7.0", "owner/repo", "v0.6.9", raw)
        self.assertIn("  - Keep vinyl\n  - Improve sidebar\n", notes)
        self.assertNotIn(r"\n- ", notes)

    def test_same_notes_and_verified_range_used_in_manifest(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            notes_path = root / "notes.md"
            for ext in ("dmg", "zip"):
                (root / f"Finder-X-v0.7.1-macOS-universal.{ext}").write_bytes(ext.encode())
            with patch("release_notes.fetch_releases", return_value=[published("v0.6.9")]), \
                    patch("release_notes.subprocess.run") as verify, \
                    patch("release_notes.git", return_value="abc123\x1fFix Dock\x1f- Preserve windows\x1e") as git:
                generate("v0.7.1", "owner/repo", notes_path, root)
            verify.assert_called_once_with(["git", "merge-base", "--is-ancestor", "v0.6.9", "v0.7.1"], check=True)
            self.assertEqual(git.call_args.args[-1], "v0.6.9..v0.7.1")
            manifest = json.loads((root / "FinderX-update.json").read_text())
            self.assertEqual(notes_path.read_text(), manifest["body"])
            self.assertIn("v0.6.9...v0.7.1", manifest["body"])
            self.assertIn("Fix Dock", manifest["body"])
            for asset in manifest["assets"]:
                digest = hashlib.sha256((root / asset["name"]).read_bytes()).hexdigest()
                self.assertEqual(asset["digest"], "sha256:" + digest)

    def test_lookup_failure_or_divergent_baseline_cannot_publish_notes(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            notes = root / "notes.md"
            with patch("release_notes.fetch_releases", side_effect=subprocess.CalledProcessError(1, "gh")):
                with self.assertRaises(subprocess.CalledProcessError):
                    generate("v0.7.1", "owner/repo", notes, root)
            with patch("release_notes.fetch_releases", return_value=[published("v0.6.9")]), \
                    patch("release_notes.subprocess.run", side_effect=subprocess.CalledProcessError(1, "git")):
                with self.assertRaises(subprocess.CalledProcessError):
                    generate("v0.7.1", "owner/repo", notes, root)
            self.assertFalse(notes.exists())
            self.assertFalse((root / "FinderX-update.json").exists())

    def test_missing_install_asset_is_not_silently_published(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            notes = root / "notes.md"
            with patch("release_notes.fetch_releases", return_value=[]), patch("release_notes.git", return_value=""):
                with self.assertRaises(FileNotFoundError):
                    generate("v0.7.1", "owner/repo", notes, root)
            self.assertFalse(notes.exists())
            self.assertFalse((root / "FinderX-update.json").exists())


if __name__ == "__main__":
    unittest.main()
