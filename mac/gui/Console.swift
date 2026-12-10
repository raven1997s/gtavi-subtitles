import AppKit
import AVFoundation
import CoreImage.CIFilterBuiltins
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Host Backend

struct ConsoleLogEntry: Identifiable, Equatable {
    let id = UUID()
    let timestamp: String
    let message: String
    let isError: Bool
}

@MainActor
final class Host: ObservableObject {
    @Published var running = false
    @Published var busy = false
    @Published var status = "准备就绪"
    @Published var progress: Double?
    @Published var link: URL?
    @Published var secondaryLink: URL?
    @Published var levelDb: Double?
    @Published var revision = 0
    @Published var file: URL?
    @Published var selectedApp: URL?
    @Published var microphones: [String] = []
    @Published var isError = false
    @Published var logs: [ConsoleLogEntry] = []

    let resources = Bundle.main.resourceURL!
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("GameSub LAN")
    let defaultModel = "ggml-base-q5_1.bin"
    private var child: Process?
    private var stopRequested = false
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    init() {
        refreshMicrophones()
    }

    var packs: URL {
        if let path = UserDefaults.standard.string(forKey: "packs") { return URL(fileURLWithPath: path) }
        return support.appendingPathComponent("packs")
    }
    var model: URL {
        if let path = UserDefaults.standard.string(forKey: "model") { return URL(fileURLWithPath: path) }
        return support.appendingPathComponent(defaultModel)
    }
    var defaultBaseInstalled: Bool {
        baseReady(support.appendingPathComponent("packs"))
    }
    var defaultFullInstalled: Bool {
        fullReady(support.appendingPathComponent("packs"))
    }
    var hasCustomPacks: Bool {
        UserDefaults.standard.string(forKey: "packs") != nil
    }
    var modelReady: Bool {
        FileManager.default.isReadableFile(atPath: model.path)
    }

