#!/usr/bin/env swift
// Renders the app icon (light, dark, tinted) into the asset catalog. Run on macOS:
//   swift scripts/make_icon.swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024.0
let outDir = URL(fileURLWithPath: CommandLine.arguments.count > 1
    ? CommandLine.arguments[1] : "App/Resources/Assets.xcassets/AppIcon.appiconset")
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255, CGFloat(hex & 255) / 255, alpha])!
}

struct Palette { var top: UInt32; var bottom: UInt32; var potTop: UInt32; var potBottom: UInt32; var leaf: UInt32; var shadow: CGFloat }

func roundedRect(_ rect: CGRect, topRadius: CGFloat, bottomRadius: CGFloat) -> CGPath {
    let p = CGMutablePath()
    let (minX, minY, maxX, maxY) = (rect.minX, rect.minY, rect.maxX, rect.maxY)
    p.move(to: CGPoint(x: minX + bottomRadius, y: minY))
    p.addLine(to: CGPoint(x: maxX - bottomRadius, y: minY))
    p.addArc(tangent1End: CGPoint(x: maxX, y: minY), tangent2End: CGPoint(x: maxX, y: minY + bottomRadius), radius: bottomRadius)
    p.addLine(to: CGPoint(x: maxX, y: maxY - topRadius))
    p.addArc(tangent1End: CGPoint(x: maxX, y: maxY), tangent2End: CGPoint(x: maxX - topRadius, y: maxY), radius: topRadius)
    p.addLine(to: CGPoint(x: minX + topRadius, y: maxY))
    p.addArc(tangent1End: CGPoint(x: minX, y: maxY), tangent2End: CGPoint(x: minX, y: maxY - topRadius), radius: topRadius)
    p.addLine(to: CGPoint(x: minX, y: minY + bottomRadius))
    p.addArc(tangent1End: CGPoint(x: minX, y: minY), tangent2End: CGPoint(x: minX + bottomRadius, y: minY), radius: bottomRadius)
    p.closeSubpath()
    return p
}

func gradient(_ ctx: CGContext, _ a: UInt32, _ b: UInt32, in rect: CGRect) {
    let g = CGGradient(colorsSpace: space, colors: [rgb(a), rgb(b)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: CGPoint(x: rect.midX, y: rect.maxY), end: CGPoint(x: rect.midX, y: rect.minY), options: [])
}

/// A cooking pot with a leaf of steam rising from it.
func render(_ palette: Palette, to name: String) {
    let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let full = CGRect(x: 0, y: 0, width: size, height: size)
    gradient(ctx, palette.top, palette.bottom, in: full)

    // Soft light pool behind the motif.
    let glow = CGGradient(colorsSpace: space, colors: [rgb(0xFFFFFF, 0.18), rgb(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 560), startRadius: 0, endCenter: CGPoint(x: 512, y: 560), endRadius: 560, options: [])

    func pot(_ draw: () -> Void) {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: rgb(0x000000, palette.shadow))
        draw()
        ctx.restoreGState()
    }

    // Handles
    for side in [-1.0, 1.0] {
        let x = 512 + side * 330
        pot {
            ctx.addPath(CGPath(roundedRect: CGRect(x: x - 62, y: 410, width: 124, height: 56), cornerWidth: 28, cornerHeight: 28, transform: nil))
            ctx.setFillColor(rgb(palette.potBottom)); ctx.fillPath()
        }
    }
    // Body
    let body = roundedRect(CGRect(x: 214, y: 232, width: 596, height: 380), topRadius: 40, bottomRadius: 150)
    pot { ctx.addPath(body); ctx.setFillColor(rgb(palette.potBottom)); ctx.fillPath() }
    ctx.saveGState()
    ctx.addPath(body); ctx.clip()
    gradient(ctx, palette.potTop, palette.potBottom, in: CGRect(x: 214, y: 232, width: 596, height: 380))
    ctx.restoreGState()
    // Lid
    let lid = CGPath(roundedRect: CGRect(x: 184, y: 590, width: 656, height: 74), cornerWidth: 37, cornerHeight: 37, transform: nil)
    pot { ctx.addPath(lid); ctx.setFillColor(rgb(palette.potTop)); ctx.fillPath() }
    // Knob
    ctx.addPath(CGPath(roundedRect: CGRect(x: 468, y: 656, width: 88, height: 52), cornerWidth: 26, cornerHeight: 26, transform: nil))
    ctx.setFillColor(rgb(palette.potTop)); ctx.fillPath()

    // Leaf of steam
    ctx.saveGState()
    ctx.translateBy(x: 512, y: 700)
    ctx.rotate(by: -0.18)
    let leaf = CGMutablePath()
    leaf.move(to: CGPoint(x: 0, y: 30))
    leaf.addCurve(to: CGPoint(x: 8, y: 270), control1: CGPoint(x: -150, y: 90), control2: CGPoint(x: -110, y: 220))
    leaf.addCurve(to: CGPoint(x: 0, y: 30), control1: CGPoint(x: 130, y: 220), control2: CGPoint(x: 150, y: 90))
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: rgb(0x000000, palette.shadow * 0.7))
    ctx.addPath(leaf); ctx.setFillColor(rgb(palette.leaf)); ctx.fillPath()
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    // Midrib
    ctx.setStrokeColor(rgb(palette.top, 0.55)); ctx.setLineWidth(10); ctx.setLineCap(.round)
    ctx.move(to: CGPoint(x: 0, y: 70)); ctx.addQuadCurve(to: CGPoint(x: 6, y: 215), control: CGPoint(x: -8, y: 140)); ctx.strokePath()
    ctx.restoreGState()

    let image = ctx.makeImage()!
    let url = outDir.appending(path: name)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
    print("wrote \(url.path)")
}

try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
render(Palette(top: 0xF9A24E, bottom: 0xCF5A12, potTop: 0xFFF6E8, potBottom: 0xF3DDBF, leaf: 0xFFF6E8, shadow: 0.28), to: "AppIcon.png")
render(Palette(top: 0x3A2415, bottom: 0x170D07, potTop: 0xFFA55A, potBottom: 0xE0701F, leaf: 0xFFB873, shadow: 0.5), to: "AppIcon-Dark.png")
render(Palette(top: 0x3C3C3C, bottom: 0x1C1C1C, potTop: 0xFFFFFF, potBottom: 0xD0D0D0, leaf: 0xFFFFFF, shadow: 0.4), to: "AppIcon-Tinted.png")

let contents = """
{
  "images" : [
    { "filename" : "AppIcon.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" },
    { "appearances" : [ { "appearance" : "luminosity", "value" : "dark" } ], "filename" : "AppIcon-Dark.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" },
    { "appearances" : [ { "appearance" : "luminosity", "value" : "tinted" } ], "filename" : "AppIcon-Tinted.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
"""
try contents.write(to: outDir.appending(path: "Contents.json"), atomically: true, encoding: .utf8)
