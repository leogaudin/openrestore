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
        /// SeedVR2 7B, quantized to this many bits.
        case seedvr2(bits: Int)
        /// The Core ML package's folder name.
        case realESRGAN(package: String)
    }

    public let id: String
    public let name: String
    public let detail: String
    public let engine: Engine
    public let files: [ModelFile]

    public var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
    /// Roughly how long one 256-pixel tile takes on an 8 GB Apple silicon Mac, the slowest the app supports.
    public var secondsPerTile: Double {
        switch engine {
        case .kandinsky: 45
        case .seedvr2: 70
        case .realESRGAN: 2
        }
    }

    /// Variants kept out of the way: smaller downloads that give up some likeness.
    public var isExperimental: Bool { id == "kandinsky-q3q4" || id == "kandinsky-q3" }

    /// What to know about running it on a Mac with this much memory; nil when there is nothing to say.
    public func memoryAdvice(memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> String? {
        guard case .seedvr2 = engine, memory < 16 << 30 else { return nil }
        let size = Int64(memory).formatted(.byteCount(style: .memory))
        return String(localized: "This Mac has \(size) of memory. It works, but slowly, and other apps may slow down too. 16 GB is better.")
    }

    /// Whether the Creativity setting applies.
    public var hasCreativity: Bool { if case .kandinsky = engine { true } else { false } }
}

extension Model {
    private static func kandinskyFile(_ path: String, _ bytes: Int64, _ sha256: String) -> ModelFile {
        ModelFile(repository: "leogaudin/kandinsky-imagesr-2.0-4bit-mlx",
                  revision: "a50582d176692f5ae4a119be1236aeb5f4fcdaf8", path: path, bytes: bytes, sha256: sha256)
    }

    private static func seedvr2File(_ path: String, _ bytes: Int64, _ sha256: String) -> ModelFile {
        ModelFile(repository: "leogaudin/seedvr2-7b-4bit-mlx", revision: "a76040d7bb0a6634660093596921ec7ba0f3d83e", path: path, bytes: bytes,
                  sha256: sha256)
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
        "kandinsky-q4", "Kandinsky", String(localized: "Recommended. Restores faces and fine detail."), 2_277_531_192,
        "c969cd834be03ad71216d114c611f2c344c65c65bba2fd0169ca48d6e2bfb4ce",
        file: "transformer-mlx-q4-convrot.safetensors")

    public static let seedvr2 = Model(
        id: "seedvr2-q4", name: "SeedVR2 7B",
        detail: String(localized: "Sharp, natural faces. Slower and bigger than Kandinsky, and weaker on low-quality photos."),
        engine: .seedvr2(bits: 4),
        files: [
            seedvr2File("transformer/0.safetensors", 2_130_692_977,
                        "ac398fa0983edca076627fd4dc8bb13cd9ea4094c60d56ca3b852b31f83a31ff"),
            seedvr2File("transformer/1.safetensors", 2_147_202_171,
                        "2773096ae8d324c69f8816789221e9344c06c8951bf6a3db049347b1d22c8759"),
            seedvr2File("transformer/2.safetensors", 361_536_118,
                        "a520462eac3e3a3711db5aac0340093e501ebaaaddb6afe284f7d8ecdad6e9df"),
            seedvr2File("vae/0.safetensors", 498_312_006,
                        "df03120c5c02d862dd0b78c42cc58b9dce3c7b28252ac9604e7544ddcd14e37c"),
            seedvr2File("pos_emb.safetensors", 594_008,
                        "d2e06cadb10f1f149b5aa781185b250eb60f0e64327f12efd17886cecc9c2984"),
        ])

    /// The small, fast one.
    public static let quick = Model(
        id: "real-esrgan", name: "Real-ESRGAN",
        detail: String(localized: "Seconds a photo. Best without faces: it can make them waxy."),
        engine: .realESRGAN(package: "RealESRGAN-x4plus.mlpackage"),
        files: [
            fastFile("Data/com.apple.CoreML/model.mlmodel", 671_316,
                     "f0776c5422ee8ba7dfdc355114b70190d7633277209dc53984df92f569a1d343"),
            fastFile("Data/com.apple.CoreML/weights/weight.bin", 33_440_896,
                     "b0771b2a3874414cc1bc409300447a3398f8096fd92515b27f348d1137c6db3e"),
            fastFile("Manifest.json", 617, "b166ee9c0f8b55429957193d164f89da4d1b6b2aee95a57f39ec0236fb785cd4"),
        ])

    public static let all: [Model] = [
        recommended,
        seedvr2,
        kandinsky("kandinsky-q3q4", String(localized: "Kandinsky, compact"), String(localized: "Stored in fewer bits: a third of a gigabyte smaller. Portraits come out the same; small faces in a group can change, with glasses that weren't there."), 1_949_850_960,
                  "0803a050f71f5aec79e612b2805ecb61248e5ad4a33ed3b931be013215dba046",
                  file: "transformer-mlx-q3q4-mixed-convrot.safetensors"),
        kandinsky("kandinsky-q3", String(localized: "Kandinsky, smallest"), String(localized: "Stored in even fewer bits: half a gigabyte smaller. Small faces and low-quality photos lose more likeness."), 1_786_010_806,
                  "f43acaf106284cf05952f1e9d1b4916e013081bc8d519d84db205eb43acefe5c",
                  file: "transformer-mlx-q3-convrot.safetensors"),
        quick,
    ]
}
