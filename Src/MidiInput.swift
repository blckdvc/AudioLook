import CoreMIDI
import Foundation

/// Entrée MIDI : écoute les sources MIDI choisies (toutes par défaut : claviers, contrôleurs, IAC…)
/// et publie une destination virtuelle « AudioLook » qu'un DAW (Logic, DP…) peut viser
/// comme sortie MIDI d'une piste. Canal : omni par défaut, ou un seul canal (1…16).
/// Le choix se fait dans le menu de la barre des menus (voir `MidiSettings`).
///
/// `onEvent` est appelé sur le thread MIDI (pas le thread principal) : le gestionnaire doit
/// être thread-safe et renvoyer vers le main thread ce qui touche à l'interface.
final class MidiInput: @unchecked Sendable {
    var onEvent: (@Sendable (MidiEvent) -> Void)?

    private var client = MIDIClientRef()
    private var port = MIDIPortRef()
    private var destination = MIDIEndpointRef()
    private var connected: [MIDIEndpointRef] = []
    private(set) var isRunning = false

    /// Nombre de sources physiques/logicielles actuellement écoutées.
    var sourceCount: Int { connected.count }
    var onSourcesChanged: (() -> Void)?

    /// Canal écouté (1…16), 0 = omni. Lu sur le thread MIDI.
    private var channel = 0
    private var settingsObserver: NSObjectProtocol?

    init() {
        channel = MidiSettings.channel
        settingsObserver = NotificationCenter.default.addObserver(forName: MidiSettings.changed, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.channel = MidiSettings.channel
            self.connectSources()
        }
    }

    func start() {
        guard !isRunning else { return }
        let st = MIDIClientCreateWithBlock("AudioLook" as CFString, &client) { [weak self] note in
            // branchement / débranchement d'un appareil → on se reconnecte à toutes les sources
            if note.pointee.messageID == .msgSetupChanged {
                DispatchQueue.main.async { self?.connectSources() }
            }
        }
        guard st == noErr else { return }
        let receive: MIDIReceiveBlock = { [weak self] list, _ in self?.receive(list) }
        guard MIDIInputPortCreateWithProtocol(client, "AudioLook In" as CFString, ._1_0, &port, receive) == noErr else {
            MIDIClientDispose(client); client = 0; return
        }
        // destination virtuelle : visible dans les DAW comme sortie MIDI « AudioLook »
        _ = MIDIDestinationCreateWithProtocol(client, "AudioLook" as CFString, ._1_0, &destination, receive)
        isRunning = true
        connectSources()
    }

    func stop() {
        guard isRunning else { return }
        for src in connected { MIDIPortDisconnectSource(port, src) }
        connected = []
        if destination != 0 { MIDIEndpointDispose(destination); destination = 0 }
        MIDIPortDispose(port); port = 0
        MIDIClientDispose(client); client = 0
        isRunning = false
        onEvent?(.allNotesOff)
        onSourcesChanged?()
    }

    private func connectSources() {
        guard isRunning else { return }
        for src in connected { MIDIPortDisconnectSource(port, src) }
        connected = []
        let all = MidiSettings.allSources, chosen = Set(MidiSettings.chosenSources)
        for i in 0..<MIDIGetNumberOfSources() {
            let src = MIDIGetSource(i)
            guard src != 0 else { continue }
            if !all && !chosen.contains(MidiSettings.uniqueID(src)) { continue }   // entrée non choisie
            if MIDIPortConnectSource(port, src, nil) == noErr { connected.append(src) }
        }
        onSourcesChanged?()
    }

    // MARK: Décodage (Universal MIDI Packets, protocole MIDI 1.0)

    /// Taille (en mots de 32 bits) de chaque type de message UMP.
    private static let umpWords: [Int] = [1, 1, 1, 2, 2, 4, 1, 1, 2, 2, 2, 3, 3, 4, 4, 4]

