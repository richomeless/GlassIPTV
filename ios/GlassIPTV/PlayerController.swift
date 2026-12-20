import SwiftUI
import AVFoundation
import AVKit
import MediaPlayer
import Combine
import CoreImage

struct Quality: Identifiable, Hashable {
    let height: Int
    let size: CGSize
    var id: Int { height }
}

final class PipDelegate: NSObject, AVPictureInPictureControllerDelegate {
    var onRestore: (() -> Void)?
    var onStop: (() -> Void)?

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        onRestore?()
        completionHandler(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        onStop?()
    }
}

// مشغّل واحد للتطبيق كله: يضل شغال حتى لو الواجهة اتغلقت (PiP والصوت بالخلفية)
@MainActor
final class PlayerController: NSObject, ObservableObject {
    static let shared = PlayerController()

    let player = AVPlayer()
    @Published var isPlaying = false
    @Published var isBuffering = true
    @Published var reconnecting = false
    @Published var errorMessage: String?
    @Published var qualities: [Quality] = []
    @Published var qualityLabel = "تلقائي"
    @Published var restoreChannel: Channel?
    @Published var glowImage: UIImage?

    private(set) var channel: Channel?
    var pip: AVPictureInPictureController?
    let pipDelegate = PipDelegate()
    var pipAuto = true

    var visible = false { didSet { updateGlowLoop() } }
    var ambient = true { didSet { updateGlowLoop() } }

    private var bag = Set<AnyCancellable>()
    private var itemBag = Set<AnyCancellable>()
    private var observers: [NSObjectProtocol] = []
    private var retryTask: Task<Void, Never>?
    private var stallTask: Task<Void, Never>?
    private var glowTask: Task<Void, Never>?
    private var fails = 0
    private var playSince: Date?
    private var videoOutput: AVPlayerItemVideoOutput?
    private let ciContext = CIContext()

