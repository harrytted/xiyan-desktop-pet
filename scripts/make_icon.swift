import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func color(_ hex: UInt32) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func render(size: Int, destination: URL) {
    guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { fatalError("Unable to create icon context") }
    ctx.translateBy(x: 0, y: CGFloat(size))
    ctx.scaleBy(x: CGFloat(size) / 256, y: -CGFloat(size) / 256)
    func rounded(_ rect: CGRect, radius: CGFloat, fill: UInt32) {
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.setFillColor(color(fill))
        ctx.fillPath()
    }

    rounded(CGRect(x: 11, y: 11, width: 234, height: 234), radius: 54, fill: 0xeff1e1)
    rounded(CGRect(x: 39, y: 74, width: 178, height: 118), radius: 25, fill: 0x9aa78e)
    rounded(CGRect(x: 39, y: 65, width: 178, height: 117), radius: 25, fill: 0x40574c)
    for row in 0..<2 {
        for column in 0..<4 {
            let x = 61 + CGFloat(column) * 37
            let y = 86 + CGFloat(row) * 29
            rounded(CGRect(x: x, y: y, width: 22, height: 18), radius: 5, fill: 0xe8edda)
        }
    }
    rounded(CGRect(x: 85, y: 144, width: 88, height: 17), radius: 5, fill: 0xe8edda)
    guard let image = ctx.makeImage(),
          let output = CGImageDestinationCreateWithURL(destination as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { fatalError("Unable to encode icon") }
    CGImageDestinationAddImage(output, image, nil)
    precondition(CGImageDestinationFinalize(output))
}

for nominalSize in [16, 32, 128, 256, 512] {
    for ratio in [1, 2] {
        let suffix = ratio == 2 ? "@2x" : ""
        render(size: nominalSize * ratio, destination: folder.appendingPathComponent("icon_\(nominalSize)x\(nominalSize)\(suffix).png"))
    }
}
