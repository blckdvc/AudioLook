import Foundation

// MARK: - Chunks WAV / AIFF

/// Lit les métadonnées rangées dans les chunks des WAV (bext, iXML, LIST/INFO) et des AIFF
/// (NAME, AUTH, ANNO, (c) ), sans charger l'audio : on saute d'un en-tête de chunk à l'autre.
enum ChunkTags {
    static func read(_ url: URL) -> [String: String] {
        guard let h = try? FileHandle(forReadingFrom: url) else { return [:] }
        defer { try? h.close() }
        guard let head = try? h.read(upToCount: 12), head.count == 12 else { return [:] }
        let form = String(decoding: head.prefix(4), as: UTF8.self)
        let kind = String(decoding: head.suffix(4), as: UTF8.self)
        var out: [String: String] = [:]
        if (form == "RIFF" || form == "RF64" || form == "BW64") && kind == "WAVE" {
            walk(h, bigEndian: false) { id, data in
                switch id {
                case "bext": parseBext(data, into: &out)
                case "LIST": parseInfo(data, into: &out)
                case "iXML": parseIXML(data, into: &out)
                default: break
                }
            }
        } else if form == "FORM" && (kind == "AIFF" || kind == "AIFC") {
            walk(h, bigEndian: true) { id, data in
                let v = text(data)
                switch id {
                case "NAME": out["title"] = v
                case "AUTH": out["originator"] = v
                case "(c) ": out["copyright"] = v
                case "ANNO": out["comments"] = [out["comments"], v].compactMap { $0 }.joined(separator: "\n")
                default: break
                }
            }
        }
        return out.filter { !$0.value.isEmpty }
    }

    private static let wanted: Set<String> = ["bext", "LIST", "iXML", "NAME", "AUTH", "(c) ", "ANNO"]

    /// Parcourt les chunks ; ne lit le contenu que des chunks utiles (64 Ko au plus).
    private static func walk(_ h: FileHandle, bigEndian: Bool, _ body: (String, Data) -> Void) {
        var offset: UInt64 = 12
        for _ in 0..<256 {
            try? h.seek(toOffset: offset)
            guard let hd = try? h.read(upToCount: 8), hd.count == 8 else { return }
            let id = String(decoding: hd.prefix(4), as: UTF8.self)
            let b = [UInt8](hd.suffix(4))
            let size = bigEndian
                ? UInt64(b[0]) << 24 | UInt64(b[1]) << 16 | UInt64(b[2]) << 8 | UInt64(b[3])
                : UInt64(b[3]) << 24 | UInt64(b[2]) << 16 | UInt64(b[1]) << 8 | UInt64(b[0])
            if size == 0xFFFF_FFFF { return }            // RF64 : taille réelle ailleurs, on s'arrête là
            if wanted.contains(id), let data = try? h.read(upToCount: Int(min(size, 65_536))) { body(id, data) }
            offset += 8 + size + (size & 1)              // les chunks sont alignés sur 2 octets
        }
    }

    /// Texte d'un champ à taille fixe : coupé au premier zéro, UTF-8 sinon Latin-1.
    static func text(_ d: Data) -> String {
        let bytes = d.prefix { $0 != 0 }
        let s = String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: .isoLatin1) ?? ""
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static func field(_ d: Data, _ from: Int, _ len: Int) -> String {
        guard d.count >= from + len else { return d.count > from ? text(d.subdata(in: d.startIndex + from ..< d.endIndex)) : "" }
        return text(d.subdata(in: d.startIndex + from ..< d.startIndex + from + len))
    }

    /// Broadcast Wave : description (256), auteur (32), référence (32), date (10), heure (8).
    static func parseBext(_ d: Data, into out: inout [String: String]) {
        func set(_ k: String, _ v: String) { if !v.isEmpty { out[k] = v } }
        set("description", field(d, 0, 256))
        set("originator", field(d, 256, 32))
        set("reference", field(d, 288, 32))
        let date = field(d, 320, 10), time = field(d, 330, 8)
        if !date.isEmpty { out["date"] = time.isEmpty ? date : "\(date) \(time.replacingOccurrences(of: "-", with: ":"))" }
    }

    /// LIST/INFO : INAM, IART, ICMT, ICOP, ICRD, IGNR, ISFT, IKEY, ISBJ.
    static func parseInfo(_ d: Data, into out: inout [String: String]) {
        let bytes = [UInt8](d)
        guard bytes.count >= 4, String(decoding: bytes[0..<4], as: UTF8.self) == "INFO" else { return }
        let map = ["INAM": "title", "IART": "artist", "ICMT": "comments", "ICOP": "copyright", "ICRD": "date",
                   "IGNR": "genre", "ISFT": "software", "IKEY": "keywords", "ISBJ": "description", "IENG": "originator"]
        var i = 4
        while i + 8 <= bytes.count {
            let id = String(decoding: bytes[i..<i + 4], as: UTF8.self)
            let n = Int(bytes[i + 4]) | Int(bytes[i + 5]) << 8 | Int(bytes[i + 6]) << 16 | Int(bytes[i + 7]) << 24
            let start = i + 8, end = min(bytes.count, start + n)
            if let key = map[id], start < end, out[key] == nil {
                let v = text(Data(bytes[start..<end]))
                if !v.isEmpty { out[key] = v }
            }
            i = start + n + (n & 1)
        }
    }

    /// iXML (Soundminer, enregistreurs de terrain) : quelques champs utiles aux banques de bruitages.
    static func parseIXML(_ d: Data, into out: inout [String: String]) {
        guard let xml = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) else { return }
        func tag(_ name: String) -> String? {
            guard let r = xml.range(of: "<\(name)>"), let e = xml.range(of: "</\(name)>", range: r.upperBound..<xml.endIndex) else { return nil }
            let v = String(xml[r.upperBound..<e.lowerBound])
                .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&apos;", with: "'")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return v.isEmpty ? nil : v
        }
        for (k, key) in [("DESCRIPTION", "description"), ("CATEGORY", "category"), ("SUBCATEGORY", "subcategory"),
                         ("LIBRARY", "library"), ("DESIGNER", "designer"), ("FXNAME", "title"), ("NOTE", "comments")] {
            if out[key] == nil, let v = tag(k) { out[key] = v }
        }
    }
}
