import AVFoundation
import Foundation
import OmniTunerCore
import Synchronization

public struct PitchFrame: Sendable {
    public let frequency: Double?
    public let inputLevel: Double
    public let tracking: PitchTrackingState

    public static let silent = PitchFrame(frequency: nil, inputLevel: 0.0, tracking: .idle)
}

private final class SpscFloatRing: @unchecked Sendable {
    static let capacity = 32768
    private static let mask = capacity - 1

    private let buffer: UnsafeMutablePointer<Float>
    private let readIndex = Atomic<Int>(0)
    private let writeIndex = Atomic<Int>(0)

    init() {
        buffer = .allocate(capacity: Self.capacity)
        buffer.initialize(repeating: 0, count: Self.capacity)
    }

    deinit {
        buffer.deinitialize(count: Self.capacity)
        buffer.deallocate()
    }

    func reset() {
        readIndex.store(0, ordering: .relaxed)
        writeIndex.store(0, ordering: .relaxed)
    }

    func writeInterleavedMonoMix(from source: UnsafePointer<Float>, frames: Int, channels: Int) {
        guard frames > 0, channels > 0 else { return }
        if channels == 1 {
            write(from: source, count: frames, stride: 1)
            return
        }
        let read = readIndex.load(ordering: .acquiring)
        let write = writeIndex.load(ordering: .relaxed)
        let available = Self.capacity - (write &- read)
        let toWrite = min(frames, available)
        guard toWrite > 0 else { return }

        let scale = 1.0 / sqrt(Float(channels))
        let start = write & Self.mask
        let firstPart = min(toWrite, Self.capacity - start)
        for i in 0..<firstPart {
            let base = i * channels
            var sum: Float = 0
            for ch in 0..<channels {
                sum += source[base + ch]
            }
            buffer[start + i] = sum * scale
        }
        let secondPart = toWrite - firstPart
        for i in 0..<secondPart {
            let base = (firstPart + i) * channels
            var sum: Float = 0
            for ch in 0..<channels {
                sum += source[base + ch]
            }
            buffer[i] = sum * scale
        }
        writeIndex.store(write &+ toWrite, ordering: .releasing)
    }

    func writePlanarMonoMix(buffers: UnsafeMutableAudioBufferListPointer, frames: Int) {
        let channels = buffers.count
        guard frames > 0, channels > 0 else { return }
        if channels == 1 {
            guard let first = buffers.first, let mData = first.mData else { return }
            let cap = Int(first.mDataByteSize) / MemoryLayout<Float>.stride
            write(from: mData.assumingMemoryBound(to: Float.self), count: min(frames, cap), stride: 1)
            return
        }

        var sampleCount = frames
        for buf in buffers {
            guard buf.mData != nil else { return }
            sampleCount = min(sampleCount, Int(buf.mDataByteSize) / MemoryLayout<Float>.stride)
        }
        guard sampleCount > 0 else { return }

        let read = readIndex.load(ordering: .acquiring)
        let write = writeIndex.load(ordering: .relaxed)
        let available = Self.capacity - (write &- read)
        let toWrite = min(sampleCount, available)
        guard toWrite > 0 else { return }

        let scale = 1.0 / sqrt(Float(channels))
        let start = write & Self.mask
        let firstPart = min(toWrite, Self.capacity - start)
        for i in 0..<firstPart {
            var sum: Float = 0
            for buf in buffers {
                sum += buf.mData!.assumingMemoryBound(to: Float.self)[i]
            }
            buffer[start + i] = sum * scale
        }
        let secondPart = toWrite - firstPart
        for i in 0..<secondPart {
            let srcIdx = firstPart + i
            var sum: Float = 0
            for buf in buffers {
                sum += buf.mData!.assumingMemoryBound(to: Float.self)[srcIdx]
            }
            buffer[i] = sum * scale
        }
        writeIndex.store(write &+ toWrite, ordering: .releasing)
    }

