// Makes the app icon from a square picture: rounded, with the margin and shadow of a Mac icon, in every size.
//   swift scripts/make-icon.swift icons/purist-icon-v1.png
import SwiftUI

let art = NSImage(contentsOfFile: CommandLine.arguments[1])!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
let set = "App/Purist/Assets.xcassets/AppIcon.appiconset"
try FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)

func png(_ size: Int) throws {
	let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
	c.interpolationQuality = .high
	// Apple's grid: an 824-point shape in a 1024-point square.
	let k = CGFloat(size) / 1024, box = CGRect(x: 100 * k, y: 100 * k, width: 824 * k, height: 824 * k)
	let shape = RoundedRectangle(cornerRadius: 185.4 * k, style: .continuous).path(in: box).cgPath
	c.saveGState()
	c.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 20 * k, color: CGColor(gray: 0, alpha: 0.3))
	c.addPath(shape)
	c.setFillColor(CGColor(gray: 0, alpha: 1))
	c.fillPath()
	c.restoreGState()
	c.addPath(shape)
	c.clip()
	c.draw(art, in: box)
	try NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(set)/\(size).png"))
}
for size in [16, 32, 64, 128, 256, 512, 1024] { try png(size) }

let images = [16, 32, 128, 256, 512].flatMap { p in [1, 2].map { "{\"idiom\":\"mac\",\"size\":\"\(p)x\(p)\",\"scale\":\"\($0)x\",\"filename\":\"\(p * $0).png\"}" } }
let info = "\"info\":{\"author\":\"xcode\",\"version\":1}"
try "{\"images\":[\(images.joined(separator: ","))],\(info)}\n".write(toFile: "\(set)/Contents.json", atomically: true, encoding: .utf8)
try "{\(info)}\n".write(toFile: "App/Purist/Assets.xcassets/Contents.json", atomically: true, encoding: .utf8)
