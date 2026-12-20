import SwiftUI

private struct ChipFrames: PreferenceKey {
    static var defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

struct HomeView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.pal) private var pal
    @StateObject private var model = HomeModel()
    @ObservedObject private var player = PlayerController.shared

    // -1 = المفضلة، غير هيك رقم القائمة
    @State private var tab = 0
    @State private var playing: Channel?
    @State private var showSettings = false
    @State private var showAdd = false
    @State private var addText = ""
    @State private var renameTarget: Playlist?
    @State private var renameText = ""
    @State private var headerBottom: CGFloat = 170
    @State private var chipFrames: [Int: CGRect] = [:]

    private var sortKey: String {
        tab == -1 ? "fav" : (store.playlists.indices.contains(tab) ? store.playlists[tab].url : "fav")
    }

    var body: some View {
        ZStack(alignment: .top) {
            GlassBackground()
            grid
            header
            if let channel = playing {
                PlayerView(channel: channel) { closePlayer() }
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
                    .zIndex(10)
            }
        }
        .task(id: tab) { await model.load(tab: tab, store: store) }
        .onChange(of: store.favorites) { _, _ in model.recompute(tab: tab, store: store) }
        .onChange(of: store.sorts) { _, _ in model.recompute(tab: tab, store: store) }
        .onChange(of: store.counts) { _, _ in model.recompute(tab: tab, store: store) }
        .onChange(of: store.playlists) { _, lists in
            if tab >= lists.count { tab = lists.isEmpty ? -1 : 0 }
        }
        .onChange(of: player.restoreChannel) { _, ch in
            if let ch {
                playing = ch
                player.restoreChannel = nil
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(onAddLink: {
                showSettings = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showAdd = true }
            })
            .environmentObject(store)
            .environment(\.pal, pal)
            .environment(\.layoutDirection, .rightToLeft)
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

    // MARK: - الهيدر (طبقة تمويه وحدة بس)

    private var header: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Text("Glass IPTV")
                    .font(.title(27))
                    .foregroundStyle(pal.text.opacity(0.9))
                    .tracking(2)
                    .logoShimmer()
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
                    iconLabel("arrow.up.arrow.down")
                }
                Button {
                    showSettings = true
                } label: {
                    iconLabel("gearshape.fill")
                }
                .buttonStyle(GlassPress())
            }

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            chip("★ المفضلة", index: -1)
                            ForEach(Array(store.playlists.enumerated()), id: \.element.id) { i, p in
                                chip(String(p.label.prefix(24)), index: i)
                                    .contextMenu {
                                        Button {
                                            renameTarget = p
                                            renameText = p.name.isEmpty ? p.label : p.name
                                        } label: { Label("إعادة تسمية", systemImage: "pencil") }
                                        Button(role: .destructive) {
                                            store.playlists.removeAll { $0.url == p.url }
                                        } label: { Label("حذف القائمة", systemImage: "trash") }
                                    }
                            }
                            Button {
                                showAdd = true
                            } label: {
                                Text("＋ إضافة").font(.app(14)).foregroundStyle(pal.text)
                                    .padding(.horizontal, 16).frame(height: 40).tileGlass(14)
                            }
                            .buttonStyle(GlassPress())
                        }
                        // النقطة المتحركة تحت الشيب المحدد
                        Capsule()
                            .fill(pal.accent.opacity(0.95))
                            .frame(width: 16, height: 5)
                            .shadow(color: pal.accent.opacity(0.35), radius: 4)
                            .offset(x: (chipFrames[tab]?.midX ?? -100) - 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .environment(\.layoutDirection, .leftToRight)
                            .animation(.spring(response: 0.4, dampingFraction: 0.65), value: tab)
                    }
                    .padding(.horizontal, 2)
                    .coordinateSpace(name: "chips")
                    .onPreferenceChange(ChipFrames.self) { chipFrames = $0 }
                }
                .onChange(of: tab) { _, t in withAnimation { proxy.scrollTo(t, anchor: .center) } }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0.12), Color.white.opacity(0.45)],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(height: 1)
                }
                .ignoresSafeArea(edges: .top)
        }
        .background(
            GeometryReader { g in
                Color.clear
                    .onAppear { headerBottom = g.frame(in: .global).maxY }
                    .onChange(of: g.frame(in: .global).maxY) { _, v in headerBottom = v }
            }
        )
    }

    private func iconLabel(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(pal.text)
            .frame(width: 40, height: 40)
            .tileGlass(14)
    }

    private func chip(_ title: String, index: Int) -> some View {
        Button {
            Haptics.tap()
            withAnimation(.easeInOut(duration: 0.2)) { tab = index }
        } label: {
            Text(title)
                .font(.app(14))
                .foregroundStyle(pal.text)
                .lineLimit(1)
                .padding(.horizontal, 16)
                .frame(height: 40)
                .tileGlass(14, tint: tab == index ? pal.chipHi : nil)
        }
        .buttonStyle(GlassPress())
        .id(index)
        .background(
            GeometryReader { g in
                Color.clear.preference(key: ChipFrames.self, value: [index: g.frame(in: .named("chips"))])
            }
        )
    }

    // MARK: - شبكة القنوات (بطاقات خفيفة، بدون تمويه)

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 14) {
                ForEach(model.shown) { channel in
                    TileView(channel: channel, favorite: store.favURLs.contains(channel.url))
                        .onTapGesture { open(channel) }
                        .onLongPressGesture(minimumDuration: 0.4) {
                            Haptics.success()
                            store.toggleFavorite(channel)
                        }
                }
            }
            .padding(.horizontal, 16)
        }
        .contentMargins(.top, headerBottom + 10, for: .scrollContent)
        .contentMargins(.bottom, 60, for: .scrollContent)
        .scrollIndicators(.hidden)
        .ignoresSafeArea()
        .overlay { emptyState }
    }

    @ViewBuilder
    private var emptyState: some View {
        if tab == -1 && store.favorites.isEmpty {
            Text("اضغط مطولاً على أي قناة لإضافتها للمفضلة")
                .font(.app(15)).foregroundStyle(pal.textDim)
                .multilineTextAlignment(.center).padding(32)
        } else if tab != -1 && model.loading {
            VStack(spacing: 12) {
                ProgressView().tint(pal.text)
                Text("جاري التحميل...").font(.app(15)).foregroundStyle(pal.textDim)
            }
        } else if tab != -1, let err = model.loadError, model.shown.isEmpty {
            VStack(spacing: 12) {
                Text(err).font(.app(15)).foregroundStyle(pal.textDim).multilineTextAlignment(.center)
                Button {
                    Task { await model.load(tab: tab, store: store, force: true) }
                } label: {
                    Text("إعادة المحاولة").font(.app(14, bold: true)).foregroundStyle(pal.text)
                        .padding(.horizontal, 20).frame(height: 44).tileGlass(22)
                }
                .buttonStyle(GlassPress())
            }
            .padding(32)
        }
    }

    // MARK: - إجراءات

    private func open(_ channel: Channel) {
        Haptics.tap()
        store.bumpCount(channel)
        withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) { playing = channel }
    }

    private func closePlayer() {
        withAnimation(.easeInOut(duration: 0.26)) { playing = nil }
    }

    private func addUrl() async {
        let url = addText.trimmingCharacters(in: .whitespacesAndNewlines)
        addText = ""
        guard !url.isEmpty else { return }
        if let list = await M3U.fetch(url), !list.isEmpty {
            if !store.playlists.contains(where: { $0.url == url }) {
                store.playlists.append(Playlist(url: url))
            }
            model.prime(url: url, channels: list)
            if let i = store.playlists.firstIndex(where: { $0.url == url }) { tab = i }
            Haptics.success()
        } else {
            // مش قائمة: نعتبره رابط بث مباشر ونشغّله
            let ch = Channel(name: "بث مباشر", url: url)
            store.bumpCount(ch)
            withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) { playing = ch }
        }
    }

    private func saveRename() {
        guard let target = renameTarget else { return }
        let clean = renameText.replacingOccurrences(of: "\t", with: " ")
            .replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        if let i = store.playlists.firstIndex(where: { $0.url == target.url }) {
            store.playlists[i].name = clean
        }
        renameTarget = nil
    }
}

