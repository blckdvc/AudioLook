import AVFoundation
import AudioToolbox

// Tests du sampler MIDI, rendus hors-ligne (aucune carte son ni clavier nécessaires) :
// swiftc … Tests/main.swift Src/SamplerVoices.swift Src/MidiInput.swift Src/MidiFile.swift Src/MidiTempoDetector.swift -framework AVFoundation -framework CoreMIDI

var failures = 0
func check(_ ok: Bool, _ msg: String) {
    print((ok ? "✓ " : "✗ ") + msg)
    if !ok { failures += 1 }
}

// Zone de test : sinus 440 Hz, 1 s, stéréo, amplitude 0,5
func sine(_ freq: Double, seconds: Double, rate: Double = 44_100) -> AVAudioPCMBuffer {
    let fmt = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
    let n = Int(seconds * rate)
    let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(n))!
    b.frameLength = AVAudioFrameCount(n)
    for c in 0..<2 { for i in 0..<n { b.floatChannelData![c][i] = Float(0.5 * sin(2 * .pi * freq * Double(i) / rate)) } }
    return b
}

let sampler = SamplerVoices()
let engine = AVAudioEngine()
let fmt = sampler.format
try! engine.enableManualRenderingMode(.offline, format: fmt, maximumFrameCount: 4096)
engine.attach(sampler.node)
engine.connect(sampler.node, to: engine.mainMixerNode, format: fmt)
try! engine.start()
let outRate = engine.manualRenderingFormat.sampleRate
let block = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096)!

func render(_ seconds: Double) -> [Float] {
    let total = Int(seconds * outRate)
    var out: [Float] = []
    while out.count < total {
        let n = min(4096, total - out.count)
        guard (try? engine.renderOffline(AVAudioFrameCount(n), to: block)) == .success else { break }
        out += Array(UnsafeBufferPointer(start: block.floatChannelData![0], count: Int(block.frameLength)))
    }
    return out
}
func rms(_ a: ArraySlice<Float>) -> Float {
    guard !a.isEmpty else { return 0 }
    return sqrt(a.reduce(0) { $0 + $1 * $1 } / Float(a.count))
}
func rms(_ a: [Float]) -> Float { rms(a[...]) }
func freq(_ a: [Float]) -> Double {
    var ups = 0
    for i in 1..<a.count where a[i - 1] < 0 && a[i] >= 0 { ups += 1 }
    return Double(ups) / (Double(a.count) / outRate)
}
func near(_ x: Double, _ y: Double, _ tol: Double = 0.03) -> Bool { abs(x - y) / y < tol }

// --- non armé : aucune note
let zone = SamplerZone(sine(440, seconds: 1))
sampler.setZones(oneShot: zone, loop: zone)
sampler.setRoot(60)
check(!sampler.handle(.noteOn(60, 127)), "non armé : la note est ignorée")
check(rms(render(0.1)) < 1e-6, "non armé : silence")

sampler.setArmed(true)

// --- note de base : l'échantillon tel quel
check(sampler.handle(.noteOn(60, 127)), "note de base déclenchée")
var a = render(0.3)
check(near(freq(a), 440), "note de base → 440 Hz (mesuré \(Int(freq(a))) Hz)")
let loud = rms(a)
check(loud > 0.3, "note de base audible (rms \(loud))")
sampler.handle(.noteOff(60))
_ = render(0.03)
check(rms(render(0.1)) < 1e-4, "relâcher la touche coupe le son")

// --- tête de lecture : suit la note tenue, à la vitesse de la note
check(sampler.playheadFrame == nil, "tête de lecture : aucune quand rien ne sonne")
sampler.handle(.noteOn(60, 127))
_ = render(0.25)
var head = (sampler.playheadFrame ?? -1) / 44_100
check(near(head, 0.25, 0.05), "tête de lecture : 0,25 s après 0,25 s à la note de base (mesuré \(head))")
sampler.handle(.noteOff(60)); _ = render(0.05)
check(sampler.playheadFrame == nil, "tête de lecture : disparaît au relâchement")

