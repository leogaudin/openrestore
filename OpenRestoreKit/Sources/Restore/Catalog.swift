import Foundation

/// A file of a model, on Hugging Face at a fixed revision.
public struct ModelFile: Sendable, Equatable {
    public let repository: String
    public let revision: String
    public let path: String
    public let bytes: Int64
    public let sha256: String

    var url: URL { URL(string: "https://huggingface.co/\(repository)/resolve/\(revision)/\(path)")! }
    /// Where it goes inside the models folder.
    var location: String { repository.split(separator: "/").last! + "/" + path }
}

/// A model the app offers, in one quantization.
public struct Model: Sendable, Identifiable, Equatable {
    public enum Engine: Sendable, Equatable {
        /// The transformer's file name.
        case kandinsky(transformer: String)
        /// The Core ML package's folder name.
        case realESRGAN(package: String)
    }

    public let id: String
    public let name: String
    public let detail: String
    public let engine: Engine
    public let files: [ModelFile]

    public var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
    /// Whether the Creativity setting applies.
    public var hasCreativity: Bool { if case .kandinsky = engine { true } else { false } }
}

extension Model {
    private static func kandinskyFile(_ path: String, _ bytes: Int64, _ sha256: String) -> ModelFile {
        ModelFile(repository: "leogaudin/kandinsky-imagesr-2.0-4bit-mlx",
                  revision: "a50582d176692f5ae4a119be1236aeb5f4fcdaf8", path: path, bytes: bytes, sha256: sha256)
    }

    private static func fastFile(_ path: String, _ bytes: Int64, _ sha256: String) -> ModelFile {
        ModelFile(repository: "leogaudin/real-esrgan-x4plus-coreml",
                  revision: "57b2c9ee1238ddd484eb9385a1cf84d91f34ce22",
                  path: "RealESRGAN-x4plus.mlpackage/" + path, bytes: bytes, sha256: sha256)
    }

    private static func kandinsky(_ id: String, _ name: String, _ detail: String, _ bytes: Int64,
                                  _ sha256: String, file: String) -> Model {
        let autoencoder = kandinskyFile("flux1-schnell-vae.safetensors", 167_666_902,
                                        "f5b59a26851551b67ae1fe58d32e76486e1e812def4696a4bea97f16604d40a3")
        return Model(id: id, name: name, detail: detail, engine: .kandinsky(transformer: file),
                     files: [kandinskyFile(file, bytes, sha256), autoencoder])
    }

    public static let recommended = kandinsky(
        "kandinsky-q4", "Kandinsky, 4-bit", "Recommended. Restores faces.", 2_277_531_192,
        "c969cd834be03ad71216d114c611f2c344c65c65bba2fd0169ca48d6e2bfb4ce",
        file: "transformer-mlx-q4-convrot.safetensors")

    public static let all: [Model] = [
        recommended,
        kandinsky("kandinsky-q3q4", "Kandinsky, 3 and 4-bit", "A smaller download. Experimental.", 1_949_850_960,
                  "0803a050f71f5aec79e612b2805ecb61248e5ad4a33ed3b931be013215dba046",
                  file: "transformer-mlx-q3q4-mixed-convrot.safetensors"),
        kandinsky("kandinsky-q3", "Kandinsky, 3-bit", "The smallest Kandinsky. Experimental.", 1_786_010_806,
                  "f43acaf106284cf05952f1e9d1b4916e013081bc8d519d84db205eb43acefe5c",
                  file: "transformer-mlx-q3-convrot.safetensors"),
        Model(id: "real-esrgan", name: "Real-ESRGAN",
              detail: "Seconds a photo. Best without faces: it can make them waxy.",
              engine: .realESRGAN(package: "RealESRGAN-x4plus.mlpackage"),
              files: [
                  fastFile("Data/com.apple.CoreML/model.mlmodel", 671_316,
                           "f0776c5422ee8ba7dfdc355114b70190d7633277209dc53984df92f569a1d343"),
                  fastFile("Data/com.apple.CoreML/weights/weight.bin", 33_440_896,
                           "b0771b2a3874414cc1bc409300447a3398f8096fd92515b27f348d1137c6db3e"),
                  fastFile("Manifest.json", 617, "b166ee9c0f8b55429957193d164f89da4d1b6b2aee95a57f39ec0236fb785cd4"),
              ]),
    ]
}
