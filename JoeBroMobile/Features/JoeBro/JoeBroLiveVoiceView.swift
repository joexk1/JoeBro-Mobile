import SwiftUI
import AVFoundation
import UIKit

// MARK: - High-Res Living ASCII Morphing Orb (inspired by yusen-dev/living-ascii)

/// Renders a high-resolution (68x68) sound-reactive morphing 3D orb through a directional
/// flow-field ASCII stroke filter: pre-resolves glyphs once per frame for silky 60fps performance
/// where every character turns with the flowing strand beneath it.
struct LivingAsciiOrbView: View {
    var inputLevel: Float
    var outputLevel: Float
    var phase: LivePhase
    var inkColor: Color

    enum LivePhase: Equatable {
        case idle, listening, thinking, tool, speaking
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let cols = 68
                let rows = 68
                let side = min(size.width, size.height)
                let cell = side / CGFloat(cols)
                let originX = (size.width - side) * 0.5
                let originY = (size.height - side) * 0.5

                let inE = Double(inputLevel)
                let outE = Double(outputLevel)
                let energy = max(inE, outE)

                let speed: Double = switch phase {
                case .idle: 0.65
                case .listening: 1.15 + inE * 2.8
                case .thinking, .tool: 2.2
                case .speaking: 1.45 + outE * 3.0
                }
                let time = t * speed

                // Pre-resolve directional stroke glyphs ONCE per frame (huge perf win for 68x68!)
                let font = Font.system(size: max(5.5, cell * 1.05), weight: .semibold, design: .monospaced)
                // Palette: 0..3 = thin strokes (- / | \), 4..7 = bold strokes (= / | \), 8..10 = dense highlights (* # · :)
                let chars = ["-", "/", "|", "\\", "=", "/", "|", "\\", "*", "#", "·", ":"]
                let resolved = chars.map { ctx.resolve(Text($0).font(font).foregroundStyle(inkColor)) }

                // Base radius swells dramatically with voice input/output
                let baseR = 0.56 + 0.025 * sin(time * 1.5) + energy * 0.22