    func refreshMicrophones() {
        let session = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInMicrophone, .externalUnknown],
            mediaType: .audio,
            position: .unspecified
        )
        let names = session.devices.map(\.localizedName).filter { !$0.isEmpty }
        microphones = Array(NSOrderedSet(array: names)) as? [String] ?? names
    }

    private func libraryReady(_ root: URL, library: String) -> Bool {
        let dir = root.appendingPathComponent(library)
        let files = library == "police"
            ? ["subtitles.sqlite", "fp_index.bin", "dct.entries.bin", "dct.packets.bin"]
            : ["subtitles.sqlite", "fp_index.bin"]
        for name in files {
            let url = dir.appendingPathComponent(name)
            guard FileManager.default.isReadableFile(atPath: url.path),
                  let info = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  info.isRegularFile == true, (info.fileSize ?? 0) > 0 else { return false }
        }
        return true
    }

    func baseReady(_ root: URL) -> Bool {
        ["radio", "music", "npc"].allSatisfy { libraryReady(root, library: $0) }
    }

    func policeReady(_ root: URL) -> Bool {
        libraryReady(root, library: "police")
    }

    func fullReady(_ root: URL) -> Bool {
        baseReady(root) && policeReady(root)
    }

    func appendLog(_ message: String, isError: Bool = false) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let entry = ConsoleLogEntry(
            timestamp: Self.timeFormatter.string(from: Date()),
            message: trimmed,
            isError: isError
        )
        logs.append(entry)
        if logs.count > 200 {
            logs.removeFirst(logs.count - 200)
        }
    }

    func formattedLogs() -> String {
        logs.map { "[\($0.timestamp)] \($0.message)" }.joined(separator: "\n")
    }

    func clearError() {
        isError = false
    }

    private func setError(_ message: String) {
        status = message
        isError = true
        appendLog(message, isError: true)
    }

    private func run(_ args: [String], service: Bool = false, extraEnv: [String: String] = [:], onSuccess: (() -> Void)? = nil) {
        guard child == nil else { return }
        isError = false
        progress = nil
        levelDb = nil
        secondaryLink = nil
        let process = Process()
        process.executableURL = resources.appendingPathComponent("python/bin/python3")
        process.arguments = ["-E", "-B", "-u"] + args
        var env: [String: String] = [
            "PATH": resources.appendingPathComponent("bin").path + ":/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": NSHomeDirectory(),
            "LANG": "en_US.UTF-8",
            "TMPDIR": NSTemporaryDirectory()
        ]
        for (k, v) in ProcessInfo.processInfo.environment where k.lowercased().hasSuffix("_proxy") {
            if !v.isEmpty { env[k] = v }
        }
        for (k, v) in extraEnv { env[k] = v }
        process.environment = env
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            setError(error.localizedDescription)
            return
        }
        stopRequested = false
        child = process
        busy = true
        running = service
        status = service ? "正在启动识别服务…" : "正在准备资源…"
        appendLog(status)
        Task {
            var last = ""
            do {
                for try await line in output.fileHandleForReading.bytes.lines {
                    if service, line.hasPrefix("LEVEL ") {
                        if let db = Double(line.dropFirst(6).trimmingCharacters(in: .whitespaces)) {
                            levelDb = db
                        }
                        continue
                    }
                    if !service, line.hasPrefix("PROGRESS ") {
                        let rest = line.dropFirst(9)
                        if let space = rest.firstIndex(of: " "),
                           let pct = Double(rest[..<space]) {
                            progress = min(max(pct / 100.0, 0.0), 1.0)
                            let msg = String(rest[rest.index(after: space)...])
                            status = msg
                            last = msg
                            continue
                        }
                    }
                    last = line
                    if service, line.hasPrefix("同一局域网打开 "), let address = line.split(separator: " ").last {
                        link = URL(string: String(address))
                    } else if service, line.hasPrefix("备用局域网地址 "), let address = line.split(separator: " ").last {
                        secondaryLink = URL(string: String(address))
                    }
                    status = line
                    appendLog(line)
                }
            } catch {
                setError(error.localizedDescription)
            }
            process.waitUntilExit()
            child = nil
            busy = false
            running = false
            progress = nil
            levelDb = nil
            link = nil
            secondaryLink = nil
            if stopRequested {
                status = "已停止"
                isError = false
                appendLog(status)
            } else if process.terminationReason == .uncaughtSignal {
                setError("进程异常退出（信号 \(process.terminationStatus)）")
            } else if process.terminationStatus == 0 {
                status = service ? "服务已停止" : "安装完成"
                isError = false
                appendLog(status)
                onSuccess?()
            } else {
                let message = last.isEmpty ? "操作失败（\(process.terminationStatus)）" : last
                setError(message)
            }
            revision += 1
        }
    }

    func stop() {
        if let child, child.isRunning {
            stopRequested = true
            child.terminate()
        }
    }

    func choose(_ prompt: String, types: [UTType] = [], folder: Bool = false, multiple: Bool = false) -> [URL] {
        let panel = NSOpenPanel()
        panel.message = prompt
        panel.canChooseDirectories = folder
        panel.canChooseFiles = !folder
        panel.allowsMultipleSelection = multiple
        if !types.isEmpty { panel.allowedContentTypes = types }
        return panel.runModal() == .OK ? panel.urls : []
    }

    func selectPacks() {
        guard let path = choose("选择包含 radio、music、npc（可选 police）的文件夹", folder: true).first else { return }
        guard baseReady(path) else { setError("目录缺少基础三库文件（radio / music / npc）"); return }
        UserDefaults.standard.set(path.path, forKey: "packs")
        status = policeReady(path) ? "已选择完整四库" : "已选择基础三库"
        isError = false
        appendLog("\(status)：\(path.path)")
        revision += 1
    }

    func installBasePacks(local: Bool) {
        let dest = support.appendingPathComponent("packs")
        if baseReady(dest) {
            UserDefaults.standard.removeObject(forKey: "packs")
            revision += 1
            status = "已切换至本机资源"
            isError = false
            appendLog("已切换至本机资源：\(dest.path)")
            return
        }
        var args = [resources.appendingPathComponent("setup.py").path, "base", dest.path]
        if local {
            guard let base = choose("选择 base_packs.zip", types: [.zip]).first else { return }
            args = [resources.appendingPathComponent("install_packs.py").path, "--base-only", base.path, "--dest", dest.path]
        }
        run(args) { UserDefaults.standard.removeObject(forKey: "packs") }
    }

    func installPolicePack(local: Bool) {
        let dest = packs
        guard baseReady(dest) else { setError("请先安装基础三库"); return }
        var args = [resources.appendingPathComponent("setup.py").path, "police", dest.path]
        if local {
            guard let police = choose("选择 police_pack.zip", types: [.zip]).first else { return }
            args = [resources.appendingPathComponent("install_packs.py").path, "--add-police", police.path, "--dest", dest.path]
        }
        run(args)
    }

    func installFullPacks(local: Bool) {
        let dest = support.appendingPathComponent("packs")
        if fullReady(dest) {
            UserDefaults.standard.removeObject(forKey: "packs")
            revision += 1
            status = "已使用本机完整四库"
            isError = false
            appendLog("已切换至本机完整四库：\(dest.path)")
            return
        }
        if baseReady(dest) && !local {
            UserDefaults.standard.removeObject(forKey: "packs")
            installPolicePack(local: false)
            return
        }
        var args = [resources.appendingPathComponent("setup.py").path, "packs", dest.path]
        if local {
            let files = choose("同时选中 base_packs.zip 和 police_pack.zip", types: [.zip], multiple: true)
            if files.isEmpty { return }
            guard let base = files.first(where: { $0.lastPathComponent == "base_packs.zip" }),
                  let police = files.first(where: { $0.lastPathComponent == "police_pack.zip" }) else {
                setError("请同时选中两份原版 ZIP"); return
            }
            args = [resources.appendingPathComponent("install_packs.py").path, base.path, police.path, "--dest", dest.path]
        }
        run(args) { UserDefaults.standard.removeObject(forKey: "packs") }
    }

    func downloadModel(_ next: (() -> Void)? = nil) {
        let to = support.appendingPathComponent(defaultModel)
        run([resources.appendingPathComponent("setup.py").path, "model", to.path]) {
            UserDefaults.standard.removeObject(forKey: "model")
            next?()
        }
    }

    func selectModel() {
        guard let path = choose("选择 whisper.cpp 的 GGML .bin 模型文件").first else { return }
        UserDefaults.standard.set(path.path, forKey: "model")
        isError = false
        appendLog("已选择模型：\(path.lastPathComponent)")
        revision += 1
    }

    private func preferredWhisperExecutable() -> String {
        let serverBin = resources.appendingPathComponent("bin/whisper-server")
        if FileManager.default.isExecutableFile(atPath: serverBin.path) {
            return serverBin.path
        }
        return resources.appendingPathComponent("bin/whisper-cli").path
    }

    func start(
        source: String,
        micDevice: String,
        fft: Bool,
        asr: Bool,
        translateEnabled: Bool,
        translateURL: String,
        translateModel: String,
        translateToken: String
    ) {
        guard baseReady(packs) else { setError("请先安装或选择基础字幕库"); return }
        var args = [resources.appendingPathComponent("server.py").path, "--packs", packs.path, "--emit-level"]
        var extraEnv: [String: String] = [:]
        if fft && policeReady(packs) { args += ["--police-fft"] }
        if source == "app" {
            guard let app = selectedApp, let id = Bundle(url: app)?.bundleIdentifier else {
                setError("请选择正在运行的应用"); return
            }
            args += ["--app-audio", id]
        } else if source == "file" {
            guard let file else { setError("请选择录音或视频"); return }
            args += ["--file", file.path]
        } else if !micDevice.isEmpty && micDevice != "default" {
            args += ["--device", micDevice]
        }
        if asr {
            guard FileManager.default.isReadableFile(atPath: model.path) else {
                downloadModel {
                    self.start(
                        source: source,
                        micDevice: micDevice,
                        fft: fft,
                        asr: true,
                        translateEnabled: translateEnabled,
                        translateURL: translateURL,
                        translateModel: translateModel,
                        translateToken: translateToken
                    )
                }
                return
            }
            args += ["--asr-model", model.path, "--whisper-cli", preferredWhisperExecutable()]
            let trimmedURL = translateURL.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedModel = translateModel.trimmingCharacters(in: .whitespacesAndNewlines)
            if translateEnabled && !trimmedURL.isEmpty && !trimmedModel.isEmpty {
                args += ["--translate-url", trimmedURL, "--translate-model", trimmedModel]
                let trimmedToken = translateToken.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedToken.isEmpty {
                    extraEnv["SUBTITLE_TRANSLATE_KEY"] = trimmedToken
                }
            }
        }
        run(args, service: true, extraEnv: extraEnv)
    }
}

