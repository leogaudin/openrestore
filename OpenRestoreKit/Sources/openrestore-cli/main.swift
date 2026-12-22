// A development tool, not the product.
import Foundation
import Kandinsky
import Models
import Pipeline
import SeedVR2

let arguments = CommandLine.arguments.dropFirst().map { $0 }
guard arguments.count >= 3 else {
    print("""
    usage: openrestore-cli <model> <photo> <result> [creativity] [transformer file]
    SCALE=2 in the environment asks for another size than 4×.
    <model> is the Real-ESRGAN .mlpackage, the folder holding the Kandinsky weights, or the SeedVR2 folder.
    """)
    exit(64)
}
let start = Date()
let model = URL(fileURLWithPath: arguments[0])
let photo = try Photo(contentsOf: URL(fileURLWithPath: arguments[1]))
let scale = ProcessInfo.processInfo.environment["SCALE"].flatMap(Int.init) ?? 4
let size = PixelSize(width: photo.image.width * scale, height: photo.image.height * scale)
let result: RGBImage
if model.pathExtension == "mlpackage" {
    result = try await FastUpscaler(package: model).upscale(photo.image, to: size)
} else if FileManager.default.fileExists(atPath: model.appendingPathComponent("pos_emb.safetensors").path) {
    // SeedVR2: the fourth argument is the number of steps; without it, one, and four where one leaves a grid.
    let steps = arguments.count > 3 ? Int(arguments[3]) : nil
    result = try SeedVR2Upscaler(folder: model).upscale(photo.image, to: size, steps: steps)
} else {
    let creativity = arguments.count > 3 ? Int(arguments[3]) ?? 0 : 0
    let transformer = arguments.count > 4 ? arguments[4] : "transformer-mlx-q4-convrot.safetensors"
    result = try KandinskyUpscaler(folder: model, transformer: transformer)
        .upscale(photo.image, to: size, creativity: creativity)
}
try photo.write(result, to: URL(fileURLWithPath: arguments[2]))
print(String(format: "%d×%d in %.1f s", result.width, result.height, Date().timeIntervalSince(start)))