    private override init() {
        super.init()
        player.automaticallyWaitsToMinimizeStalling = true
        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in self?.statusChanged(status) }
            .store(in: &bag)
        pipDelegate.onRestore = { [weak self] in
            guard let self, let ch = self.channel else { return }
            self.restoreChannel = ch
        }
        pipDelegate.onStop = { [weak self] in
            guard let self else { return }
            // لو سكّر نافذة PiP وما رجع للتطبيق: نوقف التشغيل
            if !self.visible && self.restoreChannel == nil { self.stop() }
        }
    }

    // MARK: - التشغيل

    func start(_ channel: Channel) {
        self.channel = channel
        fails = 0
        errorMessage = nil
        qualities = []
        qualityLabel = "تلقائي"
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
            if let r = URL(string: channel.ref), let host = r.host {
                headers["Origin"] = "\(r.scheme ?? "https")://\(host)"
            }
        }
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let item = AVPlayerItem(asset: asset)
        let out = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        item.add(out)
        videoOutput = out
        observe(item, asset: asset)
        player.replaceCurrentItem(with: item)
    }

    private func observe(_ item: AVPlayerItem, asset: AVURLAsset) {
        itemBag.removeAll()
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers.removeAll()
        let nc = NotificationCenter.default
        for name in [Notification.Name.AVPlayerItemPlaybackStalled,
                     .AVPlayerItemFailedToPlayToEndTime,
                     .AVPlayerItemDidPlayToEndTime] {
            let o = nc.addObserver(forName: name, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.handleFailure(nil) }
            }
            observers.append(o)
        }
        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self else { return }
                if status == .failed {
                    self.handleFailure(item.error)
                } else if status == .readyToPlay {
                    Task { await self.loadQualities(asset) }
                }
            }
            .store(in: &itemBag)
    }

    private func loadQualities(_ asset: AVURLAsset) async {
        guard let variants = try? await asset.load(.variants) else { return }
        var seen = Set<Int>()
        var out: [Quality] = []
        for v in variants {
            guard let s = v.videoAttributes?.presentationSize, s.height > 0 else { continue }
            let h = Int(s.height)
            if seen.insert(h).inserted { out.append(Quality(height: h, size: s)) }
        }
        qualities = out.sorted { $0.height > $1.height }
    }

    func setQuality(_ q: Quality?) {
        qualityLabel = q.map { "\($0.height)" } ?? "تلقائي"
        player.currentItem?.preferredMaximumResolution = q?.size ?? .zero
    }

    // MARK: - إعادة الاتصال التلقائي (1، 2، 4، 8، ثم 10 ثواني، لين 8 محاولات)

    private func statusChanged(_ status: AVPlayer.TimeControlStatus) {
        isPlaying = status == .playing
        isBuffering = status == .waitingToPlayAtSpecifiedRate && errorMessage == nil
        stallTask?.cancel()
        if status == .playing {
            reconnecting = false
            errorMessage = nil
            retryTask?.cancel()
            if playSince == nil { playSince = Date() }
        } else if status == .waitingToPlayAtSpecifiedRate && channel != nil {
            // علق على التحميل أكثر من 12 ثانية: نعيد الاتصال
            stallTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                guard let self, !Task.isCancelled else { return }
                if self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate { self.handleFailure(nil) }
            }
        }
        updateNowPlaying()
        updateGlowLoop()
    }

    private func handleFailure(_ error: Error?) {
        guard channel != nil else { return }
        if let s = playSince, Date().timeIntervalSince(s) > 15 { fails = 0 }
        playSince = nil
        if fails >= 8 {
            reconnecting = false
            isBuffering = false
            let detail = error?.localizedDescription ?? ""
            errorMessage = "تعذّر تشغيل القناة. ممكن الرابط منتهي، أو الصيغة ما بيدعمها مشغّل الآيفون.\n\(detail)"
            return
        }
        let wait = min(pow(2.0, Double(fails)), 10.0)
        fails += 1
        reconnecting = true
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard let self, !Task.isCancelled, self.channel != nil else { return }
            self.loadItem()
            self.player.play()
        }
    }

    func retryNow() {
        fails = 0
        errorMessage = nil
        reconnecting = true
        loadItem()
        player.play()
    }

    func togglePlay() {
        if player.timeControlStatus == .playing {
            player.pause()
        } else if errorMessage != nil {
            retryNow()
        } else {
            player.play()
        }
        updateNowPlaying()
    }

    func stop() {
        retryTask?.cancel()
        stallTask?.cancel()
        glowTask?.cancel()
        itemBag.removeAll()
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers.removeAll()
        channel = nil
        videoOutput = nil
        glowImage = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.removeTarget(nil)
        c.pauseCommand.removeTarget(nil)
        c.togglePlayPauseCommand.removeTarget(nil)
    }

    // MARK: - الإضاءة المحيطية: لقطة 16×9 بكسل كل 140ms، تتكبّر وتتموّه خلف الفيديو
    // (رخيصة جداً: صورة صغيرة بدل ما نكرر الفيديو ونموّهه بحجم الشاشة)

    private func updateGlowLoop() {
        glowTask?.cancel()
        glowTask = nil
        guard ambient, visible, isPlaying else { return }
        glowTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.sampleGlow()
                try? await Task.sleep(nanoseconds: 140_000_000)
            }
        }
    }

    private func sampleGlow() {
        guard let output = videoOutput else { return }
        let t = output.itemTime(forHostTime: CACurrentMediaTime())
        guard output.hasNewPixelBuffer(forItemTime: t),
              let pb = output.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) else { return }
        let ci = CIImage(cvPixelBuffer: pb)
        let w = ci.extent.width, h = ci.extent.height
        guard w > 0, h > 0 else { return }
        let scale = 16.0 / w
        let small = ci.applyingFilter("CILanczosScaleTransform", parameters: [
            kCIInputScaleKey: scale,
            kCIInputAspectRatioKey: 9.0 / (h * scale)
        ])
        guard let cg = ciContext.createCGImage(small, from: small.extent) else { return }
        glowImage = UIImage(cgImage: cg)
    }

    // MARK: - النظام (صوت بالخلفية، شاشة القفل، الإشعارات)

    private func activateAudioSession() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .moviePlayback)
        try? s.setActive(true)
    }

    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.isEnabled = true
        c.pauseCommand.isEnabled = true
        c.togglePlayPauseCommand.isEnabled = true
        c.playCommand.removeTarget(nil)
        c.pauseCommand.removeTarget(nil)
        c.togglePlayPauseCommand.removeTarget(nil)
        c.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.player.play() }
            return .success
        }
        c.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.player.pause() }
            return .success
        }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in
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
        guard let channel, !channel.logo.isEmpty else { return }
        let url = channel.url
        let logo = channel.logo
        Task { [weak self] in
            guard let image = await ImagePipeline.shared.load(logo) else { return }
            guard let self, self.channel?.url == url else { return }
            var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        }
    }
}
