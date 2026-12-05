import Foundation
import UIKit

// The watch's own reads and writes of a station: the Swift twin of the parts
// of src/lib/api.ts the watch uses. The rules that file keeps hold here too:
//   - Every request sends the Station login as a header (loginHeaders), since
//     nothing reads URL userinfo.
//   - The station password is not the login: it rides the stream as `?auth=`
//     (withStreamAuth), and no request here checks or changes it. The iPhone
//     owns POST /station-auth and its rate limit.
//   - Nothing probes the stream, which would count a phantom listener.

/// A track as /now-playing and /state name one.
struct WatchTrack: Decodable, Equatable {
  var title: String?
  var artist: String?
  var songId: String?

  private enum CodingKeys: String, CodingKey {
    case title, artist
    case songId = "subsonic_id"
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    title = c.lenient(.title)
    artist = c.lenient(.artist)
    songId = c.lenient(.songId)
  }
}

struct NowPlayingReply: Decodable {
  struct Stream: Decodable {
    var bufferSeconds: Double?
    /// The station also serves the AAC mount. Absent on an older controller.
    var aacEnabled: Bool?
    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      bufferSeconds = c.lenient(.bufferSeconds)
      aacEnabled = c.lenient(.aacEnabled)
    }
    private enum CodingKeys: String, CodingKey { case bufferSeconds, aacEnabled }
  }

  struct Show: Decodable {
    var name: String?
    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      name = c.lenient(.name)
    }
    private enum CodingKeys: String, CodingKey { case name }
  }

  var nowPlaying: WatchTrack?
  var streamOnline: Bool?
  var stream: Stream?
  var activeShow: Show?

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    nowPlaying = c.lenient(.nowPlaying)
    streamOnline = c.lenient(.streamOnline)
    stream = c.lenient(.stream)
    activeShow = c.lenient(.activeShow)
  }

  private enum CodingKeys: String, CodingKey {
    case nowPlaying, streamOnline, stream, activeShow
  }
}

struct StateReply: Decodable {
  struct Current: Decodable {
    var title: String?
    var startedAt: String?
    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      title = c.lenient(.title)
      startedAt = c.lenient(.startedAt)
    }
    private enum CodingKeys: String, CodingKey { case title, startedAt }
  }

  struct Privacy: Decodable {
    var privatePlayer: Bool?
    var listenerAuth: Bool?
    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      privatePlayer = c.lenient(.privatePlayer)
      listenerAuth = c.lenient(.listenerAuth)
    }
    private enum CodingKeys: String, CodingKey { case privatePlayer, listenerAuth }
  }

  var current: Current?
  var history: [WatchTrack]?
  var privacy: Privacy?

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    current = c.lenient(.current)
    history = c.lenient(.history)
    privacy = c.lenient(.privacy)
  }

  private enum CodingKeys: String, CodingKey { case current, history, privacy }

  /// stationLockRequired in src/lib/station-password.ts.
  var locked: Bool {
    privacy?.privatePlayer == true || privacy?.listenerAuth == true
  }
}

/// POST /like. An error status (403 off, 409 stale, 429 throttled) still
/// carries a body, with `error`.
struct LikeReply: Decodable {
  var ok: Bool?
  var alreadyLiked: Bool?
  var error: String?

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    ok = c.lenient(.ok)
    alreadyLiked = c.lenient(.alreadyLiked)
    error = c.lenient(.error)
  }

  private enum CodingKeys: String, CodingKey { case ok, alreadyLiked, error }
}

/// GET /like: the liked state of the track on air at the live edge.
struct LikeStatusReply: Decodable {
  var enabled: Bool?
  var songId: String?
  var liked: Bool?

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    enabled = c.lenient(.enabled)
    songId = c.lenient(.songId)
    liked = c.lenient(.liked)
  }

  private enum CodingKeys: String, CodingKey { case enabled, songId, liked }
}

/// POST /request and GET /request/:id.
struct RequestReply: Decodable {
  var success: Bool?
  var pending: Bool?
  var outcome: String?
  var ack: String?
  var track: WatchTrack?
  var requestId: String?
  var message: String?
  var error: String?
  var status: String?

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    success = c.lenient(.success)
    pending = c.lenient(.pending)
    outcome = c.lenient(.outcome)
    ack = c.lenient(.ack)
    track = c.lenient(.track)
    requestId = c.lenient(.requestId)
    message = c.lenient(.message)
    error = c.lenient(.error)
    status = c.lenient(.status)
  }

  private enum CodingKeys: String, CodingKey {
    case success, pending, outcome, ack, track, requestId, message, error, status
  }
}

extension KeyedDecodingContainer {
  /// A field of the wrong type reads as absent instead of failing the whole
  /// reply: stations run many controller versions.
  func lenient<T: Decodable>(_ key: Key) -> T? {
    (try? decodeIfPresent(T.self, forKey: key)) ?? nil
  }
}

