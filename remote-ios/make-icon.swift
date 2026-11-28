// The Remote's iPhone icon: Woodruff's emblem turned hot rod red, so it isn't mistaken for Woodruff's own. Made on the
// Mac Studio by build.sh from the Mac app's icon: cropped to the icon's square (iOS rounds the corners itself), the hue
// turned, on a solid dark ground (no see-through corners).
// xcrun swift make-icon.swift <in.png> <out.png>
import AppKit
import CoreImage

let args = CommandLine.arguments
guard args.count == 3, let input = CIImage(contentsOf: URL(fileURLWithPath: args[1])) else { exit(1) }
let size = input.extent.width
// The Mac icon's rounded square takes 824 of its 1024.
let body = size * 824 / 1024
let crop = input.cropped(to: CGRect(x: (size - body) / 2, y: (size - body) / 2, width: body, height: body))
    .transformed(by: CGAffineTransform(translationX: -(size - body) / 2, y: -(size - body) / 2))
let red = crop.applyingFilter("CIHueAdjust", parameters: [kCIInputAngleKey: 2.72])
    .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.45, kCIInputBrightnessKey: 0.0, kCIInputContrastKey: 1.08])
let ground = CIImage(color: CIColor(red: 0.09, green: 0.015, blue: 0.02)).cropped(to: red.extent)
let out = red.composited(over: ground).transformed(by: CGAffineTransform(scaleX: 1024 / body, y: 1024 / body))
let ctx = CIContext()
guard let cg = ctx.createCGImage(out, from: CGRect(x: 0, y: 0, width: 1024, height: 1024)) else { exit(1) }
let rep = NSBitmapImageRep(cgImage: cg)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