// --- une octave au-dessus : deux fois plus aigu et deux fois plus court
sampler.handle(.noteOn(72, 127))
_ = render(0.2)
head = (sampler.playheadFrame ?? -1) / 44_100
check(near(head, 0.4, 0.05), "tête de lecture : deux fois plus vite à l'octave (mesuré \(head))")
sampler.handle(.noteOff(72)); _ = render(0.05)
sampler.handle(.noteOn(72, 127))
a = render(0.4)
check(near(freq(a), 880), "C4 → 880 Hz (mesuré \(Int(freq(a))) Hz)")
a = render(0.3)
check(rms(a[(a.count / 2)...]) < 1e-4, "mode « une fois » : s'arrête à la fin de la région (0,5 s à l'octave)")
sampler.handle(.noteOff(72))

// --- une quinte en dessous
sampler.handle(.noteOn(53, 127))
a = render(0.3)
check(near(freq(a), 440 * pow(2, -7.0 / 12)), "F2 → \(Int(440 * pow(2, -7.0 / 12))) Hz (mesuré \(Int(freq(a))) Hz)")
sampler.handle(.noteOff(53)); _ = render(0.05)

// --- vélocité
sampler.handle(.noteOn(60, 64))
let soft = rms(render(0.2))
sampler.handle(.noteOff(60)); _ = render(0.05)
check(soft < loud * 0.5 && soft > loud * 0.2, "vélocité 64 plus douce (rms \(soft) vs \(loud))")

// --- mode boucle : continue au-delà de la région tant que la touche est tenue
sampler.setLoopMode(true)
sampler.handle(.noteOn(72, 127))
a = render(1.5)
check(rms(a[(a.count - Int(0.2 * outRate))...]) > 0.3, "mode boucle : joue encore après 1,5 s (région de 0,5 s à l'octave)")
sampler.handle(.noteOff(72))
_ = render(0.03)
check(rms(render(0.1)) < 1e-4, "mode boucle : relâcher coupe le son")
sampler.setLoopMode(false)

// --- pédale de sustain
sampler.handle(.noteOn(60, 127))
sampler.handle(.sustain(true))
sampler.handle(.noteOff(60))
check(rms(render(0.2)) > 0.3, "sustain : la note tient après relâchement")
sampler.handle(.sustain(false))
_ = render(0.03)
check(rms(render(0.1)) < 1e-4, "sustain relâché : silence")

// --- pitch bend (+2 demi-tons au maximum)
sampler.handle(.pitchBend(1))
sampler.handle(.noteOn(60, 127))
a = render(0.3)
check(near(freq(a), 440 * pow(2, 2.0 / 12)), "pitch bend +2 st → \(Int(440 * pow(2, 2.0 / 12))) Hz (mesuré \(Int(freq(a))) Hz)")
sampler.handle(.noteOff(60)); sampler.handle(.pitchBend(0)); _ = render(0.05)

// --- polyphonie : plus de notes que de voix, puis tout couper
for n in 40..<70 { sampler.handle(.noteOn(UInt8(n), 100)) }
check(rms(render(0.1)) > 0.01, "30 notes simultanées (16 voix) sans plantage")
sampler.handle(.allNotesOff)
_ = render(0.03)
check(rms(render(0.1)) < 1e-4, "All Notes Off : silence")

// --- désarmer coupe tout
sampler.handle(.noteOn(60, 127))
sampler.setArmed(false)
_ = render(0.03)
check(rms(render(0.1)) < 1e-4, "désarmer (fenêtre fermée) coupe le son")
sampler.setArmed(true)

// --- zone mono et autre fréquence d'échantillonnage
let monoFmt = AVAudioFormat(standardFormatWithSampleRate: 22_050, channels: 1)!
let mono = AVAudioPCMBuffer(pcmFormat: monoFmt, frameCapacity: 22_050)!
mono.frameLength = 22_050
for i in 0..<22_050 { mono.floatChannelData![0][i] = Float(0.5 * sin(2 * .pi * 440 * Double(i) / 22_050)) }
let mz = SamplerZone(mono)
sampler.setZones(oneShot: mz, loop: mz)
sampler.handle(.noteOn(60, 127))
a = render(0.3)
check(near(freq(a), 440), "zone mono 22,05 kHz → 440 Hz (mesuré \(Int(freq(a))) Hz)")
sampler.handle(.noteOff(60)); _ = render(0.05)

