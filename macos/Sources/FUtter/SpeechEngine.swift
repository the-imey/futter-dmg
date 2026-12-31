import ApplicationServices
import AudioToolbox
import AVFoundation
import CFUtterCore
import Carbon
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
    private let converterLock = NSLock()
    private let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16_000,
        channels: 1,
        interleaved: false
    )!
    private var running = false
    private var tapInstalled = false
    private var configurationObserver: NSObjectProtocol?

    var onSamples: (([Float]) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onInterruption: ((String) -> Void)?

    deinit {
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
        stop()
    }

    func start(preferredUID: String? = nil) throws {
        guard !running else { return }
        let input = engine.inputNode
        if let uid = preferredUID, let deviceID = MicrophoneDevices.deviceID(forUID: uid) {
            var selected = deviceID
            if let unit = input.audioUnit {
                _ = AudioUnitSetProperty(
                    unit,
                    kAudioOutputUnitProperty_CurrentDevice,
                    kAudioUnitScope_Global,
                    0,
                    &selected,
                    UInt32(MemoryLayout<AudioDeviceID>.size)
                )
            }
        }
        let format = input.inputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { throw AudioCaptureError.noInput }
        guard let converter = AVAudioConverter(from: format, to: targetFormat) else {
            throw AudioCaptureError.converterUnavailable
        }
        converterLock.lock()
        self.converter = converter
        converterLock.unlock()

        // A failed earlier start or a route change can leave a tap behind.
        if tapInstalled {
            input.removeTap(onBus: 0)
            tapInstalled = false
        }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            self?.process(buffer: buffer, format: format)
        }
        tapInstalled = true
        if configurationObserver == nil {
            configurationObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange,
                object: engine,
                queue: .main
            ) { [weak self] _ in
                guard let self, self.running else { return }
                self.stop()
                self.onInterruption?("The microphone changed or disconnected.")
            }
        }

        engine.prepare()
        do {
            try engine.start()
            running = true
        } catch {
            if tapInstalled {
                input.removeTap(onBus: 0)
                tapInstalled = false
            }
            converterLock.lock()
            self.converter = nil
            converterLock.unlock()
            engine.stop()
            engine.reset()
            throw error
        }
    }

    func stop() {
        let wasRunning = running
        running = false
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        if wasRunning {
            engine.stop()
            engine.reset()
        }
        converterLock.lock()
        converter = nil
        converterLock.unlock()
    }

    private func process(buffer: AVAudioPCMBuffer, format: AVAudioFormat) {
        converterLock.lock()
        let activeConverter = converter
        converterLock.unlock()
        guard let activeConverter, let channel = buffer.floatChannelData?[0] else { return }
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
            try activeConverter.convert(to: output, from: buffer)
        } catch {
            return
        }
        guard let data = output.floatChannelData?[0], output.frameLength > 0 else { return }
        let samples = Array(UnsafeBufferPointer(start: data, count: Int(output.frameLength)))
        onSamples?(samples)
    }
}

// MARK: - Global shortcut

final class HotkeyMonitor {
    var shortcut: ShortcutConfig
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var isDown = false

    fileprivate static let hotKeySignature: OSType = 0x4655_5454 // FUTT
    fileprivate static let hotKeyID: UInt32 = 1

    init(shortcut: ShortcutConfig = .optionDefault) {
        self.shortcut = shortcut
    }

    func update(shortcut: ShortcutConfig) {
        stop()
        self.shortcut = shortcut
    }

    @discardableResult
    func start() -> Bool {
        if globalMonitor != nil || localMonitor != nil || hotKeyRef != nil { return true }
        isDown = false

        if shortcut.isModifierOnly {
            guard startEventMonitors(mask: [.flagsChanged]) else {
                FutterLog.write("hotkey monitor unavailable; enable Input Monitoring")
                return false
            }
            FutterLog.write("hotkey modifier monitor ready: \(shortcut.displayName)")
            return true
        }

        if startCarbonHotKey() {
            FutterLog.write("hotkey registered with system: \(shortcut.displayName)")
            return true
        }

        // Fallback for unusual layouts where Carbon registration is unavailable.
        guard startEventMonitors(mask: [.flagsChanged, .keyDown, .keyUp]) else {
            FutterLog.write("hotkey monitor unavailable; enable Input Monitoring")
            return false
        }
        FutterLog.write("hotkey passive monitor ready: \(shortcut.displayName)")
        return true
    }