// MARK: - App Entry

@main
struct SubtitleConsole: App {
    @StateObject private var host = Host()
    @State private var source = "mic"
    @AppStorage("selectedMic") private var selectedMic = "default"
    @AppStorage("useFFT") private var fft = true
    @AppStorage("useASR") private var asr = true
    @AppStorage("useTranslate") private var translateEnabled = false
    @AppStorage("translateURL") private var translateURL = ""
    @AppStorage("translateModel") private var translateModel = ""
    @State private var translateToken = ""

    var body: some Scene {
        Window("游戏字幕 · Mac 主机", id: "host") {
            ConsoleView(
                host: host,
                source: $source,
                selectedMic: $selectedMic,
                fft: $fft,
                asr: $asr,
                translateEnabled: $translateEnabled,
                translateURL: $translateURL,
                translateModel: $translateModel,
                translateToken: $translateToken
            )
            .preferredColorScheme(.dark)
            .frame(minWidth: 440, idealWidth: 580, maxWidth: .infinity,
                   minHeight: 420, idealHeight: 700, maxHeight: .infinity)
            .onDisappear { host.stop() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                host.stop()
            }
        }
        .defaultSize(width: 580, height: 700)
        .windowResizability(.contentMinSize)
    }
}

// MARK: - Design Tokens

private enum ConsoleTheme {

    static let canvas = Color(red: 0.067, green: 0.071, blue: 0.090)        // #111217
    static let stage = Color(red: 0.098, green: 0.106, blue: 0.137)         // #191B23
    static let well = Color(red: 0.055, green: 0.059, blue: 0.075)          // #0E0F13
    static let controlFill = Color(red: 0.133, green: 0.145, blue: 0.188)   // #222530
    static let controlHover = Color(red: 0.165, green: 0.180, blue: 0.235)  // #2A2E3C
    static let segmentTrack = Color(red: 0.086, green: 0.094, blue: 0.122)  // #16181F
    static let segmentSelected = Color(red: 0.161, green: 0.173, blue: 0.224) // #292C39

    static let hairline = Color(red: 0.165, green: 0.173, blue: 0.220)      // #2A2C38
    static let controlBorder = Color(red: 0.216, green: 0.227, blue: 0.290) // #373A4A

    static let inkPrimary = Color(red: 0.969, green: 0.961, blue: 0.973)    // #F7F5F8
    static let inkSecondary = Color(red: 0.678, green: 0.663, blue: 0.714)  // #ADA9B6
    static let inkTertiary = Color(red: 0.514, green: 0.502, blue: 0.557)   // #83808E

    static let accent = Color(red: 1.000, green: 0.420, blue: 0.620)        // #FF6B9E (icons, borders, toggles)
    static let accentButton = Color(red: 0.839, green: 0.196, blue: 0.443)  // #D63271
    static let accentButtonHover = Color(red: 0.894, green: 0.255, blue: 0.502) // #E44180
    static let accentButtonPress = Color(red: 0.737, green: 0.153, blue: 0.380) // #BC2761

    static let live = Color(red: 0.369, green: 0.878, blue: 0.627)          // #5EE0A0
    static let warning = Color(red: 0.961, green: 0.718, blue: 0.349)       // #F5B759
    static let danger = Color(red: 1.000, green: 0.431, blue: 0.486)        // #FF6E7C
    static let dangerText = Color(red: 1.000, green: 0.620, blue: 0.659)    // #FF9EA8
}

// MARK: - Brand Mark & Button Styles

private struct BrandMark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(ConsoleTheme.well)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(ConsoleTheme.controlBorder, lineWidth: 1)
                )
            VStack(alignment: .leading, spacing: 3) {
                Capsule().fill(ConsoleTheme.accent).frame(width: 15, height: 2.8)
                Capsule().fill(ConsoleTheme.accent).frame(width: 10.5, height: 2.8)
                Capsule().fill(ConsoleTheme.accent).frame(width: 13, height: 2.8)
            }
        }
        .frame(width: 30, height: 30)
        .accessibilityHidden(true)
    }
}

private struct ConsolePrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false
    var fillsWidth = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundColor(isEnabled ? .white : ConsoleTheme.inkTertiary)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(backgroundColor(pressed: configuration.isPressed))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        isEnabled ? Color.white.opacity(configuration.isPressed ? 0.08 : 0.16) : ConsoleTheme.hairline,
                        lineWidth: 1
                    )
            )
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }

    private func backgroundColor(pressed: Bool) -> Color {
        guard isEnabled else { return ConsoleTheme.controlFill }
        if pressed { return ConsoleTheme.accentButtonPress }
        if isHovered { return ConsoleTheme.accentButtonHover }
        return ConsoleTheme.accentButton
    }
}

private struct ConsoleSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false
    var fillsWidth = false
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(compact ? .caption.weight(.medium) : .callout.weight(.medium))
            .foregroundColor(isEnabled ? ConsoleTheme.inkPrimary : ConsoleTheme.inkTertiary)
            .padding(.horizontal, compact ? 10 : 14)
            .padding(.vertical, compact ? 5.5 : 8.5)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .background(
                RoundedRectangle(cornerRadius: compact ? 7 : 9, style: .continuous)
                    .fill(backgroundColor(pressed: configuration.isPressed))
            )
            .overlay(
                RoundedRectangle(cornerRadius: compact ? 7 : 9, style: .continuous)
                    .strokeBorder(
                        isHovered && isEnabled ? ConsoleTheme.inkTertiary.opacity(0.6) : ConsoleTheme.controlBorder,
                        lineWidth: 1
                    )
            )
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
    }

    private func backgroundColor(pressed: Bool) -> Color {
        guard isEnabled else { return ConsoleTheme.segmentTrack }
        if pressed { return ConsoleTheme.stage }
        if isHovered { return ConsoleTheme.controlHover }
        return ConsoleTheme.controlFill
    }
}

