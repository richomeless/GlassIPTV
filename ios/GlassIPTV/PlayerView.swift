import SwiftUI
import AVFoundation
import AVKit
import MediaPlayer

// ───────────────────────────────────────────────────────────────
// طبقة الفيديو (AVPlayerLayer مباشرة) + PiP
// ───────────────────────────────────────────────────────────────

struct VideoSurface: UIViewRepresentable {
    let controller: PlayerController
    var fill: Bool

    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        let v = LayerView()
        v.backgroundColor = .clear
        v.playerLayer.player = controller.player
        v.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        if AVPictureInPictureController.isPictureInPictureSupported() {
            let pip = AVPictureInPictureController(playerLayer: v.playerLayer)
            pip?.delegate = controller.pipDelegate
            pip?.canStartPictureInPictureAutomaticallyFromInline = controller.pipAuto
            controller.pip = pip
        }
        return v
    }

    func updateUIView(_ v: LayerView, context: Context) {
        v.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        controller.pip?.canStartPictureInPictureAutomaticallyFromInline = controller.pipAuto
    }
}

// ───────────────────────────────────────────────────────────────
// الصوت: سلايدر زجاجي مربوط بصوت النظام (MPVolumeView مخفي يتحكم بالصوت ويمنع لوحة النظام)
// ───────────────────────────────────────────────────────────────

@MainActor
final class SystemVolume: ObservableObject {
    @Published var level: Float = AVAudioSession.sharedInstance().outputVolume
    weak var slider: UISlider?
    private var obs: NSKeyValueObservation?

    init() {
        obs = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let v = change.newValue else { return }
            Task { @MainActor in self?.level = v }
        }
    }

    func set(_ v: Float) {
        level = v
        slider?.value = v
    }
}

struct HiddenVolume: UIViewRepresentable {
    let vol: SystemVolume

    func makeUIView(context: Context) -> MPVolumeView {
        let v = MPVolumeView(frame: CGRect(x: -3000, y: -3000, width: 10, height: 10))
        v.showsRouteButton = false
        DispatchQueue.main.async { vol.slider = v.subviews.compactMap { $0 as? UISlider }.first }
        return v
    }

    func updateUIView(_ v: MPVolumeView, context: Context) {
        if vol.slider == nil { vol.slider = v.subviews.compactMap { $0 as? UISlider }.first }
    }
}

struct GlassSlider: View {
    @Binding var value: Double
    var onChange: (Double) -> Void
    @State private var lastStep = -1

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let r: CGFloat = 10
            let x = r + CGFloat(value) * max(w - 2 * r, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.22)).frame(height: 6)
                Capsule()
                    .fill(LinearGradient(colors: [Color(hex: 0xA9D2FF), .white], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(x, 0), height: 6)
                Circle().fill(Color.white)
                    .frame(width: 15, height: 15)
                    .shadow(color: Color.white.opacity(0.55), radius: 6)
                    .offset(x: x - 7.5)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { d in
                    let f = Double(min(max((d.location.x - r) / max(w - 2 * r, 1), 0), 1))
                    value = f
                    onChange(f)
                    let step = Int(f * 20)
                    if step != lastStep { lastStep = step; Haptics.tick() }
                }
            )
        }
        .frame(height: 30)
    }
}