    private func receive(_ list: UnsafePointer<MIDIEventList>) {
        guard let handler = onEvent else { return }
        let wanted = channel
        for packet in list.unsafeSequence() {
            let count = Int(packet.pointee.wordCount)
            var payload = packet.pointee.words
            withUnsafeBytes(of: &payload) { raw in
                let words = raw.bindMemory(to: UInt32.self)
                var i = 0
                while i < min(count, words.count) {
                    let w = words[i]
                    let type = Int(w >> 28)
                    // voix de canal MIDI 1.0, sur le canal choisi (ou tous en omni)
                    if type == 0x2, wanted == 0 || Int((w >> 16) & 0x0F) + 1 == wanted, let e = MidiInput.decode(w) { handler(e) }
                    i += MidiInput.umpWords[type]
                }
            }
        }
    }

    static func decode(_ w: UInt32) -> MidiEvent? {
        let status = UInt8((w >> 16) & 0xF0)
        let d1 = UInt8((w >> 8) & 0x7F)
        let d2 = UInt8(w & 0x7F)
        switch status {
        case 0x90: return d2 > 0 ? .noteOn(d1, d2) : .noteOff(d1)
        case 0x80: return .noteOff(d1)
        case 0xE0:
            let v = Int(d1) | (Int(d2) << 7)          // 0 … 16383, centre 8192
            return .pitchBend(max(-1, min(1, Double(v - 8192) / 8192)))
        case 0xB0:
            switch d1 {
            case 64: return .sustain(d2 >= 64)        // pédale de sustain
            case 120, 123: return .allNotesOff        // All Sound Off / All Notes Off
            default: return nil
            }
        default: return nil
        }
    }

    deinit {
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
        stop()
    }
}

/// Réglages de l'entrée MIDI (menu de la barre des menus) : entrées écoutées et canal.
enum MidiSettings {
    static let changed = Notification.Name("AudioLookMidiSettingsChanged")
    private static let allKey = "midiAllSources", chosenKey = "midiChosenSources", channelKey = "midiChannel"
    private static var d: UserDefaults { .standard }

    /// Écouter toutes les entrées (par défaut), ou seulement celles choisies.
    static var allSources: Bool {
        get { d.object(forKey: allKey) as? Bool ?? true }
        set { d.set(newValue, forKey: allKey); notify() }
    }
    /// Identifiants uniques CoreMIDI des entrées choisies (conservés même débranchées).
    static var chosenSources: [Int32] {
        get { (d.array(forKey: chosenKey) as? [NSNumber])?.map { $0.int32Value } ?? [] }
        set { d.set(newValue.map { NSNumber(value: $0) }, forKey: chosenKey); notify() }
    }
    /// Canal écouté : 0 = omni, sinon 1…16.
    static var channel: Int {
        get { max(0, min(16, d.integer(forKey: channelKey))) }
        set { d.set(newValue, forKey: channelKey); notify() }
    }
    private static func notify() { NotificationCenter.default.post(name: changed, object: nil) }

    /// Entrées MIDI présentes : identifiant unique et nom affiché (« Appareil · Port »).
    static func availableSources() -> [(id: Int32, name: String)] {
        (0..<MIDIGetNumberOfSources()).compactMap { i in
            let src = MIDIGetSource(i)
            guard src != 0 else { return nil }
            return (uniqueID(src), displayName(src))
        }
    }
    static func uniqueID(_ obj: MIDIObjectRef) -> Int32 {
        var v: Int32 = 0; MIDIObjectGetIntegerProperty(obj, kMIDIPropertyUniqueID, &v); return v
    }
    private static func displayName(_ obj: MIDIObjectRef) -> String {
        var str: Unmanaged<CFString>?
        if MIDIObjectGetStringProperty(obj, kMIDIPropertyDisplayName, &str) == noErr, let s = str?.takeRetainedValue() { return s as String }
        if MIDIObjectGetStringProperty(obj, kMIDIPropertyName, &str) == noErr, let s = str?.takeRetainedValue() { return s as String }
        return "MIDI"
    }
}
