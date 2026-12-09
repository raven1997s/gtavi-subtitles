import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class Host: ObservableObject {
    @Published var running = false
    @Published var busy = false
    @Published var status = "准备就绪"
    @Published var link: URL?
    @Published var revision = 0
    @Published var file: URL?
    @Published var selectedApp: URL?

    let resources = Bundle.main.resourceURL!
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("GameSub LAN")
    let defaultModel = "ggml-base-q5_1.bin"
    private var child: Process?

    var packs: URL {
        if let path = UserDefaults.standard.string(forKey: "packs") { return URL(fileURLWithPath: path) }
        return support.appendingPathComponent("packs")
    }
    var model: URL {
        if let path = UserDefaults.standard.string(forKey: "model") { return URL(fileURLWithPath: path) }
        return support.appendingPathComponent(defaultModel)
    }
    func ready(_ root: URL) -> Bool {
        ["radio", "music", "npc", "police"].allSatisfy {
            FileManager.default.isReadableFile(atPath: root.appendingPathComponent("\($0)/subtitles.sqlite").path)
        }
    }

    private func run(_ args: [String], service: Bool = false, onSuccess: (() -> Void)? = nil) {
        guard child == nil else { return }
        let process = Process()
        process.executableURL = resources.appendingPathComponent("python/bin/python3")
        process.arguments = ["-E", "-B", "-u"] + args
        process.environment = ["PATH": resources.appendingPathComponent("bin").path + ":/usr/bin:/bin:/usr/sbin:/sbin",
                               "HOME": NSHomeDirectory(), "LANG": "en_US.UTF-8", "TMPDIR": NSTemporaryDirectory()]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            status = error.localizedDescription
            return
        }
        child = process
        busy = true
        running = service
        status = service ? "正在启动识别服务…" : "正在准备资源…"
        Task {
            var last = ""
            do {
                for try await line in output.fileHandleForReading.bytes.lines {
                    last = line
                    if service, line.hasPrefix("同一局域网打开 "), let address = line.split(separator: " ").last {
                        link = URL(string: String(address))
                    }
                    status = line
                }
            } catch {
                status = error.localizedDescription
            }
            process.waitUntilExit()
            child = nil
            busy = false
            running = false
            link = nil
            if process.terminationStatus == 0 {
                status = service ? "服务已停止" : "安装完成"
                onSuccess?()
            } else if process.terminationStatus == 143 || process.terminationReason == .uncaughtSignal {
                status = "已停止"
            } else {
                status = last.isEmpty ? "操作失败（\(process.terminationStatus)）" : last
            }
            revision += 1
        }
    }
    func stop() {
        if let child, child.isRunning { child.terminate() }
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
        guard let path = choose("选择包含 radio、music、npc、police 的文件夹", folder: true).first else { return }
        guard ready(path) else { status = "目录缺少四库文件"; return }
        UserDefaults.standard.set(path.path, forKey: "packs")
        status = "已选择四库"
        revision += 1
    }
    func installPacks(local: Bool) {
        let dest = support.appendingPathComponent("packs")
        if ready(dest) {
            UserDefaults.standard.removeObject(forKey: "packs")
            revision += 1
            status = "已使用本机资源"
            return
        }
        var args = [resources.appendingPathComponent("setup.py").path, "packs", dest.path]
        if local {
            let files = choose("同时选中 base_packs.zip 和 police_pack.zip", types: [.zip], multiple: true)
            if files.isEmpty { return }
            guard let base = files.first(where: { $0.lastPathComponent == "base_packs.zip" }),
                  let police = files.first(where: { $0.lastPathComponent == "police_pack.zip" }) else {
                status = "请同时选中两份原版 ZIP"; return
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
        revision += 1
    }
    func start(source: String, fft: Bool, asr: Bool) {
        guard ready(packs) else { status = "请先安装或选择四库"; return }
        var args = [resources.appendingPathComponent("server.py").path, "--packs", packs.path]
        if fft { args += ["--police-fft"] }
        if source == "app" {
            guard let app = selectedApp, let id = Bundle(url: app)?.bundleIdentifier else {
                status = "请选择正在运行的应用"; return
            }
            args += ["--app-audio", id]
        } else if source == "file" {
            guard let file else { status = "请选择录音或视频"; return }
            args += ["--file", file.path]
        }
        if asr {
            guard FileManager.default.isReadableFile(atPath: model.path) else {
                downloadModel { self.start(source: source, fft: fft, asr: true) }; return
            }
            args += ["--asr-model", model.path, "--whisper-cli", resources.appendingPathComponent("bin/whisper-cli").path]
        }
        run(args, service: true)
    }
}

@main
struct SubtitleConsole: App {
    @StateObject private var host = Host()
    @State private var source = "mic"
    @AppStorage("useFFT") private var fft = true
    @AppStorage("useASR") private var asr = true
    var body: some Scene {
        Window("游戏字幕 · Mac 主机", id: "host") {
            VStack(alignment: .leading, spacing: 15) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("局域网字幕主机").font(.title.bold())
                    Text("Mac 识别游戏声音，iPhone 或 iPad 在同一网络看字幕。").foregroundStyle(.secondary)
                }
                Divider()
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text("字幕资源").font(.headline)
                        Text(host.ready(host.packs) ? "四库已就绪" : "首次使用需安装").foregroundStyle(.secondary)
                    }
                    HStack {
                        Button("下载四库（2.01 GiB）") { host.installPacks(local: false) }
                        Button("导入 ZIP…") { host.installPacks(local: true) }
                        Button("使用已有文件夹…") { host.selectPacks() }
                    }
                    Text(host.packs.path).lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.secondary)
                }.disabled(host.busy)
                Divider()
                VStack(alignment: .leading, spacing: 9) {
                    Picker("声音来源", selection: $source) {
                        Text("Mac 麦克风").tag("mic")
                        Text("应用声音").tag("app")
                        Text("录音文件").tag("file")
                    }.pickerStyle(.segmented)
                    if source == "app" {
                        Button(host.selectedApp?.lastPathComponent ?? "选择正在运行的应用…") {
                            if let chosen = host.choose("选择正在播放声音的应用，如 PS Remote Play", types: [.application]).first {
                                host.selectedApp = chosen
                            }
                        }
                    } else if source == "file" {
                        Button(host.file?.lastPathComponent ?? "选择录音或视频…") {
                            if let chosen = host.choose("选择本地音视频").first { host.file = chosen }
                        }
                    }
                    Toggle("启用警台 FFT 加速", isOn: $fft)
                    Toggle("同时生成本地人声听写（原文）", isOn: $asr)
                    if asr {
                        HStack {
                            Text(FileManager.default.isReadableFile(atPath: host.model.path)
                                 ? host.model.lastPathComponent : "首次启动将下载约 60 MB 模型")
                                .font(.caption).foregroundStyle(.secondary)
                            Button("选择模型…") { host.selectModel() }.controlSize(.small)
                        }
                    }
                }.disabled(host.busy)
                Divider()
                HStack {
                    if host.busy {
                        Button(host.running ? "停止服务" : "取消操作") { host.stop() }
                    } else {
                        Button("启动字幕服务") { host.start(source: source, fft: fft, asr: asr) }
                            .keyboardShortcut(.defaultAction)
                            .disabled(!host.ready(host.packs))
                    }
                    if let url = host.link {
                        Link("打开字幕页", destination: url)
                        Button("复制网址") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(url.absoluteString, forType: .string)
                        }
                    }
                }
                Text(host.link?.absoluteString ?? host.status).textSelection(.enabled)
                    .font(.callout).foregroundStyle(.secondary).lineLimit(3)
                if host.link != nil { Text(host.status).font(.caption).lineLimit(2) }
            }
            .padding(24).frame(width: 530, alignment: .leading)
            .onDisappear { host.stop() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in host.stop() }
        }.windowResizability(.contentSize)
    }
}
