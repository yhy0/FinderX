#!/usr/bin/env python3
"""Report skipped XCTest cases and enforce the separate deterministic fixture lane."""
import argparse
import json
from pathlib import Path
import re
import sys
from collections import Counter

REGISTRY = Path(__file__).with_name("conditional_tests.json")
SKIP_REASON = re.compile(r"^.*? -\[FinderXTests\.(\w+) (\w+)\] : Test skipped - (.*)$", re.MULTILINE)
RESULT = re.compile(r"Test Case '-\[FinderXTests\.(\w+) (\w+)\]' (passed|failed|skipped)")

def read_cases():
    groups = json.loads(REGISTRY.read_text())["groups"]
    cases = {}
    for key, group in groups.items():
        for case in group["cases"]:
            name = case["test"]
            if name in cases:
                raise ValueError(f"Duplicate conditional test: {name}")
            cases[name] = (group["tier"], key, case["reason"], case.get("ci_required", False))
    return cases

def read_results(text):
    return {f"{cls}/{test}": outcome for cls, test, outcome in RESULT.findall(text)}

def read_skip_reasons(text):
    return {f"{cls}/{test}": reason.strip() for cls, test, reason in SKIP_REASON.findall(text)}

def unknown_skips(cases, results, reasons, known_runtime):
    errors = []
    for test, outcome in results.items():
        if outcome != "skipped":
            continue
        actual = reasons.get(test, "<missing XCTest reason>")
        if test not in cases:
            errors.append(f"{test}: unclassified skip ({actual})")
        elif actual != cases[test][2] and actual not in known_runtime.get(test.split("/")[0], []):
            errors.append(f"{test}: unclassified reason ({actual})")
    return errors

def fixture_cases(cases):
    return sorted(test for test, (tier, _, _, required) in cases.items() if tier == "ci_fixture" or required)

def report(cases, results, reasons):
    skipped = sorted(test for test, outcome in results.items() if outcome == "skipped")
    tiers = Counter(cases.get(test, ("unclassified", "", "", False))[0] for test in skipped)
    print(f"Executed {len(results)} XCTest cases, {len(skipped)} skipped")
    for tier, count in sorted(tiers.items()):
        print(f"  {tier}: {count}")
    for test in skipped:
        tier, env, reason, required = cases.get(test, ("unclassified", "", "Needs triage", False))
        print(f"  {test}: {tier}; {env}; actual reason: {reasons.get(test, '<missing XCTest reason>')}; registered: {reason}" + ("; required in separate gate" if required or tier == "ci_fixture" else ""))

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=["report", "require-classified", "fixture-filter", "require-fixtures"])
    parser.add_argument("log", nargs="?", type=Path)
    args = parser.parse_args()
    cases = read_cases()
    if args.mode == "fixture-filter":
        print("|".join(f"FinderXTests\\.{test}$" for test in fixture_cases(cases)))
        return 0
    if not args.log:
        parser.error("A test log is required")
    log = args.log.read_text(errors="replace")
    results = read_results(log)
    reasons = read_skip_reasons(log)
    if not results:
        print("No XCTest test outcomes found", file=sys.stderr)
        return 1
    report(cases, results, reasons)
    if args.mode == "require-classified":
        unknown = unknown_skips(cases, results, reasons, json.loads(REGISTRY.read_text())["known_runtime_reasons"])
        if unknown:
            print("Unclassified conditional skips:\n" + "\n".join(unknown), file=sys.stderr)
            return 1
    if args.mode == "require-fixtures":
        missing = [f"{test}: {results.get(test, 'not executed')}" for test in fixture_cases(cases)
                   if results.get(test) != "passed"]
        if missing:
            print("Required fixture cases did not pass:\n" + "\n".join(missing), file=sys.stderr)
            return 1
    return 0

if __name__ == "__main__":
    sys.exit(main())
