#!/usr/bin/swift
import Foundation

// FoundationModels is present starting with the macOS 26 SDK, which added SpeechAnalyzer.
#if compiler(>=6.2) && canImport(Speech) && canImport(FoundationModels)
import AVFAudio
import CoreMedia
import Speech
#endif

private struct TranscriptionError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private struct Segment: Encodable {
    let start: Double
    let end: Double
    let text: String
}

private func transcribe(_ path: String, language: String) async throws {
    #if compiler(>=6.2) && canImport(Speech) && canImport(FoundationModels)
    guard #available(macOS 26, *) else {
        throw TranscriptionError("本地语音转写需要 macOS 26 或更新版本。")
    }
    guard SpeechTranscriber.isAvailable else {
        throw TranscriptionError("这台 Mac 不支持本地语音转写。")
    }
    let file: AVAudioFile
    do { file = try AVAudioFile(forReading: URL(fileURLWithPath: path)) }
    catch { throw TranscriptionError("无法打开录音，请确认文件可以读取，并且格式受支持。") }
    guard file.length > 0 else { throw TranscriptionError("录音中没有可识别的语音。") }

    let requested = Locale.Language(identifier: language).maximalIdentifier
    guard let locale = await SpeechTranscriber.installedLocales.first(where: {
        $0.language.maximalIdentifier == requested
    }) else { throw TranscriptionError("这台 Mac 没有安装 \(language) 的本地语音识别模型。") }

    let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
    let analyzer = SpeechAnalyzer(modules: [transcriber])
    let encoder = JSONEncoder()
    var heardSpeech = false
    do {
        try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
        for try await result in transcriber.results where result.isFinal {
            let text = String(result.text.characters)
            guard text.rangeOfCharacter(from: .alphanumerics) != nil else { continue }
            let segment = Segment(start: result.range.start.seconds, end: result.range.end.seconds, text: text)
            var line = try encoder.encode(segment)
            line.append(0x0a)
            try FileHandle.standardOutput.write(contentsOf: line)
            heardSpeech = true
        }
    } catch {
        await analyzer.cancelAndFinishNow()
        throw TranscriptionError("这段录音未能完整转写。")
    }
    guard heardSpeech else { throw TranscriptionError("录音中没有可识别的语音。") }
    #else
    throw TranscriptionError("本地语音转写需要 macOS 26 或更新版本及其语音识别工具。")
    #endif
}

do {
    let args = CommandLine.arguments
    guard (2...3).contains(args.count) else {
        throw TranscriptionError("请提供录音文件路径，可在路径后指定语言，例如 zh-CN。")
    }
    try await transcribe(args[1], language: args.count == 3 ? args[2] : "zh-CN")
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
