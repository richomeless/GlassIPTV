import Foundation
import SwiftUI
import UIKit
import ImageIO

// ───────────────────────────────────────────────────────────────
// النماذج
// ───────────────────────────────────────────────────────────────

struct Channel: Codable, Hashable, Identifiable {
    var name: String
    var url: String
    var logo: String = ""
    var ref: String = ""
    var ua: String = ""
    var id: String { url }
    var cleanName: String { CleanName.of(name) }
}

// اسم العرض: نشيل أي شي بين أقواس (1080p) أو [Not 24/7]. النتيجة تنحفظ فما نعيد الحساب
enum CleanName {
    private static let cache = NSCache<NSString, NSString>()
    private static let tags = try! NSRegularExpression(pattern: "\\s*(\\([^)]*\\)|\\[[^\\]]*\\])")
    private static let spaces = try! NSRegularExpression(pattern: "\\s{2,}")

    static func of(_ name: String) -> String {
        if let hit = cache.object(forKey: name as NSString) { return hit as String }
        var s = name
        s = tags.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        s = spaces.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: " ")
        s = s.trimmingCharacters(in: .whitespaces)
        let out = s.isEmpty ? name : s
        cache.setObject(out as NSString, forKey: name as NSString)
        return out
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
        if last.hasSuffix(".m3u8") { last = String(last.dropLast(5)) }
        if last.hasSuffix(".m3u") { last = String(last.dropLast(4)) }
        return last.isEmpty ? "قائمة" : last
    }
}

enum SortMode: Int, CaseIterable {
    case alphabetical = 0, mostPlayed = 1
    var title: String { self == .alphabetical ? "أبجدي (A-Z)" : "الأكثر تشغيلاً" }
}

enum AppearanceMode: Int, CaseIterable {
    case system = 0, light = 1, dark = 2
    var title: String {
        switch self {
        case .system: return "حسب النظام"
        case .light: return "فاتح"
        case .dark: return "داكن"
        }
    }
    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum ThemeStyle: Int, CaseIterable {
    case identity = 0, mono = 1
    var title: String { self == .identity ? "هوية التطبيق" : "أحادي اللون" }
}

// ───────────────────────────────────────────────────────────────
// المخزن: الإعدادات والمفضلة والقوائم (UserDefaults)
// ───────────────────────────────────────────────────────────────

@MainActor
final class Store: ObservableObject {
    static let defaultPlaylist = "https://iptv-org.github.io/iptv/languages/ara.m3u"

    @Published var playlists: [Playlist] { didSet { save(playlists, "gi2.playlists") } }
    @Published var favorites: [Channel] {
        didSet {
            save(favorites, "gi2.favorites")
            favURLs = Set(favorites.map(\.url))
        }
    }
    @Published private(set) var favURLs: Set<String> = []
    @Published var counts: [String: Int] { didSet { save(counts, "gi2.counts") } }
    @Published var sorts: [String: Int] { didSet { save(sorts, "gi2.sorts") } }
    @Published var appearance: AppearanceMode { didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "gi2.appearance") } }
    @Published var theme: ThemeStyle { didSet { UserDefaults.standard.set(theme.rawValue, forKey: "gi2.theme") } }
    @Published var haptics: Bool { didSet { UserDefaults.standard.set(haptics, forKey: "gi2.haptics") } }
    @Published var pipAuto: Bool { didSet { UserDefaults.standard.set(pipAuto, forKey: "gi2.pip") } }
    @Published var ambient: Bool { didSet { UserDefaults.standard.set(ambient, forKey: "gi2.ambient") } }

    init() {
        let d = UserDefaults.standard
        let pl = Self.load([Playlist].self, "gi2.playlists") ?? [Playlist(url: Self.defaultPlaylist)]
        let fv = Self.load([Channel].self, "gi2.favorites") ?? []
        playlists = pl
        favorites = fv
        favURLs = Set(fv.map(\.url))
        counts = Self.load([String: Int].self, "gi2.counts") ?? [:]
        sorts = Self.load([String: Int].self, "gi2.sorts") ?? [:]
        appearance = AppearanceMode(rawValue: d.integer(forKey: "gi2.appearance")) ?? .system
        theme = ThemeStyle(rawValue: d.integer(forKey: "gi2.theme")) ?? .identity
        haptics = d.object(forKey: "gi2.haptics") as? Bool ?? true
        pipAuto = d.object(forKey: "gi2.pip") as? Bool ?? true
        ambient = d.object(forKey: "gi2.ambient") as? Bool ?? true
    }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }

    func toggleFavorite(_ c: Channel) {
        if favURLs.contains(c.url) { favorites.removeAll { $0.url == c.url } } else { favorites.append(c) }
    }

    func bumpCount(_ c: Channel) { counts[c.url, default: 0] += 1 }

    func sortMode(for key: String) -> SortMode { SortMode(rawValue: sorts[key] ?? 0) ?? .alphabetical }
    func setSortMode(_ m: SortMode, for key: String) { sorts[key] = m.rawValue }
}

