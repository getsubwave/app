import SwiftUI
import WidgetKit

// A launcher: tapping it opens the watch app. It has no data of its own and
// asks for no refresh, so it costs the watch nothing.

struct LauncherEntry: TimelineEntry {
  let date: Date
}

struct LauncherProvider: TimelineProvider {
  func placeholder(in context: Context) -> LauncherEntry {
    LauncherEntry(date: .now)
  }

  func getSnapshot(in context: Context, completion: @escaping (LauncherEntry) -> Void) {
    completion(LauncherEntry(date: .now))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<LauncherEntry>) -> Void) {
    completion(Timeline(entries: [LauncherEntry(date: .now)], policy: .never))
  }
}

/// The disc mark the app and the Live Activity draw when there is no cover.
private struct DiscMark: View {
  var body: some View {
    GeometryReader { box in
      let side = min(box.size.width, box.size.height)
      ZStack {
        Circle().strokeBorder(lineWidth: max(1.5, side * 0.07))
        Circle().frame(width: side * 0.26, height: side * 0.26)
      }
      .frame(width: box.size.width, height: box.size.height)
    }
    .widgetAccentable()
  }
}

private struct LauncherView: View {
  @Environment(\.widgetFamily) private var family

  var body: some View {
    Group {
      switch family {
      case .accessoryInline:
        Label("SUB/WAVE", systemImage: "dot.radiowaves.left.and.right")
      case .accessoryRectangular:
        HStack(spacing: 8) {
          DiscMark().frame(width: 30, height: 30)
          VStack(alignment: .leading, spacing: 1) {
            Text("SUB/WAVE").font(.headline).widgetAccentable()
            Text("Tune in").font(.caption).foregroundStyle(.secondary)
          }
          Spacer(minLength: 0)
        }
      case .accessoryCorner:
        DiscMark()
          .padding(3)
          .widgetLabel("SUB/WAVE")
      default:
        ZStack {
          AccessoryWidgetBackground()
          DiscMark().padding(9)
        }
      }
    }
    .containerBackground(.clear, for: .widget)
  }
}

struct SubwaveLauncher: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "com.getsubwave.app.watch.launcher", provider: LauncherProvider()) {
      _ in
      LauncherView()
    }
    .configurationDisplayName("SUB/WAVE")
    .description("Open SUB/WAVE and tune in.")
    .supportedFamilies([
      .accessoryCircular, .accessoryCorner, .accessoryInline, .accessoryRectangular,
    ])
  }
}

@main
struct SubwaveWatchWidgets: WidgetBundle {
  var body: some Widget {
    SubwaveLauncher()
  }
}
