import AppKit
import Foundation
let output = CommandLine.arguments[1]
let directory = URL(fileURLWithPath: output).deletingLastPathComponent().appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let image = NSImage(size: NSSize(width: pixels, height: pixels))
        image.lockFocus()
        let factor = CGFloat(pixels) / 1024
        let context = NSGraphicsContext.current!.cgContext
        context.scaleBy(x: factor, y: factor)
        let rect = NSRect(x: 42, y: 42, width: 940, height: 940)
        NSColor(calibratedRed: 0.18, green: 0.20, blue: 0.19, alpha: 1).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 220, yRadius: 220).fill()
        let bars: [(CGFloat, CGFloat)] = [(260, 160), (386, 360), (512, 520), (638, 310), (764, 130)]
        for (x, height) in bars {
            NSColor(calibratedRed: 0.88, green: 0.61, blue: 0.43, alpha: 1).setFill()
            NSBezierPath(roundedRect: NSRect(x: x - 27, y: 512 - height / 2, width: 54, height: height), xRadius: 27, yRadius: 27).fill()
        }
        image.unlockFocus()
        let representation = NSBitmapImageRep(data: image.tiffRepresentation!)!
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try representation.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(name))
    }
}
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", directory.path, "-o", output]
try process.run(); process.waitUntilExit()
guard process.terminationStatus == 0 else { exit(process.terminationStatus) }
try FileManager.default.removeItem(at: directory)