    func write(from source: UnsafePointer<Float>, count: Int, stride: Int = 1) {
        guard count > 0 else { return }
        let read = readIndex.load(ordering: .acquiring)
        let write = writeIndex.load(ordering: .relaxed)
        let available = Self.capacity - (write &- read)
        let toWrite = min(count, available)
        guard toWrite > 0 else { return }

        let start = write & Self.mask
        let firstPart = min(toWrite, Self.capacity - start)
        if stride == 1 {
            (buffer + start).update(from: source, count: firstPart)
            let secondPart = toWrite - firstPart
            if secondPart > 0 {
                buffer.update(from: source + firstPart, count: secondPart)
            }
        } else {
            for i in 0..<firstPart {
                buffer[start + i] = source[i * stride]
            }
            let secondPart = toWrite - firstPart
            for i in 0..<secondPart {
                buffer[i] = source[(firstPart + i) * stride]
            }
        }

        writeIndex.store(write &+ toWrite, ordering: .releasing)
    }

    func drain(into destination: inout [Float], maxCount: Int) -> Int {
        guard maxCount > 0 else { return 0 }
        let write = writeIndex.load(ordering: .acquiring)
        let read = readIndex.load(ordering: .relaxed)
        let available = write &- read
        let toRead = min(min(maxCount, destination.count), available)
        guard toRead > 0 else { return 0 }

        let start = read & Self.mask
        let firstPart = min(toRead, Self.capacity - start)
        destination.withUnsafeMutableBufferPointer { dst in
            guard let base = dst.baseAddress else { return }
            base.update(from: buffer + start, count: firstPart)
            let secondPart = toRead - firstPart
            if secondPart > 0 {
                (base + firstPart).update(from: buffer, count: secondPart)
            }
        }

        readIndex.store(read &+ toRead, ordering: .releasing)
        return toRead
    }
}

public final class PitchCapture: @unchecked Sendable {
    private static let chunkCapacity = 4096

    private let lock = NSLock()
    private let sessionQueue = DispatchQueue(label: "com.omnituner.pitchcapture.session", qos: .userInitiated)
    private let analysisQueue = DispatchQueue(label: "com.omnituner.pitchcapture.analysis", qos: .userInteractive)
    private let ring = SpscFloatRing()
    private let wakeSource: DispatchSourceUserDataAdd

    // Protected by `lock`
    private var audioEngine: AVAudioEngine?
    private var sinkNode: AVAudioSinkNode?
    private var lowestFrequency: Double?
    private var desiredRunning = false
    private var running = false
    private var startGeneration: UInt64 = 0
    private var storedOnFrame: (@Sendable (PitchFrame) -> Void)?
    private var lastSessionConfigureUptime: TimeInterval = 0
    private var suppressUntilUptime: TimeInterval = 0
    private var sessionObservers: [NSObjectProtocol] = []
    private var engineConfigObserver: NSObjectProtocol?

    // Accessed strictly on `analysisQueue`
    private let engine = PitchEngine()
    private let frontEnd = PitchFrontEnd()
    private var rawCapture: RawInputCapture?
    private var wasSuppressedOnAnalysis = false
    private var activeAnalysisGeneration: UInt64 = 0
    private var onFrameHandler: (@Sendable (PitchFrame) -> Void)?
    private var analysisChunk = [Float](repeating: 0.0, count: chunkCapacity)

    public init() {
        let source = DispatchSource.makeUserDataAddSource(queue: analysisQueue)
        self.wakeSource = source
        source.setEventHandler { [weak self] in
            self?.drainAndAnalyse()
        }
        source.resume()
    }

    deinit {
        removeAllObserversLocked()
        wakeSource.cancel()
    }

    public static func hasPermission() -> Bool {
        AVAudioApplication.shared.recordPermission == .granted
    }

    public static func requestPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    public func setLowestFrequency(_ hz: Double?) {
        lock.withLock {
            lowestFrequency = hz
        }
    }

