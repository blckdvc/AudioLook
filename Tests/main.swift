import AVFoundation
import AudioToolbox

// Tests du sampler MIDI, rendus hors-ligne (aucune carte son ni clavier nécessaires) :
// swiftc … Tests/main.swift Src/SamplerVoices.swift Src/MidiInput.swift Src/MidiFile.swift Src/MidiTempoDetector.swift Src/SampleHints.swift Src/LoudnessMatch.swift Src/ReleaseNotes.swift Src/ChunkTags.swift -framework AVFoundation -framework CoreMIDI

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

// --- one shot : une touche lance la région jusqu'au bout, relâchée ou non
sampler.setOneShot(true)
sampler.handle(.noteOn(72, 127))
_ = render(0.05)
sampler.handle(.noteOff(72))
_ = render(0.05)
check(rms(render(0.2)) > 0.3, "one shot : continue après le relâchement de la touche")
check(sampler.playheadFrame != nil, "one shot : la tête de lecture suit la note relâchée")
a = render(0.4)
check(rms(a[(a.count / 2)...]) < 1e-4, "one shot : s'arrête à la fin de la région (0,5 s à l'octave)")
sampler.handle(.noteOn(60, 127))
sampler.allNotesOff()
_ = render(0.03)
check(rms(render(0.1)) < 1e-4, "one shot : « tout couper » arrête la note")
sampler.setOneShot(false)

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

// --- Fidélité du temps : fichier écrit à la main (ticks exacts) → lecture → réécriture
/// SMF format 0, 480 ticks par noire, 120 BPM, notes aux ticks donnés (durée 60 ticks).
func handMadeSMF(ticks: [Int]) -> Data {
    var ev: [(tick: Int, bytes: [UInt8])] = [(0, [0xFF, 0x51, 0x03, 0x07, 0xA1, 0x20])]
    for (i, t) in ticks.enumerated() {
        let p = UInt8(48 + i % 24)
        ev.append((t, [0x90, p, 100])); ev.append((t + 60, [0x80, p, 0]))
    }
    ev.sort { $0.tick < $1.tick || ($0.tick == $1.tick && $0.bytes[0] == 0x80) }
    var trk: [UInt8] = []
    var last = 0
    for e in ev {
        var d = e.tick - last
        var vlq: [UInt8] = [UInt8(d & 0x7F)]
        d >>= 7
        while d > 0 { vlq.insert(UInt8(d & 0x7F) | 0x80, at: 0); d >>= 7 }
        trk += vlq
        trk += e.bytes
        last = e.tick
    }
    trk += [0x00, 0xFF, 0x2F, 0x00]
    func be32(_ x: Int) -> [UInt8] { [UInt8((x >> 24) & 0xFF), UInt8((x >> 16) & 0xFF), UInt8((x >> 8) & 0xFF), UInt8(x & 0xFF)] }
    var bytes: [UInt8] = [0x4D, 0x54, 0x68, 0x64]
    bytes += be32(6)
    bytes += [0, 0, 0, 1, 0x01, 0xE0]
    bytes += [0x4D, 0x54, 0x72, 0x6B]
    bytes += be32(trk.count)
    bytes += trk
    return Data(bytes)
}
do {
    var g = SystemRandomNumberGenerator()
    var t = 0, ticks: [Int] = []
    for _ in 0..<600 { t += Int.random(in: 1...257, using: &g); ticks.append(t) }   // ~ 2 min, positions quelconques
    let orig = handMadeSMF(ticks: ticks)
    let c = MidiFile.load(data: orig)!
    let readErr = zip(c.notes.map(\.start).sorted(), ticks.map { Double($0) / 480 }).map { abs($0 - $1) }.max() ?? 1
    check(readErr < 1e-4, "lecture d'un MIDI : positions exactes (écart max \(String(format: "%.6f", readErr)) temps)")
    // chemin de lecture de l'app : séquence reconstruite (volume) puis relue
    let rebuilt = MidiFile.transformedData(base: orig, semitones: 0, regionBeats: nil, channelVolume: 100)!
    let r = MidiFile.load(data: rebuilt)!
    let drift = zip(r.notes.map(\.start).sorted(), ticks.map { Double($0) / 480 }).map { abs($0 - $1) }.max() ?? 1
    check(drift * 0.5 < 0.001, "séquence reconstruite pour la lecture : pas de dérive (écart max \(String(format: "%.2f", drift * 500)) ms à 120 BPM)")
    let durErr = zip(r.notes.sorted { $0.start < $1.start }.map(\.dur), c.notes.sorted { $0.start < $1.start }.map(\.dur)).map { abs($0 - $1) }.max() ?? 1
    check(durErr * 0.5 < 0.001, "séquence reconstruite : durées conservées (écart max \(String(format: "%.2f", durErr * 500)) ms)")
}

