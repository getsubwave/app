import Foundation
import Observation
import UIKit
import WatchKit

// Everything the watch app's screens show, and what their buttons do.
//
// The watch reads the station itself: now playing, the heart and requests go
// straight to the station's API (StationClient), in reach of the iPhone or
// not. Only the audio has two homes (WatchOutput): the iPhone, asked over
// WatchConnectivity and played by the app there, or the watch's own player.

/// How a song request is going.
enum RequestProgress: Equatable {
  case idle
  case sending
  /// Taken by the station; the DJ is matching it.
  case pending
  case answered(headline: String, detail: String?)
  case failed(String)
}

@MainActor
@Observable
final class WatchModel {
  // Stations.
  private(set) var stations: [WatchStation]
  private(set) var activeID: String
  /// The iPhone has sent a list. Until then the watch has only the featured
  /// station.
  private(set) var synced: Bool

  // Where the audio plays, and whether it does.
  private(set) var output: WatchOutput
  private(set) var phoneReachable = false
  private(set) var phoneOnAir = false
  private(set) var playerPhase: WatchPlayer.Phase = .idle
  /// A tune-in or tune-out is on its way to the iPhone, or the watch's audio
  /// session is starting.
  private(set) var busy = false

  // The station, as last read.
  private(set) var track: WatchTrack?
  private(set) var show: String?
  private(set) var cover: UIImage?
  private(set) var stationReachable = true
  private(set) var stationOnline = true
  /// Private, and the iPhone has handed over no password for it.
  private(set) var locked = false
  private(set) var likesOn = false
  private(set) var liked: Set<String> = []

  private(set) var request: RequestProgress = .idle
  /// One line for the listener, cleared by the screen that shows it.
  var notice: String?

  @ObservationIgnored private let link = PhoneLink()
  @ObservationIgnored private let player = WatchPlayer()
  @ObservationIgnored private var secrets: [String: StationSecrets]
  @ObservationIgnored private var sceneActive = false
  @ObservationIgnored private var feedTask: Task<Void, Never>?
  @ObservationIgnored private var coverTask: Task<Void, Never>?
  @ObservationIgnored private var requestTask: Task<Void, Never>?
  @ObservationIgnored private var likeCheckedFor: String?
  /// Stations whose feed said they serve the AAC mount, as last read.
  @ObservationIgnored private var servesAAC: Set<String> = []
  @ObservationIgnored private var liking = false
  @ObservationIgnored private var syncing = false
  @ObservationIgnored private var lastSync: Date?

  /// A sync wakes the iPhone app, so one is asked for when the list changes
  /// and otherwise no more often than this.
  private static let syncEvery: TimeInterval = 600
  private static let requestWait: TimeInterval = 60
  private static let reachWait: TimeInterval = 3
  private static let requestPoll: TimeInterval = 1.5

  init() {
    let saved = WatchStore.loadStations()
    synced = !saved.isEmpty
    stations = saved.isEmpty ? [.featured] : saved
    let listed = saved.isEmpty ? [WatchStation.featured] : saved
    activeID = listed.first { $0.id == WatchStore.active }?.id ?? listed[0].id
    output = WatchStore.output ?? .phone
    secrets = WatchKeychain.load()
  }

  var activeStation: WatchStation {
    stations.first { $0.id == activeID } ?? stations.first ?? .featured
  }

  /// Audio is playing, or on its way, wherever it plays.
  var isOnAir: Bool {
    output == .phone ? phoneOnAir : playerPhase != .idle
  }

  // MARK: Lifecycle

  func start() {
    link.onContext = { [weak self] context in self?.apply(context: context) }
    link.onReachability = { [weak self] reachable in
      guard let self else { return }
      self.phoneReachable = reachable
      if reachable { Task { await self.syncIfDue() } }
    }
    player.onPhase = { [weak self] phase in self?.playerPhase = phase }
    player.onRemoteStop = { [weak self] in self?.player.stop() }
    player.onRouteTaken = { [weak self] in
      self?.notice =
        "Your headphones are in use on another device. Choose them in the watch's Control Center, then play again."
    }
    player.onRemotePlay = { [weak self] in
      guard let self else { return }
      Task { await self.startOnWatch() }
    }
    link.activate()
  }

