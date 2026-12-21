//
//  EmulatorDisplayView.swift
//  ePhone
//
//  Metal (CoreGraphics fallback) framebuffer view plus multi-touch capture.
//  Guest frames are streamed from the QEMU core each display refresh.
//

import SwiftUI
import Metal
import MetalKit
import QuartzCore
import UIKit

struct EmulatorDisplayView: View {
    @ObservedObject var engine: QEMUEngineManager

    var body: some View {
        GeometryReader { geometry in
            let fitted = Self.fittedSize(guest: engine.displaySize, in: geometry.size)
            ZStack {
                Color.black

                MetalFramebufferView(engine: engine)
                    .frame(width: fitted.width, height: fitted.height)
                    .allowsHitTesting(false)

                MultiTouchView { slot, phase, point in
                    engine.sendTouch(slot: slot, phase: phase, normalizedPoint: point)
                }
                .frame(width: fitted.width, height: fitted.height)
                .allowsHitTesting(true)

                overlay
                    .allowsHitTesting(false)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .clipped()
    }

    /// Scales the guest frame to fit the screen area without stretching it.
    /// A guest with another aspect ratio (the 1024×768 x86 Windows image in a
    /// 9:16 bezel) gets black bars instead of a distorted picture. The touch
    /// view uses the same rect, so taps still line up with the guest.
    private static func fittedSize(guest: CGSize, in bounds: CGSize) -> CGSize {
        let guestWidth = max(guest.width, 1)
        let guestHeight = max(guest.height, 1)
        guard bounds.width > 0, bounds.height > 0 else { return bounds }
        let scale = min(bounds.width / guestWidth, bounds.height / guestHeight)
        return CGSize(width: guestWidth * scale, height: guestHeight * scale)
    }

    @ViewBuilder
    private var overlay: some View {
        switch engine.state {
        case .idle:
            statusPanel(title: "Power off",
                        message: "Tap Boot. A compatible QEMU core must be installed.",
                        symbol: "power")
        case .preparing, .booting:
            if engine.instance.brand == .quantumOS {
                compuxterBootScreen
            } else {
                VStack(spacing: 14) {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: .white))
                        .scaleEffect(1.2)
                    Text(engine.state.label + "…")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundColor(.white.opacity(0.9))
                    Text(engine.jitStatus.badgeText)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundColor(.white.opacity(0.55))
                }
                .padding(22)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.black.opacity(0.65))
                )
            }
        case .running:
            if !engine.hasFramebuffer {
                statusPanel(title: "No framebuffer provider",
                            message: "The core runs, but it does not export ephone_qemu_framebuffer. Link a qemu-ios fork that provides the display hook.",
                            symbol: "display.trianglebadge.exclamationmark")
            } else if !engine.hasGuestFrame() {
                if engine.instance.brand == .quantumOS {
                    compuxterBootScreen
                } else {
                    VStack(spacing: 10) {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: BrandTheme.accent(engine.instance.brand)))
                        Text("Waiting for the guest display")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundColor(.white.opacity(0.8))
                        Text("The phone has not turned on its screen yet. QEMU's own placeholder is ignored. First boot is slow while QEMU translates code.")
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundColor(.white.opacity(0.5))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 230)
                    }
                    .padding(18)
                    .background(Color.black.opacity(0.62))
                    .cornerRadius(14)
                }
            }
        case .failed(let message):
            statusPanel(title: "Boot stopped", message: message, symbol: "exclamationmark.triangle")
        case .stopping:
            statusPanel(title: "Stopping…", message: "The QEMU core is shutting down.", symbol: "power")
        case .stopped:
            statusPanel(title: "Powered off",
                        message: "Tap Boot to start again. Boot needs a compatible core.",
                        symbol: "power")
        }
    }

    /// Compuxter's own boot screen. QuantumOS starts its own kernel directly,
    /// so there is no UEFI or Tianocore screen. ePhone keeps this Compuxter
    /// card until the QuantumOS shell draws its first real frame.
    private var compuxterBootScreen: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: [Color(hex: "8B5CF6"), Color(hex: "3B1D8F")],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 74, height: 74)
                    .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 1))
                Image(systemName: "atom")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundColor(.white)
            }
            Text("Compuxter")
                .font(.system(size: 24, weight: .heavy, design: .rounded))
                .foregroundColor(.white)
            Text("QuantumOS 1.0")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .tracking(1.6)
                .foregroundColor(Color(hex: "B9A5FF"))
            ProgressView()
                .progressViewStyle(CircularProgressViewStyle(tint: .white))
            Text(engine.state == .running
                 ? "QuantumOS is drawing its first screen…"
                 : "Starting the QuantumOS kernel…")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundColor(.white.opacity(0.85))
            Text("No UEFI firmware. Compuxter boots its own kernel and shell. The first boot is slow while QEMU translates code.")
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundColor(.white.opacity(0.5))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 240)
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            LinearGradient(colors: [Color(hex: "140B3A"), Color(hex: "03020A")],
                           startPoint: .top, endPoint: .bottom)
        )
    }

    private func statusPanel(title: String, message: String, symbol: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .light))
                .foregroundColor(BrandTheme.accent(engine.instance.brand))
            Text(title)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundColor(.white)
            Text(message)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(.white.opacity(0.65))
                .multilineTextAlignment(.center)
                .lineLimit(6)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(22)
        .frame(maxWidth: 300)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.black.opacity(0.72))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(BrandTheme.accent(engine.instance.brand).opacity(0.35), lineWidth: 1)
                )
        )
        .padding(18)
    }
}

