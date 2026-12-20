import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.colorScheme) private var scheme

    // -1 = المفضلة، غير هيك رقم القائمة
    @State private var tab: Int = 0
    @State private var channels: [Channel] = []
    @State private var loading = false
    @State private var loadError: String?
    @State private var playing: Channel?
    @State private var showSettings = false
    @State private var showAdd = false
    @State private var addText = ""
    @State private var adding = false
    @State private var renameTarget: Playlist?
    @State private var renameText = ""

    private var pal: Pal { Pal.of(scheme) }
    private var sortKey: String {
        tab == -1 ? "fav" : (store.playlists.indices.contains(tab) ? store.playlists[tab].url : "fav")
    }
    private var shown: [Channel] {
        store.sorted(tab == -1 ? store.favorites : channels, key: sortKey)
    }

    var body: some View {
        ZStack(alignment: .top) {
            GlassBackground()
            grid
            header
        }
        .environment(\.layoutDirection, .rightToLeft)
        .task(id: tab) { await loadCurrent() }
        .onChange(of: store.playlists) { _, lists in
            if tab >= lists.count { tab = lists.isEmpty ? -1 : 0 }
        }
        .fullScreenCover(item: $playing) { channel in
            PlayerView(channel: channel).environmentObject(store)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(onAddLink: {
                showSettings = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { showAdd = true }
            })
            .environmentObject(store)
        }
        .alert("إضافة رابط", isPresented: $showAdd) {
            TextField("رابط قناة أو قائمة M3U", text: $addText)
                .keyboardType(.URL)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Button("إضافة") { Task { await addUrl() } }
            Button("إلغاء", role: .cancel) { addText = "" }
        }
        .alert("اسم القائمة", isPresented: Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } })) {
            TextField("اسم القائمة", text: $renameText)
            Button("حفظ") { saveRename() }
            Button("إلغاء", role: .cancel) { renameTarget = nil }
        }
    }

    // MARK: - الهيدر الزجاجي

    private var header: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Glass IPTV")
                    .font(.title(27))
                    .foregroundStyle(pal.text.opacity(0.88))
                    .tracking(2)
                Spacer()
                Menu {
                    ForEach(SortMode.allCases, id: \.rawValue) { mode in
                        Button {
                            Haptics.tap()
                            store.setSortMode(mode, for: sortKey)
                        } label: {
                            if store.sortMode(for: sortKey) == mode {
                                Label(mode.title, systemImage: "checkmark")
                            } else {
                                Text(mode.title)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(pal.text)
                        .frame(width: 40, height: 40)
                        .glass(14)
                }
                Button {
                    Haptics.tap()
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(pal.text)
                        .frame(width: 40, height: 40)
                        .glass(14)
                }
                .buttonStyle(GlassButtonStyle())
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip(title: "★ المفضلة", selected: tab == -1) { select(-1) }
                    ForEach(Array(store.playlists.enumerated()), id: \.element.id) { index, playlist in
                        chip(title: String(playlist.label.prefix(24)), selected: tab == index) {
                            select(index)
                        }
                        .contextMenu {
                            Button {
                                renameTarget = playlist
                                renameText = playlist.name.isEmpty ? playlist.label : playlist.name
                            } label: { Label("إعادة تسمية", systemImage: "pencil") }
                            Button(role: .destructive) {
                                Haptics.tap()
                                store.playlists.removeAll { $0.url == playlist.url }
                                if tab >= store.playlists.count {
                                    tab = store.playlists.isEmpty ? -1 : 0
                                }
                            } label: { Label("حذف القائمة", systemImage: "trash") }
                        }
                    }
                    chip(title: "＋ إضافة", selected: false) { showAdd = true }
                }
                .padding(.horizontal, 2)
                .padding(.vertical, 2)
            }

            // النقطة الديناميكية تحت الشيب المحدد
            Capsule()
                .fill(pal.text.opacity(0.95))
                .frame(width: 16, height: 5)
                .shadow(color: pal.text.opacity(0.35), radius: 4)
                .animation(.spring(response: 0.4, dampingFraction: 0.65), value: tab)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.12), .white.opacity(0.45)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(height: 1)
        }
    }

    private func chip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Text(title)
                .font(.app(14))
                .foregroundStyle(pal.text)
                .lineLimit(1)
                .padding(.horizontal, 16)
                .frame(height: 40)
                .glass(14, tint: selected ? pal.chipHi : nil)
        }
        .buttonStyle(GlassButtonStyle())
    }

    private func select(_ index: Int) {
        withAnimation(.easeInOut(duration: 0.22)) { tab = index }
    }

    // MARK: - شبكة القنوات

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)],
                      spacing: 14) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, channel in
                    TileView(channel: channel, favorite: store.isFavorite(channel)) {
                        Haptics.tap()
                        playing = channel
                    } onLongPress: {
                        Haptics.success()
                        store.toggleFavorite(channel)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 150)
            .padding(.bottom, 48)
        }
        .overlay {
            if tab == -1 && store.favorites.isEmpty {
                Text("اضغط مطولاً على أي قناة لإضافتها للمفضلة")
                    .font(.app(15)).foregroundStyle(pal.textDim)
                    .multilineTextAlignment(.center)
                    .padding(32)
            } else if tab != -1 && loading {
                VStack(spacing: 12) {
                    ProgressView().tint(pal.text)
                    Text("جاري التحميل...").font(.app(15)).foregroundStyle(pal.textDim)
                }
            } else if tab != -1, let loadError, channels.isEmpty {
                VStack(spacing: 12) {
                    Text(loadError)
                        .font(.app(15)).foregroundStyle(pal.textDim)
                        .multilineTextAlignment(.center)
                    Button {
                        Task { await loadCurrent(force: true) }
                    } label: {
                        Text("إعادة المحاولة").font(.app(14, bold: true)).foregroundStyle(pal.text)
                            .padding(.horizontal, 20).frame(height: 44).glass(22)
                    }
                    .buttonStyle(GlassButtonStyle())
                }
                .padding(32)
            }
        }
    }

    // MARK: - التحميل والإضافة

    private func loadCurrent(force: Bool = false) async {
        guard tab != -1, store.playlists.indices.contains(tab) else { return }
        let url = store.playlists[tab].url
        loading = true
        loadError = nil
        let result = await M3U.loadPlaylist(url)
        guard tab != -1, store.playlists.indices.contains(tab),
              store.playlists[tab].url == url else { return }
        loading = false
        if let result {
            channels = result
        } else {
            channels = []
            loadError = "تعذّر تحميل القائمة. تأكد من الرابط والاتصال."
        }
    }

    private func addUrl() async {
        let url = addText.trimmingCharacters(in: .whitespacesAndNewlines)
        addText = ""
        guard !url.isEmpty, !adding else { return }
        adding = true
        defer { adding = false }
        if let list = await M3U.loadPlaylist(url), !list.isEmpty {
            if !store.playlists.contains(where: { $0.url == url }) {
                store.playlists.append(Playlist(url: url))
            }
            if let index = store.playlists.firstIndex(where: { $0.url == url }) {
                tab = index
                channels = list
            }
            Haptics.success()
        } else {
            playing = Channel(name: "بث مباشر", url: url)
        }
    }

    private func saveRename() {
        guard let target = renameTarget else { return }
        let clean = renameText.replacingOccurrences(of: "\t", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
        if let index = store.playlists.firstIndex(where: { $0.url == target.url }) {
            store.playlists[index].name = clean
        }
        renameTarget = nil
    }
}

