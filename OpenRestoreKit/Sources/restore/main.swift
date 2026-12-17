// A development tool, not the product: restore <model.mlpackage> <photo> <result> [scale]
import Foundation
import Models
import Pipeline

let arguments = CommandLine.arguments.dropFirst().map { $0 }
guard arguments.count >= 3 else {
    print("usage: restore <model.mlpackage> <photo> <result> [scale]")
    exit(64)
}
let scale = arguments.count > 3 ? Int(arguments[3]) ?? 4 : 4
let start = Date()
let model = try await FastUpscaler(package: URL(fileURLWithPath: arguments[0]))
let photo = try Photo(contentsOf: URL(fileURLWithPath: arguments[1]))
let size = OutputSize.times(scale).pixels(width: photo.image.width, height: photo.image.height, isPro: true)
let result = try model.upscale(photo.image).resized(width: size.width, height: size.height)
try photo.write(result, to: URL(fileURLWithPath: arguments[2]))
print(String(format: "%d×%d in %.1f s", size.width, size.height, Date().timeIntervalSince(start)))
