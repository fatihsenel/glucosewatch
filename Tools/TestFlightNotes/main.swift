// Sets a TestFlight build's "What to test" through the App Store Connect API,
// after waiting for the build to finish processing. Tools/release runs it.
//
//   testflight-notes <bundle id> <version> <build> <notes file>
//
// Needs an App Store Connect API key (App Store Connect → Users and Access →
// Integrations → Team Keys, role App Manager), given by environment only:
//   ASC_KEY_ID      the key's ID
//   ASC_ISSUER_ID   the issuer ID shown above the keys
//   ASC_KEY_PATH    path to the downloaded AuthKey_XXXX.p8 (keep it out of the repo)
import CryptoKit
import Foundation

@main
struct TestFlightNotes {
    static func main() async {
        let args = CommandLine.arguments
        guard args.count == 5 else {
            fail("usage: testflight-notes <bundle id> <version> <build> <notes file>")
        }
        let env = ProcessInfo.processInfo.environment
        guard let keyID = env["ASC_KEY_ID"], let issuer = env["ASC_ISSUER_ID"], let keyPath = env["ASC_KEY_PATH"] else {
            fail("Set ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_PATH.")
        }
        do {
            let pem = try String(contentsOfFile: (keyPath as NSString).expandingTildeInPath, encoding: .utf8)
            let api = API(key: try P256.Signing.PrivateKey(pemRepresentation: pem), keyID: keyID, issuer: issuer)
            // TestFlight's field holds up to 4000 characters.
            let notes = String(try String(contentsOfFile: args[4], encoding: .utf8).prefix(4000))
            try await run(api, bundleID: args[1], version: args[2], build: args[3], notes: notes)
        } catch {
            fail("\(error)")
        }
    }

    static func run(_ api: API, bundleID: String, version: String, build: String, notes: String) async throws {
        let apps = try await api.get("/v1/apps", ["filter[bundleId]": bundleID, "fields[apps]": "bundleId"])
        guard let appID = apps.list.first?["id"] as? String else { throw Failure("No app with bundle ID \(bundleID)") }

        // Processing usually takes 5–20 minutes; the build may not be listed at first.
        var buildID: String?
        let deadline = Date.now.addingTimeInterval(45 * 60)
        while Date.now < deadline {
            let builds = try await api.get("/v1/builds", [
                "filter[app]": appID, "filter[version]": build,
                "filter[preReleaseVersion.version]": version, "fields[builds]": "processingState",
            ])
            if let b = builds.list.first, let id = b["id"] as? String {
                let state = (b["attributes"] as? [String: Any])?["processingState"] as? String ?? "?"
                if state == "VALID" { buildID = id; break }
                if state == "FAILED" || state == "INVALID" { throw Failure("Build \(build) processing \(state)") }
                print("  build \(build): \(state.lowercased())…")
            } else {
                print("  build \(build): not listed yet…")
            }
            try await Task.sleep(for: .seconds(30))
        }
        guard let buildID else { throw Failure("Build \(build) still processing after 45 min") }

        let existing = try await api.get("/v1/builds/\(buildID)/betaBuildLocalizations", [:]).list
        if let loc = existing.first(where: { ($0["attributes"] as? [String: Any])?["locale"] as? String == "en-US" }) ?? existing.first,
           let locID = loc["id"] as? String {
            _ = try await api.send("PATCH", "/v1/betaBuildLocalizations/\(locID)", [
                "data": ["type": "betaBuildLocalizations", "id": locID, "attributes": ["whatsNew": notes]],
            ])
        } else {
            _ = try await api.send("POST", "/v1/betaBuildLocalizations", [
                "data": [
                    "type": "betaBuildLocalizations",
                    "attributes": ["locale": "en-US", "whatsNew": notes],
                    "relationships": ["build": ["data": ["type": "builds", "id": buildID]]],
                ],
            ])
        }
        print("What to test set for build \(build).")
    }

    static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }
}

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

struct API {
    let key: P256.Signing.PrivateKey
    let keyID: String
    let issuer: String

    /// A short-lived ES256 token, made fresh per request.
    private func token() throws -> String {
        func b64(_ d: Data) -> String {
            d.base64EncodedString().replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        let now = Int(Date.now.timeIntervalSince1970)
        let header = try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": keyID, "typ": "JWT"])
        let claims = try JSONSerialization.data(withJSONObject: [
            "iss": issuer, "iat": now, "exp": now + 15 * 60, "aud": "appstoreconnect-v1",
        ])
        let input = b64(header) + "." + b64(claims)
        let signature = try key.signature(for: Data(input.utf8)).rawRepresentation
        return input + "." + b64(signature)
    }

    func get(_ path: String, _ query: [String: String]) async throws -> Response {
        var parts = URLComponents(string: "https://api.appstoreconnect.apple.com" + path)!
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        return try await request("GET", parts.url!, body: nil)
    }

    func send(_ method: String, _ path: String, _ body: [String: Any]) async throws -> Response {
        try await request(method, URL(string: "https://api.appstoreconnect.apple.com" + path)!,
                          body: try JSONSerialization.data(withJSONObject: body))
    }

    private func request(_ method: String, _ url: URL, body: Data?) async throws -> Response {
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.setValue("Bearer \(try token())", forHTTPHeaderField: "Authorization")
        if let body {
            r.httpBody = body
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            // Apple's error titles only; never the request (it carries the token).
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let titles = (json?["errors"] as? [[String: Any]])?.compactMap { $0["detail"] as? String ?? $0["title"] as? String }
            throw Failure("App Store Connect \(method) \(url.path) → \(status) \(titles?.joined(separator: "; ") ?? "")")
        }
        return Response(json: data.isEmpty ? nil : try JSONSerialization.jsonObject(with: data))
    }
}

struct Response {
    let json: Any?
    var list: [[String: Any]] { (json as? [String: Any])?["data"] as? [[String: Any]] ?? [] }
}