                for r in 0..<rows {
                    let ny = (Double(r) + 0.5) / Double(rows) * 2.0 - 1.0
                    for c in 0..<cols {
                        let nx = (Double(c) + 0.5) / Double(cols) * 2.0 - 1.0
                        let dist = hypot(nx, ny)
                        if dist > baseR + 0.34 { continue }
                        let ang = atan2(ny, nx)

                        // Sound-reactive organic morphing lobes
                        let lobe1 = sin(ang * 3.0 + time * 1.9) * (0.03 + inE * 0.16 + outE * 0.18)
                        let lobe2 = cos(ang * 5.0 - time * 2.4) * (0.02 + inE * 0.13 + outE * 0.12)
                        let lobe3 = sin(ang * 7.0 + time * 3.1) * (energy * 0.07)
                        let thinkSwirl = (phase == .thinking || phase == .tool) ? sin(ang * 4.0 - time * 2.6) * 0.065 : 0.0
                        let radius = baseR + lobe1 + lobe2 + lobe3 + thinkSwirl

                        if dist > radius + 0.16 { continue }

                        // Multi-scale living-ascii turning wind field ("strands sway like a school of fish")
                        let waveA = sin(nx * 3.2 + time * 1.3) * cos(ny * 2.8 - time * 1.0)
                        let waveB = cos((nx - ny) * 4.4 + time * 2.0) * (0.4 + energy * 1.1)
                        let flowAngle = ang + Double.pi * 0.5 + waveA * 1.05 + waveB * 0.65

                        var a = flowAngle.truncatingRemainder(dividingBy: Double.pi)
                        if a < 0 { a += Double.pi }
                        let sector = Int(((a / Double.pi) * 4.0 + 0.5).rounded(.down)) & 3

                        let glyphIdx: Int
                        let alpha: Double

                        if dist <= radius {
                            let normR = dist / max(0.01, radius)
                            let z = sqrt(max(0.0, 1.0 - normR * normR))
                            let light = max(0.0, -nx * 0.40 - ny * 0.48 + z * 0.78)
                            let ripple = 0.5 + 0.5 * sin(dist * (11.0 + energy * 10.0) - time * 3.8)
                            let lum = min(1.0, light * 0.68 + ripple * (0.24 + energy * 0.42))

                            if lum > 0.84 {
                                glyphIdx = (sector == 0 || sector == 2) ? 9 : 8
                            } else if lum > 0.60 {
                                glyphIdx = 4 + sector
                            } else if lum > 0.34 {
                                glyphIdx = sector
                            } else if lum > 0.16 {
                                glyphIdx = (sector & 1 == 0) ? 11 : sector
                            } else {
                                glyphIdx = 10
                            }
                            alpha = 0.24 + lum * 0.76
                        } else {
                            // Subtle living wind strokes drifting around the orb edge
                            let edgeT = 1.0 - (dist - radius) / 0.16
                            let shimmer = 0.5 + 0.5 * sin(nx * 6.0 + ny * 5.0 + time * 2.6)
                            if edgeT * shimmer < 0.24 { continue }
                            glyphIdx = (sector & 1 == 1) ? sector : 10
                            alpha = edgeT * (0.20 + energy * 0.40)
                        }

                        let pt = CGPoint(x: originX + (CGFloat(c) + 0.5) * cell,
                                         y: originY + (CGFloat(r) + 0.5) * cell)
                        ctx.opacity = alpha
                        ctx.draw(resolved[glyphIdx], at: pt, anchor: .center)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Live Audio & SSE Controller

@MainActor
@Observable
final class JoeBroLiveController {
    var statusLabel = "starting…"
    var caption = ""
    var phase: LivingAsciiOrbView.LivePhase = .idle
    var inputLevel: Float = 0
    var outputLevel: Float = 0
    var isActive = false
    var errorMessage: String?

    private let api: JoeBroAPI
    private let onTurnSaved: () -> Void

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let playFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false)!

    private var pcmBuffer = Data()
    private var speechStarted = false
    private var speechStartTime: TimeInterval = 0
    private var silenceStartTime: TimeInterval = 0
    private var bargeFrames = 0
    private var scheduledBuffers = 0
    private var pendingPlayData = Data()
    private var playbackStarted = false
    private var listenCooldownUntil: TimeInterval = 0
    private var streamTask: Task<Void, Never>?
    private var isEngineRunning = false

    // Responsive VAD; high sustained barge-in threshold so breaths/coughs/echo never interrupt
    private let vadThreshold: Float = 0.015
    private let bargeThreshold: Float = 0.14
    private let bargeFramesNeeded = 6
    private let silenceCommitSec: TimeInterval = 0.62
    private let minSpeechSec: TimeInterval = 0.22

    init(api: JoeBroAPI, onTurnSaved: @escaping () -> Void) {
        self.api = api
        self.onTurnSaved = onTurnSaved
    }

    func start() async {
        guard !isActive else { return }
        let granted = await AVAudioApplication.requestRecordPermission()
        guard granted else {
            errorMessage = "Enable Microphone access in iPhone Settings."
            statusLabel = "mic blocked"
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            // Use .default mode (full-bandwidth 24kHz audio, no narrowband phone-call distortion!)
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setPreferredSampleRate(24000)
            try session.setActive(true)

            if !engine.attachedNodes.contains(player) {
                engine.attach(player)
                engine.connect(player, to: engine.mainMixerNode, format: playFormat)
            }

            let input = engine.inputNode
            let inFmt = input.outputFormat(forBus: 0)
            guard inFmt.sampleRate > 0, inFmt.channelCount > 0 else {
                errorMessage = "Microphone audio format unavailable."
                statusLabel = "audio error"
                return
            }

            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: inFmt) { [weak self] buf, _ in
                self?.handleMicBuffer(buf)
            }

            engine.prepare()
            try engine.start()
            isEngineRunning = true
            isActive = true
            errorMessage = nil
            enterListening()
        } catch {
            errorMessage = error.localizedDescription
            statusLabel = "audio error"
        }
    }

    func stop() {
        isActive = false
        streamTask?.cancel()
        streamTask = nil
        stopPlayback()
        if isEngineRunning {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            isEngineRunning = false
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        inputLevel = 0
        outputLevel = 0
        phase = .idle
        statusLabel = "stopped"
    }

    func interruptOrCommit() {
        if phase == .listening && pcmBuffer.count >= 6400 {
            commitTurn()
            return
        }
        streamTask?.cancel()
        streamTask = nil
        stopPlayback()
        pcmBuffer.removeAll(keepingCapacity: true)
        speechStarted = false
        silenceStartTime = 0
        bargeFrames = 0
        if isActive {
            phase = .listening
            statusLabel = "listening"
        }
    }

    private func enterListening() {
        guard isActive else { return }
        pcmBuffer.removeAll(keepingCapacity: true)
        speechStarted = false
        silenceStartTime = 0
        bargeFrames = 0
        outputLevel = 0
        phase = .listening
        statusLabel = "listening"
    }

    private func stopPlayback() {
        player.stop()
        pendingPlayData.removeAll(keepingCapacity: true)
        playbackStarted = false
        scheduledBuffers = 0
        outputLevel = 0
    }

    /// Zero-fail manual linear resampler (any hardware rate -> 16kHz mono Int16 PCM) + RMS meter.
    nonisolated private func handleMicBuffer(_ buffer: AVAudioPCMBuffer) {
        guard let ch = buffer.floatChannelData?[0] else { return }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return }

        var sum: Float = 0
        for i in 0..<n {
            let v = ch[i]
            sum += v * v
        }
        let rms = sqrt(sum / Float(n))

        let inRate = buffer.format.sampleRate
        let ratio = inRate / 16000.0
        let outCount = max(1, Int(Double(n) / ratio))
        var pcm16 = Data(count: outCount * 2)
        pcm16.withUnsafeMutableBytes { raw in
            let dst = raw.bindMemory(to: Int16.self)
            for i in 0..<outCount {
                let pos = Double(i) * ratio
                let lo = min(n - 1, Int(pos))
                let hi = min(n - 1, lo + 1)
                let frac = Float(pos - Double(lo))
                let s = max(-1.0, min(1.0, ch[lo] * (1.0 - frac) + ch[hi] * frac))
                dst[i] = Int16((s * 32767.0).rounded())
            }
        }

        Task { @MainActor [weak self] in
            self?.processMicFrame(rms: rms, pcm16: pcm16)
        }
    }

    private func processMicFrame(rms: Float, pcm16: Data) {
        guard isActive else { return }
        let now = Date().timeIntervalSinceReferenceDate
        // Brief cooldown after Jarvis finishes speaking so speaker tail echo isn't captured
        if now < listenCooldownUntil {
            inputLevel *= 0.6
            return
        }
        // Strong nonlinear visual response so normal speaking voice visibly morphs the orb
        let visual = min(1.0, pow(rms * 24.0, 0.65))
        inputLevel = inputLevel * 0.45 + visual * 0.55

        // Sustained loud speech barge-in while Jarvis is speaking
        if phase == .speaking {
            if rms > bargeThreshold {
                bargeFrames += 1
                if bargeFrames >= bargeFramesNeeded {
                    bargeFrames = 0
                    streamTask?.cancel()
                    streamTask = nil
                    stopPlayback()
                    pcmBuffer.removeAll(keepingCapacity: true)
                    pcmBuffer.append(pcm16)
                    speechStarted = true
                    speechStartTime = now
                    silenceStartTime = 0
                    phase = .listening
                    statusLabel = "listening"
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
            } else {
                bargeFrames = 0
            }
            return
        }

        guard phase == .listening else { return }
        pcmBuffer.append(pcm16)
        if !speechStarted && pcmBuffer.count > 22_000 {
            pcmBuffer.removeFirst(pcmBuffer.count - 22_000)
        }

        if rms > vadThreshold {
            if !speechStarted {
                speechStarted = true
                speechStartTime = now
            }
            silenceStartTime = 0
        } else if speechStarted {
            if silenceStartTime == 0 {
                silenceStartTime = now
            } else if now - silenceStartTime >= silenceCommitSec && now - speechStartTime >= minSpeechSec {
                commitTurn()
            }
        }
    }

    private func commitTurn() {
        let data = pcmBuffer
        pcmBuffer.removeAll(keepingCapacity: true)
        speechStarted = false
        silenceStartTime = 0
        inputLevel = 0
        guard data.count >= 6400 else { enterListening(); return }

        phase = .thinking
        statusLabel = "thinking"
        caption = ""

        let b64 = data.base64EncodedString()
        streamTask?.cancel()
        streamTask = Task { [weak self] in
            await self?.runTurn(audioB64: b64)
        }
    }

    private func runTurn(audioB64: String) async {
        do {
            let (req, session) = try api.liveStream("/api/live/turn", body: ["audio_b64": audioB64])
            let (bytes, response) = try await session.bytes(for: req)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                statusLabel = "connection issue"
                try? await Task.sleep(for: .seconds(1.2))
                enterListening()
                return
            }

            var streamDone = false
            for try await line in bytes.lines {
                if Task.isCancelled { break }
                guard line.hasPrefix("data: ") else { continue }
                let raw = String(line.dropFirst(6))
                guard let data = raw.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let type = obj["type"] as? String else { continue }

                switch type {
                case "status":
                    let label = obj["label"] as? String ?? "thinking"
                    statusLabel = label
                    if label == "speaking" {
                        phase = .speaking
                    } else if obj["tool"] != nil || label.contains("checking") || label.contains("searching") || label.contains("reading") {
                        phase = .tool
                    } else {
                        phase = .thinking
                    }
                case "heard":
                    if let t = obj["text"] as? String, !t.isEmpty {
                        caption = t
                    }
                case "text":
                    if let d = obj["delta"] as? String {
                        caption += d
                    }
                case "filler_end":
                    flushPendingAudio()
                    phase = .tool
                case "audio":
                    if let ab64 = obj["audio_b64"] as? String, let pcm = Data(base64Encoded: ab64) {
                        let isFiller = (obj["filler"] as? Bool) == true
                        if !isFiller && phase != .speaking {
                            phase = .speaking
                            if statusLabel == "thinking" || statusLabel == "hearing you" || statusLabel.hasPrefix("checking") {
                                statusLabel = "speaking"
                            }
                        }
                        schedulePCM16(pcm)
                    }
                case "error":
                    errorMessage = obj["detail"] as? String ?? "Live voice error"
                    statusLabel = "error"
                case "done":
                    onTurnSaved()
                    streamDone = true
                default:
                    break
                }
                if streamDone { break }
            }
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled {
                errorMessage = error.localizedDescription
                statusLabel = "disconnected"
            }
        }
        streamTask = nil
        flushPendingAudio()
        if scheduledBuffers == 0 && isActive {
            listenCooldownUntil = Date().timeIntervalSinceReferenceDate + 0.18
            enterListening()
        }
    }

    private func schedulePCM16(_ pcm16: Data) {
        pendingPlayData.append(pcm16)
        // Pre-buffer ~150ms (7,200 bytes at 24kHz Int16) before starting playback for low latency + zero stutter
        let minChunkBytes = playbackStarted ? 4800 : 7200
        if pendingPlayData.count >= minChunkBytes {
            flushPendingAudio()
        }
    }

    private func flushPendingAudio() {
        guard pendingPlayData.count >= 2 else { return }
        let evenLen = pendingPlayData.count & ~1
        let chunk = pendingPlayData.prefix(evenLen)
        pendingPlayData.removeFirst(evenLen)
        let count = evenLen / 2
        guard count > 0,
              let buf = AVAudioPCMBuffer(pcmFormat: playFormat, frameCapacity: AVAudioFrameCount(count)),
              let dst = buf.floatChannelData?[0] else { return }
        buf.frameLength = AVAudioFrameCount(count)

        var sum: Float = 0
        chunk.withUnsafeBytes { raw in
            let src = raw.bindMemory(to: Int16.self)
            for i in 0..<count {
                let v = Float(src[i]) / 32768.0
                dst[i] = v
                sum += v * v
            }
        }
        let visual = min(1.0, pow(sqrt(sum / Float(count)) * 6.5, 0.72))
        outputLevel = outputLevel * 0.40 + visual * 0.60

        playbackStarted = true
        if !player.isPlaying && isEngineRunning {
            player.play()
        }
        scheduledBuffers += 1
        player.scheduleBuffer(buf, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.scheduledBuffers = max(0, self.scheduledBuffers - 1)
                if self.scheduledBuffers == 0 {
                    self.outputLevel = 0
                    self.playbackStarted = false
                    if self.streamTask == nil && self.isActive {
                        self.listenCooldownUntil = Date().timeIntervalSinceReferenceDate + 0.18
                        self.enterListening()
                    }
                }
            }
        }
    }
}

// MARK: - Full-Screen Live Voice Overlay

struct JoeBroLiveVoiceView: View {
    @Environment(JoeBroTheme.self) private var theme
    let api: JoeBroAPI
    let onTurnSaved: () -> Void
    let onClose: () -> Void

