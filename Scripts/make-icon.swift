import AppKit
import CoreGraphics
import Foundation

// Generuje ikonu aplikace LocalNest (1024×1024 PNG) — hnízdo se dvěma vejci
// na přechodu tyrkysová→modrá. Výstup: Resources/AppIcon-1024.png
// (z něj se buildem přes iconutil skládá AppIcon.icns).

let size: CGFloat = 1024
let outPath = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent("Resources/AppIcon-1024.png")

guard let context = CGContext(data: nil, width: Int(size), height: Int(size),
                              bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fputs("Nelze vytvořit kontext\n", stderr)
    exit(1)
}

let full = CGRect(x: 0, y: 0, width: size, height: size)
let cornerRadius: CGFloat = 225
let squircle = CGPath(roundedRect: full, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

// pozadí: diagonální přechod tyrkysová → modrá
context.addPath(squircle)
context.clip()
let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: [CGColor(red: 0.06, green: 0.66, blue: 0.58, alpha: 1),
                                   CGColor(red: 0.10, green: 0.38, blue: 0.85, alpha: 1)] as CFArray,
                          locations: [0, 1])!
context.drawLinearGradient(gradient,
                           start: CGPoint(x: 0, y: size),
                           end: CGPoint(x: size, y: 0),
                           options: [])

// světlý odlesk nahoře
let highlight = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                           colors: [CGColor(red: 1, green: 1, blue: 1, alpha: 0.20),
                                    CGColor(red: 1, green: 1, blue: 1, alpha: 0)] as CFArray,
                           locations: [0, 1])!
context.drawLinearGradient(highlight,
                           start: CGPoint(x: 0, y: size),
                           end: CGPoint(x: 0, y: size * 0.35),
                           options: [])

// hnízdo: tři soustředné oblouky (mísa)
context.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.95))
context.setLineWidth(42)
context.setLineCap(.round)
let center = CGPoint(x: 512, y: 560)
for radius: CGFloat in [400, 322, 244] {
    context.beginPath()
    // spodní oblouk mísy: od ~195° do ~345°
    context.addArc(center: center, radius: radius,
                   startAngle: .pi * 1.08, endAngle: .pi * 1.92, clockwise: false)
    context.strokePath()
}

// vejce nad hnízdem
func egg(center: CGPoint, width: CGFloat, height: CGFloat, rotation: CGFloat) {
    context.saveGState()
    context.translateBy(x: center.x, y: center.y)
    context.rotate(by: rotation)
    let rect = CGRect(x: -width / 2, y: -height / 2, width: width, height: height)
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.fillEllipse(in: rect)
    context.restoreGState()
}
egg(center: CGPoint(x: 425, y: 448), width: 188, height: 244, rotation: -0.20)
egg(center: CGPoint(x: 600, y: 420), width: 172, height: 228, rotation: 0.16)

guard let image = context.makeImage() else {
    fputs("Nelze vytvořit obrázek\n", stderr)
    exit(1)
}
let rep = NSBitmapImageRep(cgImage: image)
guard let png = rep.representation(using: .png, properties: [:]) else {
    fputs("Nelze zakódovat PNG\n", stderr)
    exit(1)
}
do {
    try png.write(to: URL(fileURLWithPath: outPath))
    print("ikona zapsána: \(outPath) (\(png.count) bajtů)")
} catch {
    fputs("Zápis selhal: \(error)\n", stderr)
    exit(1)
}