// --- Fichiers MIDI complexes : carte des tempos, signatures, export
func makeMidi() -> Data {
    var seqOpt: MusicSequence?
    NewMusicSequence(&seqOpt)
    let seq = seqOpt!
    var tempoOpt: MusicTrack?
    MusicSequenceGetTempoTrack(seq, &tempoOpt)
    let tt = tempoOpt!
    // 120 BPM 8 temps, 60 BPM 4 temps, puis 150 BPM
    MusicTrackNewExtendedTempoEvent(tt, 0, 120)
    MusicTrackNewExtendedTempoEvent(tt, 8, 60)
    MusicTrackNewExtendedTempoEvent(tt, 12, 150)
    // signature 3/4 au début, 4/4 au temps 12
    for (beat, num) in [(0.0, UInt8(3)), (12.0, UInt8(4))] {
        let size = MemoryLayout<MIDIMetaEvent>.size + 4
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<MIDIMetaEvent>.alignment)
        raw.initializeMemory(as: UInt8.self, repeating: 0, count: size)
        let ev = raw.assumingMemoryBound(to: MIDIMetaEvent.self)
        ev.pointee.metaEventType = 0x58
        ev.pointee.dataLength = 4
        let d = raw + MemoryLayout<MIDIMetaEvent>.offset(of: \MIDIMetaEvent.data)!
        d.storeBytes(of: num, toByteOffset: 0, as: UInt8.self)
        d.storeBytes(of: UInt8(2), toByteOffset: 1, as: UInt8.self)
        d.storeBytes(of: UInt8(24), toByteOffset: 2, as: UInt8.self)
        d.storeBytes(of: UInt8(8), toByteOffset: 3, as: UInt8.self)
        MusicTrackNewMetaEvent(tt, beat, ev)
        raw.deallocate()
    }
    // deux pistes, une note par temps sur 20 temps, + un CC après la dernière note
    for (ch, pitch) in [(UInt8(0), UInt8(60)), (UInt8(9), UInt8(36))] {
        var tOpt: MusicTrack?
        MusicSequenceNewTrack(seq, &tOpt)
        for beat in 0..<20 {
            var m = MIDINoteMessage(channel: ch, note: pitch, velocity: 100, releaseVelocity: 0, duration: 0.5)
            MusicTrackNewMIDINoteEvent(tOpt!, Double(beat), &m)
        }
        var cc = MIDIChannelMessage(status: 0xB0 | ch, data1: 64, data2: 0, reserved: 0)
        MusicTrackNewMIDIChannelEvent(tOpt!, 24, &cc)
    }
    var out: Unmanaged<CFData>?
    MusicSequenceFileCreateData(seq, .midiType, MusicSequenceFileFlags(rawValue: 0), 480, &out)
    DisposeMusicSequence(seq)
    return out!.takeRetainedValue() as Data
}

func appleSeconds(_ data: Data, beats: [Double]) -> [Double] {
    var seqOpt: MusicSequence?
    NewMusicSequence(&seqOpt)
    MusicSequenceFileLoadData(seqOpt!, data as CFData, .anyType, MusicSequenceLoadFlags(rawValue: 0))
    defer { DisposeMusicSequence(seqOpt!) }
    return beats.map { b in var s: Float64 = 0; MusicSequenceGetSecondsForBeats(seqOpt!, b, &s); return s }
}

