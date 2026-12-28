import AppKit
import XCTest
@testable import FinderX

#if DEBUG
final class SystemStatusResponsiveLayoutTests: XCTestCase {
    @MainActor
    func testNativeMetricGridAdaptsAndTableStaysReachable() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        defer {
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(original, forName: domain)
        }
        for language in AppLanguage.allCases {
            var values = original
            values[AppSettingsKey.language.storageKey] = language.rawValue
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(values, forName: domain)
            let dashboard = SystemStatusDashboardView(frame: .zero)
            let owner = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1267, height: 760),
                                 styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            owner.isReleasedWhenClosed = false
            owner.contentView = dashboard
            defer { dashboard.stopMonitoring(); owner.orderOut(nil); owner.close() }
            dashboard.renderMotionFixture(OverallSpacingAuditTests.representativeStatusSnapshot())
            let identities = dashboard.metricCardsForLayoutFixture.map(ObjectIdentifier.init)
            for appearance in [NSAppearance.Name.aqua,.darkAqua] {
                owner.appearance = NSAppearance(named: appearance)
                let cases: [(CGFloat,CGFloat,Int)] = [(1267,760,4),(830,760,2),(620,760,2),(620,460,2),(550,460,1),(1267,760,4)]
                for (width,height,columns) in cases {
                    owner.setContentSize(CGSize(width:width,height:height))
                    for _ in 0..<4 {dashboard.needsLayout=true;dashboard.layoutSubtreeIfNeeded()}
                    let label = "\(language.rawValue) \(appearance.rawValue) \(Int(width))x\(Int(height))"
                    let doc = dashboard.metricGridForLayoutFixture
                    let metric = dashboard.metricScrollForLayoutFixture
                    XCTAssertEqual(dashboard.metricColumnsForLayoutFixture,columns,label)
                    XCTAssertEqual(dashboard.metricCardsForLayoutFixture.map(ObjectIdentifier.init),identities,label)
                    XCTAssertEqual(dashboard.metricCardsForLayoutFixture.count,8,label)
                    XCTAssertEqual(doc.bounds.width,width,accuracy:1,label)
                    XCTAssertGreaterThanOrEqual(dashboard.processCardForLayoutFixture.bounds.height,175,label)
                    for card in dashboard.metricCardsForLayoutFixture {
                        XCTAssertTrue(doc.bounds.insetBy(dx:-1,dy:-1).contains(card.frame),label)
                        if width>=620 { XCTAssertGreaterThanOrEqual(card.frame.width,272,label) }
                        for other in dashboard.metricCardsForLayoutFixture where card !== other {
                            XCTAssertTrue(card.frame.intersection(other.frame).isEmpty,label)
                        }
                        func descendants(_ view: NSView)->[NSView] {
                            [view]+view.subviews.flatMap(descendants)
                        }
                        for subview in descendants(card) where !subview.isHiddenOrHasHiddenAncestor {
                            if let field=subview as? NSTextField,!field.stringValue.isEmpty,field.cell?.wraps != true {
                                XCTAssertLessThanOrEqual(field.intrinsicContentSize.width,field.bounds.width+8,
                                                         "Truncated metric: \(field.stringValue) @ \(label)")
                            } else if let value=subview as? RollingNumberLabel,!value.stringValue.isEmpty {
                                XCTAssertLessThanOrEqual(value.intrinsicContentSize.width,value.bounds.width+8,
                                                         "Truncated KPI: \(value.stringValue) @ \(label)")
                            }
                        }
                    }
                    if doc.bounds.height > metric.contentView.bounds.height+1 {
                        XCTAssertTrue(metric.hasVerticalScroller,label)
                        metric.contentView.scroll(to:CGPoint(x:0,y:doc.bounds.height-metric.contentView.bounds.height))
                        metric.reflectScrolledClipView(metric.contentView)
                        XCTAssertGreaterThan(metric.contentView.bounds.minY,0,label)
                        let last=try XCTUnwrap(dashboard.metricCardsForLayoutFixture.last)
                        XCTAssertTrue(metric.contentView.bounds.insetBy(dx:-1,dy:-1).contains(last.frame) || last.frame.height > metric.contentView.bounds.height,label)
                    } else {
                        XCTAssertFalse(metric.hasVerticalScroller,label)
                        XCTAssertEqual(metric.contentView.bounds.minY,0,accuracy:1,label)
                    }
                    XCTAssertEqual(dashboard.motionFixtureRowCount,12,label)
                    print("RESPONSIVE_STATUS \(label) cols=\(columns) grid=\(Int(doc.bounds.height)) viewport=\(Int(metric.contentView.bounds.height)) table=\(Int(dashboard.processCardForLayoutFixture.bounds.height))")
                }
            }
        }
    }
}
#endif
