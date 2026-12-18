import Cocoa
import AVFoundation
import AudioToolbox

/// Petite fenêtre « Infos » : caractéristiques techniques et métadonnées du fichier en cours
/// (fréquence, résolution, débit, taille… puis titre, description, auteur, catégorie…).
/// S'ouvre avec la touche I ou depuis le menu de la barre des menus, et suit le fichier chargé.
final class FileInfoPanel: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private let text = NSTextView()
    private var url: URL?
    private var token = 0

    var isVisible: Bool { panel?.isVisible ?? false }

    /// Ouvre la fenêtre (à droite de la fenêtre principale la première fois) sur `url`.
    func show(url: URL?, beside main: NSWindow?) {
        let p = panel ?? makePanel(beside: main)
        Prefs.infoPanelVisible = true
        p.orderFront(nil)                 // sans prendre le clavier : le Finder ou le lecteur le gardent
        if let url, url != self.url || text.string.isEmpty { fileChanged(url) }
    }
    func close() { panel?.close() }       // windowWillClose → réglage mémorisé
    /// Fenêtre principale fermée : on masque aussi les infos, sans oublier qu'elles étaient ouvertes.
    func hideWithMainWindow() { panel?.orderOut(nil) }

    func windowWillClose(_ notification: Notification) { Prefs.infoPanelVisible = false }

    /// Nouveau fichier chargé : les infos sont relues (en tâche de fond) si la fenêtre est ouverte.
    func fileChanged(_ url: URL) {
        self.url = url
        guard isVisible else { return }
        token += 1
        let t = token
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let rows = FileInfo.rows(for: url)
            DispatchQueue.main.async {
                guard let self, t == self.token else { return }
                self.display(rows, name: url.lastPathComponent)
            }
        }
    }

    // MARK: Fenêtre

    private func makePanel(beside main: NSWindow?) -> NSPanel {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 380),
                        styleMask: [.titled, .closable, .resizable, .utilityWindow],
                        backing: .buffered, defer: true)
        p.title = Lang.t("Info", "Infos")
        p.isFloatingPanel = true
        p.level = .floating
        p.hidesOnDeactivate = false       // AudioLook suit le Finder : les infos restent visibles
        p.becomesKeyOnlyIfNeeded = true
        p.isReleasedWhenClosed = false
        p.contentMinSize = NSSize(width: 260, height: 180)
        p.delegate = self

        let scroll = NSScrollView(frame: p.contentView!.bounds)
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        text.frame = scroll.contentView.bounds
        text.autoresizingMask = [.width]
        text.isEditable = false; text.isSelectable = true   // on peut copier une description
        text.drawsBackground = false
        text.textContainerInset = NSSize(width: 12, height: 12)
        text.isVerticallyResizable = true; text.isHorizontallyResizable = false
        text.minSize = NSSize(width: 0, height: 0)
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.textContainer?.widthTracksTextView = true
        scroll.documentView = text
        p.contentView?.addSubview(scroll)

        if !p.setFrameUsingName("AudioLookInfo") {
            if let m = main?.frame {
                p.setFrameOrigin(NSPoint(x: m.maxX + 8, y: m.maxY - p.frame.height))
                // pas de place à droite : à gauche de la fenêtre principale
                if let screen = main?.screen?.visibleFrame, p.frame.maxX > screen.maxX {
                    p.setFrameOrigin(NSPoint(x: max(screen.minX, m.minX - p.frame.width - 8), y: p.frame.minY))
                }
            } else { p.center() }
        }
        p.setFrameAutosaveName("AudioLookInfo")
        panel = p
        return p
    }

    private func display(_ sections: [FileInfo.Section], name: String) {
        let labelW: CGFloat = 104
        let para = NSMutableParagraphStyle()
        para.tabStops = [NSTextTab(textAlignment: .left, location: labelW)]
        para.headIndent = labelW
        para.paragraphSpacing = 3
        let label: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: para]
        let value: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11.5, weight: .medium), .foregroundColor: NSColor.labelColor, .paragraphStyle: para]
        let head = NSMutableParagraphStyle(); head.paragraphSpacingBefore = 8; head.paragraphSpacing = 4
        let heading: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.tertiaryLabelColor, .paragraphStyle: head]

        let s = NSMutableAttributedString()
        let titleStyle = NSMutableParagraphStyle(); titleStyle.paragraphSpacing = 6; titleStyle.lineBreakMode = .byCharWrapping
        s.append(NSAttributedString(string: name + "\n", attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor, .paragraphStyle: titleStyle]))
        for sec in sections where !sec.rows.isEmpty {
            s.append(NSAttributedString(string: sec.title.uppercased() + "\n", attributes: heading))
            for (k, v) in sec.rows {
                s.append(NSAttributedString(string: k + "\t", attributes: label))
                s.append(NSAttributedString(string: v + "\n", attributes: value))
            }
        }
        if sections.allSatisfy({ $0.rows.isEmpty }) {
            s.append(NSAttributedString(string: Lang.t("No information", "Aucune information"), attributes: label))
        }
        text.textStorage?.setAttributedString(s)
        text.scrollToBeginningOfDocument(nil)
    }
}

