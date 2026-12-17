// A development tool, not the product.
import Foundation
import Kandinsky
import Models
import Pipeline

let arguments = CommandLine.arguments.dropFirst().map { $0 }
guard arguments.count >= 3 else {
    print("""
    usage: openrestore-cli <model> <photo> <result> [creativity] [transformer file]
    <model> is the Real-ESRGAN .mlpackage, or the folder holding the Kandinsky weights.
    """)
    exit(64)
}
let start = Date()
let model = URL(fileURLWithPath: arguments[0])
let photo = try Photo(contentsOf: URL(fileURLWithPath: arguments[1]))
let result: RGBImage
if model.pathExtension == "mlpackage" {
    result = try await FastUpscaler(package: model).upscale(photo.image)
} else {
    let creativity = arguments.count > 3 ? Int(arguments[3]) ?? 0 : 0
    let transformer = arguments.count > 4 ? arguments[4] : "transformer-mlx-q4-convrot.safetensors"
    result = try KandinskyUpscaler(folder: model, transformer: transformer)
        .upscale(photo.image, creativity: creativity)
}
try photo.write(result, to: URL(fileURLWithPath: arguments[2]))
print(String(format: "%d×%d in %.1f s", result.width, result.height, Date().timeIntervalSince(start)))