let midiData = makeMidi()
if let mf = MidiFile.load(data: midiData) {
    check(mf.notes.count == 40, "MIDI : 40 notes lues (\(mf.notes.count))")
    check(mf.tempo.isVariable && mf.tempo.initialBPM == 120, "MIDI : tempo variable détecté, 120 BPM au départ")
    let probe: [Double] = [0, 4, 8, 10, 12, 16, 19.5, 24]
    let mine = probe.map { mf.tempo.seconds(atBeat: $0) }
    let ref = appleSeconds(midiData, beats: probe)
    let maxErr = zip(mine, ref).map { abs($0 - $1) }.max() ?? 1
    check(maxErr < 1e-3, "MIDI : beats → secondes identiques à Core Audio (écart max \(maxErr) s)")
    let back = probe.map { mf.tempo.beat(atSeconds: mf.tempo.seconds(atBeat: $0)) }
    check(zip(back, probe).allSatisfy { abs($0 - $1) < 1e-9 }, "MIDI : secondes → beats (aller-retour)")
    check(mf.meters.count == 2 && mf.meters[0].beatsPerBar == 3 && mf.meters[1].beat == 12 && mf.meters[1].beatsPerBar == 4,
          "MIDI : signatures 3/4 puis 4/4 lues (\(mf.meters.map { "\($0.beat):\($0.beatsPerBar)" }))")
    // le lecteur réel (AVMIDIPlayer) sur la séquence reconstruite pour la lecture
    if let playData = MidiFile.transformedData(base: midiData, semitones: 0, regionBeats: nil, channelVolume: 100),
       let pl = try? AVMIDIPlayer(data: playData, soundBankURL: nil) {
        let expected = mf.tempo.seconds(atBeat: 24)   // le CC à 24 prolonge la séquence au-delà des notes
        check(abs(pl.duration - expected) < 0.05,
              "MIDI : durée du lecteur = carte des tempos (\(String(format: "%.3f", pl.duration)) s vs \(String(format: "%.3f", expected)) s)")
        let replay = MidiFile.load(data: playData)!
        let err2 = probe.map { abs(replay.tempo.seconds(atBeat: $0) - mf.tempo.seconds(atBeat: $0)) }.max() ?? 1
        check(err2 < 1e-3, "MIDI : la séquence de lecture garde la carte des tempos")
        check(replay.meters.count == 2, "MIDI : la séquence de lecture garde les signatures")
    } else {
        check(false, "MIDI : AVMIDIPlayer n'a pas pu lire la séquence reconstruite")
    }
    // export d'une région au milieu du changement de tempo, tempo ×1,5
    if let ex = MidiFile.transformedData(base: midiData, semitones: 2, regionBeats: (a: 10, b: 14), tempoScale: 1.5),
       let ef = MidiFile.load(data: ex) {
        check(ef.notes.count == 8 && ef.notes.allSatisfy { $0.start >= 0 && $0.start < 4 }, "export : 8 notes de la région, recalées à 0 (\(ef.notes.count))")
        check(ef.notes.contains { $0.pitch == 62 }, "export : transposition +2")
        check(abs(ef.tempo.bpm(atBeat: 0) - 90) < 0.01 && abs(ef.tempo.bpm(atBeat: 3) - 225) < 0.01,
              "export : tempo en vigueur au début (60 → 90) puis changement à 12 (150 → 225)")
        check(ef.meters.first?.beatsPerBar == 3 && ef.meters.contains { $0.beat == 2 && $0.beatsPerBar == 4 },
              "export : signatures conservées (\(ef.meters.map { "\($0.beat):\($0.beatsPerBar)" }))")
    } else {
        check(false, "export : région illisible")
    }
} else {
    check(false, "MIDI : fichier de test illisible")
}

// --- Détection du tempo (MIDI converti depuis l'audio : tempo factice à 120)
var lastRawTimes: [Double] = []
func makeTranscription(bpm: Double, origin: Double, seconds: Double, fileBPM: Double, jitter: Double, onGrid: Bool) -> Data {
    lastRawTimes = []
    var seqOpt: MusicSequence?
    NewMusicSequence(&seqOpt)
    let seq = seqOpt!
    var ttOpt: MusicTrack?
    MusicSequenceGetTempoTrack(seq, &ttOpt)
    MusicTrackNewExtendedTempoEvent(ttOpt!, 0, fileBPM)
    var tOpt: MusicTrack?
    MusicSequenceNewTrack(seq, &tOpt)
    var rng = SystemRandomNumberGenerator()
    let sp = 60 / bpm / 4
    var k = 0
    while origin + Double(k) * sp < seconds {
        if k % 4 == 0 || Double.random(in: 0..<1, using: &rng) < 0.45 {
            let t = origin + Double(k) * sp + (onGrid ? 0 : Double.random(in: -jitter...jitter, using: &rng))
            let beat = t * fileBPM / 60
            lastRawTimes.append(t)
            let pitch: UInt8 = k % 4 == 0 ? (k % 16 == 0 ? 36 : 48) : UInt8.random(in: 55...80, using: &rng)
            var m = MIDINoteMessage(channel: 0, note: pitch, velocity: k % 16 == 0 ? 120 : UInt8.random(in: 50...100, using: &rng), releaseVelocity: 0, duration: Float32(sp * 0.9 * fileBPM / 60))
            MusicTrackNewMIDINoteEvent(tOpt!, max(0, beat), &m)
        }
        k += 1
    }
    var out: Unmanaged<CFData>?
    MusicSequenceFileCreateData(seq, .midiType, MusicSequenceFileFlags(rawValue: 0), 480, &out)
    DisposeMusicSequence(seq)
    return out!.takeRetainedValue() as Data
}
func onsets(_ c: MidiFile.Contents) -> [MidiTempoDetector.Onset] {
    c.notes.map { MidiTempoDetector.Onset(t: c.tempo.seconds(atBeat: $0.start), vel: Double($0.vel), pitch: $0.pitch) }
}

