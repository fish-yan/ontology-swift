import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Assets.xcassets/AppIcon.appiconset")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
guard let context = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 4096,
    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
    throw NSError(domain: "DemoIcon", code: 1)
}
context.setFillColor(CGColor(red: 0.075, green: 0.35, blue: 0.95, alpha: 1))
context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
context.setStrokeColor(CGColor(gray: 1, alpha: 1))
context.setLineWidth(44)
context.setLineJoin(.round)
context.setLineCap(.round)
context.move(to: CGPoint(x: 512, y: 768))
for point in [CGPoint(x: 736, y: 640), CGPoint(x: 736, y: 384), CGPoint(x: 512, y: 256), CGPoint(x: 288, y: 384), CGPoint(x: 288, y: 640)] {
    context.addLine(to: point)
}
context.closePath()
context.move(to: CGPoint(x: 288, y: 640))
context.addLine(to: CGPoint(x: 512, y: 512))
context.addLine(to: CGPoint(x: 736, y: 640))
context.move(to: CGPoint(x: 512, y: 512))
context.addLine(to: CGPoint(x: 512, y: 256))
context.strokePath()
guard let image = context.makeImage(), let destination = CGImageDestinationCreateWithURL(
    folder.appendingPathComponent("AppIcon.png") as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    throw NSError(domain: "DemoIcon", code: 2)
}
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else { throw NSError(domain: "DemoIcon", code: 3) }
