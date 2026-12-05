// The iPhone's end of the watch link. App target only: this folder compiles
// into the watch app too, where none of it exists.
#if os(iOS)
import Foundation
import UIKit
import WatchConnectivity

// Swift carries, JS decides, as for Siri and CarPlay. The watch's tune-in,
// tune-out and sync go to JS through the same bridge an App Intent uses
// (SubwaveIntentBridge), so a tune-in from the wrist is src/intents/tune.ts
// like any other: handed to the mounted player when there is one, and through
// stream-recovery.ts (CLAUDE.md). Station logins and passwords pass through
// here only inside a sync's answer, never stored and never in the context.
//
// Started at launch by modules/watch-link, a pod that cannot see this class
// and so reaches it by its Objective-C name. A watch can launch the app into
// the background to deliver a message, and the session must have its delegate
// by the end of launch to hear it.
@objc(SubwaveWatchLink)
final class WatchLink: NSObject, WCSessionDelegate {
  private static let shared = WatchLink()
  private var observers: [NSObjectProtocol] = []

  @objc static func start() {
    shared.activate()
  }

  private func activate() {
    guard WCSession.isSupported(), observers.isEmpty else { return }
    let center = NotificationCenter.default
    for name in [savedStationsChanged, OnAirFlag.changed] {
      observers.append(
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
          self?.pushContext()
        })
    }
    let session = WCSession.default
    session.delegate = self
    session.activate()
  }

  /// The stations and the on-air flag as the app last wrote them for Siri and
  /// CarPlay. The system delivers only the latest context, and drops one equal
  /// to the last, so this is safe to call on every change.
  private func pushContext() {
    let session = WCSession.default
    guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled
    else { return }
    let saved = SavedStations.load()
    let context: [String: Any] = [
      WatchWire.versionKey: WatchWire.version,
      WatchWire.activeKey: saved.active ?? "",
      WatchWire.stationsKey: saved.stations.map {
        [WatchWire.stationIdKey: $0.id, WatchWire.stationNameKey: $0.name]
      },
      WatchWire.onAirKey: OnAirFlag.isOn,
    ]
    try? session.updateApplicationContext(context)
  }

  // MARK: WCSessionDelegate

  func session(
    _ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    DispatchQueue.main.async { self.pushContext() }
  }

  func sessionDidBecomeInactive(_ session: WCSession) {}

  /// The listener switched to another watch: the session has to be activated
  /// again for the new one.
  func sessionDidDeactivate(_ session: WCSession) {
    session.activate()
  }

  /// The watch app was installed, or a watch paired, after this app launched.
  func sessionWatchStateDidChange(_ session: WCSession) {
    DispatchQueue.main.async { self.pushContext() }
  }

  func session(
    _ session: WCSession, didReceiveMessage message: [String: Any],
    replyHandler: @escaping ([String: Any]) -> Void
  ) {
    guard
      let raw = message[WatchWire.commandKey] as? String,
      let command = WatchWire.Command(rawValue: raw)
    else {
      // A watch app newer than this iPhone app.
      replyHandler([
        WatchWire.okKey: false, WatchWire.messageKey: "Update SUB/WAVE on your iPhone.",
      ])
      return
    }
    let station = message[WatchWire.stationKey] as? String
    Task { @MainActor in
      Self.bootReactIfNeeded()
      do {
        let answer: String?
        switch command {
        case .sync:
          answer = try await SubwaveIntentBridge.perform(.watchSync)
        case .tuneIn:
          answer = try await SubwaveIntentBridge.perform(
            .tuneIn, station.map { ["station": $0] } ?? [:])
        case .tuneOut:
          answer = try await SubwaveIntentBridge.perform(.tuneOut)
        }
        var reply: [String: Any] = [WatchWire.okKey: true]
        if let answer { reply[WatchWire.messageKey] = answer }
        replyHandler(reply)
      } catch {
        let said = (error as? SubwaveIntentError)?.message
        replyHandler([
          WatchWire.okKey: false,
          WatchWire.messageKey: said ?? "SUB/WAVE on your iPhone didn't respond.",
        ])
      }
    }
  }

  /// A message can launch the app with no screen, and under the scene life
  /// cycle React Native starts only when a window scene connects. ReactBoot
  /// (SubwaveCarPlay.swift) starts it without one, which is safe only while the
  /// phone's scene delegate is the one that adopts that window instead of
  /// starting a second React Native: the CarPlay build's (plugins/withCarPlay.js).
  /// Without it nothing is started here, and a message that finds no JS gets
  /// the bridge's "didn't respond" after its ack window.
  @MainActor
  private static func bootReactIfNeeded() {
    guard
      let manifest = Bundle.main.object(forInfoDictionaryKey: "UIApplicationSceneManifest")
        as? [String: Any],
      let roles = manifest["UISceneConfigurations"] as? [String: Any],
      let phone = roles["UIWindowSceneSessionRoleApplication"] as? [[String: Any]],
      phone.first?["UISceneDelegateClassName"] as? String == "SubwavePhoneSceneDelegate"
    else { return }
    ReactBoot.startIfNeeded()
  }
}
#endif
