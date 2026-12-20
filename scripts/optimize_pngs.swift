import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers

func resizePNGIfNeeded(url: URL, maxDim: Int) -> (resized: Bool, ok: Bool) {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let cgImg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
        return (false, false)
    }

    let w = cgImg.width
    let h = cgImg.height
    let longest = max(w, h)
    if longest <= maxDim {
        return (false, true)
    }

    let scale = Double(maxDim) / Double(longest)
    let newW = max(1, Int((Double(w) * scale).rounded()))
    let newH = max(1, Int((Double(h) * scale).rounded()))

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: newW,
        height: newH,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        return (false, false)
    }

    ctx.interpolationQuality = .high
    ctx.draw(cgImg, in: CGRect(x: 0, y: 0, width: newW, height: newH))
    guard let outImg = ctx.makeImage() else {
        return (false, false)
    }

    let tmpURL = url.appendingPathExtension("opt.part")
    guard let dest = CGImageDestinationCreateWithURL(tmpURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        return (false, false)
    }
    CGImageDestinationAddImage(dest, outImg, nil)
    guard CGImageDestinationFinalize(dest) else {
        try? FileManager.default.removeItem(at: tmpURL)
        return (false, false)
    }

    do {
        try FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: tmpURL, to: url)
        return (true, true)
    } catch {
        try? FileManager.default.removeItem(at: tmpURL)
        return (false, false)
    }
}

let args = CommandLine.arguments
guard args.count >= 2 else {
    fputs("Usage: optimize_pngs <dataset_dir> [--skip-list <file>] [--max-dim 640] [--workers 8]\n", stderr)
    exit(2)
}

let datasetDir = URL(fileURLWithPath: args[1])
var skipFile: URL? = nil
var maxDim = 640
var workers = 8
var i = 2
while i < args.count {
    if args[i] == "--skip-list", i + 1 < args.count {
        skipFile = URL(fileURLWithPath: args[i + 1]); i += 2
    } else if args[i] == "--max-dim", i + 1 < args.count {
        maxDim = Int(args[i + 1]) ?? 640; i += 2
    } else if args[i] == "--workers", i + 1 < args.count {
        workers = Int(args[i + 1]) ?? 8; i += 2
    } else {
        i += 1
    }
}

var skipRelPaths = Set<String>()
if let skipFile, let content = try? String(contentsOf: skipFile, encoding: .utf8) {
    for line in content.split(separator: "\n") {
        skipRelPaths.insert(String(line))
    }
}

let fm = FileManager.default
let bikeDir = datasetDir.appendingPathComponent("bike")
var targets: [URL] = []
if let enumerator = fm.enumerator(at: bikeDir, includingPropertiesForKeys: [.isRegularFileKey]) {
    for case let fileURL as URL in enumerator {
        guard (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
        guard fileURL.pathExtension.lowercased() == "png" else { continue }
        let relPath = fileURL.path.replacingOccurrences(of: datasetDir.path + "/", with: "")
        if !skipRelPaths.contains(relPath) {
            targets.append(fileURL)
        }
    }
}

print("Checking \(targets.count) PNGs (maxDim=\(maxDim))...")
fflush(stdout)

let lock = NSLock()
var done = 0, resizedCount = 0, skippedCount = 0, failCount = 0
let queue = OperationQueue()
queue.maxConcurrentOperationCount = max(1, workers)

for url in targets {
    queue.addOperation {
        let (resized, ok) = resizePNGIfNeeded(url: url, maxDim: maxDim)
        lock.lock()
        done += 1
        if !ok { failCount += 1 }
        else if resized { resizedCount += 1 }
        else { skippedCount += 1 }
        if done % 1000 == 0 || done == targets.count {
            print("Progress: \(done)/\(targets.count) (resized=\(resizedCount), already_small=\(skippedCount), failed=\(failCount))")
            fflush(stdout)
        }
        lock.unlock()
    }
}

queue.waitUntilAllOperationsAreFinished()
print("Done: resized=\(resizedCount), already_small=\(skippedCount), failed=\(failCount)")