private struct ConsoleStopButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundColor(ConsoleTheme.dangerText)
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(ConsoleTheme.danger.opacity(configuration.isPressed ? 0.28 : (isHovered ? 0.22 : 0.14)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(ConsoleTheme.danger.opacity(isHovered ? 0.65 : 0.42), lineWidth: 1)
            )
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

// MARK: - Source Model

private enum AudioSourceOption: String, CaseIterable, Identifiable {
    case mic
    case app
    case file

    var id: String { rawValue }

    var label: String {
        switch self {
        case .mic: return "Mac 麦克风"
        case .app: return "应用声音"
        case .file: return "录音文件"
        }
    }

    var symbol: String {
        switch self {
        case .mic: return "mic.fill"
        case .app: return "macwindow"
        case .file: return "waveform"
        }
    }
}

// MARK: - Main Console View

private struct ConsoleView: View {
    @Environment(\.openURL) private var openURL
    @ObservedObject var host: Host
    @Binding var source: String
    @Binding var selectedMic: String
    @Binding var fft: Bool
    @Binding var asr: Bool
    @Binding var translateEnabled: Bool
    @Binding var translateURL: String
    @Binding var translateModel: String
    @Binding var translateToken: String

    @State private var copiedLink = false
    @State private var copiedLogs = false
    @State private var showLogs = false
    @State private var useSecondaryLink = false
    @State private var copyResetTask: Task<Void, Never>?
    @State private var logCopyResetTask: Task<Void, Never>?

    private var baseReady: Bool { host.baseReady(host.packs) }
    private var policeReady: Bool { host.policeReady(host.packs) }
    private var isLive: Bool { host.running && host.link != nil }
    private var selectedSource: AudioSourceOption { AudioSourceOption(rawValue: source) ?? .mic }

    private var activeURL: URL? {
        if useSecondaryLink, let secondary = host.secondaryLink {
            return secondary
        }
        return host.link
    }

    private var sourceMissingTarget: String? {
        switch selectedSource {
        case .mic:
            return nil
        case .app:
            return host.selectedApp == nil ? "选择应用…" : nil
        case .file:
            return host.file == nil ? "选择录音或视频…" : nil
        }
    }

    private func chooseSourceTarget() {
        switch selectedSource {
        case .mic:
            return
        case .app:
            guard let url = host.choose("选择正在播放声音的应用，如 PS Remote Play", types: [.application]).first else { return }
            host.selectedApp = url
        case .file:
            guard let url = host.choose("选择本地音视频").first else { return }
            host.file = url
        }
        host.clearError()
    }

    private var activeSourceLabel: String {
        switch selectedSource {
        case .mic:
            return (selectedMic.isEmpty || selectedMic == "default") ? "系统默认麦克风" : selectedMic
        case .app:
            if let app = host.selectedApp {
                return app.deletingPathExtension().lastPathComponent
            }
            return "应用声音"
        case .file:
            return host.file?.lastPathComponent ?? "录音文件"
        }
    }

    private var configSummary: String {
        var parts = [activeSourceLabel, policeReady ? "四库" : "基础三库"]
        if fft && policeReady { parts.append("警台 FFT") }
        if asr { parts.append(translateEnabled ? "人声听写+中文翻译" : "人声听写") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        ZStack(alignment: .top) {
            ConsoleTheme.canvas.ignoresSafeArea()

            RadialGradient(
                colors: [
                    (isLive ? ConsoleTheme.accent : Color.white).opacity(isLive ? 0.085 : 0.025),
                    Color.clear
                ],
                center: .top,
                startRadius: 10,
                endRadius: 280
            )
            .frame(height: 260)
            .allowsHitTesting(false)
            .ignoresSafeArea()

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 22) {
                    headerBar
                    broadcastStage
                    if host.isError && !host.busy {
                        errorBanner
                    }
                    configurationSections
                    logDrawerSection
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .tint(ConsoleTheme.accent)
        .onChange(of: source) { _ in
            host.clearError()
        }
        .onChange(of: host.link) { newLink in
            if newLink == nil {
                copiedLink = false
                useSecondaryLink = false
                copyResetTask?.cancel()
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 12) {
            BrandMark()
            VStack(alignment: .leading, spacing: 1) {
                Text("GameSub LAN")
                    .font(.headline.weight(.semibold))
                    .foregroundColor(ConsoleTheme.inkPrimary)
                Text("局域网字幕主机")
                    .font(.caption)
                    .foregroundColor(ConsoleTheme.inkSecondary)
            }
            Spacer(minLength: 8)
            StatusPill(state: currentBadgeState)
        }
    }

    private var currentBadgeState: StatusPill.State {
        if isLive { return .live }
        if host.busy { return .busy(host.running ? "启动中" : "准备中") }
        if host.isError { return .error }
        if !baseReady { return .setup }
        return .ready
    }

    // MARK: - Broadcast Stage (Primary Focal Zone)

    private var broadcastStage: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let url = activeURL, host.running {
                liveStage(url: url)
            } else if host.busy {
                busyStage
            } else if !baseReady {
                setupStage
            } else {
                readyStage
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(ConsoleTheme.stage)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(stageBorderColor, lineWidth: 1)
        )
    }

    private var stageBorderColor: Color {
        if isLive { return ConsoleTheme.accent.opacity(0.40) }
        if host.isError && !host.busy { return ConsoleTheme.danger.opacity(0.45) }
        return ConsoleTheme.hairline
    }

    private var setupStage: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.title3)
                    .foregroundColor(ConsoleTheme.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("安装字幕库以开始")
                        .font(.headline)
                        .foregroundColor(ConsoleTheme.inkPrimary)
                    Text("可先下载约 141 MB 的基础三库（电台 / 音乐 / NPC）直接开用，警用电台扩展包（1.87 GB）可随时追加。")
                        .font(.subheadline)
                        .foregroundColor(ConsoleTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Button {
                host.installBasePacks(local: false)
            } label: {
                Label(
                    host.defaultBaseInstalled ? "使用本机默认字幕库" : "快速安装：基础三库（141 MB）",
                    systemImage: host.defaultBaseInstalled ? "folder" : "bolt.fill"
                )
            }
            .buttonStyle(ConsolePrimaryButtonStyle(fillsWidth: true))
            .keyboardShortcut(.defaultAction)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    if !host.defaultFullInstalled { fullDownloadButton(fillsWidth: true) }
                    importZipButton(fillsWidth: true)
                    selectFolderButton(fillsWidth: true)
                }
                VStack(spacing: 8) {
                    if !host.defaultFullInstalled { fullDownloadButton(fillsWidth: true) }
                    importZipButton(fillsWidth: true)
                    selectFolderButton(fillsWidth: true)
                }
            }
        }
    }

    private func fullDownloadButton(fillsWidth: Bool) -> some View {
        Button {
            host.installFullPacks(local: false)
        } label: {
            Label("下载完整四库（2.01 GB）", systemImage: "arrow.down.circle")
        }
        .buttonStyle(ConsoleSecondaryButtonStyle(fillsWidth: fillsWidth))
    }

    private func importZipButton(fillsWidth: Bool) -> some View {
        Button {
            host.installBasePacks(local: true)
        } label: {
            Label("导入基础 ZIP…", systemImage: "doc.zipper")
        }
        .buttonStyle(ConsoleSecondaryButtonStyle(fillsWidth: fillsWidth))
    }

    private func selectFolderButton(fillsWidth: Bool) -> some View {
        Button {
            host.selectPacks()
        } label: {
            Label("使用已有文件夹…", systemImage: "folder")
        }
        .buttonStyle(ConsoleSecondaryButtonStyle(fillsWidth: fillsWidth))
    }

    private var readyStage: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.title3)
                    .foregroundColor(ConsoleTheme.live)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(sourceMissingTarget == nil ? "准备就绪，可以启动广播" : "选择音源以开始")
                        .font(.headline)
                        .foregroundColor(ConsoleTheme.inkPrimary)
                    if sourceMissingTarget != nil {
                        Text(selectedSource == .app ? "请先打开要收听的应用，再选择它。" : "请选择要回放的音频或视频。")
                            .font(.subheadline)
                            .foregroundColor(ConsoleTheme.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(configSummary)
                            .font(.subheadline)
                            .foregroundColor(ConsoleTheme.inkSecondary)
                            .lineLimit(2)
                    }
                }
            }

            Button {
                if sourceMissingTarget != nil {
                    chooseSourceTarget()
                } else {
                    host.start(
                        source: source,
                        micDevice: selectedMic,
                        fft: fft,
                        asr: asr,
                        translateEnabled: translateEnabled,
                        translateURL: translateURL,
                        translateModel: translateModel,
                        translateToken: translateToken
                    )
                }
            } label: {
                Label(sourceMissingTarget ?? "启动字幕服务", systemImage: sourceMissingTarget == nil ? "play.fill" : "folder")
            }
            .buttonStyle(ConsolePrimaryButtonStyle(fillsWidth: true))
            .keyboardShortcut(.defaultAction)
            .disabled(!baseReady)
        }
    }

    private var busyStage: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("处理中")
                VStack(alignment: .leading, spacing: 2) {
                    Text(host.running ? "正在启动识别服务…" : "正在准备资源…")
                        .font(.headline)
                        .foregroundColor(ConsoleTheme.inkPrimary)
                    Text(host.running ? configSummary : "请等待当前操作完成，或取消后重新选择。")
                        .font(.caption)
                        .foregroundColor(ConsoleTheme.inkSecondary)
                }
                Spacer(minLength: 8)
                if host.running {
                    Button {
                        host.stop()
                    } label: {
                        Label("停止服务", systemImage: "stop.fill")
                    }
                    .buttonStyle(ConsoleStopButtonStyle())
                } else {
                    Button {
                        host.stop()
                    } label: {
                        Text("取消操作")
                    }
                    .buttonStyle(ConsoleSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                }
            }

            if let progress = host.progress {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("下载进度")
                            .font(.caption)
                            .foregroundColor(ConsoleTheme.inkSecondary)
                        Spacer()
                        Text("\(Int((progress * 100).rounded()))%")
                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                            .foregroundColor(ConsoleTheme.accent)
                    }
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                        .tint(ConsoleTheme.accent)
                }
            }

            Text(host.status)
                .font(.system(.callout, design: .monospaced))
                .foregroundColor(ConsoleTheme.inkSecondary)
                .textSelection(.enabled)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(ConsoleTheme.well)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(ConsoleTheme.hairline, lineWidth: 1)
                )
        }
    }

    private func liveStage(url: URL) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(ConsoleTheme.live)
                            .frame(width: 8, height: 8)
                            .accessibilityHidden(true)
                        Text("字幕服务运行中")
                            .font(.headline)
                            .foregroundColor(ConsoleTheme.inkPrimary)
                    }
                    Text(configSummary)
                        .font(.caption)
                        .foregroundColor(ConsoleTheme.inkSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Button {
                    host.stop()
                } label: {
                    Label("停止服务", systemImage: "stop.fill")
                }
                .buttonStyle(ConsoleStopButtonStyle())
            }

            AudioLevelMeter(levelDb: host.levelDb)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 16) {
                    ConnectionCode(url: url)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text("用 iPhone 或 iPad 扫码")
                                .font(.headline)
                                .foregroundColor(ConsoleTheme.inkPrimary)
                            if host.secondaryLink != nil {
                                Button(useSecondaryLink ? "切回 IP 地址" : "改用 .local") {
                                    useSecondaryLink.toggle()
                                    copiedLink = false
                                }
                                .buttonStyle(ConsoleSecondaryButtonStyle(compact: true))
                            }
                        }
                        Text("连接同一 Wi-Fi，也可以在 Safari 输入网址。")
                            .font(.caption)
                            .foregroundColor(ConsoleTheme.inkSecondary)
                        Text(url.absoluteString)
                            .font(.system(.callout, design: .monospaced).weight(.medium))
                            .foregroundColor(ConsoleTheme.inkPrimary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel("局域网字幕地址 \(url.absoluteString)")
                    }
                    Spacer(minLength: 0)
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        copyLinkButton(url: url, fillsWidth: true)
                        openLinkButton(url: url, fillsWidth: true)
                    }
                    VStack(spacing: 8) {
                        copyLinkButton(url: url, fillsWidth: true)
                        openLinkButton(url: url, fillsWidth: true)
                    }
                }
                .padding(.top, 2)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(ConsoleTheme.well)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(ConsoleTheme.hairline, lineWidth: 1)
            )

            if !host.status.isEmpty
                && !host.status.hasPrefix("同一局域网打开 ")
                && !host.status.hasPrefix("备用局域网地址 ") {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.caption)
                        .foregroundColor(ConsoleTheme.inkTertiary)
                        .accessibilityHidden(true)
                    Text(host.status)
                        .font(.caption)
                        .foregroundColor(ConsoleTheme.inkSecondary)
                        .textSelection(.enabled)
                        .lineLimit(2)
                }
            }
        }
    }

    private func copyLinkButton(url: URL, fillsWidth: Bool) -> some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.absoluteString, forType: .string)
            copiedLink = true
            copyResetTask?.cancel()
            copyResetTask = Task {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if !Task.isCancelled {
                    copiedLink = false
                }
            }
        } label: {
            Label(copiedLink ? "已复制网址" : "复制网址",
                  systemImage: copiedLink ? "checkmark" : "doc.on.doc")
        }
        .buttonStyle(ConsolePrimaryButtonStyle(fillsWidth: fillsWidth))
        .keyboardShortcut("c", modifiers: [.command, .shift])
        .accessibilityLabel("复制字幕页网址")
    }

    private func openLinkButton(url: URL, fillsWidth: Bool) -> some View {
        Button {
            openURL(url)
        } label: {
            Label("打开字幕页", systemImage: "arrow.up.right.square")
        }
        .buttonStyle(ConsoleSecondaryButtonStyle(fillsWidth: fillsWidth))
        .accessibilityLabel("在浏览器中打开字幕页")
    }

    // MARK: - Real Error Banner

    private var errorBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundColor(ConsoleTheme.danger)
                .padding(.top, 1)
                .accessibilityHidden(true)
            Text(host.status)
                .font(.callout)
                .foregroundColor(ConsoleTheme.dangerText)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if !host.logs.isEmpty && !showLogs {
                Button("查看日志") {
                    showLogs = true
                }
                .buttonStyle(ConsoleSecondaryButtonStyle(compact: true))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(ConsoleTheme.danger.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(ConsoleTheme.danger.opacity(0.36), lineWidth: 1)
        )
    }

    // MARK: - Hairline-Separated Configuration Workspace

    private var configurationSections: some View {
        VStack(alignment: .leading, spacing: 20) {
            audioSourceSection
            hairlineDivider
            recognitionSection
            hairlineDivider
            packsSection
        }
        .opacity(host.busy ? 0.52 : 1.0)
        .disabled(host.busy)
        .animation(.easeOut(duration: 0.16), value: host.busy)
    }

    private var hairlineDivider: some View {
        Rectangle()
            .fill(ConsoleTheme.hairline)
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    private var audioSourceSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionHeader("声音来源")
                Spacer()
                if host.busy {
                    Label(host.running ? "运行中已锁定" : "资源准备中", systemImage: "lock.fill")
                        .font(.caption2)
                        .foregroundColor(ConsoleTheme.inkTertiary)
                }
            }

            SourceSegmentedControl(selection: $source)

            switch selectedSource {
            case .mic:
                HStack(spacing: 10) {
                    Image(systemName: "mic.fill")
                        .font(.callout)
                        .foregroundColor(ConsoleTheme.accent)
                        .frame(width: 20)
                        .accessibilityHidden(true)
                    Picker("麦克风设备", selection: $selectedMic) {
                        Text("系统默认麦克风").tag("default")
                        ForEach(host.microphones, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        host.refreshMicrophones()
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(ConsoleSecondaryButtonStyle(compact: true))
                    .help("重新扫描已连接的麦克风设备")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(ConsoleTheme.well)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(ConsoleTheme.hairline, lineWidth: 1)
                )

                HStack(spacing: 7) {
                    Image(systemName: "info.circle")
                        .font(.caption)
                        .foregroundColor(ConsoleTheme.inkTertiary)
                        .accessibilityHidden(true)
                    Text("将麦克风靠近电视音箱；启动后可在上方实时观察输入音量条。")
                        .font(.caption)
                        .foregroundColor(ConsoleTheme.inkSecondary)
                }

            case .app:
                HStack(spacing: 10) {
                    if let app = host.selectedApp {
                        AppIconView(url: app)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.deletingPathExtension().lastPathComponent)
                                .font(.callout.weight(.medium))
                                .foregroundColor(ConsoleTheme.inkPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text("应用音频采集（需屏幕与系统音频录制权限）")
                                .font(.caption)
                                .foregroundColor(ConsoleTheme.inkTertiary)
                                .lineLimit(1)
                        }
                    } else {
                        Image(systemName: "macwindow")
                            .font(.callout)
                            .foregroundColor(ConsoleTheme.warning)
                            .frame(width: 22)
                            .accessibilityHidden(true)
                        Text("尚未选择正在运行的应用（如 PS Remote Play）")
                            .font(.callout)
                            .foregroundColor(ConsoleTheme.inkSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer(minLength: 8)
                    Button(host.selectedApp == nil ? "选择应用…" : "更换…") {
                        chooseSourceTarget()
                    }
                    .buttonStyle(ConsoleSecondaryButtonStyle(compact: true))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(ConsoleTheme.well)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(ConsoleTheme.hairline, lineWidth: 1)
                )

            case .file:
                HStack(spacing: 10) {
                    Image(systemName: "waveform")
                        .font(.callout)
                        .foregroundColor(host.file == nil ? ConsoleTheme.warning : ConsoleTheme.accent)
                        .frame(width: 22)
                        .accessibilityHidden(true)
                    if let file = host.file {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(file.lastPathComponent)
                                .font(.callout.weight(.medium))
                                .foregroundColor(ConsoleTheme.inkPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(file.deletingLastPathComponent().path)
                                .font(.caption)
                                .foregroundColor(ConsoleTheme.inkTertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .help(file.path)
                    } else {
                        Text("尚未选择本地录音或视频文件")
                            .font(.callout)
                            .foregroundColor(ConsoleTheme.inkSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button(host.file == nil ? "选择文件…" : "更换…") {
                        chooseSourceTarget()
                    }
                    .buttonStyle(ConsoleSecondaryButtonStyle(compact: true))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(ConsoleTheme.well)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(ConsoleTheme.hairline, lineWidth: 1)
                )
            }
        }
    }

    private var recognitionSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("识别引擎")

            SettingToggleRow(
                title: "启用警台 FFT 加速",
                subtitle: policeReady ? "加快警用电台的波形匹配" : "安装警用电台扩展包后自动生效",
                isOn: $fft
            )

            Rectangle()
                .fill(ConsoleTheme.hairline.opacity(0.65))
                .frame(height: 1)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 10) {
                SettingToggleRow(
                    title: "同时生成本地人声听写（原文）",
                    subtitle: "未入库对白由本地常驻 Whisper 实时转写",
                    isOn: $asr
                )

                if asr {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: host.modelReady ? "checkmark.circle.fill" : "arrow.down.circle")
                                .font(.caption)
                                .foregroundColor(host.modelReady ? ConsoleTheme.live : ConsoleTheme.warning)
                                .accessibilityHidden(true)
                            if host.modelReady {
                                Text(host.model.lastPathComponent)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundColor(ConsoleTheme.inkSecondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .help(host.model.path)
                            } else {
                                Text("首次启动将自动下载默认模型（约 60 MB）")
                                    .font(.caption)
                                    .foregroundColor(ConsoleTheme.inkSecondary)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 8)
                            Button("选择模型…") {
                                host.selectModel()
                            }
                            .buttonStyle(ConsoleSecondaryButtonStyle(compact: true))
                        }

                        SettingToggleRow(
                            title: "为库外听写补充实时中文翻译（可选）",
                            subtitle: "兼容本地 Ollama / LM Studio 或任意 OpenAI 接口",
                            isOn: $translateEnabled
                        )

                        if translateEnabled {
                            VStack(alignment: .leading, spacing: 8) {
                                TextField("接口地址（如 http://localhost:11434/v1）", text: $translateURL)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(.caption, design: .monospaced))
                                HStack(spacing: 8) {
                                    TextField("模型名称（如 qwen2.5:3b）", text: $translateModel)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.system(.caption, design: .monospaced))
                                    SecureField("访问令牌（本地模型可留空）", text: $translateToken)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.system(.caption, design: .monospaced))
                                }
                            }
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(ConsoleTheme.well)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(ConsoleTheme.hairline, lineWidth: 1)
                            )
                        }
                    }
                    .padding(.leading, 12)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(ConsoleTheme.controlBorder)
                            .frame(width: 2)
                            .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    private var packsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                sectionHeader("字幕资源")
                HStack(spacing: 5) {
                    Circle()
                        .fill(baseReady ? ConsoleTheme.live : ConsoleTheme.warning)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text(policeReady ? "四库已就绪" : (baseReady ? "基础三库已就绪" : "首次使用需安装"))
                        .font(.caption.weight(.medium))
                        .foregroundColor(baseReady ? ConsoleTheme.live : ConsoleTheme.warning)
                }
                Spacer(minLength: 8)
                if baseReady && !policeReady {
                    Button("追加警台库（1.87 GB）") {
                        host.installPolicePack(local: false)
                    }
                    .buttonStyle(ConsoleSecondaryButtonStyle(compact: true))
                }
                Menu {
                    if !host.defaultBaseInstalled {
                        Button("下载基础三库（141 MB）") { host.installBasePacks(local: false) }
                        Button("下载完整四库（2.01 GB）") { host.installFullPacks(local: false) }
                        Button("导入基础 ZIP…") { host.installBasePacks(local: true) }
                        Button("同时导入四库 ZIP…") { host.installFullPacks(local: true) }
                    } else {
                        if !policeReady {
                            Button("下载警台扩展包（1.87 GB）") { host.installPolicePack(local: false) }
                            Button("导入警台 ZIP…") { host.installPolicePack(local: true) }
                        }
                        if host.hasCustomPacks {
                            Button("切回本机默认目录") { host.installBasePacks(local: false) }
                        }
                    }
                    Button {
                        host.selectPacks()
                    } label: {
                        Label("使用已有文件夹…", systemImage: "folder")
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text("管理资源")
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundColor(ConsoleTheme.inkPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5.5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(ConsoleTheme.controlFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(ConsoleTheme.controlBorder, lineWidth: 1)
                    )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("管理字幕四库资源")
            }

            Text(host.packs.path)
                .font(.system(.caption, design: .monospaced))
                .foregroundColor(ConsoleTheme.inkTertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(host.packs.path)
        }
    }

    // MARK: - Collapsible Real Log Drawer

    private var logDrawerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            hairlineDivider

            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        showLogs.toggle()
                    }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: showLogs ? "chevron.down" : "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(ConsoleTheme.inkTertiary)
                            .frame(width: 10)
                        Text("运行日志")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(ConsoleTheme.inkSecondary)
                        if !host.logs.isEmpty {
                            Text("\(host.logs.count)")
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(ConsoleTheme.inkTertiary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(
                                    Capsule().fill(ConsoleTheme.controlFill)
                                )
                        }
                        if !showLogs {
                            Text(host.status)
                                .font(.caption)
                                .foregroundColor(host.isError ? ConsoleTheme.dangerText : ConsoleTheme.inkTertiary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showLogs ? "收起运行日志" : "展开运行日志")

                if showLogs && !host.logs.isEmpty {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(host.formattedLogs(), forType: .string)
                        copiedLogs = true
                        logCopyResetTask?.cancel()
                        logCopyResetTask = Task {
                            try? await Task.sleep(nanoseconds: 1_800_000_000)
                            if !Task.isCancelled {
                                copiedLogs = false
                            }
                        }
                    } label: {
                        Label(copiedLogs ? "已复制" : "复制日志",
                              systemImage: copiedLogs ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(ConsoleSecondaryButtonStyle(compact: true))
                }
            }

            if showLogs {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(alignment: .leading, spacing: 5) {
                            if host.logs.isEmpty {
                                Text("当前会话尚无运行输出。")
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundColor(ConsoleTheme.inkTertiary)
                            } else {
                                ForEach(host.logs) { entry in
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Text(entry.timestamp)
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundColor(ConsoleTheme.inkTertiary)
                                        Text(entry.message)
                                            .font(.system(.caption, design: .monospaced))
                                            .foregroundColor(entry.isError ? ConsoleTheme.dangerText : ConsoleTheme.inkSecondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .id(entry.id)
                                }
                            }
                        }
                        .textSelection(.enabled)
                        .padding(11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(minHeight: 84, maxHeight: 150)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(ConsoleTheme.well)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(ConsoleTheme.hairline, lineWidth: 1)
                    )
                    .onAppear {
                        if let lastID = host.logs.last?.id {
                            proxy.scrollTo(lastID, anchor: .bottom)
                        }
                    }
                    .onChange(of: host.logs.last?.id) { lastID in
                        if let lastID {
                            proxy.scrollTo(lastID, anchor: .bottom)
                        }
                    }
                }
            }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundColor(ConsoleTheme.inkSecondary)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Reusable Subviews

private struct AudioLevelMeter: View {
    let levelDb: Double?

    private var normalized: Double {
        guard let db = levelDb, db.isFinite else { return 0 }
        return min(max((db + 70.0) / 70.0, 0.0), 1.0)
    }

    private var label: String {
        guard let db = levelDb, db.isFinite else { return "等待音频信号…" }
        if db < -62 { return "静音 / 未收到声音" }
        if db < -42 { return "音量偏小（建议靠近音箱）" }
        if db > -6 { return "音量偏大" }
        return "收音正常"
    }

    private var barColor: Color {
        guard let db = levelDb, db.isFinite else { return ConsoleTheme.inkTertiary }
        if db < -62 { return ConsoleTheme.inkTertiary }
        if db < -42 { return ConsoleTheme.warning }
        if db > -6 { return ConsoleTheme.danger }
        return ConsoleTheme.live
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                HStack(spacing: 5) {
                    Image(systemName: "waveform")
                        .font(.caption2)
                        .foregroundColor(barColor)
                        .accessibilityHidden(true)
                    Text(label)
                        .font(.caption)
                        .foregroundColor(ConsoleTheme.inkSecondary)
                }
                Spacer()
                if let db = levelDb, db.isFinite {
                    Text(String(format: "%.0f dB", db))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundColor(ConsoleTheme.inkTertiary)
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(ConsoleTheme.controlFill)
                    Capsule()
                        .fill(barColor)
                        .frame(width: max(4, geo.size.width * normalized))
                        .animation(.easeOut(duration: 0.14), value: normalized)
                }
            }
            .frame(height: 6)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(ConsoleTheme.well)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(ConsoleTheme.hairline, lineWidth: 1)
        )
    }
}

