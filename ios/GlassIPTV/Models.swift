import Foundation

struct Channel: Codable, Hashable, Identifiable {
    var name: String
    var url: String
    var logo: String = ""
    var ref: String = ""
    var ua: String = ""
    var id: String { url }

    // اسم العرض: نشيل أي شي بين أقواس (1080p) أو [Not 24/7] مثل نسخة الأندرويد
    var cleanName: String {
        var s = name
        s = s.replacingOccurrences(of: "\\s*(\\([^)]*\\)|\\[[^\\]]*\\])",
                                   with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? name : s
    }
}

struct Playlist: Codable, Hashable, Identifiable {
    var url: String
    var name: String = ""
    var id: String { url }
    var label: String {
        if !name.trimmingCharacters(in: .whitespaces).isEmpty { return name }
        var last = url.split(separator: "/").last.map(String.init) ?? "قائمة"
        last = last.split(separator: "?").first.map(String.init) ?? last
        if last.hasSuffix(".m3u") { last = String(last.dropLast(4)) }
        if last.hasSuffix(".m3u8") { last = String(last.dropLast(5)) }
        return last.isEmpty ? "قائمة" : last
    }
}

enum SortMode: Int, CaseIterable {
    case alphabetical = 0
    case mostPlayed = 1
    case favoritesFirst = 2
    var title: String {
        switch self {
        case .alphabetical: return "أبجدي (A-Z)"
        case .mostPlayed: return "الأكثر تشغيلاً"
        case .favoritesFirst: return "المفضلة أولاً"
        }
    }
}

enum AppearanceMode: Int, CaseIterable {
    case system = 0
    case light = 1
    case dark = 2
    var title: String {
        switch self {
        case .system: return "حسب النظام"
        case .light: return "فاتح"
        case .dark: return "داكن"
        }
    }
}

@MainActor
final class Store: ObservableObject {
    static let defaultPlaylist = "https://iptv-org.github.io/iptv/languages/ara.m3u"

    @Published var playlists: [Playlist] { didSet { save(playlists, "playlists") } }
    @Published var favorites: [Channel] { didSet { save(favorites, "favorites") } }
    @Published var counts: [String: Int] { didSet { save(counts, "counts") } }
    @Published var sorts: [String: Int] { didSet { save(sorts, "sorts") } }
    @Published var appearance: AppearanceMode {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "appearance") }
    }
    @Published var haptics: Bool {
        didSet { UserDefaults.standard.set(haptics, forKey: "haptics") }
    }
    @Published var pipAuto: Bool {
        didSet { UserDefaults.standard.set(pipAuto, forKey: "pipAuto") }
    }

    init() {
        let d = UserDefaults.standard
        playlists = Self.load([Playlist].self, "playlists") ?? [Playlist(url: Self.defaultPlaylist)]
        favorites = Self.load([Channel].self, "favorites") ?? []
        counts = Self.load([String: Int].self, "counts") ?? [:]
        sorts = Self.load([String: Int].self, "sorts") ?? [:]
        appearance = AppearanceMode(rawValue: d.integer(forKey: "appearance")) ?? .system
        haptics = d.object(forKey: "haptics") as? Bool ?? true
        pipAuto = d.object(forKey: "pipAuto") as? Bool ?? true
    }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func isFavorite(_ c: Channel) -> Bool { favorites.contains { $0.url == c.url } }

    func toggleFavorite(_ c: Channel) {
        if isFavorite(c) {
            favorites.removeAll { $0.url == c.url }
        } else {
            favorites.append(c)
        }
    }

    func bumpCount(_ c: Channel) { counts[c.url, default: 0] += 1 }

    func sortMode(for key: String) -> SortMode {
        SortMode(rawValue: sorts[key] ?? 0) ?? .alphabetical
    }

    func setSortMode(_ mode: SortMode, for key: String) { sorts[key] = mode.rawValue }

    func sorted(_ list: [Channel], key: String) -> [Channel] {
        switch sortMode(for: key) {
        case .alphabetical:
            return list.sorted { $0.cleanName.lowercased() < $1.cleanName.lowercased() }
        case .mostPlayed:
            return list.sorted {
                let a = counts[$0.url] ?? 0, b = counts[$1.url] ?? 0
                if a != b { return a > b }
                return $0.cleanName.lowercased() < $1.cleanName.lowercased()
            }
        case .favoritesFirst:
            return list.sorted {
                let a = isFavorite($0), b = isFavorite($1)
                if a != b { return a }
                return $0.cleanName.lowercased() < $1.cleanName.lowercased()
            }
        }
    }
}

enum M3U {
    static let browserUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    /// يجلب الرابط: إذا كان قائمة M3U يرجّع قنواتها، وإلا يرجّع nil (رابط قناة مباشر)
    static func loadPlaylist(_ urlString: String) async -> [Channel]? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
        else { return nil }
        return parse(text)
    }

    static func parse(_ raw: String) -> [Channel]? {
        var text = raw
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let lines = text.components(separatedBy: .newlines)
        guard let first = lines.first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
              first.trimmingCharacters(in: .whitespaces).hasPrefix("#EXTM3U") else { return nil }
        if text.contains("#EXT-X-") { return nil } // هذا بث HLS مباشر، مش قائمة قنوات

        var out: [Channel] = []
        var name = "", logo = "", ref = "", ua = ""
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXTINF") {
                name = line.split(separator: ",", omittingEmptySubsequences: false)
                    .last.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
                logo = attribute("tvg-logo", in: line) ?? ""
                ref = ""; ua = ""
            } else if line.hasPrefix("#EXTVLCOPT:") {
                let kv = String(line.dropFirst("#EXTVLCOPT:".count))
                if kv.hasPrefix("http-referrer=") || kv.hasPrefix("http-referer=") {
                    ref = String(kv.split(separator: "=", maxSplits: 1).last ?? "")
                } else if kv.hasPrefix("http-user-agent=") {
                    ua = String(kv.split(separator: "=", maxSplits: 1).last ?? "")
                }
            } else if !line.isEmpty && !line.hasPrefix("#") {
                out.append(Channel(name: name.isEmpty ? line : name, url: line,
                                   logo: logo, ref: ref, ua: ua))
                name = ""; logo = ""; ref = ""; ua = ""
            }
        }
        return out.isEmpty ? nil : out
    }

    private static func attribute(_ key: String, in line: String) -> String? {
        guard let range = line.range(of: "\(key)=\"") else { return nil }
        let rest = line[range.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }
}
