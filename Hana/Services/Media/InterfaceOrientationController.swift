#if canImport(UIKit) && os(iOS)
import UIKit

/// Turns the interface itself, not just the picture, while a landscape video is
/// full screen on an iPhone, so the status bar, the notification and Control
/// Center pull-downs and the home indicator follow it, as in YouTube or Netflix,
/// and so it works with the user's portrait orientation lock on.
///
/// What was measured (iOS 27.2 simulator, iPhone 18 Pro and the iPhone Duo's
/// cover screen):
/// - Left alone, AVKit's full screen turns only the picture and the interface
///   stays portrait.
/// - A geometry request made while AVKit's full-screen transition is running is
///   refused ("Supported: portrait"). The same request made once the transition
///   has finished turns the interface.
/// - Narrowing the supported orientations alone doesn't turn it.
///
/// Only full-screen, fixed-size iPhone scenes are turned, and never on the
/// iPhone Duo. A resizable scene (iPad, the Duo's inner screen) ignores
/// supported orientations. On the Duo, a request made on the cover screen is
/// replayed after the next unfold and pins the inner screen sideways (seen
/// 2026-12-31: full screen on the cover, back, unfold). Clearing the preference
/// with an empty mask afterwards did not stop it, so the Duo gets no request at
/// all; AVKit's full screen still turns with the device there when the
/// orientation lock is off.
@MainActor
enum InterfaceOrientationController {
    private static let normalMask: UIInterfaceOrientationMask =
        UIDevice.current.userInterfaceIdiom == .pad ? .all : .portrait
    private static var currentMask = normalMask
    private static var hasTurnedToLandscape = false
    private static var task: Task<Void, Never>?

    /// By model, not `UIHingeInteraction`: on a device, iPhones that don't fold
    /// can report a hinge too (seen on iOS 27.3.1), and then stopped turning.
    private static let isFoldable: Bool = {
        var model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"]
        if model == nil {
            var info = utsname()
            uname(&info)
            model = withUnsafeBytes(of: &info.machine) { bytes in
                String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
            }
        }
        return model == "iPhone19,4"
    }()

    static var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        currentMask
    }

    /// Call once AVKit's full-screen presentation has finished. Keeps the
    /// interface matching the video until full screen ends: the size stays zero
    /// until the video has loaded, however long that takes, and a request can be
    /// refused or overtaken by an earlier one that is still being carried out.
    static func videoFullscreenDidBegin(videoSize: @escaping @MainActor () -> CGSize) {
        task?.cancel()
        task = Task {
            var lastKnownSize = CGSize.zero
            while !Task.isCancelled {
                let size = videoSize()
                // Zero again while the item is being replaced.
                if size != .zero { lastKnownSize = size }
                turnIfNeeded(toLandscape: FullscreenOrientationRule.turnsToLandscape(videoSize: lastKnownSize))
                try? await Task.sleep(for: checkInterval)
            }
        }
    }

    /// Call once AVKit's full-screen dismissal has finished.
    static func videoFullscreenDidEnd() {
        task?.cancel()
        task = Task {
            // Until it has stayed upright for a second, not just once.
            var uprightChecks = 0
            while !Task.isCancelled, hasTurnedToLandscape {
                uprightChecks = turnIfNeeded(toLandscape: false) ? uprightChecks + 1 : 0
                if uprightChecks == 5 {
                    hasTurnedToLandscape = false
                    return
                }
                try? await Task.sleep(for: checkInterval)
            }
        }
    }

    private static let checkInterval = Duration.milliseconds(200)

    /// Returns whether the interface already has the wanted orientation. With no
    /// active scene (Control Center is down, the app is in the background) there
    /// is nothing to ask, and the next check tries again.
    @discardableResult
    private static func turnIfNeeded(toLandscape landscape: Bool) -> Bool {
        guard let scene = foregroundScene else { return false }
        // Whatever was turned is always turned back; what never was (iPad, the
        // Duo) is left alone.
        guard landscape ? canTurnToLandscape(scene) : hasTurnedToLandscape else { return true }
        let mask = landscape ? .landscape : normalMask
        if currentMask == mask, scene.effectiveGeometry.interfaceOrientation.isLandscape == landscape {
            return true
        }
        if landscape { hasTurnedToLandscape = true }
        turn(scene, to: mask)
        return false
    }

    /// AVKit's views aren't reliably in a window around its full-screen
    /// transitions, so look the scene up instead. Only fixed-size iPhone scenes
    /// are turned, and an iPhone runs one of those at a time.
    private static var foregroundScene: UIWindowScene? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
    }

    private static func canTurnToLandscape(_ scene: UIWindowScene) -> Bool {
        UIDevice.current.userInterfaceIdiom == .phone
            && !isFoldable
            && scene.sizeRestrictions == nil
            // The largest iPhones are regular width once they are in landscape.
            && (currentMask == .landscape || scene.traitCollection.horizontalSizeClass == .compact)
    }

    private static func turn(_ scene: UIWindowScene, to mask: UIInterfaceOrientationMask) {
        currentMask = mask
        // Invalidate first: UIKit checks the request against the orientations
        // it last read (expo/expo#53647).
        setNeedsUpdateOfSupportedInterfaceOrientations(in: scene)
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask))
    }

    private static func setNeedsUpdateOfSupportedInterfaceOrientations(in scene: UIWindowScene?) {
        for window in scene?.windows ?? [] {
            setNeedsUpdateOfSupportedInterfaceOrientations(from: window.rootViewController)
        }
    }

    private static func setNeedsUpdateOfSupportedInterfaceOrientations(from controller: UIViewController?) {
        guard let controller else { return }
        controller.setNeedsUpdateOfSupportedInterfaceOrientations()
        for child in controller.children {
            setNeedsUpdateOfSupportedInterfaceOrientations(from: child)
        }
        setNeedsUpdateOfSupportedInterfaceOrientations(from: controller.presentedViewController)
    }
}

#endif