    public func suppressFor(seconds: TimeInterval) {
        guard seconds > 0 else { return }
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        lock.withLock {
            suppressUntilUptime = max(suppressUntilUptime, deadline)
        }
    }

    public func startAsync(
        onFrame: @escaping @Sendable (PitchFrame) -> Void,
        onStarted: @escaping @Sendable (String?) -> Void
    ) {
        let gen: UInt64 = lock.withLock {
            desiredRunning = true
            storedOnFrame = onFrame
            startGeneration &+= 1
            return startGeneration
        }
        registerSessionObserversIfNeeded()
        sessionQueue.async { [weak self] in
            guard let self else { return }
            let error = self.startOnSessionQueue(generation: gen, onFrame: onFrame)
            onStarted(error)
        }
    }

    public func stopAsync() {
        let teardown: (AVAudioEngine?, AVAudioSinkNode?) = lock.withLock {
            desiredRunning = false
            storedOnFrame = nil
            startGeneration &+= 1
            let activeEngine = audioEngine
            let activeSink = sinkNode
            running = false
            audioEngine = nil
            sinkNode = nil
            removeAllObserversLocked()
            return (activeEngine, activeSink)
        }
        analysisQueue.async { [weak self] in
            guard let self else { return }
            self.activeAnalysisGeneration &+= 1
            self.onFrameHandler = nil
            self.engine.stop()
        }
        if let activeEngine = teardown.0 {
            sessionQueue.async { [weak self] in
                Self.teardownEngine(activeEngine, sinkNode: teardown.1)
                self?.deactivateSessionIfStopped()
            }
        }
    }

    public func start(onFrame: @escaping @Sendable (PitchFrame) -> Void) -> String? {
        let gen: UInt64 = lock.withLock {
            desiredRunning = true
            storedOnFrame = onFrame
            startGeneration &+= 1
            return startGeneration
        }
        registerSessionObserversIfNeeded()
        return startOnSessionQueue(generation: gen, onFrame: onFrame)
    }

    public func stop() {
        let teardown: (AVAudioEngine?, AVAudioSinkNode?) = lock.withLock {
            desiredRunning = false
            storedOnFrame = nil
            startGeneration &+= 1
            let activeEngine = audioEngine
            let activeSink = sinkNode
            running = false
            audioEngine = nil
            sinkNode = nil
            removeAllObserversLocked()
            return (activeEngine, activeSink)
        }
        analysisQueue.sync {
            activeAnalysisGeneration &+= 1
            onFrameHandler = nil
            engine.stop()
        }
        if let activeEngine = teardown.0 {
            Self.teardownEngine(activeEngine, sinkNode: teardown.1)
            deactivateSessionIfStopped()
        }
    }

