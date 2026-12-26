# Junk cleanup completion crash regression

## Root cause

The cleanup worker finished successfully before the process aborted on the
main thread. The crash stack contained
`NSStackView._setCustomSpacing:afterView:animated:` and an Objective-C
assertion. The optional milestone appreciation sheet called
`setCustomSpacing(14, after: heroNumber)` before adding the number label
to the arranged subviews. AppKit rejects this ordering with
`NSInternalInconsistencyException`: “View … is not (and has to be) in
stack view …”.

The sheet now adds its four arranged subviews first, then configures its
14-point custom spacing. No copy, glass styling, layout metrics, cleanup
behavior, or preference policy changed.

## Verification

- Isolated AppKit reproduction caught the old-order exception and confirmed
  that the corrected order preserves 14-point spacing.
- `JunkCleanupPresentationTests.testMilestoneSupportSheetBuildsAndLaysOutNativeStack`
  constructs and lays out the actual sheet at two cumulative-cleanup amounts,
  verifies the native stack and spacing, and closes the unshown panel.
- `WorkflowCoverageTests.testCacheScanMeasuredSeparatelyFromSpaceAndNeverMutatesEntries`
  tests the scanning workflow against generated temporary fixtures. No real
  user files are cleaned and support preference state is not changed by the test.
- Reviewed the other calls to `setCustomSpacing` in the application; their
  target views are already arranged before spacing is applied.

## Completion feedback

The completion overlay and the cleanup section banner now use the same
short, localized outcome copy: successful cleanup reports just the processed
item count; cancelled, empty, and uncertain results retain the relevant
status. The processed-size estimate remains separate, and command-only
cleanup with unknown bytes shows an em dash rather than a false zero.
Per-result counters, estimated trash/removal bytes, CLI completions,
before/after Home-volume availability and observed (unattributed) delta are
emitted as a single structured `JunkClean` diagnostic record when debug
logging is enabled. The detailed summary is not a banner or tooltip.
A new scan or cleanup clears previous feedback, and other workspace sections
do not inherit the junk-cleanup banner.

Regression tests cover successful, skipped, cancelled, no-change and
shared-model results, command-only unknown size, incomplete measurements, and
the presence of all diagnostic fields outside the UI text.
