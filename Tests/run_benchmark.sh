#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"
JOBS="${FINDERX_BENCH_JOBS:-4}"
MODE="${1:---core}"
case "$MODE" in
  --core|--full|--extended|--workflows|--soak) ;;
  -h|--help)
    echo 'Usage: bash Tests/run_benchmark.sh [--core|--full|--extended|--workflows|--soak]'
    echo '  --core      Temporary-file core microbench (default).'
    echo '  --extended  Native opt-in Dock, HUD, status, shelf, clipboard, pets and combined workload.'
    echo '  --full      Core + existing native motion + expanded performance tests (serial, separate processes).'
    echo '  --workflows Scans, search, selection, clipboard, BLE replay and concurrent desktop motion.'
    echo '  --soak      Explicit 30-minute concurrent fixture; no real user files/settings/Space switching.'
    echo 'Optional FINDERX_BENCH_RESULTS_DIR, FINDERX_BENCH_JOBS, FINDERX_BENCH_STRICT, FINDERX_COMPOSITE_SECONDS.'
    exit 0 ;;
  *) echo "Unknown option: $MODE" >&2; exit 1 ;;
esac

RESULTS="${FINDERX_BENCH_RESULTS_DIR:-$(mktemp -d "${TMPDIR:-/tmp}/finderx-perf.XXXXXX")}"
mkdir -p "$RESULTS"
RESULTS="$(cd "$RESULTS" && pwd)"
manifest="$RESULTS/manifest.tsv"
printf 'suite\texit_code\tlog\n' > "$manifest"
failure=0

# Each case runs in a fresh test process so previous fixture caches do not
# contaminate the next module. No user-facing settings or permanent timers.
suite() {
    local name="$1" filter="$2" code=0
    shift 2
    printf '\n=== %s ===\n' "$name"
    env "$@" swift test --jobs "$JOBS" --filter "$filter" 2>&1 | tee "$RESULTS/$name.log" || code=$?
    printf '%s\t%s\t%s\n' "$name" "$code" "$RESULTS/$name.log" >> "$manifest"
    if [[ "$code" != 0 ]]; then failure=1; fi
}

if [[ "$MODE" == --core || "$MODE" == --full ]]; then
    suite core CorePerformanceBenchmarkTests FINDERX_CORE_BENCHMARK=1
fi
if [[ "$MODE" == --full ]]; then
    suite workspace MotionWorkspaceBenchmarkTests FINDERX_MOTION_BENCHMARK=1
    suite browser WorkspaceInteractionBenchmarkTests FINDERX_PRODUCT_BENCHMARK=1
    suite cleanup CleanupMotionBenchmarkTests FINDERX_MOTION_BENCHMARK=1
    suite clipboard-components ClipboardMotionBenchmarkTests FINDERX_MOTION_BENCHMARK=1
    suite status-components StatusMotionBenchmarkTests FINDERX_MOTION_BENCHMARK=1
    suite diff-search-preview DiffSearchMotionBenchmarkTests FINDERX_MOTION_BENCHMARK=1
    suite dock-idle-release SpatialDockMotionBenchmarkTests FINDERX_SPATIAL_DOCK_MEMORY=1 FINDERX_SPATIAL_DOCK_PERF=1
    suite dock-activity 'SpatialDockActivityTests/testLiveDualActivityPerformance' FINDERX_DOCK_ACTIVITY_PERF=1
fi
if [[ "$MODE" == --extended || "$MODE" == --full ]]; then
    suite zodiac-raster ZodiacRendererBenchmarkTests FINDERX_PET_RASTER_BENCHMARK=1
    suite pets PetExpandedPerformanceTests FINDERX_EXTENDED_PERF=1
    suite dock-expanded SpatialDockExpandedPerformanceTests FINDERX_EXTENDED_PERF=1
    suite dock-playback SpatialDockMediaPillTests FINDERX_SPATIAL_DOCK_RAIL_LIVE=1 FINDERX_DOCK_ACTIVITY_PERF=1
    suite dock-desktops SpatialDockDesktopMotionTests FINDERX_SPATIAL_DOCK_RAIL_LIVE=1
    suite status-hud-settings StatusExpandedPerformanceTests FINDERX_EXTENDED_PERF=1
    suite shelf-expanded ShelfExpandedPerformanceTests FINDERX_EXTENDED_PERF=1
    suite clipboard-expanded ClipboardExpandedPerformanceTests FINDERX_EXTENDED_PERF=1
    suite agent-hub-expanded AgentHubExpandedPerformanceTests FINDERX_EXTENDED_PERF=1
    suite large-preview "DiffSearchMotionBenchmarkTests/testLargeSourceAndStructuredPreviewBudget" FINDERX_MOTION_BENCHMARK=1 FINDERX_EXTENDED_PERF=1
