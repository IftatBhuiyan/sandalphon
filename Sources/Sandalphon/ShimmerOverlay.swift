import AppKit

/// A shimmer through the letters of a word that Sandalphon has just changed behind the caret, so the change
/// reads as deliberate rather than as text shifting on its own. The light is masked to the word's own letter
/// shapes, drawn over the app's text; there is no box. Never takes focus or clicks. Main thread only.
final class ShimmerOverlay {
    private let panel: NSPanel
    private let glow = CALayer()
    private let sweep = CAGradientLayer()
    private let letters = CATextLayer()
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
        letters.alignmentMode = .left
        letters.isWrapped = false
        glow.mask = letters
        sweep.startPoint = CGPoint(x: 0, y: 0.5)
        sweep.endPoint = CGPoint(x: 1, y: 0.5)
        sweep.locations = [0, 0.5, 1]
        glow.addSublayer(sweep)
        view.layer?.addSublayer(glow)
    }

    /// Shimmers `word`, which stands at `rect` (Cocoa screen coordinates), for about half a second. `font` is
    /// the app's own font when it reports one; otherwise the system font at a size judged from the line height.
    func flash(_ word: String, over rect: CGRect, font: NSFont?) {
        guard !word.isEmpty, rect.width > 2, rect.height > 4, rect.width < 600, rect.height < 80 else { return }
        generation += 1
        let current = generation
        let frame = rect.insetBy(dx: -2, dy: -2)
        panel.setFrame(frame, display: false)
        let bounds = CGRect(origin: .zero, size: frame.size)
        let accent = NSColor.controlAccentColor
        let font = font ?? NSFont.systemFont(ofSize: max(9, rect.height / 1.22))
        let text = NSAttributedString(string: word, attributes: [.font: font, .foregroundColor: NSColor.black])
        let size = text.size()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.removeAllAnimations()
        sweep.removeAllAnimations()
        glow.frame = bounds
        glow.backgroundColor = accent.withAlphaComponent(0.85).cgColor
        glow.opacity = 0
        // The letters, laid exactly over the app's: stretched to the width the app reports, centred on its line.
        letters.string = text
        letters.contentsScale = panel.screen?.backingScaleFactor ?? 2
        letters.setAffineTransform(.identity)
        letters.anchorPoint = CGPoint(x: 0, y: 0.5)
        letters.bounds = CGRect(x: 0, y: 0, width: size.width + 2, height: size.height)
        letters.position = CGPoint(x: 2, y: bounds.height / 2)
        if size.width > 1 { letters.setAffineTransform(CGAffineTransform(scaleX: rect.width / size.width, y: 1)) }
        sweep.frame = bounds
        sweep.colors = [NSColor.white.withAlphaComponent(0).cgColor, NSColor.white.withAlphaComponent(0.95).cgColor,
                        NSColor.white.withAlphaComponent(0).cgColor]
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
            move.fillMode = .forwards // stay off the far edge while the glow fades
            move.isRemovedOnCompletion = false
            sweep.add(move, forKey: "sweep")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.generation == current else { return }
            self.cancel()
        }
    }

    /// Hides the shimmer at once (focus moved elsewhere) and forgets the word it was drawing.
    func cancel() {
        generation += 1
        glow.removeAllAnimations()
        sweep.removeAllAnimations()
        letters.string = nil
        panel.orderOut(nil)
    }
}
