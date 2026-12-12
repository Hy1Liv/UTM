//
//  OriginalEngineView.swift
//  ePhone
//
//  Full-screen host for ePhone's own ARMv6 + Thumb engine. It shows the
//  built-in S5L8900 platform test. It does not run Apple firmware.
//

import SwiftUI
import UIKit
import Foundation
import QuartzCore

final class OriginalEngineModel: ObservableObject {
    let engine: OpaquePointer?

    @Published private(set) var status: String = "ready"
    @Published private(set) var instructionCount: UInt64 = 0
    @Published private(set) var uartText: String = ""
    private var lastUARTText = ""

    init() {
        let created = ep_engine_create()
        engine = created
        if let created = created {
            status = String(cString: ep_engine_status(created))
            uartText = String(cString: ep_engine_uart(created))
        } else {
            status = "fault: engine could not start"
        }
    }

    deinit {
        if let engine = engine {
            ep_engine_destroy(engine)
        }
    }

    func update(status: String, instructions: UInt64) {
        if self.status != status {
            self.status = status
        }
        if instructionCount != instructions {
            instructionCount = instructions
        }
        if let engine = engine {
            let currentUART = String(cString: ep_engine_uart(engine))
            if currentUART != lastUARTText {
                lastUARTText = currentUART
                uartText = currentUART
            }
        }
    }

    func reset() {
        guard let engine = engine else { return }
        ep_engine_reset(engine)
        status = String(cString: ep_engine_status(engine))
        instructionCount = ep_engine_instruction_count(engine)
        let currentUART = String(cString: ep_engine_uart(engine))
        lastUARTText = currentUART
        uartText = currentUART
    }

    /// Loads an iPhone OS kernelcache into RAM and points the CPU at its
    /// entry. Returns an error text, or an empty string on success.
    func loadKernel(from url: URL) -> String {
        guard let engine = engine else { return "The engine did not start." }
        do {
            let data = try Data(contentsOf: url)
            if data.isEmpty { return "That file is empty." }
            let result = data.withUnsafeBytes { raw -> Int32 in
                guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                return ep_engine_load_ios_kernel(engine, base, raw.count)
            }
            status = String(cString: ep_engine_status(engine))
            instructionCount = ep_engine_instruction_count(engine)
            let currentUART = String(cString: ep_engine_uart(engine))
            lastUARTText = currentUART
            uartText = currentUART
            return result == 0 ? "" : String(cString: ep_engine_status(engine))
        } catch {
            return error.localizedDescription
        }
    }

    var isHalted: Bool {
        guard let engine = engine else { return true }
        return ep_engine_is_halted(engine) != 0
    }
}

struct OriginalEngineView: View {
    @Environment(\.presentationMode) private var presentationMode
    @StateObject private var model = OriginalEngineModel()
    @State private var showKernelPicker = false
    @State private var kernelMessage: String?

    private let accent = Color(hex: "FFB45C")

