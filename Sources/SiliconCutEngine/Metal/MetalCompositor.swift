import Foundation
import Metal
import QuartzCore
import CoreVideo
import CoreMedia
import simd
import os
import SiliconCutCore

// MARK: - Swift-side Uniform Mirrors (16-byte aligned with Shaders.metal)

struct LayerUniformsGPU {
    var panZoomRot: SIMD4<Float>
    var crop: SIMD4<Float>
    var visualFlags: SIMD4<Float>
    var chromaKeyColor: SIMD4<Float>
    var chromaParams: SIMD4<Float>
    var colorGrade: SIMD4<Float>
}

struct TransitionUniformsGPU {
    var transitionType: Int32
    var progress: Float
    var ftbProgress: Float
    var feather: Float
}

struct MatteUniformsGPU {
    var color: SIMD4<Float>
    var time: Float
    var mode: Float
    var padding: SIMD2<Float> = .zero
}

/// Zero-copy Apple Silicon GPU compositor powered by Metal + CVMetalTextureCache.
/// Renders Preview, Program (with transitions + 4 Overlay DSK channels), and produces
/// IOSurface-backed CVPixelBuffers directly consumable by VideoToolbox & AVAssetWriter.
public final class MetalCompositor: @unchecked Sendable {
    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue

    private var textureCache: CVMetalTextureCache?
    private var pixelBufferPool: CVPixelBufferPool?
    private var currentWidth: Int = 1920
    private var currentHeight: Int = 1080

    private let nv12Pipeline: MTLRenderPipelineState
    private let patternPipeline: MTLRenderPipelineState
    private let layerPipeline: MTLRenderPipelineState
    private let transitionPipeline: MTLRenderPipelineState

    // Intermediate GPU textures for PVW, PGM-Base, and Final PGM output
    private var previewTexture: MTLTexture?
    private var programBaseTexture: MTLTexture?
    private var finalProgramTexture: MTLTexture?

    private let frameLock = OSAllocatedUnfairLock<(preview: MTLTexture?, program: MTLTexture?)>(
        initialState: (nil, nil)
    )
    private let startTime = CFAbsoluteTimeGetCurrent()

    /// Callback invoked on every composited Program frame with zero-copy IOSurface CVPixelBuffer.
    public var onProgramPixelBuffer: ((CVPixelBuffer, CMTime) -> Void)?

    /// Callback invoked with live GPU frame time telemetry (in ms).
    public var onFrameTelemetry: ((Double) -> Void)?

    public init?() {
        guard let dev = MTLCreateSystemDefaultDevice(),
              let queue = dev.makeCommandQueue() else {
            return nil
        }
        self.device = dev
        self.commandQueue = queue

        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, dev, nil, &textureCache)

        guard let library = Self.loadShaderLibrary(device: dev) else {
            return nil
        }

        do {
            self.nv12Pipeline = try Self.makePipeline(
                device: dev, library: library,
                vertex: "fullscreenQuadVertex", fragment: "nv12ToBGRAFragment",
                blending: false
            )
            self.patternPipeline = try Self.makePipeline(
                device: dev, library: library,
                vertex: "fullscreenQuadVertex", fragment: "testPatternFragment",
                blending: false
            )
            self.layerPipeline = try Self.makePipeline(
                device: dev, library: library,
                vertex: "fullscreenQuadVertex", fragment: "layerCompositeFragment",
                blending: true
            )
            self.transitionPipeline = try Self.makePipeline(
                device: dev, library: library,
                vertex: "fullscreenQuadVertex", fragment: "transitionFragment",
                blending: false
            )
        } catch {
            print("[MetalCompositor] Pipeline creation failed: \(error)")
            return nil
        }

