import AVFoundation
import MediaPlayer
import UIKit

// The watch's own player: the station's stream on the watch, with no iPhone.
//
// It keeps the rules the iPhone's player learned (CLAUDE.md, stream-recovery.ts),
// in a smaller form:
//   - A reload re-sends Icecast's burst, which the listener hears as audio
//     twice, so nothing reloads on a state event alone. The watchdog reads the
//     media clock, and reloads only once it has stood still.
//   - An automatic reload counts as a failure until its item has stayed up, so
//     a station that is down is asked less and less often, up to a minute.
//   - Nothing reloads during an audio interruption (a call, Siri), which
//     freezes the clock without anything being wrong. One that comes before
//     any audio ends the play instead: it is the headphones being held by
//     another device, and watchOS never ends it.
//   - A live stream has no pause: stopping closes the connection, and playing
//     again opens a new one at the live edge. No skip, since every listener
//     shares the one stream.
@MainActor
final class WatchPlayer {
  enum Phase: Equatable {
    case idle
    /// Loaded, and no audio yet.
    case connecting
    case playing
    /// Was playing; stalled, or between reloads.
    case waiting
  }

  private(set) var phase: Phase = .idle {
    didSet { if phase != oldValue { onPhase?(phase) } }
  }
  var onPhase: ((Phase) -> Void)?
  /// Play or stop asked for from outside the app: headphones, the system's Now
  /// Playing, or the system taking the audio away for good.
  var onRemotePlay: (() -> Void)?
  var onRemoteStop: (() -> Void)?
  /// The play ended before any audio because the session was taken away: the
  /// headphones are held by another device, the iPhone as a rule.
  var onRouteTaken: (() -> Void)?

  /// How often the watchdog reads the clock.
  private static let tick: TimeInterval = 2
  /// A clock still for this long is a stall worth a reload (WATCHDOG_MS).
  private static let stallLimit: TimeInterval = 6
  /// A first connection gets longer: a watch on cellular is slow to start.
  private static let connectLimit: TimeInterval = 15
  /// An item up this long was a good load, and clears the failures.
  private static let settledAfter: TimeInterval = 30
  /// The least time between one load and the next, by failures so far.
  private static let backoff: [TimeInterval] = [2, 4, 8, 16, 32, 60]

  /// The mounts to play, best first, and which one is in use. The player
  /// moves down the list, never back up, when a mount cannot be played.
  private var source: (urls: [URL], headers: [String: String])?
  private var mount = 0
  private var player: AVPlayer?
  private var itemObservers: [NSObjectProtocol] = []
  private var sessionObservers: [NSObjectProtocol] = []
  private var watchdog: Task<Void, Never>?
  private var commandsRegistered = false

  private var interrupted = false
  private var itemFailed = false
  /// The clock at the last look. A new item starts at 0, so only a reading
  /// past that counts as audio: 0 itself is what a load that will never play
  /// reports too.
  private var lastPosition = 0.0
  private var lastAdvance = Date()
  private var loadedAt = Date()
  private var upSince: Date?
  private var failures = 0

  var isWanted: Bool { source != nil }

  /// Starts the stream. watchOS plays long audio only to headphones or a
  /// speaker it allows, and shows its own picker when none is connected; false
  /// when the listener cancels that, or the session cannot start.
  ///
  /// `urls` is the station's mounts in order of preference. A load that never
  /// plays anything gives way to the next mount for as long as this stream is
  /// wanted: a station that says it serves AAC and does not, or a watch that
  /// cannot play it, lands on MP3 instead of on silence.
  func play(urls: [URL], headers: [String: String]) async -> Bool {
    guard !urls.isEmpty else { return false }
    teardownPlayer()
    source = (urls, headers)
    mount = 0
    failures = 0
    phase = .connecting
    let session = AVAudioSession.sharedInstance()
    do {
      try session.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
      guard try await session.activate(options: []) else {
        stop()
        return false
      }
    } catch {
      stop()
      return false
    }
    // Stopped, or sent elsewhere, while the route picker was up.
    guard source?.urls == urls else { return false }
    observeSession()
    registerRemoteCommands()
    load()
    startWatchdog()
    return true
  }

  func stop() {
    let wasWanted = source != nil
    source = nil
    watchdog?.cancel()
    watchdog = nil
    teardownPlayer()
    interrupted = false
    phase = .idle
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    if wasWanted {
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
  }

  /// What the system's Now Playing shows while the watch plays.
  func setNowPlaying(title: String?, artist: String?, station: String, artwork: UIImage?) {
    guard isWanted else { return }
    var info: [String: Any] = [
      MPMediaItemPropertyTitle: title ?? station,
      MPMediaItemPropertyAlbumTitle: station,
      MPNowPlayingInfoPropertyIsLiveStream: true,
      MPNowPlayingInfoPropertyPlaybackRate: 1.0,
    ]
    if let artist { info[MPMediaItemPropertyArtist] = artist }
    if let artwork {
      info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: artwork.size) { _ in
        artwork
      }
    }
    MPNowPlayingInfoCenter.default().nowPlayingInfo = info
  }

  // MARK: Loading