    var body: some View {
        ZStack {
            background
            ScrollView {
                VStack(spacing: 18) {
                    header
                    badgeRow
                    screen
                    statusCard
                    if let kernelMessage = kernelMessage {
                        Text(kernelMessage)
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundColor(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    controls
                    footnote
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 26)
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showKernelPicker) {
            DocumentPicker { url in
                showKernelPicker = false
                kernelMessage = model.loadKernel(from: url)
            }
        }
    }

    private var background: some View {
        ZStack {
            Color(hex: "05080C")
            RadialGradient(colors: [accent.opacity(0.16), Color.clear],
                           center: .topTrailing, startRadius: 8, endRadius: 520)
            RadialGradient(colors: [Color(hex: "1C5C8A").opacity(0.18), Color.clear],
                           center: .bottomLeading, startRadius: 8, endRadius: 480)
        }
        .ignoresSafeArea()
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("ePhone Engine")
                    .font(.system(size: 28, weight: .heavy, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: [.white, accent],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing))
                Text("ARMv6 + Thumb · S5L8900 register subset")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundColor(.white.opacity(0.45))
            }
            Spacer()
            Button(action: { presentationMode.wrappedValue.dismiss() }) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.white.opacity(0.75))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.white.opacity(0.07)))
                    .overlay(Circle().stroke(Color.white.opacity(0.11), lineWidth: 0.7))
            }
            .buttonStyle(PlainButtonStyle())
        }
    }

    private var badgeRow: some View {
        HStack(spacing: 7) {
            badge("ORIGINAL CODE", color: .green)
            badge("ARM + THUMB", color: accent)
            badge("S5L8900 SUBSET", color: .cyan)
            badge("NO APPLE FIRMWARE", color: .white.opacity(0.5))
            Spacer(minLength: 0)
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 4, height: 4)
            Text(text)
                .font(.system(size: 7, weight: .heavy, design: .rounded))
                .foregroundColor(color.opacity(0.9))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(Capsule().fill(color.opacity(0.1)))
        .lineLimit(1)
    }

    private var screen: some View {
        VStack(spacing: 0) {
            if let engine = model.engine {
                EngineScreenRepresentable(engine: engine) { status, instructions in
                    model.update(status: status, instructions: instructions)
                }
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                ZStack {
                    Color.black
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundColor(.orange)
                        Text("The engine did not start.")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundColor(.white.opacity(0.7))
                    }
                }
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color.black)
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(Color.white.opacity(0.14), lineWidth: 1)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(accent.opacity(0.2), lineWidth: 1)
                .padding(-3)
        )
        .shadow(color: accent.opacity(0.16), radius: 24, x: 0, y: 12)
        .frame(maxWidth: 350)
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(model.status.uppercased())
                    .font(.system(size: 9, weight: .heavy, design: .rounded))
                    .tracking(1.2)
                    .foregroundColor(model.isHalted ? .green : accent)
                Spacer()
                Text("\(model.instructionCount) instructions")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.45))
            }
            Text(model.uartText.isEmpty ? "The UART is waiting for bytes." : model.uartText)
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundColor(.white.opacity(0.55))
                .lineLimit(8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color.white.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .stroke(Color.white.opacity(0.07), lineWidth: 0.7)
                )
        )
    }

    private var controls: some View {
        HStack(spacing: 9) {
            Button(action: { model.reset() }) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.counterclockwise")
                    Text("Run test again")
                }
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundColor(.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Capsule().fill(accent))
            }
            .buttonStyle(PlainButtonStyle())

            Button(action: { showKernelPicker = true }) {
                HStack(spacing: 6) {
                    Image(systemName: "cpu.fill")
                    Text("Kernelcache")
                }
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Capsule().fill(Color.white.opacity(0.09)))
                .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.7))
            }
            .buttonStyle(PlainButtonStyle())

            Link(destination: URL(string: "https://runcontainer-7.github.io/ePhone/engine.html")!) {
                Image(systemName: "book")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white.opacity(0.75))
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color.white.opacity(0.07)))
            }
        }
    }

    private var footnote: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("What this screen proves")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundColor(.white.opacity(0.5))
            Text("The test runs ARM and Thumb code, reads a NAND page, takes a VIC interrupt, waits on the timer and draws the display. The Kernelcache button loads an iPhone OS kernelcache (IMG3 + LZSS + ARM Mach-O) into RAM and starts at the kernel entry. Boot arguments and a device tree are not built yet, so the kernel can stop early. It never draws a pretend iPhone. No Apple firmware is in this build.")
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundColor(.white.opacity(0.32))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Framebuffer view

private struct EngineScreenRepresentable: UIViewRepresentable {
    let engine: OpaquePointer
    let onTick: (String, UInt64) -> Void

    func makeUIView(context: Context) -> EngineScreenUIView {
        let view = EngineScreenUIView(engine: engine)
        view.onTick = onTick
        return view
    }

    func updateUIView(_ uiView: EngineScreenUIView, context: Context) {
        uiView.onTick = onTick
    }

    static func dismantleUIView(_ uiView: EngineScreenUIView, coordinator: ()) {
        uiView.stop()
    }
}

private final class EngineScreenUIView: UIView {
    private let engine: OpaquePointer
    private var displayLink: CADisplayLink?
    private var rgba = [UInt8](repeating: 0, count: 320 * 480 * 4)
    private var lastRenderedInstructions: UInt64 = .max
    var onTick: ((String, UInt64) -> Void)?

    init(engine: OpaquePointer) {
        self.engine = engine
        super.init(frame: .zero)
        isOpaque = true
        isUserInteractionEnabled = false
        layer.contentsGravity = .resizeAspect
        layer.magnificationFilter = .nearest
        layer.minificationFilter = .nearest
        backgroundColor = .black
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stop()
        } else {
            start()
        }
    }

    func start() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFramesPerSecond = 30
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func tick() {
        ep_engine_run(engine, 50000)
        let instructions = ep_engine_instruction_count(engine)
        if instructions != lastRenderedInstructions {
            drawFrame()
            lastRenderedInstructions = instructions
        }
        let status = String(cString: ep_engine_status(engine))
        onTick?(status, instructions)
    }

    private func drawFrame() {
        let result = rgba.withUnsafeMutableBytes { bytes -> Int32 in
            guard let base = bytes.bindMemory(to: UInt8.self).baseAddress else { return -1 }
            return ep_engine_copy_rgba(engine, base, bytes.count)
        }
        guard result == 0 else { return }

        let data = Data(rgba)
        guard let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(width: 320,
                                  height: 480,
                                  bitsPerComponent: 8,
                                  bitsPerPixel: 32,
                                  bytesPerRow: 320 * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider,
                                  decode: nil,
                                  shouldInterpolate: false,
                                  intent: .defaultIntent) else {
            return
        }
        layer.contents = image
    }

    deinit {
        stop()
    }
}
