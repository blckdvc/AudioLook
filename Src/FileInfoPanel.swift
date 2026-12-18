import Cocoa
import AVFoundation
import AudioToolbox

/// Tiroir « Infos » collé au bord droit de la fenêtre d'AudioLook (à gauche s'il n'y a pas la place) :
/// caractéristiques techniques et métadonnées du fichier en cours (fréquence, résolution, débit,
/// taille… puis titre, description, auteur, catégorie…). Il glisse de derrière la fenêtre, la suit
/// quand on la déplace ou la redimensionne, et se met à jour à chaque fichier chargé.
final class FileInfoPanel: NSObject {
    private var drawer: DrawerPanel?
    private weak var host: NSWindow?
    private let text = NSTextView()
    private var url: URL?
    private var token = 0
    private var onLeft = false
    private var observers: [NSObjectProtocol] = []
    private let width: CGFloat = 290

    /// Ouvert ou en cours d'ouverture (le bouton ⓘ du lecteur suit cet état).
    private(set) var isOpen = false { didSet { if oldValue != isOpen { onOpenChange?(isOpen) } } }
    var onOpenChange: ((Bool) -> Void)?

    /// Ouvre le tiroir contre `main`, sur `url`.
    func show(url: URL?, beside main: NSWindow?) {
        guard let main else { return }
        let d = drawer ?? makeDrawer()
        if host !== main { detach(); host = main; observe(main) }
        Prefs.infoPanelVisible = true
        isOpen = true
        if d.parent == nil {
            onLeft = !fitsRight(main)
            d.setFrame(frame(for: main, open: false), display: false)
            main.addChildWindow(d, ordered: .below)     // glisse de derrière la fenêtre
            d.level = main.level
        }
        slide(d, to: frame(for: main, open: true))
        if let url, url != self.url || text.string.isEmpty { fileChanged(url) }
    }

    /// Referme le tiroir (il rentre derrière la fenêtre) ; le choix est mémorisé.
    func close() {
        Prefs.infoPanelVisible = false
        retract()
    }
    /// Fenêtre principale fermée : le tiroir disparaît avec elle, sans oublier qu'il était ouvert.
    func hideWithMainWindow() {
        guard let d = drawer else { return }
        isOpen = false
        d.parent?.removeChildWindow(d)
        d.orderOut(nil)
    }

    /// Nouveau fichier chargé : les infos sont relues (en tâche de fond) si le tiroir est ouvert.
    func fileChanged(_ url: URL) {
        self.url = url
        guard isOpen else { return }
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

    // MARK: Position

    /// Le tiroir dépasse de 6 pt sous le bord de la fenêtre et laisse la barre de titre dégagée.
    private func frame(for main: NSWindow, open: Bool) -> NSRect {
        let m = main.frame
        let top: CGFloat = 44, bottom: CGFloat = 12, tuck: CGFloat = 6
        let h = max(160, m.height - top - bottom)
        let x: CGFloat
        if onLeft { x = open ? m.minX - width + tuck : m.minX }
        else { x = open ? m.maxX - tuck : m.maxX - width }
        return NSRect(x: x, y: m.minY + bottom, width: width, height: h)
    }
    private func fitsRight(_ main: NSWindow) -> Bool {
        guard let screen = (main.screen ?? NSScreen.main)?.visibleFrame else { return true }
        return main.frame.maxX + width - 6 <= screen.maxX || main.frame.minX - width < screen.minX
    }

    private func slide(_ d: NSWindow, to target: NSRect) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            d.animator().setFrame(target, display: true)
        }
    }
    private func retract() {
        guard let d = drawer, let main = host, isOpen else { return }
        isOpen = false
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            d.animator().setFrame(frame(for: main, open: false), display: true)
        }, completionHandler: { [weak self, weak d] in
            guard let self, let d, !self.isOpen else { return }   // rouvert entre-temps
            d.parent?.removeChildWindow(d)
            d.orderOut(nil)
        })
    }

    /// Suit la fenêtre : redimensionnée, elle emmène le tiroir (déplacée, il suit déjà en tant qu'enfant).
    private func observe(_ main: NSWindow) {
        let nc = NotificationCenter.default
        for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification] {
            observers.append(nc.addObserver(forName: name, object: main, queue: .main) { [weak self] _ in
                guard let self, self.isOpen, let d = self.drawer, let main = self.host else { return }
                d.setFrame(self.frame(for: main, open: true), display: true)
            })
        }
    }
    private func detach() {
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
    }
    deinit { detach() }

    // MARK: Tiroir

    private func makeDrawer() -> DrawerPanel {
        let d = DrawerPanel(contentRect: NSRect(x: 0, y: 0, width: width, height: 400),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        d.isFloatingPanel = true
        d.hidesOnDeactivate = false       // AudioLook suit le Finder : les infos restent visibles
        d.becomesKeyOnlyIfNeeded = true
        d.isReleasedWhenClosed = false
        d.backgroundColor = .clear
        d.isOpaque = false
        d.hasShadow = true

        let glass = GlassView(frame: NSRect(x: 0, y: 0, width: width, height: 400))
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 12
        glass.layer?.cornerCurve = .continuous
        glass.layer?.masksToBounds = true
        glass.autoresizingMask = [.width, .height]

        let title = NSTextField(labelWithString: Lang.t("Info", "Infos"))
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.textColor = .secondaryLabelColor
        let closeButton = NSButton(image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: Lang.t("Close", "Fermer")) ?? NSImage(),
                                   target: self, action: #selector(closeClicked))
        closeButton.isBordered = false
        closeButton.contentTintColor = .tertiaryLabelColor
        closeButton.toolTip = Lang.t("Close (I)", "Fermer (I)")

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        text.isEditable = false; text.isSelectable = true   // on peut copier une description
        text.drawsBackground = false
        text.textContainerInset = NSSize(width: 14, height: 4)
        text.isVerticallyResizable = true; text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.minSize = NSSize(width: 0, height: 0)
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.textContainer?.widthTracksTextView = true
        scroll.documentView = text

        for v in [title, closeButton, scroll] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; glass.addSubview(v) }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: glass.leadingAnchor, constant: 18),
            title.topAnchor.constraint(equalTo: glass.topAnchor, constant: 12),
            closeButton.trailingAnchor.constraint(equalTo: glass.trailingAnchor, constant: -10),
            closeButton.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            scroll.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 8),
            scroll.bottomAnchor.constraint(equalTo: glass.bottomAnchor, constant: -8),
        ])
        d.contentView = glass
        text.frame = NSRect(x: 0, y: 0, width: width, height: 100)
        drawer = d
        return d
    }

    @objc private func closeClicked() { close() }

    private func display(_ sections: [FileInfo.Section], name: String) {
        let labelW: CGFloat = 96
        let para = NSMutableParagraphStyle()
        para.tabStops = [NSTextTab(textAlignment: .left, location: labelW)]
        para.headIndent = labelW
        para.paragraphSpacing = 3
        let label: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: para]
        let value: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11.5, weight: .medium), .foregroundColor: NSColor.labelColor, .paragraphStyle: para]
        let head = NSMutableParagraphStyle(); head.paragraphSpacingBefore = 10; head.paragraphSpacing = 4
        let heading: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10.5, weight: .semibold), .foregroundColor: NSColor.tertiaryLabelColor, .paragraphStyle: head]

        let s = NSMutableAttributedString()
        let titleStyle = NSMutableParagraphStyle(); titleStyle.paragraphSpacing = 4; titleStyle.lineBreakMode = .byCharWrapping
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

/// Fenêtre sans bord qui peut quand même prendre le clavier (copier une description).
final class DrawerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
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
