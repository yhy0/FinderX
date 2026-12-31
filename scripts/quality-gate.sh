#!/bin/bash
# Local equivalent of .github/workflows/quality.yml (Finder X Quality Gate).
set -euo pipefail

ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT"

OUT="${TMPDIR:-/tmp}/finderx-quality-gate"
rm -rf "$OUT"
mkdir -p "$OUT/native-fixtures/modals" "$OUT/native-fixtures/design-system"

echo "==> Finder X Quality Gate"

echo "==> Validate feature registry and its regression tests"
python3 -B -m unittest discover -s docs/qa -p 'test_*.py'
python3 -B docs/qa/validate_registry.py

echo "==> Run default regression suite"
export FINDERX_MODAL_CAPTURE_DIR="$OUT/native-fixtures/modals"
export FINDERX_DESIGN_COMPLIANCE_DIR="$OUT/native-fixtures/design-system"
set -o pipefail
swift test 2>&1 | tee "$OUT/default-regression.log"

echo "==> Check conditional skips are classified"
python3 -B docs/qa/conditional_tests.py require-classified "$OUT/default-regression.log"

echo "==> Run isolated native fixture gate"
bash docs/qa/run_required_fixtures.sh "$OUT/native-fixtures"
python3 -B docs/qa/design_system_report.py "$OUT/native-fixtures/design-system" --complete --json "$OUT/native-fixtures/design-system-summary.json"

echo "==> Quality Gate passed"
