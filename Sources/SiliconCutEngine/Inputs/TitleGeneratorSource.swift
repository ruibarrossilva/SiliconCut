import Foundation
import CoreGraphics
import CoreText
import AppKit
import Metal
import os
import SiliconCutCore

/// Live Broadcast CG (Character Generator) rendering Lower-Thirds, Live Bugs, Headlines,
/// and Sports Scoreboards directly into RGBA Metal textures with clean alpha transparency.
public final class TitleGeneratorSource: VideoSource, @unchecked Sendable {
    public let inputID: UUID
    private let device: MTLDevice
    private let stateLock = OSAllocatedUnfairLock<(config: TitleConfiguration, texture: MTLTexture?)>(
        initialState: (TitleConfiguration(), nil)
    )
    public private(set) var isRunning: Bool = false

    private let width = 1920
    private let height = 1080

    public init(inputID: UUID, device: MTLDevice, configuration: TitleConfiguration) {
        self.inputID = inputID
        self.device = device
        let tex = Self.rasterize(config: configuration, device: device, width: width, height: height)
        self.stateLock.withLock { state in
            state.config = configuration
            state.texture = tex
        }
    }

    public func start() async {
        isRunning = true
    }

    public func stop() async {
        isRunning = false
    }

    public func update(configuration: TitleConfiguration) {
        let tex = Self.rasterize(config: configuration, device: device, width: width, height: height)
        stateLock.withLock { state in
            state.config = configuration
            state.texture = tex
        }
    }

    public func latestTexture(compositor: MetalCompositor, commandBuffer: MTLCommandBuffer) -> MTLTexture? {
        stateLock.withLock { $0.texture }
    }

    // MARK: - CoreGraphics -> MTLTexture Broadcast Rasterizer

    private static func rasterize(
        config: TitleConfiguration,
        device: MTLDevice,
        width: Int,
        height: Int
    ) -> MTLTexture? {
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

        let rendered: Bool = pixels.withUnsafeMutableBytes { rawBuf in
            guard let baseAddress = rawBuf.baseAddress,
                  let ctx = CGContext(
                    data: baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo
                  ) else {
                return false
            }

            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            ctx.setShouldSmoothFonts(true)

            let accent = nsColor(hex: config.accentHex)

            switch config.style {
            case .lowerThirdModern:
                drawLowerThirdModern(ctx: ctx, config: config, accent: accent)
            case .lowerThirdBreaking:
                drawLowerThirdBreaking(ctx: ctx, config: config, accent: accent)
            case .centerHeadline:
                drawCenterHeadline(ctx: ctx, config: config, accent: accent)
            case .cornerBug:
                drawCornerBug(ctx: ctx, config: config, accent: accent)
            case .scoreboard:
                drawScoreboard(ctx: ctx, config: config, accent: accent)
            }
            return true
        }

        guard rendered else { return nil }

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        desc.usage = [.shaderRead]
        desc.storageMode = .shared

        guard let texture = device.makeTexture(descriptor: desc) else { return nil }
        pixels.withUnsafeBytes { rawBuf in
            if let base = rawBuf.baseAddress {
                texture.replace(
                    region: MTLRegionMake2D(0, 0, width, height),
                    mipmapLevel: 0,
                    withBytes: base,
                    bytesPerRow: bytesPerRow
                )
            }
        }
        return texture
    }

    private static func drawLowerThirdModern(ctx: CGContext, config: TitleConfiguration, accent: NSColor) {
        // Glassmorphic dark broadcast plate at bottom-left
        let plateRect = CGRect(x: 96, y: 84, width: 1080, height: 146)
        let platePath = CGPath(roundedRect: plateRect, cornerWidth: 14, cornerHeight: 14, transform: nil)
        ctx.setFillColor(NSColor(calibratedWhite: 0.06, alpha: 0.88).cgColor)
        ctx.addPath(platePath)
        ctx.fillPath()

        // Vertical broadcast accent bar
        let barRect = CGRect(x: 96, y: 84, width: 14, height: 146)
        ctx.setFillColor(accent.cgColor)
        ctx.fill(barRect)

        drawText(ctx: ctx, text: config.headline, x: 136, y: 158, fontSize: 40, weight: .bold, color: .white)
        drawText(ctx: ctx, text: config.subtitle, x: 136, y: 108, fontSize: 24, weight: .medium, color: NSColor(calibratedWhite: 0.82, alpha: 1))
    }

