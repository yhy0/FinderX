# Homebrew distribution QA

Existing GitHub repository is the tap: first run
`brew tap yhy0/finderx https://github.com/yhy0/FinderX`, then
`brew install --cask yhy0/finderx/finder-x`. The explicit URL allows
the repository to be named FinderX instead of homebrew-finderx. The fully
qualified Cask works with Homebrew 7's narrower item trust.

- Actual public stable release v0.7.0: GitHub API uploaded DMG name
  Finder-X-v0.7.0-macOS-universal.dmg (16,065,042 bytes), SHA-256
  c3e0db5ccbea43dcc356553458430fd49532283265e81400bdaa9c3c1ec6d5ac.
  API digests agree with independently downloaded SHA256SUMS.txt, including
  the manifest's own GitHub digest. Prior 0.7.0 release QA verified the
  downloaded universal installer. New attempted full download was slow and
  cancelled; no claim of newly completing that download.
- On local Homebrew 7.0.22-76-g445fba2, isolated temporary local git tap
  cloned successfully. `brew info --cask --json=v2` confirmed version,
  actual URL, SHA, macOS >=13 constraint, app artifact and uninstall/zap
  stanzas. `brew install --cask --dry-run --appdir [temporary]` resolved one
  expected cask, did not replace the user's application. Removed both
  temporary taps; item trust/config/cache were isolated from user's trust
  state. No installation/restart/upgrade of running app occurred in brew QA.
- Six new Python tests cover valid update and idempotence; semantic
  ordering and no downgrade or same-version checksum substitution; draft,
  prerelease, incomplete release and mismatched/duplicate assets; invalid
  manifest/digest/URL; public binary immutability and draft repair.
  All 21 Python tests passed. Live sync against v0.7.0 release metadata and
  downloaded manifest correctly returned no changes. Both workflow YAML
  and all embedded Bash run blocks validated syntactically. Swift package
  manifest excludes Casks.
- Reusable homebrew workflow runs after successful release job and may be
  manually dispatched to recover a missed synchronization without rebuilding
  binaries. It fetches latest published release, cross-checks manifest and
  asset digest, changes only Cask version/hash, and commits to fresh default
  branch (not the release tag), retrying branch races without force-push.
  Current GitHub default branch main is reported unprotected; actual
  workflow permissions/rules and first live sync remain to be tested after
  the user authorizes commit/push. Public binary replacement requires a
  new version/tag, not an in-place checksum mutation.
- App Updater only opens the download URL, so no auto_updates stanza.
  Normal uninstall requests app quit, no forced signals; users must finish
  operations and quit before upgrades. Even --zap preserves Finder X
  Application Support (contains actual user clipboard/shelf data).
  No Gatekeeper bypass, quarantine removal or automatic app launch.
  Release workflow's existing notarization requires Developer ID credentials;
  prior public v0.7.0 is ad hoc signed and may require manual system approval.
  Homebrew does not grant notarization automatically.

References:
[Homebrew taps](https://docs.brew.sh/Taps),
[Cask Cookbook](https://docs.brew.sh/Cask-Cookbook),
[Checksum Requirements](https://docs.brew.sh/Checksum-Requirements),
[release v0.7.0](https://github.com/yhy0/FinderX/releases/tag/v0.7.0).