    private func deactivateSessionIfStopped() {
        let shouldDeactivate = lock.withLock { !desiredRunning && !running }
        guard shouldDeactivate else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func startOnSessionQueue(
        generation: UInt64,
        onFrame: @escaping @Sendable (PitchFrame) -> Void
    ) -> String? {
        let shouldProceed: Bool = lock.withLock {
            desiredRunning && startGeneration == generation && !running
        }
        guard shouldProceed else { return nil }

        guard Self.hasPermission() else {
            return "Microphone permission is required."
        }

        lock.withLock {
            lastSessionConfigureUptime = ProcessInfo.processInfo.systemUptime
        }
        AudioSessionCoordinator.configureForTunerCapture()

        let stillCurrentAfterSession: Bool = lock.withLock {
            desiredRunning && startGeneration == generation && !running
        }
        guard stillCurrentAfterSession else { return nil }

        let avEngine = AVAudioEngine()
        let inputNode = avEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0,
              format.channelCount > 0,
              format.commonFormat == .pcmFormatFloat32 else {
            return "Microphone is unavailable."
        }

        let sampleRate = format.sampleRate
        let isInterleaved = format.isInterleaved
        let channelCount = Int(format.channelCount)
        let currentLowest = lock.withLock { lowestFrequency }

        let preparedAnalysis = analysisQueue.sync { () -> Bool in
            let current: Bool = lock.withLock {
                desiredRunning && startGeneration == generation && !running
            }
            guard current else { return false }

            ring.reset()
            activeAnalysisGeneration = generation
            onFrameHandler = onFrame
            frontEnd.configure(sampleRate: sampleRate, lowestFrequency: currentLowest)
            rawCapture = RawInputCapture.fromEnvironment(sampleRate: sampleRate)
            frontEnd.reset()
            wasSuppressedOnAnalysis = false
            engine.start()
            return true
        }
        guard preparedAnalysis else { return nil }

        let sink = Self.makeSinkNode(
            ring: ring,
            isInterleaved: isInterleaved,
            channelCount: channelCount,
            wakeSource: wakeSource
        )
        avEngine.attach(sink)
        avEngine.connect(inputNode, to: sink, format: nil)
        avEngine.prepare()

        let committed: Bool = lock.withLock {
            guard desiredRunning, startGeneration == generation, !running else { return false }
            running = true
            audioEngine = avEngine
            sinkNode = sink
            if let existing = engineConfigObserver {
                NotificationCenter.default.removeObserver(existing)
            }
            engineConfigObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange,
                object: avEngine,
                queue: nil
            ) { [weak self] _ in
                self?.handleEngineConfigurationChange(for: avEngine)
            }
            return true
        }
        guard committed else {
            Self.teardownEngine(avEngine, sinkNode: sink)
            return nil
        }

        do {
            try avEngine.start()
        } catch {
            lock.withLock {
                if audioEngine === avEngine {
                    running = false
                    audioEngine = nil
                    sinkNode = nil
                    if let existing = engineConfigObserver {
                        NotificationCenter.default.removeObserver(existing)
                        engineConfigObserver = nil
                    }
                }
            }
            analysisQueue.async { [weak self] in
                guard let self, self.activeAnalysisGeneration == generation else { return }
                self.onFrameHandler = nil
                self.engine.stop()
            }
            Self.teardownEngine(avEngine, sinkNode: sink)
            return "Microphone initialization failed."
        }

        let cancelledDuringStart: Bool = lock.withLock {
            guard !desiredRunning || startGeneration != generation else { return false }
            if audioEngine === avEngine {
                running = false
                audioEngine = nil
                sinkNode = nil
                if let existing = engineConfigObserver {
                    NotificationCenter.default.removeObserver(existing)
                    engineConfigObserver = nil
                }
            }
            return true
        }
        if cancelledDuringStart {
            analysisQueue.async { [weak self] in
                guard let self, self.activeAnalysisGeneration == generation else { return }
                self.onFrameHandler = nil
                self.engine.stop()
            }
            Self.teardownEngine(avEngine, sinkNode: sink)
        }
        return nil
    }

