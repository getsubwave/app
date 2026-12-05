import SwiftUI
import WatchKit

// The watch app's three pages, swiped sideways so the Digital Crown stays free
// for the volume: now playing, a request to the DJ, and the saved stations.

/// The dark half of the app's default palette (global.css), as the Live
/// Activity draws it.
enum Palette {
  static let accent = Color(.sRGB, red: 0.851, green: 0.294, blue: 0.165, opacity: 1)
  static let ink = Color(.sRGB, red: 0.925, green: 0.902, blue: 0.863, opacity: 1)
  static let muted = Color(.sRGB, red: 0.757, green: 0.753, blue: 0.741, opacity: 1)
  static let field = Color(.sRGB, red: 0.925, green: 0.902, blue: 0.863, opacity: 0.12)
}

struct RootView: View {
  var body: some View {
    TabView {
      NowPlayingView()
      RequestView()
      StationsView()
    }
    .tabViewStyle(.page)
    .tint(Palette.accent)
  }
}

// MARK: - Now playing

struct NowPlayingView: View {
  @Environment(WatchModel.self) private var model

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .center, spacing: 8) {
        CoverView(image: model.cover, side: 40)
        VStack(alignment: .leading, spacing: 1) {
          StatusLine()
          Text(model.activeStation.name)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Palette.muted)
            .lineLimit(1)
        }
        Spacer(minLength: 0)
        // The Digital Crown turns the volume of whichever device is playing.
        VolumeControl(origin: model.output == .phone ? .companion : .local)
          .id(model.output)
          .frame(width: 36, height: 36)
      }

      VStack(alignment: .leading, spacing: 1) {
        Text(model.track?.title ?? model.show ?? model.activeStation.name)
          .font(.system(size: 16, weight: .semibold))
          .foregroundStyle(Palette.ink)
          .lineLimit(2)
          .minimumScaleFactor(0.85)
        if let artist = model.track?.artist {
          Text(artist)
            .font(.system(size: 13))
            .foregroundStyle(Palette.muted)
            .lineLimit(1)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      Spacer(minLength: 0)

      if let notice = model.notice {
        Text(notice)
          .font(.system(size: 11))
          .foregroundStyle(Palette.ink)
          .fixedSize(horizontal: false, vertical: true)
          .task(id: notice) {
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if !Task.isCancelled, model.notice == notice { model.notice = nil }
          }
      } else {
        Controls()
      }
    }
    .padding(.horizontal, 8)
    .padding(.bottom, 4)
  }
}

/// One line saying whether anything is playing, and where.
private struct StatusLine: View {
  @Environment(WatchModel.self) private var model

  private var text: String {
    if !model.stationReachable { return "NO SIGNAL" }
    if model.locked { return "PRIVATE" }
    if !model.stationOnline { return "OFF AIR" }
    guard model.isOnAir else { return "LIVE" }
    if model.output == .watch {
      switch model.playerPhase {
      case .connecting: return "TUNING IN"
      case .waiting: return "RETUNING"
      default: return "ON AIR"
      }
    }
    return "ON IPHONE"
  }

  var body: some View {
    HStack(spacing: 4) {
      Circle()
        .fill(model.isOnAir && model.stationReachable ? Palette.accent : Palette.muted)
        .frame(width: 6, height: 6)
      Text(text)
        .font(.system(size: 10, weight: .semibold, design: .monospaced))
        .foregroundStyle(model.isOnAir ? Palette.accent : Palette.muted)
        .lineLimit(1)
        // The smallest watch has room for about nine of these characters.
        .minimumScaleFactor(0.8)
    }
  }
}

/// The heart, tune in or out, and where the audio plays. No skip: every
/// listener shares the one live stream.
private struct Controls: View {
  @Environment(WatchModel.self) private var model

  private var songId: String? { model.track?.songId }
  private var isLiked: Bool { songId.map(model.liked.contains) ?? false }
  private var starting: Bool {
    model.busy || (model.output == .watch && model.playerPhase == .connecting)
  }

