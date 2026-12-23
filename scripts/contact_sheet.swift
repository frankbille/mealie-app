// Usage: swift scripts/contact_sheet.swift out.png height in1.png in2.png …  Tiles screenshots side by side for review.
import AppKit
let args = CommandLine.arguments
let height = Double(args[2])!
let images = args.dropFirst(3).compactMap { NSImage(contentsOfFile: $0)?.representations.first }
let widths = images.map { Double($0.pixelsWide) / Double($0.pixelsHigh) * height }
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(widths.reduce(0) { $0 + $1 + 12 }), pixelsHigh: Int(height), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
var x = 0.0
for (image, width) in zip(images, widths) { image.draw(in: NSRect(x: x, y: 0, width: width, height: height)); x += width + 12 }
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[1]))
