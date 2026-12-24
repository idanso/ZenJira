import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Files from Jira that stay on this Mac only as long as they are useful. A file never changes in Jira, so a copy is never old.
struct FileStore {
    /// Loaded before anybody asks: small files, and not too many of them.
    static let small = 1_000_000, ahead = 10_000_000
    /// Pictures up to this size show by themselves. Larger ones wait for a click.
    static let shown = 8_000_000
    /// Files that are kept only for a day.
    static let big = 10_000_000
    static let day: TimeInterval = 86_400

    var directory: URL
    /// All files together. What was looked at longest ago goes first.
    var limit = 300_000_000

    private var files: FileManager { .default }

    /// The name goes to the disk and to other apps, so nothing in it may point somewhere else.
    static func safe(_ name: String) -> String {
        var out = name.map { "/:\\\0\r\n".contains($0) ? "_" : String($0) }.joined()
        while out.hasPrefix(".") { out.removeFirst() }
        if out.utf8.count > 180 {
            let end = (out as NSString).pathExtension
            out = String(out.prefix(60)) + (end.isEmpty || end.count > 12 ? "" : "." + end)
        }
        return out.isEmpty ? "File" : out
    }
    private func folder(_ id: String) -> URL? {
        guard !id.isEmpty, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return nil }
        return directory.appendingPathComponent(id, isDirectory: true)
    }

    /// The copy on this Mac. Asking for it counts as looking at it.
    func find(_ file: Issue.File, now: Date = Date()) -> URL? {
        guard let folder = folder(file.id) else { return nil }
        let url = folder.appendingPathComponent(Self.safe(file.name))
        guard files.fileExists(atPath: url.path) else { return nil }
        try? files.setAttributes([.modificationDate: now], ofItemAtPath: folder.path)
        return url
    }

    func keep(_ temporary: URL, as file: Issue.File) throws -> URL {
        guard let folder = folder(file.id) else { throw JiraError.notFound }
        try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? files.removeItem(at: folder)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(Self.safe(file.name))
        try files.moveItem(at: temporary, to: url)
        try? files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return url
    }

    func remove(_ ids: [String]) { for id in ids { if let folder = folder(id) { try? files.removeItem(at: folder) } } }
    func clear() { try? files.removeItem(at: directory) }

    private func kept() -> [(url: URL, size: Int, used: Date)] {
        let folders = (try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return folders.map { folder in
            let inside = (try? files.contentsOfDirectory(atPath: folder.path)) ?? []
            let size = inside.reduce(0) { $0 + (((try? files.attributesOfItem(atPath: folder.appendingPathComponent($1).path))?[.size] as? NSNumber)?.intValue ?? 0) }
            return (folder, size, (try? files.attributesOfItem(atPath: folder.path))?[.modificationDate] as? Date ?? .distantPast)
        }
    }
    var size: Int { kept().reduce(0) { $0 + $1.size } }

    /// Deletes what nobody looked at for a week, big files after a day, and the oldest when there is too much.
    func sweep(now: Date = Date()) {
        var left = kept().filter { item in
            guard now.timeIntervalSince(item.used) > (item.size >= Self.big ? Self.day : 7 * Self.day) else { return true }
            try? files.removeItem(at: item.url)
            return false
        }.sorted { $0.used < $1.used }
        var total = left.reduce(0) { $0 + $1.size }
        while total > limit, !left.isEmpty {
            let oldest = left.removeFirst()
            try? files.removeItem(at: oldest.url)
            total -= oldest.size
        }
    }

    /// What to load while the person reads: pictures before other files, and only as much as stays unnoticed.
    static func inAdvance(_ all: [Issue.File]) -> [Issue.File] {
        var room = ahead
        return (all.filter(\.isPicture) + all.filter { !$0.isPicture }).filter { f in
            guard f.size <= small, f.size <= room else { return false }
            room -= f.size
            return true
        }
    }
}

extension Issue.File {
    /// A kind of picture that macOS can draw.
    var isPicture: Bool {
        let end = (name as NSString).pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "gif", "webp", "heic", "tif", "tiff", "bmp"].contains(end) || ["image/png", "image/jpeg", "image/gif", "image/webp", "image/heic", "image/tiff", "image/bmp"].contains(type)
    }
}

extension Issue {
    /// The file behind a picture in the text. Jira gives it another id there, so the name decides, and `ids` when several share one.
    func file(for media: Document.Media, ids: [String: String]) -> File? {
        let same = files.filter { $0.name == media.name }
        if same.count == 1 { return same[0] }
        return media.id.isEmpty ? nil : files.first { ids[$0.id] == media.id }
    }
    /// Files to ask Jira about, because their name doesn't settle it.
    func unclear(ids: [String: String]) -> [File] {
        let open = ([description] + comments.map(\.body)).flatMap(\.media).filter { $0.link == nil && file(for: $0, ids: ids) == nil }
        guard !open.isEmpty else { return [] }
        let names = Set(open.map(\.name))
        let same = files.filter { names.contains($0.name) }
        return (same.isEmpty ? files : same).filter { ids[$0.id] == nil }
    }
}

extension JiraClient {
    /// Gets a file. Jira answers with an address at Atlassian's file service that works for a short time. The token doesn't go there.
    func download(_ id: String, ahead: Bool = false) async throws -> (file: URL, mediaID: String?) {
        guard let start = URL(string: site.base + "/rest/api/3/attachment/content/" + Self.escape(id)) else { throw JiraError.notFound }
        var request = signed(start), media: String?
        for _ in 0..<5 {
            #if canImport(Darwin)
            // In Low Data Mode only what the person asks for is loaded.
            request.allowsConstrainedNetworkAccess = !ahead
            #endif
            let (file, response) = try await Self.fetch(request)
            if (300..<400).contains(response.statusCode), let next = Self.next(response, from: request.url) {
                if let file { try? FileManager.default.removeItem(at: file) }
                media = media ?? Self.mediaID(next)
                request = URLRequest(url: next, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
                continue
            }
            if response.statusCode == 200, let file { return (file, media) }
            if let file { try? FileManager.default.removeItem(at: file) }
            switch response.statusCode {
            case 401: throw JiraError.badToken
            case 403: throw JiraError.forbidden("")
            case 404: throw JiraError.notFound
            default: throw JiraError.odd(response.statusCode)
            }
        }
        throw JiraError.odd(310)
    }

    /// The id that a file has inside texts, without loading the file.
    func mediaID(of id: String) async -> String? {
        guard let start = URL(string: site.base + "/rest/api/3/attachment/content/" + Self.escape(id)),
              let (file, response) = try? await Self.fetch(signed(start)) else { return nil }
        if let file { try? FileManager.default.removeItem(at: file) }
        return Self.next(response, from: start).flatMap(Self.mediaID)
    }

    private static func next(_ response: HTTPURLResponse, from: URL?) -> URL? {
        guard let place = response.value(forHTTPHeaderField: "Location"), let next = URL(string: place, relativeTo: from)?.absoluteURL else { return nil }
        return next.scheme == "https" || next.scheme == from?.scheme ? next : nil
    }
    static func mediaID(_ url: URL) -> String? {
        let parts = url.pathComponents
        return parts.firstIndex(of: "file").flatMap { parts.indices.contains($0 + 1) ? parts[$0 + 1] : nil }
    }
}
