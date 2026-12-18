import AVFoundation
import AudioToolbox

// MARK: - Surface commune aux moteurs de lecture (audio & MIDI)

/// Interface de transport partagée par LoopPlayer (audio) et MidiPlayer (MIDI),
/// pour que PlayerViewController pilote l'un ou l'autre de façon uniforme.
protocol PlaybackEngine: AnyObject {
    var isPlaying: Bool { get }
    var loopEnabled: Bool { get }
    var loopA: Double { get }
    var loopB: Double { get }
    var progress: Double { get }
    var currentTime: TimeInterval { get }
    var duration: TimeInterval { get }
    var regionDuration: TimeInterval { get }
    var volume: Float { get set }
    var bypass: Bool { get set }
    var onStateChange: (() -> Void)? { get set }
    func play(fromGlobal: Double?)
    func pause()
    func togglePlay()
    func seek(toGlobal: Double)
    func setLoop(_ enabled: Bool)
    func setLoopRegion(a: Double, b: Double)
    func setRate(_ r: Float)
    func setTranspose(_ s: Float)
    func reprocess()
    func stop()
}

// MARK: - Moteur de lecture MIDI (General MIDI via la banque DLS d'Apple)

final class MidiPlayer: PlaybackEngine {
    private var player: AVMIDIPlayer?
    private var baseData: Data?
    private(set) var rawNotes: [MidiNote] = []
    private(set) var totalBeats: Double = 1
    private(set) var sourceBPM: Double = 120
    /// Carte des tempos du fichier : place les notes du fichier (en beats) dans le temps,
    /// comme les entend le lecteur.
    private(set) var fileTempo = TempoMap(events: [])
    /// Tempo musical : celui du fichier, ou le tempo détecté quand celui du fichier est factice
    /// (MIDI converti depuis l'audio). Il règle le BPM affiché, la grille et l'export.
    private(set) var tempo = TempoMap(events: [])
    private(set) var meters: [MidiMeter] = [MidiMeter(beat: 0, beatsPerBar: 4)]
    /// Le tempo musical a-t-il été détecté (et non lu dans le fichier) ?
    private(set) var tempoDetected = false

    private(set) var isPlaying = false
    private(set) var loopEnabled = true
    private(set) var loopA: Double = 0
    private(set) var loopB: Double = 1
    private(set) var duration: TimeInterval = 0

    private var rate: Float = 1
    private var transpose: Int = 0
    var bypass = false
    var onStateChange: (() -> Void)?

    private var pausedGlobal: Double = 0
    private var wrapTimer: Timer?
    private var volTimer: Timer?

    // Banque General MIDI intégrée à macOS.
    private let soundBank: URL? = {
        let p = "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls"
        return FileManager.default.fileExists(atPath: p) ? URL(fileURLWithPath: p) : nil
    }()

