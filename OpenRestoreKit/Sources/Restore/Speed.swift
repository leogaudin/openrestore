import Foundation

/// How long a tile takes on this Mac: the catalogue's guess until a photo has been restored, then what was seen.
enum Speed {
    private static func key(_ model: Model) -> String { "secondsPerTile." + model.id }

    static func secondsPerTile(_ model: Model) -> Double {
        let learned = UserDefaults.standard.double(forKey: key(model))
        return learned > 0 ? learned : model.secondsPerTile
    }

    /// Each photo counts for half, so the estimate follows the Mac without jumping about.
    static func learn(_ model: Model, work: Double, took time: Duration) {
        let seen = time / .seconds(work)
        let before = UserDefaults.standard.double(forKey: key(model))
        UserDefaults.standard.set(before > 0 ? (before + seen) / 2 : seen, forKey: key(model))
    }
}
