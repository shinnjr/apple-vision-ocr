// Zero-Dependency Apple Vision OCR CLI (`vision-ocr`).
//
// Compiles cleanly with:
//   swiftc -O Sources/vision_ocr.swift -o ~/.local/bin/vision-ocr
//
// Usage:
//   vision-ocr <pdf-or-image-path> [maxPages=8] [dpi=150] [level=accurate|fast] [--json]
//
// Renders up to `maxPages` PDF pages via PDFKit + CoreGraphics and recognizes text natively via
// Apple Vision (`VNRecognizeTextRequest`, default `.accurate`, optional `.fast`), printing UTF-8
// text (or structured JSON) to stdout with zero Python dependencies or local GPU contention.

import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Vision

private let cliVersion = "1.0.0"

private func printStderr(_ message: String) {
    if let data = (message + "\n").data(using: .utf8) {
        FileHandle.standardError.write(data)
    }
}

private func printUsage() {
    let usage = """
    vision-ocr \(cliVersion) - Zero-dependency macOS Apple Vision OCR CLI

    Usage:
      vision-ocr <pdf-or-image-path> [maxPages=8] [dpi=150] [level=accurate|fast] [options]

    Options:
      --max-pages <N>         Maximum PDF pages to OCR (default: 8)
      --dpi <N>               PDF rasterization DPI clamped to 72..300 (default: 150)
      --level <accurate|fast> Recognition accuracy level (default: VISION_OCR_LEVEL or accurate)
      --langs <codes>         Comma-separated BCP-47 languages (default: VISION_OCR_LANGS or en-US)
      --json                  Emit structured JSON instead of plain text
      -h, --help              Show this help text
      -V, --version           Print version and exit
    """
    print(usage)
}

private func renderPDFPage(_ page: PDFPage, dpi: CGFloat, maxDimension: CGFloat = 2400.0) -> CGImage? {
    let rawBounds = page.bounds(for: .mediaBox)
    guard rawBounds.width > 1.0, rawBounds.height > 1.0 else {
        return nil
    }

    let rotation = ((page.rotation % 360) + 360) % 360
    let pageSize = (rotation == 90 || rotation == 270)
        ? CGSize(width: rawBounds.height, height: rawBounds.width)
        : CGSize(width: rawBounds.width, height: rawBounds.height)

    var scale = max(dpi, 72.0) / 72.0
    let maxSide = max(pageSize.width * scale, pageSize.height * scale)
    if maxSide > maxDimension {
        scale = maxDimension / max(pageSize.width, pageSize.height)
    }

    let width = max(1, Int((pageSize.width * scale).rounded()))
    let height = max(1, Int((pageSize.height * scale).rounded()))

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    guard let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        return nil
    }

    ctx.setFillColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

    ctx.saveGState()
    ctx.scaleBy(x: scale, y: scale)
    ctx.concatenate(page.transform(for: .mediaBox))
    page.draw(with: .mediaBox, to: ctx)
    ctx.restoreGState()

    return ctx.makeImage()
}

private func recognizeText(
    in cgImage: CGImage,
    level: VNRequestTextRecognitionLevel,
    languages: [String]
) throws -> String {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = level
    request.usesLanguageCorrection = true
    if !languages.isEmpty {
        request.recognitionLanguages = languages
    }

    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
    try handler.perform([request])

    guard let observations = request.results, !observations.isEmpty else {
        return ""
    }
    var lines: [String] = []
    lines.reserveCapacity(observations.count)
    for obs in observations {
        if let candidate = obs.topCandidates(1).first {
            let trimmed = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                lines.append(trimmed)
            }
        }
    }
    return lines.joined(separator: "\n")
}

private func loadImage(at url: URL) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
        return nil
    }
    return CGImageSourceCreateImageAtIndex(source, 0, nil)
}

