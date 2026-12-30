import ApplicationServices
import AVFoundation
import CFUtterCore
import Cocoa
import Darwin

// MARK: - Speech engine (tinyasr via the shared C ABI)

final class SpeechEngine {
    private let queue = DispatchQueue(label: "app.futter.asr", qos: .userInitiated)
    private var handle: UnsafeMutableRawPointer?
    var onEvent: ((String) -> Void)?

    static func performanceCoreCount() -> UInt32 {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &count, &size, nil, 0) == 0, count > 0 {
            return UInt32(count)
        }
        return UInt32(max(1, ProcessInfo.processInfo.activeProcessorCount / 2))
    }

    func prepare(
        modelPath: String,
        vadPath: String,
        paraPath: String?,
        language: String,
        completion: @escaping (Result<Void, FutterError>) -> Void
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            if let handle = self.handle {
                futter_asr_destroy(handle)
                self.handle = nil
            }

            var errorBuffer = [CChar](repeating: 0, count: 1024)
            let threads = SpeechEngine.performanceCoreCount()
            let created: UnsafeMutableRawPointer? = modelPath.withCString { model in
                vadPath.withCString { vad in
                    withOptionalCString(paraPath) { para in
                        language.withCString { lang in
                            errorBuffer.withUnsafeMutableBufferPointer { buffer in
                                futter_asr_create(
                                    model,
                                    vad,
                                    para,
                                    lang,
                                    threads,
                                    buffer.baseAddress,
                                    buffer.count
                                )
                            }
                        }
                    }
                }
            }

            if let created {
                self.handle = created
                let outcome: Result<Void, FutterError> = .success(())
                DispatchQueue.main.async { completion(outcome) }
            } else {
                let message = String(cString: errorBuffer)
                let fallback = futter_last_error().map { String(cString: $0) } ?? "Could not load the speech model."
                let outcome: Result<Void, FutterError> = .failure(FutterError(message.isEmpty ? fallback : message))
                DispatchQueue.main.async { completion(outcome) }
            }
        }
    }

    func start() {
        queue.async { [weak self] in
            guard let self, let handle = self.handle else { return }
            _ = futter_asr_start(handle)
        }
    }

    func feed(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        queue.async { [weak self] in
            guard let self, let handle = self.handle else { return }
            let user = Unmanaged.passUnretained(self).toOpaque()
            samples.withUnsafeBufferPointer { buffer in
                guard let base = buffer.baseAddress else { return }
                _ = futter_asr_push(handle, base, buffer.count, speechEventCallback, user)
            }
        }
    }

    func finish(completion: @escaping () -> Void) {
        queue.async { [weak self] in
            guard let self else {
                DispatchQueue.main.async { completion() }
                return
            }
            if let handle = self.handle {
                let user = Unmanaged.passUnretained(self).toOpaque()
                _ = futter_asr_finish(handle, speechEventCallback, user)
            }
            DispatchQueue.main.async { completion() }
        }
    }

    func reset() {
        queue.async { [weak self] in
            guard let self, let handle = self.handle else { return }
            _ = futter_asr_start(handle)
        }
    }

    func destroy() {
        queue.async { [weak self] in
            guard let self else { return }
            if let handle = self.handle {
                futter_asr_destroy(handle)
                self.handle = nil
            }
        }
    }

    deinit {
        if let handle {
            futter_asr_destroy(handle)
        }
    }
}

private func withOptionalCString<T>(_ value: String?, _ body: (UnsafePointer<CChar>?) -> T) -> T {
    if let value {
        return value.withCString { body($0) }
    }
    return body(nil)
}

private let speechEventCallback: @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void = { user, eventJSON in
    guard let user, let eventJSON else { return }
    let engine = Unmanaged<SpeechEngine>.fromOpaque(user).takeUnretainedValue()
    let json = String(cString: eventJSON)
    DispatchQueue.main.async {
        engine.onEvent?(json)
    }
}

// MARK: - Microphone capture

enum AudioCaptureError: LocalizedError {
    case noInput
    case converterUnavailable

    var errorDescription: String? {
        switch self {
        case .noInput: return "No microphone input is available."
        case .converterUnavailable: return "Could not prepare the microphone audio format."
        }
    }
}

