import Foundation

/// Détection du tempo réel d'un fichier MIDI à partir de ses notes.
///
/// Utile pour les MIDI convertis depuis de l'audio (transcriptions, sites de conversion) :
/// leur tempo est un tempo par défaut (souvent 120) sans rapport avec le morceau, et les notes
/// tombent entre les lignes de la grille. On retrouve le tempo (au centième de BPM) et le début
/// des mesures, pour que le BPM affiché, la grille, l'aimantation et l'export soient justes.
/// Le son n'est pas modifié.
enum MidiTempoDetector {

    struct Onset {
        let t: Double      // secondes
        let vel: Double    // 1…127
        let pitch: Int
    }

    struct Result {
        let bpm: Double
        let origin: Double     // instant (s) d'un premier temps de mesure, dans [0, durée d'une mesure)
        let alignment: Double  // part des attaques sur la grille à la double-croche (0…1)
    }

    /// Part des attaques à moins de 15 % d'une double-croche de la grille (`bpm`, décalage `offset`).
    static func alignment(_ onsets: [Onset], bpm: Double, offset: Double) -> Double {
        guard !onsets.isEmpty, bpm > 0 else { return 0 }
        let sp = 60 / bpm / 4
        var n = 0
        for o in onsets {
            let x = (o.t - offset) / sp
            if abs(x - x.rounded()) < 0.15 { n += 1 }
        }
        return Double(n) / Double(onsets.count)
    }

