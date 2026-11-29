#!/usr/bin/env swift
//
// 生成 App 图标（1024×1024 PNG）——石墨 + 银色光盘，扁平化设计
// 用法：swift tools/make_icon.swift out.png
//
import AppKit

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.png"
let side: CGFloat = 1024

guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                 pixelsWide: Int(side), pixelsHigh: Int(side),
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                 isPlanar: false, colorSpaceName: .deviceRGB,
                                 bytesPerRow: 0, bitsPerPixel: 0) else {
    fatalError("无法创建位图")
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
guard let context = NSGraphicsContext.current?.cgContext else { fatalError("无图形上下文") }

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(calibratedRed: r, green: g, blue: b, alpha: a)
}

let graphiteTop = rgb(0.196, 0.212, 0.243)
let graphiteBottom = rgb(0.075, 0.082, 0.098)
let silverLight = rgb(0.960, 0.965, 0.972)
let silverDark = rgb(0.706, 0.722, 0.749)
let accentBlue = rgb(0.176, 0.427, 0.933)

// 背景圆角方形
let inset: CGFloat = 88
let background = NSRect(x: inset, y: inset, width: side - inset * 2, height: side - inset * 2)
let backgroundPath = NSBezierPath(roundedRect: background, xRadius: 190, yRadius: 190)
NSGradient(colors: [graphiteTop, graphiteBottom])?.draw(in: backgroundPath, angle: -90)

// 顶部细高光 + 内描边
NSColor.white.withAlphaComponent(0.06).setStroke()
let border = NSBezierPath(roundedRect: background.insetBy(dx: 2, dy: 2), xRadius: 188, yRadius: 188)
border.lineWidth = 4
border.stroke()

// 银色光盘
let center = NSPoint(x: 512, y: 556)
let radius: CGFloat = 258
let discRect = NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
NSGradient(colors: [silverLight, silverDark])?.draw(in: NSBezierPath(ovalIn: discRect), angle: -55)

// 盘面细纹
for ring in stride(from: CGFloat(96), through: CGFloat(242), by: 14) {
    let path = NSBezierPath(ovalIn: NSRect(x: center.x - ring, y: center.y - ring,
                                           width: ring * 2, height: ring * 2))
    NSColor(calibratedWhite: 0.35, alpha: 0.12).setStroke()
    path.lineWidth = 2
    path.stroke()
}

// 中心孔：石墨底 + 蓝色细环
let holeRadius: CGFloat = 54
let holeRect = NSRect(x: center.x - holeRadius, y: center.y - holeRadius,
                      width: holeRadius * 2, height: holeRadius * 2)
graphiteBottom.setFill()
NSBezierPath(ovalIn: holeRect).fill()
accentBlue.withAlphaComponent(0.9).setStroke()
let holeRing = NSBezierPath(ovalIn: holeRect.insetBy(dx: -7, dy: -7))
holeRing.lineWidth = 5
holeRing.stroke()

// 右下角：蓝色抓取徽标（扁平，无发光）
let badgeRadius: CGFloat = 128
let badgeCenter = NSPoint(x: 512 + 226, y: 512 - 210)
let badgeRect = NSRect(x: badgeCenter.x - badgeRadius, y: badgeCenter.y - badgeRadius,
                       width: badgeRadius * 2, height: badgeRadius * 2)
accentBlue.setFill()
NSBezierPath(ovalIn: badgeRect).fill()

// 向下箭头
NSColor.white.setFill()
let shaft = NSRect(x: badgeCenter.x - 18, y: badgeCenter.y - 12, width: 36, height: 82)
NSBezierPath(roundedRect: shaft, xRadius: 14, yRadius: 14).fill()

let head = NSBezierPath()
head.move(to: NSPoint(x: badgeCenter.x - 50, y: badgeCenter.y + 44))
head.line(to: NSPoint(x: badgeCenter.x + 50, y: badgeCenter.y + 44))
head.line(to: NSPoint(x: badgeCenter.x, y: badgeCenter.y - 18))
head.close()
head.fill()

let tray = NSBezierPath(roundedRect: NSRect(x: badgeCenter.x - 50, y: badgeCenter.y - 62,
                                            width: 100, height: 20),
                        xRadius: 10, yRadius: 10)
NSColor.white.withAlphaComponent(0.9).setFill()
tray.fill()

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("PNG 编码失败") }
try png.write(to: URL(fileURLWithPath: outputPath))
print("icon written: \(outputPath)")
