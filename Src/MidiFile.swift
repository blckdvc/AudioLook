import AudioToolbox
import Foundation

// MARK: - Note MIDI (temps en beats)

struct MidiNote {
    var pitch: Int      // 0…127
    var start: Double   // en beats (noires)
    var dur: Double     // en beats
    var vel: Int
    var chan: Int
}

// MARK: - Carte des tempos (beats ↔ secondes)

/// Carte des tempos d'un fichier MIDI : convertit les positions musicales (beats) en secondes
/// et inversement, changements de tempo compris. C'est l'échelle de temps du lecteur
/// (AVMIDIPlayer), de la tête de lecture et de la boucle A/B ; le piano-roll, la grille et
/// l'export s'y alignent pour rester synchrones avec ce qu'on entend.
struct TempoMap {
    struct Point { let beat: Double; let bpm: Double; let sec: Double }
    let points: [Point]   // triés, le premier à 0

    /// `events` : (beat, bpm). Avant le premier évènement, le tempo MIDI par défaut est 120.
    init(events: [(beat: Double, bpm: Double)]) {
        var evs: [(beat: Double, bpm: Double)] = []
        for e in events.filter({ $0.bpm > 0 && $0.beat >= 0 }).sorted(by: { $0.beat < $1.beat }) {
            // plusieurs tempos au même instant : le dernier l'emporte
            if let last = evs.last, abs(last.beat - e.beat) < 1e-9 { evs[evs.count - 1] = e } else { evs.append(e) }
        }
        if evs.first.map({ $0.beat > 1e-9 }) ?? true { evs.insert((0, 120), at: 0) }
        var pts: [Point] = []
        var sec = 0.0
        for (i, e) in evs.enumerated() {
            if i > 0 { sec += (e.beat - evs[i - 1].beat) * 60 / evs[i - 1].bpm }
            pts.append(Point(beat: e.beat, bpm: e.bpm, sec: sec))
        }
        points = pts
    }

    /// Tempo constant dont le temps 0 tombe à `origin` secondes (tempo détecté : les temps
    /// d'avant l'origine ont des positions négatives).
    init(bpm: Double, origin: Double) {
        points = [Point(beat: 0, bpm: bpm, sec: origin)]
    }

    var initialBPM: Double { points[0].bpm }
    /// Le tempo change-t-il au cours du morceau ?
    var isVariable: Bool { points.contains { abs($0.bpm - points[0].bpm) > 0.01 } }