  func scene(active: Bool) {
    sceneActive = active
    guard active else { return }
    if feedTask == nil {
      runFeed()
    } else {
      // Already reading, at the slower pace it keeps while it only plays.
      Task { await refresh() }
    }
    Task { await syncIfDue() }
  }

  // MARK: Buttons

  func togglePlay() {
    guard !busy else { return }
    switch output {
    case .watch:
      if playerPhase != .idle {
        player.stop()
      } else {
        Task { await startOnWatch() }
      }
    case .phone:
      // Named, so the iPhone plays the station this screen shows even when it
      // listened to another one last.
      tunePhone(in: !phoneOnAir, station: synced ? activeID : nil)
    }
  }

  /// A station tapped in the list: switch to it and tune in, as CarPlay does.
  func select(_ station: WatchStation) {
    let changed = station.id != activeID
    if changed { setActive(station.id) }
    switch output {
    case .watch:
      if changed || playerPhase == .idle { Task { await startOnWatch() } }
    case .phone:
      tunePhone(in: true, station: synced ? station.id : nil)
    }
  }

  /// Moves the audio with the choice: what was playing on one plays on the
  /// other.
  func choose(output next: WatchOutput) {
    guard next != output, !busy else { return }
    let wasOnAir = isOnAir
    if output == .watch { player.stop() }
    output = next
    WatchStore.output = next
    guard wasOnAir else { return }
    switch next {
    case .watch:
      Task { await startOnWatch() }
    case .phone:
      tunePhone(in: true, station: synced ? activeID : nil)
    }
  }

  func like() {
    guard let songId = track?.songId, !liked.contains(songId), !liking else { return }
    liking = true
    let client = client(for: activeID)
    Task {
      defer { liking = false }
      let reply = await client.like(songId: songId)
      if let reply, reply.error == nil, reply.ok == true || reply.alreadyLiked == true {
        liked.insert(songId)
        WKInterfaceDevice.current().play(.success)
      } else {
        notice = reply?.error ?? "Couldn't reach the station."
        WKInterfaceDevice.current().play(.failure)
      }
    }
  }

  /// The request drawer's POST /request and polling (RequestDrawer.tsx).
  func sendRequest(_ text: String) {
    let asked = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !asked.isEmpty, request != .sending, request != .pending else { return }
    request = .sending
    let client = client(for: activeID)
    requestTask?.cancel()
    requestTask = Task {
      let posted: RequestReply
      do {
        posted = try await client.postRequest(text: asked)
      } catch {
        request = .failed("Request failed. Is the station up?")
        return
      }
      guard posted.success == true else {
        request = .failed(
          posted.message ?? posted.error ?? "The station didn't take the request.")
        return
      }
      WKInterfaceDevice.current().play(.success)
      guard let id = posted.requestId else {
        request = .answered(headline: "Got it", detail: posted.ack)
        return
      }
      request = .pending
      let end = Date().addingTimeInterval(Self.requestWait)
      while Date() < end {
        do {
          try await Task.sleep(nanoseconds: UInt64(Self.requestPoll * 1_000_000_000))
        } catch {
          return
        }
        // A poll that fails is asked again; a request the station no longer
        // knows stays as taken.
        let polled: RequestReply?
        do {
          polled = try await client.pollRequest(id: id)
        } catch {
          continue
        }
        guard let polled else { break }
        if polled.status == "resolved" {
          let named = [polled.track?.title, polled.track?.artist].compactMap { $0 }
            .joined(separator: " — ")
          request = .answered(
            headline: requestResultLabel(
              pending: false, outcome: polled.outcome, hasTrack: polled.track != nil),
            detail: polled.ack ?? (named.isEmpty ? nil : named))
          return
        }
        if polled.status == "failed" {
          request = .failed(polled.message ?? "No match — try different words.")
          return
        }
      }
      request = .answered(headline: "On the wire", detail: "The DJ is still on it.")
    }
  }

  func clearRequest() {
    requestTask?.cancel()
    request = .idle
  }

  // MARK: Audio on the iPhone

