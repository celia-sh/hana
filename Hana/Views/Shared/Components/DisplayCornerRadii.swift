#if os(iOS)
import SwiftUI
import UIKit

/// The top corner radii of the screen the view is on.
///
/// UIKit resolves a container-concentric corner against the window's own corners,
/// so a hidden view that fills the window reads back each screen corner. The
/// corners can differ: iPhone Duo's outer display is rounded less on the hinge side.
struct HanaDisplayCornerRadii: Equatable {
    var topLeading: CGFloat
    var topTrailing: CGFloat
}

extension View {
    /// Reports the screen's top corner radii now and whenever the window changes
    /// size (rotation, folding, or moving between iPhone Duo's displays).
    func onDisplayCornerRadiiChange(_ action: @escaping (HanaDisplayCornerRadii) -> Void) -> some View {
        background(HanaDisplayCornerRadiiReader(onChange: action).allowsHitTesting(false))
    }
}

private struct HanaDisplayCornerRadiiReader: UIViewRepresentable {
    let onChange: (HanaDisplayCornerRadii) -> Void

    func makeUIView(context: Context) -> ProbeHostView {
        let view = ProbeHostView()
        view.onChange = onChange
        return view
    }

    func updateUIView(_ view: ProbeHostView, context: Context) {
        view.onChange = onChange
    }

    static func dismantleUIView(_ view: ProbeHostView, coordinator: ()) {
        view.removeProbe()
    }

    final class ProbeHostView: UIView {
        var onChange: ((HanaDisplayCornerRadii) -> Void)?
        private let probe = UIView()
        private var reported: HanaDisplayCornerRadii?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            probe.isUserInteractionEnabled = false
            probe.alpha = 0
            probe.cornerConfiguration = .corners(radius: .containerConcentric())
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            measure()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            measure()
        }

        func removeProbe() {
            probe.removeFromSuperview()
        }

        private func measure() {
            guard let window else {
                removeProbe()
                return
            }
            if probe.superview !== window {
                window.insertSubview(probe, at: 0)
            }
            probe.frame = window.bounds
            let radii = HanaDisplayCornerRadii(
                topLeading: probe.effectiveRadius(corner: effectiveUserInterfaceLayoutDirection == .rightToLeft ? .topRight : .topLeft),
                topTrailing: probe.effectiveRadius(corner: effectiveUserInterfaceLayoutDirection == .rightToLeft ? .topLeft : .topRight)
            )
            guard radii != reported else { return }
            reported = radii
            let onChange = onChange
            DispatchQueue.main.async {
                onChange?(radii)
            }
        }
    }
}
#endif
