import Foundation
import WatchConnectivity

// The watch's end of the link to the iPhone app. The other end is
// targets/watch/_shared/SubwaveWatchLink.swift; the keys are WatchWire.

/// The iPhone's answer to a message.
struct PhoneAnswer {
  let ok: Bool
  let message: String?
}

final class PhoneLink: NSObject, WCSessionDelegate {
  /// The latest application context. Called on the main queue.
  var onContext: (([String: Any]) -> Void)?
  /// Called on the main queue.
  var onReachability: ((Bool) -> Void)?

  func activate() {
    guard WCSession.isSupported() else { return }
    WCSession.default.delegate = self
    WCSession.default.activate()
  }

  /// The iPhone app can be reached now: in range, and running or launchable.
  var isReachable: Bool {
    WCSession.default.activationState == .activated && WCSession.default.isReachable
  }

  /// Sends `command` and waits for the iPhone's answer. The iPhone gives JS up
  /// to 20 s (SubwaveIntentBridge), then answers that it didn't respond.
  func send(_ command: WatchWire.Command, station: String? = nil) async -> PhoneAnswer {
    guard isReachable else {
      return PhoneAnswer(ok: false, message: "Your iPhone isn't in reach.")
    }
    var message: [String: Any] = [WatchWire.commandKey: command.rawValue]
    if let station { message[WatchWire.stationKey] = station }
    return await withCheckedContinuation { continuation in
      WCSession.default.sendMessage(
        message,
        replyHandler: { reply in
          continuation.resume(
            returning: PhoneAnswer(
              ok: reply[WatchWire.okKey] as? Bool ?? false,
              message: reply[WatchWire.messageKey] as? String))
        },
        errorHandler: { _ in
          continuation.resume(
            returning: PhoneAnswer(ok: false, message: "Couldn't reach SUB/WAVE on your iPhone."))
        })
    }
  }

  // MARK: WCSessionDelegate

  func session(
    _ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    let context = session.receivedApplicationContext
    let reachable = session.isReachable
    DispatchQueue.main.async {
      if !context.isEmpty { self.onContext?(context) }
      self.onReachability?(reachable)
    }
  }

  func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any])
  {
    DispatchQueue.main.async { self.onContext?(applicationContext) }
  }

  func sessionReachabilityDidChange(_ session: WCSession) {
    let reachable = session.isReachable
    DispatchQueue.main.async { self.onReachability?(reachable) }
  }
}
