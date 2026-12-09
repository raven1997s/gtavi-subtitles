import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit

private func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

@available(macOS 13.0, *)
private final class AppAudio: NSObject, SCStreamOutput, SCStreamDelegate {
    private let outputFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48_000,
                                             channels: 2, interleaved: true)!
    private var converter: AVAudioConverter?
    private var output: AVAudioPCMBuffer?
    private var stream: SCStream?

    func start(bundleID: String) async throws {
        let available = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let apps = available.applications.filter { $0.bundleIdentifier == bundleID }
        guard !apps.isEmpty else { fail("未找到正在运行的应用 \(bundleID)。请先打开应用再开始收音。") }
        guard let display = available.displays.first else { fail("Mac 没有可用显示器，无法使用 ScreenCaptureKit。") }

        let filter = SCContentFilter(display: display, including: apps, exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        config.excludesCurrentProcessAudio = true
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        // Register only an audio output. ScreenCaptureKit never delivers a video frame to this process.
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: DispatchQueue(label: "gamesub.app-audio"))
        self.stream = stream
        try await stream.startCapture()
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        fail("Mac 应用收音已停止：\(error.localizedDescription)")
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, buffer.isValid, buffer.dataReadiness == .ready, buffer.numSamples > 0 else { return }
        guard var description = buffer.formatDescription?.audioStreamBasicDescription,
              description.mFormatID == kAudioFormatLinearPCM,
              let format = AVAudioFormat(streamDescription: &description) else { fail("应用音频缺少 PCM 格式描述。") }
        guard format.sampleRate == outputFormat.sampleRate, format.channelCount == outputFormat.channelCount else {
            fail("ScreenCaptureKit 返回了非 48 kHz 双声道音频。")
        }
        if converter?.inputFormat != format {
            converter = AVAudioConverter(from: format, to: outputFormat)
        }
        guard let converter else { fail("无法将应用音频转换为 PCM16。") }
        do {
            try buffer.withAudioBufferList { buffers, _ in
                guard let input = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: buffers.unsafePointer) else {
                    fail("应用音频缓冲区无效。")
                }
                let count = AVAudioFrameCount(buffer.numSamples)
                guard input.frameCapacity >= count else { fail("应用音频帧不完整。") }
                input.frameLength = count
                if (output?.frameCapacity ?? 0) < count {
                    output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: count)
                }
                guard let output else { fail("无法分配 PCM16 缓冲区。") }
                try converter.convert(to: output, from: input)
                let pcm = output.audioBufferList.pointee.mBuffers
                guard output.frameLength == count, let bytes = pcm.mData else { fail("音频转换输出不完整。") }
                // write(contentsOf:) consumes the bytes synchronously on the serial sample queue.
                try FileHandle.standardOutput.write(contentsOf: Data(bytesNoCopy: bytes,
                    count: Int(pcm.mDataByteSize), deallocator: .none))
            }
        } catch {
            fail("写入应用音频失败：\(error.localizedDescription)")
        }
    }
}

@main
private enum Main {
    static func main() {
        let args = CommandLine.arguments
        guard args.count == 2 else { fail("用法：AppAudio <应用 bundle ID> 或 AppAudio --check-access") }
        guard #available(macOS 13.0, *) else { fail("应用音频采集需要 macOS 13 或更新版本。") }
        if args[1] == "--check-access" {
            if CGPreflightScreenCaptureAccess() { exit(0) }
            fail("尚未授权录制系统音频，请在系统设置的隐私与安全性中允许屏幕与系统音频录制。")
        }
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            fail("需要屏幕与系统音频录制权限。请在系统设置中授权，重新打开终端并重试。")
        }
        let capture = AppAudio()
        Task {
            do { try await capture.start(bundleID: args[1]) }
            catch { fail("无法启动应用音频采集：\(error.localizedDescription)") }
        }
        withExtendedLifetime(capture) { dispatchMain() }
    }
}
