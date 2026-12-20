import SwiftUI
import AVFoundation
import AVKit
import MediaPlayer
import Combine

@MainActor
final class PlayerController: NSObject, ObservableObject {
    let player = AVPlayer()
    @Published var isPlaying = false
    @Published var isBuffering = true
    @Published var reconnecting = false
    @Published var errorMessage: String?
    @Published var qualityLabel = "تلقائي"

    private(set) var channel: Channel?
    private var cancellables = Set<AnyCancellable>()
    private var retries = 0
    private var retryTask: Task<Void, Never>?
    private var stallObserver: NSObjectProtocol?
    weak var pipController: AVPictureInPictureController?
    var pipAuto = true

    override init() {
        super.init()
        player.automaticallyWaitsToMinimizeStalling = true
        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self else { return }
                self.isPlaying = status == .playing
                self.isBuffering = status == .waitingToPlayAtSpecifiedRate && self.errorMessage == nil
                if status == .playing {
                    self.reconnecting = false
                    self.retries = 0
                }
                self.updateNowPlaying()
            }
            .store(in: &cancellables)
    }

    func start(_ channel: Channel) {
        self.channel = channel
        retries = 0
        errorMessage = nil
        activateAudioSession()
        setupRemoteCommands()
        loadItem()
        player.play()
        updateNowPlaying()
        loadArtwork()
    }

    private func loadItem() {
        guard let channel, let url = URL(string: channel.url) else {
            errorMessage = "رابط القناة غير صالح"
            return
        }
        var headers: [String: String] = ["User-Agent": channel.ua.isEmpty ? M3U.browserUA : channel.ua]
        if !channel.ref.isEmpty {
            headers["Referer"] = channel.ref
            if let refURL = URL(string: channel.ref), let host = refURL.host {
                headers["Origin"] = "\(refURL.scheme ?? "https")://\(host)"
            }
        }
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 10
        observe(item)
        player.replaceCurrentItem(with: item)
    }

    private func observe(_ item: AVPlayerItem) {
        if let stallObserver { NotificationCenter.default.removeObserver(stallObserver) }
        stallObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemPlaybackStalled, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handleStall() }
        }
        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self, status == .failed else { return }
                self.handleFailure(item.error)
            }
            .store(in: &cancellables)
    }

    private func handleStall() {
        guard channel != nil, errorMessage == nil else { return }
        reconnecting = true
        player.play()
        scheduleRetryCheck()
    }

    private func handleFailure(_ error: Error?) {
        guard channel != nil else { return }
        if retries < 5 {
            retries += 1
            reconnecting = true
            retryTask?.cancel()
            retryTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self, !Task.isCancelled, self.channel != nil else { return }
                self.loadItem()
                self.player.play()
            }
        } else {
            reconnecting = false
            isBuffering = false
            let detail = error?.localizedDescription ?? ""
            errorMessage = "تعذّر تشغيل القناة. ممكن الرابط منتهي، أو صيغة البث ما بيدعمها مشغّل الآيفون (AVPlayer).\n\(detail)"
        }
    }

    private func scheduleRetryCheck() {
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard let self, !Task.isCancelled, self.channel != nil else { return }
            if self.player.timeControlStatus != .playing {
                self.handleFailure(nil)
            }
        }
    }

    func retryNow() {
        retries = 0
        errorMessage = nil
        reconnecting = true
        loadItem()
        player.play()
    }

    func togglePlay() {
        if player.timeControlStatus == .playing {
            player.pause()
        } else {
            if errorMessage != nil { retryNow() } else { player.play() }
        }
        updateNowPlaying()
    }

    func setQuality(label: String, peakBitRate: Double) {
        qualityLabel = label
        player.currentItem?.preferredPeakBitRate = peakBitRate
    }

    func stop() {
        retryTask?.cancel()
        channel = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        if let stallObserver { NotificationCenter.default.removeObserver(stallObserver) }
        stallObserver = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.removeTarget(nil)
        center.pauseCommand.removeTarget(nil)
        center.togglePlayPauseCommand.removeTarget(nil)
    }

    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.playCommand.removeTarget(nil)
        center.pauseCommand.removeTarget(nil)
        center.togglePlayPauseCommand.removeTarget(nil)
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.player.play() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.player.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlay() }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let channel else { return }
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPMediaItemPropertyTitle] = channel.cleanName
        info[MPMediaItemPropertyArtist] = "Glass IPTV"
        info[MPNowPlayingInfoPropertyIsLiveStream] = true
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func loadArtwork() {
        guard let channel, let url = URL(string: channel.logo), !channel.logo.isEmpty else { return }
        Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = UIImage(data: data) else { return }
            await MainActor.run {
                guard let self, self.channel?.url == channel.url else { return }
                var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                MPNowPlayingInfoCenter.default().nowPlayingInfo = info
            }
        }
    }
}

