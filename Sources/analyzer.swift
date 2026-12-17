// Speech recognition through Apple's SpeechAnalyzer (macOS 26+). Unlike SFSpeechRecognizer
// it works with Siri and Dictation turned off. Adapted from Roamies
// (github.com/KenKaiii/Roamies, showcase/tauri/src-tauri/voice/main.swift, AGPL-3.0).
import AVFoundation
import Speech

@available(macOS 26, *)
final class AnalyzerSession {
    private static var prepared: Task<(Locale, AVAudioFormat?), Error>?
    static func prepare() -> Task<(Locale, AVAudioFormat?), Error> {
        if let p = prepared { return p }
        let t = Task { () throws -> (Locale, AVAudioFormat?) in
            let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US"))
                ?? Locale(identifier: "en-US")
            let probe = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
            if let req = try await AssetInventory.assetInstallationRequest(supporting: [probe]) {
                log("downloading speech model for \(locale.identifier)")
                try await req.downloadAndInstall()
            }
            let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [probe])
            log("speech analyzer ready: \(locale.identifier) \(format.map { "\($0.sampleRate)Hz" } ?? "native")")
            return (locale, format)
        }
        prepared = t
        return t
    }

    private let raw: AsyncStream<AVAudioPCMBuffer>.Continuation
    private var work: Task<Void, Never>?
    private var finalized = "", volatile = ""

    init(hints: [String], onText: @escaping (String) -> Void, onError: @escaping (Error) -> Void) {
        let (stream, cont) = AsyncStream<AVAudioPCMBuffer>.makeStream()
        raw = cont
        work = Task { [weak self] in
            var analyzer: SpeechAnalyzer?, reader: Task<Void, Error>?
            do {
                let (locale, format) = try await Self.prepare().value
                let tr = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
                let a = SpeechAnalyzer(modules: [tr])
                analyzer = a
                let context = AnalysisContext()
                context.contextualStrings[.general] = hints
                try? await a.setContext(context)
                var converter: AVAudioConverter?
                let inputs = AsyncStream<AnalyzerInput> { out in
                    Task {
                        for await buf in stream {
                            if let format, buf.format != format {
                                if converter == nil || converter?.inputFormat != buf.format {
                                    converter = AVAudioConverter(from: buf.format, to: format)
                                }
                                if let c = converter, let conv = Self.convert(buf, with: c, to: format) {
                                    out.yield(AnalyzerInput(buffer: conv))
                                }
                            } else {
                                out.yield(AnalyzerInput(buffer: buf))
                            }
                        }
                        out.finish()
                    }
                }
                try await a.start(inputSequence: inputs)
                reader = Task {
                    for try await r in tr.results {
                        let text = String(r.text.characters)
                        guard let self else { return }
                        if r.isFinal { self.finalized = Self.join(self.finalized, text); self.volatile = "" }
                        else { self.volatile = text }
                        let shown = Self.join(self.finalized, self.volatile).trimmingCharacters(in: .whitespaces)
                        DispatchQueue.main.async { onText(shown) }
                    }
                }
                try await reader?.value
            } catch is CancellationError {
                reader?.cancel(); await analyzer?.cancelAndFinishNow()
            } catch {
                reader?.cancel(); await analyzer?.cancelAndFinishNow()
                DispatchQueue.main.async { onError(error) }
            }
        }
    }

    private static func join(_ a: String, _ b: String) -> String {
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return a.hasSuffix(" ") || b.hasPrefix(" ") ? a + b : a + " " + b
    }

    private static func convert(_ buf: AVAudioPCMBuffer, with c: AVAudioConverter, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let cap = AVAudioFrameCount(Double(buf.frameLength) * format.sampleRate / buf.format.sampleRate) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: cap) else { return nil }
        var fed = false
        var err: NSError?
        c.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true; status.pointee = .haveData; return buf
        }
        return err == nil && out.frameLength > 0 ? out : nil
    }

    func append(_ buffer: AVAudioPCMBuffer) { raw.yield(buffer) }
    func cancel() { raw.finish(); work?.cancel() }
}