    /// Dernier point dont la clé est ≤ x (recherche dichotomique).
    private func index(_ x: Double, _ key: (Point) -> Double) -> Int {
        var lo = 0, hi = points.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if key(points[mid]) <= x { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    func bpm(atBeat b: Double) -> Double { points[index(b) { $0.beat }].bpm }

    func seconds(atBeat b: Double) -> Double {
        let p = points[index(b) { $0.beat }]
        return p.sec + (b - p.beat) * 60 / p.bpm
    }

    func beat(atSeconds s: Double) -> Double {
        let p = points[index(s) { $0.sec }]
        return p.beat + (s - p.sec) * p.bpm / 60
    }
}

/// Signature rythmique à partir d'un beat : longueur de la mesure en noires (6/8 → 3).
struct MidiMeter {
    let beat: Double
    let beatsPerBar: Double
}

// MARK: - Lecture/écriture de fichiers Standard MIDI (SMF) via MusicSequence

enum MidiFile {

    struct Contents {
        let notes: [MidiNote]
        let tempo: TempoMap
        let meters: [MidiMeter]   // au moins une, à 0 (4/4 par défaut)
        let beats: Double          // fin de la dernière note
        let data: Data
    }

    /// Charge un .mid : notes (en beats), carte des tempos, signatures rythmiques, octets bruts.
    static func load(url: URL) -> Contents? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return load(data: data)
    }

    static func load(data: Data) -> Contents? {
        var seqOpt: MusicSequence?
        guard NewMusicSequence(&seqOpt) == noErr, let seq = seqOpt else { return nil }
        defer { DisposeMusicSequence(seq) }
        guard MusicSequenceFileLoadData(seq, data as CFData,
                                        .anyType, MusicSequenceLoadFlags(rawValue: 0)) == noErr
        else { return nil }

        var notes: [MidiNote] = []
        var maxBeat = 0.0
        var meterEvents: [(beat: Double, bpb: Double)] = []
        func scanMeta(_ ts: MusicTimeStamp, _ type: MusicEventType, _ dp: UnsafeRawPointer?) {
            if type == kMusicEventType_Meta, let dp, let bpb = timeSignature(dp) { meterEvents.append((ts, bpb)) }
        }

        var trackCount: UInt32 = 0
        MusicSequenceGetTrackCount(seq, &trackCount)
        for ti in 0..<trackCount {
            var trackOpt: MusicTrack?
            guard MusicSequenceGetIndTrack(seq, ti, &trackOpt) == noErr, let track = trackOpt else { continue }
            forEachEvent(track) { ts, type, dataPtr, _ in
                if type == kMusicEventType_MIDINoteMessage, let dp = dataPtr {
                    let m = dp.load(as: MIDINoteMessage.self)
                    let start = Double(ts), dur = Double(m.duration)
                    notes.append(MidiNote(pitch: Int(m.note), start: start, dur: dur,
                                          vel: Int(m.velocity), chan: Int(m.channel)))
                    maxBeat = max(maxBeat, start + dur)
                } else {
                    scanMeta(ts, type, dataPtr)
                }
            }
        }

        var tempo = TempoMap(events: [])
        var tempoTrackOpt: MusicTrack?
        if MusicSequenceGetTempoTrack(seq, &tempoTrackOpt) == noErr, let tt = tempoTrackOpt {
            tempo = tempoMap(tt)
            forEachEvent(tt) { ts, type, dp, _ in scanMeta(ts, type, dp) }
        }

        return Contents(notes: notes, tempo: tempo, meters: meters(meterEvents),
                        beats: max(maxBeat, 0.0001), data: data)
    }

    /// Carte des tempos d'une piste de tempo.
    static func tempoMap(_ tempoTrack: MusicTrack) -> TempoMap {
        var evs: [(beat: Double, bpm: Double)] = []
        forEachEvent(tempoTrack) { ts, type, dp, _ in
            if type == kMusicEventType_ExtendedTempo, let dp {
                evs.append((ts, dp.load(as: ExtendedTempoEvent.self).bpm))
            }
        }
        return TempoMap(events: evs)
    }

    /// Méta-évènement 0x58 (signature rythmique) → longueur de la mesure en noires.
    private static func timeSignature(_ dp: UnsafeRawPointer) -> Double? {
        guard dp.load(as: UInt8.self) == 0x58 else { return nil }
        let lenOff = MemoryLayout<MIDIMetaEvent>.offset(of: \MIDIMetaEvent.dataLength) ?? 4
        let dataOff = MemoryLayout<MIDIMetaEvent>.offset(of: \MIDIMetaEvent.data) ?? 8
        guard dp.loadUnaligned(fromByteOffset: lenOff, as: UInt32.self) >= 2 else { return nil }
        let num = Double(dp.load(fromByteOffset: dataOff, as: UInt8.self))
        let denPow = Int(dp.load(fromByteOffset: dataOff + 1, as: UInt8.self))
        guard num > 0, denPow <= 6 else { return nil }
        return num * 4 / Double(1 << denPow)
    }

    private static func meters(_ events: [(beat: Double, bpb: Double)]) -> [MidiMeter] {
        var out: [MidiMeter] = []
        for e in events.sorted(by: { $0.beat < $1.beat }) {
            if let last = out.last, abs(last.beat - e.beat) < 1e-9 { out[out.count - 1] = MidiMeter(beat: e.beat, beatsPerBar: e.bpb) }
            else if out.last?.beatsPerBar != e.bpb { out.append(MidiMeter(beat: e.beat, beatsPerBar: e.bpb)) }
        }
        if out.first.map({ $0.beat > 1e-9 }) ?? true { out.insert(MidiMeter(beat: 0, beatsPerBar: 4), at: 0) }
        return out
    }

    /// Reconstruit un SMF : notes transposées de `semitones`, éventuellement limitées à la région
    /// `regionBeats` (en beats, timestamps recalés à 0). On préserve les messages de canal
    /// (changements d'instrument, CC, pitch-bend), la carte des tempos (multipliée par
    /// `tempoScale`) et les signatures rythmiques.
    ///
    /// `retime` (tempo détecté) : convertit un beat du fichier en beat du tempo détecté ; la
    /// séquence est alors écrite à `retimeBPM` (× `tempoScale`), recalée sur ses mesures.
    static func transformedData(base: Data, semitones: Int, regionBeats: (a: Double, b: Double)?,
                                tempoScale: Double = 1, channelVolume: Int? = nil,
                                retime: ((Double) -> Double)? = nil, retimeBPM: Double? = nil) -> Data? {
        var srcOpt: MusicSequence?
        guard NewMusicSequence(&srcOpt) == noErr, let src = srcOpt else { return nil }
        defer { DisposeMusicSequence(src) }
        guard MusicSequenceFileLoadData(src, base as CFData,
                                        .anyType, MusicSequenceLoadFlags(rawValue: 0)) == noErr
        else { return nil }

        var dstOpt: MusicSequence?
        guard NewMusicSequence(&dstOpt) == noErr, let dst = dstOpt else { return nil }
        defer { DisposeMusicSequence(dst) }

        let aB = regionBeats?.a ?? 0
        let bB = regionBeats?.b ?? Double.greatestFiniteMagnitude
        let scale = tempoScale > 0 ? tempoScale : 1
        // position d'arrivée d'un instant du fichier (identité, sauf tempo détecté)
        // Instants arrondis au tick du fichier écrit (480 par noire) : Core Audio écrit fidèlement
        // les positions alignées sur les ticks, mais fait dériver les autres (recalage, test).
        let ppq = 480.0
        let T: (Double) -> Double = { ((retime?($0) ?? $0) * ppq).rounded() / ppq }
        // décalage : début de la région ; export complet recalé → première mesure entière
        let shift: Double = regionBeats != nil ? T(aB) : (retime != nil ? (min(0, T(0)) / 4).rounded(.down) * 4 : 0)

        // Tempo : celui en vigueur au début de la région à t = 0, puis les changements suivants.
        var srcTempoOpt: MusicTrack?, dstTempoOpt: MusicTrack?
        MusicSequenceGetTempoTrack(dst, &dstTempoOpt)
        if let rb = retimeBPM, let dstTempo = dstTempoOpt {
            MusicTrackNewExtendedTempoEvent(dstTempo, 0, rb * scale)
        } else if MusicSequenceGetTempoTrack(src, &srcTempoOpt) == noErr, let srcTempo = srcTempoOpt, let dstTempo = dstTempoOpt {
            let map = tempoMap(srcTempo)
            MusicTrackNewExtendedTempoEvent(dstTempo, 0, map.bpm(atBeat: aB) * scale)
            for p in map.points where p.beat > aB + 1e-9 && p.beat < bB {
                MusicTrackNewExtendedTempoEvent(dstTempo, p.beat - shift, p.bpm * scale)
            }
            // signatures rythmiques (méta 0x58), même logique
            var lastBefore: (ts: MusicTimeStamp, ev: Data)?
            forEachEvent(srcTempo) { ts, type, dp, size in
                guard type == kMusicEventType_Meta, let dp, dp.load(as: UInt8.self) == 0x58, size > 0 else { return }
                let bytes = Data(bytes: dp, count: Int(size))
                if ts <= aB + 1e-9 { lastBefore = (ts, bytes) }
                else if ts < bB { addMeta(dstTempo, ts - shift, bytes) }
            }
            if let lb = lastBefore { addMeta(dstTempo, 0, lb.ev) }
        }

        // Pistes
        var trackCount: UInt32 = 0
        MusicSequenceGetTrackCount(src, &trackCount)
        for ti in 0..<trackCount {
            var srcTrackOpt: MusicTrack?
            guard MusicSequenceGetIndTrack(src, ti, &srcTrackOpt) == noErr, let srcTrack = srcTrackOpt else { continue }
            var dstTrackOpt: MusicTrack?
            guard MusicSequenceNewTrack(dst, &dstTrackOpt) == noErr, let dstTrack = dstTrackOpt else { continue }

            forEachEvent(srcTrack) { ts, type, dp, _ in
                guard let dp else { return }
                switch type {
                case kMusicEventType_MIDINoteMessage:
                    guard regionBeats == nil || (ts >= aB && ts < bB) else { return }
                    var m = dp.load(as: MIDINoteMessage.self)
                    let p = Int(m.note) + semitones
                    guard p >= 0 && p <= 127 else { return }
                    m.note = UInt8(p)
                    var end = ts + Double(m.duration)
                    if regionBeats != nil { end = min(end, bB) }
                    m.duration = Float32(max(1 / ppq, T(end) - T(ts)))
                    MusicTrackNewMIDINoteEvent(dstTrack, max(0, T(ts) - shift), &m)
                case kMusicEventType_MIDIChannelMessage:
                    guard ts <= bB else { return }
                    var c = dp.load(as: MIDIChannelMessage.self)
                    MusicTrackNewMIDIChannelEvent(dstTrack, max(0, T(ts) - shift), &c)
                default:
                    break
                }
            }
        }

        // Volume : contrôleur « Channel Volume » (CC7) à t=0 sur les 16 canaux (niveau, sans toucher au timbre).
        if let cv = channelVolume {
            var tOpt: MusicTrack?
            if MusicSequenceNewTrack(dst, &tOpt) == noErr, let t = tOpt {
                let v = UInt8(max(0, min(127, cv)))
                for ch in 0..<16 {
                    var m = MIDIChannelMessage(status: UInt8(0xB0 + ch), data1: 7, data2: v, reserved: 0)
                    MusicTrackNewMIDIChannelEvent(t, 0, &m)
                }
            }
        }

        var outData: Unmanaged<CFData>?
        guard MusicSequenceFileCreateData(dst, .midiType, MusicSequenceFileFlags(rawValue: 0),
                                          Int16(ppq), &outData) == noErr, let cf = outData else { return nil }
        return cf.takeRetainedValue() as Data
    }

    /// Recopie un méta-évènement (octets bruts d'un MIDIMetaEvent) dans une piste.
    private static func addMeta(_ track: MusicTrack, _ ts: MusicTimeStamp, _ bytes: Data) {
        bytes.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            // copie alignée : le MIDIMetaEvent est suivi de ses données
            let buf = UnsafeMutableRawPointer.allocate(byteCount: max(raw.count, MemoryLayout<MIDIMetaEvent>.size),
                                                       alignment: MemoryLayout<MIDIMetaEvent>.alignment)
            defer { buf.deallocate() }
            buf.initializeMemory(as: UInt8.self, repeating: 0, count: max(raw.count, MemoryLayout<MIDIMetaEvent>.size))
            buf.copyMemory(from: base, byteCount: raw.count)
            MusicTrackNewMetaEvent(track, ts, buf.assumingMemoryBound(to: MIDIMetaEvent.self))
        }
    }

    static func forEachEvent(_ track: MusicTrack,
                             _ body: (MusicTimeStamp, MusicEventType, UnsafeRawPointer?, UInt32) -> Void) {
        var iterOpt: MusicEventIterator?
        guard NewMusicEventIterator(track, &iterOpt) == noErr, let iter = iterOpt else { return }
        defer { DisposeMusicEventIterator(iter) }
        var has: DarwinBoolean = false
        MusicEventIteratorHasCurrentEvent(iter, &has)
        while has.boolValue {
            var ts: MusicTimeStamp = 0
            var type: MusicEventType = 0
            var dataPtr: UnsafeRawPointer?
            var size: UInt32 = 0
            MusicEventIteratorGetEventInfo(iter, &ts, &type, &dataPtr, &size)
            body(ts, type, dataPtr, size)
            MusicEventIteratorNextEvent(iter)
            MusicEventIteratorHasCurrentEvent(iter, &has)
        }
    }
}
