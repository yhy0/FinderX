#!/bin/bash
# Run only safe synthetic/offscreen fixtures against the already-built test target.
# Usage: bash docs/qa/run_required_fixtures.sh OUTPUT_DIR [swift test build flags]
set -euo pipefail
out="${1:?Specify a temporary fixture output directory}"
shift
mkdir -p "$out"
export FINDERX_CORE_BENCHMARK=1
export FINDERX_FOLDER_SIZE_BENCHMARK=1
export FINDERX_EXTENDED_PERF=1
export FINDERX_MOTION_BENCHMARK=1
export FINDERX_PET_RASTER_BENCHMARK=1
export FINDERX_DOCK_ACTIVITY_PERF=1
export FINDERX_INDEX_WATCH_TEST=1
export FINDERX_SPACING_AUDIT=1
export FINDERX_WORKSPACE_SPACING_AUDIT=1
export FINDERX_SPACING_CAPTURE_DIR="$out/spacing"
export FINDERX_DESIGN_COMPLIANCE_DIR="$out/design-system"
export FINDERX_SHELF_COLOR_CAPTURE_DIR="$out/shelf"
export FINDERX_FULLSCREEN_FIT_CAPTURE_DIR="$out/fullscreen"
export FINDERX_RESOURCE_RING_CAPTURE_DIR="$out/rings"
# Do not enable machine-sensitive strict frame/cadence thresholds.
unset FINDERX_BENCH_STRICT
filter="$(python3 -B docs/qa/conditional_tests.py fixture-filter)"
swift test "$@" --skip-build --filter "$filter" 2>&1 | tee "$out/native-fixture.log"
python3 -B docs/qa/conditional_tests.py require-fixtures "$out/native-fixture.log"
# Dynamic signed-caller authorization gate; the fixture is unprivileged and
# links no SMC/IOKit hardware operations.
bash Tests/NativeQA/fan-helper-auth.sh 2>&1 | tee "$out/native-helper-auth.log"