struct TileView: View {
    let channel: Channel
    let favorite: Bool
    @Environment(\.pal) private var pal

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if channel.logo.isEmpty {
                        Text(String(channel.cleanName.prefix(1))).font(.app(28)).foregroundStyle(pal.text)
                    } else {
                        LogoView(url: channel.logo, fallback: String(channel.cleanName.prefix(1)))
                    }
                }
                .frame(maxWidth: .infinity)
                .aspectRatio(1, contentMode: .fit)
                .tileGlass(22)

                if favorite {
                    Text("★")
                        .font(.system(size: 16))
                        .foregroundStyle(Color(hex: 0xFFD60A))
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
    }
}

// لمعة الشعار: وميض يمر على الحروف كل 4.5 ثواني (رسم بسيط ما يشغّل المعالج)
struct LogoShimmer: ViewModifier {
    @State private var phase: CGFloat = -1
    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { g in
                    LinearGradient(colors: [.clear, Color.white.opacity(0.9), .clear],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: g.size.width * 0.35)
                        .offset(x: phase * g.size.width)
                }
                .mask(content)
                .allowsHitTesting(false)
            }
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 4_500_000_000)
                    phase = -0.4
                    withAnimation(.easeInOut(duration: 1.5)) { phase = 1.1 }
                    try? await Task.sleep(nanoseconds: 1_600_000_000)
                    phase = -1
                }
            }
    }
}

extension View {
    func logoShimmer() -> some View { modifier(LogoShimmer()) }
}
