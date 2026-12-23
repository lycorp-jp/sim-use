// SPDX-License-Identifier: Apache-2.0
// Read each encoded picture once. Sampling at a fixed playback rate would
// silently remove or duplicate frames on a variable-frame-rate recording.
import AVFoundation
import ImageIO
import VideoToolbox

struct Sample: Encodable {
    let pts: Double
    let size: [Int]
    let grid: [[[UInt8]]]
}

func emit(_ image: CGImage, pts: Double) throws {
    // Keep a margin around each center. Scaling straight to 10 x 10 can
    // blend the screen edge into a corner cell on subsampled video.
    var bytes = [UInt8](repeating: 0, count: 200 * 200 * 4)
    try bytes.withUnsafeMutableBytes { buffer in
        guard let context = CGContext(data: buffer.baseAddress, width: 200, height: 200,
            bitsPerComponent: 8, bytesPerRow: 800, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw CocoaError(.coderInvalidValue) }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: 200, height: 200))
    }
    let rows = (0..<10).map { y in
        (0..<10).map { x in
            // 15% margin + half a cell, then 7% per cell.
            let start = ((37 + 14 * y) * 200 + 37 + 14 * x) * 4
            return Array(bytes[start..<(start + 3)])
        }
    }
    let sample = Sample(pts: pts, size: [image.width, image.height], grid: rows)
    print(String(decoding: try JSONEncoder().encode(sample), as: UTF8.self))
}

func sample(_ url: URL) async throws {
    if url.pathExtension == "png" {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw CocoaError(.fileReadCorruptFile) }
        try emit(image, pts: 0)
        return
    }
    let asset = AVURLAsset(url: url)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw CocoaError(.fileReadCorruptFile) }
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
    ])
    reader.add(output)
    reader.startReading()
    while let buffer = output.copyNextSampleBuffer() {
        guard let pixels = buffer.imageBuffer else { throw CocoaError(.fileReadCorruptFile) }
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(pixels, options: nil, imageOut: &image)
        guard let image else { throw CocoaError(.fileReadCorruptFile) }
        try emit(image, pts: buffer.presentationTimeStamp.seconds)
    }
    guard reader.status == .completed else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
}

do {
    for path in CommandLine.arguments.dropFirst() {
        try await sample(URL(fileURLWithPath: path))
    }
} catch {
    FileHandle.standardError.write(Data("Cannot decode capture: \(error)\n".utf8))
    exit(1)
}
