import AVFoundation
import Combine
import UIKit

/// 本地视频播放器状态：循环播放（AVQueuePlayer + AVPlayerLooper）、进度、音量、失败重试、退到后台自动暂停。
/// 所有 @Published 属性都只在主线程更新（Combine receive(on: .main) / 主队列定时回调 / 视图事件）。
final class LocalPlayerModel: ObservableObject {
    let player: AVQueuePlayer

    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    @Published private(set) var isReady = false
    @Published private(set) var duration: Double = 0
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var errorMessage: String?
    @Published private(set) var volume: Float = 1.0

    private let url: URL
    private var looper: AVPlayerLooper?
    private var timeObserver: Any?
    private var cancellables = Set<AnyCancellable>()
    private var backgroundObserver: NSObjectProtocol?
    private var isSeeking = false
    private var hasStarted = false

    init(url: URL) {
        self.url = url

        let queuePlayer = AVQueuePlayer()
        queuePlayer.automaticallyWaitsToMinimizeStalling = true
        self.player = queuePlayer
        self.looper = AVPlayerLooper(player: queuePlayer, templateItem: AVPlayerItem(url: url))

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

    func start() {
        guard !hasStarted else {
            player.play()
            return
        }
        hasStarted = true
        activateAudioSession()
        player.play()
    }

    func stop() {
        player.pause()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func togglePlayPause() {
        if player.timeControlStatus == .playing {
            player.pause()
        } else {
            if errorMessage != nil {
                retry()
                return
            }
            activateAudioSession()
            player.play()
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
        activateAudioSession()
        looper = nil
        player.removeAllItems()
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        player.volume = volume
        player.play()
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
