import Foundation
import SwiftUI

// حالة الشاشة الرئيسية: تحميل القائمة وترتيبها خارج الخيط الرئيسي
// الترتيب يتحسب مرة وحدة عند التغيير (مش داخل body)، فالتمرير ما يتأثر
@MainActor
final class HomeModel: ObservableObject {
    @Published private(set) var shown: [Channel] = []
    @Published private(set) var loading = false
    @Published private(set) var loadError: String?

    private var cache: [String: [Channel]] = [:]
    private var raw: [Channel] = []
    private var currentURL: String?
    private var generation = 0

    func prime(url: String, channels: [Channel]) { cache[url] = channels }

    func load(tab: Int, store: Store, force: Bool = false) async {
        guard tab >= 0, store.playlists.indices.contains(tab) else {
            currentURL = nil
            raw = []
            loading = false
            loadError = nil
            recompute(tab: tab, store: store)
            return
        }
        let url = store.playlists[tab].url
        currentURL = url
        if let cached = cache[url], !force {
            raw = cached
            loading = false
            loadError = nil
            recompute(tab: tab, store: store)
            return
        }
        raw = []
        shown = []
        loading = true
        loadError = nil
        let result = await Task.detached(priority: .userInitiated) { await M3U.fetch(url) }.value
        guard currentURL == url else { return }
        loading = false
        if let result {
            cache[url] = result
            raw = result
        } else {
            raw = []
            loadError = "تعذّر تحميل القائمة. تأكد من الرابط والاتصال."
        }
        recompute(tab: tab, store: store)
    }

    func recompute(tab: Int, store: Store) {
        let list = tab == -1 ? store.favorites : raw
        let key = tab == -1 ? "fav" : (store.playlists.indices.contains(tab) ? store.playlists[tab].url : "fav")
        let mode = store.sortMode(for: key)
        let counts = store.counts
        generation += 1
        let g = generation
        if list.count < 600 {
            shown = Sorter.sort(list, mode: mode, counts: counts)
            return
        }
        Task.detached(priority: .userInitiated) { [weak self] in
            let out = Sorter.sort(list, mode: mode, counts: counts)
            await MainActor.run {
                guard let self, g == self.generation else { return }
                self.shown = out
            }
        }
    }
}