  private func tunePhone(in turningOn: Bool, station: String?) {
    guard !busy else { return }
    busy = true
    Task {
      defer { busy = false }
      guard await phoneInReach() else {
        notice = "Your iPhone isn't in reach. Switch to Apple Watch to listen here."
        return
      }
      let answer = await link.send(turningOn ? .tuneIn : .tuneOut, station: station)
      if answer.ok {
        phoneOnAir = turningOn
      } else {
        notice = answer.message ?? "SUB/WAVE on your iPhone didn't respond."
      }
    }
  }

  /// The link takes a moment to come up after the app opens, and a tap can
  /// beat it, so "not in reach" is said only once it has had that moment.
  private func phoneInReach() async -> Bool {
    let end = Date().addingTimeInterval(Self.reachWait)
    while !link.isReachable {
      if Date() >= end { return false }
      try? await Task.sleep(nanoseconds: 200_000_000)
    }
    return true
  }

  // MARK: Audio on the watch

  private func startOnWatch() async {
    guard !busy else { return }
    guard !locked else {
      notice = "This station is private. Unlock it in SUB/WAVE on your iPhone first."
      return
    }
    let client = client(for: activeID)
    // AAC first on a station whose feed says it serves it: the same sound in
    // fewer bits, which matters on a watch's cellular link and battery. MP3
    // otherwise, and behind AAC as the mount to fall back to. Chosen when the
    // stream starts and not changed under it, since a reload replays Icecast's
    // burst.
    var formats: [WatchStreamFormat] = servesAAC.contains(activeID) ? [.aac, .mp3] : [.mp3]
    #if DEBUG
      // -subwaveForceAAC asks for the AAC mount whatever the feed says. Against
      // a station with none, it shows the fall back to MP3 (docs/TESTING.md).
      if ProcessInfo.processInfo.arguments.contains("-subwaveForceAAC") { formats = [.aac, .mp3] }
    #endif
    let urls = formats.compactMap(client.streamURL)
    guard !urls.isEmpty else { return }
    busy = true
    defer { busy = false }
    // One stream at a time: the iPhone stops when the watch takes over.
    if phoneOnAir, phoneReachable {
      Task {
        if await link.send(.tuneOut).ok { phoneOnAir = false }
      }
    }
    guard await player.play(urls: urls, headers: client.streamHeaders) else { return }
    pushNowPlaying()
    runFeed()
  }

  private func pushNowPlaying() {
    player.setNowPlaying(
      title: track?.title, artist: track?.artist, station: activeStation.name, artwork: cover)
  }

  // MARK: The station feed

  /// Reads the station every few seconds while the app is on screen, and less
  /// often while it only plays, to keep the system's Now Playing current.
  private func runFeed() {
    guard feedTask == nil else { return }
    feedTask = Task { [weak self] in
      while let self, !Task.isCancelled, self.sceneActive || self.playerPhase != .idle {
        await self.refresh()
        let seconds: UInt64 = self.sceneActive ? 5 : 15
        try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
      }
      self?.feedTask = nil
    }
  }

  private func refresh() async {
    let station = activeID
    let client = client(for: station)
    async let nowPlayingRead = try? await client.nowPlaying()
    async let stateRead = try? await client.state()
    let (nowPlaying, state) = await (nowPlayingRead, stateRead)
    // The listener switched station while this was out.
    guard station == activeID else { return }
    guard let nowPlaying else {
      stationReachable = false
      return
    }
    stationReachable = true
    stationOnline = nowPlaying.streamOnline != false
    show = nowPlaying.activeShow?.name
    if nowPlaying.stream?.aacEnabled == true {
      servesAAC.insert(station)
    } else {
      servesAAC.remove(station)
    }
    if let state {
      locked = state.locked && (secrets[station]?.password ?? "").isEmpty
      if locked, playerPhase != .idle {
        player.stop()
        notice = "This station is private. Unlock it in SUB/WAVE on your iPhone first."
      }
    }

    let live = nowPlaying.nowPlaying
    var heard = live
    if isOnAir, let state {
      // /state's live-edge stamp counts only when it is for the track
      // /now-playing names (src/intents/on-air.ts).
      let stamp =
        live?.title != nil && state.current?.title == live?.title
        ? parseStationDate(state.current?.startedAt) : nil
      heard = heardTrack(
        live: live, previous: state.history?.first, liveStart: stamp,
        lead: streamLead(bufferSeconds: nowPlaying.stream?.bufferSeconds), now: Date())
    }
    if heard != track {
      track = heard
      loadCover(client)
      pushNowPlaying()
    }

    // GET /like speaks for the live-edge track, so it is asked once per track.
    if let liveId = live?.songId, liveId != likeCheckedFor {
      if let status = await client.likeStatus(), station == activeID {
        likeCheckedFor = liveId
        likesOn = status.enabled == true
        if status.liked == true, let songId = status.songId { liked.insert(songId) }
      }
    }
  }