struct TileView: View {
    @Environment(\.colorScheme) private var scheme
    let channel: Channel
    let favorite: Bool
    var onTap: () -> Void
    var onLongPress: () -> Void

    var body: some View {
        let pal = Pal.of(scheme)
        VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let url = URL(string: channel.logo), !channel.logo.isEmpty {
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let image):
                                image.resizable().scaledToFit().padding(14)
                            default:
                                Text(String(channel.cleanName.prefix(1)))
                                    .font(.app(28)).foregroundStyle(pal.text)
                            }
                        }
                    } else {
                        Text(String(channel.cleanName.prefix(1)))
                            .font(.app(28)).foregroundStyle(pal.text)
                    }
                }
                .frame(maxWidth: .infinity)
                .aspectRatio(1, contentMode: .fit)
                .glass(22)

                if favorite {
                    Text("★")
                        .font(.system(size: 16))
                        .foregroundStyle(Color(red: 1, green: 0.84, blue: 0.04))
                        .padding(6)
                }
            }
            Text(channel.cleanName)
                .font(.app(12))
                .foregroundStyle(pal.text.opacity(0.9))
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.center)
        }
        .contentShape(Rectangle())
        .gesture(
            LongPressGesture(minimumDuration: 0.45)
                .onEnded { _ in onLongPress() }
                .exclusively(before: TapGesture().onEnded { onTap() })
        )
    }
}

struct SettingsView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    var onAddLink: () -> Void

    var body: some View {
        let pal = Pal.of(scheme)
        ZStack {
            GlassBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    HStack(spacing: 12) {
                        Button {
                            Haptics.tap()
                            dismiss()
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(pal.text)
                                .frame(width: 40, height: 40)
                                .glass(14)
                        }
                        .buttonStyle(GlassButtonStyle())
                        Text("الإعدادات")
                            .font(.title(24))
                            .foregroundStyle(pal.text)
                            .tracking(1.5)
                        Spacer()
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("وضع الألوان").font(.app(13)).foregroundStyle(pal.textDim)
                        HStack(spacing: 8) {
                            ForEach(AppearanceMode.allCases, id: \.rawValue) { mode in
                                Button {
                                    Haptics.tap()
                                    store.appearance = mode
                                } label: {
                                    Text(mode.title)
                                        .font(.app(14))
                                        .foregroundStyle(pal.text)
                                        .frame(maxWidth: .infinity).frame(height: 48)
                                        .glass(16, tint: store.appearance == mode ? pal.chipHi : nil)
                                }
                                .buttonStyle(GlassButtonStyle())
                            }
                        }
                    }

                    VStack(spacing: 10) {
                        toggleRow(title: "الاهتزازات", isOn: $store.haptics, pal: pal)
                        toggleRow(title: "نافذة مصغّرة تلقائياً (PiP)", isOn: $store.pipAuto, pal: pal)
                    }

                    Button {
                        Haptics.tap()
                        onAddLink()
                    } label: {
                        HStack {
                            Text("إضافة رابط M3U").font(.app(15)).foregroundStyle(pal.text)
                            Spacer()
                            Image(systemName: "chevron.left").foregroundStyle(pal.textDim)
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 56)
                        .glass(18)
                    }
                    .buttonStyle(GlassButtonStyle())

                    Text("Glass IPTV للآيفون — نفس تصميم نسخة الأندرويد، بمشغّل AVPlayer الأصلي.")
                        .font(.app(12)).foregroundStyle(pal.textDim)
                }
                .padding(16)
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
        .presentationDetents([.large])
    }

    private func toggleRow(title: String, isOn: Binding<Bool>, pal: Pal) -> some View {
        HStack {
            Text(title).font(.app(15)).foregroundStyle(pal.text)
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .onChange(of: isOn.wrappedValue) { _, _ in Haptics.tap() }
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
        .glass(18)
    }
}