private func mainCLI() -> Int32 {
    let rawArgs = Array(CommandLine.arguments.dropFirst())
    if rawArgs.isEmpty {
        printStderr("Usage: vision-ocr <pdf-or-image-path> [maxPages=8] [dpi=150] [level=accurate|fast] [--json]")
        return 2
    }

    var jsonOutput = false
    var maxPages = 8
    var dpiValue = 150
    var levelArg = (ProcessInfo.processInfo.environment["VISION_OCR_LEVEL"] ?? "accurate")
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased()
    var langsRaw = ProcessInfo.processInfo.environment["VISION_OCR_LANGS"] ?? "en-US"
    var positional: [String] = []

    var i = 0
    while i < rawArgs.count {
        let arg = rawArgs[i]
        switch arg {
        case "-h", "--help":
            printUsage()
            return 0
        case "-V", "--version":
            print(cliVersion)
            return 0
        case "--json":
            jsonOutput = true
        case "--max-pages":
            i += 1
            if i < rawArgs.count, let v = Int(rawArgs[i]) { maxPages = max(1, v) }
        case "--dpi":
            i += 1
            if i < rawArgs.count, let v = Int(rawArgs[i]) { dpiValue = v }
        case "--level":
            i += 1
            if i < rawArgs.count { levelArg = rawArgs[i].lowercased() }
        case "--langs":
            i += 1
            if i < rawArgs.count { langsRaw = rawArgs[i] }
        default:
            positional.append(arg)
        }
        i += 1
    }

    guard let filePath = positional.first, !filePath.isEmpty else {
        printStderr("Error: missing input path")
        return 2
    }

    if positional.count >= 2, let v = Int(positional[1]) {
        maxPages = max(1, v)
    }
    if positional.count >= 3, let v = Int(positional[2]) {
        dpiValue = v
    }
    if positional.count >= 4 {
        levelArg = positional[3].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    let dpi = CGFloat(max(72, min(300, dpiValue)))
    let level: VNRequestTextRecognitionLevel = (levelArg == "fast") ? .fast : .accurate
    let languages = langsRaw
        .split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }

    let fileURL = URL(fileURLWithPath: filePath)
    guard FileManager.default.fileExists(atPath: filePath) else {
        printStderr("Error: file not found: \(filePath)")
        return 1
    }

    var pageOutputs: [String] = []
    var totalPdfPages = 1

    if let pdfDoc = PDFDocument(url: fileURL) {
        totalPdfPages = pdfDoc.pageCount
        let total = min(pdfDoc.pageCount, maxPages)
        for pageIndex in 0..<total {
            autoreleasepool {
                guard let page = pdfDoc.page(at: pageIndex),
                      let cgImage = renderPDFPage(page, dpi: dpi)
                else {
                    return
                }
                do {
                    let text = try recognizeText(in: cgImage, level: level, languages: languages)
                    if !text.isEmpty {
                        pageOutputs.append(text)
                    }
                } catch {
                    printStderr("Error: page \(pageIndex + 1) OCR failed: \(error.localizedDescription)")
                }
            }
        }
    } else if let cgImage = loadImage(at: fileURL) {
        do {
            let text = try recognizeText(in: cgImage, level: level, languages: languages)
            if !text.isEmpty {
                pageOutputs.append(text)
            }
        } catch {
            printStderr("Error: Vision OCR failed: \(error.localizedDescription)")
            return 1
        }
    } else {
        printStderr("Error: unreadable PDF or image: \(filePath)")
        return 1
    }

    let joinedText = pageOutputs.joined(separator: "\n\n")
    if jsonOutput {
        let payload: [String: Any] = [
            "path": filePath,
            "level": (level == .fast) ? "fast" : "accurate",
            "dpi": Int(dpi),
            "pages_total": totalPdfPages,
            "pages_processed": pageOutputs.count,
            "page_texts": pageOutputs,
            "text": joinedText,
        ]
        if let jsonData = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
           let jsonStr = String(data: jsonData, encoding: .utf8)
        {
            print(jsonStr)
        }
        return 0
    }

    if let data = joinedText.data(using: .utf8) {
        FileHandle.standardOutput.write(data)
    }
    return 0
}

exit(mainCLI())
