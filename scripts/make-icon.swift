// アプリアイコン（1024px）を描く。`swift scripts/make-icon.swift <出力.png>`
import AppKit
let size = 1024.0
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext
let colors = [NSColor(red: 0.05, green: 0.55, blue: 0.50, alpha: 1).cgColor,
              NSColor(red: 0.30, green: 0.32, blue: 0.85, alpha: 1).cgColor] as CFArray
let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size), end: CGPoint(x: size, y: 0), options: [])
func bubble(_ rect: CGRect, tailLeft: Bool, alpha: CGFloat) {
    NSColor(white: 1, alpha: alpha).setFill()
    let path = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
    let tx = tailLeft ? rect.minX + rect.height * 0.35 : rect.maxX - rect.height * 0.35
    path.move(to: CGPoint(x: tx - 40, y: rect.minY + 20))
    path.line(to: CGPoint(x: tailLeft ? tx - 70 : tx + 70, y: rect.minY - 70))
    path.line(to: CGPoint(x: tx + 40, y: rect.minY + 20))
    path.fill()
}
bubble(CGRect(x: 150, y: 520, width: 560, height: 260), tailLeft: true, alpha: 0.95)
bubble(CGRect(x: 314, y: 200, width: 560, height: 260), tailLeft: false, alpha: 0.55)
// 波形
NSColor(red: 0.05, green: 0.55, blue: 0.50, alpha: 1).setFill()
let heights: [CGFloat] = [60, 120, 170, 110, 150, 80, 40]
for (i, h) in heights.enumerated() {
    let x = 250 + CGFloat(i) * 55
    NSBezierPath(roundedRect: CGRect(x: x, y: 650 - h / 2, width: 30, height: h), xRadius: 15, yRadius: 15).fill()
}
image.unlockFocus()
let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
let png = rep.representation(using: .png, properties: [:])!
try! png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
