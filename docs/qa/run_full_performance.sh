#!/bin/bash
# All registered feature-boundary performance groups. Uses isolated temporary
# data, nonactivating AppKit fixtures and no actual user file/window mutation.
# Optional read-only system integration: FINDERX_QA_READONLY=1.
# Existing-machine aggregate Dock replay: FINDERX_DOCK_REAL_DATA_QA=1.
# Usage: bash docs/qa/run_full_performance.sh /tmp/finderx-qa-<date>
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
out="${1:?Specify an output directory for test logs}"
mkdir -p "$out" || exit 1
out="$(cd "$out" && pwd)" || exit 1
failed=0
run() {
    local group="$1"; shift
    echo "== $group =="
    if "$@" 2>&1 | tee "$out/$group.log"; then
        echo "$group pass" >> "$out/summary.txt"
    else
        echo "$group failed (see log)" >> "$out/summary.txt"
        failed=1
    fi
}
: > "$out/summary.txt"
unset FINDERX_BENCH_STRICT
# Build exactly once. Subsequent suites run serially, not at the same time.
run default swift test
# Never run stale binaries if compilation did not complete. A failed XCTest
# after a successful build still allows the remaining independent groups.
if ! grep -q "Build complete!" "$out/default.log"; then
    echo "Build not verified; stop before --skip-build." >&2
    exit 1
fi
run files env FINDERX_CORE_BENCHMARK=1 FINDERX_FOLDER_SIZE_BENCHMARK=1 FINDERX_PRODUCT_BENCHMARK=1 FINDERX_MOTION_BENCHMARK=1 FINDERX_EXTENDED_PERF=1 swift test --skip-build --filter 'CorePerformanceBenchmarkTests|FolderSizeCalculatorTests/testFolderSizeCachePerformance|WorkspaceInteractionBenchmarkTests|MotionWorkspaceBenchmarkTests|DiffSearchMotionBenchmarkTests|CleanupMotionBenchmarkTests'
run dock env FINDERX_EXTENDED_PERF=1 FINDERX_SPATIAL_DOCK_RAIL_LIVE=1 FINDERX_DOCK_ACTIVITY_PERF=1 FINDERX_SPATIAL_DOCK_PERF=1 FINDERX_SPATIAL_DOCK_MEMORY=1 swift test --skip-build --filter 'SpatialDockExpandedPerformanceTests|SpatialDockDesktopMotionTests|SpatialDockFullscreenFitTests/testDenseEdgeDisplayLinkLifecycleAndReverse|SpatialDockFullscreenFitTests/testNativeDenseEdgeHoverCadence|SpatialDockActivityTests/testLiveDualActivityPerformance|SpatialDockMediaPillTests/testPlaybackUpdatesAndViewRelease|SpatialDockMotionBenchmarkTests'
if [ "${FINDERX_DOCK_REAL_DATA_QA:-0}" = 1 ] || [ "${FINDERX_QA_READONLY:-0}" = 1 ]; then
    run dock_real_data env FINDERX_DOCK_REAL_DATA_QA=1 swift test --skip-build --filter SpatialDockRealDataPerformanceTests/testRealDataCombinedRailSweep
fi
run widget_and_tools env FINDERX_EXTENDED_PERF=1 FINDERX_MOTION_BENCHMARK=1 FINDERX_PET_RASTER_BENCHMARK=1 swift test --skip-build --filter 'AgentHubExpandedPerformanceTests|ClipboardExpandedPerformanceTests|ClipboardMotionBenchmarkTests|ShelfExpandedPerformanceTests|StatusExpandedPerformanceTests|StatusMotionBenchmarkTests|PetExpandedPerformanceTests|ZodiacRendererBenchmarkTests|WorkflowCoverageTests/testLiveClipboardLatestSearchWinsAndKeyboardRevealsTheSelectedCard|SpatialDockTransferShelfProviderTests/testSharedShelfDisplayClockRespectsVisibleDemandAndPause'
run boundaries env FINDERX_COVERAGE_PERF=1 swift test --skip-build --filter 'FeaturePerformanceBoundaryTests|AgentUsageAndFeedbackTests/testCodexLargeSessionUsesWindowBoundaryAndExcludesCopiedFork'
run composite env FINDERX_EXTENDED_PERF=1 FINDERX_WORKFLOW_PERF=1 FINDERX_COMPOSITE_SECONDS=30 FINDERX_COMPOSITE_ACTIVITY_ONLY=1 swift test --skip-build --filter ProductCompositePerformanceTests
if [ "${FINDERX_QA_READONLY:-0}" = 1 ]; then
    run readonly env FINDERX_SPACE_STAGE_PERF=1 FINDERX_METADATA_STAGE_PERF=1 FINDERX_SPATIAL_DOCK_SCOPE_LIVE=1 FINDERX_QQ_MUSIC_READONLY=1 FINDERX_QQ_MUSIC_METADATA_READONLY=1 FINDERX_INDEX_QUERY_TEST=1 FINDERX_DOCK_RESOURCE_SUBSCRIPTION_LIVE=1 swift test --skip-build --filter 'SpatialDockScopeTests/testReadOnlyTransitionStageLatency|SpatialDockScopeTests/testLiveTransitionReadBypassesOccupiedInteractionQueue|SpatialDockMetadataProjectionTests/testLiveReadOnlyMetadataReferenceParityAndStages|SpatialQQMusicTests/testLiveQQReadOnlyCoreAudioListener|SpatialQQMusicTests/testLiveQQReadOnlyPlaybackMenuAndStrip|SpatialQQMusicTests/testLiveQQReadOnlyMetadataRecovery|DeveloperIndexGuardTests/testLiveQueryAndInventoryPositiveControl|SpatialDockSystemActivityTests/testLivePressureResourceSubscriptionOnlyCollectsUsageOnDemand'
fi
run required bash docs/qa/run_required_fixtures.sh "$out/required"
run python python3 -B -m unittest discover -s docs/qa -p 'test_*.py'
run registry python3 -B docs/qa/validate_registry.py --base-ref v0.7.0
cat "$out/summary.txt"
echo 'Per-case skips and metrics are in the logs; a process exit code is not a full signed-app acceptance result.'
exit "$failed"
