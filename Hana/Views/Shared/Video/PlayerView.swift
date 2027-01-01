import AVFoundation
import AVKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

#if canImport(UIKit)
struct PlayerView: UIViewControllerRepresentable {
    let player: AVPlayer?
    let allowsPictureInPicture: Bool
    var exitsFullScreenWhenPlaybackEnds = true
    let gestureConfiguration: PlayerGestureConfiguration
    var fullscreenStatusOverlay: AnyView? = nil
    var onFullscreenChange: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        InterfaceOrientationController.watchForHinge(on: controller.view)
        configure(controller, context: context)
        context.coordinator.onFullscreenChange = onFullscreenChange
        context.coordinator.installGestures(on: controller)
        context.coordinator.updateGestureConfiguration(gestureConfiguration)
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        configure(controller, context: context)
        context.coordinator.onFullscreenChange = onFullscreenChange
        context.coordinator.updateGestureConfiguration(gestureConfiguration)
    }

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: Coordinator) {
        if coordinator.isFullscreenActive {
            coordinator.retainUntilFullscreenEnds(controller)
        } else {
            coordinator.removeFullscreenOverlay()
            controller.delegate = nil
        }
    }

    private func configure(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player {
            controller.player = player
        }
        controller.delegate = context.coordinator
        controller.allowsPictureInPicturePlayback = allowsPictureInPicture
        controller.canStartPictureInPictureAutomaticallyFromInline = allowsPictureInPicture
        controller.showsPlaybackControls = true
        controller.requiresLinearPlayback = false
        controller.entersFullScreenWhenPlaybackBegins = false
        controller.exitsFullScreenWhenPlaybackEnds = exitsFullScreenWhenPlaybackEnds
        context.coordinator.updateFullscreenStatusOverlay(fullscreenStatusOverlay, on: controller)
    }

    final class Coordinator: NSObject, AVPlayerViewControllerDelegate, UIGestureRecognizerDelegate {
        var onFullscreenChange: (Bool) -> Void = { _ in }
        private(set) var isFullscreenActive = false
        private weak var playerViewController: AVPlayerViewController?
        private var retainedFullscreenController: AVPlayerViewController?
        private var wasDismantledDuringFullscreen = false
        private var gestureConfiguration: PlayerGestureConfiguration = .defaultValue
        private var longPressRecognizer: UILongPressGestureRecognizer?
        private var longPressWasPlaying = false
        private var longPressBaseRate: Float = 1
        private var isLongPressSpeedActive = false
        private var currentFullscreenStatusOverlay: AnyView?
        private var fullscreenStatusHost: UIHostingController<AnyView>?
        private var fullscreenStatusConstraints: [NSLayoutConstraint] = []
        private var orientationTask: Task<Void, Never>?

        func playerViewController(
            _ playerViewController: AVPlayerViewController,
            willBeginFullScreenPresentationWithAnimationCoordinator transitionCoordinator: any UIViewControllerTransitionCoordinator
        ) {
            PlayerFullscreenState.begin()
            isFullscreenActive = true
            reinstallFullscreenStatusOverlay(on: playerViewController)
            setFullscreenStatusOverlayVisible(true)
            onFullscreenChange(true)
            transitionCoordinator.animate(alongsideTransition: nil) { [weak self] context in
                guard let self else { return }
                if context.isCancelled {
                    self.orientationTask?.cancel()
                    PlayerFullscreenState.end()
                    self.isFullscreenActive = false
                    self.setFullscreenStatusOverlayVisible(false)
                    self.onFullscreenChange(false)
                    self.releaseAfterFullscreenIfNeeded()
                } else {
                    self.reinstallFullscreenStatusOverlay(on: playerViewController)
                    self.setFullscreenStatusOverlayVisible(true)
                    // Not earlier: UIKit refuses to turn the interface while
                    // the full-screen transition is running.
                    self.turnInterfaceOnceVideoSizeIsKnown(playerViewController.player?.currentItem)
                }
            }
        }

        func playerViewController(
            _ playerViewController: AVPlayerViewController,
            willEndFullScreenPresentationWithAnimationCoordinator transitionCoordinator: any UIViewControllerTransitionCoordinator
        ) {
            let player = playerViewController.player
            let shouldResumePlayback = (player?.rate ?? 0) > 0
                || player?.timeControlStatus == .playing
                || player?.timeControlStatus == .waitingToPlayAtSpecifiedRate
            let resumeRate = max(player?.rate ?? 1, 1)
            transitionCoordinator.animate(alongsideTransition: nil) { [weak self] _ in
                guard let self else { return }
                if transitionCoordinator.isCancelled {
                    self.isFullscreenActive = true
                    self.setFullscreenStatusOverlayVisible(true)
                    self.onFullscreenChange(true)
                    return
                }
                self.isFullscreenActive = false
                self.setFullscreenStatusOverlayVisible(false)
                if shouldResumePlayback {
                    player?.playImmediately(atRate: resumeRate)
                }
                PlayerFullscreenState.end()
                self.orientationTask?.cancel()
                InterfaceOrientationController.videoFullscreenDidEnd()
                self.onFullscreenChange(false)
                self.releaseAfterFullscreenIfNeeded()
            }
        }

        /// The size stays zero until the item is ready. Full screen can start
        /// before that, and guessing landscape then turned portrait videos
        /// sideways, so wait for it (up to about ten seconds) instead.
        private func turnInterfaceOnceVideoSizeIsKnown(_ item: AVPlayerItem?) {
            orientationTask?.cancel()
            guard let item else { return }
            orientationTask = Task { @MainActor [weak self] in
                for _ in 0..<100 {
                    let size = item.presentationSize
                    if size.width > 0, size.height > 0 {
                        guard let self, self.isFullscreenActive else { return }
                        InterfaceOrientationController.videoFullscreenDidBegin(videoSize: size)
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                    if Task.isCancelled { return }
                }
            }
        }

        func playerViewController(
            _ playerViewController: AVPlayerViewController,
            restoreUserInterfaceForFullScreenExitWithCompletionHandler completionHandler: @escaping @Sendable (Bool) -> Void
        ) {
            completionHandler(true)
        }

        func playerViewController(
            _ playerViewController: AVPlayerViewController,
            restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
        ) {
            completionHandler(true)
        }

        func installGestures(on controller: AVPlayerViewController) {
            self.playerViewController = controller
            guard longPressRecognizer == nil else { return }

            let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
            longPress.minimumPressDuration = 0.35
            longPress.cancelsTouchesInView = false
            longPress.delegate = self
            controller.view.addGestureRecognizer(longPress)
            longPressRecognizer = longPress
        }

        func updateGestureConfiguration(_ configuration: PlayerGestureConfiguration) {
            gestureConfiguration = configuration.normalized
            longPressRecognizer?.isEnabled = true
        }

        func updateFullscreenStatusOverlay(_ overlay: AnyView?, on controller: AVPlayerViewController) {
            playerViewController = controller
            currentFullscreenStatusOverlay = overlay
            guard let overlayContainer = controller.contentOverlayView else {
                removeFullscreenOverlay()
                return
            }
            updateFullscreenStatusOverlay(overlay, on: controller, in: overlayContainer)
        }

        private func reinstallFullscreenStatusOverlay(on controller: AVPlayerViewController) {
            updateFullscreenStatusOverlay(currentFullscreenStatusOverlay, on: controller)
        }

        private func setFullscreenStatusOverlayVisible(_ isVisible: Bool) {
            fullscreenStatusHost?.view.isHidden = !isVisible
            if isVisible {
                if let statusView = fullscreenStatusHost?.view {
                    statusView.superview?.bringSubviewToFront(statusView)
                }
            }
        }

        private func updateFullscreenStatusOverlay(
            _ overlay: AnyView?,
            on controller: AVPlayerViewController,
            in overlayContainer: UIView
        ) {
            guard let overlay else {
                removeFullscreenStatusOverlay()
                return
            }

            if let fullscreenStatusHost {
                fullscreenStatusHost.rootView = overlay
                if fullscreenStatusHost.view.superview !== overlayContainer {
                    NSLayoutConstraint.deactivate(fullscreenStatusConstraints)
                    fullscreenStatusConstraints.removeAll()
                    fullscreenStatusHost.view.removeFromSuperview()
                    attachFullscreenStatusHost(fullscreenStatusHost, to: overlayContainer)
                }
                fullscreenStatusHost.view.isHidden = !isFullscreenActive
                return
            }

            let host = UIHostingController(rootView: overlay)
            host.view.backgroundColor = .clear
            host.view.translatesAutoresizingMaskIntoConstraints = false
            host.view.isUserInteractionEnabled = false
            host.view.isHidden = !isFullscreenActive

            attachFullscreenStatusHost(host, to: overlayContainer)
            fullscreenStatusHost = host
        }

        private func attachFullscreenStatusHost(
            _ host: UIHostingController<AnyView>,
            to overlayContainer: UIView
        ) {
            overlayContainer.addSubview(host.view)
            fullscreenStatusConstraints = [
                host.view.leadingAnchor.constraint(equalTo: overlayContainer.safeAreaLayoutGuide.leadingAnchor),
                host.view.trailingAnchor.constraint(equalTo: overlayContainer.safeAreaLayoutGuide.trailingAnchor),
                host.view.topAnchor.constraint(equalTo: overlayContainer.safeAreaLayoutGuide.topAnchor),
                host.view.heightAnchor.constraint(equalToConstant: 120),
            ]
            NSLayoutConstraint.activate(fullscreenStatusConstraints)
            overlayContainer.bringSubviewToFront(host.view)
        }

        func removeFullscreenOverlay() {
            removeFullscreenStatusOverlay()
        }

        private func removeFullscreenStatusOverlay() {
            guard let fullscreenStatusHost else { return }
            NSLayoutConstraint.deactivate(fullscreenStatusConstraints)
            fullscreenStatusConstraints = []
            fullscreenStatusHost.view.removeFromSuperview()
            self.fullscreenStatusHost = nil
        }

        func retainUntilFullscreenEnds(_ controller: AVPlayerViewController) {
            wasDismantledDuringFullscreen = true
            retainedFullscreenController = controller
            PlayerFullscreenRetainer.retain(self)
        }

        private func releaseAfterFullscreenIfNeeded() {
            if wasDismantledDuringFullscreen {
                removeFullscreenOverlay()
                retainedFullscreenController?.delegate = nil
            }
            retainedFullscreenController = nil
            wasDismantledDuringFullscreen = false
            PlayerFullscreenRetainer.release(self)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if gestureRecognizer === longPressRecognizer, isFullscreenActive {
                return false
            }

            return !touchTargetsPlaybackControl(touch.view)
        }

        @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            switch recognizer.state {
            case .began:
                beginLongPressSpeed()
            case .ended, .cancelled, .failed:
                endLongPressSpeed()
            default:
                break
            }
        }

        private func beginLongPressSpeed() {
            guard !isFullscreenActive else { return }
            guard let player = playerViewController?.player else { return }
            guard !isLongPressSpeedActive else { return }
            longPressWasPlaying = player.timeControlStatus == .playing || player.rate > 0
            guard longPressWasPlaying else { return }
            isLongPressSpeedActive = true
            longPressBaseRate = player.defaultRate > 0 ? player.defaultRate : 1
            player.rate = Float(gestureConfiguration.longPressRate)
        }

        private func endLongPressSpeed() {
            guard isLongPressSpeedActive else { return }
            isLongPressSpeedActive = false
            if longPressWasPlaying {
                playerViewController?.player?.rate = longPressBaseRate
            } else {
                playerViewController?.player?.pause()
            }
        }

        private func touchTargetsPlaybackControl(_ view: UIView?) -> Bool {
            var current = view
            while let candidate = current {
                if candidate is UIControl {
                    return true
                }
                let className = NSStringFromClass(type(of: candidate)).lowercased()
                if className.contains("button")
                    || className.contains("slider")
                    || className.contains("scrubber") {
                    return true
                }
                if candidate === playerViewController?.view {
                    return false
                }
                current = candidate.superview
            }
            return false
        }
    }
}
#elseif canImport(AppKit)
struct PlayerView: NSViewRepresentable {
    let player: AVPlayer?
    let allowsPictureInPicture: Bool
    var exitsFullScreenWhenPlaybackEnds = true
    let gestureConfiguration: PlayerGestureConfiguration
    var fullscreenStatusOverlay: AnyView? = nil
    var onFullscreenChange: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        configure(view, context: context)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        configure(view, context: context)
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: Coordinator) {
        coordinator.removeFullscreenOverlay()
        view.delegate = nil
        view.player = nil
    }

    private func configure(_ view: AVPlayerView, context: Context) {
        if view.player !== player {
            view.player = player
        }
        view.delegate = context.coordinator
        view.controlsStyle = .inline
        view.allowsPictureInPicturePlayback = allowsPictureInPicture
        view.showsFullScreenToggleButton = true
        context.coordinator.onFullscreenChange = onFullscreenChange
        context.coordinator.updateFullscreenStatusOverlay(fullscreenStatusOverlay, on: view)
    }

    final class Coordinator: NSObject, AVPlayerViewDelegate {
        var onFullscreenChange: (Bool) -> Void = { _ in }
        private(set) var isFullscreenActive = false
        private weak var playerView: AVPlayerView?
        private var currentFullscreenStatusOverlay: AnyView?
        private var fullscreenStatusHost: NSHostingView<AnyView>?
        private var fullscreenStatusConstraints: [NSLayoutConstraint] = []

        func playerViewWillEnterFullScreen(_ playerView: AVPlayerView) {
            PlayerFullscreenState.begin()
            isFullscreenActive = true
            reinstallFullscreenStatusOverlay(on: playerView)
            setFullscreenStatusOverlayVisible(true)
            onFullscreenChange(true)
        }

        func playerViewDidEnterFullScreen(_ playerView: AVPlayerView) {
            reinstallFullscreenStatusOverlay(on: playerView)
            setFullscreenStatusOverlayVisible(true)
        }

        func playerViewWillExitFullScreen(_ playerView: AVPlayerView) {
            setFullscreenStatusOverlayVisible(false)
        }

        func playerViewDidExitFullScreen(_ playerView: AVPlayerView) {
            isFullscreenActive = false
            setFullscreenStatusOverlayVisible(false)
            PlayerFullscreenState.end()
            onFullscreenChange(false)
        }

        func playerView(
            _ playerView: AVPlayerView,
            restoreUserInterfaceForFullScreenExitWithCompletionHandler completionHandler: @escaping (Bool) -> Void
        ) {
            completionHandler(true)
        }

        func updateFullscreenStatusOverlay(_ overlay: AnyView?, on view: AVPlayerView) {
            playerView = view
            currentFullscreenStatusOverlay = overlay
            guard let overlayContainer = view.contentOverlayView else {
                removeFullscreenOverlay()
                return
            }
            updateFullscreenStatusOverlay(overlay, in: overlayContainer)
        }

        private func reinstallFullscreenStatusOverlay(on view: AVPlayerView) {
            updateFullscreenStatusOverlay(currentFullscreenStatusOverlay, on: view)
        }

        private func setFullscreenStatusOverlayVisible(_ isVisible: Bool) {
            fullscreenStatusHost?.isHidden = !isVisible
            if isVisible, let statusView = fullscreenStatusHost {
                statusView.superview?.addSubview(statusView, positioned: .above, relativeTo: nil)
            }
        }

        private func updateFullscreenStatusOverlay(_ overlay: AnyView?, in overlayContainer: NSView) {
            guard let overlay else {
                removeFullscreenStatusOverlay()
                return
            }

            guard let screen = overlayContainer.window?.screen else {
                removeFullscreenStatusOverlay()
                return
            }

            if let fullscreenStatusHost {
                fullscreenStatusHost.rootView = overlay
                attachFullscreenStatusHost(fullscreenStatusHost, to: overlayContainer, screen: screen)
                fullscreenStatusHost.isHidden = !isFullscreenActive
                return
            }

            let host = NSHostingView(rootView: overlay)
            host.translatesAutoresizingMaskIntoConstraints = false
            host.isHidden = !isFullscreenActive
            attachFullscreenStatusHost(host, to: overlayContainer, screen: screen)
            fullscreenStatusHost = host
        }

        private func attachFullscreenStatusHost(
            _ host: NSHostingView<AnyView>,
            to overlayContainer: NSView,
            screen: NSScreen
        ) {
            NSLayoutConstraint.deactivate(fullscreenStatusConstraints)
            fullscreenStatusConstraints.removeAll()

            if host.superview !== overlayContainer {
                host.removeFromSuperview()
                overlayContainer.addSubview(host, positioned: .above, relativeTo: nil)
            }

            fullscreenStatusConstraints = [
                host.leadingAnchor.constraint(equalTo: overlayContainer.leadingAnchor),
                host.trailingAnchor.constraint(equalTo: overlayContainer.trailingAnchor),
                host.topAnchor.constraint(equalTo: overlayContainer.topAnchor, constant: screen.safeAreaInsets.top),
                host.heightAnchor.constraint(equalToConstant: 120),
            ]
            NSLayoutConstraint.activate(fullscreenStatusConstraints)
        }

        func removeFullscreenOverlay() {
            removeFullscreenStatusOverlay()
        }

        private func removeFullscreenStatusOverlay() {
            guard let fullscreenStatusHost else { return }
            NSLayoutConstraint.deactivate(fullscreenStatusConstraints)
            fullscreenStatusConstraints = []
            fullscreenStatusHost.removeFromSuperview()
            self.fullscreenStatusHost = nil
        }
    }
}
#endif

@MainActor
enum PlayerFullscreenState {
    private static var activePresentationCount = 0

    static var isActive: Bool {
        activePresentationCount > 0
    }

    static func begin() {
        activePresentationCount += 1
    }

    static func end() {
        activePresentationCount = max(activePresentationCount - 1, 0)
    }
}

#if canImport(UIKit)
@MainActor
private enum PlayerFullscreenRetainer {
    private static var coordinators: [ObjectIdentifier: AnyObject] = [:]

    static func retain(_ coordinator: PlayerView.Coordinator) {
        coordinators[ObjectIdentifier(coordinator)] = coordinator
    }

    static func release(_ coordinator: PlayerView.Coordinator) {
        coordinators.removeValue(forKey: ObjectIdentifier(coordinator))
    }
}
#endif

struct PlayerGestureConfiguration: Equatable {
    var longPressRate: Double

    static let defaultValue = PlayerGestureConfiguration(
        longPressRate: PlaybackSpeedCatalog.defaultLongPressRate
    )

    var normalized: PlayerGestureConfiguration {
        PlayerGestureConfiguration(
            longPressRate: PlaybackSpeedCatalog.normalizedLongPressRate(longPressRate)
        )
    }
}
