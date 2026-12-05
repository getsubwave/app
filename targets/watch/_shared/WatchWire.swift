import Foundation

// What the iPhone app and the watch app say to each other over
// WatchConnectivity. This file compiles into both (targets/watch/_shared), so
// the keys cannot drift; the two ends are SubwaveWatchLink.swift (iPhone) and
// PhoneLink.swift (watch).
//
// Two channels:
//   - The application context, iPhone to watch: the saved stations by name and
//     credential-free base, which one is active, and whether the iPhone is on
//     air. The same list Siri and CarPlay get, with no login or password in
//     it, because the system keeps a context on disk on both devices.
//   - Messages, watch to iPhone, each answered: tune in, tune out, and sync,
//     whose answer carries the logins and station passwords. A message is
//     held in memory only, and the watch files the answer in its keychain.
enum WatchWire {
  static let version = 1

  // Application context.
  static let versionKey = "v"
  static let activeKey = "active"
  static let stationsKey = "stations"
  static let onAirKey = "onAir"
  static let stationIdKey = "id"
  static let stationNameKey = "name"

  // Messages and their answers.
  static let commandKey = "cmd"
  static let stationKey = "station"
  static let okKey = "ok"
  static let messageKey = "message"

  enum Command: String {
    /// Answered with the JSON src/intents/watch-sync.ts builds.
    case sync
    /// Tune the iPhone in: to `station` (a saved station's base) when the
    /// message names one, else to the station listened to last.
    case tuneIn
    case tuneOut
  }
}
