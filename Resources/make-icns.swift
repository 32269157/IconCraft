import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
let srcURL = URL(fileURLWithPath: args[1])
let outURL = URL(fileURLWithPath: args[2])
guard let src = CGImageSourceCreateWithURL(srcURL as CFURL, nil),
      let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { fatalError("cannot read source") }
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func pngData(_ side: Int) -> Data {
    let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: side, height: side))
    let out = ctx.makeImage()!
    let data = NSMutableData()
    let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, out, nil)
    CGImageDestinationFinalize(dest)
    return data as Data
}

let entries: [(String, Int)] = [("icp4", 16), ("icp5", 32), ("icp6", 64), ("ic07", 128), ("ic08", 256), ("ic09", 512), ("ic10", 1024),
                                ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512)]
var body = Data()
for (type, side) in entries {
    let png = pngData(side)
    body.append(type.data(using: .ascii)!)
    var len = UInt32(png.count + 8).bigEndian
    body.append(Data(bytes: &len, count: 4))
    body.append(png)
}
var header = Data("icns".utf8)
var total = UInt32(body.count + 8).bigEndian
header.append(Data(bytes: &total, count: 4))
try (header + body).write(to: outURL)
print("wrote \(outURL.path) \(header.count + body.count) bytes")
