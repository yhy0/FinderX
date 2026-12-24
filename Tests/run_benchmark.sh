#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"
JOBS="${FINDERX_BENCH_JOBS:-4}"

# The old handwritten swiftc source list diverged from FinderX's real dependencies.
# Build/test the actual package and run the synthetic core fixture instead.
case "${1:-}" in
  ""|--core)
    FINDERX_CORE_BENCHMARK=1 swift test --jobs "$JOBS" --filter CorePerformanceBenchmarkTests
    ;;
  --full)
    FINDERX_CORE_BENCHMARK=1 FINDERX_MOTION_BENCHMARK=1 FINDERX_PRODUCT_BENCHMARK=1 \
      swift test --jobs "$JOBS" --filter 'CorePerformanceBenchmarkTests|MotionWorkspaceBenchmarkTests|CleanupMotionBenchmarkTests|ClipboardMotionBenchmarkTests|StatusMotionBenchmarkTests|DiffSearchMotionBenchmarkTests|WorkspaceInteractionBenchmarkTests'
    ;;
  -h|--help)
    echo 'Usage: bash Tests/run_benchmark.sh [--core|--full]'
    echo '  --core  Temporary-file core microbench (default).'
    echo '  --full  Also run opt-in visible native AppKit workspace/product fixtures, serially.'
    echo 'Optional: FINDERX_BENCH_STRICT=1 to enforce timing targets; FINDERX_BENCH_APP_BINARY=/path/to/executable to report size.'
    ;;
  *) echo "Unknown option: $1" >&2; exit 1 ;;
esac