/// The mounts AVPlayer can play: the two streamFormat.ts allows on iOS. Opus
/// and FLAC come in Ogg, which AVPlayer cannot demux.
enum WatchStreamFormat: String {
  /// Served by every station.
  case mp3
  /// Fewer bits for the same sound, which is what a watch on cellular wants.
  /// Only on a station whose feed says it serves it.
  case aac
}

struct StationClient {
  let base: String
  let secrets: StationSecrets

  /// FETCH_TIMEOUT_MS in src/lib/api.ts for the headers, and the same again
  /// for the body.
  private static let session: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 8
    config.timeoutIntervalForResource = 16
    config.waitsForConnectivity = false
    return URLSession(configuration: config)
  }()

  private func request(_ path: String, method: String = "GET", json: [String: String]? = nil)
    -> URLRequest?
  {
    guard let url = URL(string: "\(base)/api\(path)") else { return nil }
    var request = URLRequest(url: url)
    request.httpMethod = method
    request.cachePolicy = .reloadIgnoringLocalCacheData
    if let authorization = secrets.authorization {
      request.setValue(authorization, forHTTPHeaderField: "Authorization")
    }
    if let json {
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = try? JSONEncoder().encode(json)
    }
    return request
  }

  private func send(_ request: URLRequest?) async throws -> (Data, HTTPURLResponse) {
    guard let request else { throw URLError(.badURL) }
    let (data, response) = try await Self.session.data(for: request)
    guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    return (data, http)
  }

  private func get<T: Decodable>(_ path: String) async throws -> T {
    let (data, http) = try await send(request(path))
    guard (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
    return try JSONDecoder().decode(T.self, from: data)
  }

  func nowPlaying() async throws -> NowPlayingReply { try await get("/now-playing") }

  func state() async throws -> StateReply { try await get("/state") }

  /// Nil when no answer could be read.
  func likeStatus() async -> LikeStatusReply? { try? await get("/like") }

  /// `songId` is what the listener is hearing; the controller refuses a stale
  /// tap. Nil when no answer could be read.
  func like(songId: String) async -> LikeReply? {
    guard
      let (data, _) = try? await send(request("/like", method: "POST", json: ["songId": songId]))
    else { return nil }
    return try? JSONDecoder().decode(LikeReply.self, from: data)
  }

  func postRequest(text: String) async throws -> RequestReply {
    let (data, _) = try await send(request("/request", method: "POST", json: ["text": text]))
    return try JSONDecoder().decode(RequestReply.self, from: data)
  }

  /// Nil for a request the station no longer knows (404).
  func pollRequest(id: String) async throws -> RequestReply? {
    let escaped = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
    let (data, http) = try await send(request("/request/\(escaped)"))
    if http.statusCode == 404 { return nil }
    return try JSONDecoder().decode(RequestReply.self, from: data)
  }

  func cover(songId: String) async -> UIImage? {
    let escaped = songId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? songId
    guard
      let (data, http) = try? await send(request("/cover/\(escaped)")),
      (200..<300).contains(http.statusCode)
    else { return nil }
    return UIImage(data: data)
  }

  /// A mount, with the station password as `?auth=` when there is one.
  func streamURL(_ format: WatchStreamFormat) -> URL? {
    var address = "\(base)/stream.\(format.rawValue)"
    if let password = secrets.password, !password.isEmpty {
      var allowed = CharacterSet.alphanumerics
      allowed.insert(charactersIn: "-_.~")
      let escaped = password.addingPercentEncoding(withAllowedCharacters: allowed) ?? password
      address += "?auth=\(escaped)"
    }
    return URL(string: address)
  }

  /// AVPlayer drops URL userinfo, so the login travels as a header.
  var streamHeaders: [String: String] {
    secrets.authorization.map { ["Authorization": $0] } ?? [:]
  }
}

/// requestResultLabel in src/lib/request-outcome.ts.
func requestResultLabel(pending: Bool, outcome: String?, hasTrack: Bool) -> String {
  if pending { return "On the wire" }
  switch outcome {
  case "cooldown": return "Played recently"
  case "already-queued": return "Already playing or queued"
  case "substituted": return "Alternative queued"
  default: return hasTrack ? "Queued" : "Answered"
  }
}

/// heardTrack in src/lib/heard-track.ts: the station reports the live edge and
/// the stream reaches a listener `lead` later, so for that long after a change
/// they still hear the previous track.
func heardTrack(
  live: WatchTrack?, previous: WatchTrack?, liveStart: Date?, lead: TimeInterval, now: Date
) -> WatchTrack? {
  guard let liveStart else { return live }
  return now < liveStart.addingTimeInterval(lead) ? (previous ?? live) : live
}

/// leadMsFrom in src/lib/heard-track.ts: clamped to a minute so a bad value
/// cannot park the clock.
func streamLead(bufferSeconds: Double?) -> TimeInterval {
  guard let bufferSeconds, bufferSeconds.isFinite else { return 0 }
  return min(max(bufferSeconds, 0), 60)
}

func parseStationDate(_ text: String?) -> Date? {
  guard let text else { return nil }
  let fractional = ISO8601DateFormatter()
  fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
  return fractional.date(from: text) ?? ISO8601DateFormatter().date(from: text)
}