// --- Détection du tempo (MIDI converti depuis l'audio : tempo factice à 120)
func makeTranscription(bpm: Double, origin: Double, seconds: Double, fileBPM: Double, jitter: Double, onGrid: Bool) -> Data {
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
            let beat = (t * fileBPM / 60 * 480).rounded() / 480   // au tick, comme un vrai fichier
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

// --- Nom du fichier : tempo et tonalité
check(SampleHints.bpm(fromName: "Guitar Harmonics 112 BPM Dm") == 112, "nom : « 112 BPM » → 112")
check(SampleHints.bpm(fromName: "drum_loop_120bpm") == 120 && SampleHints.bpm(fromName: "BPM90_perc") == 90, "nom : « 120bpm », « BPM90 »")
check(SampleHints.bpm(fromName: "Pad 87.5 bpm") == 87.5, "nom : tempo décimal 87.5")
check(SampleHints.bpm(fromName: "Kick 808") == nil && SampleHints.bpm(fromName: "Wrenfield Drums 120") == nil, "nom : un nombre seul n'est pas un tempo")
check(SampleHints.key(fromName: "Guitar Harmonics 112 BPM Dm")?.name == "Dm", "nom : tonalité « Dm »")
check(SampleHints.key(fromName: "Keys_F#min_100")?.name == "F#m" && SampleHints.key(fromName: "Brass Bb 90bpm")?.name == "Bb", "nom : « F#min », « Bb »")
check(SampleHints.key(fromName: "Strings A minor")?.name == "Am" && SampleHints.key(fromName: "Choir C major")?.name == "C", "nom : « A minor », « C major »")
check(SampleHints.key(fromName: "Bass Take A") == nil && SampleHints.key(fromName: "Amb Texture") == nil && SampleHints.key(fromName: "Bbass loop") == nil, "nom : pas de fausse tonalité")
check(SampleHints.key(fromName: "x Dm")?.transposed(2).name == "Em" && SampleHints.key(fromName: "x Ebm")?.transposed(-1).name == "Dm", "tonalité transposée")

// --- Même volume : deux sinus à 12 dB d'écart sont ramenés au même niveau
func sineFrames(_ amp: Float, seconds: Double = 1, rate: Double = 44_100) -> [[Float]] {
    let n = Int(seconds * rate)
    let ch = (0..<n).map { amp * Float(sin(2 * Double.pi * 440 * Double($0) / rate)) }
    return [ch, ch]
}
let gLoud = LoudnessMatch.gain(frames: sineFrames(0.8), sampleRate: 44_100)
let gSoft = LoudnessMatch.gain(frames: sineFrames(0.2), sampleRate: 44_100)
check(abs(LoudnessMatch.dB(gSoft) - LoudnessMatch.dB(gLoud) - 12) < 0.3, "même volume : 12 dB de plus pour le son 4× plus faible (\(LoudnessMatch.dB(gLoud)) / \(LoudnessMatch.dB(gSoft)) dB)")
check(0.8 * gLoud <= 0.9 && 0.2 * gSoft <= 0.9, "même volume : la crête reste sous −1 dBFS")
check(LoudnessMatch.gain(frames: [[Float](repeating: 0, count: 44_100)], sampleRate: 44_100) == 1, "même volume : silence inchangé")
// un son court suivi de silence n'est pas jugé plus faible que le même son sans silence
let short = sineFrames(0.3, seconds: 0.5)
let padded = short.map { $0 + [Float](repeating: 0, count: 88_200) }
check(abs(LoudnessMatch.dB(LoudnessMatch.gain(frames: short, sampleRate: 44_100)) - LoudnessMatch.dB(LoudnessMatch.gain(frames: padded, sampleRate: 44_100))) < 0.5, "même volume : les silences ne comptent pas")

// --- Notes de version : lignes de suite recollées, balisage retiré
let notes = ReleaseNotes.blocks("""
- **No more crackling.** Dragging the handles
  restarted playback, see `setLoop` and [the PR](https://example.com/pr).
- Second item

Plain paragraph
on two lines.
### Fixed
""")
check(notes.count == 4, "notes : 4 blocs (2 puces, 1 paragraphe, 1 titre) — \(notes.count)")
check(notes.first?.bullet == true && notes.first?.text.contains("handles restarted") == true, "notes : ligne de suite recollée à sa puce")
check(notes.count > 2 && notes[2].text == "Plain paragraph on two lines." && !notes[2].bullet, "notes : paragraphe recollé")
check(notes.last?.heading == true && notes.last?.text == "Fixed", "notes : titre sans dièses")
let runs = ReleaseNotes.runs(notes.first?.text ?? "")
check(runs.first == ReleaseNotes.Run(text: "No more crackling.", bold: true, code: false), "notes : gras sans astérisques")
check(runs.contains(ReleaseNotes.Run(text: "setLoop", bold: false, code: true)), "notes : code sans accents graves")
check(runs.map(\.text).joined().hasSuffix("see setLoop and the PR."), "notes : lien réduit à son texte")

// --- Métadonnées des WAV (bext, LIST/INFO, iXML) et des AIFF, lues sans charger l'audio
func le32(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24 & 0xFF)] }
func be32(_ v: Int) -> [UInt8] { Array(le32(v).reversed()) }
func fixed(_ s: String, _ n: Int) -> [UInt8] { Array((Array(s.utf8) + [UInt8](repeating: 0, count: n)).prefix(n)) }
func chunk(_ id: String, _ payload: [UInt8], be: Bool = false) -> [UInt8] {
    var c: [UInt8] = Array(id.utf8)
    c += be ? be32(payload.count) : le32(payload.count)
    c += payload
    if payload.count & 1 == 1 { c.append(0) }
    return c
}
var bext: [UInt8] = fixed("Door slam, heavy wood", 256)
bext += fixed("Ludo SFX", 32); bext += fixed("REF42", 32)
bext += fixed("2026-12-18", 10); bext += fixed("22-15-00", 8)
bext += [UInt8](repeating: 0, count: 264)
var info: [UInt8] = Array("INFO".utf8)
info += chunk("INAM", Array("Door Slam 01\0".utf8)); info += chunk("ICOP", Array("CC0\0".utf8))
let ixml = Array("<BWFXML><USER><CATEGORY>DOORS</CATEGORY><LIBRARY>Home &amp; Garden</LIBRARY></USER></BWFXML>".utf8)
var fmtBody: [UInt8] = [1, 0, 2, 0]
fmtBody += le32(44_100); fmtBody += le32(44_100 * 4); fmtBody += [4, 0, 16, 0]
var body: [UInt8] = chunk("fmt ", fmtBody)
body += chunk("bext", bext); body += chunk("data", [UInt8](repeating: 0, count: 8))
body += chunk("LIST", info); body += chunk("iXML", ixml)
var wav: [UInt8] = Array("RIFF".utf8)
wav += le32(body.count + 4); wav += Array("WAVE".utf8); wav += body
let wavURL = FileManager.default.temporaryDirectory.appendingPathComponent("audiolook-tags.wav")
try! Data(wav).write(to: wavURL)
let wt = ChunkTags.read(wavURL)
check(wt["description"] == "Door slam, heavy wood", "WAV : description BWF (\(wt["description"] ?? "–"))")
check(wt["originator"] == "Ludo SFX" && wt["reference"] == "REF42", "WAV : auteur et référence BWF")
check(wt["date"] == "2026-12-18 22:15:00", "WAV : date et heure BWF (\(wt["date"] ?? "–"))")
check(wt["title"] == "Door Slam 01" && wt["copyright"] == "CC0", "WAV : titre et copyright LIST/INFO (après le chunk data)")
check(wt["category"] == "DOORS" && wt["library"] == "Home & Garden", "WAV : catégorie et banque iXML")
var aifBody: [UInt8] = chunk("NAME", Array("Rain loop".utf8), be: true)
aifBody += chunk("AUTH", Array("Someone".utf8), be: true)
var aif: [UInt8] = Array("FORM".utf8)
aif += be32(aifBody.count + 4); aif += Array("AIFF".utf8); aif += aifBody
let aifURL = FileManager.default.temporaryDirectory.appendingPathComponent("audiolook-tags.aif")
try! Data(aif).write(to: aifURL)
let at = ChunkTags.read(aifURL)
check(at["title"] == "Rain loop" && at["originator"] == "Someone", "AIFF : titre et auteur (chunk impair aligné)")

// --- CoreMIDI : création du client, du port et du port virtuel « AudioLook »
let input = MidiInput()
input.start()
check(input.isRunning, "CoreMIDI : entrée démarrée (\(input.sourceCount) source(s))")
input.stop()

print(failures == 0 ? "\nTous les tests passent." : "\n\(failures) test(s) en échec.")
exit(failures == 0 ? 0 : 1)
