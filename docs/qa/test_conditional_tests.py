import unittest
from conditional_tests import fixture_cases, read_cases, read_results, read_skip_reasons, unknown_skips

class ConditionalTestsTests(unittest.TestCase):
    def test_registered_fixture_cases_are_unique_and_resolvable(self):
        cases = read_cases()
        self.assertEqual(len(cases), len(set(cases)))
        self.assertGreaterEqual(len(fixture_cases(cases)), 14)
        self.assertIn("WorkspaceSpacingAuditTests/testFourWorkspaceLayoutsAtNarrowAndWideWindowWidths",
                      fixture_cases(cases))
        for test, (tier, env, reason, required) in cases.items():
            self.assertIn("/", test)
            self.assertTrue(env.startswith("FINDERX_") or tier == "platform_prerequisite")
            self.assertTrue(reason)
            self.assertIn(tier, {"ci_fixture", "controlled_performance", "machine_integration",
                                 "interactive_windowserver", "design_artifact", "platform_prerequisite"})

    def test_xctest_outcome_parsing_does_not_count_skip_reason_as_pass(self):
        sample = """Test Case '-[FinderXTests.Fixture testA]' passed (0.1 seconds).
Test Case '-[FinderXTests.Fixture testB]' skipped (0.0 seconds).
Test Case '-[FinderXTests.Fixture testC]' failed (0.1 seconds)."""
        self.assertEqual(read_results(sample), {"Fixture/testA": "passed", "Fixture/testB": "skipped",
                                               "Fixture/testC": "failed"})


    def test_unknown_test_or_reason_cannot_silently_pass(self):
        test = "Fixture/testA"
        registered = {test: ("machine_integration", "FINDERX_FIXTURE", "Expected condition", False)}
        results = {test: "skipped"}
        log = "File.swift:42: -[FinderXTests.Fixture testA] : Test skipped - Expected condition"
        reasons = read_skip_reasons(log)
        self.assertEqual(reasons, {test: "Expected condition"})
        self.assertEqual(unknown_skips(registered, results, reasons, {}), [])
        self.assertTrue(unknown_skips({}, results, reasons, {}))
        self.assertTrue(unknown_skips(registered, results, {test: "new reason"}, {}))
        self.assertTrue(unknown_skips(registered, results, {}, {}))
        self.assertEqual(unknown_skips(registered, results, {test: "known platform limit"}, {"Fixture": ["known platform limit"]}), [])
