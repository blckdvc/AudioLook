import Foundation

/// Indications lues dans le nom d'un échantillon : tempo (« 112 BPM », « 120bpm ») et tonalité
/// (« Dm », « F#min », « Bb », « C major »). Les banques de sons les écrivent presque toujours
/// dans le nom ; elles sont plus fiables que la détection pour le tempo.
enum SampleHints {

    /// Tempo écrit dans le nom, seulement s'il est accompagné de « bpm » (un nombre seul est trop ambigu).
    static func bpm(fromName name: String) -> Double? {
        let s = name.lowercased()
        let patterns = [#"(?<![0-9.])([0-9]{2,3}(?:[.,][0-9]{1,2})?)[ _\-]*bpm"#,   // « 112 BPM », « 120bpm », « 87_bpm »
                        #"bpm[ _\-]*([0-9]{2,3}(?:[.,][0-9]{1,2})?)(?![0-9])"#]       // « BPM120 », « bpm_90 »
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p),
                  let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
                  let r = Range(m.range(at: 1), in: s),
                  let v = Double(s[r].replacingOccurrences(of: ",", with: ".")),
                  (40...300).contains(v) else { continue }
            return v
        }
        return nil
    }

    /// Tonalité : note (0 = C … 11 = B) et mode mineur.
    struct Key: Equatable {
        var pitchClass: Int
        var minor: Bool

        private static let sharps = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        private static let flats = ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"]

        /// Nom usuel (« Dm », « Bb », « F#m ») : bémols pour les tonalités qui en prennent.
        var name: String {
            let flatMajor: Set<Int> = [1, 3, 5, 8, 10]          // Db Eb F Ab Bb
            let flatMinor: Set<Int> = [0, 2, 5, 7, 10]          // Cm Dm Fm Gm Bbm
            let useFlats = minor ? flatMinor.contains(pitchClass) : flatMajor.contains(pitchClass)
            return (useFlats ? Self.flats : Self.sharps)[pitchClass] + (minor ? "m" : "")
        }

        /// La même tonalité transposée de `semitones` demi-tons.
        func transposed(_ semitones: Int) -> Key {
            Key(pitchClass: ((pitchClass + semitones) % 12 + 12) % 12, minor: minor)
        }
    }

    /// Tonalité écrite dans le nom. Une lettre seule (« A », « B ») n'est pas retenue : trop souvent
    /// un nom de prise ou de variante. Il faut un dièse, un bémol ou un mode (m, min, maj, major…).
    static func key(fromName name: String) -> Key? {
        // mots séparés par espaces, tirets, soulignés, points, parenthèses
        let tokens = name.split(whereSeparator: { " _-.()[]{},".contains($0) }).map(String.init)
        var i = tokens.count - 1
        // on part de la fin : la tonalité suit en général le tempo, en fin de nom
        while i >= 0 {
            var t = tokens[i]
            // « C major » / « A minor » en deux mots
            if i + 1 < tokens.count {
                let next = tokens[i + 1].lowercased()
                if ["major", "minor", "maj", "min", "dur", "moll"].contains(next), t.count <= 2 { t += next }
            }
            if let k = parseKeyToken(t) { return k }
            i -= 1
        }
        return nil
    }

    private static let minorModes: Set<String> = ["m", "min", "minor", "moll"]
    private static let majorModes: Set<String> = ["maj", "major", "dur"]

    private static func parseKeyToken(_ raw: String) -> Key? {
        let t = raw.replacingOccurrences(of: "♯", with: "#").replacingOccurrences(of: "♭", with: "b")
        guard let first = t.first, "ABCDEFG".contains(first) else { return nil }   // majuscule obligatoire
        let base: [Character: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
        var pc = base[first]!
        var rest = String(t.dropFirst())
        var accidental = false
        let isMode = { (m: String) in m.isEmpty || m == "M" || Self.minorModes.contains(m.lowercased()) || Self.majorModes.contains(m.lowercased()) }
        if rest.hasPrefix("#") {
            pc += 1; rest.removeFirst(); accidental = true
        } else if rest.hasPrefix("b"), isMode(String(rest.dropFirst())) {
            // « Bb », « Ebm », « Abmin » : bémol (mais pas « Bass », « Bbass »…)
            pc -= 1; rest.removeFirst(); accidental = true
        }
        let minor: Bool
        if rest.isEmpty {
            guard accidental else { return nil }              // une lettre seule ne suffit pas
            minor = false
        } else if rest == "M" {
            minor = false                                     // « CM » = majeur (notation courante)
        } else if minorModes.contains(rest.lowercased()) {
            minor = true
        } else if majorModes.contains(rest.lowercased()) {
            minor = false
        } else {
            return nil
        }
        return Key(pitchClass: (pc + 12) % 12, minor: minor)
    }
}
