import Cocoa
import Carbon.HIToolbox
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var windowController: NSWindowController?
    private var vc: PlayerViewController?
    private var statusItem: NSStatusItem?
    private var hotKeyRef: EventHotKeyRef?

    private var followSelection = true
    private var pollTimer: Timer?
    private var lastLoadedPath: String?
    private var followItem: NSMenuItem?
    private var autoUpdateItem: NSMenuItem?
    private var loginItem: NSMenuItem?
    private var autoplayItem: NSMenuItem?
    private var detectTempoItem: NSMenuItem?
    private var infoItem: NSMenuItem?
    private var opacityItems: [NSMenuItem] = []
    private let opacityKey = "windowOpacity"
    /// Opacité de la fenêtre (réglée depuis le menu de la barre des menus).
    private var windowOpacity: Double {
        get { let v = UserDefaults.standard.double(forKey: opacityKey); return v > 0.2 ? v : 1 }
        set { UserDefaults.standard.set(newValue, forKey: opacityKey) }
    }

    private let audioExts: Set<String> = ["wav","aif","aiff","aifc","caf","mp3","m4a","aac","flac","ogg","opus","mid","midi"]

    func applicationDidFinishLaunching(_ note: Notification) {
        setupStatusItem()
        // Captures d'écran du README : boucles synthétisées, sans lire la sélection du Finder.
        if DemoData.isEnabled {
            followSelection = false
            // -demoAppearance dark|light : force l'apparence (captures du mode sombre et du mode clair)
            switch UserDefaults.standard.string(forKey: "demoAppearance") {
            case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
            case "light": NSApp.appearance = NSAppearance(named: .aqua)
            default: break
            }
            open(url: DemoData.prepare(), follow: false)
            MainActor.assumeIsolated { Updater.shared.start() }
            return
        }
        registerHotKey()
        startPolling()
        MainActor.assumeIsolated { Updater.shared.start() }
    }

    // MARK: Barre de menus

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "waveform.circle.fill", accessibilityDescription: "AudioLook")
        let menu = NSMenu()
        menu.addItem(withTitle: Lang.t("Open Finder selection", "Ouvrir la sélection du Finder"), action: #selector(openFinderSelection), keyEquivalent: "")
        let follow = NSMenuItem(title: Lang.t("Follow Finder selection", "Suivre la sélection du Finder"), action: #selector(toggleFollow), keyEquivalent: "")
        follow.state = followSelection ? .on : .off
        menu.addItem(follow); followItem = follow
        // Lecture automatique et détection du tempo (désactivables, par ex. pour des bruitages)
        let autoplay = NSMenuItem(title: Lang.t("Play on Open", "Lecture automatique"), action: #selector(toggleAutoplay), keyEquivalent: "")
        autoplay.state = Prefs.autoplay ? .on : .off
        autoplay.toolTip = Lang.t("Start playing as soon as a file is opened or selected in the Finder", "Lancer la lecture dès qu'un fichier est ouvert ou sélectionné dans le Finder")
        menu.addItem(autoplay); autoplayItem = autoplay
        let tempo = NSMenuItem(title: Lang.t("Detect Tempo", "Détecter le tempo"), action: #selector(toggleDetectTempo), keyEquivalent: "")
        tempo.state = Prefs.detectTempo ? .on : .off
        tempo.toolTip = Lang.t("Off: audio files play at their own speed and no tempo is shown, unless the file name gives one (“112 BPM”)",
                               "Désactivé : les fichiers audio jouent à leur vitesse, sans tempo affiché, sauf si le nom du fichier en donne un (« 112 BPM »)")
        menu.addItem(tempo); detectTempoItem = tempo
        let info = NSMenuItem(title: Lang.t("File Info (I)", "Infos du fichier (I)"), action: #selector(toggleInfo), keyEquivalent: "")
        menu.addItem(info); infoItem = info
        menu.addItem(.separator())
        // Transparence de la fenêtre (ancien curseur du pied de fenêtre)
        let opacity = NSMenuItem(title: Lang.t("Window Opacity", "Opacité de la fenêtre"), action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for pct in [100, 90, 80, 70, 60, 50] {
            let i = NSMenuItem(title: "\(pct) %", action: #selector(setOpacity(_:)), keyEquivalent: "")
            i.tag = pct; i.target = self
            i.state = Int((windowOpacity * 100).rounded()) == pct ? .on : .off
            sub.addItem(i); opacityItems.append(i)
        }
        opacity.submenu = sub
        menu.addItem(opacity)
        // Entrée MIDI : quelles entrées écouter, et sur quel canal (menus reconstruits à l'ouverture)
        let midiIn = NSMenuItem(title: Lang.t("MIDI Input", "Entrée MIDI"), action: nil, keyEquivalent: "")
        midiInputMenu.delegate = self; midiIn.submenu = midiInputMenu
        menu.addItem(midiIn)
        let midiCh = NSMenuItem(title: Lang.t("MIDI Channel", "Canal MIDI"), action: nil, keyEquivalent: "")
        midiChannelMenu.delegate = self; midiCh.submenu = midiChannelMenu
        menu.addItem(midiCh)
        menu.addItem(.separator())
        // Ouvrir à la connexion : l'app vit dans la barre des menus, elle est prête dès l'ouverture de session
        let login = NSMenuItem(title: Lang.t("Open at Login", "Ouvrir à la connexion"), action: #selector(toggleOpenAtLogin), keyEquivalent: "")
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login); loginItem = login
        menu.addItem(.separator())
        menu.addItem(withTitle: Lang.t("Check for Updates…", "Rechercher les mises à jour…"), action: #selector(checkForUpdates), keyEquivalent: "")
        let auto = NSMenuItem(title: Lang.t("Check Automatically", "Vérifier automatiquement"), action: #selector(toggleAutoUpdate), keyEquivalent: "")
        auto.state = MainActor.assumeIsolated { Updater.shared.automaticChecks } ? .on : .off
        menu.addItem(auto); autoUpdateItem = auto
        menu.addItem(.separator())
        menu.addItem(withTitle: Lang.t("About", "À propos"), action: #selector(about), keyEquivalent: "")
        // Pas de raccourci : l'app est un agent (LSUIElement) sans menu principal, ⌘Q n'est pas actif.
        menu.addItem(withTitle: Lang.t("Quit", "Quitter"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        for i in menu.items { i.target = self }
        menu.items.last?.target = NSApp
        item.menu = menu
        statusItem = item
    }

    // MARK: Entrée MIDI

    private let midiInputMenu = NSMenu()
    private let midiChannelMenu = NSMenu()

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if menu === midiInputMenu {
            let all = MidiSettings.allSources, chosen = Set(MidiSettings.chosenSources)
            let allItem = NSMenuItem(title: Lang.t("All Inputs", "Toutes les entrées"), action: #selector(chooseAllMidiInputs), keyEquivalent: "")
            allItem.target = self; allItem.state = all ? .on : .off
            menu.addItem(allItem)
            menu.addItem(.separator())
            let sources = MidiSettings.availableSources()
            if sources.isEmpty {
                let none = NSMenuItem(title: Lang.t("No MIDI device connected", "Aucun appareil MIDI branché"), action: nil, keyEquivalent: "")
                none.isEnabled = false; menu.addItem(none)
            }
            for src in sources {
                let i = NSMenuItem(title: src.name, action: #selector(toggleMidiInput(_:)), keyEquivalent: "")
                i.target = self; i.tag = Int(src.id)
                i.state = all ? .mixed : (chosen.contains(src.id) ? .on : .off)
                menu.addItem(i)
            }
            menu.addItem(.separator())
            let port = NSMenuItem(title: Lang.t("“AudioLook” port (from a DAW) is always on", "Port « AudioLook » (depuis un DAW) toujours actif"), action: nil, keyEquivalent: "")
            port.isEnabled = false; menu.addItem(port)
        } else if menu === midiChannelMenu {
            let ch = MidiSettings.channel
            for c in 0...16 {
                let title = c == 0 ? Lang.t("All Channels (Omni)", "Tous les canaux (omni)") : Lang.t("Channel \(c)", "Canal \(c)")
                let i = NSMenuItem(title: title, action: #selector(chooseMidiChannel(_:)), keyEquivalent: "")
                i.target = self; i.tag = c; i.state = c == ch ? .on : .off
                menu.addItem(i)
                if c == 0 { menu.addItem(.separator()) }
            }
        }
    }

    @objc private func toggleAutoplay() {
        Prefs.autoplay.toggle()
        autoplayItem?.state = Prefs.autoplay ? .on : .off
    }
    @objc private func toggleDetectTempo() {
        Prefs.detectTempo.toggle()
        detectTempoItem?.state = Prefs.detectTempo ? .on : .off
        vc?.tempoDetectionChanged()
    }
    @objc private func toggleInfo() {
        guard let vc else { NSSound.beep(); return }
        vc.toggleInfoPanel()
    }

    @objc private func chooseAllMidiInputs() { MidiSettings.allSources = true }

    /// Cocher une entrée passe en mode « entrées choisies » ; la décocher la retire.
    /// Si plus aucune entrée n'est cochée, on revient à « Toutes les entrées ».
    @objc private func toggleMidiInput(_ sender: NSMenuItem) {
        let id = Int32(truncatingIfNeeded: sender.tag)
        var chosen = MidiSettings.allSources ? [] : MidiSettings.chosenSources
        if let k = chosen.firstIndex(of: id) { chosen.remove(at: k) } else { chosen.append(id) }
        MidiSettings.chosenSources = chosen
        MidiSettings.allSources = chosen.isEmpty
    }

    @objc private func chooseMidiChannel(_ sender: NSMenuItem) { MidiSettings.channel = sender.tag }

    @objc private func setOpacity(_ sender: NSMenuItem) {
        windowOpacity = Double(sender.tag) / 100
        for i in opacityItems { i.state = i.tag == sender.tag ? .on : .off }
        windowController?.window?.alphaValue = CGFloat(windowOpacity)
    }

    @objc private func toggleFollow() {
        followSelection.toggle()
        followItem?.state = followSelection ? .on : .off
    }

    @objc private func toggleOpenAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            // refusé (app hors d'Applications, ou à valider par l'utilisateur) : on ouvre les réglages
            SMAppService.openSystemSettingsLoginItems()
        }
        if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        loginItem?.state = service.status == .enabled ? .on : .off
    }

    @objc private func checkForUpdates() {
        MainActor.assumeIsolated { Updater.shared.check(userInitiated: true) }
    }

    @objc private func toggleAutoUpdate() {
        let on = MainActor.assumeIsolated { () -> Bool in
            Updater.shared.automaticChecks.toggle()
            return Updater.shared.automaticChecks
        }
        autoUpdateItem?.state = on ? .on : .off
    }

    @objc private func about() {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let a = NSAlert()
        a.messageText = "AudioLook \(v)"
        a.informativeText = Lang.t(
            "Loop player: waveform, A/B loop, tempo (BPM), transposition and magnetic grid (Signalsmith engine).\n\nSelect an audio file in the Finder to load it automatically.\n\nby blckdvc\n\nFree & open-source — if you feel like it, buy me a few tokens:",
            "Lecteur de boucles : forme d'onde, boucle A/B, tempo (BPM), transposition et grille magnétique (moteur Signalsmith).\n\nSélectionne un fichier audio dans le Finder pour le charger automatiquement.\n\npar blckdvc\n\nLibre et open-source — si le cœur t'en dit, offre-moi quelques tokens :")
        // Badge « buy me tokens » cliquable → PayPal
        if let img = NSImage(named: "buy-me-tokens") {
            let maxW: CGFloat = 300
            let s = min(1, maxW / max(img.size.width, 1))
            let btn = NSButton(frame: NSRect(x: 0, y: 0, width: img.size.width * s, height: img.size.height * s))
            btn.image = img
            btn.imageScaling = .scaleProportionallyUpOrDown
            btn.imagePosition = .imageOnly
            btn.isBordered = false
            btn.target = self; btn.action = #selector(openDonate)
            btn.toolTip = "paypal.me/lbenh"
            a.accessoryView = btn
        }
        a.runModal()
    }
    @objc private func openDonate() {
        if let url = URL(string: "https://paypal.me/lbenh") { NSWorkspace.shared.open(url) }
    }

    // MARK: Ouverture

    @objc func openFinderSelection() {
        if DemoData.isEnabled { return }
        guard let path = finderSelectionPOSIXPath(), !path.isEmpty else { NSSound.beep(); return }
        open(url: URL(fileURLWithPath: path), follow: false)
    }

    func open(url: URL, follow: Bool) {
        let controller: NSWindowController
        if let wc = windowController { controller = wc }
        else {
            let c = PlayerViewController()
            let w = NSWindow(contentViewController: c)
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.titleVisibility = .visible                // titre = nom du fichier, sous-titre = infos (voir syncWindowTitle)
            w.titlebarAppearsTransparent = true
            w.title = "AudioLook"
            w.isMovableByWindowBackground = true        // on déplace par le fond (la forme d'onde ne bouge pas la fenêtre)
            // barre d'outils unifiée et vide : titre et sous-titre alignés sur les boutons de la fenêtre
            w.toolbar = c.makeToolbar()
            w.toolbarStyle = .unified
            w.titlebarSeparatorStyle = .none
            w.setContentSize(NSSize(width: 720, height: 560))   // taille par défaut (trois tuiles côte à côte)
            w.contentMinSize = NSSize(width: 660, height: 500)
            w.center()
            // Mémorise taille + position d'un lancement à l'autre et restaure le dernier cadre.
            if !w.setFrameUsingName("AudioLookMain") { w.center() }
            w.setFrameAutosaveName("AudioLookMain")
            // Si le cadre restauré est hors des écrans connectés (ex. ancien 2e écran débranché),
            // on recentre pour ne pas ouvrir la fenêtre hors de vue.
            let visible = NSScreen.screens.contains { scr in
                let i = scr.visibleFrame.intersection(w.frame)
                return i.width > 120 && i.height > 120
            }
            if !visible { w.center() }
            // un cadre mémorisé par une version précédente (fenêtre plus étroite) est agrandi
            let cs = w.contentRect(forFrameRect: w.frame).size
            if cs.width < 660 || cs.height < 500 {
                w.setContentSize(NSSize(width: max(cs.width, 720), height: max(cs.height, 560)))
            }
            w.alphaValue = DemoData.isEnabled ? 1 : CGFloat(windowOpacity)
            w.level = .floating
            w.delegate = c                              // arrête la lecture à la fermeture (windowWillClose)
            let wc = NSWindowController(window: w)
            windowController = wc; vc = c; controller = wc
        }
        lastLoadedPath = url.path
        if follow {
            // le Finder garde le focus clavier (navigation aux flèches) ; le player
            // suit en arrière-plan. La barre d'espace agit après un clic dans le player.
            controller.window?.orderFront(nil)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            controller.showWindow(nil)
            controller.window?.makeKeyAndOrderFront(nil)
        }
        vc?.open(url: url)
    }

    func application(_ app: NSApplication, open urls: [URL]) {
        if let u = urls.first { open(url: u, follow: false) }
    }

    // MARK: Suivi de la sélection

    private func startPolling() {
        pollTimer?.invalidate()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.pollSelection() }
        RunLoop.main.add(t, forMode: .common)
        pollTimer = t
    }

    private func pollSelection() {
        guard followSelection else { return }
        let path = finderSelectionPOSIXPath() ?? ""
        let isAudio = !path.isEmpty && audioExts.contains((path as NSString).pathExtension.lowercased())
        if isAudio {
            // recharge sur un nouveau fichier audio ; ne pas recharger pendant qu'on agit dans AudioLook
            if path != lastLoadedPath && !NSApp.isActive { open(url: URL(fileURLWithPath: path), follow: true) }
        } else {
            // sélection quittée (vide / dossier / non-audio) → stop + masque, comme Quick Look
            stopFollowing()
        }
    }

    private func stopFollowing() {
        guard lastLoadedPath != nil || (windowController?.window?.isVisible ?? false) else { return }
        vc?.suspend()
        windowController?.window?.orderOut(nil)
        lastLoadedPath = nil
    }

    // MARK: Sélection Finder (AppleScript)

    private func finderSelectionPOSIXPath() -> String? {
        let src = """
        tell application "Finder"
            set sel to selection
            if sel is {} then return ""
            return POSIX path of (item 1 of sel as alias)
        end tell
        """
        var err: NSDictionary?
        let out = NSAppleScript(source: src)?.executeAndReturnError(&err)
        return out?.stringValue
    }

    // MARK: Raccourci global ⌥Espace

    private func registerHotKey() {
        let hotKeyID = EventHotKeyID(signature: OSType(0x4C4C4B31), id: 1)
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return noErr }
            let me = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { me.openFinderSelection() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), hotKeyID,
                            GetApplicationEventTarget(), 0, &hotKeyRef)
    }
}