for (trueBPM, origin) in [(93.7, 0.37), (128.0, 1.1), (74.2, 0.05), (145.0, 0.6)] {
    let data = makeTranscription(bpm: trueBPM, origin: origin, seconds: 70, fileBPM: 120, jitter: 0.012, onGrid: false)
    let c = MidiFile.load(data: data)!
    let on = onsets(c)
    if trueBPM == 93.7 {   // diagnostic
        func coh(_ x: Double) -> Double { let w = 2 * Double.pi / (60 / x / 4); var re = 0.0, im = 0.0; for o in on { re += cos(w * o.t); im += sin(w * o.t) }; return hypot(re, im) }
        print("DIAG n=\(on.count) notes=\(c.notes.count) tempo=\(c.tempo.points.map { ($0.beat, $0.bpm, $0.sec) }) first=\(on.prefix(5).map { String(format: "%.4f", $0.t) })")
        print("DIAG R 93.60 \(coh(93.6)) 93.70 \(coh(93.7)) 93.79 \(coh(93.79)) 93.90 \(coh(93.9))")
        print("DIAG starts \(c.notes.prefix(6).map { String(format: "%.4f", $0.start) })")
        func cohRaw(_ x: Double) -> Double { let w = 2 * Double.pi / (60 / x / 4); var re = 0.0, im = 0.0; for t in lastRawTimes { re += cos(w * t); im += sin(w * t) }; return hypot(re, im) }
        print("DIAG raw n=\(lastRawTimes.count) R 93.70 \(cohRaw(93.7)) 93.79 \(cohRaw(93.79))")
        let loaded = on.map(\.t).sorted(), raw = lastRawTimes.sorted()
        print("DIAG last raw \(raw.suffix(3)) loaded \(loaded.suffix(3))")
    }
    let t0 = Date()
    guard let d = MidiTempoDetector.detect(on) else { check(false, "tempo \(trueBPM) : rien détecté"); continue }
    let ms = Int(Date().timeIntervalSince(t0) * 1000)
    let beat = 60 / trueBPM
    let ph = ((d.origin - origin) / beat).truncatingRemainder(dividingBy: 1)
    let phErr = min(abs(ph), 1 - abs(ph))
    // un tempo et son double sont tous deux justes musicalement (74 ou 148 BPM) : on vérifie la précision
    let ratio = [1.0, 2.0, 0.5].min { abs(d.bpm / trueBPM - $0) < abs(d.bpm / trueBPM - $1) }!
    check(abs(d.bpm - trueBPM * ratio) < 0.05 * ratio, "tempo détecté \(d.bpm) BPM pour \(trueBPM)\(ratio == 1 ? "" : " (×\(ratio))") (\(ms) ms)")
    check(phErr < 0.03, "tempo \(trueBPM) : temps calés (écart \(String(format: "%.3f", phErr)) temps)")
    check(MidiTempoDetector.shouldReplace(fileTempo: c.tempo, onsets: on, detected: d), "tempo \(trueBPM) : remplace le tempo factice du fichier")
    if trueBPM == 93.7 {
        // export recalé : les notes tombent sur la grille du tempo détecté, au BPM détecté
        let map = TempoMap(bpm: d.bpm, origin: d.origin), ft = c.tempo
        if let ex = MidiFile.transformedData(base: data, semitones: 0, regionBeats: nil,
                                             retime: { map.beat(atSeconds: ft.seconds(atBeat: $0)) }, retimeBPM: d.bpm),
           let ec = MidiFile.load(data: ex) {
            let onGrid = Double(ec.notes.filter { abs($0.start * 4 - ($0.start * 4).rounded()) < 0.15 }.count) / Double(ec.notes.count)
            check(onGrid > 0.9, "export recalé : \(Int(onGrid * 100)) % des notes sur la grille")
            check(abs(ec.tempo.initialBPM - d.bpm) < 0.01 && !ec.tempo.isVariable, "export recalé : tempo \(ec.tempo.initialBPM) BPM")
            check(ec.notes.allSatisfy { $0.start >= 0 } && ec.notes.count == c.notes.count, "export recalé : toutes les notes, aucune avant 0")
            let firstBar = ec.notes.filter { $0.pitch == 36 }.map(\.start).min() ?? -1
            check(abs(firstBar / 4 - (firstBar / 4).rounded()) < 0.05, "export recalé : les temps forts tombent en début de mesure (\(firstBar))")
        } else { check(false, "export recalé illisible") }
    }
}
// un MIDI propre (notes sur sa grille) n'est pas touché
let clean = MidiFile.load(data: makeTranscription(bpm: 120, origin: 0, seconds: 40, fileBPM: 120, jitter: 0, onGrid: true))!
if let d = MidiTempoDetector.detect(onsets(clean)) {
    check(!MidiTempoDetector.shouldReplace(fileTempo: clean.tempo, onsets: onsets(clean), detected: d), "MIDI propre à 120 : tempo du fichier conservé")
}
// ni un MIDI à tempo variable
check(!MidiTempoDetector.shouldReplace(fileTempo: MidiFile.load(data: midiData)!.tempo, onsets: onsets(MidiFile.load(data: midiData)!),
                                       detected: .init(bpm: 100, origin: 0, alignment: 1)), "MIDI à tempo variable : tempo du fichier conservé")

