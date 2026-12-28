import unittest
from design_system_report import summary, MINIMUM, table_summary, TABLE_REQUIRED
from pathlib import Path
from tempfile import TemporaryDirectory
import json

class DesignSystemReportTests(unittest.TestCase):
    def test_merges_observations_without_calling_candidates_passes(self):
        rows = [
            ("matrix-settings-aqua", {"controls": 12, "compactTargets": 3, "crowdedCompactTargets": 1, "weakestContrast": 5.3, "findings": ["crowded"]}),
            ("matrix-settings-dark", {"controls": 12, "cardCount": 2, "weakestContrast": 4.7}),
            ("workspace-layout-4", {"controls": 16, "cardCount": 3, "truncatedWithoutFullTooltip": 1}),
        ]
        result = summary(rows)
        self.assertEqual(result["cases"],3)
        self.assertEqual(result["totals"]["controls"],40)
        self.assertEqual(result["lowestControlledTextContrast"],4.7)
        self.assertEqual(result["lanes"],{"matrix":2,"workspace":1})
        self.assertEqual(len(result["needsReview"]),2)
        self.assertEqual(result["byLane"]["matrix"]["crowdedCompactTargets"],1)

    def test_expected_cross_lane_matrix_counts(self):
        self.assertEqual(sum(MINIMUM.values()),1000)
        self.assertGreater(MINIMUM["workspace"],48)
        self.assertIn("material",MINIMUM)
        self.assertIn("typography",MINIMUM)

    def test_table_gate_distinguishes_geometry_and_populated_evidence(self):
        self.assertEqual(len(TABLE_REQUIRED), 23)
        with TemporaryDirectory() as root:
            directory = Path(root)
            (directory / "tables").mkdir()
            row = dict(ids=["appName", "appSize"], rows=1, blank=0,
                       overflow=0, horizontal=False, inspectedValues=2,
                       truncatedValues=1, missingFullValues=0)
            (directory / "tables" / "fixture.json").write_text(json.dumps([row]))
            report = table_summary(directory)
            self.assertIn("assocCheck,assocPath,assocCat,assocSize", report["missingPopulatedCases"]["AppUninstallerView"])
            self.assertEqual(report["totals"]["populatedTableSamples"], 1)
            self.assertEqual(report["needsReview"], [])
            for flag in (dict(overflow=20), dict(blank=30), dict(missingFullValues=1)):
                bad = {**row, **flag}
                (directory / "tables" / "fixture.json").write_text(json.dumps([bad]))
                self.assertEqual(len(table_summary(directory)["needsReview"]), 1)
            row["horizontal"] = True
            row["overflow"] = 20
            (directory / "tables" / "fixture.json").write_text(json.dumps([row]))
            self.assertEqual(table_summary(directory)["needsReview"], [])
