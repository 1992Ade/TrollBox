// ============================================================================
// TrollBoxWidget — iOS 14+ WidgetKit extension.
//
// Two buttons side by side (medium size):
//   • Close all apps  — fires trollbox://killall (Clear All) through the main app
//   • Clean up        — fires trollbox://reclaim through the main app
//
// Widgets can't invoke code outside their own process, so each button is
// a Link that opens the matching trollbox:// URL. The main app's
// TBURLHandler picks the URL up in didFinishLaunching / openURL and runs
// the real work.
//
// Siri voice command: there's no widget-side toggle for Siri; the switch
// lives inside the About → App settings page (TBAppSettingsViewController).
// When ON, the main app donates an INIntent (NSUserActivity) on each
// launch so Siri learns the "Hey Siri, kill apps" / "Hey Siri, reclaim
// space" phrasing. Widgets are read-only display; the voice-command bit
// is handled app-side.
// ============================================================================

import WidgetKit
import SwiftUI

struct TrollBoxEntry: TimelineEntry {
    let date: Date
}

struct TrollBoxProvider: TimelineProvider {
    func placeholder(in context: Context) -> TrollBoxEntry {
        TrollBoxEntry(date: Date())
    }
    func getSnapshot(in context: Context,
                     completion: @escaping (TrollBoxEntry) -> Void) {
        completion(TrollBoxEntry(date: Date()))
    }
    func getTimeline(in context: Context,
                     completion: @escaping (Timeline<TrollBoxEntry>) -> Void) {
        // Static content — no time-based updates needed. One entry an
        // hour so WidgetKit doesn't retry too often.
        let entry = TrollBoxEntry(date: Date())
        let next  = Calendar.current.date(byAdding: .hour, value: 1, to: Date())!
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct TrollBoxWidgetView: View {
    let entry: TrollBoxEntry

    // Medium size: in a small widget iOS ignores Link buttons (the whole
    // widget is one tap target), so two independent buttons need .systemMedium.
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("TrollBox")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white.opacity(0.8))
            HStack(spacing: 10) {
                Link(destination: URL(string: "trollbox://killall")!) {
                    tile(title: "Close all apps", symbol: "xmark.circle.fill", color: .red)
                }
                Link(destination: URL(string: "trollbox://reclaim")!) {
                    tile(title: "Clean up", symbol: "trash.fill", color: .green)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(red: 0.08, green: 0.08, blue: 0.12))
    }

    // title is a LocalizedStringKey (not String): SwiftUI only localises
    // Text() built from a LocalizedStringKey, so the literals at the call
    // sites ("Close all apps" / "Clean up") resolve against the widget
    // bundle's Localizable.strings. A plain String would render verbatim.
    private func tile(title: LocalizedStringKey, symbol: String, color: Color) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 22, weight: .semibold))
            Text(title).font(.system(size: 13, weight: .semibold))
        }
        .foregroundColor(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(color)
        .cornerRadius(12)
    }
}

@main
struct TrollBoxWidget: Widget {
    let kind = "TrollBoxWidget"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TrollBoxProvider()) { entry in
            TrollBoxWidgetView(entry: entry)
        }
        .configurationDisplayName("TrollBox")
        .description("Kill all apps or clean up, straight from the home screen.")
        .supportedFamilies([.systemMedium])
    }
}