// MARK: - Metal framebuffer

struct MetalFramebufferView: UIViewRepresentable {
    let engine: QEMUEngineManager

    func makeUIView(context: Context) -> FramebufferUIView {
        let view = FramebufferUIView()
        view.engine = engine
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ uiView: FramebufferUIView, context: Context) {
        uiView.engine = engine
    }
}

final class FramebufferUIView: UIView {
    weak var engine: QEMUEngineManager?

    private var metalLayer: CAMetalLayer { layer as! CAMetalLayer }
    private var device: MTLDevice?
    private var commandQueue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var sampler: MTLSamplerState?
    private var texture: MTLTexture?
    private var textureSize = CGSize.zero
    private var texturePixelFormat = MTLPixelFormat.bgra8Unorm
    /// Reusable destination for ephone_qemu_copy_frame. The core copies the
    /// pixels under its display lock, so QEMU can never free them while
    /// Metal reads this buffer.
    private var frameBuffer: [UInt8] = []
    private var displayLink: CADisplayLink?
    private var didFailSetup = false

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct VertexOut {
        float4 position [[position]];
        float2 uv;
    };

    vertex VertexOut ephone_vertex(uint vertexID [[vertex_id]]) {
        float2 positions[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };
        float2 coordinates[3] = { float2(0.0, 1.0), float2(2.0, 1.0), float2(0.0, -1.0) };
        VertexOut out;
        out.position = float4(positions[vertexID], 0.0, 1.0);
        out.uv = coordinates[vertexID];
        return out;
    }

