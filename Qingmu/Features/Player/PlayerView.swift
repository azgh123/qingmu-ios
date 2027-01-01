import SwiftUI
import UIKit

/// 本地视频全屏播放器（对应轻幕的视频壁纸播放体验）：
/// 全屏循环播放；单指横滑调进度、左半屏竖滑调亮度、右半屏竖滑调音量；轻点显隐控件，双击暂停；
/// 「旋转」按 0° → 90° → 180° → 270° 循环；「铺满 / 适应」切换裁切方式。
struct LocalPlayerView: View {
    let title: String
    let subtitle: String

    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: LocalPlayerModel

    @State private var showControls = true
    @State private var autoHideTask: Task<Void, Never>?
    @State private var rotation = 0
    @State private var fill = false

    // 进度条与横向手势共用
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0

    // 全屏手势：0 无、1 进度、2 亮度、3 音量
    @State private var dragMode = 0
    @State private var dragStartTime: Double = 0
    @State private var dragStartBrightness: CGFloat = 0
    @State private var dragStartVolume: Float = 0

    @State private var hudText: String?
    @State private var hudTask: Task<Void, Never>?

    init(video: LocalVideo) {
        self.title = video.title
        self.subtitle = "本地视频 · 循环播放"
        _model = StateObject(wrappedValue: LocalPlayerModel(url: video.url))
    }

    init(title: String, url: URL, subtitle: String = "Wi-Fi 直连 · 循环播放") {
        self.title = title
        self.subtitle = subtitle
        _model = StateObject(wrappedValue: LocalPlayerModel(url: url))
    }