    @State private var controller: JoeBroLiveController
    @State private var appeared = false

    init(api: JoeBroAPI, onTurnSaved: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.api = api
        self.onTurnSaved = onTurnSaved
        self.onClose = onClose
        _controller = State(initialValue: JoeBroLiveController(api: api, onTurnSaved: onTurnSaved))
    }

    var body: some View {
        ZStack {
            // Respects Dark/Light mode & active JoeBro theme palette cleanly (never blinding white in dark mode)
            WallpaperBackground(theme: theme)
                .ignoresSafeArea()
            JB.accent.opacity(0.14)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer()

                // High-res morphing Living-ASCII Orb (tap to interrupt or send)
                LivingAsciiOrbView(
                    inputLevel: controller.inputLevel,
                    outputLevel: controller.outputLevel,
                    phase: controller.phase,
                    inkColor: JB.ink
                )
                .frame(width: 344, height: 344)
                .scaleEffect(appeared ? 1.0 : 0.72)
                .opacity(appeared ? 1.0 : 0.0)
                .contentShape(Circle())
                .onTapGesture {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    controller.interruptOrCommit()
                }
                .accessibilityLabel("Living ASCII voice orb. Tap to interrupt.")

                // Crisp activity status underneath the orb (no user/model text transcript in live UI)
                VStack(spacing: 8) {
                    Text(controller.statusLabel)
                        .font(.jbMono(16).weight(.medium))
                        .foregroundStyle(JB.ink)
                        .contentTransition(.opacity)
                        .animation(.easeInOut(duration: 0.2), value: controller.statusLabel)

                    if let err = controller.errorMessage {
                        Text(err)
                            .font(.jbMono(12))
                            .foregroundStyle(JB.danger)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                    }
                }
                .frame(minHeight: 40, alignment: .top)
                .padding(.top, 16)

                Spacer()

                // Minimal bottom dock: Interrupt + Close
                HStack(spacing: 18) {
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        controller.interruptOrCommit()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "stop.fill")
                                .font(.jb(12, .semibold))
                            Text("Interrupt")
                                .font(.jbMono(14).weight(.medium))
                        }
                        .foregroundStyle(JB.ink)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 14)
                        .background(JB.ink.opacity(0.10), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .opacity(controller.phase == .speaking || controller.phase == .thinking || controller.phase == .tool ? 1 : 0.4)

                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        close()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.jb(17, .semibold))
                            .foregroundStyle(JB.onAccent)
                            .frame(width: 52, height: 52)
                            .background(JB.accent, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("End live conversation")
                }
                .padding(.bottom, 34)
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 18)
            }
        }
        .task {
            withAnimation(.spring(response: 0.44, dampingFraction: 0.84)) {
                appeared = true
            }
            await controller.start()
        }
        .onDisappear {
            controller.stop()
        }
    }

    private func close() {
        controller.stop()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
            appeared = false
        }
        onClose()
    }
}