    // Volume : l'AVMIDIPlayer n'a pas de volume maître, on régénère la séquence avec un
    // contrôleur « Channel Volume » (CC7). Débattu pour rester fluide pendant le glissement.
    private var vol: Float = 1
    var volume: Float {
        get { vol }
        set {
            let v = max(0, min(1, newValue))
            guard abs(v - vol) > 0.001 else { return }
            vol = v
            volTimer?.invalidate()
            volTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: false) { [weak self] _ in self?.rebuild(keepPosition: true) }
        }
    }

    var progress: Double {
        if let p = player, duration > 0, isPlaying { return min(max(p.currentPosition / duration, 0), 1) }
        return pausedGlobal
    }
    var currentTime: TimeInterval { max(0, progress - loopA) * duration }
    var regionDuration: TimeInterval { duration * (loopB - loopA) }

    // MARK: Chargement

    @discardableResult
    func load(url: URL, autoplay: Bool = true) -> Bool {
        stop()
        guard let f = MidiFile.load(url: url) else { onStateChange?(); return false }
        baseData = f.data; rawNotes = f.notes; totalBeats = f.beats
        fileTempo = f.tempo; tempo = f.tempo; meters = f.meters; tempoDetected = false
        detectTempo(f)
        sourceBPM = tempo.initialBPM
        loopA = 0; loopB = 1; pausedGlobal = 0
        rebuild(keepPosition: false)
        guard player != nil, duration > 0 else { return false }
        if autoplay { play(fromGlobal: 0) }
        return true
    }

    /// (Re)construit l'AVMIDIPlayer avec la transposition / le bypass courants.
    private func rebuild(keepPosition: Bool) {
        guard let baseData else { return }
        let wasPlaying = isPlaying
        let g = keepPosition ? progress : 0
        let semis = bypass ? 0 : transpose
        let cv = Int((vol * 127).rounded())
        let data = MidiFile.transformedData(base: baseData, semitones: semis, regionBeats: nil,
                                            channelVolume: cv) ?? baseData
        player?.stop()
        guard let p = try? AVMIDIPlayer(data: data, soundBankURL: soundBank) else { return }
        p.prepareToPlay()
        p.rate = bypass ? 1 : rate
        player = p
        duration = p.duration
        p.currentPosition = min(max(g, loopA), loopB) * duration
        if wasPlaying && keepPosition { p.play(nil); isPlaying = true; startWrapTimer() }
    }

    // MARK: Réglages

    func setRate(_ r: Float) {
        rate = max(0.5, min(2.0, r))
        if let p = player, !bypass { p.rate = rate }
    }
    func setTranspose(_ s: Float) { transpose = Int(max(-24, min(24, s)).rounded()) }

    /// Appelé (débattu) après un changement de pitch, ou au basculement du bypass : régénère la séquence.
    func reprocess() { rebuild(keepPosition: true) }

    // MARK: Boucle A/B

    func setLoopRegion(a: Double, b: Double) {
        let lo = max(0, min(a, b)), hi = min(1, max(a, b))
        guard hi - lo > 0.001 else { return }
        loopA = lo; loopB = hi
        var g = progress
        if g < loopA || g > loopB { g = loopA }
        if isPlaying { seekSeconds(g) } else { pausedGlobal = g }
    }
    func setLoop(_ enabled: Bool) { loopEnabled = enabled }

    // MARK: Transport

    func play(fromGlobal g: Double? = nil) {
        // En démonstration, rien ne doit sortir des haut-parleurs.
        if DemoData.isEnabled { return }
        guard let p = player, duration > 0 else { return }
        let start = min(max(g ?? pausedGlobal, loopA), loopB)
        p.currentPosition = start * duration
        p.rate = bypass ? 1 : rate
        p.play(nil)
        isPlaying = true
        startWrapTimer()
        onStateChange?()
    }
    func pause() {
        guard isPlaying, let p = player else { return }
        pausedGlobal = progress
        p.stop()
        isPlaying = false
        stopWrapTimer()
        onStateChange?()
    }
    func togglePlay() { isPlaying ? pause() : play() }

    func seek(toGlobal g: Double) {
        let gg = min(max(g, 0), 1)
        if isPlaying { seekSeconds(gg) } else { pausedGlobal = gg }
    }
    private func seekSeconds(_ g: Double) { player?.currentPosition = min(max(g, 0), 1) * duration }

    func stop() {
        stopWrapTimer()
        volTimer?.invalidate(); volTimer = nil
        player?.stop()
        player = nil
        isPlaying = false
    }

    // MARK: Bouclage manuel (AVMIDIPlayer ne boucle pas)

    private func startWrapTimer() {
        stopWrapTimer()
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.wrapTick() }
        RunLoop.main.add(t, forMode: .common)
        wrapTimer = t
    }
    private func stopWrapTimer() { wrapTimer?.invalidate(); wrapTimer = nil }

    private func wrapTick() {
        guard isPlaying, let p = player, duration > 0 else { return }
        let pos = p.currentPosition
        let bSec = loopB * duration
        let aSec = loopA * duration
        let ended = !p.isPlaying || pos >= bSec - 0.005
        guard ended else { return }
        if loopEnabled {
            p.currentPosition = aSec
            if !p.isPlaying { p.play(nil) }
        } else {
            p.stop(); isPlaying = false; pausedGlobal = loopA; stopWrapTimer(); onStateChange?()
        }
    }

    /// Tempo factice (fichier converti depuis l'audio) : on le remplace par le tempo détecté,
    /// en 4/4, mesures calées sur le premier temps trouvé. Le son ne change pas.
    private func detectTempo(_ f: MidiFile.Contents) {
        let onsets = f.notes.map { MidiTempoDetector.Onset(t: f.tempo.seconds(atBeat: $0.start), vel: Double($0.vel), pitch: $0.pitch) }
        guard let d = MidiTempoDetector.detect(onsets),
              MidiTempoDetector.shouldReplace(fileTempo: f.tempo, onsets: onsets, detected: d) else { return }
        tempo = TempoMap(bpm: d.bpm, origin: d.origin)
        meters = [MidiMeter(beat: 0, beatsPerBar: 4)]
        tempoDetected = true
    }

    // MARK: Échelle de temps (fractions 0…1 de la durée en secondes)

    /// Position dans la vue (fraction de la durée) d'une note du fichier (beats du fichier).
    func fraction(ofFileBeat b: Double) -> Double {
        guard duration > 0 else { return 0 }
        return fileTempo.seconds(atBeat: b) / duration
    }

    /// Position dans la vue d'un instant musical (beats du tempo musical).
    func fraction(ofBeat b: Double) -> Double {
        guard duration > 0 else { return 0 }
        return tempo.seconds(atBeat: b) / duration
    }

    /// Instant musical (beats) d'une position de la vue.
    func beat(atFraction f: Double) -> Double { tempo.beat(atSeconds: f * duration) }

    /// Lignes de grille qui suivent la carte des tempos et les signatures rythmiques.
    /// `division` en noires (0,25 = double-croche) ; `nil` = une ligne par mesure.
    /// Ligne marquée toutes les 4 subdivisions (toutes les 4 mesures en mode mesure).
    func gridLines(division: Double?) -> [(pos: Double, strong: Bool)] {
        guard duration > 0 else { return [] }
        let endBeat = tempo.beat(atSeconds: duration)
        var out: [(pos: Double, strong: Bool)] = []
        // tempo détecté : les mesures commencent avant l'origine (temps négatifs)
        let first = tempo.beat(atSeconds: 0)
        let bpb0 = max(meters[0].beatsPerBar, 0.25)
        var barStart = first < 0 ? (first / bpb0).rounded(.down) * bpb0 : 0.0
        var barIndex = Int((barStart / bpb0).rounded()), mi = 0
        while barStart < endBeat && out.count < 50_000 {
            while mi + 1 < meters.count && meters[mi + 1].beat <= barStart + 1e-9 { mi += 1 }
            var barEnd = barStart + max(meters[mi].beatsPerBar, 0.25)
            // changement de signature au milieu d'une mesure : la mesure est raccourcie
            if mi + 1 < meters.count && meters[mi + 1].beat < barEnd - 1e-9 { barEnd = meters[mi + 1].beat }
            if let div = division, div > 0 {
                var k = 0, b = barStart
                while b < barEnd - 1e-9 {
                    out.append((fraction(ofBeat: b), k % 4 == 0))
                    k += 1; b = barStart + Double(k) * div
                }
            } else {
                out.append((fraction(ofBeat: barStart), barIndex % 4 == 0))
            }
            barStart = barEnd; barIndex += 1
        }
        return out.filter { $0.pos > 0 && $0.pos < 1 }
    }

    // MARK: Export

    /// Écrit la région [a, b] (fractions de la durée ; transposée, au tempo cible) dans un .mid temporaire.
    func exportRegion(a: Double, b: Double, targetBPM: Double, name: String) -> URL? {
        guard let baseData else { return nil }
        let full = a <= 0.0005 && b >= 0.9995
        // région en beats du fichier (le découpage se fait sur les notes du fichier)
        let fileBeat = { (f: Double) in self.fileTempo.beat(atSeconds: f * self.duration) }
        let region: (a: Double, b: Double)? = full ? nil : (fileBeat(a), fileBeat(b))
        let semis = bypass ? 0 : transpose
        // même facteur que la lecture (tempo cible / tempo d'origine affiché)
        let scale = bypass ? 1 : Double(rate)
        // tempo détecté : les notes sont recalées sur ses mesures, au BPM détecté (× tempo cible)
        let ft = fileTempo, mt = tempo
        let retime: ((Double) -> Double)? = tempoDetected ? { mt.beat(atSeconds: ft.seconds(atBeat: $0)) } : nil
        guard let data = MidiFile.transformedData(base: baseData, semitones: semis, regionBeats: region,
                                                  tempoScale: scale, retime: retime,
                                                  retimeBPM: tempoDetected ? tempo.initialBPM : nil) else { return nil }
        let safe = name.replacingOccurrences(of: "/", with: "-")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("AudioLook", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(safe).appendingPathExtension("mid")
        try? FileManager.default.removeItem(at: url)
        do { try data.write(to: url); return url } catch { return nil }
    }
}
