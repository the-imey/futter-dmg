import AppKit
import ApplicationServices
import AVFoundation
import CFUtterCore
import Combine
import CoreGraphics
import Foundation
import QuartzCore
import ServiceManagement

enum OverlayMode {
    case idle
    case listening
    case copied
}

final class AppModel: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let shared = AppModel()

    // MARK: Published state

    @Published var catalog: Catalog?
    @Published var settings = AppSettings()
    @Published var onboardingDone = false
    @Published var history: [HistoryEntry] = []

    @Published var installedPacks: Set<String> = []
    @Published var assetsInstalled = false
    @Published var downloadProgress: [String: Double] = [:]
    @Published var activeDownloadPack: String?
    @Published var downloadError: String?
    @Published var downloadErrorPack: String?

    @Published var engineReady = false
    @Published var engineError: String?
    @Published var isRecording = false
    @Published var liveWords: [DisplayWord] = []
    @Published var audioLevel: Double = 0
    @Published var overlayMode: OverlayMode = .idle
    @Published var overlayNotice: String?
    @Published var overlayVisible = false {
        didSet { overlayController?.setVisible(overlayVisible) }
    }
    @Published var capsuleWidth: CGFloat = 120
    @Published var capsuleHeight: CGFloat = 120
    @Published var finalText = ""
    @Published var permissions = PermissionState()
    @Published var hotkeyRunning = false
    @Published var hotkeyNeedsRestart = false
    @Published var copiedHistoryID: UUID?
    @Published var loginItemError: String?

    weak var overlayController: OverlayController?
    var onOnboardingFinished: (() -> Void)?

    // MARK: Private state

    private let defaults = UserDefaults.standard
    private let speech = SpeechEngine()
    private let audio = AudioCapture()
    private let hotkey = HotkeyMonitor()

    private var committedWords: [CoreWord] = []
    private var partialWords: [CoreWord] = []
    private var recordingStartedAt: Date?
    private var targetApplication: NSRunningApplication?
    private var targetEditable = false
    private var hideWorkItem: DispatchWorkItem?
    private var engineToken = UUID()
    private var copiedHistoryWorkItem: DispatchWorkItem?
    private var lastLevelPublish: TimeInterval = 0
    private var isCapturingShortcut = false

    func setShortcutCaptureActive(_ active: Bool) {
        isCapturingShortcut = active
    }

    private var downloadContexts: [Int: DownloadContext] = [:]
    private var currentDownloadStage: DownloadStage?
    private var currentDownloadPackID: String?
    private var currentHostIndex = 0
    private var resumeAttempted = false

    private var urlSessionStorage: URLSession?

    private var urlSession: URLSession {
        if let existing = urlSessionStorage { return existing }
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 45
        configuration.timeoutIntervalForResource = 60 * 30
        configuration.waitsForConnectivity = true
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
        urlSessionStorage = session
        return session
    }

    private func invalidateURLSession() {
        urlSessionStorage?.finishTasksAndInvalidate()
        urlSessionStorage = nil
    }

    // MARK: Paths

    private var appSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("FUtter", isDirectory: true)
    }

    var modelsDirectory: URL {
        appSupportDirectory.appendingPathComponent("Models", isDirectory: true)
    }

    private var historyURL: URL {
        appSupportDirectory.appendingPathComponent("history.json")
    }

    // MARK: Lifecycle

    func bootstrap() {
        ensureDirectories()
        FontRegistry.registerIfNeeded()
        catalog = Catalog.bundled()
        loadSettings()
        onboardingDone = defaults.bool(forKey: "onboardingDone")
        loadHistory()
        refreshInstalledState()

        speech.onEvent = { [weak self] json in
            self?.consume(eventJSON: json)
        }
        audio.onSamples = { [weak self] samples in
            self?.speech.feed(samples)
        }
        audio.onLevel = { [weak self] level in
            self?.publishAudioLevel(level)
        }

        hotkey.update(shortcut: settings.shortcut)
        hotkey.onPress = { [weak self] in self?.hotkeyPressed() }
        hotkey.onRelease = { [weak self] in self?.hotkeyReleased() }
        refreshPermissions()
        updateCapsuleSize()
        prepareSpeechEngineIfNeeded()
    }

    private func refreshHotkeyState() {
        let running = hotkey.start()
        if hotkeyRunning != running {
            hotkeyRunning = running
        }
        let needsRestart = (permissions.inputMonitoring || permissions.accessibility) && !running
        if hotkeyNeedsRestart != needsRestart {
            hotkeyNeedsRestart = needsRestart
        }
    }

    private func ensureDirectories() {
        try? FileManager.default.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
    }

    // MARK: Selection helpers

    var selectedLanguageCode: String { settings.languageCode }

    var selectedLanguage: CatalogLanguage? {
        catalog?.language(settings.languageCode)
    }

    var selectedPack: ModelPack? {
        guard let packID = selectedLanguage?.pack else { return nil }
        return catalog?.pack(packID)
    }

    var selectedPackInstalled: Bool {
        guard let pack = selectedPack else { return false }
        return installedPacks.contains(pack.id)
    }

    var selectedLanguageReady: Bool {
        selectedPackInstalled && assetsInstalled && engineReady
    }

    func selectLanguage(_ code: String) {
        guard let language = catalog?.language(code), settings.languageCode != language.code else { return }
        settings.languageCode = language.code
        saveSettings()
        updateCapsuleSize()
        if installedPacks.contains(language.pack), assetsInstalled {
            prepareSpeechEngineIfNeeded()
        } else {
            engineReady = false
            engineError = nil
            speech.destroy()
        }
    }

    func completeOnboarding() {
        onboardingDone = true
        defaults.set(true, forKey: "onboardingDone")
        reconcileLoginItem()
        prepareSpeechEngineIfNeeded()
        onOnboardingFinished?()
    }

    // MARK: Settings

    private func loadSettings() {
        if let data = defaults.data(forKey: "settings"),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = decoded
        } else {
            settings = AppSettings()
        }
    }

    private func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: "settings")
        }
    }

    func setShortcut(_ shortcut: ShortcutConfig) {
        settings.shortcut = shortcut
        saveSettings()
        hotkey.update(shortcut: shortcut)
        refreshHotkeyState()
    }

    func setStartAtLogin(_ enabled: Bool) {
        settings.startAtLogin = enabled
        loginItemError = nil
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            loginItemError = error.localizedDescription
            settings.startAtLogin = SMAppService.mainApp.status == .enabled
        }
        saveSettings()
    }

    func reconcileLoginItem() {
        guard onboardingDone else { return }
        do {
            if settings.startAtLogin {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            loginItemError = error.localizedDescription
        }
    }

    // MARK: Downloads and installed state

    private enum DownloadStage: Equatable {
        case asset(String)
        case pack(String)
    }

    private struct DownloadSource {
        let url: URL
        let sha256: String
        let name: String
    }

    private struct DownloadContext {
        let stage: DownloadStage
        let sourceCount: Int
        let hostIndex: Int
        let sha256: String
    }

    private func refreshInstalledState() {
        let fm = FileManager.default
        var installed: Set<String> = []
        if let packs = catalog?.packs {
            for pack in packs where fm.fileExists(atPath: modelPath(pack.id).path) {
                installed.insert(pack.id)
            }
        }
        installedPacks = installed
        assetsInstalled = fm.fileExists(atPath: assetPath("vad").path)
            && fm.fileExists(atPath: assetPath("para").path)
    }

    private func modelPath(_ packID: String) -> URL {
        modelsDirectory.appendingPathComponent("\(packID).tzf")
    }

    private func assetPath(_ id: String) -> URL {
        let output = catalog?.asset(id)?.output ?? (id == "vad" ? "silero_vad.onnx" : "tinypar.tpar")
        return modelsDirectory.appendingPathComponent(output)
    }

    private func sourceCandidates(file: String, sha256: String) -> [DownloadSource] {
        guard let catalog else { return [] }
        var sources: [DownloadSource] = []
        // GitHub raw stores the original gzip bytes, which differ from the
        // Hugging Face copy used for catalog hashes. Let gzip CRC and tinyasr
        // load validation cover it instead of rejecting it with the HF hash.
        if let github = URL(string: catalog.githubBase + file) {
            sources.append(DownloadSource(url: github, sha256: "", name: "GitHub"))
        }
        if let huggingFace = URL(string: catalog.huggingfaceBase + file) {
            sources.append(DownloadSource(url: huggingFace, sha256: sha256, name: "Hugging Face"))
        }
        return sources
    }

    func downloadSelectedLanguage() {
        guard let pack = selectedPack else { return }
        download(packID: pack.id)
    }

    func download(packID: String) {
        guard catalog?.pack(packID) != nil else { return }
        if installedPacks.contains(packID), assetsInstalled {
            return
        }
        if activeDownloadPack != nil {
            downloadError = "Another model is downloading. Wait for it to finish first."
            downloadErrorPack = nil
            return
        }
        downloadError = nil
        downloadErrorPack = nil
        activeDownloadPack = packID
        currentDownloadPackID = packID
        downloadProgress[packID] = 0
        resumeAttempted = false

        let vadExists = FileManager.default.fileExists(atPath: assetPath("vad").path)
        if !vadExists {
            begin(stage: .asset("vad"), packID: packID)
        } else if !FileManager.default.fileExists(atPath: assetPath("para").path) {
            begin(stage: .asset("para"), packID: packID)
        } else {
            begin(stage: .pack(packID), packID: packID)
        }
    }

    private func begin(stage: DownloadStage, packID: String) {
        currentDownloadStage = stage
        currentHostIndex = 0
        startTaskForCurrentStage(packID: packID)
    }

    private func file(for stage: DownloadStage) -> (file: String, sha256: String, size: Int64, output: URL)? {
        switch stage {
        case .asset(let id):
            guard let asset = catalog?.asset(id) else { return nil }
            return (asset.file, asset.sha256, asset.size, assetPath(id))
        case .pack(let id):
            guard let pack = catalog?.pack(id) else { return nil }
            return (pack.file, pack.sha256, pack.size, modelPath(id))
        }
    }

    private func startTaskForCurrentStage(packID: String) {
        guard let stage = currentDownloadStage, let info = file(for: stage) else {
            failDownload("The model catalog is incomplete.")
            return
        }
        // Skip stages already installed.
        if FileManager.default.fileExists(atPath: info.output.path) {
            advanceStage(from: stage, packID: packID)
            return
        }
        let sources = sourceCandidates(file: info.file, sha256: info.sha256)
        guard currentHostIndex < sources.count else {
            retryOtherHostOrFail(packID: packID, stage: stage)
            return
        }
        let source = sources[currentHostIndex]
        let task = urlSession.downloadTask(with: source.url)
        downloadContexts[task.taskIdentifier] = DownloadContext(
            stage: stage,
            sourceCount: sources.count,
            hostIndex: currentHostIndex,
            sha256: source.sha256
        )
        switch stage {
        case .asset(let id):
            downloadProgress[packID] = id == "vad" ? 0.01 : 0.04
        case .pack:
            downloadProgress[packID] = max(downloadProgress[packID] ?? 0, 0.07)
        }
        task.resume()
    }

    private func advanceStage(from stage: DownloadStage, packID: String) {
        switch stage {
        case .asset("vad"):
            currentDownloadStage = .asset("para")
            currentHostIndex = 0
            startTaskForCurrentStage(packID: packID)
        case .asset:
            currentDownloadStage = .pack(packID)
            currentHostIndex = 0
            startTaskForCurrentStage(packID: packID)
        case .pack:
            finishDownload(packID: packID)
        }
    }

    private func finishDownload(packID: String) {
        refreshInstalledState()
        downloadProgress[packID] = 1
        activeDownloadPack = nil
        downloadError = nil
        downloadErrorPack = nil
        currentDownloadStage = nil
        currentDownloadPackID = nil
        invalidateURLSession()
        if selectedLanguage?.pack == packID {
            prepareSpeechEngineIfNeeded()
        }
    }

    private func failDownload(_ message: String) {
        downloadError = message
        downloadErrorPack = currentDownloadPackID
        activeDownloadPack = nil
        currentDownloadStage = nil
        currentDownloadPackID = nil
        invalidateURLSession()
    }

    private func retryOtherHostOrFail(packID: String, stage: DownloadStage) {
        if currentHostIndex == 0 {
            currentHostIndex = 1
            startTaskForCurrentStage(packID: packID)
        } else {
            failDownload("Download failed. Check your connection and try again.")
        }
    }

    func retryDownloadError() {
        guard let packID = downloadErrorPack else { return }
        downloadError = nil
        downloadErrorPack = nil
        download(packID: packID)
    }

    func dismissDownloadError() {
        downloadError = nil
        downloadErrorPack = nil
    }

    // MARK: URLSession download delegate

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let context = downloadContexts[downloadTask.taskIdentifier],
              let packID = currentDownloadPackID else { return }
        let fraction: Double
        if totalBytesExpectedToWrite > 0 {
            fraction = min(1, max(0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        } else if let info = file(for: context.stage), info.size > 0 {
            fraction = min(1, Double(totalBytesWritten) / Double(info.size))
        } else {
            fraction = 0
        }
        switch context.stage {
        case .asset(let id):
            downloadProgress[packID] = (id == "vad" ? 0.0 : 0.03) + fraction * 0.03
        case .pack:
            downloadProgress[packID] = 0.07 + fraction * 0.87
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let context = downloadContexts.removeValue(forKey: downloadTask.taskIdentifier),
              let packID = currentDownloadPackID,
              let info = file(for: context.stage) else { return }

        let archive = FileManager.default.temporaryDirectory
            .appendingPathComponent("futter-\(UUID().uuidString).archive")
        do {
            try FileManager.default.copyItem(at: location, to: archive)
        } catch {
            DispatchQueue.main.async { [weak self] in
                self?.failDownload("Could not save the downloaded file: \(error.localizedDescription)")
            }
            return
        }

        downloadProgress[packID] = 0.96
        let outputPath = info.output.path
        let expected = context.sha256
        let archivePath = archive.path
        DispatchQueue.global(qos: .userInitiated).async {
            let result: Result<Void, FutterError> = archivePath.withCString { archiveC in
                outputPath.withCString { outputC in
                    expected.withCString { shaC in
                        if futter_prepare_asset(archiveC, outputC, shaC) == 0 {
                            return .success(())
                        }
                        let message = futter_last_error().map { String(cString: $0) } ?? "The downloaded model could not be verified."
                        return .failure(FutterError(message))
                    }
                }
            }
            try? FileManager.default.removeItem(at: archive)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                switch result {
                case .success:
                    self.refreshInstalledState()
                    self.advanceStage(from: context.stage, packID: packID)
                case .failure(let error):
                    self.failDownload(error.message)
                }
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        guard let context = downloadContexts.removeValue(forKey: task.taskIdentifier),
              let packID = currentDownloadPackID else { return }

        if !resumeAttempted,
           let resumeData = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            resumeAttempted = true
            let resumed = urlSession.downloadTask(withResumeData: resumeData)
            downloadContexts[resumed.taskIdentifier] = context
            resumed.resume()
            return
        }
        resumeAttempted = false

        if context.hostIndex + 1 < context.sourceCount {
            currentHostIndex = context.hostIndex + 1
            startTaskForCurrentStage(packID: packID)
        } else {
            let source = context.hostIndex == 0 ? "GitHub" : "Hugging Face"
            failDownload("Download from \(source) failed: \(error.localizedDescription)")
        }
    }

    // MARK: Speech engine

    func prepareSpeechEngineIfNeeded() {
        guard let language = selectedLanguage,
              let pack = catalog?.pack(language.pack),
              installedPacks.contains(pack.id),
              assetsInstalled else {
            engineReady = false
            return
        }
        let model = modelPath(pack.id).path
        let vad = assetPath("vad").path
        let para = assetPath("para").path
        let languageCode = language.code
        let token = UUID()
        engineToken = token
        engineReady = false
        engineError = nil

        speech.prepare(
            modelPath: model,
            vadPath: vad,
            paraPath: para,
            language: languageCode
        ) { [weak self] result in
            guard let self, self.engineToken == token else { return }
            switch result {
            case .success:
                self.engineReady = true
                self.engineError = nil
            case .failure(let error):
                self.engineReady = false
                self.engineError = error.message
            }
        }
    }

    // MARK: Hotkey and recording

    private func hotkeyPressed() {
        guard !isRecording, !isCapturingShortcut else { return }
        guard permissions.microphone else {
            showOverlayNotice("Microphone access is needed")
            requestPermission(.microphone)
            return
        }
        guard let language = selectedLanguage,
              let pack = catalog?.pack(language.pack),
              installedPacks.contains(pack.id),
              assetsInstalled else {
            showOverlayNotice("Download a language model in Settings")
            return
        }
        guard engineReady else {
            let message = engineError ?? "Preparing the model…"
            showOverlayNotice(message)
            return
        }

        hideWorkItem?.cancel()
        committedWords = []
        partialWords = []
        liveWords = []
        finalText = ""
        overlayNotice = nil
        targetApplication = NSWorkspace.shared.frontmostApplication
        targetEditable = FocusInspector.isEditableFocusedElement()
        recordingStartedAt = Date()
        isRecording = true
        overlayMode = .listening
        audioLevel = 0
        updateCapsuleSize()
        overlayVisible = true
        speech.start()
        do {
            try audio.start()
        } catch {
            isRecording = false
            overlayNotice = error.localizedDescription
            overlayMode = .idle
            updateCapsuleSize()
            scheduleHide(after: 1.8)
        }
    }

    private func hotkeyReleased() {
        guard isRecording else { return }
        isRecording = false
        audio.stop()
        audioLevel = 0
        speech.finish { [weak self] in
            self?.finalizeUtterance()
        }
    }

    private func finalizeUtterance() {
        let text = joinWords(committedWords + partialWords)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let duration = recordingStartedAt.map { Date().timeIntervalSince($0) } ?? 0
        recordingStartedAt = nil

        if text.isEmpty {
            overlayMode = .idle
            overlayNotice = "No speech detected"
            liveWords = []
            updateCapsuleSize()
            scheduleHide(after: 1.2)
            return
        }

        finalText = text
        let entry = HistoryEntry(
            id: UUID(),
            text: text,
            languageCode: settings.languageCode,
            createdAt: Date(),
            durationSeconds: duration
        )
        history.insert(entry, at: 0)
        saveHistory()

        copyToPasteboard(text)
        let shouldPaste = targetEditable
            && permissions.accessibility
            && targetApplication?.processIdentifier == NSWorkspace.shared.frontmostApplication?.processIdentifier
        if shouldPaste {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) {
                _ = PasteService.pasteCommandV()
            }
        }

        overlayMode = .copied
        overlayNotice = nil
        updateCapsuleSize()
        scheduleHide(after: 1.5)
    }

    private func scheduleHide(after seconds: TimeInterval) {
        hideWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.isRecording else { return }
            self.overlayVisible = false
            self.overlayMode = .idle
            self.overlayNotice = nil
            self.liveWords = []
        }
        hideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func showOverlayNotice(_ notice: String) {
        overlayNotice = notice
        overlayMode = .idle
        liveWords = []
        updateCapsuleSize()
        if !overlayVisible {
            overlayVisible = true
        }
        scheduleHide(after: 1.8)
    }

    private func consume(eventJSON: String) {
        guard let data = eventJSON.data(using: .utf8),
              let event = try? JSONDecoder().decode(StreamEvent.self, from: data) else { return }
        switch event.type {
        case "commit":
            committedWords.append(contentsOf: event.words ?? [])
            partialWords = []
        case "replace":
            committedWords = event.words ?? []
            partialWords = []
        case "partial":
            partialWords = (event.open ?? []) + (event.tail ?? [])
        default:
            break
        }
        liveWords = displayWords(committed: committedWords, partial: partialWords)
        updateCapsuleSize()
    }

    private func publishAudioLevel(_ level: Float) {
        let now = CACurrentMediaTime()
        guard now - lastLevelPublish >= 1.0 / 36.0 else { return }
        lastLevelPublish = now
        DispatchQueue.main.async { [weak self] in
            self?.audioLevel = Double(level)
        }
    }

    // MARK: Overlay sizing

    func updateCapsuleSize() {
        if overlayMode == .copied {
            capsuleWidth = 120
            capsuleHeight = 120
            return
        }

        if liveWords.isEmpty {
            guard let notice = overlayNotice, !notice.isEmpty else {
                capsuleWidth = 120
                capsuleHeight = 120
                return
            }
            let size = measureCapsule(text: notice, fontSize: 17, maxWidth: 900, horizontalPadding: 80, verticalPadding: 44, minimumHeight: 120)
            capsuleWidth = size.width
            capsuleHeight = size.height
            return
        }

        let text = joinDisplayWords(liveWords)
        let font = overlayFontSize(27)
        let single = (text as NSString).size(withAttributes: [.font: font]).width
        if single <= 900 - 128 {
            capsuleWidth = max(120, ceil(single) + 128)
            capsuleHeight = 120
        } else {
            let maxTextWidth: CGFloat = 900 - 128
            let rect = (text as NSString).boundingRect(
                with: NSSize(width: maxTextWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font]
            )
            capsuleWidth = 900
            capsuleHeight = min(480, max(120, ceil(rect.height) + 64))
        }
    }

    private func measureCapsule(
        text: String,
        fontSize: CGFloat,
        maxWidth: CGFloat,
        horizontalPadding: CGFloat,
        verticalPadding: CGFloat,
        minimumHeight: CGFloat
    ) -> (width: CGFloat, height: CGFloat) {
        let font: NSFont = fontSize < 22
            ? roundedFont(size: fontSize, weight: .medium)
            : overlayFontSize(fontSize)
        let single = (text as NSString).size(withAttributes: [.font: font]).width
        if single <= maxWidth - horizontalPadding {
            return (max(120, ceil(single) + horizontalPadding), minimumHeight)
        }
        let rect = (text as NSString).boundingRect(
            with: NSSize(width: maxWidth - horizontalPadding, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        return (maxWidth, min(480, max(minimumHeight, ceil(rect.height) + verticalPadding)))
    }

    private func overlayFontSize(_ size: CGFloat) -> NSFont {
        if settings.languageCode == "fa" || settings.languageCode == "ur" || settings.languageCode == "ar" {
            return FontRegistry.persianNSFont(size: size, weight: .medium)
        }
        return roundedFont(size: size, weight: .semibold)
    }

    private func roundedFont(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        if let rounded = base.fontDescriptor.withDesign(.rounded) {
            return NSFont(descriptor: rounded, size: size) ?? base
        }
        return base
    }

    private func joinDisplayWords(_ words: [DisplayWord]) -> String {
        var result = ""
        for (index, word) in words.enumerated() {
            if index == 0 {
                result = word.text
            } else if word.join {
                result += word.text
            } else {
                result += " " + word.text
            }
        }
        return result
    }

    var overlayIsRTL: Bool {
        ["fa", "ar", "ur", "he"].contains(settings.languageCode)
    }

    // MARK: Clipboard and history

    func copyToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    func copyHistory(_ entry: HistoryEntry) {
        copyToPasteboard(entry.text)
        copiedHistoryID = entry.id
        copiedHistoryWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            if self?.copiedHistoryID == entry.id {
                self?.copiedHistoryID = nil
            }
        }
        copiedHistoryWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: item)
    }

    func deleteHistory(_ entry: HistoryEntry) {
        history.removeAll { $0.id == entry.id }
        saveHistory()
    }

    func clearHistory() {
        history = []
        saveHistory()
    }

    private func loadHistory() {
        guard let data = try? Data(contentsOf: historyURL) else {
            history = []
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        history = (try? decoder.decode([HistoryEntry].self, from: data)) ?? []
    }

    private func saveHistory() {
        ensureDirectories()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(history) else { return }
        try? data.write(to: historyURL, options: .atomic)
    }

    // MARK: Permissions

    func refreshPermissions() {
        var next = PermissionState()
        next.microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        next.inputMonitoring = CGPreflightListenEventAccess()
        next.accessibility = AXIsProcessTrusted()
        if next != permissions {
            permissions = next
        }
        refreshHotkeyState()
    }

    func requestPermission(_ kind: PermissionKind) {
        switch kind {
        case .microphone:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                DispatchQueue.main.async { self?.refreshPermissions() }
            }
        case .inputMonitoring:
            if !CGPreflightListenEventAccess() {
                _ = CGRequestListenEventAccess()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.refreshPermissions()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
                self?.refreshPermissions()
            }
        case .accessibility:
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            let options = [key: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.refreshPermissions()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
                self?.refreshPermissions()
            }
        }
    }

    /// Relaunch the app after the user enables Input Monitoring or Accessibility,
    /// since macOS can keep an older event-tap authorization until restart.
    func restartApp() {
        let url = Bundle.main.bundleURL
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [weak self] _, error in
            DispatchQueue.main.async {
                if error == nil {
                    NSApp.terminate(nil)
                } else {
                    self?.loginItemError = "Could not relaunch FUtter: \(error?.localizedDescription ?? "unknown error")"
                }
            }
        }
    }

    func openPrivacySettings(for kind: PermissionKind) {
        if let url = kind.settingsURL {
            NSWorkspace.shared.open(url)
        }
    }

    func revealModelsFolder() {
        NSWorkspace.shared.activateFileViewerSelecting([modelsDirectory])
    }
}