// MARK: - Lecture des informations

enum FileInfo {
    struct Section { var title: String; var rows: [(String, String)] }

    static func rows(for url: URL) -> [Section] {
        var tech: [(String, String)] = []
        var meta: [(String, String)] = []
        let ext = url.pathExtension.lowercased()
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        var duration: Double = 0

        if ext == "mid" || ext == "midi" {
            tech.append((Lang.t("Format", "Format"), "Standard MIDI File"))
        } else if let f = try? AVAudioFile(forReading: url) {
            let ff = f.fileFormat
            let st = ff.settings
            let formatID = (st[AVFormatIDKey] as? NSNumber)?.uint32Value ?? 0
            let bits = (st[AVLinearPCMBitDepthKey] as? NSNumber)?.intValue ?? 0
            let isFloat = (st[AVLinearPCMIsFloatKey] as? NSNumber)?.boolValue ?? false
            duration = ff.sampleRate > 0 ? Double(f.length) / ff.sampleRate : 0
            tech.append((Lang.t("Format", "Format"), [container(ext), codec(formatID)].filter { !$0.isEmpty }.joined(separator: " · ")))
            tech.append((Lang.t("Duration", "Durée"), formatDuration(duration)))
            tech.append((Lang.t("Sample rate", "Fréquence"), formatRate(ff.sampleRate)))
            if formatID == kAudioFormatLinearPCM, bits > 0 {
                tech.append((Lang.t("Bit depth", "Résolution"), "\(bits) bit" + (isFloat ? Lang.t(" float", " flottant") : "")))
            } else if formatID == kAudioFormatAppleLossless || formatID == kAudioFormatFLAC, let d = sourceBitDepth(url), d > 0 {
                tech.append((Lang.t("Bit depth", "Résolution"), "\(d) bit"))
            }
            let ch = Int(ff.channelCount)
            tech.append((Lang.t("Channels", "Canaux"), ch == 1 ? "Mono" : ch == 2 ? Lang.t("Stereo", "Stéréo") : "\(ch)"))
            var kbps = 0.0
            if formatID == kAudioFormatLinearPCM, bits > 0 { kbps = ff.sampleRate * Double(bits * ch) / 1000 }
            else if let br = audioFileBitRate(url), br > 0 { kbps = Double(br) / 1000 }
            else if duration > 0 { kbps = Double(size) * 8 / duration / 1000 }
            if kbps > 0 { tech.append((Lang.t("Bit rate", "Débit"), "\(Int(kbps.rounded())) kbit/s")) }
        }
        if size > 0 { tech.append((Lang.t("Size", "Taille"), ByteCountFormatter.string(fromByteCount: size, countStyle: .file))) }
        if let d = attrs?[.modificationDate] as? Date {
            tech.append((Lang.t("Modified", "Modifié"), DateFormatter.localizedString(from: d, dateStyle: .medium, timeStyle: .short)))
        }

        // Métadonnées : BWF (bext), iXML et LIST/INFO des WAV, chunks texte des AIFF,
        // puis le dictionnaire d'infos de Core Audio (MP3, M4A, FLAC…) pour ce qui manque.
        var tags = ChunkTags.read(url)
        for (k, v) in audioFileInfoDictionary(url) where tags[k] == nil { tags[k] = v }
        let order: [(String, String, String)] = [
            ("title", "Title", "Titre"), ("description", "Description", "Description"),
            ("artist", "Artist", "Artiste"), ("originator", "Author", "Auteur"), ("designer", "Designer", "Sound designer"),
            ("category", "Category", "Catégorie"), ("subcategory", "Subcategory", "Sous-catégorie"),
            ("library", "Library", "Banque"), ("album", "Album", "Album"), ("genre", "Genre", "Genre"),
            ("keywords", "Keywords", "Mots-clés"), ("comments", "Comment", "Commentaire"),
            ("date", "Date", "Date"), ("year", "Year", "Année"), ("copyright", "Copyright", "Copyright"),
            ("reference", "Reference", "Référence"), ("software", "Software", "Logiciel"),
        ]
        for (k, en, fr) in order {
            guard let v = tags[k]?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { continue }
            // la description BWF reprend souvent le titre ou le commentaire : pas de doublon
            if meta.contains(where: { $0.1 == v }) { continue }
            meta.append((Lang.t(en, fr), v))
        }
        return [Section(title: Lang.t("File", "Fichier"), rows: tech),
                Section(title: Lang.t("Metadata", "Métadonnées"), rows: meta)]
    }

