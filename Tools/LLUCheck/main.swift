import Foundation

// Runs the app's LibreLinkUp client against the real API, step by step.
// Credentials come from LLU_EMAIL / LLU_PASSWORD and are never written to disk.
// LLU_DEBUG=1 prints every response body (auth token redacted).

let env = ProcessInfo.processInfo.environment
guard let email = env["LLU_EMAIL"], !email.isEmpty,
      let password = env["LLU_PASSWORD"], !password.isEmpty else {
    print("""
    Usage:
      LLU_EMAIL='follower@example.com' LLU_PASSWORD='…' Tools/llu-check
    Optional: LLU_DEBUG=1 to print every response body.
    """)
    exit(2)
}
let verbose = env["LLU_DEBUG"] == "1"

func redact(_ body: String) -> String {
    body.replacingOccurrences(of: #""token"\s*:\s*"[^"]*""#, with: #""token":"<redacted>""#, options: .regularExpression)
}

LibreLinkUpClient.debugLog = { request, status, data in
    let method = request.httpMethod ?? "GET"
    let host = request.url?.host ?? "?"
    let path = request.url?.path ?? "?"
    let version = request.value(forHTTPHeaderField: "version") ?? "?"
    print("  → \(method) \(host)\(path)  [version \(version)]  HTTP \(status)")
    let body = String(data: data, encoding: .utf8) ?? "<\(data.count) bytes>"
    let apiStatus = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["status"] as? Int
    if verbose || status != 200 || (apiStatus != nil && apiStatus != 0) {
        print("    body: \(redact(String(body.prefix(1500))))")
    }
}

func fail(_ step: String, _ error: Error) -> Never {
    print("\n✗ \(step) failed: \(error.localizedDescription)")
    if case LLUError.unexpectedResponse(_, let body?) = error { print("  raw: \(redact(body))") }
    exit(1)
}

let client = LibreLinkUpClient()
let time = DateFormatter()
time.dateStyle = .short
time.timeStyle = .medium

print("1. Login")
let session: LibreLinkUpClient.Session
do {
    session = try await client.login(email: email, password: password)
} catch { fail("Login", error) }
print("  ✓ region: \(session.region ?? "default (api.libreview.io)"), token expires \(time.string(from: session.expires))")

print("\n2. Connections")
let connections: [Connection]
do {
    connections = try await client.connections(session: session)
} catch { fail("Connections", error) }
guard !connections.isEmpty else { fail("Connections", LLUError.noConnections) }
for c in connections {
    let m = c.glucoseMeasurement
    print("  ✓ \(c.displayName) (patientId \(c.patientId.prefix(8))…) target \(Int(c.targetLow ?? 0))–\(Int(c.targetHigh ?? 0))")
    if let m {
        if let r = m.reading {
            print("    latest: \(Int(r.mgdl)) mg/dL \(r.trend.arrow) at \(time.string(from: r.date)) (\(Int(Date.now.timeIntervalSince(r.date) / 60)) min ago)")
        } else {
            print("    ⚠︎ couldn't parse FactoryTimestamp \"\(m.factoryTimestamp)\"")
        }
    }
}

print("\n3. Graph for \(connections[0].displayName)")
do {
    let graph = try await client.graph(patientId: connections[0].patientId, session: session)
    let readings = graph.graphData.compactMap(\.reading)
    print("  ✓ \(graph.graphData.count) history points, \(readings.count) parsed")
    if let first = readings.first, let last = readings.last {
        print("    \(time.string(from: first.date)) → \(time.string(from: last.date))")
    }
} catch { fail("Graph", error) }

print("\nAll steps passed. The watch app should sign in with this account.")
