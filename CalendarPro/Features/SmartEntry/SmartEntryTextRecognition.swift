import CoreGraphics
import Foundation
import ImageIO
import Vision

protocol SmartEntryTextRecognizing: Sendable {
    func recognizeText(in imageData: Data) async throws -> String
}

enum SmartEntryImageValidator {
    static let maximumByteCount = 12 * 1024 * 1024
    static let maximumDimension = 8192
    static let maximumPixelCount = 30_000_000

    static func validate(_ data: Data) throws -> CGSize {
        guard !data.isEmpty else { throw SmartEntryImageError.unsupportedFormat }
        guard data.count <= maximumByteCount else {
            throw SmartEntryImageError.tooLarge
        }
        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
            let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
            width.intValue > 0,
            height.intValue > 0
        else {
            throw SmartEntryImageError.unsupportedFormat
        }
        let pixelWidth = width.intValue
        let pixelHeight = height.intValue
        guard
            pixelWidth <= maximumDimension,
            pixelHeight <= maximumDimension,
            pixelWidth * pixelHeight <= maximumPixelCount
        else {
            throw SmartEntryImageError.dimensionsTooLarge
        }
        return CGSize(width: pixelWidth, height: pixelHeight)
    }
}

struct VisionSmartEntryTextRecognizer: SmartEntryTextRecognizing {
    func recognizeText(in imageData: Data) async throws -> String {
        _ = try SmartEntryImageValidator.validate(imageData)
        try Task.checkCancellation()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["zh-Hans", "en-US"]

        let handler = VNImageRequestHandler(data: imageData, options: [:])
        try handler.perform([request])
        try Task.checkCancellation()

        let lines = Self.groupLines(from: request.results ?? [])
        guard !lines.isEmpty else { throw SmartEntryImageError.noTextRecognized }
        return lines.joined(separator: "\n")
    }

    private static func groupLines(from observations: [VNRecognizedTextObservation]) -> [String] {
        let sorted = observations.sorted { $0.boundingBox.midY > $1.boundingBox.midY }

        var rows: [[VNRecognizedTextObservation]] = []
        for observation in sorted {
            if let lastRow = rows.last,
               let anchor = lastRow.first,
               abs(anchor.boundingBox.midY - observation.boundingBox.midY)
                    <= min(anchor.boundingBox.height, observation.boundingBox.height) * 0.55 {
                rows[rows.count - 1].append(observation)
            } else {
                rows.append([observation])
            }
        }

        return rows.compactMap { row in
            let text = row
                .sorted { $0.boundingBox.minX < $1.boundingBox.minX }
                .compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
    }
}
