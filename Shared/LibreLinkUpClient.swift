import Foundation
import CryptoKit

/// Minimal client for the unofficial LibreLinkUp follower API.
///
/// The API is undocumented and has changed before. The places most likely to
/// need updating are `defaultAppVersion`, the headers in `makeRequest`, and the
/// `Account-Id` hashing.
final class LibreLinkUpClient {
    /// Sent as the `version` header. If the server rejects it (status 920) the
    /// client retries once with the minimum version the server reports and
    /// remembers that value.
    static let defaultAppVersion = "4.16.0"
    static let product = "llu.ios"

    /// Optional hook for diagnostics (used by Tools/llu-check): request, HTTP status, body.
    static var debugLog: ((URLRequest, Int, Data) -> Void)?

    /// Sends a request and returns the answer.
    typealias Transport = (URLRequest) async throws -> (Data, URLResponse)
    private let send: Transport
    private let decoder = JSONDecoder()

    /// Canned answers instead of the real server, for tests. (watchOS ignores
    /// a session's custom URLProtocol classes and goes to the network.)
    init(transport: @escaping Transport) { send = transport }

    init(timeout: TimeInterval = 20) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config)
        send = { try await session.data(for: $0) }
    }

    // MARK: - Session

    struct Session: Codable, Sendable {
        var token: String
        var expires: Date
        var accountId: String
        var region: String?

        var isValid: Bool { expires.timeIntervalSinceNow > 60 }
    }

    func login(email: String, password: String, region: String? = nil, allowRetry: Bool = true) async throws -> Session {
        var request = makeRequest(path: "/llu/auth/login", region: region)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(["email": email, "password": password])

        let (data, response) = try await send(request)
        Self.debugLog?(request, httpStatus(response), data)
        let envelope: Envelope<LoginData>
        do {
            envelope = try decoder.decode(Envelope<LoginData>.self, from: data)
        } catch {
            throw LLUError.unexpectedResponse(httpStatus(response), String(data: data.prefix(300), encoding: .utf8))
        }

        switch envelope.status {
        case 0:
            break
        case 2:
            throw LLUError.badCredentials
        case 4:
            throw LLUError.actionRequired(envelope.data?.step?.type ?? "unknown")
        case 920:
            if allowRetry, let minimum = envelope.data?.minimumVersion {
                AppGroup.defaults.set(minimum, forKey: AppGroup.Keys.appVersionOverride)
                return try await login(email: email, password: password, region: region, allowRetry: false)
            }
            throw LLUError.versionRejected(envelope.data?.minimumVersion)
        default:
            throw LLUError.server(envelope.status, envelope.error?.message)
        }

        guard let payload = envelope.data else { throw LLUError.unexpectedResponse(httpStatus(response), nil) }

        if payload.redirect == true, let newRegion = payload.region, newRegion != region {
            return try await login(email: email, password: password, region: newRegion, allowRetry: allowRetry)
        }

        guard let ticket = payload.authTicket, let user = payload.user else {
            throw LLUError.unexpectedResponse(httpStatus(response), "Missing authTicket")
        }

        return Session(
            token: ticket.token,
            expires: Date(timeIntervalSince1970: ticket.expires),
            accountId: Self.accountId(for: user.id),
            region: region
        )
    }

    /// Since app version 4.11 every authenticated request needs `Account-Id`,
    /// the SHA-256 hex digest of the user id.
    static func accountId(for userId: String) -> String {
        SHA256.hash(data: Data(userId.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Data

    func connections(session: Session) async throws -> [Connection] {
        try await get("/llu/connections", session: session)
    }

    func graph(patientId: String, session: Session) async throws -> Graph {
        try await get("/llu/connections/\(patientId)/graph", session: session)
    }

    // MARK: - Plumbing

    private func get<T: Decodable>(_ path: String, session: Session) async throws -> T {
        var request = makeRequest(path: path, region: session.region)
        request.setValue("Bearer \(session.token)", forHTTPHeaderField: "Authorization")
        request.setValue(session.accountId, forHTTPHeaderField: "Account-Id")

        let (data, response) = try await send(request)
        Self.debugLog?(request, httpStatus(response), data)
        if httpStatus(response) == 401 { throw LLUError.unauthorized }

        if let envelope = try? decoder.decode(Envelope<T>.self, from: data) {
            if envelope.status == 0, let payload = envelope.data { return payload }
            if envelope.status == 401 { throw LLUError.unauthorized }
            throw LLUError.server(envelope.status, envelope.error?.message)
        }
        // Body didn't match T: see whether it's a status-only error body.
        if let status = try? decoder.decode(Envelope<LoginData>.self, from: data) {
            if status.status == 920 { throw LLUError.versionRejected(status.data?.minimumVersion) }
            if status.status == 401 { throw LLUError.unauthorized }
            throw LLUError.server(status.status, status.error?.message)
        }
        throw LLUError.unexpectedResponse(httpStatus(response), String(data: data.prefix(300), encoding: .utf8))
    }

    private func makeRequest(path: String, region: String?) -> URLRequest {
        let host = region.map { "api-\($0).libreview.io" } ?? "api.libreview.io"
        var request = URLRequest(url: URL(string: "https://\(host)\(path)")!)
        let version = AppGroup.defaults.string(forKey: AppGroup.Keys.appVersionOverride) ?? Self.defaultAppVersion
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue(Self.product, forHTTPHeaderField: "product")
        request.setValue(version, forHTTPHeaderField: "version")
        return request
    }

    private func httpStatus(_ response: URLResponse) -> Int {
        (response as? HTTPURLResponse)?.statusCode ?? -1
    }
}

// MARK: - Errors

enum LLUError: LocalizedError {
    case notLoggedIn
    case badCredentials
    case actionRequired(String)
    case versionRejected(String?)
    case unauthorized
    case noConnections
    /// Signed in and following someone, but their sensor has no current reading
    /// (new, warming up or ended).
    case noReadings
    case server(Int, String?)
    case unexpectedResponse(Int, String?)

    var errorDescription: String? {
        switch self {
        case .notLoggedIn: return L("Not signed in.")
        case .badCredentials: return L("Wrong email or password. Use the follower account you invited in the Libre app.")
        case .actionRequired:
            return L("LibreLinkUp needs you to accept new terms. Open the LibreLinkUp phone app, sign in with this account, then try again.")
        case .versionRejected(let minimum):
            return L("LibreLinkUp rejected the app version") + (minimum.map { L(" (needs \($0))") } ?? "") + "."
        case .unauthorized: return L("Session expired.")
        case .noConnections: return L("This account follows nobody yet. In the Libre app, invite this email as a follower. Accept the invite in the LibreLinkUp phone app, then try again.")
        case .noReadings: return L("Signed in, but the sensor has no reading yet. A new sensor takes about an hour to start; an ended one needs replacing. Readings will show here on their own.")
        // Asked too often, or locked after repeated wrong passwords (LibreLinkUp answers 430 to those).
        case .server(429, _), .server(430, _), .unexpectedResponse(429, _), .unexpectedResponse(430, _): return L("Too many tries. Wait a few minutes, then try again.")
        case .server(let code, let message): return L("LibreLinkUp error \(code)") + (message.map { ": \($0)" } ?? "")
        case .unexpectedResponse(let http, _): return L("Unexpected response from LibreLinkUp (HTTP \(http)).")
        }
    }

    /// What to tell the user about a failed sign-in or fetch. The system's own
    /// network texts don't say what to do about it.
    static func message(for error: Error) -> String {
        error is URLError
            ? L("Can't reach LibreLinkUp. Check that the watch has Wi-Fi or your iPhone is nearby, then try again.")
            : error.localizedDescription
    }
}

// MARK: - Wire types

private struct Envelope<T: Decodable>: Decodable {
    let status: Int
    let data: T?
    let error: ErrorBody?

    struct ErrorBody: Decodable { let message: String? }
}

private struct LoginData: Decodable {
    struct User: Decodable { let id: String }
    struct AuthTicket: Decodable { let token: String; let expires: Double }
    struct Step: Decodable { let type: String? }

    let user: User?
    let authTicket: AuthTicket?
    let redirect: Bool?
    let region: String?
    let step: Step?
    let minimumVersion: String?
}

struct LLUMeasurement: Decodable {
    let mgdl: Double
    let trendArrow: Int?
    let factoryTimestamp: String
    let isHigh: Bool?
    let isLow: Bool?

    enum CodingKeys: String, CodingKey {
        case mgdl = "ValueInMgPerDl"
        case trendArrow = "TrendArrow"
        case factoryTimestamp = "FactoryTimestamp"
        case isHigh, isLow
    }

    /// `FactoryTimestamp` is UTC in US format, e.g. "12/8/2026 3:14:15 PM".
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "M/d/yyyy h:mm:ss a"
        return f
    }()

    var reading: GlucoseReading? {
        guard let date = Self.formatter.date(from: factoryTimestamp) else { return nil }
        return GlucoseReading(
            mgdl: mgdl,
            trend: Trend(rawValue: trendArrow ?? 0) ?? .unknown,
            date: date,
            isHigh: isHigh ?? false,
            isLow: isLow ?? false
        )
    }
}

struct Connection: Decodable {
    let patientId: String
    let firstName: String?
    let lastName: String?
    let glucoseMeasurement: LLUMeasurement?
    let targetLow: Double?
    let targetHigh: Double?
    let sensor: LLUSensor?

    var displayName: String {
        [firstName, lastName].compactMap { $0 }.joined(separator: " ")
    }
}

/// `connection.sensor`: `a` = activation (unix seconds), `w` = warm-up minutes,
/// `sn` = serial, `pt` = product type.
struct LLUSensor: Decodable {
    let a: Double?
    let w: Int?
    let sn: String?
    let pt: Int?

    var info: SensorInfo? {
        guard let a, a > 0 else { return nil }
        return SensorInfo(serial: sn, activated: Date(timeIntervalSince1970: a), warmupMinutes: w ?? 60,
                          lifetimeDays: UserSettings.sensorDays)
    }
}

struct Graph: Decodable {
    let connection: Connection
    let graphData: [LLUMeasurement]

    enum CodingKeys: String, CodingKey { case connection, graphData }

    /// Someone without readings may come without a history.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        connection = try values.decode(Connection.self, forKey: .connection)
        graphData = try values.decodeIfPresent([LLUMeasurement].self, forKey: .graphData) ?? []
    }
}
