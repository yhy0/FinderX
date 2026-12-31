import AppKit
import XCTest
@testable import FinderX

#if DEBUG
/// Native layout audit. WCAG 2.2 web thresholds are used as a documented
/// desktop heuristic (24pt pointer target/clearance, 4.5:1 text), NOT a formal
/// claim of web conformance. Compact platform controls and intentional
/// file-name truncation are surfaced for review rather than blindly rejected.
@MainActor
enum DesignSystemComplianceAudit {
    struct Result: Codable {
        var controls = 0
        var compactTargets = 0
        var crowdedCompactTargets = 0
        var unlabeledIconActions = 0
        var truncatedLabels = 0
        var truncatedWithoutFullTooltip = 0
        var wrappingHeightCandidates = 0
        var cardCount = 0
        var inconsistentCardRadius = 0
        var preferenceRows = 0
        var preferenceAlignmentCandidates = 0
        var preferenceActionGaps: [Int] = []
        var sectionRelationships = 0
        var sectionHierarchyCandidates = 0
        var sectionInternalGaps: [Int] = []
        var sectionExternalGaps: [Int] = []
        var textContrastSamples = 0
        var lowContrastSamples = 0
        var weakestContrast: Double?
        var findings: [String] = []
    }
    static func record(_ root: NSView, context: String) {
        guard let path=ProcessInfo.processInfo.environment["FINDERX_DESIGN_COMPLIANCE_DIR"] else {return}
        let report=inspect(root,context:context,assertContracts:true)
        TableLayoutAudit.record(root, context: context)
        do {
            let folder=URL(fileURLWithPath:path,isDirectory:true)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            var name=context.replacingOccurrences(of:"[^a-zA-Z0-9_.-]+",with:"-",options:.regularExpression)
            if name.count>150 { name=String(name.prefix(150)) }
            let encoder=JSONEncoder()
            encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
            try encoder.encode(report).write(to:folder.appendingPathComponent(name+".json"),options:.atomic)
        } catch { XCTFail("Design audit artifact: \(error.localizedDescription)") }
    }

    private struct Target {
        let control: NSControl
        let rect: CGRect
        var compact: Bool { rect.width < 24 - 0.5 || rect.height < 24 - 0.5 }
    }

    private static func visible(_ v: NSView) -> [NSView] {
        guard !v.isHiddenOrHasHiddenAncestor, v.bounds.width > 0, v.bounds.height > 0 else { return [] }
        if v is NSScrollView { return [v] }
        return [v] + v.subviews.flatMap(visible)
    }
    private static func actionable(_ c: NSControl) -> Bool {
        guard c.isEnabled else { return false }
        if let f = c as? NSTextField { return f.isEditable }
        return c is NSButton || c is NSSwitch || c is NSSegmentedControl || c is NSSlider
            || c is NSStepper || c is NSComboBox || c is NSDatePicker
    }
    private static func sanitized(_ c: NSControl) -> String {
        let name = String(describing: type(of: c))
        if let b = c as? NSButton {
            // Button titles are mostly product affordances; never print
            // a full file path, URL, account or unusually long user string.
            let title = b.title
            if !title.isEmpty, title.count <= 36,
               !title.contains("/"), !title.contains("@"), !title.contains(":") {
                return name + "(" + title + ")"
            }
        }
        return name
    }
    private static func describe(_ f: NSTextField) -> String {
        let title = f.stringValue
        if title.count <= 36, !title.contains("/"), !title.contains("@"), !title.contains(":") {
            return title
        }
        return "long text"
    }
    private static func gapY(_ a: CGRect, _ b: CGRect) -> CGFloat {
        max(b.minY-a.maxY, a.minY-b.maxY)
    }
    private static func isHeader(_ v: NSView) -> Bool {
        if v is SettingsSectionLabel { return true }
        guard let stack=v as? NSStackView,stack.orientation == .horizontal else { return false }
        return stack.arrangedSubviews.contains { $0 is SettingsSectionLabel }
    }