// طبقة الفيديو + PiP
struct VideoLayerView: UIViewRepresentable {
    let controller: PlayerController
    var fill: Bool

    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.backgroundColor = .black
        view.playerLayer.player = controller.player
        view.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        if AVPictureInPictureController.isPictureInPictureSupported() {
            let pip = AVPictureInPictureController(playerLayer: view.playerLayer)
            pip?.canStartPictureInPictureAutomaticallyFromInline = controller.pipAuto
            controller.pipController = pip
        }
        return view
    }

    func updateUIView(_ view: LayerView, context: Context) {
        view.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        controller.pipController?.canStartPictureInPictureAutomaticallyFromInline = controller.pipAuto
    }
}

struct VolumeView: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView()
        view.showsRouteButton = false
        view.tintColor = .white
        return view
    }
    func updateUIView(_ view: MPVolumeView, context: Context) {}
}

struct PlayerView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    let channel: Channel
    @StateObject private var controller = PlayerController()
    @State private var showControls = true
    @State private var fill = false
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                Color.black.ignoresSafeArea()
                VideoLayerView(controller: controller, fill: fill)
                    .ignoresSafeArea()

                if controller.isBuffering && controller.errorMessage == nil {
                    VStack(spacing: 12) {
                        ProgressView().tint(.white).scaleEffect(1.4)
                        Text(controller.reconnecting ? "انقطع البث، جاري إعادة الاتصال..." : "جاري التحميل...")
                            .font(.app(14)).foregroundStyle(.white.opacity(0.85))
                    }
                    .padding(20)
                    .glass(24, tint: Color.black.opacity(0.25))
                }

                if let error = controller.errorMessage {
                    VStack(spacing: 14) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 30)).foregroundStyle(Color(red: 1, green: 0.42, blue: 0.42))
                        Text(error)
                            .font(.app(13))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                        Button {
                            Haptics.tap()
                            controller.retryNow()
                            pokeControls()
                        } label: {
                            Text("إعادة المحاولة").font(.app(14, bold: true)).foregroundStyle(.white)
                                .frame(width: 150, height: 52).glass(26, tint: Color.black.opacity(0.25))
                        }
                        .buttonStyle(GlassButtonStyle())
                    }
                    .padding(24)
                    .glass(24, tint: Color.black.opacity(0.30))
                    .padding(.horizontal, 28)
                }

                // طبقة لمس خلف الأزرار: ضغطة على الفراغ تظهر/تخفي التحكم،
                // وضغطة على زر ما توصلها
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.25)) { showControls.toggle() }
                        if showControls { pokeControls() }
                    }

                if showControls {
                    controls(landscape: landscape)
                        .transition(.opacity)
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .statusBarHidden(!showControls)
        .onAppear {
            controller.pipAuto = store.pipAuto
            store.bumpCount(channel)
            controller.start(channel)
            pokeControls()
        }
        .onDisappear {
            hideTask?.cancel()
            if controller.pipController?.isPictureInPictureActive != true {
                controller.stop()
            }
        }
    }

    private func pokeControls() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if controller.isPlaying && controller.errorMessage == nil {
                    withAnimation(.easeInOut(duration: 0.35)) { showControls = false }
                }
            }
        }
    }

    @ViewBuilder
    private func controls(landscape: Bool) -> some View {
        VStack {
            HStack(spacing: 8) {
                circleButton("chevron.left", size: 52) { close() }
                Text(channel.cleanName)
                    .font(.app(16, bold: true)).foregroundStyle(.white)
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.5), radius: 4, y: 1)
                Spacer()
                Button {
                    Haptics.tap()
                    fill.toggle()
                    pokeControls()
                } label: {
                    Text(fill ? "ملء" : "احتواء")
                        .font(.app(14, bold: true)).foregroundStyle(.white)
                        .frame(width: 72, height: 52)
                        .glass(26, tint: Color.black.opacity(0.22))
                }
                .buttonStyle(GlassButtonStyle())
            }
            Spacer()
            // زر التشغيل الدائري بالمنتصف
            Button {
                Haptics.tap()
                controller.togglePlay()
                pokeControls()
            } label: {
                Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: landscape ? 40 : 28, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: landscape ? 88 : 62, height: landscape ? 88 : 62)
                    .glass(landscape ? 44 : 31, tint: Color.black.opacity(0.22))
            }
            .buttonStyle(GlassButtonStyle())
            Spacer()
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: "speaker.fill").foregroundStyle(.white).font(.system(size: 14))
                    VolumeView().frame(height: 30)
                    Image(systemName: "speaker.wave.3.fill").foregroundStyle(.white).font(.system(size: 14))
                }
                .padding(.horizontal, 16)
                .frame(height: 52)
                .glass(26, tint: Color.black.opacity(0.22))

                HStack(spacing: 8) {
                    Menu {
                        Button("تلقائي") { controller.setQuality(label: "تلقائي", peakBitRate: 0) }
                        Button("1080p") { controller.setQuality(label: "1080", peakBitRate: 5_000_000) }
                        Button("720p") { controller.setQuality(label: "720", peakBitRate: 2_500_000) }
                        Button("480p") { controller.setQuality(label: "480", peakBitRate: 1_000_000) }
                        Button("360p") { controller.setQuality(label: "360", peakBitRate: 600_000) }
                    } label: {
                        Text(controller.qualityLabel)
                            .font(.app(14, bold: true)).foregroundStyle(.white)
                            .frame(maxWidth: .infinity).frame(height: 52)
                            .glass(26, tint: Color.black.opacity(0.22))
                    }
                    .buttonStyle(GlassButtonStyle())

                    Button {
                        Haptics.tap()
                        store.toggleFavorite(channel)
                        pokeControls()
                    } label: {
                        Image(systemName: store.isFavorite(channel) ? "star.fill" : "star")
                            .font(.system(size: 22))
                            .foregroundStyle(store.isFavorite(channel) ? Color(red: 1, green: 0.84, blue: 0.04) : .white)
                            .frame(maxWidth: .infinity).frame(height: 52)
                            .glass(26, tint: Color.black.opacity(0.22))
                    }
                    .buttonStyle(GlassButtonStyle())

                    Button {
                        Haptics.tap()
                        controller.pipController?.startPictureInPicture()
                        pokeControls()
                    } label: {
                        Image(systemName: "pip.enter")
                            .font(.system(size: 22)).foregroundStyle(.white)
                            .frame(maxWidth: .infinity).frame(height: 52)
                            .glass(26, tint: Color.black.opacity(0.22))
                    }
                    .buttonStyle(GlassButtonStyle())
                }
            }
        }
        .padding(12)
    }

    private func circleButton(_ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                .frame(width: size, height: size)
                .glass(size / 2, tint: Color.black.opacity(0.22))
        }
        .buttonStyle(GlassButtonStyle())
    }

    private func close() {
        controller.pipController?.stopPictureInPicture()
        controller.stop()
        dismiss()
    }
}
