import AppKit
import CoreGraphics
import Foundation

// Generuje ikonu aplikace LocalNest (1024×1024 PNG) — varianta A „Světlá
// klidná" (schváleno 12. 12. 2026): tmavě tyrkysové hnízdo se dvěma bílými
// vejci na velmi světlém mátovém pozadí. Výstup: Resources/AppIcon-1024.png
// (z něj se přes iconutil skládá AppIcon.icns se všemi velikostmi
// 16–1024 px pro Dock, Finder i okno aplikace).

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

// pozadí: velmi světlá mátová
context.addPath(squircle)
context.clip()
context.setFillColor(CGColor(red: 0.914, green: 0.961, blue: 0.941, alpha: 1))
context.fill(full)

// hnízdo: tři soustředné oblouky mísy v tmavé tyrkysové
let nestColor = CGColor(red: 0.043, green: 0.431, blue: 0.388, alpha: 1)
context.setStrokeColor(nestColor)
context.setLineWidth(48)
context.setLineCap(.round)
let center = CGPoint(x: 512, y: 584)
for radius: CGFloat in [323, 264, 206] {
    context.beginPath()
    // spodní oblouk mísy: od ~195° do ~345°
    context.addArc(center: center, radius: radius,
                   startAngle: .pi * 1.08, endAngle: .pi * 1.92, clockwise: false)
    context.strokePath()
}

// snítky vystupující z okrajů misky
context.setLineWidth(44)
context.beginPath()
context.move(to: CGPoint(x: 210, y: 512))
context.addLine(to: CGPoint(x: 343, y: 343))
context.move(to: CGPoint(x: 814, y: 512))
context.addLine(to: CGPoint(x: 681, y: 343))
context.strokePath()

// vejce nad hnízdem
func egg(center: CGPoint, width: CGFloat, height: CGFloat, rotation: CGFloat) {
    context.saveGState()
    context.translateBy(x: center.x, y: center.y)
    context.rotate(by: rotation)
    let rect = CGRect(x: -width / 2, y: -height / 2, width: width, height: height)
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.fillEllipse(in: rect)
    context.setStrokeColor(CGColor(red: 0.055, green: 0.518, blue: 0.463, alpha: 0.35))
    context.setLineWidth(10)
    context.strokeEllipse(in: rect)
    context.restoreGState()
}
egg(center: CGPoint(x: 412, y: 620), width: 189, height: 276, rotation: -0.24)
egg(center: CGPoint(x: 612, y: 599), width: 189, height: 276, rotation: 0.23)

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