    // Keep AVAudioSinkNode block creation in a strictly nonisolated helper so Swift 6
    // never injects a MainActor isolation check onto CoreAudio's real-time render thread.
    private nonisolated static func makeSinkNode(
        ring: SpscFloatRing,
        isInterleaved: Bool,
        channelCount: Int,
        wakeSource: DispatchSourceUserDataAdd
    ) -> AVAudioSinkNode {
        AVAudioSinkNode { _, frameCount, audioBufferList in
            let count = Int(frameCount)
            guard count > 0 else { return noErr }
            let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: audioBufferList))
            if isInterleaved {
                guard let first = abl.first, let mData = first.mData else { return noErr }
                let channels = max(1, channelCount)
                let floatCapacity = Int(first.mDataByteSize) / MemoryLayout<Float>.stride
                let sampleCount = min(count, floatCapacity / channels)
                guard sampleCount > 0 else { return noErr }
                ring.writeInterleavedMonoMix(
                    from: mData.assumingMemoryBound(to: Float.self),
                    frames: sampleCount,
                    channels: channels
                )
            } else {
                ring.writePlanarMonoMix(buffers: abl, frames: count)
            }
            wakeSource.add(data: 1)
            return noErr
        }
    }

    private static func teardownEngine(_ avEngine: AVAudioEngine, sinkNode: AVAudioSinkNode?) {
        avEngine.stop()
        if let sinkNode {
            avEngine.detach(sinkNode)
        }
    }

    // MARK: - Analysis Queue

    private func drainAndAnalyse() {
        let snapshot: (isRunning: Bool, generation: UInt64, lowest: Double?, suppressUntil: TimeInterval) = lock.withLock {
            (running && desiredRunning, startGeneration, lowestFrequency, suppressUntilUptime)
        }
        guard snapshot.isRunning,
              snapshot.generation == activeAnalysisGeneration,
              let handler = onFrameHandler else {
            return
        }

        // While our own chime or reference note plays, drop the input so the tuner doesn't hear
        // it, but keep the engine: the string is still ringing, and a restart would wait for a
        // fresh pluck before showing it again. The screen keeps the last frame meanwhile.
        if ProcessInfo.processInfo.systemUptime < snapshot.suppressUntil {
            while ring.drain(into: &analysisChunk, maxCount: Self.chunkCapacity) > 0 {}
            if !wasSuppressedOnAnalysis {
                wasSuppressedOnAnalysis = true
                frontEnd.reset()
            }
            return
        }
        wasSuppressedOnAnalysis = false

        if snapshot.lowest != frontEnd.lowestFrequency {
            frontEnd.configure(sampleRate: frontEnd.sampleRate, lowestFrequency: snapshot.lowest)
        }

        while true {
            let readCount = ring.drain(into: &analysisChunk, maxCount: Self.chunkCapacity)
            if readCount <= 0 { break }
            rawCapture?.append(analysisChunk, count: readCount)
            frontEnd.append(analysisChunk, count: readCount)
        }

        var estimate: PitchEstimate?
        frontEnd.withNextWindow { window in
            estimate = engine.process(
                window: &window,
                sampleRate: frontEnd.sampleRate,
                minFrequency: frontEnd.minFrequency
            )
        }
        guard let estimate else { return }
        let frame = PitchFrame(
            frequency: engine.frequency,
            inputLevel: estimate.inputLevel,
            tracking: engine.trackingState
        )

        let stillValid: Bool = lock.withLock {
            running && desiredRunning && startGeneration == snapshot.generation
        }
        if stillValid {
            handler(frame)
        }
    }

    // MARK: - Interruption & Route Recovery

    private func registerSessionObserversIfNeeded() {
        lock.withLock {
            guard sessionObservers.isEmpty else { return }
            let center = NotificationCenter.default
            let interruption = center.addObserver(
                forName: AVAudioSession.interruptionNotification,
                object: AVAudioSession.sharedInstance(),
                queue: nil
            ) { [weak self] notification in
                self?.handleInterruption(notification)
            }
            let routeChange = center.addObserver(
                forName: AVAudioSession.routeChangeNotification,
                object: AVAudioSession.sharedInstance(),
                queue: nil
            ) { [weak self] notification in
                self?.handleRouteChange(notification)
            }
            sessionObservers = [interruption, routeChange]
        }
    }

    private func removeAllObserversLocked() {
        let center = NotificationCenter.default
        for observer in sessionObservers {
            center.removeObserver(observer)
        }
        sessionObservers.removeAll()
        if let engineConfigObserver {
            center.removeObserver(engineConfigObserver)
            self.engineConfigObserver = nil
        }
    }

    private func handleInterruption(_ notification: Notification) {
        guard let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: rawType) else {
            return
        }

        switch type {
        case .began:
            pauseActiveEngineForRecovery()
        case .ended:
            scheduleRestartIfDesired()
        @unknown default:
            break
        }
    }

    private func handleRouteChange(_ notification: Notification) {
        guard let rawReason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) else {
            return
        }

        switch reason {
        case .newDeviceAvailable, .oldDeviceUnavailable, .override, .wakeFromSleep:
            scheduleRestartIfDesired()
        case .categoryChange:
            let elapsedSinceConfigure = lock.withLock {
                ProcessInfo.processInfo.systemUptime - lastSessionConfigureUptime
            }
            if elapsedSinceConfigure > 0.25 {
                scheduleRestartIfDesired()
            }
        default:
            break
        }
    }

    private func handleEngineConfigurationChange(for engine: AVAudioEngine) {
        let isCurrentEngine: Bool = lock.withLock {
            desiredRunning && audioEngine === engine
        }
        guard isCurrentEngine else { return }
        scheduleRestartIfDesired()
    }

    private func pauseActiveEngineForRecovery() {
        let active: (AVAudioEngine?, AVAudioSinkNode?) = lock.withLock {
            guard desiredRunning else { return (nil, nil) }
            startGeneration &+= 1
            let engine = audioEngine
            let sink = sinkNode
            running = false
            audioEngine = nil
            sinkNode = nil
            if let existing = engineConfigObserver {
                NotificationCenter.default.removeObserver(existing)
                engineConfigObserver = nil
            }
            return (engine, sink)
        }
        analysisQueue.async { [weak self] in
            guard let self else { return }
            self.activeAnalysisGeneration &+= 1
            self.engine.stop()
        }
        if let activeEngine = active.0 {
            sessionQueue.async {
                Self.teardownEngine(activeEngine, sinkNode: active.1)
            }
        }
    }

    private func scheduleRestartIfDesired() {
        let request: (gen: UInt64, onFrame: (@Sendable (PitchFrame) -> Void)?, activeEngine: AVAudioEngine?, activeSink: AVAudioSinkNode?) = lock.withLock {
            guard desiredRunning, let onFrame = storedOnFrame else {
                return (0, nil, nil, nil)
            }
            startGeneration &+= 1
            let gen = startGeneration
            let engine = audioEngine
            let sink = sinkNode
            running = false
            audioEngine = nil
            sinkNode = nil
            if let existing = engineConfigObserver {
                NotificationCenter.default.removeObserver(existing)
                engineConfigObserver = nil
            }
            return (gen, onFrame, engine, sink)
        }
        guard let onFrame = request.onFrame else { return }

        sessionQueue.async { [weak self] in
            if let activeEngine = request.activeEngine {
                Self.teardownEngine(activeEngine, sinkNode: request.activeSink)
            }
            guard let self else { return }
            _ = self.startOnSessionQueue(generation: request.gen, onFrame: onFrame)
        }
    }
}

