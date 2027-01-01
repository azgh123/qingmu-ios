import SwiftUI
import UIKit

/// 全屏视频播放器（主流播放器交互）：
/// - 整个界面随系统横竖屏一起旋转（点「横屏」后进度条与控制栏一起转过来，可随时切回竖屏，退出恢复竖屏）；
/// - 倍速：底栏「倍速」按钮展开 0.5x–3.0x 档位，长按画面临时 2 倍速、松手恢复原倍速；
/// - 手势：轻点显隐控件、双击播放/暂停、横滑调进度、左半屏竖滑调亮度、右半屏竖滑调音量；适应/铺满切换。
struct LocalPlayerView: View {
    let title: String
    let subtitle: String

    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: LocalPlayerModel

    @State private var showControls = true
    @State private var autoHideTask: Task<Void, Never>?
    @State private var fill = false
    @State private var showSpeedPanel = false

    // 进度条与横向手势共用
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0

    // 全屏手势：0 无、1 进度、2 亮度、3 音量
    @State private var dragMode = 0
    @State private var dragStartTime: Double = 0
    @State private var dragStartBrightness: CGFloat = 0
    @State private var dragStartVolume: Float = 0

    @State private var hudText: String?
    @State private var hudIcon: String?
    @State private var hudTask: Task<Void, Never>?

    // 长按 2 倍速：按住达到阈值后 longPressActive 变 true，松手自动复位为 false
    @GestureState private var longPressActive = false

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
            let isLandscape = geo.size.width > geo.size.height

            ZStack {
                Color.black.ignoresSafeArea()

                VideoSurface(player: model.player, gravity: fill ? .resizeAspectFill : .resizeAspect)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)

                gestureLayer(size: geo.size)

                // 暂停时中央大播放按钮（主流播放器样式）
                if !model.isPlaying && model.isReady && model.errorMessage == nil && !model.isBuffering {
                    Button {
                        model.togglePlayPause()
                        scheduleAutoHide()
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 72, height: 72)
                            .background(Color.black.opacity(0.42), in: Circle())
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("播放")
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }

                if model.isBuffering || (!model.isReady && model.errorMessage == nil) {
                    ProgressView().tint(.white)
                }

                if let message = model.errorMessage {
                    errorOverlay(message)
                }