    fragment float4 ephone_fragment(VertexOut in [[stage_in]], texture2d<float> screen [[texture(0)]]) {
        constexpr sampler screenSampler(filter::linear, address::clamp_to_edge);
        return screen.sample(screenSampler, in.uv);
    }
    """

    override class var layerClass: AnyClass { CAMetalLayer.self }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    deinit {
        displayLink?.invalidate()
    }

    private func setup() {
        metalLayer.device = MTLCreateSystemDefaultDevice()
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = true
        metalLayer.contentsScale = UIScreen.main.scale

        device = metalLayer.device
        guard let device = device else {
            didFailSetup = true
            return
        }
        commandQueue = device.makeCommandQueue()

        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        if let library = try? device.makeLibrary(source: Self.shaderSource, options: nil) {
            descriptor.vertexFunction = library.makeFunction(name: "ephone_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: "ephone_fragment")
            pipeline = try? device.makeRenderPipelineState(descriptor: descriptor)
        }

        let samplerDescriptor = MTLSamplerDescriptor()
        samplerDescriptor.minFilter = .linear
        samplerDescriptor.magFilter = .linear
        samplerDescriptor.sAddressMode = .clampToEdge
        samplerDescriptor.tAddressMode = .clampToEdge
        sampler = device.makeSamplerState(descriptor: samplerDescriptor)

        let link = CADisplayLink(target: self, selector: #selector(step))
        link.preferredFramesPerSecond = 60
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        metalLayer.contentsScale = UIScreen.main.scale
        let scale = contentScaleFactor > 0 ? contentScaleFactor : UIScreen.main.scale
        metalLayer.drawableSize = CGSize(width: max(1, bounds.width * scale),
                                         height: max(1, bounds.height * scale))
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            displayLink?.invalidate()
            displayLink = nil
        }
    }

    @objc private func step() {
        guard !didFailSetup,
              let engine = engine,
              let commandQueue = commandQueue,
              let pipeline = pipeline,
              let drawable = metalLayer.nextDrawable() else {
            return
        }

        let commandBuffer = commandQueue.makeCommandBuffer()
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0.015, 0.018, 0.024, 1.0)

        guard let encoder = commandBuffer?.makeRenderCommandEncoder(descriptor: pass) else {
            commandBuffer?.commit()
            return
        }

        var drewFrame = false
        var frameWidth = 0
        var frameHeight = 0

        if let frame = fetchFrame() {
            let width = frame.width
            let height = frame.height
            let pixelFormat: MTLPixelFormat = frame.pixelFormat == 1 ? .rgba8Unorm : .bgra8Unorm

            if texture == nil || textureSize.width != CGFloat(width) ||
                textureSize.height != CGFloat(height) || texturePixelFormat != pixelFormat {
                let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pixelFormat,
                                                                          width: width,
                                                                          height: height,
                                                                          mipmapped: false)
                descriptor.usage = .shaderRead
                descriptor.storageMode = .shared
                texture = device?.makeTexture(descriptor: descriptor)
                textureSize = CGSize(width: width, height: height)
                texturePixelFormat = pixelFormat
            }

            if let texture = texture {
                frameBuffer.withUnsafeBytes { raw in
                    if let base = raw.baseAddress {
                        texture.replace(region: MTLRegionMake2D(0, 0, width, height),
                                        mipmapLevel: 0,
                                        withBytes: base,
                                        bytesPerRow: frame.bytesPerRow)
                    }
                }

                encoder.setRenderPipelineState(pipeline)
                encoder.setFragmentTexture(texture, index: 0)
                if let sampler = sampler {
                    encoder.setFragmentSamplerState(sampler, index: 0)
                }
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                drewFrame = true
                frameWidth = width
                frameHeight = height
            }
        }

        encoder.endEncoding()
        commandBuffer?.present(drawable)
        commandBuffer?.commit()

        if drewFrame {
            engine.recordRenderedFrame(displayWidth: frameWidth, displayHeight: frameHeight)
        }
    }

    /// Copies the newest guest frame into frameBuffer. Returns the frame size
    /// and format, or nil when the core has no guest frame yet.
    private func fetchFrame() -> (width: Int, height: Int, bytesPerRow: Int, pixelFormat: Int32)? {
        var width: Int32 = 0
        var height: Int32 = 0
        var bytesPerRow: Int32 = 0
        var pixelFormat: Int32 = 0
        var needed = ephone_qemu_copy_frame(nil, 0, &width, &height, &bytesPerRow, &pixelFormat)
        guard needed > 0, needed <= 64 * 1024 * 1024,
              width > 0, height > 0, width <= 8192, height <= 8192,
              bytesPerRow >= width * 4 else { return nil }
        if Int(needed) > frameBuffer.count {
            frameBuffer = [UInt8](repeating: 0, count: Int(needed))
        }
        needed = frameBuffer.withUnsafeMutableBufferPointer { buffer in
            ephone_qemu_copy_frame(buffer.baseAddress, Int32(buffer.count),
                                   &width, &height, &bytesPerRow, &pixelFormat)
        }
        guard needed > 0, Int(needed) <= frameBuffer.count,
              width > 0, height > 0, width <= 8192, height <= 8192,
              bytesPerRow >= width * 4 else { return nil }
        return (Int(width), Int(height), Int(bytesPerRow), pixelFormat)
    }
}

// MARK: - Multi-touch

struct MultiTouchView: UIViewRepresentable {
    let onTouch: (Int, TouchPhase, CGPoint) -> Void

    func makeUIView(context: Context) -> MultiTouchCaptureUIView {
        let view = MultiTouchCaptureUIView()
        view.onTouch = onTouch
        view.backgroundColor = .clear
        view.isOpaque = false
        return view
    }

    func updateUIView(_ uiView: MultiTouchCaptureUIView, context: Context) {
        uiView.onTouch = onTouch
    }
}

final class MultiTouchCaptureUIView: UIView {
    var onTouch: ((Int, TouchPhase, CGPoint) -> Void)?

    private var slots: [ObjectIdentifier: Int] = [:]
    private var usedSlots: Set<Int> = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isUserInteractionEnabled = true
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        isMultipleTouchEnabled = true
        isUserInteractionEnabled = true
        backgroundColor = .clear
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let slot = allocateSlot(for: touch)
            emit(touch: touch, phase: .began, slot: slot)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let slot = slots[ObjectIdentifier(touch)] else { continue }
            emit(touch: touch, phase: .moved, slot: slot)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let slot = slots.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
            emit(touch: touch, phase: .ended, slot: slot)
            usedSlots.remove(slot)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let slot = slots.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
            emit(touch: touch, phase: .ended, slot: slot)
            usedSlots.remove(slot)
        }
    }

    private func allocateSlot(for touch: UITouch) -> Int {
        if let existing = slots[ObjectIdentifier(touch)] {
            return existing
        }
        var slot = 0
        while usedSlots.contains(slot) && slot < 10 {
            slot += 1
        }
        usedSlots.insert(slot)
        slots[ObjectIdentifier(touch)] = slot
        return slot
    }

    private func emit(touch: UITouch, phase: TouchPhase, slot: Int) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let location = touch.location(in: self)
        let normalized = CGPoint(x: min(max(location.x / bounds.width, 0), 1),
                                 y: min(max(location.y / bounds.height, 0), 1))
        onTouch?(slot, phase, normalized)
    }
}
