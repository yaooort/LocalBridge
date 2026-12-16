import AppKit

let destination = CommandLine.arguments[1]
let image = NSImage(size: NSSize(width: 1024, height: 1024))
image.lockFocus()
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.10)
shadow.shadowBlurRadius = 28
shadow.shadowOffset = NSSize(width: 0, height: -10)
shadow.set()
let shape = NSBezierPath(roundedRect: NSRect(x: 64, y: 64, width: 896, height: 896), xRadius: 210, yRadius: 210)
NSGradient(starting: NSColor(red: 0.13, green: 0.39, blue: 0.30, alpha: 1), ending: NSColor(red: 0.07, green: 0.20, blue: 0.17, alpha: 1))!.draw(in: shape, angle: -90)
NSShadow().set()
NSColor.white.withAlphaComponent(0.04).setStroke()
for index in 0...3 {
    let dimension = CGFloat(500 + index * 160)
    let circle = NSBezierPath(ovalIn: NSRect(x: 850 - dimension / 2, y: 50 - dimension / 2, width: dimension, height: dimension))
    circle.lineWidth = 3
    circle.stroke()
}
NSColor(red: 0.84, green: 0.96, blue: 0.72, alpha: 1).setStroke()
let arrows = NSBezierPath()
arrows.lineWidth = 58
arrows.lineCapStyle = .round
arrows.lineJoinStyle = .round
arrows.move(to: NSPoint(x: 280, y: 630))
arrows.line(to: NSPoint(x: 748, y: 630))
arrows.move(to: NSPoint(x: 630, y: 748))
arrows.line(to: NSPoint(x: 748, y: 630))
arrows.line(to: NSPoint(x: 630, y: 512))
arrows.move(to: NSPoint(x: 744, y: 394))
arrows.line(to: NSPoint(x: 276, y: 394))
arrows.move(to: NSPoint(x: 394, y: 512))
arrows.line(to: NSPoint(x: 276, y: 394))
arrows.line(to: NSPoint(x: 394, y: 276))
arrows.stroke()
image.unlockFocus()
let tiff = image.tiffRepresentation!
let representation = NSBitmapImageRep(data: tiff)!
try representation.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: destination))
