#!/usr/bin/env swift
//
// 生成 DMG 安装窗口背景（640×400）
// 用法：swift tools/make_dmg_background.swift out.png
//
import AppKit

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "dmg-background.png"
let width: CGFloat = 640
let height: CGFloat = 400

guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                 pixelsWide: Int(width), pixelsHigh: Int(height),
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                 isPlanar: false, colorSpaceName: .deviceRGB,
                                 bytesPerRow: 0, bitsPerPixel: 0) else {
    fatalError("无法创建位图")
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(calibratedRed: r, green: g, blue: b, alpha: a)
}

// 背景
color(0.965, 0.970, 0.976).setFill()
NSRect(x: 0, y: 0, width: width, height: height).fill()

// 顶部轻微的冷色渐变
NSGradient(colors: [color(0.988, 0.990, 0.995), color(0.945, 0.950, 0.960)])?
    .draw(in: NSRect(x: 0, y: 0, width: width, height: height), angle: -90)

// 细边框
color(0.86, 0.87, 0.89).setStroke()
let border = NSBezierPath(rect: NSRect(x: 0.5, y: 0.5, width: width - 1, height: height - 1))
border.lineWidth = 1
border.stroke()

// 标题
let title = "Extract CD" as NSString
let titleAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 22, weight: .semibold),
    .foregroundColor: color(0.11, 0.12, 0.14)
]
let titleSize = title.size(withAttributes: titleAttrs)
title.draw(at: NSPoint(x: (width - titleSize.width) / 2, y: 336), withAttributes: titleAttrs)

let subtitle = "把左边的 App 拖进 Applications 文件夹" as NSString
let subtitleAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 11.5, weight: .regular),
    .foregroundColor: color(0.42, 0.45, 0.50)
]
let subtitleSize = subtitle.size(withAttributes: subtitleAttrs)
subtitle.draw(at: NSPoint(x: (width - subtitleSize.width) / 2, y: 312), withAttributes: subtitleAttrs)

// 中间箭头
let arrowY: CGFloat = 200
let arrowColor = color(0.70, 0.72, 0.76)
arrowColor.setStroke()
let line = NSBezierPath()
line.move(to: NSPoint(x: 238, y: arrowY))
line.line(to: NSPoint(x: 392, y: arrowY))
line.lineWidth = 2
line.setLineDash([5, 4], count: 2, phase: 0)
line.stroke()

let head = NSBezierPath()
head.move(to: NSPoint(x: 404, y: arrowY))
head.line(to: NSPoint(x: 388, y: arrowY + 7))
head.line(to: NSPoint(x: 388, y: arrowY - 7))
head.close()
arrowColor.setFill()
head.fill()

// 底部说明
let hint = "双击打开 · 已签名，无需安装驱动" as NSString
let hintAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 9.5, weight: .regular),
    .foregroundColor: color(0.55, 0.57, 0.61)
]
let hintSize = hint.size(withAttributes: hintAttrs)
hint.draw(at: NSPoint(x: (width - hintSize.width) / 2, y: 36), withAttributes: hintAttrs)

// 右下角淡淡的圆环装饰
color(0.90, 0.91, 0.93).setStroke()
for radius in stride(from: CGFloat(26), through: CGFloat(86), by: 12) {
    let ring = NSBezierPath(ovalIn: NSRect(x: 520 - radius, y: 90 - radius,
                                           width: radius * 2, height: radius * 2))
    ring.lineWidth = 1
    ring.stroke()
}

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("PNG 编码失败") }
try png.write(to: URL(fileURLWithPath: outputPath))
print("dmg background written: \(outputPath)")