// الإضاءة المحيطية: صورة 16×9 بكسل تتكبّر وتتموّه حوالين الفيديو
struct GlowView: View {
    let image: UIImage?
    var body: some View {
        if let image {
            Image(uiImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .blur(radius: 46)
                .opacity(0.55)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
    }
}

// ───────────────────────────────────────────────────────────────
// واجهة المشغّل
// ───────────────────────────────────────────────────────────────

struct PlayerView: View {
    let channel: Channel
    var onClose: () -> Void

    @EnvironmentObject private var store: Store
    @ObservedObject private var c = PlayerController.shared
    @StateObject private var vol = SystemVolume()
    @State private var showControls = true
    @State private var fill = false
    @State private var hideTask: Task<Void, Never>?
    @State private var drag: CGFloat = 0
    @State private var zoom: CGFloat = 1
    @State private var baseZoom: CGFloat = 1

    init(channel: Channel, onClose: @escaping () -> Void) {
        self.channel = channel
        self.onClose = onClose
    }

    private let tint = Color.black.opacity(0.22)

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            let progress = min(max(drag / 300, 0), 1)
            ZStack {
                Color.black.ignoresSafeArea()
                if store.ambient { GlowView(image: c.glowImage) }
                VideoSurface(controller: c, fill: fill)
                    .ignoresSafeArea()
                    .scaleEffect(zoom)

                if c.isBuffering && c.errorMessage == nil {
                    VStack(spacing: 12) {
                        ProgressView().tint(.white).scaleEffect(1.4)
                        Text(c.reconnecting ? "انقطع البث، جاري إعادة الاتصال..." : "جاري التحميل...")
                            .font(.app(14)).foregroundStyle(.white.opacity(0.85))
                    }
                    .padding(22)
                    .frost(RoundedRectangle(cornerRadius: 24, style: .continuous), tint: tint, interactive: false)
                    .allowsHitTesting(false)
                }

                if let error = c.errorMessage {
                    VStack(spacing: 14) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 30)).foregroundStyle(Color(hex: 0xFF6B6B))
                        Text(error).font(.app(13)).foregroundStyle(.white).multilineTextAlignment(.center)
                        Button {
                            c.retryNow()
                            poke()
                        } label: {
                            Text("إعادة المحاولة").font(.app(14, bold: true)).foregroundStyle(.white)
                                .frame(width: 150, height: 52)
                                .frost(Capsule(), tint: tint)
                        }
                        .buttonStyle(GlassPress())
                    }
                    .padding(24)
                    .frost(RoundedRectangle(cornerRadius: 24, style: .continuous), tint: Color.black.opacity(0.3), interactive: false)
                    .padding(.horizontal, 28)
                }