    var body: some View {
        GeometryReader { geo in
            let topInset = geo.safeAreaInsets.top
            let bottomInset = geo.safeAreaInsets.bottom
            let leading = geo.safeAreaInsets.leading
            let trailing = geo.safeAreaInsets.trailing
            let fullW = geo.size.width + leading + trailing
            let fullH = geo.size.height + topInset + bottomInset
            let rotated = rotation % 180 != 0

            ZStack {
                Color.black.ignoresSafeArea()

                VideoSurface(player: model.player, gravity: fill ? .resizeAspectFill : .resizeAspect)
                    .frame(width: rotated ? fullH : fullW, height: rotated ? fullW : fullH)
                    .rotationEffect(.degrees(Double(rotation)))
                    .offset(x: (leading - trailing) / 2, y: (topInset - bottomInset) / 2)
                    .allowsHitTesting(false)

                gestureLayer(size: geo.size)

                if model.isBuffering || (!model.isReady && model.errorMessage == nil) {
                    ProgressView().tint(.white)
                }

                if let message = model.errorMessage {
                    errorOverlay(message)
                }

                if let hudText {
                    Text(hudText)
                        .font(.system(size: 15, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Color.black.opacity(0.62), in: Capsule())
                        .transition(.opacity)
                }

                controls
                    .opacity(showControls ? 1 : 0)
                    .allowsHitTesting(showControls)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(Color.black)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            model.start()
            UIApplication.shared.isIdleTimerDisabled = true
            scheduleAutoHide()
        }
        .onDisappear {
            autoHideTask?.cancel()
            hudTask?.cancel()
            model.stop()
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    // MARK: - Layers

    private func gestureLayer(size: CGSize) -> some View {
        let doubleTap = TapGesture(count: 2).onEnded {
            model.togglePlayPause()
            scheduleAutoHide()
        }
        let singleTap = TapGesture(count: 1).onEnded {
            toggleControls()
        }
        let drag = DragGesture(minimumDistance: 12, coordinateSpace: .local)
            .onChanged { value in
                handleDragChanged(value, size: size)
            }
            .onEnded { _ in
                handleDragEnded()
            }
        return Color.clear
            .contentShape(Rectangle())
            .gesture(drag)
            .simultaneousGesture(doubleTap.exclusively(before: singleTap))
    }

    private var controls: some View {
        VStack(spacing: 0) {
            topBar
            Spacer(minLength: 0)
            bottomBar
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            circleButton("xmark") {
                dismiss()
            }
            .accessibilityLabel("关闭")

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.65))
            }

            Spacer(minLength: 6)

            circleButton("rotate.right") {
                rotate()
            }
            .accessibilityLabel("旋转")

            circleButton(fill ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                fill.toggle()
                scheduleAutoHide()
            }
            .accessibilityLabel(fill ? "适应屏幕" : "铺满屏幕")
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 34)
        .background(
            LinearGradient(colors: [Color.black.opacity(0.65), Color.black.opacity(0)], startPoint: .top, endPoint: .bottom)
        )
    }

    private var bottomBar: some View {
        VStack(spacing: 12) {
            playbackSlider

            HStack(spacing: 16) {
                Button {
                    model.togglePlayPause()
                    scheduleAutoHide()
                } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .background(Color.white.opacity(0.16), in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.isPlaying ? "暂停" : "播放")

                Spacer(minLength: 0)

                Text(fill ? "铺满" : "适应")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.78))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.1), in: Capsule())
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .padding(.top, 26)
        .background(
            LinearGradient(colors: [Color.black.opacity(0), Color.black.opacity(0.72)], startPoint: .top, endPoint: .bottom)
        )
    }

    private var playbackSlider: some View {
        let displayed = isScrubbing ? scrubValue : model.currentTime
        return VStack(spacing: 4) {
            Slider(
                value: Binding(
                    get: { isScrubbing ? scrubValue : min(model.currentTime, max(model.duration, 0.01)) },
                    set: { scrubValue = $0 }
                ),
                in: 0...max(model.duration, 0.01),
                onEditingChanged: { editing in
                    if editing {
                        scrubValue = model.currentTime
                        isScrubbing = true
                        model.beginScrubbing()
                        autoHideTask?.cancel()
                    } else {
                        isScrubbing = false
                        model.scrub(to: scrubValue)
                        model.endScrubbing()
                        scheduleAutoHide()
                    }
                }
            )
            .tint(.white)
            .disabled(model.duration <= 0)

            HStack {
                Text(Self.formatTime(displayed))
                Spacer()
                Text(Self.formatTime(model.duration))
            }
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(.white.opacity(0.75))
        }
    }

    private func circleButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(Color.black.opacity(0.45), in: Circle())
        }
        .buttonStyle(.plain)
    }

    private func errorOverlay(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(.yellow)
            Text("播放失败")
                .font(.headline)
                .foregroundStyle(.white)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Button("返回") {
                    dismiss()
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 22)
                .padding(.vertical, 9)
                .background(Color.white.opacity(0.16), in: Capsule())
                .buttonStyle(.plain)

                Button("重试") {
                    model.retry()
                    scheduleAutoHide()
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 22)
                .padding(.vertical, 9)
                .background(Color.white, in: Capsule())
                .buttonStyle(.plain)
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: 300)
        .background(Color.black.opacity(0.66), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // MARK: - Gestures

    private func handleDragChanged(_ value: DragGesture.Value, size: CGSize) {
        if dragMode == 0 {
            let dx = value.translation.width
            let dy = value.translation.height
            if abs(dx) > abs(dy) {
                dragMode = 1
                dragStartTime = model.currentTime
                scrubValue = model.currentTime
                isScrubbing = true
                model.beginScrubbing()
                autoHideTask?.cancel()
            } else if value.startLocation.x < size.width / 2 {
                dragMode = 2
                dragStartBrightness = UIScreen.main.brightness
            } else {
                dragMode = 3
                dragStartVolume = model.volume
            }
        }

        switch dragMode {
        case 1:
            let duration = max(model.duration, 0.1)
            let span = Double(min(max(duration, 10), 120))
            let delta = Double(value.translation.width / max(size.width, 1)) * span
            let target = min(max(dragStartTime + delta, 0), duration)
            scrubValue = target
            model.scrub(to: target)
            hudText = "\(Self.formatTime(target)) / \(Self.formatTime(model.duration))"
        case 2:
            let delta = -Double(value.translation.height / max(size.height, 1))
            let brightness = min(max(dragStartBrightness + CGFloat(delta), 0.02), 1.0)
            UIScreen.main.brightness = brightness
            hudText = "亮度 \(Int(brightness * 100))%"
        case 3:
            let delta = -Float(value.translation.height / max(size.height, 1))
            let newVolume = min(max(dragStartVolume + delta, 0), 1)
            model.setVolume(newVolume)
            hudText = "音量 \(Int(newVolume * 100))%"
        default:
            break
        }
    }

    private func handleDragEnded() {
        if dragMode == 1 {
            model.scrub(to: scrubValue)
            model.endScrubbing()
            isScrubbing = false
        }
        dragMode = 0
        scheduleHUDRemoval()
        scheduleAutoHide()
    }

    // MARK: - Controls visibility

    private func toggleControls() {
        withAnimation(.easeInOut(duration: 0.2)) {
            showControls.toggle()
        }
        if showControls {
            scheduleAutoHide()
        } else {
            autoHideTask?.cancel()
        }
    }

    private func scheduleAutoHide() {
        autoHideTask?.cancel()
        autoHideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, dragMode == 0, !isScrubbing else { return }
            withAnimation(.easeInOut(duration: 0.25)) {
                showControls = false
            }
        }
    }

    private func scheduleHUDRemoval() {
        hudTask?.cancel()
        hudTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled, dragMode == 0 else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                hudText = nil
            }
        }
    }

    private func rotate() {
        withAnimation(.easeInOut(duration: 0.25)) {
            rotation = (rotation + 90) % 360
        }
        scheduleAutoHide()
    }

    private static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
