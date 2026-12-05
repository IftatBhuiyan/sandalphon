#if DEBUG
import AppKit
import SwiftUI
import TypeEngine

/// Debug builds only: renders every settings page offscreen to PNG files, without starting the key tap.
///
///   swift build && .build/debug/Sandalphon --snapshot-settings DIR [--untrusted]
enum SettingsSnapshot {
    /// `--snapshot-shimmer FILE`: draws the glow over a sample line of text and saves a frame of it.
    private static func shimmer(to path: String) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let window = NSWindow(contentRect: NSRect(x: 200, y: 400, width: 420, height: 60), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        let label = NSTextField(labelWithString: "we got it from the store today")
        label.font = .systemFont(ofSize: 18)
        label.frame = NSRect(x: 16, y: 18, width: 400, height: 24)
        window.contentView?.addSubview(label)
        window.orderFrontRegardless()
        let prefix = ("we got it " as NSString).size(withAttributes: [.font: label.font!]).width
        let word = ("from" as NSString).size(withAttributes: [.font: label.font!])
        let rect = CGRect(x: window.frame.minX + 18 + prefix, y: window.frame.minY + 18 + (24 - word.height), width: word.width, height: word.height)
        let overlay = ShimmerOverlay()
        overlay.flash("from", over: rect, font: CommandLine.arguments.contains("--guess-font") ? nil : label.font)
        let area = CGRect(x: window.frame.minX, y: NSScreen.screens[0].frame.height - window.frame.maxY, width: 420, height: 60)
        for (n, wait) in [0.12, 0.12, 0.12].enumerated() {
            RunLoop.main.run(until: Date().addingTimeInterval(wait))
            if let image = CGWindowListCreateImage(area, .optionOnScreenOnly, kCGNullWindowID, .bestResolution) {
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: path + "-\(n).png"))
            }
        }
        exit(0)
    }

    static func run(arguments: [String]) {
        if let i = arguments.firstIndex(of: "--snapshot-shimmer"), i + 1 < arguments.count { shimmer(to: arguments[i + 1]) }
        guard let i = arguments.firstIndex(of: "--snapshot-settings"), i + 1 < arguments.count else { return }
        let dir = URL(fileURLWithPath: arguments[i + 1])
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSApplication.shared.setActivationPolicy(.prohibited)
        if let icon = NSImage(contentsOfFile: "Resources/Sandalphon.icns") { NSApp.applicationIconImage = icon }
        let state = AppState(preview: true)
        state.trusted = !arguments.contains("--untrusted")
        state.engineReady = state.trusted
        state.systemAutocorrectOff = state.trusted
        state.launchAtLogin = state.trusted
        state.learnedWords = 1284
        // --at NAME --target NAME [--pace PACE] and --hover SKILL: the Style page part of the way to a shape
        // ("t1w0" on the way to "t3w-2"), and with a corner pointed at.
        func named(_ option: String) -> String? { arguments.firstIndex(of: option).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil } }
        if let target = named("--target") {
            let pace = named("--pace").flatMap(Lean.Pace.init(rawValue:)) ?? .standard
            state.lean = Lean(target: Steering(name: target), position: Steering(name: named("--at")), pace: pace, points: pace.stepPoints / 2)
            state.settings.target = state.lean.target
            state.settings.pace = pace
        }
        if let i = arguments.firstIndex(of: "--hover"), i + 1 < arguments.count { StylePane.previewHover = SkillMap.Skill(rawValue: arguments[i + 1]) }
        var height: CGFloat = MainView.height
        if let i = arguments.firstIndex(of: "--height"), i + 1 < arguments.count,
           let value = Double(arguments[i + 1]), value.isFinite, (300...4000).contains(value) {
            height = CGFloat(value)
        }
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for pane in Pane.allCases {
                state.pane = pane
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: MainView.width, height: height),
                                      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                      backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: appearance)
                window.title = "Sandalphon"
                window.titleVisibility = .hidden
                window.titlebarAppearsTransparent = true
                let host = NSHostingController(rootView: MainView(state: state).environment(\.controlActiveState, .key))
                host.sizingOptions = [.preferredContentSize]
                window.contentViewController = host
                if arguments.contains("--height") { window.setContentSize(NSSize(width: MainView.width, height: height)) }
                window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
                window.orderFrontRegardless()
                for _ in 0..<20 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
                let view = window.contentView!.superview!
                guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: dir.appendingPathComponent("\(pane.rawValue)-\(name).png"))
                window.orderOut(nil)
            }
        }
        exit(0)
    }
}
#endif