// --- décodage MIDI (UMP, MIDI 1.0)
func ev(_ w: UInt32) -> String { MidiInput.decode(w).map { String(describing: $0) } ?? "nil" }
check(ev(0x2090_3C64) == "noteOn(60, 100)", "décodage note on (\(ev(0x2090_3C64)))")
check(ev(0x2093_3C64) == "noteOn(60, 100)", "décodage note on, canal 4 (omni)")
check(ev(0x2090_3C00) == "noteOff(60)", "décodage note on vélocité 0 = note off")
check(ev(0x2080_3C40) == "noteOff(60)", "décodage note off")
check(ev(0x20E0_0040) == "pitchBend(0.0)", "décodage pitch bend centré (\(ev(0x20E0_0040)))")
check(ev(0x20E0_7F7F).hasPrefix("pitchBend(0.99"), "décodage pitch bend max (\(ev(0x20E0_7F7F)))")
check(ev(0x20B0_4050) == "sustain(true)", "décodage sustain")
check(ev(0x20B0_7B00) == "allNotesOff", "décodage All Notes Off")
check(ev(0x20B0_0740) == "nil", "CC7 ignoré")

// --- note de base tapée au clavier
check(NoteName.parse("C3") == 60, "saisie « C3 » → 60")
check(NoteName.parse("60") == 60, "saisie « 60 » → 60")
check(NoteName.parse(" f#2 ") == 54, "saisie « f#2 » → 54")
check(NoteName.parse("Bb1") == 46 && NoteName.parse("bb1") == 46, "saisie « Bb1 » → 46")
check(NoteName.parse("b3") == 71, "saisie « b3 » → 71 (si, pas bémol)")
check(NoteName.parse("a-1") == 21 && NoteName.parse("C-2") == 0 && NoteName.parse("G8") == 127, "saisie : octaves −2 à 8")
check(NoteName.parse("D") == 62, "saisie sans octave → octave 3")
check(NoteName.parse("H2") == nil && NoteName.parse("") == nil && NoteName.parse("A9") == nil && NoteName.parse("128") == nil, "saisie illisible ou hors limites refusée")
check((0...127).allSatisfy { NoteName.parse(NoteName.name($0)) == $0 }, "saisie : chaque nom affiché se relit")

// --- CoreMIDI : création du client, du port et du port virtuel « AudioLook »
let input = MidiInput()
input.start()
check(input.isRunning, "CoreMIDI : entrée démarrée (\(input.sourceCount) source(s))")
input.stop()

print(failures == 0 ? "\nTous les tests passent." : "\n\(failures) test(s) en échec.")
exit(failures == 0 ? 0 : 1)
