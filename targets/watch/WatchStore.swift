import Foundation
import Security

// What the watch keeps between launches: the saved stations (names and
// credential-free bases, in UserDefaults) and, apart from them, each station's
// login and password (in the keychain). Both come from the iPhone; nothing is
// typed on the watch.

/// A saved station, as the iPhone names it for Siri and CarPlay too.
struct WatchStation: Codable, Identifiable, Equatable {
  /// The credential-free base URL.
  let id: String
  let name: String

  /// The station the iPhone app opens on. Used until the iPhone has synced a
  /// list, so the watch app plays something the first time it is opened.
  /// Matches app.json's extra.featuredStation (npm test checks).
  static let featured = WatchStation(id: "https://www.getsubwave.com", name: "SUB/WAVE")
}

/// What a station asks of a request: the Station login as its `Authorization`
/// header, and the station password, which rides the stream as `?auth=`.
struct StationSecrets: Codable, Equatable {
  var authorization: String?
  var password: String?
}

/// A sync's answer from the iPhone (src/intents/watch-sync.ts).
struct WatchSync: Decodable {
  static let version = 1

  struct Station: Decodable {
    let id: String
    let name: String
    let authorization: String?
    let password: String?
  }

  let v: Int
  let active: String?
  let stations: [Station]
}

/// Where the audio plays.
enum WatchOutput: String {
  /// On the iPhone, asked over WatchConnectivity.
  case phone
  /// On the watch itself, with no phone needed.
  case watch
}

enum WatchStore {
  private static let stationsKey = "subwave.watch.stations"
  private static let activeKey = "subwave.watch.active"
  private static let outputKey = "subwave.watch.output"

  static func loadStations() -> [WatchStation] {
    guard
      let data = UserDefaults.standard.data(forKey: stationsKey),
      let stations = try? JSONDecoder().decode([WatchStation].self, from: data)
    else { return [] }
    return stations
  }

  static func save(stations: [WatchStation]) {
    UserDefaults.standard.set(try? JSONEncoder().encode(stations), forKey: stationsKey)
  }

  static var active: String? {
    get { UserDefaults.standard.string(forKey: activeKey) }
    set { UserDefaults.standard.set(newValue, forKey: activeKey) }
  }

  /// Nil until the listener has chosen one.
  static var output: WatchOutput? {
    get { UserDefaults.standard.string(forKey: outputKey).flatMap(WatchOutput.init) }
    set { UserDefaults.standard.set(newValue?.rawValue, forKey: outputKey) }
  }
}

/// Every station's secrets as one keychain item, replaced whole on each sync,
/// so a station forgotten on the iPhone leaves the watch too.
enum WatchKeychain {
  private static let service = "com.getsubwave.app.watch"
  private static let account = "station-secrets"

  private static var query: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
  }

  static func load() -> [String: StationSecrets] {
    var read = query
    read[kSecReturnData as String] = true
    read[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    guard
      SecItemCopyMatching(read as CFDictionary, &item) == errSecSuccess,
      let data = item as? Data,
      let secrets = try? JSONDecoder().decode([String: StationSecrets].self, from: data)
    else { return [:] }
    return secrets
  }

  static func save(_ secrets: [String: StationSecrets]) {
    SecItemDelete(query as CFDictionary)
    guard !secrets.isEmpty, let data = try? JSONEncoder().encode(secrets) else { return }
    var add = query
    add[kSecValueData as String] = data
    // Readable while the watch is locked after its first unlock, so a stream
    // playing in the background can reload; never synced to another device.
    add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    SecItemAdd(add as CFDictionary, nil)
  }
}