  private func load() {
    guard let source else { return }
    let url = source.urls[min(mount, source.urls.count - 1)]
    teardownPlayer()
    // The login as a header: AVPlayer drops URL userinfo (StationClient).
    let asset =
      source.headers.isEmpty
      ? AVURLAsset(url: url)
      : AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": source.headers])
    let item = AVPlayerItem(asset: asset)
    let player = AVPlayer(playerItem: item)
    self.player = player
    itemFailed = false
    lastPosition = 0
    upSince = nil
    loadedAt = Date()
    lastAdvance = loadedAt
    // A live stream that ends, or fails, is a dropped connection either way.
    for name in [
      AVPlayerItem.failedToPlayToEndTimeNotification, AVPlayerItem.didPlayToEndTimeNotification,
    ] {
      itemObservers.append(
        NotificationCenter.default.addObserver(forName: name, object: item, queue: .main) {
          [weak self] _ in
          Task { @MainActor in self?.itemFailed = true }
        })
    }
    player.play()
  }

  private func teardownPlayer() {
    itemObservers.forEach(NotificationCenter.default.removeObserver)
    itemObservers = []
    player?.pause()
    player?.replaceCurrentItem(with: nil)
    player = nil
  }

  // MARK: Watchdog

  private func startWatchdog() {
    watchdog?.cancel()
    watchdog = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(nanoseconds: UInt64(Self.tick * 1_000_000_000))
        if Task.isCancelled { return }
        self?.check(now: Date())
      }
    }
  }

  private func check(now: Date) {
    guard source != nil, !interrupted, let player else { return }
    let position = player.currentTime().seconds
    if position.isFinite, position > lastPosition + 0.5 {
      lastPosition = position
      lastAdvance = now
      if upSince == nil { upSince = now }
      phase = .playing
      if let upSince, now.timeIntervalSince(upSince) >= Self.settledAfter { failures = 0 }
      return
    }
    // The clock has not moved since the last look.
    if player.currentItem?.status == .failed { itemFailed = true }
    let still = now.timeIntervalSince(lastAdvance)
    if phase == .playing, still >= Self.tick * 2 { phase = .waiting }
    let limit = itemFailed ? 0 : (upSince == nil ? Self.connectLimit : Self.stallLimit)
    let gap = Self.backoff[min(failures, Self.backoff.count - 1)]
    guard still >= limit, now.timeIntervalSince(loadedAt) >= gap else { return }
    // A stall of an item that was playing is not a failure, however early:
    // its reload is the first look at whether the station is still there, and
    // that one counts if it does not come up.
    if itemFailed || upSince == nil { failures += 1 }
    // A load that never played: the next mount, if there is one, from here on.
    if upSince == nil, let source, mount < source.urls.count - 1 { mount += 1 }
    if phase == .playing { phase = .waiting }
    load()
  }

  // MARK: The audio session

  private func observeSession() {
    guard sessionObservers.isEmpty else { return }
    let center = NotificationCenter.default
    sessionObservers.append(
      center.addObserver(
        forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
      ) { [weak self] note in
        let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
          .flatMap(AVAudioSession.InterruptionType.init)
        let options = AVAudioSession.InterruptionOptions(
          rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
        Task { @MainActor in self?.interruption(type, resume: options.contains(.shouldResume)) }
      })
    sessionObservers.append(
      center.addObserver(
        forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
      ) { [weak self] note in
        let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
          .flatMap(AVAudioSession.RouteChangeReason.init)
        // The headphones went away: stop, as every player does, instead of
        // reloading into a route that is gone.
        guard reason == .oldDeviceUnavailable else { return }
        Task { @MainActor in self?.endedFromOutside() }
      })
  }

  private func interruption(_ type: AVAudioSession.InterruptionType?, resume: Bool) {
    guard source != nil else { return }
    switch type {
    case .began:
      // Headphones connected to the iPhone: watchOS activates the session,
      // then interrupts it at once (reason default) and sends no end, so
      // waiting would leave TUNING IN up for good. Only the system's picker
      // can bring them over (checked on a watch, 2026-12-11).
      if phase == .connecting {
        stop()
        onRouteTaken?()
        return
      }
      interrupted = true
    case .ended:
      interrupted = false
      guard resume else {
        endedFromOutside()
        return
      }
      // The watchdog decides from here: a clock that moves again needs no
      // reload, and one that stays still gets one after the usual wait.
      lastAdvance = Date()
      player?.play()
    default:
      break
    }
  }

  private func endedFromOutside() {
    guard source != nil else { return }
    onRemoteStop?()
  }

  // MARK: Remote commands

  /// Play, pause and stop. No next, previous, skip or seek: a live stream
  /// shared by every listener has none (CLAUDE.md).
  private func registerRemoteCommands() {
    guard !commandsRegistered else { return }
    commandsRegistered = true
    let commands = MPRemoteCommandCenter.shared()
    commands.playCommand.addTarget { [weak self] _ in
      Task { @MainActor in self?.onRemotePlay?() }
      return .success
    }
    for command in [commands.pauseCommand, commands.stopCommand] {
      command.addTarget { [weak self] _ in
        Task { @MainActor in self?.onRemoteStop?() }
        return .success
      }
    }
    commands.togglePlayPauseCommand.addTarget { [weak self] _ in
      Task { @MainActor in
        guard let self else { return }
        if self.isWanted { self.onRemoteStop?() } else { self.onRemotePlay?() }
      }
      return .success
    }
    for command in [
      commands.nextTrackCommand, commands.previousTrackCommand, commands.skipForwardCommand,
      commands.skipBackwardCommand, commands.changePlaybackPositionCommand,
    ] {
      command.isEnabled = false
    }
  }
}
