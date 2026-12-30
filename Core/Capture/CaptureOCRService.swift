import AppKit
import Foundation
import os.log
import Vision

private let captureOCRLogger = Logger(subsystem: "com.saneclip.app", category: "Capture")

actor CaptureOCRService {
    struct RecognizedLine: Sendable {
        let text: String
        let bounds: CGRect
    }

    /// Same text pass Capture Screenshot uses. Free history keeps the picture either way.
    func screenshotText(in image: NSImage, isPro: Bool) async -> String? {
        let decision = await MainActor.run { () -> (Bool, CaptureOCRLanguage) in
            (SettingsModel.shared.autoOCRCapturedScreenshots, SettingsModel.shared.captureOCRLanguage)
        }
        guard isPro, decision.0 else { return nil }
        do {
            let text = try await recognizeText(in: image, language: decision.1)
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        } catch {
            captureOCRLogger.warning("Screenshot OCR failed: \(error.localizedDescription)")
            return nil
        }
    }

    func recognizeText(in image: NSImage, language: CaptureOCRLanguage = .automatic) async throws -> String {
        guard let cgImage = image.cgImage(
            forProposedRect: nil,
            context: nil,
            hints: nil
        ) else {
            throw ScreenCaptureError.invalidImage
        }

        return try await recognizeText(in: cgImage, language: language)
    }

    func recognizeText(in cgImage: CGImage, language: CaptureOCRLanguage = .automatic, quickPreview: Bool = false) async throws -> String {
        let request = VNRecognizeTextRequest()
        if quickPreview {
            request.recognitionLevel = .fast
        } else {
            request.recognitionLevel = .accurate
        }
        request.usesLanguageCorrection = !quickPreview
        if #available(macOS 13.0, *) {
            request.revision = VNRecognizeTextRequestRevision3
        }

        if let languageCode = language.recognitionLanguageCode {
            request.recognitionLanguages = [languageCode]
            if #available(macOS 13.0, *) {
                request.automaticallyDetectsLanguage = false
            }
        } else if #available(macOS 13.0, *) {
            request.automaticallyDetectsLanguage = true
        } else {
            request.recognitionLanguages = ["en-US"]
        }

        let handler = VNImageRequestHandler(cgImage: cgImage)
        try handler.perform([request])

        let lines = (request.results ?? [])
            .compactMap { observation -> RecognizedLine? in
                guard let candidate = observation.topCandidates(1).first else { return nil }
                let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return nil }
                return RecognizedLine(text: text, bounds: observation.boundingBox)
            }
            .sorted { lhs, rhs in
                let yDelta = abs(lhs.bounds.maxY - rhs.bounds.maxY)
                if yDelta > 0.03 {
                    return lhs.bounds.maxY > rhs.bounds.maxY
                }
                return lhs.bounds.minX < rhs.bounds.minX
            }

        return lines.map(\.text).joined(separator: "\n")
    }
}
