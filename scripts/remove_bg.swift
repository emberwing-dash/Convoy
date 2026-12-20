import Foundation
import Vision
import CoreImage
import AppKit

func removeBackground(inputURL: URL, outputURL: URL, context: CIContext) -> Bool {
    guard let ciInput = CIImage(contentsOf: inputURL) else {
        return false
    }

    let request = VNGenerateForegroundInstanceMaskRequest()
    let handler = VNImageRequestHandler(ciImage: ciInput, options: [:])
    do {
        try handler.perform([request])
    } catch {
        return false
    }

    guard let result = request.results?.first else {
        return false
    }

    do {
        let maskPixelBuffer = try result.generateScaledMaskForImage(
            forInstances: result.allInstances,
            from: handler
        )
        let maskImage = CIImage(cvPixelBuffer: maskPixelBuffer)

        guard let blend = CIFilter(name: "CIBlendWithMask") else { return false }
        let clearBG = CIImage(color: CIColor.clear).cropped(to: ciInput.extent)
        blend.setValue(ciInput, forKey: kCIInputImageKey)
        blend.setValue(clearBG, forKey: kCIInputBackgroundImageKey)
        blend.setValue(maskImage, forKey: kCIInputMaskImageKey)

        guard let outputCI = blend.outputImage,
              let cgImage = context.createCGImage(outputCI, from: ciInput.extent) else {
            return false
        }

        let bitmapRep = NSBitmapImageRep(cgImage: cgImage)
        guard let pngData = bitmapRep.representation(using: .png, properties: [:]) else {
            return false
        }

        let tmpURL = outputURL.appendingPathExtension("part")
        try pngData.write(to: tmpURL)
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }
        try FileManager.default.moveItem(at: tmpURL, to: outputURL)
        return true
    } catch {
        return false
    }
}

func runBatch(datasetDir: URL, skipFile: URL?, workers: Int) {
    let fm = FileManager.default
    let bikeDir = datasetDir.appendingPathComponent("bike")

    var skipRelPaths = Set<String>()
    if let skipFile, let content = try? String(contentsOf: skipFile, encoding: .utf8) {
        for line in content.split(separator: "\n") {
            skipRelPaths.insert(String(line))
        }
    }

    let validExts = Set(["jpg", "jpeg", "webp", "png"])
    var targets: [(URL, URL)] = []

    if let enumerator = fm.enumerator(at: bikeDir, includingPropertiesForKeys: [.isRegularFileKey]) {
        for case let fileURL as URL in enumerator {
            guard (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let ext = fileURL.pathExtension.lowercased()
            guard validExts.contains(ext) else { continue }

            // Relative path from datasetDir, e.g. "bike/Honda/Honda CB300R 2022 STD.png"
            let relPath = fileURL.path.replacingOccurrences(of: datasetDir.path + "/", with: "")
            if skipRelPaths.contains(relPath) { continue }

            let pngURL = fileURL.deletingPathExtension().appendingPathExtension("png")
            // If it's already a non-skipped .png and no corresponding .jpg exists, assume already processed
            if ext == "png" && fm.fileExists(atPath: pngURL.path) {
                continue
            }
            targets.append((fileURL, pngURL))
        }
    }

    let total = targets.count
    print("Found \(total) bike images to convert to transparent PNG (skipping \(skipRelPaths.count) tracked files).")
    fflush(stdout)
    if total == 0 { return }

    let lock = NSLock()
    var done = 0
    var okCount = 0
    var failCount = 0

    let queue = OperationQueue()
    queue.maxConcurrentOperationCount = max(1, workers)

    for (inputURL, outputURL) in targets {
        queue.addOperation {
            let context = CIContext(options: [.useSoftwareRenderer: false])
            let ok = removeBackground(inputURL: inputURL, outputURL: outputURL, context: context)
            if ok && inputURL.path != outputURL.path {
                try? fm.removeItem(at: inputURL)
            }
            lock.lock()
            done += 1
            if ok { okCount += 1 } else { failCount += 1 }
            if done % 250 == 0 || done == total {
                print("Progress: \(done)/\(total) (ok=\(okCount), failed=\(failCount))")
                fflush(stdout)
            }
            lock.unlock()
        }
    }

    queue.waitUntilAllOperationsAreFinished()
    print("Finished: ok=\(okCount), failed=\(failCount)")
}

let args = CommandLine.arguments
if args.count >= 3 && args[1] == "--batch" {
    let datasetDir = URL(fileURLWithPath: args[2])
    var skipFile: URL? = nil
    var workers = 6
    var i = 3
    while i < args.count {
        if args[i] == "--skip-list", i + 1 < args.count {
            skipFile = URL(fileURLWithPath: args[i + 1])
            i += 2
        } else if args[i] == "--workers", i + 1 < args.count {
            workers = Int(args[i + 1]) ?? 6
            i += 2
        } else {
            i += 1
        }
    }
    runBatch(datasetDir: datasetDir, skipFile: skipFile, workers: workers)
} else if args.count == 3 {
    let context = CIContext(options: [.useSoftwareRenderer: false])
    let ok = removeBackground(
        inputURL: URL(fileURLWithPath: args[1]),
        outputURL: URL(fileURLWithPath: args[2]),
        context: context
    )
    exit(ok ? 0 : 1)
} else {
    fputs("Usage: remove_bg <input> <output> | --batch <dataset_dir> [--skip-list <file>] [--workers N]\n", stderr)
    exit(2)
}
