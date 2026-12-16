import AppKit
import ScreenSaver

/// Plays the Jet Setter screen saver full screen, from Flight Atlas's Play button.
/// The screen saver's own view runs here (its code is built into the app too), on the
/// screen the Atlas is on. A key, a click, or moving the mouse ends it, as a screen
/// saver would.
@MainActor
enum SaverPlayer {
    private static var window: NSWindow?
    private static var saver: ScreenSaverView?
    private static var monitor: Any?
    private static var startedAt = Date()
    private static var startMouse = NSPoint.zero

    static var isPlaying: Bool { window != nil }

    /// Starts it, first making the routes and photos it shows if they aren't there yet.
    static func play(on screen: NSScreen?, flights: [PastFlight]) async {
        guard window == nil else { return }
        if !FileManager.default.fileExists(atPath: SaverFeedBuilder.feedFile.path) {
            await SaverFeedBuilder.shared.build(flights)
        }
        guard let screen = screen ?? NSScreen.main else { return }

        let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
        w.level = .screenSaver
        w.backgroundColor = .black
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.acceptsMouseMovedEvents = true
        w.setFrame(screen.frame, display: false)

        let v = JetSetterSaverView(frame: NSRect(origin: .zero, size: screen.frame.size), isPreview: false)!
        v.autoresizingMask = [.width, .height]
        w.contentView = v
        saver = v
        window = w

        startedAt = Date()
        startMouse = NSEvent.mouseLocation
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown,
                                                                .mouseMoved, .scrollWheel]) { event in
            if shouldWake(event) { stop(); return nil }
            return event.type == .keyDown ? nil : event
        }

        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        NSCursor.hide()
        v.startAnimation()
    }

    /// Any key or click wakes it. Moving the mouse does too, once it has gone a little
    /// way, and not in the first moment (the click on Play can leave it twitching).
    private static func shouldWake(_ event: NSEvent) -> Bool {
        switch event.type {
        case .mouseMoved, .scrollWheel:
            guard Date().timeIntervalSince(startedAt) > 1 else { return false }
            let p = NSEvent.mouseLocation
            return hypot(p.x - startMouse.x, p.y - startMouse.y) > 12
        default:
            return Date().timeIntervalSince(startedAt) > 0.3
        }
    }

    static func stop() {
        guard let w = window else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        saver?.stopAnimation()
        saver = nil
        window = nil
        NSCursor.unhide()
        w.orderOut(nil)
        w.contentView = nil
        w.close()
    }
}