    private static func ratio(_ foreground: NSColor, surface: NSColor) -> Double? {
        guard let a=foreground.usingColorSpace(.sRGB), let b=surface.usingColorSpace(.sRGB) else { return nil }
        func linear(_ c: CGFloat) -> CGFloat { c <= 0.04045 ? c/12.92 : pow((c+0.055)/1.055,2.4) }
        func luminance(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CGFloat {
            0.2126*linear(x)+0.7152*linear(y)+0.0722*linear(z)
        }
        let alpha=a.alphaComponent
        let x=luminance(a.redComponent*alpha+b.redComponent*(1-alpha),
                        a.greenComponent*alpha+b.greenComponent*(1-alpha),
                        a.blueComponent*alpha+b.blueComponent*(1-alpha))
        let y=luminance(b.redComponent,b.greenComponent,b.blueComponent)
        return Double((max(x,y)+0.05)/(min(x,y)+0.05))
    }

    static func inspect(_ root: NSView, context: String, assertContracts: Bool = false) -> Result {
        var result=Result()
        func append(_ finding: String) {
            // Bounded output; aggregate counts are never truncated.
            if result.findings.count < 60 { result.findings.append(finding) }
        }
        func examine(_ scope: NSView) {
            let views=visible(scope)
            let targets=views.compactMap { v -> Target? in
                guard let c=v as? NSControl, actionable(c) else { return nil }
                // The breadcrumb's broad background is an equivalent path
                // entry shortcut (Cmd-L) and only receives uncovered clicks.
                // It is not an overlapping disclosure/navigation target.
                if c.accessibilityIdentifier() == "breadcrumb.editPath" { return nil }
                let rect=c.convert(c.bounds,to:scope)
                guard rect.width>0,rect.height>0 else { return nil }
                return Target(control:c,rect:rect)
            }
            result.controls+=targets.count
            for target in targets {
                let c=target.control
                if let button=c as? NSButton, button.imagePosition == .imageOnly {
                    let label=(button.accessibilityLabel() ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
                    if label.isEmpty || label.lowercased()=="button" || label=="按钮" {
                        result.unlabeledIconActions+=1
                        append("icon label missing: \(sanitized(c))")
                    }
                }
                guard target.compact else { continue }
                result.compactTargets+=1
                let mid=CGPoint(x:target.rect.midX,y:target.rect.midY)
                for other in targets where other.control !== c {
                    // A native compound control can contain a child control.
                    // Do not treat the same composite as competing actions.
                    if c.isDescendant(of:other.control) || other.control.isDescendant(of:c) { continue }
                    let distance: CGFloat
                    let required: CGFloat
                    if other.compact {
                        distance=hypot(mid.x-other.rect.midX,mid.y-other.rect.midY)
                        required=24
                    } else {
                        let dx=max(other.rect.minX-mid.x,0,mid.x-other.rect.maxX)
                        let dy=max(other.rect.minY-mid.y,0,mid.y-other.rect.maxY)
                        distance=hypot(dx,dy)
                        required=12
                    }
                    if distance+0.5 < required {
                        result.crowdedCompactTargets+=1
                        append("compact clearance \(sanitized(c)) \(Int(target.rect.width))×\(Int(target.rect.height)) near \(sanitized(other.control))")
                        break
                    }
                }
            }
            for view in views {
                if let card=view as? SpaceRoundedCardView, let radius=card.layer?.cornerRadius {
                    result.cardCount+=1
                    let isExplicitConcentric = card.explicitGeometry.map { abs(radius - $0.outerRadius) <= 0.5 } ?? false
                    if !isExplicitConcentric && abs(radius-LiquidGlassTokens.Radius.small)>0.5 && abs(radius-LiquidGlassTokens.Radius.card)>0.5 {
                        result.inconsistentCardRadius+=1
                        append("card radius \(radius)")
                    }
                }
                if let field=view as? NSTextField, !field.isEditable, !field.stringValue.isEmpty,
                   let cell=field.cell {
                    if !cell.wraps,field.intrinsicContentSize.width>field.bounds.width+8 {
                        result.truncatedLabels+=1
                        var node:NSView?=field
                        var complete=false
                        while let item=node, item === field || item is NSControl || item is NSStackView {
                            let tip=item.toolTip ?? ""
                            if tip.contains(field.stringValue) { complete=true; break }
                            node=item.superview
                        }
                        if !complete {
                            result.truncatedWithoutFullTooltip+=1
                            append("truncated without full tooltip: \(describe(field))")
                        }
                    } else if cell.wraps,field.maximumNumberOfLines==0 {
                        let needed=cell.cellSize(forBounds:NSRect(x:0,y:0,width:field.bounds.width,height:4000)).height
                        if needed>field.bounds.height+6 {
                            result.wrappingHeightCandidates+=1
                            append("wrap height \(Int(field.bounds.height))/\(Int(needed)): \(describe(field))")
                        }
                    }
                }
                if let field=view as? NSTextField, field.stringValue.hasPrefix("--- a/") || field.stringValue.hasPrefix("+++ b/") {
                    let dark=field.isDarkAppearance
                    let surface=NSColor(srgbRed:dark ? 0.25:0.91,green:dark ? 0.25:0.91,blue:dark ? 0.25:0.91,alpha:1)
                    field.effectiveAppearance.performAsCurrentDrawingAppearance {
                        if let ink=field.textColor, let contrast=ratio(ink,surface:surface) {
                            result.textContrastSamples+=1
                            result.weakestContrast=min(result.weakestContrast ?? contrast,contrast)
                            if contrast<4.49 { result.lowContrastSamples+=1; append("file diff path contrast \(String(format:"%.2f",contrast))") }
                        }
                    }
                }
                if let row=view as? SettingsPreferenceRow {
                    let elements=row.arrangedSubviews.filter{ !$0.isHiddenOrHasHiddenAncestor && !$0.bounds.isEmpty }
                    if elements.count==2 {
                        result.preferenceRows+=1
                        let a=elements[0].convert(elements[0].bounds,to:row)
                        let b=elements[1].convert(elements[1].bounds,to:row)
                        let gap=b.minX-a.maxX
                        result.preferenceActionGaps.append(Int(gap.rounded()))
                        if gap < 7 || abs(a.midY-b.midY)>4 {
                            result.preferenceAlignmentCandidates+=1
                            append("preference row gap/alignment \(Int(gap)) / \(Int(abs(a.midY-b.midY)))")
                        }
                    }
                    // Controlled, documented neutral backgrounds. Real glass
                    // wallpaper and focus states require WindowServer evidence.
                    let dark=row.isDarkAppearance
                    let surface=NSColor(srgbRed:dark ? 0.25:0.91,green:dark ? 0.25:0.91,blue:dark ? 0.25:0.91,alpha:1)
                    row.effectiveAppearance.performAsCurrentDrawingAppearance {
                        guard let textGroup=elements.first else { return }
                        for field in visible(textGroup).compactMap({$0 as? NSTextField})
                            where !field.isEditable && !field.stringValue.isEmpty {
                            guard let ink=field.textColor, let contrast=ratio(ink,surface:surface) else {continue}
                            result.textContrastSamples+=1
                            result.weakestContrast=min(result.weakestContrast ?? contrast,contrast)
                            if contrast<4.49 {result.lowContrastSamples+=1;append("controlled text contrast \(String(format:"%.2f",contrast))")}
                        }
                    }
                }
                if let stack=view as? NSStackView, stack.orientation == .vertical {
                    let elements=stack.arrangedSubviews.filter{!$0.isHiddenOrHasHiddenAncestor && !$0.bounds.isEmpty}
                    for i in elements.indices where isHeader(elements[i]) && i+1<elements.count {
                        let header=elements[i].convert(elements[i].bounds,to:stack)
                        let sibling=elements[i+1].convert(elements[i+1].bounds,to:stack)
                        let inside=gapY(header,sibling)
                        result.sectionInternalGaps.append(Int(inside.rounded()))
                        if i>0 {
                            let prev=elements[i-1].convert(elements[i-1].bounds,to:stack)
                            let outside=gapY(header,prev)
                            result.sectionRelationships+=1
                            result.sectionExternalGaps.append(Int(outside.rounded()))
                            if outside<inside+4 {
                                result.sectionHierarchyCandidates+=1
                                let headerTitle=(elements[i] as? SettingsSectionLabel)?.stringValue ?? visible(elements[i]).compactMap{$0 as? SettingsSectionLabel}.first?.stringValue ?? "header"
                                append("section proximity \(headerTitle) inside=\(Int(inside)) outside=\(Int(outside)) previous=\(type(of:elements[i-1])) next=\(type(of:elements[i+1])) custom=\(stack.customSpacing(after:elements[i]))/\(stack.customSpacing(after:elements[i-1]))")
                            }
                        }
                    }
                }
                if let scroll=view as? NSScrollView,let doc=scroll.documentView,
                    !(doc is NSTableView),!(doc is NSTextView),!doc.bounds.isEmpty {
                    examine(doc)
                }
            }
        }
        examine(root)
        if assertContracts {
            XCTAssertEqual(result.inconsistentCardRadius,0,context+" shared card radius")
            // Native fixture invariants, not formal web certification.
            // Compact native controls are accepted with clearance.
            XCTAssertEqual(result.crowdedCompactTargets,0,context+" distinct pointer target clearance: "+result.findings.joined(separator:"; "))
            XCTAssertEqual(result.unlabeledIconActions,0,context+" icon action must have a name")
            XCTAssertEqual(result.truncatedWithoutFullTooltip,0,context+" truncated information must be recoverable")
            XCTAssertEqual(result.wrappingHeightCandidates,0,context+" wrapping labels must fit height")
            XCTAssertEqual(result.preferenceAlignmentCandidates,0,context+" semantic row alignment")
            XCTAssertEqual(result.sectionHierarchyCandidates,0,context+" group proximity rhythm")
            XCTAssertEqual(result.lowContrastSamples,0,context+" controlled text contrast")
        }
        return result
    }
}
#endif