                // طبقة اللمس: ضغطة تظهر/تخفي الأزرار، سحب لأعلى = شاشة كاملة، سحب لأسفل = رجوع/إغلاق، قرص = زوم
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.25)) { showControls.toggle() }
                        if showControls { poke() }
                    }
                    .gesture(dragGesture(landscape: landscape))
                    .simultaneousGesture(
                        MagnifyGesture()
                            .onChanged { zoom = min(max(baseZoom * $0.magnification, 1), 4) }
                            .onEnded { _ in
                                baseZoom = zoom
                                if zoom < 1.05 { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { zoom = 1; baseZoom = 1 } }
                            }
                    )

                if showControls {
                    controls(landscape: landscape)
                        .opacity(1 - Double(progress) * 3)
                        .transition(.opacity)
                }

                HiddenVolume(vol: vol).frame(width: 1, height: 1).allowsHitTesting(false)
            }
            .offset(y: drag)
            .scaleEffect(1 - 0.18 * progress)
            .clipShape(RoundedRectangle(cornerRadius: 28 * progress, style: .continuous))
        }
        .environment(\.layoutDirection, .leftToRight)
        .statusBarHidden(!showControls)
        .persistentSystemOverlays(showControls ? .automatic : .hidden)
        .onAppear {
            c.pipAuto = store.pipAuto
            c.ambient = store.ambient
            c.visible = true
            if c.channel?.url != channel.url { c.start(channel) }
            poke()
        }
        .onChange(of: store.ambient) { _, v in c.ambient = v }
        .onDisappear {
            hideTask?.cancel()
            c.visible = false
            if c.pip?.isPictureInPictureActive != true { c.stop() }
        }
    }

    // MARK: - الإيماءات

    private func dragGesture(landscape: Bool) -> some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { v in
                guard abs(v.translation.height) > abs(v.translation.width) else { return }
                if !landscape && v.translation.height > 0 { drag = v.translation.height }
            }
            .onEnded { v in
                let dy = v.translation.height
                let vertical = abs(dy) > abs(v.translation.width)
                if !landscape {
                    if vertical && (dy > 140 || v.predictedEndTranslation.height > 380) {
                        Haptics.tap()
                        onClose()
                        return
                    }
                    if vertical && dy < -90 {
                        Haptics.tap()
                        rotate(to: .landscape)
                    }
                } else if vertical && dy > 90 {
                    Haptics.tap()
                    rotate(to: .portrait)
                }
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { drag = 0 }
            }
    }

    private func rotate(to mask: UIInterfaceOrientationMask) {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
    }

    private func poke() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            if c.isPlaying && c.errorMessage == nil {
                withAnimation(.easeInOut(duration: 0.35)) { showControls = false }
            }
        }
    }

    // MARK: - الأزرار (زجاج مصنفر أصلي، كلها دائرية/كبسولة مثل الأندرويد)

    @ViewBuilder
    private func controls(landscape: Bool) -> some View {
        VStack(spacing: 0) {
            FrostGroup(spacing: 12) {
                HStack(spacing: 8) {
                    Button {
                        onClose()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 52, height: 52)
                            .frost(Circle(), tint: tint)
                    }
                    .buttonStyle(GlassPress())

                    Text(channel.cleanName)
                        .font(.app(16, bold: true)).foregroundStyle(.white)
                        .lineLimit(1)
                        .shadow(color: .black.opacity(0.5), radius: 4, y: 1)
                    Spacer()

                    Button {
                        fill.toggle()
                        zoom = 1; baseZoom = 1
                        poke()
                    } label: {
                        Text(fill ? "ملء" : "احتواء")
                            .font(.app(14, bold: true)).foregroundStyle(.white)
                            .frame(width: 72, height: 52)
                            .frost(Capsule(), tint: tint)
                    }
                    .buttonStyle(GlassPress())
                }
            }
            Spacer()

            Button {
                c.togglePlay()
                poke()
            } label: {
                Image(systemName: c.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: landscape ? 40 : 28, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: landscape ? 88 : 62, height: landscape ? 88 : 62)
                    .frost(Circle(), tint: tint)
            }
            .buttonStyle(GlassPress())

            Spacer()

            FrostGroup(spacing: 10) {
                VStack(spacing: 8) {
                    HStack(spacing: 12) {
                        Image(systemName: vol.level <= 0.01 ? "speaker.slash.fill" : "speaker.fill")
                            .foregroundStyle(.white).font(.system(size: 15)).frame(width: 22)
                        GlassSlider(value: Binding(get: { Double(vol.level) }, set: { _ in })) { f in
                            vol.set(Float(f))
                            poke()
                        }
                        Text("\(Int(vol.level * 100))")
                            .font(.app(13, bold: true)).foregroundStyle(.white)
                            .frame(width: 30, alignment: .trailing)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 52)
                    .frost(Capsule(), tint: tint, interactive: false)

                    HStack(spacing: 8) {
                        Menu {
                            Button("تلقائي") { c.setQuality(nil) }
                            ForEach(c.qualities) { q in
                                Button("\(q.height)p") { c.setQuality(q) }
                            }
                        } label: {
                            Text(c.qualityLabel)
                                .font(.app(14, bold: true)).foregroundStyle(.white)
                                .frame(maxWidth: .infinity).frame(height: 52)
                                .frost(Capsule(), tint: tint)
                        }

                        Button {
                            store.toggleFavorite(channel)
                            poke()
                        } label: {
                            let fav = store.favURLs.contains(channel.url)
                            Image(systemName: fav ? "star.fill" : "star")
                                .font(.system(size: 22))
                                .foregroundStyle(fav ? Color(hex: 0xFFD60A) : .white)
                                .frame(maxWidth: .infinity).frame(height: 52)
                                .frost(Capsule(), tint: tint)
                        }
                        .buttonStyle(GlassPress())

                        Button {
                            c.pip?.startPictureInPicture()
                            poke()
                        } label: {
                            Image(systemName: "pip.enter")
                                .font(.system(size: 22)).foregroundStyle(.white)
                                .frame(maxWidth: .infinity).frame(height: 52)
                                .frost(Capsule(), tint: tint)
                        }
                        .buttonStyle(GlassPress())
                    }
                }
            }
        }
        .padding(12)
    }
}
