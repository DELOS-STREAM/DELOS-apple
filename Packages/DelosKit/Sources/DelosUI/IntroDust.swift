import MetalKit
import OSLog
import SwiftUI

struct IntroDust {
    let time: Double
    let center: CGPoint
    let side: Double
    let stageScale: Double
    let size: CGSize
    let accent: RGBA
    let accent2: RGBA

    @MainActor fileprivate func update(_ view: IntroDustView) {
        view.uniforms = IntroDustUniforms(
            viewport: SIMD4(Float(size.width), Float(size.height), Float(time), Float(side)),
            center: SIMD4(Float(center.x), Float(center.y), Float(stageScale), Float(IntroTimeline.bump(time))),
            accent: SIMD4(Float(accent.red), Float(accent.green), Float(accent.blue), 1),
            accent2: SIMD4(Float(accent2.red), Float(accent2.green), Float(accent2.blue), 1))
        view.draw()
    }
}

#if os(macOS)
extension IntroDust: NSViewRepresentable {
    func makeNSView(context: Context) -> IntroDustView { IntroDustView() }
    func updateNSView(_ view: IntroDustView, context: Context) { update(view) }
}
#else
extension IntroDust: UIViewRepresentable {
    func makeUIView(context: Context) -> IntroDustView { IntroDustView() }
    func updateUIView(_ view: IntroDustView, context: Context) { update(view) }
}
#endif

private struct IntroDustUniforms {
    var viewport = SIMD4<Float>.zero
    var center = SIMD4<Float>.zero
    var accent = SIMD4<Float>.zero
    var accent2 = SIMD4<Float>.zero
}

/// 1,200 instanced quads, not a full-screen fragment loop over 1,200 particles.
@MainActor final class IntroDustView: MTKView {
    fileprivate var uniforms = IntroDustUniforms()
    private var pipeline: (any MTLRenderPipelineState)?
    private var commands: (any MTLCommandQueue)?

    init() {
        let device = MTLCreateSystemDefaultDevice()
        super.init(frame: .zero, device: device)
        isPaused = true
        enableSetNeedsDisplay = false
        clearColor = MTLClearColorMake(0, 0, 0, 0)
        colorPixelFormat = .bgra8Unorm
        framebufferOnly = true
        #if os(macOS)
        wantsLayer = true
        layer?.isOpaque = false
        #else
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        #endif
        do {
            guard let device else { return }
            let library = try device.makeDefaultLibrary(bundle: .module)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "delosIntroDustVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "delosIntroDustFragment")
            let color = descriptor.colorAttachments[0]!
            color.pixelFormat = colorPixelFormat
            color.isBlendingEnabled = true
            color.sourceRGBBlendFactor = .sourceAlpha
            color.destinationRGBBlendFactor = .one
            color.sourceAlphaBlendFactor = .one
            color.destinationAlphaBlendFactor = .one
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
            commands = device.makeCommandQueue()
        } catch {
            Logger(subsystem: "io.github.meitoncz.delos", category: "Intro").error("Dust pipeline failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func draw(_ rect: CGRect) {
        guard let pipeline, let commands, let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let buffer = commands.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        withUnsafeBytes(of: &uniforms) { bytes in
            if let address = bytes.baseAddress { encoder.setVertexBytes(address, length: bytes.count, index: 0) }
        }
        let time = uniforms.viewport.z
        let onlySparks = time >= 8350
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6,
                               instanceCount: onlySparks ? 400 : time > 6850 ? 1200 : 800,
                               baseInstance: onlySparks ? 800 : 0)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }
}
