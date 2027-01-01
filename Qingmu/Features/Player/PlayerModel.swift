import AVFoundation
import Combine
import UIKit

/// 本地视频播放器状态：循环播放（AVQueuePlayer + AVPlayerLooper）、倍速（含长按 2 倍速）、进度、音量、失败重试、退到后台自动暂停。
/// 所有 @Published 属性都只在主线程更新（Combine receive(on: .main) / 主队列定时回调 / 视图事件）。
final class LocalPlayerModel: ObservableObject {
    /// 倍速菜单可选档位
    static let availableRates: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0]
    /// 长按临时倍速
    static let boostRate: Float = 2.0

    let player: AVQueuePlayer

    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    @Published private(set) var isReady = false
    @Published private(set) var duration: Double = 0
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var errorMessage: String?
    @Published private(set) var volume: Float = 1.0
    /// 用户选择的倍速（长按结束后恢复到这个值）
    @Published private(set) var rate: Float = 1.0
    /// 是否处于长按 2 倍速状态
    @Published private(set) var isBoosting = false

    private let url: URL
    private var looper: AVPlayerLooper?
    private var timeObserver: Any?
    private var cancellables = Set<AnyCancellable>()
    private var backgroundObserver: NSObjectProtocol?
    private var isSeeking = false
    private var hasStarted = false

    private static func makeTemplateItem(url: URL) -> AVPlayerItem {
        let item = AVPlayerItem(url: url)
        // 倍速播放时保持音调（时间域算法，类似主流播放器的变速不变调）
        item.audioTimePitchAlgorithm = .timeDomain
        return item
    }

    init(url: URL) {
        self.url = url

        let queuePlayer = AVQueuePlayer()
        queuePlayer.automaticallyWaitsToMinimizeStalling = true
        self.player = queuePlayer
        self.looper = AVPlayerLooper(player: queuePlayer, templateItem: Self.makeTemplateItem(url: url))

        observePlayback()
        observeLifecycle()
    }

    deinit {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        if let backgroundObserver {
            NotificationCenter.default.removeObserver(backgroundObserver)
        }
        cancellables.removeAll()
        player.pause()
    }

    // MARK: - Controls

    /// 当前实际生效倍速
    var effectiveRate: Float {
        isBoosting ? Self.boostRate : rate
    }

    func start() {
        hasStarted = true
        resumePlayback()
    }

    func stop() {
        player.pause()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func togglePlayPause() {
        if player.timeControlStatus == .playing || player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
            player.pause()
        } else {
            if errorMessage != nil {
                retry()
                return
            }
            resumePlayback()
        }
    }

    private func resumePlayback() {
        activateAudioSession()
        let target = effectiveRate
        player.defaultRate = target
        player.play()
        player.rate = target
    }

    /// 选择倍速档位（播放中立即生效；暂停时记住，下次播放在新倍速下播放）
    func setRate(_ newRate: Float) {
        let clamped = min(max(newRate, 0.25), 4.0)
        rate = clamped
        applyRate()
    }

    /// 长按开始：临时切到 2 倍速
    func beginBoost() {
        guard !isBoosting else { return }
        isBoosting = true
        applyRate()
    }

    /// 长按结束：恢复用户原来选的倍速
    func endBoost() {
        guard isBoosting else { return }
        isBoosting = false
        applyRate()
    }

    private func applyRate() {
        let target = effectiveRate
        player.defaultRate = target
        // 只有本来就在播放/缓冲等待时才改 rate；暂停状态下改 rate 会误触发播放
        if player.timeControlStatus != .paused {
            player.rate = target
        }
    }

    func setVolume(_ newValue: Float) {
        let clamped = min(max(newValue, 0), 1)
        volume = clamped
        player.volume = clamped
    }

    // MARK: - Scrubbing

    func beginScrubbing() {
        isSeeking = true
    }

    /// 拖动时只更新显示用时间，不发 seek 请求
    func scrub(to seconds: Double) {
        currentTime = min(max(seconds, 0), max(duration, 0))
    }

    func seek(to seconds: Double) {
        let clamped = min(max(seconds, 0), max(duration, 0))
        isSeeking = true
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isSeeking = false
                let settled = self.player.currentTime().seconds
                if settled.isFinite, settled >= 0 {
                    self.currentTime = settled
                }
            }
        }
    }

    func endScrubbing() {
        seek(to: currentTime)
    }

    func retry() {
        errorMessage = nil
        isReady = false
        isBuffering = true
        isSeeking = false
        currentTime = 0
        duration = 0

        hasStarted = true
        looper = nil
        player.removeAllItems()
        looper = AVPlayerLooper(player: player, templateItem: Self.makeTemplateItem(url: url))
        player.volume = volume
        resumePlayback()
    }

    // MARK: - Observation

    private func observePlayback() {
        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self else { return }
                self.isPlaying = (status == .playing)
                self.isBuffering = (status == .waitingToPlayAtSpecifiedRate)
            }
            .store(in: &cancellables)

        player.publisher(for: \.currentItem)
            .compactMap { (item: AVPlayerItem?) -> AVPlayerItem? in item }
            .flatMap { (item: AVPlayerItem) -> AnyPublisher<(AVPlayerItem, AVPlayerItem.Status), Never> in
                item.publisher(for: \.status)
                    .map { (status: AVPlayerItem.Status) -> (AVPlayerItem, AVPlayerItem.Status) in
                        (item, status)
                    }
                    .eraseToAnyPublisher()
            }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] pair in
                guard let self else { return }
                self.handle(item: pair.0, status: pair.1)
            }
            .store(in: &cancellables)

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            guard let self else { return }
            self.handleTick(time)
        }
    }

    private func observeLifecycle() {
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.player.pause()
        }
    }

    private func handle(item: AVPlayerItem, status: AVPlayerItem.Status) {
        switch status {
        case .readyToPlay:
            isReady = true
            let itemDuration = item.duration.seconds
            if itemDuration.isFinite, itemDuration > 0 {
                duration = itemDuration
            }
        case .failed:
            errorMessage = item.error?.localizedDescription ?? "视频加载失败"
        default:
            break
        }
    }

    private func handleTick(_ time: CMTime) {
        guard !isSeeking else { return }

        let seconds = time.seconds
        if seconds.isFinite, seconds >= 0 {
            currentTime = seconds
        }

        if let item = player.currentItem {
            let itemDuration = item.duration.seconds
            if itemDuration.isFinite, itemDuration > 0, abs(itemDuration - duration) > 0.05 {
                duration = itemDuration
            }
            if item.status == .failed, errorMessage == nil {
                errorMessage = item.error?.localizedDescription ?? "视频加载失败"
            }
        }
    }

    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        try? session.setActive(true)
    }
}