fi
if [[ "$MODE" == --workflows || "$MODE" == --extended || "$MODE" == --full ]]; then
    suite workflow-coverage WorkflowCoverageTests FINDERX_EXTENDED_PERF=1
    suite composite 'ProductCompositePerformanceTests/testCompositeDockPetStatusDirectoryAndRecovery' FINDERX_EXTENDED_PERF=1 FINDERX_COMPOSITE_SECONDS="${FINDERX_COMPOSITE_SECONDS:-12}"
    suite concurrent 'ProductCompositePerformanceTests/testConcurrentScansSearchClipboardPresenceAndDesktopMotion' FINDERX_EXTENDED_PERF=1 FINDERX_WORKFLOW_PERF=1 FINDERX_COMPOSITE_SECONDS="${FINDERX_COMPOSITE_SECONDS:-12}"
fi
if [[ "$MODE" == --soak ]]; then
    suite composite-soak 'ProductCompositePerformanceTests/testConcurrentScansSearchClipboardPresenceAndDesktopMotion' FINDERX_EXTENDED_PERF=1 FINDERX_WORKFLOW_PERF=1 FINDERX_COMPOSITE_SECONDS="${FINDERX_COMPOSITE_SECONDS:-1800}"
fi

# Durable, machine-readable execution ledger and exact metric lines. Keep
# skipped tests explicit: exit 0 alone is not proof of executed workload.
python3 - "$RESULTS" "$MODE" <<'PY'
import csv, json, pathlib, re, sys, datetime, platform
folder=pathlib.Path(sys.argv[1]); groups=[]
with (folder/'manifest.tsv').open() as f:
    for entry in csv.DictReader(f,delimiter='\t'):
        log=pathlib.Path(entry['log']).read_text(errors='replace')
        summaries=re.findall(r'Executed (\d+) tests?,(?: with (\d+) tests? skipped and)?(?: with)?\s*(\d+) failures?', log)
        end=summaries[-1] if summaries else None
        row={'suite':entry['suite'],'exit_code':int(entry['exit_code']),'log':pathlib.Path(entry['log']).name,
             'tests':int(end[0]) if end else None,'skipped':int(end[1] or 0) if end else None,
             'failures':int(end[2]) if end else None,
             'metric_lines':[line.strip() for line in log.splitlines() if re.search(r'(?i)(callback/s|callback fps| fps |footprint|ZODIAC_RASTER|EXTENDED_|COMPOSITE|SPATIAL.*PERF|\bP95\b)',line)
                             and not ('warning:' in line or 'error:' in line)]}
        row['status']='failed' if row['exit_code'] or (row['failures'] or 0)>0 else ('unverified' if end is None else ('skipped' if row['tests']==row['skipped'] else 'passed'))
        groups.append(row)
report={'mode':sys.argv[2],'timestamp':datetime.datetime.now(datetime.timezone.utc).isoformat(),'machine':platform.machine(),
        'os':platform.mac_ver()[0],'measurement':'Display callback cadence, not GPU-presented FPS. CPU/footprint are whole test-process measurements.',
        'suites':groups}
(folder/'report.json').write_text(json.dumps(report,indent=2,ensure_ascii=False)+'\n')
for row in groups: print(f"{row['suite']}: {row['status']} ({row['tests']} tests, {row['skipped']} skips, {row['failures']} failures)")
PY
printf '\nReports: %s/report.json\n' "$RESULTS"
exit "$failure"
