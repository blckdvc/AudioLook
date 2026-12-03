import Foundation

/// Lecture au même volume : chaque échantillon est ramené à un même niveau perçu, pour comparer
/// des sons sans être trompé par le plus fort (biais de volume).
///
/// Niveau mesuré : moyenne quadratique (RMS) des passages audibles, par blocs de 50 ms, après un
/// passe-haut doux (le grave pèse moins à l'oreille). Les blocs plus bas que 20 dB sous le bloc le
/// plus fort sont ignorés : un one-shot court ou une boucle avec des silences n'est pas surévalué.
/// Un gain qui monte s'arrête avant que la crête dépasse −1 dBFS (jamais de saturation).
enum LoudnessMatch {
    /// Niveau visé (dBFS RMS) : celui d'un échantillon déjà « fort », mais avec de la marge.
    static let targetDB: Float = -14
    static let maxBoostDB: Float = 18
    static let maxCutDB: Float = -24
    static let peakCeiling: Float = 0.891          // −1 dBFS

    /// Gain linéaire à appliquer (1 = inchangé).
    static func gain(frames: [[Float]], sampleRate: Double) -> Float {
        let ch = frames.count
        guard ch > 0, let n = frames.first?.count, n > 0, sampleRate > 0 else { return 1 }

        // passe-haut 1er ordre ~150 Hz sur le mono, puis énergie par blocs de 50 ms
        let block = max(1, Int(sampleRate * 0.05))
        let a = Float(exp(-2 * Double.pi * 150 / sampleRate))
        var prevIn: Float = 0, prevOut: Float = 0
        var energies: [Float] = []; energies.reserveCapacity(n / block + 1)
        var acc: Float = 0, count = 0
        var peak: Float = 0
        for i in 0..<n {
            var s: Float = 0
            for c in 0..<ch {
                let v = frames[c][i]
                s += v
                let m = abs(v); if m > peak { peak = m }
            }
            s /= Float(ch)
            let hp = a * (prevOut + s - prevIn)
            prevIn = s; prevOut = hp
            acc += hp * hp; count += 1
            if count == block { energies.append(acc / Float(count)); acc = 0; count = 0 }
        }
        if count > block / 4 { energies.append(acc / Float(count)) }
        guard peak > 1e-5, let loudest = energies.max(), loudest > 1e-10 else { return 1 }

        let gate = loudest * 0.01                       // −20 dB sous le bloc le plus fort
        let kept = energies.filter { $0 >= gate }
        let mean = kept.reduce(0, +) / Float(max(1, kept.count))
        let levelDB = 10 * log10(max(mean, 1e-12))
        let wantDB = max(maxCutDB, min(maxBoostDB, targetDB - levelDB))
        var g = pow(10, wantDB / 20)
        // un gain qui monte ne pousse jamais la crête au-dessus de −1 dBFS (une baisse est toujours sûre)
        if g > 1, peak * g > peakCeiling { g = max(1, peakCeiling / peak) }
        return g
    }

    /// Gain en dB, arrondi au dixième, pour l'affichage.
    static func dB(_ gain: Float) -> Float { (20 * log10(max(gain, 1e-6)) * 10).rounded() / 10 }
}
