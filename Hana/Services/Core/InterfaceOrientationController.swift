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
/// Only full-screen, fixed-size iPhone scenes are turned, and never on a phone
/// with a hinge (the iPhone Duo). A resizable scene (iPad, the Duo's inner
/// screen) ignores supported orientations. On the Duo, a request made on the
/// cover screen is replayed after the next unfold and pins the inner screen
/// sideways (seen 2026-12-31: full screen on the cover, back, unfold; also
/// blurbery/vivid's docs/app-design.md, "iPhone Duo > Orientation"). Clearing the
/// preference with an empty mask afterwards did not stop it, so the Duo gets no
/// request at all; AVKit's full screen still turns with the device there when
/// the orientation lock is off.
@MainActor
enum HanaInterfaceOrientationController {
    private static let normalMask: UIInterfaceOrientationMask =
        UIDevice.current.userInterfaceIdiom == .pad ? .all : .portrait
    private static var currentMask = normalMask
    private static var holdsLandscape = false
    private static var deviceHasHinge = false

    static var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        currentMask
    }

    /// Call with a view that will be in a window before full screen can start.
    static func watchForHinge(on view: UIView) {
        guard #available(iOS 27.1, *), !deviceHasHinge else { return }
        view.addInteraction(UIHingeInteraction { _, update in
            if update.hinge != nil { deviceHasHinge = true }
        })
    }

    /// Call once AVKit's full-screen presentation has finished.
    static func videoFullscreenDidBegin(presentationSize: CGSize) {
        let scene = foregroundScene
        guard let scene, canTurn(scene) else { return }
        // Unknown size: most of the site's videos are landscape.
        let isPortraitVideo = presentationSize.height > presentationSize.width
        guard !isPortraitVideo else { return }
        holdsLandscape = true
        turn(scene, to: .landscape)
    }

    /// Call once AVKit's full-screen dismissal has finished.
    static func videoFullscreenDidEnd() {
        guard holdsLandscape else { return }
        holdsLandscape = false
        let scene = foregroundScene
        guard let scene, canTurn(scene) else {
            // The scene moved to one that ignores orientation (the Duo was
            // unfolded during playback): only drop the landscape mask.
            currentMask = normalMask
            setNeedsUpdateOfSupportedInterfaceOrientations(in: scene)
            return
        }
        turn(scene, to: normalMask)
    }

    /// AVKit's views aren't reliably in a window around its full-screen
    /// transitions, so look the scene up instead. Only fixed-size iPhone scenes
    /// are turned, and an iPhone runs one of those at a time.
    private static var foregroundScene: UIWindowScene? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
    }

    private static func canTurn(_ scene: UIWindowScene) -> Bool {
        UIDevice.current.userInterfaceIdiom == .phone
            && !deviceHasHinge
            && scene.sizeRestrictions == nil
            && scene.traitCollection.horizontalSizeClass == .compact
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
