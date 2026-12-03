import AppKit
import AVKit
import SwiftUI

@MainActor
final class VideoPopoutWindowController {
    private var window: NSWindow?

    func show(player: AVPlayer, videoWidth: Double, videoHeight: Double) {
        close()

        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let isPortrait = videoHeight > videoWidth && videoWidth > 0
        let aspect = (videoWidth > 0 && videoHeight > 0) ? (videoWidth / videoHeight) : (16.0 / 9.0)

        let popoutFrame: NSRect
        if isPortrait {
            // Portrait: place alongside the control panel to the left
            var height = min(visible.height * 0.82, 760.0)
            var width = height * aspect
            if width < 240.0 {
                width = 240.0
                height = width / aspect
            }
            if let mainWindow = NSApp.windows.first(where: { $0.isVisible && $0.title == "SoundGood" }) {
                let x = max(visible.minX + 16, mainWindow.frame.minX - width - 16)
                let y = mainWindow.frame.midY - height / 2.0
                popoutFrame = NSRect(x: x, y: max(visible.minY + 16, y), width: width, height: height)
            } else {
                popoutFrame = NSRect(x: visible.minX + 40, y: visible.midY - height / 2.0, width: width, height: height)
            }
        } else {
            // Landscape or Square: 50% of screen width, offset 30% left and 30% up of center;
            // Control panel offset 20% right and 20% down of center, on top.
            var width = visible.width * 0.50
            var height = width / max(0.5, aspect)
            let maxHeight = visible.height * 0.72
            if height > maxHeight {
                height = maxHeight
                width = height * aspect
            }
            let centerX = visible.midX - visible.width * 0.30
            let centerY = visible.midY + visible.height * 0.30
            let x = max(visible.minX + 12, min(visible.maxX - width - 12, centerX - width / 2.0))
            let y = max(visible.minY + 12, min(visible.maxY - height - 12, centerY - height / 2.0))
            popoutFrame = NSRect(x: x, y: y, width: width, height: height)

            if let mainWindow = NSApp.windows.first(where: { $0.title == "SoundGood" }) {
                let cpWidth = mainWindow.frame.width
                let cpHeight = mainWindow.frame.height
                let cpCenterX = visible.midX + visible.width * 0.20
                let cpCenterY = visible.midY - visible.height * 0.20
                let cpX = max(visible.minX + 12, min(visible.maxX - cpWidth - 12, cpCenterX - cpWidth / 2.0))
                let cpY = max(visible.minY + 12, min(visible.maxY - cpHeight - 12, cpCenterY - cpHeight / 2.0))
                mainWindow.setFrameOrigin(NSPoint(x: cpX, y: cpY))
                mainWindow.makeKeyAndOrderFront(nil)
            }
        }

        let contentView = VideoPlayer(player: player)
            .background(Color.black)
            .allowsHitTesting(false)

        let hosting = NSHostingView(rootView: contentView)
        let win = NSWindow(
            contentRect: popoutFrame,
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "SoundGood Preview"
        win.contentView = hosting
        win.contentAspectRatio = NSSize(width: aspect, height: 1.0)
        win.isReleasedWhenClosed = false
        win.orderFront(nil)

        // Ensure control panel stays on top for landscape/square layout
        if !isPortrait, let mainWindow = NSApp.windows.first(where: { $0.title == "SoundGood" }) {
            mainWindow.makeKeyAndOrderFront(nil)
        }

        self.window = win
    }

    func close() {
        window?.close()
        window = nil
    }
}