private struct StatusPill: View {
    enum State {
        case setup
        case ready
        case busy(String)
        case live
        case error
    }

    let state: State

    var body: some View {
        HStack(spacing: 6) {
            switch state {
            case .busy:
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.75)
                    .frame(width: 10, height: 10)
            default:
                Circle()
                    .fill(dotColor)
                    .frame(width: 6.5, height: 6.5)
            }
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundColor(textColor)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule().fill(backgroundColor)
        )
        .overlay(
            Capsule().strokeBorder(borderColor, lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("当前状态：\(label)")
    }

    private var label: String {
        switch state {
        case .setup: return "待安装"
        case .ready: return "已就绪"
        case .busy(let text): return text
        case .live: return "运行中"
        case .error: return "需处理"
        }
    }

    private var dotColor: Color {
        switch state {
        case .setup: return ConsoleTheme.warning
        case .ready, .live: return ConsoleTheme.live
        case .busy: return ConsoleTheme.accent
        case .error: return ConsoleTheme.danger
        }
    }

    private var textColor: Color {
        switch state {
        case .setup: return ConsoleTheme.warning
        case .ready: return ConsoleTheme.inkPrimary
        case .busy: return ConsoleTheme.inkPrimary
        case .live: return ConsoleTheme.live
        case .error: return ConsoleTheme.dangerText
        }
    }

    private var backgroundColor: Color {
        switch state {
        case .live: return ConsoleTheme.live.opacity(0.12)
        case .error: return ConsoleTheme.danger.opacity(0.12)
        case .setup: return ConsoleTheme.warning.opacity(0.10)
        case .ready, .busy: return ConsoleTheme.stage
        }
    }

    private var borderColor: Color {
        switch state {
        case .live: return ConsoleTheme.live.opacity(0.32)
        case .error: return ConsoleTheme.danger.opacity(0.35)
        case .setup: return ConsoleTheme.warning.opacity(0.28)
        case .ready, .busy: return ConsoleTheme.hairline
        }
    }
}

private struct SourceSegmentedControl: View {
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 4) {
            ForEach(AudioSourceOption.allCases) { option in
                SourceSegmentButton(
                    option: option,
                    isSelected: selection == option.rawValue
                ) {
                    selection = option.rawValue
                }
            }
        }
        .padding(4)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(ConsoleTheme.segmentTrack)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(ConsoleTheme.hairline, lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("声音来源")
    }
}