    // MARK: Formats

    private static func container(_ ext: String) -> String {
        switch ext {
        case "wav": return "WAV"
        case "aif", "aiff": return "AIFF"
        case "aifc": return "AIFF-C"
        case "caf": return "CAF"
        case "m4a": return "M4A"
        default: return ext.uppercased()
        }
    }
    private static func codec(_ id: AudioFormatID) -> String {
        switch id {
        case kAudioFormatLinearPCM: return "PCM"
        case kAudioFormatMPEGLayer3: return "MP3"
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: return "AAC"
        case kAudioFormatAppleLossless: return "Apple Lossless"
        case kAudioFormatFLAC: return "FLAC"
        case kAudioFormatOpus: return "Opus"
        case kAudioFormatAppleIMA4: return "IMA 4:1"
        case kAudioFormatULaw: return "µ-law"
        case kAudioFormatALaw: return "A-law"
        default: return ""
        }
    }
    private static func formatRate(_ sr: Double) -> String {
        let k = sr / 1000
        let s = k == k.rounded() ? String(format: "%.0f kHz", k) : String(format: "%.1f kHz", k)
        return Lang.isFR ? s.replacingOccurrences(of: ".", with: ",") : s
    }
    private static func formatDuration(_ t: Double) -> String {
        let ms = Int((t * 1000).rounded())
        let s = String(format: "%d:%02d.%03d", ms / 60_000, (ms / 1000) % 60, ms % 1000)
        return Lang.isFR ? s.replacingOccurrences(of: ".", with: ",") : s
    }

    // MARK: Core Audio

    private static func withAudioFile<R>(_ url: URL, _ body: (AudioFileID) -> R?) -> R? {
        var fid: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &fid) == noErr, let fid else { return nil }
        defer { AudioFileClose(fid) }
        return body(fid)
    }
    private static func audioFileBitRate(_ url: URL) -> UInt32? {
        withAudioFile(url) { (fid: AudioFileID) -> UInt32? in
            var br: UInt32 = 0
            var sz = UInt32(MemoryLayout<UInt32>.size)
            return AudioFileGetProperty(fid, kAudioFilePropertyBitRate, &sz, &br) == noErr ? br : nil
        }
    }
    private static func sourceBitDepth(_ url: URL) -> Int? {
        withAudioFile(url) { (fid: AudioFileID) -> Int? in
            var v: UInt32 = 0
            var sz = UInt32(MemoryLayout<UInt32>.size)
            return AudioFileGetProperty(fid, kAudioFilePropertySourceBitDepth, &sz, &v) == noErr ? Int(Int32(bitPattern: v)) : nil
        }
    }
    /// Titre, artiste, commentaire… tels que Core Audio les lit (ID3, atomes MP4, Vorbis…).
    private static func audioFileInfoDictionary(_ url: URL) -> [String: String] {
        withAudioFile(url) { (fid: AudioFileID) -> [String: String]? in
            var dict: Unmanaged<CFDictionary>?
            var sz = UInt32(MemoryLayout<Unmanaged<CFDictionary>?>.size)
            guard AudioFileGetProperty(fid, kAudioFilePropertyInfoDictionary, &sz, &dict) == noErr,
                  let d = dict?.takeRetainedValue() as? [String: Any] else { return nil }
            let keys: [String: String] = [
                kAFInfoDictionary_Title: "title", kAFInfoDictionary_Artist: "artist", kAFInfoDictionary_Album: "album",
                kAFInfoDictionary_Genre: "genre", kAFInfoDictionary_Comments: "comments", kAFInfoDictionary_Year: "year",
                kAFInfoDictionary_Copyright: "copyright", kAFInfoDictionary_EncodingApplication: "software",
                kAFInfoDictionary_Composer: "originator", kAFInfoDictionary_SubTitle: "description",
                kAFInfoDictionary_RecordedDate: "date",
            ]
            var out: [String: String] = [:]
            for (k, name) in keys { if let v = d[k] as? String, !v.isEmpty { out[name] = v } }
            return out
        } ?? [:]
    }
}