  private func loadCover(_ client: StationClient) {
    coverTask?.cancel()
    cover = nil
    guard let songId = track?.songId else { return }
    coverTask = Task {
      let image = await client.cover(songId: songId)
      guard !Task.isCancelled, track?.songId == songId else { return }
      cover = image
      pushNowPlaying()
    }
  }

  private func setActive(_ id: String) {
    activeID = id
    WatchStore.active = id
    track = nil
    show = nil
    cover = nil
    coverTask?.cancel()
    stationReachable = true
    stationOnline = true
    locked = false
    likesOn = false
    likeCheckedFor = nil
    clearRequest()
    Task { await refresh() }
  }

  private func client(for id: String) -> StationClient {
    StationClient(base: id, secrets: secrets[id] ?? StationSecrets())
  }

  // MARK: The iPhone's stations

  private func apply(context: [String: Any]) {
    guard context[WatchWire.versionKey] as? Int == WatchWire.version else { return }
    let listed = (context[WatchWire.stationsKey] as? [[String: Any]] ?? []).compactMap {
      entry -> WatchStation? in
      guard
        let id = entry[WatchWire.stationIdKey] as? String,
        let name = entry[WatchWire.stationNameKey] as? String
      else { return nil }
      return WatchStation(id: id, name: name)
    }
    let phoneActive = (context[WatchWire.activeKey] as? String).flatMap { $0.isEmpty ? nil : $0 }
    phoneOnAir = context[WatchWire.onAirKey] as? Bool ?? false
    if adopt(listed, phoneActive: phoneActive) {
      Task { await sync() }
    }
  }

  /// Takes the iPhone's list. True when it differs from the one held, which is
  /// when the secrets may be out of date too.
  @discardableResult
  private func adopt(_ listed: [WatchStation], phoneActive: String?) -> Bool {
    let next = listed.isEmpty ? [WatchStation.featured] : listed
    let changed = next != stations || synced == listed.isEmpty
    stations = next
    synced = !listed.isEmpty
    WatchStore.save(stations: listed)

    // A station forgotten on the iPhone leaves the watch, secrets and all.
    let kept = secrets.filter { id, _ in next.contains { $0.id == id } }
    if kept != secrets {
      secrets = kept
      WatchKeychain.save(kept)
    }

    // The watch follows the iPhone's station while the iPhone plays; playing
    // by itself it keeps its own, as long as that is still saved.
    let followed = phoneActive.flatMap { id in next.first { $0.id == id }?.id }
    let own = next.first { $0.id == activeID }?.id
    let wanted = (output == .phone ? followed ?? own : own ?? followed) ?? next[0].id
    if wanted != activeID {
      if playerPhase != .idle { player.stop() }
      setActive(wanted)
    }
    return changed
  }

  private func syncIfDue() async {
    if let lastSync, Date().timeIntervalSince(lastSync) < Self.syncEvery { return }
    await sync()
  }

  /// Asks the iPhone for the stations with their logins and passwords
  /// (src/intents/watch-sync.ts), and files those in the keychain.
  private func sync() async {
    guard link.isReachable, !syncing else { return }
    syncing = true
    defer { syncing = false }
    let answer = await link.send(.sync)
    guard
      answer.ok, let json = answer.message,
      let payload = try? JSONDecoder().decode(WatchSync.self, from: Data(json.utf8)),
      payload.v == WatchSync.version
    else { return }
    lastSync = Date()
    var next: [String: StationSecrets] = [:]
    for station in payload.stations where station.authorization != nil || station.password != nil {
      next[station.id] = StationSecrets(
        authorization: station.authorization, password: station.password)
    }
    if next != secrets {
      secrets = next
      WatchKeychain.save(next)
    }
    adopt(
      payload.stations.map { WatchStation(id: $0.id, name: $0.name) }, phoneActive: payload.active)
  }
}
