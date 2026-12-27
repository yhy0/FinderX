import ActivityKit
import SwiftUI
import WidgetKit

@available(macOS 27.3, *)
private struct FinderXProgressWidget: Widget {
    private func caption(_ state: FinderXNativeProgressAttributes.ContentState) -> String {
        state.percent.map { "\($0)%" } ?? "…"
    }

    private func title(_ context: ActivityViewContext<FinderXNativeProgressAttributes>) -> Text {
        context.attributes.symbol == "doc.zipper" ? Text("ZIP") : Text("Finder X")
    }

    private func progress(_ context: ActivityViewContext<FinderXNativeProgressAttributes>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: context.attributes.symbol)
                title(context).font(.headline)
                Spacer()
                Text(caption(context.state)).monospacedDigit()
            }
            if let percent = context.state.percent {
                ProgressView(value: Double(percent), total: 100)
            } else {
                ProgressView()
            }
            HStack {
                if let url = context.attributes.detailsURL {
                    Link(destination: url) { Label("Finder X", systemImage: "arrow.up.right") }
                }
                if context.state.canCancel, let url = context.attributes.cancelURL {
                    Spacer()
                    Link(destination: url) { Image(systemName: "xmark.circle").accessibilityLabel(Text("Cancel")) }
                }
            }.font(.caption)
        }.padding(12)
    }

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FinderXNativeProgressAttributes.self) { context in
            progress(context).widgetURL(context.attributes.detailsURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Image(systemName: context.attributes.symbol) }
                DynamicIslandExpandedRegion(.trailing) { Text(caption(context.state)).monospacedDigit() }
                DynamicIslandExpandedRegion(.bottom) { progress(context) }
            } compactLeading: {
                Image(systemName: context.attributes.symbol)
            } compactTrailing: {
                Text(caption(context.state)).monospacedDigit()
            } minimal: {
                Image(systemName: context.attributes.symbol)
            }
            .widgetURL(context.attributes.detailsURL)
        }
    }
}

@main
struct FinderXLiveActivityWidgets: WidgetBundle {
    var body: some Widget {
        if #available(macOS 27.3, *) { FinderXProgressWidget() }
    }
}
