#!/usr/bin/env python3
"""Summarise native AppKit Design System Compliance & Layout Regression.

Counts represent observations across fixture states, not unique widgets or
formal WCAG certification. Native platform exceptions and small-target
clearance candidates remain explicit rather than being called passes.
"""
import argparse
from collections import Counter
import json
from pathlib import Path

FIELDS = (
    "controls", "compactTargets", "crowdedCompactTargets", "unlabeledIconActions",
    "truncatedLabels", "truncatedWithoutFullTooltip", "wrappingHeightCandidates",
    "cardCount", "inconsistentCardRadius", "preferenceRows",
    "preferenceAlignmentCandidates", "sectionRelationships",
    "sectionHierarchyCandidates", "textContrastSamples", "lowContrastSamples",
)
CANDIDATES = (
    "crowdedCompactTargets", "unlabeledIconActions", "truncatedWithoutFullTooltip",
    "wrappingHeightCandidates", "inconsistentCardRadius",
    "preferenceAlignmentCandidates", "sectionHierarchyCandidates", "lowContrastSamples",
)
# Required complete lanes are the exact synthetic fixtures, not real hardware.
MINIMUM = {
    "matrix": 336, "workspace": 96, "modal": 252, "panel": 88,
    "remaining": 68, "world": 12, "confirm": 12, "transfer": 48,
    "breadcrumb": 12, "material": 60, "typography": 16,
}

def load(directory):
    return [(file.stem, json.loads(file.read_text())) for file in sorted(directory.glob("*.json"))]

def summary(rows):
    totals = Counter()
    lanes = Counter()
    by_lane = {}
    details = {}
    contrasts = []
    for name, row in rows:
        lane = name.split("-", 1)[0]
        lanes[lane] += 1
        counts = by_lane.setdefault(lane, Counter())
        for key in FIELDS:
            value = row.get(key, 0)
            totals[key] += value
            counts[key] += value
        if row.get("weakestContrast") is not None:
            contrasts.append(row["weakestContrast"])
        flagged = {k: row.get(k, 0) for k in CANDIDATES if row.get(k, 0)}
        if flagged:
            details[name] = {"counts": flagged, "findings": row.get("findings", [])}
    return {"cases": len(rows), "lanes": dict(lanes), "totals": dict(totals),
            "lowestControlledTextContrast": min(contrasts) if contrasts else None,
            "byLane": {k: dict(v) for k, v in by_lane.items()}, "needsReview": details}

# Signature contracts map to the real production table constructors.
# Same signature in different views (name,size) is checked by context.
TABLE_REQUIRED = {
    "AgentHubView": ["agent,title,meta"],
    "AppUninstallerView": ["appName,appSize", "assocCheck,assocPath,assocCat,assocSize"],
    "ArchivePasswordBookWindowController": ["index,password"],
    "ArchivePreviewPanel": ["name,size,date"],
    "BatchRenameSheet": ["before,after,issue"],
    "ConnectServerWindowController": ["ServerURLCol"],
    "DesktopBoxWidgetPanel": ["name,size"],
    "SystemMonitorWidgetPanel": ["procName,procVal"],
    "DeveloperIndexGuardWindowController": ["kind,path,indexCount"],
    "DeveloperLoadSummaryView": ["group,count,cpu,rss"],
    "DirectoryDiffTabViewController": ["diffLeftSide,diffCenterStatus,diffRightSide"],
    "FileDiffWindowController": ["gitOldLine,gitNewLine,gitMarker,gitCode", "leftLine,leftText,rightLine,rightText"],
    "FileLockInspectorPanel": ["lockProc,lockPID,lockHandle,lockAction"],
    "FilePaneViewController": ["name,dateModified,size,kind"],
    "FileShelfPanel": ["shelfItem"],
    "JunkCleanupView": ["catCheck,catName,catSize", "itemCheck,itemName,itemSafety,itemSize"],
    "OrphanLeftoversView": ["orphanCheck,orphanName,orphanGroup,orphanAge,orphanSize"],
    "SettingsNavigationController": ["content"],
    "SidebarViewController": ["SidebarCol"],
    "SpaceCleanupTabViewController": ["name,size", "name,meta,size", "check,name,meta,size"],
    "StartupItemsView": ["check,name,scope,status,toggle", "check,name,scope,trigger,status,toggle", "check,name,scope,trigger,target,status,toggle"],
    "SystemMaintenanceSheet": ["maintRow"],
    "SystemStatusDashboardView": ["pName,pMem,pCPU,pPID", "ptPort,ptProc,ptAddr,ptUser,ptPID"],
}