private struct SourceSegmentButton: View {
    let option: AudioSourceOption
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: option.symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(isSelected ? ConsoleTheme.accent : ConsoleTheme.inkTertiary)
                Text(option.label)
                    .font(.callout.weight(isSelected ? .semibold : .medium))
                    .foregroundColor(isSelected ? ConsoleTheme.inkPrimary : ConsoleTheme.inkSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? ConsoleTheme.segmentSelected : (isHovered ? ConsoleTheme.controlFill.opacity(0.55) : Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isSelected ? ConsoleTheme.controlBorder : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isSelected)
        .animation(.easeOut(duration: 0.10), value: isHovered)
        .accessibilityLabel(option.label)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

private struct SettingToggleRow: View {
    let title: String
    let subtitle: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.medium))
                    .foregroundColor(ConsoleTheme.inkPrimary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundColor(ConsoleTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityHint(subtitle)
        }
        .contentShape(Rectangle())
    }
}

private struct AppIconView: View {
    let url: URL

    var body: some View {
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        Image(nsImage: icon)
            .resizable()
            .interpolation(.high)
            .frame(width: 22, height: 22)
            .accessibilityHidden(true)
    }
}

private struct ConnectionCode: View {
    let url: URL
    @State private var image: CGImage?

    var body: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(.white)
            .frame(width: 116, height: 116)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 88, height: 88)
                }
            }
        .accessibilityHidden(true)
        .task(id: url) {
            let filter = CIFilter.qrCodeGenerator()
            filter.message = Data(url.absoluteString.utf8)
            if let code = filter.outputImage {
                image = CIContext().createCGImage(code, from: code.extent)
            }
        }
    }
}