final class AudioCapture {
    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16_000,
        channels: 1,
        interleaved: false
    )!
    private var running = false

    var onSamples: (([Float]) -> Void)?
    var onLevel: ((Float) -> Void)?

    func start() throws {
        guard !running else { return }
        let input = engine.inputNode
        let format = input.inputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { throw AudioCaptureError.noInput }
        guard let converter = AVAudioConverter(from: format, to: targetFormat) else {
            throw AudioCaptureError.converterUnavailable
        }
        self.converter = converter

        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            self?.process(buffer: buffer, format: format)
        }
        engine.prepare()
        do {
            try engine.start()
            running = true
        } catch {
            input.removeTap(onBus: 0)
            self.converter = nil
            throw error
        }
    }

    func stop() {
        guard running else { return }
        running = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        converter = nil
    }

    private func process(buffer: AVAudioPCMBuffer, format: AVAudioFormat) {
        guard let converter, let channel = buffer.floatChannelData?[0] else { return }
        let frameCount = Int(buffer.frameLength)
        if frameCount > 0 {
            var sum: Float = 0
            let step = max(1, frameCount / 512)
            var count = 0
            var index = 0
            while index < frameCount {
                let value = channel[index]
                sum += value * value
                count += 1
                index += step
            }
            let rms = sqrt(sum / Float(max(1, count)))
            let level = min(1, max(0, rms * 14))
            onLevel?(level)
        }

        let ratio = targetFormat.sampleRate / format.sampleRate
        let capacity = AVAudioFrameCount((Double(frameCount) * ratio).rounded(.up)) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }
        do {
            try converter.convert(to: output, from: buffer)
        } catch {
            return
        }
        guard let data = output.floatChannelData?[0], output.frameLength > 0 else { return }
        let samples = Array(UnsafeBufferPointer(start: data, count: Int(output.frameLength)))
        onSamples?(samples)
    }

    deinit {
        stop()
    }
}

// MARK: - Global shortcut

final class HotkeyMonitor {
    var shortcut: ShortcutConfig
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?

    private(set) var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var isDown = false

    init(shortcut: ShortcutConfig = .optionDefault) {
        self.shortcut = shortcut
    }

    func update(shortcut: ShortcutConfig) {
        self.shortcut = shortcut
        isDown = false
    }

    @discardableResult
    func start() -> Bool {
        if tap != nil { return true }
        let mask = (CGEventMask(1) << CGEventType.flagsChanged.rawValue)
            | (CGEventMask(1) << CGEventType.keyDown.rawValue)
            | (CGEventMask(1) << CGEventType.keyUp.rawValue)
        let user = Unmanaged.passUnretained(self).toOpaque()
        let options: [CGEventTapOptions] = [.listenOnly, .defaultTap]
        for option in options {
            guard let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: option,
                eventsOfInterest: mask,
                callback: hotkeyTapCallback,
                userInfo: user
            ) else {
                continue
            }
            guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
                CFMachPortInvalidate(tap)
                continue
            }
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            self.tap = tap
            self.source = source
            let mode = option == .listenOnly ? "listenOnly" : "defaultTap"
            FutterLog.write("hotkey tap ready (\(mode)): \(shortcut.displayName)")
            return true
        }
        FutterLog.write("hotkey tap unavailable; enable Input Monitoring and Accessibility")
        return false
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        tap = nil
        source = nil
        isDown = false
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) {
        guard type == .flagsChanged || type == .keyDown || type == .keyUp else { return }

        if shortcut.isModifierOnly {
            guard type == .flagsChanged else { return }
            let bits = ShortcutFlags.bits(from: event.flags) & shortcut.modifiers
            let pressed = shortcut.modifiers != 0 && bits == shortcut.modifiers
            setDown(pressed)
            return
        }

        guard let keyCode = shortcut.keyCode else { return }
        let eventKey = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        if type == .keyDown {
            if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return }
            guard eventKey == keyCode else { return }
            let bits = ShortcutFlags.bits(from: event.flags) & shortcut.modifiers
            if bits == shortcut.modifiers {
                setDown(true)
            }
        } else if type == .keyUp, eventKey == keyCode {
            setDown(false)
        }
    }

    private func setDown(_ down: Bool) {
        guard down != isDown else { return }
        isDown = down
        FutterLog.write("hotkey \(down ? "down" : "up"): \(shortcut.displayName)")
        let action = { [weak self] in
            guard let self else { return }
            if down { self.onPress?() } else { self.onRelease?() }
        }
        DispatchQueue.main.async(execute: action)
    }

    deinit {
        stop()
    }
}

private let hotkeyTapCallback: CGEventTapCallBack = { _, type, event, user in
    guard let user else { return Unmanaged.passUnretained(event) }
    let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(user).takeUnretainedValue()
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let tap = monitor.tap {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
        return Unmanaged.passUnretained(event)
    }
    monitor.handle(type: type, event: event)
    return Unmanaged.passUnretained(event)
}

// MARK: - Focused field and paste

enum FocusInspector {
    static func isEditableFocusedElement() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused else {
            return false
        }
        guard CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
        let element = unsafeBitCast(focused, to: AXUIElement.self)
        var roleValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleValue) == .success,
              let role = roleValue as? String else {
            return false
        }
        let editableRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
        return editableRoles.contains(role)
    }
}

enum PasteService {
    static func pasteCommandV() -> Bool {
        guard AXIsProcessTrusted() || CGPreflightPostEventAccess() else { return false }
        guard let source = CGEventSource(stateID: .hidSystemState) else { return false }
        let keyCode: CGKeyCode = 9 // physical V key
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return false
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }
}
