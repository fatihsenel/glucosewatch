import Foundation

/// Links from complications into a page of the app: glucosewatch://page/<n>.
enum DeepLink {
    static let scheme = "glucosewatch"
    static let pages = 0...3

    static let hero = page(0)
    static let history = page(1)
    static let stats = page(2)

    static func page(_ n: Int) -> URL {
        URL(string: "\(scheme)://page/\(n)")!
    }

    /// The page a link asks for, or nil for anything that isn't ours.
    static func page(from url: URL) -> Int? {
        guard url.scheme?.lowercased() == scheme, url.host?.lowercased() == "page",
              let n = Int(url.lastPathComponent), pages.contains(n) else { return nil }
        return n
    }
}
