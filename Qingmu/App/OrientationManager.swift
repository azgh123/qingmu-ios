import UIKit

/// AppDelegate：按 OrientationManager 当前允许的方向返回支持列表（播放器以外锁竖屏）。
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationManager.shared.currentMask
    }
}

/// 全局屏幕方向控制：全屏播放器内放开横竖屏，退出播放器恢复竖屏。
final class OrientationManager {
    static let shared = OrientationManager()

    private(set) var currentMask: UIInterfaceOrientationMask = .portrait

    private var activeScene: UIWindowScene? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    }

    var isLandscape: Bool {
        activeScene?.interfaceOrientation.isLandscape ?? false
    }

    /// 进入播放器：允许竖屏 + 左右横屏（禁止倒置）
    func enterPlayer() {
        currentMask = .allButUpsideDown
        refreshSupportedOrientations()
    }

    /// 退出播放器：锁回竖屏
    func exitPlayer() {
        currentMask = .portrait
        request(.portrait, mask: .portrait)
    }

    /// 在竖屏与横屏之间切换（整个界面一起转，控制栏 / 进度条跟着转）
    func toggleOrientation() {
        if isLandscape {
            request(.portrait, mask: .portrait)
        } else {
            request(.landscapeRight, mask: .landscapeRight)
        }
    }

    private func request(_ orientation: UIInterfaceOrientation, mask: UIInterfaceOrientationMask) {
        if let scene = activeScene {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
        }
        refreshSupportedOrientations()
        // 兼容兜底（部分系统版本仅靠 requestGeometryUpdate 不生效）
        UIDevice.current.setValue(orientation.rawValue, forKey: "orientation")
        UIViewController.attemptRotationToDeviceOrientation()
    }

    private func refreshSupportedOrientations() {
        guard let scene = activeScene else { return }
        for window in scene.windows {
            var vc = window.rootViewController
            while let current = vc {
                current.setNeedsUpdateOfSupportedInterfaceOrientations()
                vc = current.presentedViewController
            }
        }
    }
}