// ───────────────────────────────────────────────────────────────
// قراءة قوائم M3U (كلها خارج الخيط الرئيسي)
// ───────────────────────────────────────────────────────────────

enum M3U {
    static let browserUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    /// يرجّع القنوات لو الرابط قائمة M3U، وإلا nil (رابط بث مباشر أو فشل الاتصال)
    static func fetch(_ urlString: String) async -> [Channel]? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        // نتأكد من أول بايتات الرد قبل ما ننزّل كل شي (عشان رابط فيديو مباشر ما ينزل كامل)
        do {
            let (bytes, _) = try await URLSession.shared.bytes(for: req)
            var head = [UInt8]()
            for try await b in bytes {
                head.append(b)
                if head.count >= 12 { break }
            }
            let start = String(decoding: head, as: UTF8.self).replacingOccurrences(of: "\u{FEFF}", with: "")
            guard start.hasPrefix("#EXTM3U") else { return nil }
        } catch { return nil }
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return nil }
        return parse(text)
    }

    static func parse(_ raw: String) -> [Channel]? {
        if raw.contains("#EXT-X-") { return nil }   // بث HLS مباشر، مش قائمة قنوات
        var out: [Channel] = []
        var seen = Set<String>()
        var name = "", logo = "", ref = "", ua = ""
        var first = true
        for sub in raw.split(whereSeparator: \.isNewline) {
            let line = sub.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\u{FEFF}", with: "")
            if line.isEmpty { continue }
            if first {
                first = false
                if !line.hasPrefix("#EXTM3U") { return nil }
                continue
            }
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
            } else if !line.hasPrefix("#") {
                if seen.insert(line).inserted {
                    out.append(Channel(name: name.isEmpty ? line : name, url: line, logo: logo, ref: ref, ua: ua))
                }
                name = ""; logo = ""; ref = ""; ua = ""
            }
        }
        return out.isEmpty ? nil : out
    }

    private static func attribute(_ key: String, in line: String) -> String? {
        guard let r = line.range(of: "\(key)=\"") else { return nil }
        let rest = line[r.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }
}

enum Sorter {
    static func sort(_ list: [Channel], mode: SortMode, counts: [String: Int]) -> [Channel] {
        let keyed = list.map { ($0, $0.cleanName.lowercased()) }
        switch mode {
        case .alphabetical:
            return keyed.sorted { $0.1 < $1.1 }.map(\.0)
        case .mostPlayed:
            return keyed.sorted {
                let a = counts[$0.0.url] ?? 0, b = counts[$1.0.url] ?? 0
                return a != b ? a > b : $0.1 < $1.1
            }.map(\.0)
        }
    }
}

// ───────────────────────────────────────────────────────────────
// الشعارات: تحميل واحد لكل رابط، تصغير وقت الفك (240px)، كاش ذاكرة + قرص
// هذا أهم سبب لسلاسة التمرير: ما في إعادة تحميل ولا فك صور كبيرة وقت التمرير
// ───────────────────────────────────────────────────────────────

actor ImagePipeline {
    static let shared = ImagePipeline()
    nonisolated let memory = NSCache<NSString, UIImage>()
    private var inflight: [String: Task<UIImage?, Never>] = [:]
    private let session: URLSession

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.urlCache = URLCache(memoryCapacity: 16 << 20, diskCapacity: 256 << 20)
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.timeoutIntervalForRequest = 15
        session = URLSession(configuration: cfg)
        memory.countLimit = 500
    }

    func load(_ key: String) async -> UIImage? {
        if let hit = memory.object(forKey: key as NSString) { return hit }
        if let running = inflight[key] { return await running.value }
        let session = self.session
        let task = Task<UIImage?, Never> {
            guard let url = URL(string: key), let (data, _) = try? await session.data(from: url) else { return nil }
            return ImagePipeline.downsample(data, maxPixel: 240)
        }
        inflight[key] = task
        let img = await task.value
        inflight[key] = nil
        if let img { memory.setObject(img, forKey: key as NSString) }
        return img
    }

    nonisolated static func downsample(_ data: Data, maxPixel: Int) -> UIImage? {
        let srcOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let src = CGImageSourceCreateWithData(data as CFData, srcOpts as CFDictionary) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}

struct LogoView: View {
    let url: String
    let fallback: String
    @Environment(\.pal) private var pal
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFit().padding(14)
            } else if failed {
                Text(fallback).font(.app(28)).foregroundStyle(pal.text)
            }
        }
        .task(id: url) {
            if let hit = ImagePipeline.shared.memory.object(forKey: url as NSString) {
                image = hit
                return
            }
            let img = await ImagePipeline.shared.load(url)
            if let img { image = img } else { failed = true }
        }
    }
}