    private static func drawLowerThirdBreaking(ctx: CGContext, config: TitleConfiguration, accent: NSColor) {
        let banner = CGRect(x: 0, y: 64, width: 1920, height: 120)
        ctx.setFillColor(NSColor(calibratedWhite: 0.05, alpha: 0.94).cgColor)
        ctx.fill(banner)

        let badge = CGRect(x: 72, y: 184, width: 260, height: 48)
        ctx.setFillColor(accent.cgColor)
        ctx.fill(badge)
        drawText(ctx: ctx, text: "URGENTE • AO VIVO", x: 92, y: 196, fontSize: 22, weight: .heavy, color: .white)
        drawText(ctx: ctx, text: config.headline, x: 72, y: 126, fontSize: 38, weight: .bold, color: .white)
        drawText(ctx: ctx, text: config.subtitle, x: 72, y: 82, fontSize: 22, weight: .regular, color: NSColor(calibratedWhite: 0.85, alpha: 1))
    }

    private static func drawCenterHeadline(ctx: CGContext, config: TitleConfiguration, accent: NSColor) {
        let box = CGRect(x: 260, y: 420, width: 1400, height: 240)
        let path = CGPath(roundedRect: box, cornerWidth: 20, cornerHeight: 20, transform: nil)
        ctx.setFillColor(NSColor(calibratedWhite: 0.05, alpha: 0.84).cgColor)
        ctx.addPath(path)
        ctx.fillPath()

        ctx.setFillColor(accent.cgColor)
        ctx.fill(CGRect(x: 260, y: 648, width: 1400, height: 12))

        drawText(ctx: ctx, text: config.headline, x: 320, y: 540, fontSize: 54, weight: .heavy, color: .white)
        drawText(ctx: ctx, text: config.subtitle, x: 320, y: 468, fontSize: 28, weight: .medium, color: NSColor(calibratedWhite: 0.85, alpha: 1))
    }

    private static func drawCornerBug(ctx: CGContext, config: TitleConfiguration, accent: NSColor) {
        let badge = CGRect(x: 1560, y: 956, width: 280, height: 64)
        let path = CGPath(roundedRect: badge, cornerWidth: 12, cornerHeight: 12, transform: nil)
        ctx.setFillColor(NSColor(calibratedWhite: 0.06, alpha: 0.85).cgColor)
        ctx.addPath(path)
        ctx.fillPath()

        // Red live dot
        ctx.setFillColor(accent.cgColor)
        ctx.fillEllipse(in: CGRect(x: 1582, y: 978, width: 20, height: 20))
        drawText(ctx: ctx, text: "AO VIVO", x: 1616, y: 973, fontSize: 28, weight: .heavy, color: .white)
    }

    private static func drawScoreboard(ctx: CGContext, config: TitleConfiguration, accent: NSColor) {
        let plate = CGRect(x: 88, y: 936, width: 640, height: 84)
        let path = CGPath(roundedRect: plate, cornerWidth: 12, cornerHeight: 12, transform: nil)
        ctx.setFillColor(NSColor(calibratedWhite: 0.06, alpha: 0.90).cgColor)
        ctx.addPath(path)
        ctx.fillPath()

        // Home accent block
        ctx.setFillColor(accent.cgColor)
        ctx.fill(CGRect(x: 88, y: 936, width: 16, height: 84))

        drawText(ctx: ctx, text: config.teamHome, x: 126, y: 960, fontSize: 34, weight: .heavy, color: .white)
        drawText(ctx: ctx, text: "\(config.scoreHome)  -  \(config.scoreAway)", x: 266, y: 958, fontSize: 38, weight: .black, color: NSColor(calibratedRed: 1.0, green: 0.84, blue: 0.25, alpha: 1))
        drawText(ctx: ctx, text: config.teamAway, x: 438, y: 960, fontSize: 34, weight: .heavy, color: .white)
        drawText(ctx: ctx, text: config.subtitle, x: 540, y: 966, fontSize: 20, weight: .semibold, color: NSColor(calibratedWhite: 0.82, alpha: 1))
    }

    private static func drawText(
        ctx: CGContext,
        text: String,
        x: CGFloat,
        y: CGFloat,
        fontSize: CGFloat,
        weight: NSFont.Weight,
        color: NSColor
    ) {
        let font = NSFont.systemFont(ofSize: fontSize, weight: weight)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attrStr)
        ctx.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(line, ctx)
    }

    private static func nsColor(hex: String) -> NSColor {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: clean).scanHexInt64(&value)
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        return NSColor(calibratedRed: r, green: g, blue: b, alpha: 1.0)
    }
}