    func stop() {
        stopEventMonitors()
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
        isDown = false
    }

    private func startEventMonitors(mask: NSEvent.EventTypeMask) -> Bool {
        let global = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handle(event: event)
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handle(event: event)
            return event
        }
        globalMonitor = global
        localMonitor = local
        return global != nil || local != nil
    }

    private func stopEventMonitors() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
    }

    private func startCarbonHotKey() -> Bool {
        guard let keyCode = shortcut.keyCode else { return false }
        var eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        let user = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            carbonHotKeyHandler,
            eventTypes.count,
            &eventTypes,
            user,
            &handlerRef
        )
        guard installStatus == noErr else {
            handlerRef = nil
            return false
        }
        let identifier = EventHotKeyID(signature: Self.hotKeySignature, id: Self.hotKeyID)
        let registerStatus = RegisterEventHotKey(
            UInt32(keyCode),
            carbonModifiers(shortcut.modifiers),
            identifier,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        guard registerStatus == noErr else {
            hotKeyRef = nil
            if let handlerRef {
                RemoveEventHandler(handlerRef)
                self.handlerRef = nil
            }
            return false
        }
        return true
    }

    private func carbonModifiers(_ modifiers: UInt) -> UInt32 {
        var result: UInt32 = 0
        if modifiers & ShortcutConfig.controlBit != 0 { result |= UInt32(controlKey) }
        if modifiers & ShortcutConfig.optionBit != 0 { result |= UInt32(optionKey) }
        if modifiers & ShortcutConfig.shiftBit != 0 { result |= UInt32(shiftKey) }
        if modifiers & ShortcutConfig.commandBit != 0 { result |= UInt32(cmdKey) }
        return result
    }

    fileprivate func handle(event: NSEvent) {
        if shortcut.isModifierOnly {
            guard event.type == .flagsChanged else { return }
            let bits = ShortcutFlags.bits(from: event.modifierFlags) & shortcut.modifiers
            let pressed = shortcut.modifiers != 0 && bits == shortcut.modifiers
            setDown(pressed)
            return
        }

        guard let keyCode = shortcut.keyCode else { return }
        if event.type == .keyDown {
            guard !event.isARepeat, event.keyCode == keyCode else { return }
            let bits = ShortcutFlags.bits(from: event.modifierFlags) & shortcut.modifiers
            if bits == shortcut.modifiers {
                setDown(true)
            }
        } else if event.type == .keyUp, event.keyCode == keyCode {
            setDown(false)
        }
    }

    fileprivate func setDown(_ down: Bool) {
        guard down != isDown else { return }
        isDown = down
        let name = shortcut.displayName
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            FutterLog.write("hotkey \(down ? "down" : "up"): \(name)")
            if down {
                self.onPress?()
            } else {
                self.onRelease?()
            }
        }
    }

    deinit {
        stop()
    }
}

private let carbonHotKeyHandler: EventHandlerProcPtr = { _, event, user in
    guard let event, let user else { return noErr }
    var identifier = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &identifier
    )
    guard status == noErr,
          identifier.signature == HotkeyMonitor.hotKeySignature,
          identifier.id == HotkeyMonitor.hotKeyID else {
        return noErr
    }
    let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(user).takeUnretainedValue()
    let kind = GetEventKind(event)
    if kind == UInt32(kEventHotKeyPressed) {
        monitor.setDown(true)
    } else if kind == UInt32(kEventHotKeyReleased) {
        monitor.setDown(false)
    }
    return noErr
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
