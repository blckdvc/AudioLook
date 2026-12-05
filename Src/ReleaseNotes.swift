import Foundation

/// Notes de version telles que publiées sur GitHub (section Markdown du CHANGELOG, lignes coupées
/// à ~100 colonnes) remises en paragraphes pour la fenêtre de mise à jour : les lignes de suite
/// sont recollées à leur puce, `**gras**`, `code` et `[lien](url)` perdent leur balisage.
enum ReleaseNotes {
    struct Block: Equatable {
        var bullet: Bool
        var heading: Bool
        var text: String
    }

    struct Run: Equatable {
        var text: String
        var bold: Bool
        var code: Bool
    }

    /// Découpe en titres, puces et paragraphes ; une ligne vide ferme le bloc en cours.
    static func blocks(_ markdown: String) -> [Block] {
        var out: [Block] = []
        var open = false        // le dernier bloc accepte encore une ligne de suite
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { open = false; continue }
            if line.hasPrefix("#") {
                let title = String(line.drop(while: { $0 == "#" })).trimmingCharacters(in: .whitespaces)
                out.append(Block(bullet: false, heading: true, text: title))
                open = false
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
                let item = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                out.append(Block(bullet: true, heading: false, text: item))
                open = true
            } else if open && !out.isEmpty {
                out[out.count - 1].text += " " + line
            } else {
                out.append(Block(bullet: false, heading: false, text: line))
                open = true
            }
        }
        return out
    }

    /// Morceaux de texte d'un bloc : `**gras**`, `code`, `[texte](url)` → texte.
    static func runs(_ text: String) -> [Run] {
        var out: [Run] = []
        var current = ""
        var bold = false
        func flush(code: Bool) {
            if !current.isEmpty { out.append(Run(text: current, bold: bold, code: code)) }
            current = ""
        }
        var i = text.startIndex
        while i < text.endIndex {
            let rest = text[i...]
            if rest.hasPrefix("**") {
                flush(code: false)
                bold.toggle()
                i = text.index(i, offsetBy: 2)
                continue
            }
            let next = text.index(after: i)
            if text[i] == "`", let end = text[next...].firstIndex(of: "`") {
                flush(code: false)
                current = String(text[next..<end])
                flush(code: true)
                i = text.index(after: end)
                continue
            }
            if text[i] == "[", let close = text[next...].range(of: "]("),
               let paren = text[close.upperBound...].firstIndex(of: ")") {
                current += String(text[next..<close.lowerBound])
                i = text.index(after: paren)
                continue
            }
            current.append(text[i])
            i = next
        }
        flush(code: false)
        return out
    }
}
