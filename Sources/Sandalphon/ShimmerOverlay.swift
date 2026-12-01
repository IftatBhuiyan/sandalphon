import AppKit

/// A brief glow over a word that Sandalphon has just changed behind the caret, so the change reads as
/// deliberate rather than as text shifting on its own. Never takes focus or clicks. Main thread only.
final class ShimmerOverlay {
    private let panel: NSPanel
    private let glow = CALayer()
    private let sweep = CAGradientLayer()
    private var generation = 0

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let view = NSView()
        view.layer = CALayer() // layer-hosting: the layer exists before the window is ever shown
        view.wantsLayer = true
        panel.contentView = view
        glow.cornerCurve = .continuous
        glow.masksToBounds = true
        sweep.startPoint = CGPoint(x: 0, y: 0.5)
        sweep.endPoint = CGPoint(x: 1, y: 0.5)
        sweep.locations = [0, 0.5, 1]
        glow.addSublayer(sweep)
        view.layer?.addSublayer(glow)
    }

    /// Glows over `rect` (Cocoa screen coordinates) for about half a second.
    func flash(over rect: CGRect) {
        guard rect.width > 2, rect.height > 4, rect.width < 600, rect.height < 80 else { return }
        generation += 1
        let current = generation
        let frame = rect.insetBy(dx: -3, dy: -1)
        panel.setFrame(frame, display: false)
        let bounds = CGRect(origin: .zero, size: frame.size)
        let accent = NSColor.controlAccentColor

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.removeAllAnimations()
        sweep.removeAllAnimations()
        glow.frame = bounds
        glow.cornerRadius = min(5, bounds.height / 3)
        glow.backgroundColor = accent.withAlphaComponent(0.20).cgColor
        glow.opacity = 0
        sweep.frame = bounds
        sweep.colors = [accent.withAlphaComponent(0).cgColor, NSColor.white.withAlphaComponent(0.55).cgColor,
                        accent.withAlphaComponent(0).cgColor]
        sweep.isHidden = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        CATransaction.commit()
        panel.orderFrontRegardless()

        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = [0, 0.15, 0.55, 1]
        fade.duration = 0.55
        glow.add(fade, forKey: "fade")
        if !sweep.isHidden {
            let move = CABasicAnimation(keyPath: "transform.translation.x")
            move.fromValue = -bounds.width
            move.toValue = bounds.width
            move.duration = 0.45
            move.timingFunction = CAMediaTimingFunction(name: .easeOut)
            sweep.add(move, forKey: "sweep")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.generation == current else { return }
            self.panel.orderOut(nil)
        }
    }
}