        configureRenderTargets(width: currentWidth, height: currentHeight)
    }

    // MARK: - Shader Library Loader (Works in both Xcode .app & SwiftPM)

    private static func loadShaderLibrary(device: MTLDevice) -> MTLLibrary? {
        if let defaultLib = device.makeDefaultLibrary() {
            return defaultLib
        }
        if let url = Bundle.main.url(forResource: "Shaders", withExtension: "metal"),
           let source = try? String(contentsOf: url, encoding: .utf8),
           let compiled = try? device.makeLibrary(source: source, options: nil) {
            return compiled
        }
        if let compiled = try? device.makeLibrary(source: EmbeddedMetalShaders.source, options: nil) {
            return compiled
        }
        return nil
    }

    private static func makePipeline(
        device: MTLDevice,
        library: MTLLibrary,
        vertex: String,
        fragment: String,
        blending: Bool
    ) throws -> MTLRenderPipelineState {
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name: vertex)
        desc.fragmentFunction = library.makeFunction(name: fragment)
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm

        if blending {
            let att = desc.colorAttachments[0]!
            att.isBlendingEnabled = true
            att.rgbBlendOperation = .add
            att.alphaBlendOperation = .add
            att.sourceRGBBlendFactor = .sourceAlpha
            att.destinationRGBBlendFactor = .oneMinusSourceAlpha
            att.sourceAlphaBlendFactor = .one
            att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }

        return try device.makeRenderPipelineState(descriptor: desc)
    }

    // MARK: - Render Target & Zero-Copy PixelBuffer Pool

    public func configureRenderTargets(width: Int, height: Int) {
        currentWidth = max(320, width)
        currentHeight = max(240, height)

        let texDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: currentWidth,
            height: currentHeight,
            mipmapped: false
        )
        texDesc.usage = [.renderTarget, .shaderRead]
        // Apple Silicon Unified Memory: private GPU target for fastest TBDR tile memory
        texDesc.storageMode = .private

        previewTexture = device.makeTexture(descriptor: texDesc)
        programBaseTexture = device.makeTexture(descriptor: texDesc)
        finalProgramTexture = device.makeTexture(descriptor: texDesc)

        // IOSurface-backed CVPixelBufferPool so Metal renders directly into VideoToolbox input memory
        let poolAttrs: [String: Any] = [
            kCVPixelBufferPoolMinimumBufferCountKey as String: 4
        ]
        let bufferAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: currentWidth,
            kCVPixelBufferHeightKey as String: currentHeight,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ]

        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(
            kCFAllocatorDefault,
            poolAttrs as CFDictionary,
            bufferAttrs as CFDictionary,
            &pool
        )
        pixelBufferPool = pool
    }

    // MARK: - Latest Rendered Textures (for SwiftUI MTKView Monitors)

    public var latestPreviewTexture: MTLTexture? {
        frameLock.withLock { $0.preview }
    }

    public var latestProgramTexture: MTLTexture? {
        frameLock.withLock { $0.program }
    }

    /// Renders any source MTLTexture scaled cleanly with bilinear filtering into a CAMetalDrawable (MTKView / External HDMI).
    public func present(texture: MTLTexture, to drawable: CAMetalDrawable) {
        guard let cmd = commandQueue.makeCommandBuffer() else { return }
        let rpd = MTLRenderPassDescriptor()
        rpd.colorAttachments[0].texture = drawable.texture
        rpd.colorAttachments[0].loadAction = .clear
        rpd.colorAttachments[0].clearColor = MTLClearColorMake(0.03, 0.04, 0.06, 1.0)
        rpd.colorAttachments[0].storeAction = .store

        if let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) {
            drawLayer(
                encoder: enc,
                texture: texture,
                transform: InputTransform(),
                chroma: ChromaKeySettings(isEnabled: false),
                grade: ColorGradeSettings()
            )
            enc.endEncoding()
        }
        cmd.present(drawable)
        cmd.commit()
    }

    // MARK: - Zero-Copy CVPixelBuffer -> MTLTexture Binding

    public func makeTexture(from pixelBuffer: CVPixelBuffer, commandBuffer: MTLCommandBuffer) -> MTLTexture? {
        guard let cache = textureCache else { return nil }
        let format = CVPixelBufferGetPixelFormatType(pixelBuffer)
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)

        if format == kCVPixelFormatType_32BGRA {
            var cvTex: CVMetalTexture?
            let status = CVMetalTextureCacheCreateTextureFromImage(
                kCFAllocatorDefault, cache, pixelBuffer, nil,
                .bgra8Unorm, width, height, 0, &cvTex
            )
            if status == kCVReturnSuccess, let cvTex {
                return CVMetalTextureGetTexture(cvTex)
            }
            return nil
        }

        // Bi-planar YCbCr 4:2:0 (NV12) from AVCaptureSession / ScreenCaptureKit / VideoToolbox
        if format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
           format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange {
            var lumaCV: CVMetalTexture?
            var chromaCV: CVMetalTexture?
            let s1 = CVMetalTextureCacheCreateTextureFromImage(
                kCFAllocatorDefault, cache, pixelBuffer, nil,
                .r8Unorm, width, height, 0, &lumaCV
            )
            let s2 = CVMetalTextureCacheCreateTextureFromImage(
                kCFAllocatorDefault, cache, pixelBuffer, nil,
                .rg8Unorm, width / 2, height / 2, 1, &chromaCV
            )
            guard s1 == kCVReturnSuccess, s2 == kCVReturnSuccess,
                  let lumaTex = lumaCV.flatMap({ CVMetalTextureGetTexture($0) }),
                  let chromaTex = chromaCV.flatMap({ CVMetalTextureGetTexture($0) }) else {
                return nil
            }

            let outDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false
            )
            outDesc.usage = [.renderTarget, .shaderRead]
            outDesc.storageMode = .private
            guard let bgraTex = device.makeTexture(descriptor: outDesc) else { return nil }

            let rpd = MTLRenderPassDescriptor()
            rpd.colorAttachments[0].texture = bgraTex
            rpd.colorAttachments[0].loadAction = .dontCare
            rpd.colorAttachments[0].storeAction = .store

            if let enc = commandBuffer.makeRenderCommandEncoder(descriptor: rpd) {
                enc.setRenderPipelineState(nv12Pipeline)
                enc.setFragmentTexture(lumaTex, index: 0)
                enc.setFragmentTexture(chromaTex, index: 1)
                enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
                enc.endEncoding()
            }
            return bgraTex
        }

        return nil
    }

    // MARK: - Master 60fps Frame Render Pass

    /// Composites Preview, Program, Active Transition, MultiView PiP layers, and Overlays 1..4 on GPU.
    public func renderFrame(
        snapshot: RenderSnapshot,
        sourceProvider: (UUID, MTLCommandBuffer) -> MTLTexture?,
        presentationTime: CMTime
    ) {
        let frameStart = CFAbsoluteTimeGetCurrent()

        if snapshot.resolution.width != currentWidth || snapshot.resolution.height != currentHeight {
            configureRenderTargets(width: snapshot.resolution.width, height: snapshot.resolution.height)
        }

        guard let cmd = commandQueue.makeCommandBuffer(),
              let pvwTarget = previewTexture,
              let pgmBaseTarget = programBaseTexture,
              let pgmOutTarget = finalProgramTexture else {
            return
        }

        // 1. Render Preview Bus
        if let pvwID = snapshot.previewInputID, let pvwInput = snapshot.inputsByID[pvwID] {
            renderInputScene(
                input: pvwInput,
                into: pvwTarget,
                snapshot: snapshot,
                sourceProvider: sourceProvider,
                commandBuffer: cmd
            )
        } else {
            renderPattern(into: pvwTarget, mode: 0, hexColor: "#090D16", commandBuffer: cmd)
        }

        // 2. Render Program Base Bus
        if let pgmID = snapshot.programInputID, let pgmInput = snapshot.inputsByID[pgmID] {
            renderInputScene(
                input: pgmInput,
                into: pgmBaseTarget,
                snapshot: snapshot,
                sourceProvider: sourceProvider,
                commandBuffer: cmd
            )
        } else {
            renderPattern(into: pgmBaseTarget, mode: 0, hexColor: "#000000", commandBuffer: cmd)
        }

        // 3. Pre-resolve all active Overlay textures BEFORE opening the Program render encoder
        // (avoids nested MTLRenderCommandEncoder assertions when NV12 conversion runs on `cmd`).
        var resolvedOverlays: [(texture: MTLTexture, transform: InputTransform, chroma: ChromaKeySettings, grade: ColorGradeSettings)] = []
        for overlay in snapshot.overlays where overlay.isVisible && overlay.opacity > 0.001 {
            guard let ovID = overlay.inputID,
                  let ovInput = snapshot.inputsByID[ovID],
                  let ovTex = sourceProvider(ovID, cmd) else {
                continue
            }
            var ovTransform = ovInput.transform
            ovTransform.opacity *= overlay.opacity
            resolvedOverlays.append((ovTex, ovTransform, ovInput.chromaKey, ovInput.colorGrade))
        }

        // 4. Execute Transition Shader + Downstream Overlays 1..4 into dedicated GPU renderTarget (`pgmOutTarget`)
        let transPass = MTLRenderPassDescriptor()
        transPass.colorAttachments[0].texture = pgmOutTarget
        transPass.colorAttachments[0].loadAction = .clear
        transPass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1)
        transPass.colorAttachments[0].storeAction = .store

        if let enc = cmd.makeRenderCommandEncoder(descriptor: transPass) {
            enc.setRenderPipelineState(transitionPipeline)
            enc.setFragmentTexture(pgmBaseTarget, index: 0)
            enc.setFragmentTexture(pvwTarget, index: 1)

            var uniforms = TransitionUniformsGPU(
                transitionType: snapshot.transition.activeType.shaderCode,
                progress: snapshot.transition.isTransitioning ? snapshot.transition.progress : 0.0,
                ftbProgress: snapshot.transition.fadeToBlackProgress,
                feather: 0.035
            )
            enc.setFragmentBytes(&uniforms, length: MemoryLayout<TransitionUniformsGPU>.stride, index: 0)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)

            for item in resolvedOverlays {
                drawLayer(
                    encoder: enc,
                    texture: item.texture,
                    transform: item.transform,
                    chroma: item.chroma,
                    grade: item.grade
                )
            }

            enc.endEncoding()
        }

        // 5. Copy Program GPU texture into an IOSurface-backed CVPixelBuffer ONLY when outputs listen
        var outputPixelBuffer: CVPixelBuffer?
        var retainedCVTex: CVMetalTexture?
        if onProgramPixelBuffer != nil, let pool = pixelBufferPool, let cache = textureCache {
            var pb: CVPixelBuffer?
            if CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pb) == kCVReturnSuccess,
               let pb {
                let usageAttrs: [String: Any] = [
                    kCVMetalTextureUsage as String: MTLTextureUsage.renderTarget.union(.shaderRead).rawValue
                ]
                var cvTex: CVMetalTexture?
                if CVMetalTextureCacheCreateTextureFromImage(
                    kCFAllocatorDefault, cache, pb, usageAttrs as CFDictionary,
                    .bgra8Unorm, currentWidth, currentHeight, 0, &cvTex
                ) == kCVReturnSuccess,
                   let cvTex,
                   let dstTex = CVMetalTextureGetTexture(cvTex),
                   let blit = cmd.makeBlitCommandEncoder() {
                    let copyW = min(pgmOutTarget.width, dstTex.width)
                    let copyH = min(pgmOutTarget.height, dstTex.height)
                    blit.copy(
                        from: pgmOutTarget,
                        sourceSlice: 0,
                        sourceLevel: 0,
                        sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                        sourceSize: MTLSize(width: copyW, height: copyH, depth: 1),
                        to: dstTex,
                        destinationSlice: 0,
                        destinationLevel: 0,
                        destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
                    )
                    blit.endEncoding()
                    outputPixelBuffer = pb
                    retainedCVTex = cvTex
                }
            }
        }

        cmd.addCompletedHandler { [weak self] _ in
            _ = retainedCVTex // Keep CVMetalTexture alive until GPU finishes blit
            guard let self else { return }
            let elapsedMs = (CFAbsoluteTimeGetCurrent() - frameStart) * 1000.0
            self.onFrameTelemetry?(elapsedMs)
            if let pb = outputPixelBuffer {
                self.onProgramPixelBuffer?(pb, presentationTime)
            }
        }

        cmd.commit()

        frameLock.withLock { state in
            state.preview = pvwTarget
            state.program = pgmOutTarget
        }

        if let cache = textureCache {
            CVMetalTextureCacheFlush(cache, 0)
        }
    }

    // MARK: - Scene & MultiView Rendering Helpers

    private func renderInputScene(
        input: VideoInput,
        into target: MTLTexture,
        snapshot: RenderSnapshot,
        sourceProvider: (UUID, MTLCommandBuffer) -> MTLTexture?,
        commandBuffer: MTLCommandBuffer
    ) {
        if input.kind == .colorBars {
            renderPattern(into: target, mode: 1, hexColor: "#000000", commandBuffer: commandBuffer)
        } else if input.kind == .colorMatte {
            renderPattern(into: target, mode: 0, hexColor: input.matteColorHex, commandBuffer: commandBuffer)
        } else {
            // Resolve base and sub-layer textures BEFORE opening the render command encoder
            // to guarantee zero nested MTLRenderCommandEncoder assertions.
            let baseTex = sourceProvider(input.id, commandBuffer)
            var subLayers: [(texture: MTLTexture, transform: InputTransform, chroma: ChromaKeySettings, grade: ColorGradeSettings)] = []
            for layer in input.multiViewLayers where layer.isEnabled {
                if let subInput = snapshot.inputsByID[layer.sourceInputID],
                   let subTex = sourceProvider(subInput.id, commandBuffer) {
                    subLayers.append((subTex, layer.transform, subInput.chromaKey, subInput.colorGrade))
                }
            }

            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = target
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].clearColor = MTLClearColorMake(0.03, 0.04, 0.07, 1.0)
            pass.colorAttachments[0].storeAction = .store

            if let enc = commandBuffer.makeRenderCommandEncoder(descriptor: pass) {
                if let baseTex {
                    drawLayer(
                        encoder: enc,
                        texture: baseTex,
                        transform: input.transform,
                        chroma: input.chromaKey,
                        grade: input.colorGrade
                    )
                }
                for sub in subLayers {
                    drawLayer(
                        encoder: enc,
                        texture: sub.texture,
                        transform: sub.transform,
                        chroma: sub.chroma,
                        grade: sub.grade
                    )
                }
                enc.endEncoding()
            }
        }
    }

    private func renderPattern(
        into target: MTLTexture,
        mode: Float,
        hexColor: String,
        commandBuffer: MTLCommandBuffer
    ) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store

        if let enc = commandBuffer.makeRenderCommandEncoder(descriptor: pass) {
            enc.setRenderPipelineState(patternPipeline)
            var u = MatteUniformsGPU(
                color: Self.parseHexRGBA(hexColor),
                time: Float(CFAbsoluteTimeGetCurrent() - startTime),
                mode: mode
            )
            enc.setFragmentBytes(&u, length: MemoryLayout<MatteUniformsGPU>.stride, index: 0)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            enc.endEncoding()
        }
    }

    private func drawLayer(
        encoder: MTLRenderCommandEncoder,
        texture: MTLTexture,
        transform: InputTransform,
        chroma: ChromaKeySettings,
        grade: ColorGradeSettings
    ) {
        encoder.setRenderPipelineState(layerPipeline)
        encoder.setFragmentTexture(texture, index: 0)

        let aspect = Float(currentWidth) / Float(max(1, currentHeight))
        var u = LayerUniformsGPU(
            panZoomRot: SIMD4<Float>(
                transform.panX,
                transform.panY,
                transform.zoom,
                transform.rotationDegrees * .pi / 180.0
            ),
            crop: SIMD4<Float>(
                transform.cropLeft,
                transform.cropRight,
                transform.cropTop,
                transform.cropBottom
            ),
            visualFlags: SIMD4<Float>(
                transform.opacity,
                transform.cornerRadius,
                transform.mirrorHorizontal ? 1.0 : 0.0,
                chroma.isEnabled ? 1.0 : 0.0
            ),
            chromaKeyColor: SIMD4<Float>(
                chroma.keyColorRed,
                chroma.keyColorGreen,
                chroma.keyColorBlue,
                chroma.similarity
            ),
            chromaParams: SIMD4<Float>(
                chroma.smoothness,
                chroma.spillSuppression,
                grade.exposure,
                grade.contrast
            ),
            colorGrade: SIMD4<Float>(
                grade.saturation,
                grade.temperature,
                grade.gamma,
                aspect
            )
        )
        encoder.setFragmentBytes(&u, length: MemoryLayout<LayerUniformsGPU>.stride, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    public static func parseHexRGBA(_ hex: String) -> SIMD4<Float> {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: clean).scanHexInt64(&value)
        let r = Float((value >> 16) & 0xFF) / 255.0
        let g = Float((value >> 8) & 0xFF) / 255.0
        let b = Float(value & 0xFF) / 255.0
        return SIMD4<Float>(r, g, b, 1.0)
    }
}