                if let hudText {
                    HStack(spacing: 6) {
                        if let hudIcon {
                            Image(systemName: hudIcon)
                                .font(.system(size: 14, weight: .bold))
                        }
                        Text(hudText)
                            .font(.system(size: 15, weight: .semibold))
                            .monospacedDigit()
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.64), in: Capsule())
                    .transition(.opacity)
                }

                controls(isLandscape: isLandscape)
                    .opacity(showControls ? 1 : 0)
                    .allowsHitTesting(showControls)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(Color.black)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            OrientationManager.shared.enterPlayer()
            model.start()
            UIApplication.shared.isIdleTimerDisabled = true
            scheduleAutoHide()
        }
        .onDisappear {
            autoHideTask?.cancel()
            hudTask?.cancel()
            model.stop()
            OrientationManager.shared.exitPlayer()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: longPressActive) { active in
            handleLongPress(active)
        }
    }

    // MARK: - Gesture layer

    private func gestureLayer(size: CGSize) -> some View {
        let doubleTap = TapGesture(count: 2).onEnded {
            model.togglePlayPause()
            scheduleAutoHide()
        }
        let singleTap = TapGesture(count: 1).onEnded {
            if showSpeedPanel {
                withAnimation(.easeInOut(duration: 0.18)) { showSpeedPanel = false }
                scheduleAutoHide()
            } else {
                toggleControls()
            }
        }
        let drag = DragGesture(minimumDistance: 12, coordinateSpace: .local)
            .onChanged { value in
                handleDragChanged(value, size: size)
            }
            .onEnded { _ in
                handleDragEnded()
            }
        let longPress = LongPressGesture(minimumDuration: 0.28, maximumDistance: 16)
            .updating($longPressActive) { current, state, _ in
                state = current
            }
        return Color.clear
            .contentShape(Rectangle())
            .gesture(drag)
            .simultaneousGesture(longPress)
            .simultaneousGesture(doubleTap.exclusively(before: singleTap))
    }

    // MARK: - Controls

    private func controls(isLandscape: Bool) -> some View {
        VStack(spacing: 0) {
            topBar(isLandscape: isLandscape)
            Spacer(minLength: 0)
            if showSpeedPanel {
                speedPanel
                    .padding(.bottom, 10)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            bottomBar(isLandscape: isLandscape)
        }
        .animation(.easeInOut(duration: 0.18), value: showSpeedPanel)
    }

    private func topBar(isLandscape: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                closePlayer()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Color.black.opacity(0.42), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回")

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.65))
            }

            Spacer(minLength: 8)

            Button {
                OrientationManager.shared.toggleOrientation()
                scheduleAutoHide()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: isLandscape ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 12, weight: .bold))
                    Text(isLandscape ? "竖屏" : "横屏")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.black.opacity(0.42), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isLandscape ? "切回竖屏" : "横屏全屏")
        }
        .padding(.horizontal, isLandscape ? 24 : 14)
        .padding(.top, 6)
        .padding(.bottom, 30)
        .background(
            LinearGradient(colors: [Color.black.opacity(0.62), Color.black.opacity(0)], startPoint: .top, endPoint: .bottom)
        )
    }

    private var speedPanel: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(LocalPlayerModel.availableRates, id: \.self) { value in
                    let selected = abs(model.rate - value) < 0.001
                    Button {
                        model.setRate(value)
                        showHUD("已切换 \(Self.formatRate(value)) 倍速", icon: "speedometer")
                        withAnimation(.easeInOut(duration: 0.18)) { showSpeedPanel = false }
                        scheduleAutoHide()
                    } label: {
                        Text(Self.formatRate(value))
                            .font(.system(size: 14, weight: selected ? .bold : .medium))
                            .foregroundStyle(selected ? Color.black : Color.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(selected ? Color.white : Color.white.opacity(0.16), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
        }
        .frame(height: 40)
        .background(Color.black.opacity(0.5), in: Capsule())
        .padding(.horizontal, 16)
    }

    private func bottomBar(isLandscape: Bool) -> some View {
        VStack(spacing: 8) {
            playbackSlider

            HStack(spacing: 12) {
                Button {
                    model.togglePlayPause()
                    scheduleAutoHide()
                } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 46, height: 46)
                        .background(Color.white.opacity(0.16), in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.isPlaying ? "暂停" : "播放")

                Spacer(minLength: 0)

                // 倍速
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { showSpeedPanel.toggle() }
                    if showSpeedPanel {
                        autoHideTask?.cancel()
                    } else {
                        scheduleAutoHide()
                    }
                } label: {
                    Text("\(Self.formatRate(model.effectiveRate)) 倍速")
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(speedPillHighlighted ? Color.black : Color.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(speedPillHighlighted ? Color.white : Color.white.opacity(0.16), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("播放倍速")

                // 铺满 / 适应
                Button {
                    fill.toggle()
                    scheduleAutoHide()
                } label: {
                    Text(fill ? "铺满" : "适应")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.16), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(fill ? "切换为适应屏幕" : "切换为铺满屏幕")
            }
        }
        .padding(.horizontal, isLandscape ? 24 : 16)
        .padding(.bottom, 8)
        .padding(.top, 26)
        .background(
            LinearGradient(colors: [Color.black.opacity(0), Color.black.opacity(0.74)], startPoint: .top, endPoint: .bottom)
        )
    }

    private var speedPillHighlighted: Bool {
        showSpeedPanel || model.isBoosting || abs(model.rate - 1.0) > 0.001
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
                    closePlayer()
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

    // MARK: - Long press boost

    private func handleLongPress(_ active: Bool) {
        if active {
            guard dragMode == 0 else { return }
            if showSpeedPanel {
                withAnimation(.easeInOut(duration: 0.15)) { showSpeedPanel = false }
            }
            model.beginBoost()
            hudText = "2.0x 倍速播放中"
            hudIcon = "forward.fill"
            autoHideTask?.cancel()
            hudTask?.cancel()
        } else {
            model.endBoost()
            scheduleHUDRemoval()
            scheduleAutoHide()
        }
    }

    // MARK: - Drag gestures

    private func handleDragChanged(_ value: DragGesture.Value, size: CGSize) {
        if dragMode == 0 {
            if model.isBoosting { model.endBoost() }
            if showSpeedPanel {
                withAnimation(.easeInOut(duration: 0.15)) { showSpeedPanel = false }
            }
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
            hudIcon = "timeline.selection"
            hudText = "\(Self.formatTime(target)) / \(Self.formatTime(model.duration))"
        case 2:
            let delta = -Double(value.translation.height / max(size.height, 1))
            let brightness = min(max(dragStartBrightness + CGFloat(delta), 0.02), 1.0)
            UIScreen.main.brightness = brightness
            hudIcon = "sun.max.fill"
            hudText = "亮度 \(Int(brightness * 100))%"
        case 3:
            let delta = -Float(value.translation.height / max(size.height, 1))
            let newVolume = min(max(dragStartVolume + delta, 0), 1)
            model.setVolume(newVolume)
            hudIcon = "volume.fill"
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

    // MARK: - Controls visibility & HUD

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
            guard !Task.isCancelled, !isScrubbing, dragMode == 0, !showSpeedPanel, !longPressActive else { return }
            withAnimation(.easeInOut(duration: 0.25)) {
                showControls = false
            }
        }
    }

    private func showHUD(_ text: String, icon: String? = nil) {
        hudIcon = icon
        hudText = text
        hudTask?.cancel()
        scheduleHUDRemoval()
    }

    private func scheduleHUDRemoval() {
        hudTask?.cancel()
        hudTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled, dragMode == 0, !longPressActive else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                hudText = nil
                hudIcon = nil
            }
        }
    }

    private func closePlayer() {
        autoHideTask?.cancel()
        hudTask?.cancel()
        OrientationManager.shared.exitPlayer()
        dismiss()
    }

    // MARK: - Formatting

    private static func formatRate(_ rate: Float) -> String {
        let v = Double(rate)
        if v == v.rounded() {
            return String(format: "%.1fx", v) // 1.0x / 2.0x / 3.0x
        }
        return String(format: "%gx", v) // 0.5x / 0.75x / 1.25x / 1.5x / 2.5x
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