    /// Tempo probable et début des mesures. `nil` si trop peu de notes pour conclure.
    static func detect(_ onsets: [Onset]) -> Result? {
        guard onsets.count >= 16,
              let last = onsets.map(\.t).max(), let first = onsets.map(\.t).min(), last - first >= 6 else { return nil }

        // 1) Enveloppe d'attaques (pas de 10 ms) et autocorrélation : tempos candidats.
        let hop = 0.01
        var env = [Double](repeating: 0, count: Int(last / hop) + 3)
        for o in onsets where o.t >= 0 { env[Int(o.t / hop)] += o.vel / 127 }
        let kernel = [0.25, 0.5, 1, 0.5, 0.25]
        var smooth = [Double](repeating: 0, count: env.count)
        for i in env.indices {
            var s = 0.0
            for (k, w) in kernel.enumerated() {
                let j = i + k - 2
                if j >= 0 && j < env.count { s += env[j] * w }
            }
            smooth[i] = s
        }
        let mean = smooth.reduce(0, +) / Double(smooth.count)
        for i in smooth.indices { smooth[i] -= mean }
        let maxLag = min(420, smooth.count - 2)
        guard maxLag > 40 else { return nil }
        var ac = [Double](repeating: 0, count: maxLag + 1)
        smooth.withUnsafeBufferPointer { e in
            for lag in 0...maxLag {
                var s = 0.0
                for i in 0..<(e.count - lag) { s += e[i] * e[i + lag] }
                ac[lag] = s
            }
        }
        func acAt(_ x: Double) -> Double {
            let i = Int(x), f = x - Double(i)
            guard i + 1 <= maxLag else { return 0 }
            return ac[i] * (1 - f) + ac[i + 1] * f
        }
        var bpms: [Double] = []
        var scores: [Double] = []
        var b = 60.0
        while b <= 200.0001 {
            let lag = 60 / b / hop
            let s = acAt(lag) + 0.5 * acAt(2 * lag) + 0.5 * acAt(4 * lag)
            let prior = exp(-0.5 * pow(log2(b / 110), 2))     // léger a priori autour de 110 BPM
            bpms.append(b); scores.append(s * prior)
            b += 0.5
        }
        var peaks: [Int] = []
        for i in 1..<(scores.count - 1) where scores[i] > 0 && scores[i] >= scores[i - 1] && scores[i] >= scores[i + 1] {
            peaks.append(i)
        }
        peaks.sort { scores[$0] > scores[$1] }
        var candidates: Set<Double> = []
        for i in peaks.prefix(3) {
            for r in [1, 2, 0.5, 1.5, 2.0 / 3, 4.0 / 3, 0.75] {
                let c = bpms[i] * r
                if c >= 60 && c <= 200 { candidates.insert((c * 100).rounded() / 100) }
            }
        }
        guard !candidates.isEmpty else { return nil }

        // 2) Affinage au centième de BPM : cohérence de phase des attaques sur la double-croche
        //    (pas de 0,05 puis de 0,005 BPM ; au plus 2000 attaques réparties sur le morceau).
        let sample: [Onset] = onsets.count <= 2000 ? onsets
            : stride(from: 0, to: onsets.count, by: max(1, onsets.count / 2000)).map { onsets[$0] }
        func coherence(_ x: Double) -> (r: Double, re: Double, im: Double) {
            let w = 2 * Double.pi / (60 / x / 4)
            var re = 0.0, im = 0.0
            for o in sample { re += cos(w * o.t); im += sin(w * o.t) }
            return (hypot(re, im), re, im)
        }
        var refined: [(bpm: Double, r: Double, offset: Double)] = []
        for c in candidates.sorted() {
            var bestR = -1.0, bestB = c, bestRe = 0.0, bestIm = 0.0
            for (lo, hi, step) in [(c * 0.985, c * 1.015, 0.05), (-0.06, 0.06, 0.005)] {
                let base = step == 0.05 ? 0 : bestB
                var x = base + lo
                while x <= base + hi + 1e-9 {
                    let h = coherence(x)
                    if h.r > bestR { bestR = h.r; bestB = x; bestRe = h.re; bestIm = h.im }
                    x += step
                }
            }
            let sp = 60 / bestB / 4
            var off = atan2(bestIm, bestRe) / (2 * Double.pi) * sp
            off = off.truncatingRemainder(dividingBy: sp); if off < 0 { off += sp }
            refined.append((bestB, bestR, off))
        }
        // Tempos quasi identiques (< 2 %) : on garde le plus cohérent.
        var distinct: [(bpm: Double, r: Double, offset: Double)] = []
        for x in refined.sorted(by: { $0.r > $1.r }) where !distinct.contains(where: { abs($0.bpm / x.bpm - 1) < 0.02 }) {
            distinct.append(x)
        }
        // Entre tempos différents (double, moitié, 3/2…) : le mieux aligné sur sa grille ;
        // à alignement voisin, le plus proche de 110 BPM.
        var best: (align: Double, bpm: Double, offset: Double)?
        for x in distinct {
            let a = alignment(sample, bpm: x.bpm, offset: x.offset)
            if let cur = best {
                let closer = abs(log2(x.bpm / 110)) < abs(log2(cur.bpm / 110))
                if a > cur.align + 0.03 || (abs(a - cur.align) <= 0.03 && closer) { best = (a, x.bpm, x.offset) }
            } else {
                best = (a, x.bpm, x.offset)
            }
        }
        guard let found = best else { return nil }

        // 3) Position des temps (parmi les 4 double-croches) puis des mesures (parmi les 4 temps) :
        //    là où tombent le plus d'attaques fortes, les notes graves comptant double.
        let beat = 60 / found.bpm, sp = beat / 4, bar = 4 * beat
        func weight(_ o: Onset) -> Double { o.vel * (o.pitch < 55 ? 2 : 1) }
        func support(_ origin: Double, period: Double, tol: Double) -> Double {
            var s = 0.0
            for o in onsets {
                let x = (o.t - origin) / period
                if abs(x - x.rounded()) < tol { s += weight(o) }
            }
            return s
        }
        let beatOff = (0..<4).map { found.offset + Double($0) * sp }
            .max { support($0, period: beat, tol: 0.1) < support($1, period: beat, tol: 0.1) } ?? found.offset
        var origin = (0..<4).map { beatOff + Double($0) * beat }
            .max { support($0, period: bar, tol: 0.03) < support($1, period: bar, tol: 0.03) } ?? beatOff
        origin = origin.truncatingRemainder(dividingBy: bar); if origin < 0 { origin += bar }
        return Result(bpm: (found.bpm * 100).rounded() / 100, origin: origin, alignment: found.align)
    }

    /// Faut-il remplacer le tempo du fichier par le tempo détecté ? Oui seulement si le fichier
    /// a un tempo constant sur lequel ses notes ne tombent pas, et que le tempo détecté aligne
    /// nettement mieux les notes. Les MIDI faits dans un DAW (notes sur leur grille) sont gardés.
    static func shouldReplace(fileTempo: TempoMap, onsets: [Onset], detected: Result) -> Bool {
        guard !fileTempo.isVariable else { return false }
        let fileAlign = alignment(onsets, bpm: fileTempo.initialBPM, offset: 0)
        return fileAlign < 0.5 && detected.alignment >= max(0.4, fileAlign + 0.15)
    }
}