/// Debug aid: when the app is launched with OMNI_CAPTURE_SECONDS=N, saves the first N seconds of
/// raw mic input (before any filtering) to Documents/capture-<time>.wav, so a session on the phone
/// can be replayed offline with omnituner-replay exactly as the tuner heard it. Off otherwise.
private final class RawInputCapture {
    private let sampleRate: Double
    private let limit: Int
    private var samples: [Float] = []
    private var written = false

    static func fromEnvironment(sampleRate: Double) -> RawInputCapture? {
        guard let value = ProcessInfo.processInfo.environment["OMNI_CAPTURE_SECONDS"],
              let seconds = Double(value), seconds > 0 else { return nil }
        return RawInputCapture(sampleRate: sampleRate, seconds: seconds)
    }

    private init(sampleRate: Double, seconds: Double) {
        self.sampleRate = sampleRate
        limit = Int(sampleRate * seconds)
        samples.reserveCapacity(limit)
    }

    func append(_ chunk: [Float], count: Int) {
        guard !written else { return }
        samples.append(contentsOf: chunk[0..<min(count, limit - samples.count)])
        if samples.count >= limit { write() }
    }

    private func write() {
        written = true
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        let stamp = Int(Date().timeIntervalSince1970)
        let url = documents.appendingPathComponent("capture-\(stamp).wav")
        if let file = try? AVAudioFile(forWriting: url, settings: format.settings) {
            try? file.write(from: buffer)
        }
        samples = []
    }
}
