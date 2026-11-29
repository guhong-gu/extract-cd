#!/usr/bin/env swift
//
// 生成 App 图标（1024×1024 PNG）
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

let indigo = rgb(0.35, 0.30, 0.94)
let violet = rgb(0.62, 0.26, 0.92)
let deep   = rgb(0.24, 0.18, 0.68)

// 背景圆角方形
let inset: CGFloat = 88
let background = NSRect(x: inset, y: inset, width: side - inset * 2, height: side - inset * 2)
let backgroundPath = NSBezierPath(roundedRect: background, xRadius: 190, yRadius: 190)
NSGradient(colors: [violet, indigo])?.draw(in: backgroundPath, angle: -60)

// 顶部高光
let highlight = NSBezierPath(roundedRect: background, xRadius: 190, yRadius: 190)
NSGradient(colors: [NSColor.white.withAlphaComponent(0.22), NSColor.white.withAlphaComponent(0)])?
    .draw(in: highlight, angle: -90)

// 光盘主体
let center = NSPoint(x: 512, y: 540)
let radius: CGFloat = 268
let discRect = NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
NSColor(calibratedWhite: 1.0, alpha: 0.97).setFill()
NSBezierPath(ovalIn: discRect).fill()

// 盘面彩虹光泽（径向渐变）
if let sheen = NSGradient(colors: [rgb(0.86, 0.90, 0.99), rgb(0.98, 0.92, 0.99), rgb(0.90, 0.97, 0.97)]) {
    sheen.draw(in: NSBezierPath(ovalIn: discRect.insetBy(dx: 6, dy: 6)), relativeCenterPosition: NSPoint(x: -0.25, y: 0.3))
}

// 音轨纹路
for ring in stride(from: CGFloat(104), through: CGFloat(248), by: 16) {
    let path = NSBezierPath(ovalIn: NSRect(x: center.x - ring, y: center.y - ring,
                                           width: ring * 2, height: ring * 2))
    NSColor(calibratedWhite: 0.35, alpha: 0.16).setStroke()
    path.lineWidth = 3.2
    path.stroke()
}

// 中心孔
let holeRadius: CGFloat = 58
let holeRect = NSRect(x: center.x - holeRadius, y: center.y - holeRadius,
                      width: holeRadius * 2, height: holeRadius * 2)
NSGradient(colors: [indigo, deep])?.draw(in: NSBezierPath(ovalIn: holeRect), angle: -45)
NSColor.white.withAlphaComponent(0.28).setStroke()
let holeStroke = NSBezierPath(ovalIn: holeRect.insetBy(dx: -6, dy: -6))
holeStroke.lineWidth = 3
holeStroke.stroke()

// 右下角「抓取」徽标
let badgeRadius: CGFloat = 148
let badgeCenter = NSPoint(x: 512 + 218, y: 512 - 212)
let badgeRect = NSRect(x: badgeCenter.x - badgeRadius, y: badgeCenter.y - badgeRadius,
                       width: badgeRadius * 2, height: badgeRadius * 2)

context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -14), blur: 34,
                  color: NSColor.black.withAlphaComponent(0.35).cgColor)
NSColor.white.setFill()
NSBezierPath(ovalIn: badgeRect).fill()
context.restoreGState()

// 向下箭头
let arrowColor = violet
arrowColor.setFill()
let shaft = NSRect(x: badgeCenter.x - 26, y: badgeCenter.y - 20, width: 52, height: 104)
NSBezierPath(roundedRect: shaft, xRadius: 20, yRadius: 20).fill()

let head = NSBezierPath()
head.move(to: NSPoint(x: badgeCenter.x - 62, y: badgeCenter.y + 40))
head.line(to: NSPoint(x: badgeCenter.x + 62, y: badgeCenter.y + 40))
head.line(to: NSPoint(x: badgeCenter.x, y: badgeCenter.y - 34))
head.close()
head.fill()

// 箭头底座
let tray = NSBezierPath(roundedRect: NSRect(x: badgeCenter.x - 64, y: badgeCenter.y - 76,
                                            width: 128, height: 26),
                        xRadius: 13, yRadius: 13)
arrowColor.withAlphaComponent(0.85).setFill()
tray.fill()

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("PNG 编码失败") }
try png.write(to: URL(fileURLWithPath: outputPath))
print("icon written: \(outputPath)")