  var body: some View {
    HStack {
      Button {
        model.like()
      } label: {
        Image(systemName: isLiked ? "heart.fill" : "heart")
          .font(.system(size: 18, weight: .medium))
          .foregroundStyle(isLiked ? Palette.accent : Palette.ink)
          .frame(width: 40, height: 40)
      }
      .buttonStyle(.plain)
      .disabled(!model.likesOn || songId == nil || isLiked)
      .opacity(model.likesOn && songId != nil ? 1 : 0.3)
      .accessibilityLabel(isLiked ? "Liked" : "Like this song")

      Spacer(minLength: 0)

      Button {
        model.togglePlay()
      } label: {
        ZStack {
          Circle().fill(Palette.accent)
          if starting {
            ProgressView().tint(.white)
          } else {
            Image(systemName: model.isOnAir ? "stop.fill" : "play.fill")
              .font(.system(size: 20, weight: .bold))
              .foregroundStyle(.white)
          }
        }
        .frame(width: 52, height: 52)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(model.isOnAir ? "Tune out" : "Tune in")

      Spacer(minLength: 0)

      Button {
        model.choose(output: model.output == .phone ? .watch : .phone)
      } label: {
        Image(systemName: model.output == .phone ? "iphone" : "applewatch")
          .font(.system(size: 18, weight: .medium))
          .foregroundStyle(Palette.ink)
          .frame(width: 40, height: 40)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(
        model.output == .phone
          ? "Playing on iPhone. Switch to Apple Watch."
          : "Playing on Apple Watch. Switch to iPhone.")
    }
  }
}

/// The cover, or the disc mark the Live Activity falls back to.
private struct CoverView: View {
  let image: UIImage?
  let side: CGFloat

  var body: some View {
    Group {
      if let image {
        Image(uiImage: image).resizable().scaledToFill()
      } else {
        ZStack {
          Palette.field
          Circle().stroke(Palette.muted, lineWidth: 1.5).padding(side * 0.16)
          Circle().fill(Palette.accent).frame(width: side * 0.22, height: side * 0.22)
        }
      }
    }
    .frame(width: side, height: side)
    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    .accessibilityHidden(true)
  }
}

/// The system's volume control, which takes the Digital Crown: the iPhone's
/// volume while the iPhone plays, the watch's while the watch does.
private struct VolumeControl: WKInterfaceObjectRepresentable {
  let origin: WKInterfaceVolumeControl.Origin

  func makeWKInterfaceObject(context: Context) -> WKInterfaceVolumeControl {
    let control = WKInterfaceVolumeControl(origin: origin)
    control.setTintColor(UIColor(Palette.accent))
    control.focus()
    return control
  }

  func updateWKInterfaceObject(_ control: WKInterfaceVolumeControl, context: Context) {}
}

// MARK: - Request

struct RequestView: View {
  @Environment(WatchModel.self) private var model

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 8) {
        Text("DEAR DJ")
          .font(.system(size: 10, weight: .semibold, design: .monospaced))
          .foregroundStyle(Palette.muted)

        switch model.request {
        case .idle:
          Text("Ask for a song, an artist or a mood.")
            .font(.system(size: 14))
            .foregroundStyle(Palette.ink)
          ask("Ask the DJ")
        case .sending:
          Label("Sending", systemImage: "arrow.up.circle")
            .font(.system(size: 14))
            .foregroundStyle(Palette.ink)
          ProgressView()
        case .pending:
          Text("Got it — taking it to the booth.")
            .font(.system(size: 14))
            .foregroundStyle(Palette.ink)
          ProgressView()
        case .answered(let headline, let detail):
          Text(headline.uppercased())
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(Palette.accent)
          if let detail {
            Text(detail)
              .font(.system(size: 14))
              .foregroundStyle(Palette.ink)
          }
          ask("Ask again")
        case .failed(let message):
          Text(message)
            .font(.system(size: 14))
            .foregroundStyle(Palette.ink)
          ask("Try again")
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 8)
    }
  }

  /// Opens the system's text entry, which is dictation first on a watch.
  private func ask(_ label: String) -> some View {
    TextFieldLink(prompt: Text("Song, artist or mood")) {
      Label(label, systemImage: "mic.fill")
    } onSubmit: { text in
      model.sendRequest(text)
    }
    .tint(Palette.accent)
  }
}

// MARK: - Stations

struct StationsView: View {
  @Environment(WatchModel.self) private var model

  var body: some View {
    List {
      Section {
        ForEach(model.stations) { station in
          Button {
            model.select(station)
          } label: {
            HStack {
              Text(station.name).lineLimit(1)
              Spacer(minLength: 4)
              if station.id == model.activeID {
                Image(systemName: model.isOnAir ? "dot.radiowaves.left.and.right" : "checkmark")
                  .foregroundStyle(Palette.accent)
              }
            }
          }
        }
      } header: {
        Text("Stations")
      } footer: {
        if !model.synced {
          Text("Open SUB/WAVE on your iPhone to bring your saved stations here.")
        }
      }

      Section("Listen on") {
        outputRow(.phone, label: "iPhone", symbol: "iphone")
        outputRow(.watch, label: "Apple Watch", symbol: "applewatch")
      }
    }
  }

  private func outputRow(_ output: WatchOutput, label: String, symbol: String) -> some View {
    Button {
      model.choose(output: output)
    } label: {
      HStack {
        Label(label, systemImage: symbol)
        Spacer(minLength: 4)
        if model.output == output {
          Image(systemName: "checkmark").foregroundStyle(Palette.accent)
        }
      }
    }
  }
}