def table_summary(directory):
    totals = Counter()
    signatures = Counter()
    populated = Counter()
    flagged = []
    observed_sources = set()
    source_signatures = {}
    for file in sorted((directory / "tables").glob("*.json")):
        for row in json.loads(file.read_text()):
            key = ",".join(row["ids"])
            totals["tableSamples"] += 1
            signatures[key] += 1
            if row["rows"] > 0:
                populated[key] += 1
                totals["populatedTableSamples"] += 1
            totals["inspectedValues"] += row.get("inspectedValues", 0)
            totals["truncatedValues"] += row.get("truncatedValues", 0)
            totals["missingFullValues"] += row.get("missingFullValues", 0)
            if row["horizontal"] and row["overflow"] > 2:
                totals["intentionalHorizontalOverflow"] += 1
            if row["blank"] > 12 or (not row["horizontal"] and row["overflow"] > 2) or row.get("missingFullValues",0):
                flagged.append({"context": file.stem, "columns": key, "blank": row["blank"], "overflow": row["overflow"], "horizontal": row["horizontal"], "missing": row.get("missingFullValues",0)})
            if row["rows"] > 0:
                for source, required in TABLE_REQUIRED.items():
                    if key not in required:
                        continue
                    if key == "name,size":
                        if source == "DesktopBoxWidgetPanel" and not file.stem.startswith("loaded-box-"):
                            continue
                        if source == "SpaceCleanupTabViewController" and not file.stem.startswith("loaded-space-"):
                            continue
                    source_signatures.setdefault(source, set()).add(key)
    missing = {source: sorted(set(required) - source_signatures.get(source, set()))
               for source, required in TABLE_REQUIRED.items()
               if set(required) - source_signatures.get(source, set())}
    return {"totals": dict(totals), "signatures": dict(signatures), "populated": dict(populated),
            "requiredSources": len(TABLE_REQUIRED), "coveredSources": len(TABLE_REQUIRED)-len(missing),
            "missingPopulatedCases": missing, "needsReview": flagged}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--complete", action="store_true", help="Require reports from all default and required isolated lanes")
    parser.add_argument("--json", type=Path, help="Write aggregate evidence outside input directory")
    args = parser.parse_args()
    report = summary(load(args.directory))
    report["tables"] = table_summary(args.directory)
    if not report["cases"]:
        parser.error("No design audit evidence")
    for key, value in report["totals"].items():
        print(f"{key}: {value}")
    print(f"Cases: {report['cases']}; lanes: {report['lanes']}")
    print(f"Lowest controlled text contrast: {report['lowestControlledTextContrast']}")
    print(f"Cases with candidates needing review: {len(report['needsReview'])}")
    tables=report["tables"]
    print(f"Table sources: {tables['coveredSources']}/{tables['requiredSources']}; samples: {tables['totals']}; flagged={len(tables['needsReview'])}")
    if args.json:
        args.json.write_text(json.dumps(report, ensure_ascii=False, indent=2)+"\n")
    if args.complete:
        missing = {k: (report["lanes"].get(k, 0), n) for k,n in MINIMUM.items() if report["lanes"].get(k, 0)<n}
        if missing:
            print(f"Missing required design evidence: {missing}")
            return 1
        if tables["missingPopulatedCases"] or tables["needsReview"]:
            print(f"Missing populated table evidence: {tables['missingPopulatedCases']}; flagged geometry/value failures: {len(tables['needsReview'])}")
            return 1
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
