import Foundation
import AppKit
import MetalKit

/// Clean Fullscreen Program Output sent directly to an external HDMI / Thunderbolt monitor
/// (or secondary AirPlay/SDI display) via a borderless Metal-backed NSWindow.
@MainActor
public final class ExternalDisplayOutput {
    private var window: NSWindow?
    private var renderer: ExternalMetalViewDelegate?
    public private(set) var isActive: Bool = false

    public init() {}

    public func toggle(compositor: MetalCompositor) {
        if isActive {
            stop()
        } else {
            start(compositor: compositor)
        }
    }

    public func start(compositor: MetalCompositor) {
        stop()
        // Prefer secondary HDMI/Thunderbolt screen; fall back to main screen window if only 1 display
        let targetScreen = NSScreen.screens.count > 1 ? NSScreen.screens[1] : NSScreen.main
        guard let screen = targetScreen else { return }

        let frame = NSScreen.screens.count > 1
            ? screen.frame
            : NSRect(x: screen.visibleFrame.midX - 480, y: screen.visibleFrame.midY - 270, width: 960, height: 540)

        let style: NSWindow.StyleMask = NSScreen.screens.count > 1
            ? [.borderless]
            : [.titled, .closable, .resizable]

        let win = NSWindow(contentRect: frame, styleMask: style, backing: .buffered, defer: false, screen: screen)
        win.title = "SiliconCut — Program Output (Fullscreen)"
        win.backgroundColor = .black
        win.level = NSScreen.screens.count > 1 ? .screenSaver : .floating
        win.isReleasedWhenClosed = false

        let mtkView = MTKView(frame: NSRect(origin: .zero, size: frame.size), device: compositor.device)
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.framebufferOnly = false
        mtkView.preferredFramesPerSecond = 60
        mtkView.autoresizingMask = [.width, .height]

        let delegate = ExternalMetalViewDelegate(compositor: compositor)
        mtkView.delegate = delegate

        win.contentView = mtkView
        win.makeKeyAndOrderFront(nil)

        self.renderer = delegate
        self.window = win
        self.isActive = true
    }

    public func stop() {
        window?.close()
        window = nil
        renderer = nil
        isActive = false
    }
}

private final class ExternalMetalViewDelegate: NSObject, MTKViewDelegate {
    private let compositor: MetalCompositor

    init(compositor: MetalCompositor) {
        self.compositor = compositor
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable,
              let srcTex = compositor.latestProgramTexture else {
            return
        }
        compositor.present(texture: srcTex, to: drawable)
    }
}
