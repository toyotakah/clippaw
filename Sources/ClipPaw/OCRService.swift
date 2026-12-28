import Foundation
import Vision
import ImageIO

/// On-device text recognition (the user's preferred languages + Japanese +
/// English). Call from a background queue.
enum OCRService {
    static func recognize(_ image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = languages(for: request)
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            NSLog("ClipPaw: OCR failed: \(error)")
            return ""
        }
        let observations = (request.results ?? []).compactMap { $0 as? VNRecognizedTextObservation }
        let lines = observations.compactMap { $0.topCandidates(1).first?.string }
        return lines.joined(separator: "\n")
    }

    /// Preferred-language list, limited to what this OS's recognizer supports
    /// (an unsupported language would make the request fail).
    private static func languages(for request: VNRecognizeTextRequest) -> [String] {
        let wanted = OCRLanguages.recognitionLanguages(preferred: Locale.preferredLanguages)
        guard let supported = try? request.supportedRecognitionLanguages() else { return wanted }
        let usable = wanted.filter { supported.contains($0) }
        return usable.isEmpty ? OCRLanguages.fallback : usable
    }

    static func recognize(fileURL: URL) -> String {
        guard let src = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return "" }
        return recognize(cg)
    }

    static func cgImage(from data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// Runs `/usr/sbin/screencapture -i` (interactive selection) and OCRs the result.
    /// `completion(nil)` means the user cancelled or capture failed. Called on main.
    static func captureAndRecognize(completion: @escaping @MainActor (String?) -> Void) {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("clippaw-ocr-\(UUID().uuidString).png")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-i", "-x", tmp.path]
        process.terminationHandler = { _ in
            DispatchQueue.global(qos: .userInitiated).async {
                defer { try? FileManager.default.removeItem(at: tmp) }
                guard FileManager.default.fileExists(atPath: tmp.path) else {
                    onMain { completion(nil) }
                    return
                }
                let text = recognize(fileURL: tmp)
                onMain { completion(text) }
            }
        }
        do {
            try process.run()
        } catch {
            NSLog("ClipPaw: screencapture failed: \(error)")
            onMain { completion(nil) }
        }
    }
}
