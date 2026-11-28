// ============================================================================
// TrollBoxWidget — iOS 14+ WidgetKit extension.
//
// Two tiles stacked in the small widget size:
//   • Kill All Apps   — fires trollbox://killall through the main app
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

    var body: some View {
        VStack(spacing: 8) {
            Text("TrollBox")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white.opacity(0.8))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.top, 10)

            // iOS 17 adds Button(intent:) for in-widget actions. iOS 14-16
            // only allows link-out, which is what we need anyway (the
            // main app owns the privileged killall / reclaim paths).
            if #available(iOS 17.0, *) {
                Link(destination: URL(string: "trollbox://killall")!) {
                    tile(title: "Kill All Apps", color: .red)
                }
                Link(destination: URL(string: "trollbox://reclaim")!) {
                    tile(title: "Clean up", color: .green)
                }
            } else {
                Link(destination: URL(string: "trollbox://killall")!) {
                    tile(title: "Kill All Apps", color: .red)
                }
                Link(destination: URL(string: "trollbox://reclaim")!) {
                    tile(title: "Clean up", color: .green)
                }
            }
        }
        .padding(.bottom, 10)
        .background(Color(red: 0.08, green: 0.08, blue: 0.12))
    }

    private func tile(title: String, color: Color) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(.white)
            .frame(maxWidth: .infinity, minHeight: 42)
            .background(color)
            .cornerRadius(10)
            .padding(.horizontal, 10)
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
        .supportedFamilies([.systemSmall])
    }
}
