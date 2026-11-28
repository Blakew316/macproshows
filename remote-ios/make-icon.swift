// The Remote's iPhone icon: Woodruff's emblem as an Apple Watch's Night Mode draws it (red light on black), so it isn't mistaken for Woodruff's own. Made on the
// Mac Studio by build.sh from the Mac app's icon: cropped to the icon's square (iOS rounds the corners itself), its
// light mapped from black to red, its dark ground pressed to black.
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
let red = crop.applyingFilter("CIGammaAdjust", parameters: ["inputPower": 1.9])
    .applyingFilter("CIFalseColor", parameters: ["inputColor0": CIColor(red: 0, green: 0, blue: 0),
                                                "inputColor1": CIColor(red: 1.0, green: 0.10, blue: 0.06)])
let ground = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: red.extent)
let out = red.composited(over: ground).transformed(by: CGAffineTransform(scaleX: 1024 / body, y: 1024 / body))
guard let cg = CIContext().createCGImage(out, from: CGRect(x: 0, y: 0, width: 1024, height: 1024)) else { exit(1) }
try! NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
