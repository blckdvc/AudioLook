import Cocoa
import AVFoundation

final class PlayerViewController: NSViewController, NSWindowDelegate {
    private let waveform = WaveformView()
    private let titleLabel = NSTextField(labelWithString: Lang.t("No file", "Aucun fichier"))
    private let infoLabel = NSTextField(labelWithString: "")
    private let timeLabel = NSTextField(labelWithString: "0:00.0")
    private let backButton = RoundButton()
    private let playButton = RoundButton()
    private let loopButton = RoundButton()
    private let wholeButton = RoundButton()          // « Tout » dans la pastille A/B
    private let chipA = NSTextField(labelWithString: "0:00.00")
    private let chipB = NSTextField(labelWithString: "0:00.00")

    private let volSlider = ResetSlider()
    private let pitchSlider = ResetSlider()
    private let pitchValue = ValueField()
    private let pitchUnit = NSTextField(labelWithString: Lang.t("semitones", "demi-tons"))

    // Tempo (remplace la vitesse %)
    private let srcBPMField = ValueField()      // BPM détecté / source (éditable)
    private let tgtSlider = ResetSlider()        // BPM cible
    private let tgtField = ValueField()
    private var sourceBPM: Double = 120
    private var targetBPM: Double = 120
    private var sourceDuration: Double = 0
    private var bpmFromName = false              // tempo lu dans le nom du fichier (« 112 BPM »)
    /// Tempo actif (interrupteur de la tuile Tempo). Coupé (bruitages, ambiances) : pas de détection,
    /// le fichier est joué à sa vitesse, la tuile est grisée et le tempo n'est pas affiché.
    private var tempoKnown: Bool { tempoToggle.state == .on }
    private let tempoToggle = NSSwitch()
    private var tempoDimmed: [NSView] = []          // éléments de la tuile Tempo grisés quand le tempo est coupé
    private let autoplayBadge = RoundButton()       // pastille « lecture automatique » posée sur le bouton Lecture
    private let infoButton = RoundButton()          // ouvre le tiroir des infos du fichier
    private var fileKey: SampleHints.Key?        // tonalité lue dans le nom du fichier (« Dm »)
    /// Tempo verrouillé : le tempo cible reste le même d'un fichier à l'autre (le tempo du morceau).
    private let tempoLockButton = RoundButton()
    private let tempoLockKey = "tempoLock", lockedBPMKey = "lockedBPM"
    private var tempoLocked: Bool {
        get { !DemoData.isEnabled && UserDefaults.standard.bool(forKey: tempoLockKey) }
        set { if !DemoData.isEnabled { UserDefaults.standard.set(newValue, forKey: tempoLockKey) } }
    }
    private var lockedBPM: Double {
        get { let v = UserDefaults.standard.double(forKey: lockedBPMKey); return v >= 40 ? v : 120 }
        set { if !DemoData.isEnabled { UserDefaults.standard.set(newValue, forKey: lockedBPMKey) } }
    }

    // Lecture au même volume (chaque fichier ramené au même niveau)
    private let levelButton = RoundButton()
    private let matchLevelKey = "matchLevel"
    private var matchGain: Float = 1             // gain calculé pour le fichier en cours

    // Grille
    private let gridToggle = NSSwitch()
    private let gridSegment = NSSegmentedControl()
    private let gridValue = NSTextField(labelWithString: "1/4")
    private let gridUnit = NSTextField(labelWithString: "")
    private let midiDot = NSView()                   // pastille d'état du MIDI
    private let beatsField = ValueField()

    private let bypassButton = RoundButton()         // « Original » : écouter sans traitement

    // Clavier MIDI → sampler (mode varispeed : la note de base joue l'échantillon tel quel)
    private let midiToggle = NSSwitch()
    private let rootField = ValueField()
    private var rootNote = 60
    private let midiModePopup = NSPopUpButton()
    private let midiStatus = NSTextField(labelWithString: "")
    private let midiIn = MidiInput()
    private var midiNoteClear: DispatchWorkItem?
    private let midiEnabledKey = "midiInEnabled", midiRootKey = "midiRootNote", midiLoopKey = "midiLoopMode", midiModeKey = "midiPlayMode"
    /// Modes du clavier MIDI, dans l'ordre du menu : une fois (tant que tenu), one shot (jusqu'au bout), boucle A/B.
    private enum MidiMode: Int { case once = 0, oneShot = 1, loop = 2 }
    private var midiMode: MidiMode { MidiMode(rawValue: midiModePopup.indexOfSelectedItem) ?? .once }
    private let infoPanel = FileInfoPanel()

    private let player = LoopPlayer()
    private let midi = MidiPlayer()
    private var isMidi = false
    private var active: PlaybackEngine { isMidi ? midi : player }
    private let analyzer = WaveformAnalyzer()
    private var timer: Timer?
    private var reprocessTimer: Timer?
    private var currentURL: URL?
    private var siblings: [URL] = []
    private var index = 0
    private var keyMonitor: Any?

    private let gridDivs: [Double] = [0.03125, 0.0625, 0.125, 0.25, 0.5, 1.0, 4.0]   // 1/128 … 1/4, mesure

    private func sym(_ n: String) -> NSImage { NSImage(systemSymbolName: n, accessibilityDescription: nil) ?? NSImage(size: NSSize(width: 1, height: 1)) }

    override func loadView() {
        // Fond translucide (matériau système) : la fenêtre prend la couleur du bureau, en clair comme en sombre.
        // Barre du haut : seulement le titre (nom du fichier) et le sous-titre (infos) natifs de la fenêtre.
        let root = GlassView(frame: NSRect(x: 0, y: 0, width: 720, height: 560))
        titleLabel.lineBreakMode = .byTruncatingMiddle
        infoLabel.lineBreakMode = .byTruncatingTail

        // ── Forme d'onde : carte claire, règle de temps, pastille A/B posée dessus
        waveform.onSeek = { [weak self] f in self?.active.seek(toGlobal: f); self?.refresh() }
        waveform.onLoopChange = { [weak self] a, b in self?.active.setLoopRegion(a: a, b: b); self?.refresh() }
        waveform.provideURL = { [weak self] in self?.exportURL() }   // glisser la forme d'onde = exporter
        waveform.onSpace = { [weak self] in self?.togglePlay() }      // barre d'espace → lecture / pause
        waveform.toolTip = Lang.t("Drag across the upper half to set the A/B loop · drag the lower half to a DAW / Finder · click to seek · scroll to zoom (⇧ to pan) · I: file info",
                                  "Glissez dans la moitié haute pour tracer la boucle A/B · glissez la moitié basse vers un DAW / le Finder · clic : se positionner · molette : zoom (⇧ : défiler) · I : infos du fichier")
        let waveCard = SurfaceView(fill: UIStyle.waveFill)
        waveform.translatesAutoresizingMaskIntoConstraints = false
        waveCard.addSubview(waveform)
        let chip = makeLoopChip()
        waveCard.addSubview(chip)
        NSLayoutConstraint.activate([
            waveform.leadingAnchor.constraint(equalTo: waveCard.leadingAnchor),
            waveform.trailingAnchor.constraint(equalTo: waveCard.trailingAnchor),
            waveform.topAnchor.constraint(equalTo: waveCard.topAnchor),
            waveform.bottomAnchor.constraint(equalTo: waveCard.bottomAnchor),
            chip.leadingAnchor.constraint(equalTo: waveCard.leadingAnchor, constant: 10),
            chip.bottomAnchor.constraint(equalTo: waveCard.bottomAnchor, constant: -12),
        ])

        // ── Transport sous l'onde : temps à gauche · retour, lecture, boucle au centre · Original et volume à droite
        timeLabel.lineBreakMode = .byClipping
        timeLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        configureRound(backButton, "backward.end.fill", #selector(backToStart), size: 34, point: 13)
        backButton.toolTip = Lang.t("Back to the start of the loop", "Retour au début de la boucle")
        configureRound(playButton, "play.fill", #selector(togglePlay), size: 46, point: 18)
        playButton.contentTintColor = .white; playButton.glow = true
        playButton.toolTip = Lang.t("Play / pause (space)", "Lecture / pause (espace)")
        configureRound(loopButton, "repeat", #selector(toggleLoop), size: 34, point: 14)
        loopButton.setButtonType(.toggle); loopButton.state = .on
        loopButton.toolTip = Lang.t("Loop (L)", "Boucle (L)")
        // pastille posée en bas à droite du bouton Lecture : lecture automatique à l'ouverture d'un fichier
        configureRound(autoplayBadge, "autostartstop", #selector(toggleAutoplay), size: 18, point: 8)
        autoplayBadge.setButtonType(.pushOnPushOff)
        autoplayBadge.state = Prefs.autoplay ? .on : .off
        autoplayBadge.toolTip = Lang.t("Play on open: files start playing as soon as they're opened or selected in the Finder",
                                       "Lecture automatique : les fichiers démarrent dès qu'ils sont ouverts ou sélectionnés dans le Finder")
        autoplayBadge.setAccessibilityLabel(Lang.t("Play on open", "Lecture automatique"))
        autoplayBadge.translatesAutoresizingMaskIntoConstraints = false
        playButton.addSubview(autoplayBadge)
        NSLayoutConstraint.activate([
            autoplayBadge.trailingAnchor.constraint(equalTo: playButton.trailingAnchor, constant: 5),
            autoplayBadge.bottomAnchor.constraint(equalTo: playButton.bottomAnchor, constant: 3),
        ])
        // clic droit sur Lecture : le même réglage, en toutes lettres
        let playMenu = NSMenu()
        let autoItem = NSMenuItem(title: Lang.t("Play on Open", "Lecture automatique"), action: #selector(toggleAutoplayFromMenu), keyEquivalent: "")
        autoItem.target = self
        playMenu.addItem(autoItem)
        playMenu.delegate = self
        playButton.menu = playMenu
        let center = hstack([backButton, playButton, loopButton], 14); center.alignment = .centerY

        bypassButton.setButtonType(.pushOnPushOff); bypassButton.isBordered = false
        bypassButton.bezelStyle = .regularSquare
        bypassButton.target = self; bypassButton.action = #selector(toggleBypass)
        bypassButton.radius = 7
        bypassButton.attributedTitle = NSAttributedString(string: "Original", attributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .semibold)])
        bypassButton.toolTip = Lang.t("Hear the original file, without pitch or tempo changes", "Écouter le fichier d'origine, sans hauteur ni tempo")
        let bypassW = bypassButton.attributedTitle.size().width
        bypassButton.widthAnchor.constraint(equalToConstant: ceil(bypassW) + 24).isActive = true
        bypassButton.heightAnchor.constraint(equalToConstant: 24).isActive = true
        volSlider.minValue = 0; volSlider.maxValue = 1; volSlider.doubleValue = 1
        volSlider.target = self; volSlider.action = #selector(volChanged); volSlider.controlSize = .small
        volSlider.onReset = { [weak self] in self?.resetVol() }
        volSlider.toolTip = Lang.t("Volume · double-click to reset", "Volume · double-clic pour revenir à 100 %")
        volSlider.widthAnchor.constraint(equalToConstant: 90).isActive = true
        configureRound(levelButton, "speaker.wave.2.fill", #selector(toggleMatchLevel), size: 26, point: 11)
        levelButton.setButtonType(.pushOnPushOff)
        levelButton.state = (!DemoData.isEnabled && UserDefaults.standard.bool(forKey: matchLevelKey)) ? .on : .off
        levelButton.toolTip = Lang.t("Same volume: every file plays at the same loudness, so the loudest one doesn't sound “better” (also in the drag export)",
                                     "Même volume : chaque fichier est joué au même niveau, le plus fort ne paraît pas « meilleur » (aussi à l'export par glisser)")
        configureRound(infoButton, "info.circle", #selector(toggleInfoButton), size: 26, point: 12)
        infoButton.setButtonType(.pushOnPushOff)
        infoButton.toolTip = Lang.t("File info: format, sample rate, bit depth, metadata… (I)", "Infos du fichier : format, fréquence, résolution, métadonnées… (I)")
        let right = hstack([flex(), infoButton, spacer(2), bypassButton, spacer(2), levelButton, volSlider], 6); right.alignment = .centerY
        let left = hstack([timeLabel, flex()], 0); left.alignment = .centerY
        let transport = hstack([left, center, right], 12); transport.alignment = .centerY
        transport.distribution = .fill
        transport.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        center.setHuggingPriority(.required, for: .horizontal)
        for s in [left, right] { s.setHuggingPriority(.defaultLow, for: .horizontal) }
        left.widthAnchor.constraint(equalTo: right.widthAnchor).isActive = true
        transport.heightAnchor.constraint(equalToConstant: 50).isActive = true

        // ── Trois tuiles : Tempo · Hauteur · Grille (valeur en grand, curseur, légende)
        tgtSlider.minValue = 40; tgtSlider.maxValue = 220; tgtSlider.doubleValue = 120
        tgtSlider.target = self; tgtSlider.action = #selector(tgtSliderChanged)
        tgtSlider.onReset = { [weak self] in self?.resetTempo() }
        tgtSlider.toolTip = Lang.t("Target tempo · double-click to go back to the original tempo", "Tempo cible · double-clic pour revenir au tempo d'origine")
        pitchSlider.minValue = -24; pitchSlider.maxValue = 24; pitchSlider.doubleValue = 0
        pitchSlider.target = self; pitchSlider.action = #selector(pitchChanged)
        pitchSlider.onReset = { [weak self] in self?.resetPitch() }
        pitchSlider.toolTip = Lang.t("Transposition · double-click to reset", "Transposition · double-clic pour revenir à 0")
        for sl in [pitchSlider, tgtSlider] { sl.controlSize = .small }

        pitchValue.target = self; pitchValue.action = #selector(pitchFieldEdited)
        srcBPMField.target = self; srcBPMField.action = #selector(srcBPMEdited)
        tgtField.target = self; tgtField.action = #selector(tgtFieldEdited)
        beatsField.target = self; beatsField.action = #selector(beatsEdited)
        // grandes valeurs des tuiles (éditables au clavier)
        for v in [tgtField, pitchValue] {
            v.font = .systemFont(ofSize: 26, weight: .semibold); v.alignment = .left; v.height = 32
            v.setContentHuggingPriority(.required, for: .horizontal)
            v.fitWidth(minimum: 40)
        }
        // petites valeurs éditables (tempo d'origine, nombre de temps)
        for v in [srcBPMField, beatsField] {
            v.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold); v.alignment = .right; v.height = 18
            v.setContentHuggingPriority(.required, for: .horizontal)
            v.widthAnchor.constraint(equalToConstant: 28).isActive = true
        }
        srcBPMField.toolTip = Lang.t("Detected (source) tempo · click to edit", "Tempo détecté (d'origine) · cliquez pour le corriger")
        tgtField.toolTip = Lang.t("Target tempo", "Tempo cible")
        pitchValue.toolTip = Lang.t("Transposition in semitones", "Transposition en demi-tons")
        beatsField.toolTip = Lang.t("Number of beats in the loop (adjusts the source BPM)", "Nombre de temps de la boucle (ajuste le BPM d'origine)")

        configureRound(tempoLockButton, "lock.open", #selector(toggleTempoLock), size: 20, point: 10)
        tempoLockButton.setButtonType(.pushOnPushOff)
        tempoLockButton.state = tempoLocked ? .on : .off
        tempoLockButton.toolTip = Lang.t("Lock the tempo: the next files play at this tempo too (your song's tempo)",
                                         "Verrouiller le tempo : les fichiers suivants sont joués à ce tempo aussi (celui de votre morceau)")
        tempoToggle.controlSize = .mini
        tempoToggle.state = Prefs.detectTempo ? .on : .off
        tempoToggle.target = self; tempoToggle.action = #selector(tempoToggleChanged)
        tempoToggle.setAccessibilityLabel(Lang.t("Tempo", "Tempo"))
        tempoToggle.toolTip = Lang.t("Tempo on: detect the tempo and match it to the target. Off (sound effects): no detection, files play at their own speed",
                                     "Tempo activé : détecter le tempo et le caler sur la cible. Désactivé (bruitages) : pas de détection, les fichiers jouent à leur vitesse")
        let origLabel = unitLabel(Lang.t("original", "d'origine")), bpmLabel = unitLabel("BPM", 12)
        let beatsLabel = unitLabel(Lang.t("beats · double-click to reset", "temps · double-clic : origine"))
        tempoDimmed = [tempoLockButton, origLabel, srcBPMField, tgtField, bpmLabel, tgtSlider, beatsField, beatsLabel]
        let tempoTile = tile(
            header: [tileTitle(Lang.t("Tempo", "Tempo")), tempoLockButton, flex(), origLabel, srcBPMField, tempoToggle],
            value: [tgtField, bpmLabel],
            control: tgtSlider,
            caption: [beatsField, beatsLabel],
            fitsContent: true)
        let pitchTile = tile(
            header: [tileTitle(Lang.t("Pitch", "Hauteur")), flex(), unitLabel("−24 … +24")],
            value: [pitchValue, pitchUnit],
            control: pitchSlider,
            caption: [unitLabel(Lang.t("tempo preserved", "tempo conservé"))])

        gridToggle.target = self; gridToggle.action = #selector(gridChanged); gridToggle.controlSize = .mini
        gridToggle.setAccessibilityLabel(Lang.t("Snap", "Aimanter"))
        gridToggle.toolTip = Lang.t("Snap the A/B handles to the grid", "Aimanter les poignées A/B à la grille")
        let gridTitles = ["1/16", "1/8", "1/4", Lang.t("Bar", "Mes.")]
        gridSegment.segmentCount = gridTitles.count
        for (i, t) in gridTitles.enumerated() { gridSegment.setLabel(t, forSegment: i) }
        gridSegment.trackingMode = .selectOne; gridSegment.selectedSegment = 2
        gridSegment.segmentStyle = .automatic; gridSegment.controlSize = .small; gridSegment.font = .systemFont(ofSize: 11)
        gridSegment.target = self; gridSegment.action = #selector(gridChanged)
        gridSegment.segmentDistribution = .fillEqually
        gridValue.font = .systemFont(ofSize: 26, weight: .semibold)
        gridValue.heightAnchor.constraint(equalToConstant: 32).isActive = true
        let gridTile = tile(
            header: [tileTitle(Lang.t("Grid", "Grille")), flex(), gridToggle],
            value: [gridValue, gridUnit],
            control: gridSegment,
            caption: [])
        let tiles = hstack([tempoTile, pitchTile, gridTile], 10)
        tiles.distribution = .fillEqually; tiles.alignment = .top
        for t in [pitchTile, gridTile] { t.heightAnchor.constraint(equalTo: tempoTile.heightAnchor).isActive = true }

        // ── Bande MIDI : clavier · note de base · mode · état · interrupteur
        let d = UserDefaults.standard
        midiToggle.state = (d.object(forKey: midiEnabledKey) as? Bool ?? true) ? .on : .off
        midiToggle.target = self; midiToggle.action = #selector(midiToggleChanged); midiToggle.controlSize = .mini
        midiToggle.setAccessibilityLabel(Lang.t("MIDI keyboard", "Clavier MIDI"))
        midiToggle.toolTip = Lang.t("Play the A/B region from a MIDI keyboard, or from a DAW track sent to the “AudioLook” MIDI port",
                                    "Jouer la région A/B au clavier MIDI, ou depuis une piste de DAW envoyée vers le port MIDI « AudioLook »")
        // note de base : un champ où l'on tape la note (« C3 », « f#2 », « 60 »…)
        // (en démonstration, la note de base est toujours C3 : les réglages réels ne sont ni lus ni modifiés)
        rootNote = DemoData.isEnabled ? 60 : max(0, min(127, d.object(forKey: midiRootKey) as? Int ?? 60))
        rootField.stringValue = Self.noteName(rootNote)
        rootField.font = .monospacedDigitSystemFont(ofSize: 12, weight: .bold); rootField.alignment = .center
        rootField.setContentHuggingPriority(.required, for: .horizontal)
        rootField.widthAnchor.constraint(equalToConstant: 40).isActive = true
        rootField.target = self; rootField.action = #selector(rootFieldEdited)
        rootField.toolTip = Lang.t("Root note: plays the sample as you hear it (current pitch and tempo). Type a note (C3, F#2, Bb1) or a MIDI number (60), or click here and play a key.",
                                   "Note de base : joue l'échantillon tel que vous l'entendez (hauteur et tempo actuels). Tapez une note (C3, F#2, Bb1) ou un numéro MIDI (60), ou cliquez ici et jouez une touche.")
        let rootChip = SurfaceView(fill: UIStyle.surface, radius: 6, bordered: true, shadowed: false)
        rootChip.translatesAutoresizingMaskIntoConstraints = false
        rootField.translatesAutoresizingMaskIntoConstraints = false
        rootChip.addSubview(rootField)
        NSLayoutConstraint.activate([
            rootField.leadingAnchor.constraint(equalTo: rootChip.leadingAnchor, constant: 2),
            rootField.trailingAnchor.constraint(equalTo: rootChip.trailingAnchor, constant: -2),
            rootField.centerYAnchor.constraint(equalTo: rootChip.centerYAnchor),
            rootChip.heightAnchor.constraint(equalToConstant: 22),
        ])
        midiModePopup.addItems(withTitles: [Lang.t("Play once", "Jouer une fois"),
                                            Lang.t("One shot (to the end)", "One shot (jusqu'au bout)"),
                                            Lang.t("Loop A/B while held", "Boucler A/B tant que tenu")])
        // (avant 1.7.0, seul le choix « boucle » était enregistré)
        let savedMode = d.object(forKey: midiModeKey) as? Int ?? (d.bool(forKey: midiLoopKey) ? MidiMode.loop.rawValue : MidiMode.once.rawValue)
        midiModePopup.selectItem(at: DemoData.isEnabled ? 0 : max(0, min(2, savedMode)))
        midiModePopup.controlSize = .small; midiModePopup.font = .systemFont(ofSize: 11)
        midiModePopup.target = self; midiModePopup.action = #selector(midiSettingsChanged)
        midiModePopup.toolTip = Lang.t("Play once: the region plays while the key is held, to its end at most. One shot: one key press plays the whole region, even once released. Loop: the region loops while the key is held.",
                                       "Jouer une fois : la région joue tant que la touche est tenue, jusqu'à sa fin au plus. One shot : une touche joue toute la région, même relâchée. Boucler : la région tourne tant que la touche est tenue.")
        midiModePopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        midiStatus.font = .systemFont(ofSize: 11.5); midiStatus.textColor = .secondaryLabelColor
        midiStatus.lineBreakMode = .byTruncatingTail
        midiStatus.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        midiDot.wantsLayer = true; midiDot.layer?.cornerRadius = 3.5
        midiDot.widthAnchor.constraint(equalToConstant: 7).isActive = true
        midiDot.heightAnchor.constraint(equalToConstant: 7).isActive = true
        let midiTitle = NSTextField(labelWithString: Lang.t("MIDI keyboard", "Clavier MIDI"))
        midiTitle.font = .systemFont(ofSize: 12, weight: .semibold)
        midiTitle.setContentCompressionResistancePriority(.required, for: .horizontal)
        let midiRow = hstack([icon("pianokeys", 13), midiTitle, rootChip, midiModePopup, flex(), midiDot, midiStatus, midiToggle], 10)
        midiRow.alignment = .centerY
        midiRow.setCustomSpacing(6, after: midiDot)
        let midiStrip = SurfaceView(fill: UIStyle.surface2, radius: 10, bordered: false, shadowed: false)
        midiRow.translatesAutoresizingMaskIntoConstraints = false
        midiStrip.addSubview(midiRow)
        NSLayoutConstraint.activate([
            midiRow.leadingAnchor.constraint(equalTo: midiStrip.leadingAnchor, constant: 12),
            midiRow.trailingAnchor.constraint(equalTo: midiStrip.trailingAnchor, constant: -12),
            midiRow.centerYAnchor.constraint(equalTo: midiStrip.centerYAnchor),
            midiStrip.heightAnchor.constraint(equalToConstant: 38),
        ])

        // ── Empilement
        let stack = NSStackView(views: [waveCard, transport, tiles, midiStrip])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10; stack.distribution = .fill
        stack.setCustomSpacing(6, after: waveCard)
        stack.setCustomSpacing(8, after: transport)
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            // sous la barre de titre (la fenêtre a un contenu pleine hauteur)
            stack.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
            waveCard.widthAnchor.constraint(equalTo: stack.widthAnchor),
            transport.widthAnchor.constraint(equalTo: stack.widthAnchor),
            tiles.widthAnchor.constraint(equalTo: stack.widthAnchor),
            midiStrip.widthAnchor.constraint(equalTo: stack.widthAnchor),
            waveCard.heightAnchor.constraint(greaterThanOrEqualToConstant: 150),
        ])
        stack.setHuggingPriority(.defaultLow, for: .vertical)
        waveCard.setContentHuggingPriority(.defaultLow, for: .vertical)
        for v in [transport, tiles, midiStrip] as [NSView] { v.setContentHuggingPriority(.required, for: .vertical) }
        view = root
        updateGridLabel()
        updateTempoControls()
    }

    // Helpers UI
    private func icon(_ s: String, _ size: CGFloat = 11) -> NSImageView {
        let v = NSImageView(image: sym(s)); v.contentTintColor = .secondaryLabelColor
        v.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: size, weight: .regular)
        v.setContentHuggingPriority(.required, for: .horizontal)
        return v
    }
    private func tileTitle(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s); l.font = .systemFont(ofSize: 11.5, weight: .medium); l.textColor = .secondaryLabelColor; return l
    }
    /// Petite unité grise à côté d'une valeur (« temps », « BPM »).
    private func unitLabel(_ s: String, _ size: CGFloat = 11) -> NSTextField {
        let l = NSTextField(labelWithString: s); l.font = .systemFont(ofSize: size, weight: size > 11 ? .medium : .regular)
        l.textColor = size > 11 ? .secondaryLabelColor : .tertiaryLabelColor
        l.lineBreakMode = .byTruncatingTail
        l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return l
    }
    /// Espace extensible dans une rangée (s'étire avant tout autre élément).
    private func flex() -> NSView {
        let v = NSView(); v.setContentHuggingPriority(.init(1), for: .horizontal)
        v.setContentCompressionResistancePriority(.init(1), for: .horizontal); return v
    }
    private func spacer(_ w: CGFloat) -> NSView {
        let v = NSView(); v.widthAnchor.constraint(equalToConstant: w).isActive = true; return v
    }
    private func hstack(_ v: [NSView], _ sp: CGFloat = 8) -> NSStackView {
        let s = NSStackView(views: v); s.orientation = .horizontal; s.spacing = sp; return s
    }
    /// Tuile de réglage : en-tête, grande valeur, contrôle sur toute la largeur, légende.
    /// `fitsContent` : la tuile prend la hauteur de son contenu (les autres s'alignent sur elle).
    private func tile(header: [NSView], value: [NSView], control: NSView, caption: [NSView], fitsContent: Bool = false) -> NSView {
        let h = hstack(header, 6); h.alignment = .centerY
        h.heightAnchor.constraint(equalToConstant: 18).isActive = true
        let v = hstack(value, 4); v.alignment = .lastBaseline
        var rows: [NSView] = [h, v, control]
        if !caption.isEmpty { let c = hstack(caption, 3); c.alignment = .centerY; rows.append(c) }
        let col = NSStackView(views: rows); col.orientation = .vertical; col.alignment = .leading; col.spacing = 7
        col.setCustomSpacing(4, after: h)
        col.translatesAutoresizingMaskIntoConstraints = false
        let t = SurfaceView(fill: UIStyle.surface)
        t.addSubview(col)
        NSLayoutConstraint.activate([
            col.leadingAnchor.constraint(equalTo: t.leadingAnchor, constant: 13),
            col.trailingAnchor.constraint(equalTo: t.trailingAnchor, constant: -13),
            col.topAnchor.constraint(equalTo: t.topAnchor, constant: 10),
            fitsContent ? col.bottomAnchor.constraint(equalTo: t.bottomAnchor, constant: -11)
                        : col.bottomAnchor.constraint(lessThanOrEqualTo: t.bottomAnchor, constant: -11),
            h.widthAnchor.constraint(equalTo: col.widthAnchor),
            control.widthAnchor.constraint(equalTo: col.widthAnchor),
        ])
        return t
    }
    /// Pastille posée sur l'onde : bornes A et B, et « Tout » pour reprendre le fichier entier.
    private func makeLoopChip() -> NSView {
        for l in [chipA, chipB] { l.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium); l.textColor = .labelColor }
        let a = NSTextField(labelWithString: "A"), b = NSTextField(labelWithString: "B")
        for l in [a, b] { l.font = .systemFont(ofSize: 11, weight: .bold); l.textColor = .controlAccentColor }
        wholeButton.title = Lang.t("All", "Tout"); wholeButton.isBordered = false
        wholeButton.bezelStyle = .regularSquare
        wholeButton.attributedTitle = NSAttributedString(string: wholeButton.title, attributes: [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold), .foregroundColor: NSColor.controlAccentColor])
        wholeButton.target = self; wholeButton.action = #selector(resetLoop)
        wholeButton.toolTip = Lang.t("Loop the whole file", "Boucler tout le fichier")
        wholeButton.radius = 5; wholeButton.fillColor = UIStyle.regionTint
        wholeButton.heightAnchor.constraint(equalToConstant: 18).isActive = true
        wholeButton.widthAnchor.constraint(equalToConstant: ceil(wholeButton.attributedTitle.size().width) + 14).isActive = true
        let row = hstack([a, chipA, spacer(2), b, chipB, wholeButton], 4); row.alignment = .centerY
        row.setCustomSpacing(8, after: chipB)
        row.translatesAutoresizingMaskIntoConstraints = false
        let chip = SurfaceView(fill: UIStyle.chipFill, radius: 8)
        chip.translatesAutoresizingMaskIntoConstraints = false
        chip.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: chip.leadingAnchor, constant: 9),
            row.trailingAnchor.constraint(equalTo: chip.trailingAnchor, constant: -4),
            row.centerYAnchor.constraint(equalTo: chip.centerYAnchor),
            chip.heightAnchor.constraint(equalToConstant: 26),
        ])
        return chip
    }
    private func configureRound(_ b: RoundButton, _ symbol: String, _ action: Selector, size: CGFloat, point: CGFloat) {
        b.bezelStyle = .regularSquare; b.isBordered = false; b.imagePosition = .imageOnly; b.image = sym(symbol)
        b.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: point, weight: .bold)
        b.contentTintColor = .secondaryLabelColor
        b.target = self; b.action = action
        b.widthAnchor.constraint(equalToConstant: size).isActive = true; b.heightAnchor.constraint(equalToConstant: size).isActive = true
    }

    /// Couleurs du transport : lecture pleine à l'accent, boucle teintée quand active, « Original » allumé quand actif.
    private func styleTransport() {
        playButton.fillColor = .controlAccentColor
        loopButton.fillColor = active.loopEnabled ? UIStyle.regionTint : .clear
        loopButton.contentTintColor = active.loopEnabled ? .controlAccentColor : .secondaryLabelColor
        let on = bypassButton.state == .on
        bypassButton.attributedTitle = NSAttributedString(string: Lang.t("Original", "Original"), attributes: [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: on ? NSColor.white : NSColor.secondaryLabelColor])
        bypassButton.fillColor = on ? .controlAccentColor : UIStyle.surface
        bypassButton.strokeColor = on ? .clear : UIStyle.line
        let level = levelButton.state == .on
        levelButton.image = sym(level ? "speaker.wave.2.circle.fill" : "speaker.wave.2.fill")
        levelButton.contentTintColor = level ? .controlAccentColor : .secondaryLabelColor
        levelButton.fillColor = level ? UIStyle.regionTint : .clear
        let auto = autoplayBadge.state == .on
        autoplayBadge.fillColor = auto ? .controlAccentColor : UIStyle.surface
        autoplayBadge.strokeColor = auto ? .clear : UIStyle.line
        autoplayBadge.contentTintColor = auto ? .white : .secondaryLabelColor
        let info = infoButton.state == .on
        infoButton.image = sym(info ? "info.circle.fill" : "info.circle")
        infoButton.contentTintColor = info ? .controlAccentColor : .secondaryLabelColor
        infoButton.fillColor = info ? UIStyle.regionTint : .clear
        let locked = tempoLockButton.state == .on
        tempoLockButton.image = sym(locked ? "lock.fill" : "lock.open")
        tempoLockButton.contentTintColor = locked ? .controlAccentColor : .tertiaryLabelColor
        tempoLockButton.fillColor = locked ? UIStyle.regionTint : .clear
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            midiDot.layer?.backgroundColor = (midiToggle.state == .on ? NSColor.systemGreen : NSColor.tertiaryLabelColor).cgColor
        }
    }
    // MARK: Chargement
    func open(url: URL) {
        let exts: Set<String> = ["wav","aif","aiff","aifc","caf","mp3","m4a","aac","flac","ogg","opus","mid","midi"]
        let dir = url.deletingLastPathComponent()
        siblings = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil))?
            .filter { exts.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending } ?? [url]
        // compare les chemins résolus : /var et /private/var désignent le même fichier
        let wanted = url.resolvingSymlinksInPath().path
        index = siblings.firstIndex { $0.resolvingSymlinksInPath().path == wanted } ?? 0
        load(siblings[index])
        if Prefs.infoPanelVisible && !infoPanel.isOpen { restoreInfoPanel() }
    }

    private func load(_ url: URL) {
        analyzer.cancel(); player.stop(); midi.stop()
        player.sampler.setArmed(false)
        waveform.maxv = []; waveform.minv = []; waveform.rms = []; waveform.notes = []
        waveform.progress = 0; waveform.loopA = 0; waveform.loopB = 1
        currentURL = url
        let ext = url.pathExtension.lowercased()
        isMidi = (ext == "mid" || ext == "midi")
        titleLabel.stringValue = Lang.t("Loading…", "Chargement…"); infoLabel.stringValue = ""
        if isMidi { loadMidi(url) } else { loadAudio(url) }
        infoPanel.fileChanged(url)
        applyDemoSettings()
    }

    private func loadAudio(_ url: URL) {
        volSlider.isEnabled = true
        levelButton.isEnabled = true
        let tempoOn = tempoKnown
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let src = SampleProcessor.read(url: url) else {
                DispatchQueue.main.async { self?.titleLabel.stringValue = Lang.t("Can't play this file", "Lecture impossible") }; return
            }
            // tempo écrit dans le nom (« 112 BPM ») : plus sûr que la détection, et plus rapide
            let name = url.deletingPathExtension().lastPathComponent
            let named = SampleHints.bpm(fromName: name)
            // détection coupée (bruitages, ambiances) : pas d'estimation, le fichier joue à sa vitesse
            let detected: Double? = tempoOn ? (named ?? BPMDetector.detect(src)) : nil
            let gain = LoudnessMatch.gain(frames: src.frames, sampleRate: src.sampleRate)
            DispatchQueue.main.async {
                guard let self, self.currentURL == url else { return }
                self.sourceDuration = Double(src.frameCount) / src.sampleRate
                // tempo coupé : source = cible (vitesse d'origine) ; la grille suit le tempo du nom s'il y en a un
                let bpm = detected ?? named ?? 120
                self.sourceBPM = bpm
                self.bpmFromName = named != nil
                self.updateTempoControls()
                self.fileKey = SampleHints.key(fromName: name)
                self.matchGain = gain
                // chaque sample repart à son tempo natif, sauf si le tempo du morceau est verrouillé
                self.targetBPM = self.tempoLocked && self.tempoKnown ? self.lockedBPM : bpm
                self.tgtSlider.doubleValue = self.targetBPM
                // applique les traitements courants AVANT le rendu
                self.player.levelGain = self.levelButton.state == .on ? gain : 1
                self.player.bypass = (self.bypassButton.state == .on)
                self.player.setRate(Float(self.rateFromBPM()))
                self.player.setTranspose(Float(self.pitchSlider.doubleValue.rounded()))
                self.player.load(source: src, autoplay: Prefs.autoplay)
                self.player.volume = Float(self.volSlider.doubleValue)
                self.player.onReprocessed = { [weak self] in self?.refresh() }
                self.player.onStateChange = { [weak self] in self?.refresh() }
                self.titleLabel.stringValue = url.lastPathComponent
                self.updateInfo()
                self.analyzer.analyze(url: url) { [weak self] r in self?.waveform.maxv = r.maxv; self?.waveform.minv = r.minv; self?.waveform.rms = r.rms }
                self.updateGrid(); self.startTimer(); self.refresh()
                self.updateSamplerArming()
            }
        }
    }

    // MIDI : lecture via la banque General MIDI d'Apple, affichage piano-roll.
    // (Le volume maître ne s'applique pas à l'AVMIDIPlayer → champ désactivé.)
    private func loadMidi(_ url: URL) {
        volSlider.isEnabled = true
        levelButton.isEnabled = false                // les fichiers MIDI n'ont pas de niveau à mesurer
        midi.volume = Float(volSlider.doubleValue)
        midi.bypass = (bypassButton.state == .on)
        midi.setTranspose(Float(pitchSlider.doubleValue.rounded()))
        midi.onStateChange = { [weak self] in self?.refresh() }
        updateTempoControls()
        guard midi.load(url: url, autoplay: Prefs.autoplay) else {
            titleLabel.stringValue = Lang.t("Can't play this file", "Lecture impossible"); return
        }
        sourceBPM = midi.sourceBPM.rounded()
        bpmFromName = false; fileKey = nil
        targetBPM = tempoLocked && tempoKnown ? lockedBPM : sourceBPM
        tgtSlider.doubleValue = targetBPM
        midi.setRate(Float(rateFromBPM()))
        sourceDuration = midi.duration
        // notes placées sur l'échelle de temps du lecteur (carte des tempos) : synchrones avec le son
        waveform.notes = midi.rawNotes.map { n in
            let s = midi.fraction(ofFileBeat: n.start)
            return PRNote(start: s, dur: max(midi.fraction(ofFileBeat: n.start + n.dur) - s, 0.0015), pitch: n.pitch)
        }
        titleLabel.stringValue = url.lastPathComponent
        infoLabel.stringValue = describeMidi(url, notes: midi.rawNotes.count)
        updateGrid(); startTimer(); refresh()
        updateSamplerArming()
    }

    /// Mode démonstration : règle la boucle, le tempo et la transposition demandés au lancement.
    private func applyDemoSettings() {
        guard DemoData.isEnabled else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self else { return }
            if let a = DemoData.number("demoLoopA"), let b = DemoData.number("demoLoopB") {
                self.loopButton.state = .on
                self.active.setLoop(true)
                self.active.setLoopRegion(a: a, b: b)
                self.waveform.loopA = a; self.waveform.loopB = b
            }
            if let bpm = DemoData.number("demoTargetBPM") {
                self.targetBPM = bpm; self.tgtSlider.doubleValue = bpm; self.applyTempo()
            }
            if let semis = DemoData.number("demoTranspose") {
                self.pitchSlider.doubleValue = semis; self.pitchChanged()
            }
            self.refresh()
            // -demoStage keyboard : une note tenue, comme jouée au clavier (après la pose de la région A/B)
            if DemoData.wantsKeyboard && !self.isMidi {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.demoPlayNote() }
            }
        }
    }

    /// Mode démonstration : joue et tient une note sur le sampler, sans appareil MIDI (et sans son).
    private func demoPlayNote() {
        updateSamplerArming()
        let e = MidiEvent.noteOn(UInt8(max(0, min(127, DemoData.number("demoNote") ?? 60))), 100)
        midiEventReceived(e, started: player.sampler.handle(e))
        midiNoteClear?.cancel()          // le nom de la note reste affiché pour la capture
    }

    // MARK: Lecture automatique · infos du fichier · tempo activé

    @objc private func toggleAutoplay() {
        Prefs.autoplay = autoplayBadge.state == .on
        styleTransport(); focusWave()
    }
    @objc private func toggleAutoplayFromMenu() {
        autoplayBadge.state = autoplayBadge.state == .on ? .off : .on
        toggleAutoplay()
    }

    /// Tiroir « Infos » collé à la fenêtre : métadonnées du fichier en cours (bouton ⓘ ou touche I).
    @objc private func toggleInfoButton() { toggleInfoPanel(); focusWave() }
    func toggleInfoPanel() {
        if infoPanel.isOpen { infoPanel.close() } else { infoPanel.show(url: currentURL, beside: view.window) }
    }
    /// Rouvre le tiroir « Infos » s'il était ouvert à la fermeture de la fenêtre ou de l'app.
    func restoreInfoPanel() { if Prefs.infoPanelVisible { infoPanel.show(url: currentURL, beside: view.window) } }

    /// Interrupteur de la tuile Tempo : coupé, plus de détection ni d'étirement, la tuile se grise.
    @objc private func tempoToggleChanged() {
        let on = tempoToggle.state == .on
        Prefs.detectTempo = on
        updateTempoControls()
        defer { focusWave() }
        guard on else {
            targetBPM = sourceBPM; tgtSlider.doubleValue = targetBPM   // vitesse d'origine
            applyTempo(); updateInfo()
            return
        }
        // réactivé : tempo du nom, sinon détection (en tâche de fond pour l'audio)
        guard !isMidi, let src = player.source, let url = currentURL else {
            if isMidi { sourceBPM = midi.sourceBPM.rounded(); retarget() }
            return
        }
        let name = url.deletingPathExtension().lastPathComponent
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let bpm = SampleHints.bpm(fromName: name) ?? BPMDetector.detect(src)
            DispatchQueue.main.async {
                guard let self, self.currentURL == url, self.tempoKnown else { return }
                self.sourceBPM = bpm
                self.retarget()
            }
        }
    }
    /// Tempo cible après un changement de tempo d'origine : celui du morceau s'il est verrouillé.
    private func retarget() {
        targetBPM = tempoLocked ? lockedBPM : sourceBPM
        tgtSlider.doubleValue = targetBPM
        applyTempo(); updateInfo()
    }

    private func navigate(_ d: Int) { guard !siblings.isEmpty else { return }; index = (index + d + siblings.count) % siblings.count; load(siblings[index]) }
    func suspend() { active.pause(); player.sampler.setArmed(false); refresh() }

    // MARK: Tempo
    private func rateFromBPM() -> Double {
        guard sourceBPM > 1 else { return 1 }
        return targetBPM / sourceBPM
    }
    private func applyTempo() {
        if tempoLocked && tempoKnown { lockedBPM = targetBPM }
        active.setRate(Float(rateFromBPM()))
        updateGrid(); updateValues(); scheduleReprocess()
    }
    @objc private func tgtSliderChanged() { targetBPM = tgtSlider.doubleValue.rounded(); applyTempo() }
    @objc private func tgtFieldEdited() {
        if let n = intIn(tgtField.stringValue) { targetBPM = Double(min(max(n, 40), 220)); tgtSlider.doubleValue = targetBPM; applyTempo() } else { updateValues() }
        focusWave()
    }
    @objc private func srcBPMEdited() {
        if let n = intIn(srcBPMField.stringValue), n > 20 { sourceBPM = Double(min(max(n, 30), 300)); applyTempo() } else { updateValues() }
        focusWave()
    }
    @objc private func beatsEdited() {
        if let n = intIn(beatsField.stringValue), n > 0, sourceDuration > 0 {
            sourceBPM = (Double(n) * 60.0 / sourceDuration).rounded()
            applyTempo()
        } else { updateValues() }
        focusWave()
    }
    /// Tuile Tempo réglable si le tempo est activé et le fichier traité (pas « Original ») ;
    /// tempo coupé, la tuile est grisée (sauf son interrupteur).
    private func updateTempoControls() {
        let on = bypassButton.state == .off && tempoKnown
        for c in [srcBPMField, beatsField, tgtField, tgtSlider, tempoLockButton] as [NSControl] { c.isEnabled = on }
        for v in tempoDimmed { v.alphaValue = tempoKnown ? 1 : 0.35 }
        updateValues()
    }
    private func resetTempo() { targetBPM = sourceBPM; tgtSlider.doubleValue = targetBPM; applyTempo() }
    @objc private func toggleTempoLock() {
        tempoLocked = tempoLockButton.state == .on
        if tempoLocked { lockedBPM = targetBPM }
        styleTransport(); focusWave()
    }

    // MARK: Même volume
    @objc private func toggleMatchLevel() {
        let on = levelButton.state == .on
        if !DemoData.isEnabled { UserDefaults.standard.set(on, forKey: matchLevelKey) }
        player.levelGain = on ? matchGain : 1
        if !isMidi { player.reprocess() }
        updateInfo(); styleTransport(); focusWave()
    }

    // MARK: Grille
    @objc private func gridChanged() { updateGrid(); updateGridLabel() }
    /// Grande valeur de la tuile Grille : la division choisie, aimantée ou libre.
    private func updateGridLabel() {
        let titles = ["1/16", "1/8", "1/4", Lang.t("Bar", "Mesure")]
        gridValue.stringValue = titles[max(0, min(gridSegment.selectedSegment, titles.count - 1))]
        let on = gridToggle.state == .on
        gridUnit.stringValue = on ? Lang.t("snapped", "aimantée") : Lang.t("free", "libre")
    }
    private func updateGrid() {
        // segments 1/16 · 1/8 · 1/4 · mesure = les 4 dernières divisions de gridDivs
        let i = max(0, min(gridSegment.selectedSegment + 3, gridDivs.count - 1))
        let beatSec = sourceBPM > 1 ? 60.0 / sourceBPM : 0
        waveform.gridSpacing = sourceDuration > 0 ? (beatSec * gridDivs[i]) / sourceDuration : 0
        // MIDI : la grille suit la carte des tempos et les signatures rythmiques du fichier
        waveform.customGrid = isMidi ? midi.gridLines(division: gridDivs[i] >= 4 ? nil : gridDivs[i]) : nil
        waveform.gridEnabled = gridToggle.state == .on
    }

    // MARK: Transport / divers
    @objc private func togglePlay() { active.togglePlay(); refresh() }
    @objc private func toggleLoop() { active.setLoop(loopButton.state == .on); refresh() }
    @objc private func backToStart() { active.seek(toGlobal: active.loopEnabled ? active.loopA : 0); refresh() }
    @objc private func resetLoop() { active.setLoopRegion(a: 0, b: 1); waveform.loopA = 0; waveform.loopB = 1; refresh() }
    @objc private func toggleBypass() {
        let on = bypassButton.state == .on
        active.bypass = on
        updateTempoControls()
        pitchSlider.isEnabled = !on; pitchValue.isEnabled = !on
        active.reprocess(); updateValues(); updateInfo(); styleTransport()
    }

    @objc private func volChanged() { active.volume = Float(volSlider.doubleValue); updateValues() }
    @objc private func pitchChanged() { pitchSlider.doubleValue = pitchSlider.doubleValue.rounded(); active.setTranspose(Float(pitchSlider.doubleValue.rounded())); updateValues(); updateInfo(); scheduleReprocess() }
    /// Transposition au clavier (↑ ↓), d'un demi-ton.
    private func nudgePitch(_ d: Int) {
        guard bypassButton.state == .off else { NSSound.beep(); return }
        pitchSlider.doubleValue = max(-24, min(24, pitchSlider.doubleValue.rounded() + Double(d))); pitchChanged()
    }
    /// Rejouer depuis le début de la boucle (Retour), comme un nouveau déclenchement.
    private func replay() { active.seek(toGlobal: active.loopEnabled ? active.loopA : 0); if !active.isPlaying { active.play(fromGlobal: nil) }; refresh() }
    private func resetVol() { volSlider.doubleValue = 1; volChanged() }
    private func resetPitch() { pitchSlider.doubleValue = 0; pitchChanged() }

    private func intIn(_ s: String) -> Int? { Int(s.filter { "0123456789+-".contains($0) }) }
    private func focusWave() { view.window?.makeFirstResponder(waveform) }
    @objc private func pitchFieldEdited() {
        if let n = intIn(pitchValue.stringValue) { pitchSlider.doubleValue = Double(min(max(n, -24), 24)); pitchChanged() } else { updateValues() }; focusWave()
    }

    private func scheduleReprocess() {
        reprocessTimer?.invalidate()
        reprocessTimer = Timer.scheduledTimer(withTimeInterval: 0.18, repeats: false) { [weak self] _ in self?.active.reprocess() }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupMidiInput()
        infoPanel.onOpenChange = { [weak self] open in
            guard let self else { return }
            self.infoButton.state = open ? .on : .off
            self.styleTransport()
        }
        // Couleur d'accentuation changée dans Réglages Système : les calques (boutons, tuiles) gardent
        // une copie de leur couleur, on les repeint tous pour suivre la nouvelle couleur sans relancer.
        accentObservers = [
            NotificationCenter.default.addObserver(forName: NSColor.systemColorsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                self?.accentChanged()
            },
            DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("AppleColorPreferencesChangedNotification"), object: nil, queue: .main) { [weak self] _ in
                self?.accentChanged()
            },
        ]
        // Espace = lecture/pause tant que la fenêtre AudioLook est active
        // (on laisse passer l'espace quand on édite un champ texte).
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, self.view.window?.isKeyWindow == true else { return e }
            if self.view.window?.firstResponder is NSText { return e }   // édition d'un champ
            if e.keyCode == 49 { self.togglePlay(); return nil }         // 49 = barre d'espace
            return e
        }
    }

    private var accentObservers: [NSObjectProtocol] = []
    /// Repeint toute la fenêtre avec la couleur d'accentuation du système.
    private func accentChanged() {
        func repaint(_ v: NSView) {
            v.needsDisplay = true; v.needsLayout = true
            v.subviews.forEach(repaint)
        }
        repaint(view)
        styleTransport()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        // Donne le focus clavier à la forme d'onde (pas à un champ texte) → la barre
        // d'espace lecture/pause fonctionne dès l'ouverture.
        view.window?.makeFirstResponder(waveform)
    }

    // Arrête la lecture quand on ferme la fenêtre (bouton rouge ou Échap).
    func windowWillClose(_ notification: Notification) {
        active.pause(); player.sampler.setArmed(false); refresh()
        infoPanel.hideWithMainWindow()
    }

    override func keyDown(with e: NSEvent) {
        switch e.keyCode {
        case 49: togglePlay()
        case 123: navigate(-1)
        case 124: navigate(1)
        case 126: nudgePitch(1)                       // ↑ : +1 demi-ton
        case 125: nudgePitch(-1)                      // ↓ : −1 demi-ton
        case 36, 76: replay()                         // Retour / Entrée : rejouer depuis A
        case 53: view.window?.close()
        default:
            let c = e.charactersIgnoringModifiers?.lowercased()
            if c == "l" { loopButton.state = loopButton.state == .on ? .off : .on; toggleLoop() }
            else if c == "i" { toggleInfoPanel() }
            else { super.keyDown(with: e) }
        }
    }

    // MARK: Clavier MIDI (sampler)

    /// Nom de note, convention Logic (do central = C3 = note 60).
    static func noteName(_ n: Int) -> String { NoteName.name(n) }

    private func setupMidiInput() {
        player.sampler.setRoot(rootNote)
        applyMidiMode()
        // Les notes partent directement vers le sampler depuis le thread MIDI (latence minimale) ;
        // l'interface est mise à jour ensuite sur le thread principal.
        let sampler = player.sampler
        midiIn.onEvent = { [weak self] e in
            let started = sampler.handle(e)
            DispatchQueue.main.async { self?.midiEventReceived(e, started: started) }
        }
        midiIn.onSourcesChanged = { [weak self] in self?.updateMidiStatus() }
        // en démonstration (captures d'écran), l'app ne se connecte à aucun appareil
        if midiToggle.state == .on && !DemoData.isEnabled { midiIn.start() }
        updateMidiStatus()
    }

    @objc private func midiToggleChanged() {
        let on = midiToggle.state == .on
        UserDefaults.standard.set(on, forKey: midiEnabledKey)
        if on { midiIn.start() } else { midiIn.stop() }
        updateSamplerArming(); updateMidiStatus()
    }

    @objc private func midiSettingsChanged() {
        if !DemoData.isEnabled { UserDefaults.standard.set(midiMode.rawValue, forKey: midiModeKey) }
        player.sampler.allNotesOff()               // une note « one shot » en cours ne survit pas au changement de mode
        applyMidiMode()
        focusWave()
    }
    private func applyMidiMode() {
        player.sampler.setLoopMode(midiMode == .loop)
        player.sampler.setOneShot(midiMode == .oneShot)
    }

    /// Note de base tapée au clavier : nom de note (« C3 », « f#2 », « Bb1 ») ou numéro MIDI (« 60 »).
    /// Une saisie illisible remet la note en cours.
    @objc private func rootFieldEdited() {
        if let n = NoteName.parse(rootField.stringValue) { setRoot(n) } else { rootField.stringValue = Self.noteName(rootNote) }
        focusWave()
    }

    private func setRoot(_ n: Int) {
        rootNote = max(0, min(127, n))
        rootField.stringValue = Self.noteName(rootNote)
        if !DemoData.isEnabled { UserDefaults.standard.set(rootNote, forKey: midiRootKey) }
        player.sampler.setRoot(rootNote)
    }

    /// Le champ de la note de base est en cours de saisie (il a le curseur).
    private var isEditingRoot: Bool { rootField.currentEditor() != nil }

    /// Le sampler ne répond que pour un fichier audio chargé, fenêtre visible, MIDI activé.
    private func updateSamplerArming() {
        let armed = midiToggle.state == .on && !isMidi && player.source != nil && (view.window?.isVisible ?? false)
        player.sampler.setArmed(armed)
        for c in [rootField, midiModePopup] as [NSControl] { c.isEnabled = midiToggle.state == .on && !isMidi }
        updateMidiStatus()
    }

    private func midiEventReceived(_ e: MidiEvent, started: Bool) {
        guard case let .noteOn(note, _) = e else { return }
        // curseur dans le champ « base » : la touche jouée devient la note de base
        if isEditingRoot {
            player.sampler.allNotesOff()
            setRoot(Int(note)); focusWave()
            return
        }
        if !started {
            // fenêtre fermée puis rouverte, ou moteur pas encore armé : on réarme pour la note suivante
            updateSamplerArming()
            return
        }
        player.ensureEngineRunning()
        // une note jouée prend la main sur la lecture en boucle du transport
        if player.isPlaying { player.pause(); refresh() }
        midiStatus.textColor = .controlAccentColor
        midiStatus.stringValue = "♪ " + Self.noteName(Int(note))
        midiNoteClear?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.updateMidiStatus() }
        midiNoteClear = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
    }

    private func updateMidiStatus() {
        styleTransport()
        midiStatus.textColor = .secondaryLabelColor
        if midiToggle.state != .on { midiStatus.stringValue = ""; return }
        if isMidi { midiStatus.stringValue = Lang.t("audio files only", "fichiers audio uniquement"); return }
        let n = midiIn.sourceCount
        midiStatus.stringValue = n == 0
            ? Lang.t("no device · port “AudioLook”", "aucun appareil · port « AudioLook »")
            : Lang.t("\(n) device\(n > 1 ? "s" : "") · port “AudioLook”", "\(n) appareil\(n > 1 ? "s" : "") · port « AudioLook »")
    }

    // MARK: Export / Logic
    private func exportURL() -> URL? {
        // On se base sur les marqueurs A/B visibles (source de vérité de l'UI) :
        // si la boucle n'est pas entière, on n'exporte que le morceau entre A et B.
        let a = waveform.loopA, b = waveform.loopB
        let full = a <= 0.0005 && b >= 0.9995
        guard let base = currentURL?.deletingPathExtension().lastPathComponent else { return nil }
        var name = base
        if bypassButton.state == .off {
            if Int(targetBPM) != Int(sourceBPM) { name += "_\(Int(targetBPM))bpm" }
            let st = Int(pitchSlider.doubleValue.rounded()); if st != 0 { name += String(format: "_%+dst", st) }
        }
        if !full { name += "_loop" }
        if isMidi {
            // On glisse un .mid (région A/B, transposition appliquée) : prêt à reposer dans le DAW.
            return midi.exportRegion(a: a, b: b, targetBPM: targetBPM, name: name)
        }
        guard let buf = player.renderRegionForExport(a: a, b: b) else { return nil }
        return LogicImporter.exportTemp(buf, name: name)
    }

    // MARK: UI refresh
    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0/30.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common); timer = t
    }
    private func tick() { waveform.progress = active.progress; updateTime(); syncWindowTitle() }
    /// Nom du fichier et infos = titre et sous-titre natifs de la fenêtre (barre d'outils unifiée) :
    /// le système les affiche et les tronque lui-même, sans capsule autour.
    private func syncWindowTitle() {
        guard let w = view.window else { return }
        if w.title != titleLabel.stringValue { w.title = titleLabel.stringValue }
        if w.subtitle != infoLabel.stringValue { w.subtitle = infoLabel.stringValue }
    }
    private func refresh() {
        waveform.progress = active.progress; waveform.loopA = active.loopA; waveform.loopB = active.loopB
        waveform.duration = active.duration
        updateTime(); syncWindowTitle()
        playButton.image = sym(active.isPlaying ? "pause.fill" : "play.fill")
        chipA.stringValue = fmt2(active.loopA * active.duration)
        chipB.stringValue = fmt2(active.loopB * active.duration)
        styleTransport()
        updateValues()
    }
    private func updateValues() {
        let st = Int(pitchSlider.doubleValue.rounded()); pitchValue.stringValue = st > 0 ? "+\(st)" : "\(st)"
        pitchUnit.stringValue = abs(st) == 1 ? Lang.t("semitone", "demi-ton") : (st == 0 ? Lang.t("semitones", "demi-ton") : Lang.t("semitones", "demi-tons"))
        srcBPMField.stringValue = tempoKnown ? "\(Int(sourceBPM))" : "–"
        tgtField.stringValue = tempoKnown ? "\(Int(targetBPM))" : "–"
        if tgtField.currentEditor() == nil { tgtField.fitWidth(minimum: 40) }
        if pitchValue.currentEditor() == nil { pitchValue.fitWidth(minimum: 30) }
        if isMidi { beatsField.stringValue = "\(Int((midi.beat(atFraction: 1) - midi.beat(atFraction: 0)).rounded()))" }
        else if !tempoKnown { beatsField.stringValue = "–" }
        else if sourceDuration > 0 { beatsField.stringValue = "\(Int((sourceBPM * sourceDuration / 60).rounded()))" }
    }
    /// Temps en grand, durée de la région en petit (« 0:00.6 / 0:01.1 »).
    private var lastTime = ""
    private func updateTime() {
        let s = "\(fmt(active.currentTime))|\(fmt(active.regionDuration))"
        guard s != lastTime else { return }
        lastTime = s
        let t = NSMutableAttributedString(string: fmt(active.currentTime), attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 24, weight: .semibold), .foregroundColor: NSColor.labelColor])
        t.append(NSAttributedString(string: "  / " + fmt(active.regionDuration), attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.tertiaryLabelColor]))
        timeLabel.attributedStringValue = t
    }
    /// Bornes A/B au centième (« 0:00.28 »).
    private func fmt2(_ t: TimeInterval) -> String {
        guard t.isFinite else { return "0:00.00" }
        let c = Int((t * 100).rounded()); let s = String(format: "%d:%02d.%02d", c / 6000, (c / 100) % 60, c % 100)
        return Lang.isFR ? s.replacingOccurrences(of: ".", with: ",") : s
    }
    private func fmt(_ t: TimeInterval) -> String { guard t.isFinite else { return "0:00.0" }; let d = Int((t*10).rounded(.down)); let s = String(format: "%d:%02d.%d", d/600, (d/10)%60, d%10); return Lang.isFR ? s.replacingOccurrences(of: ".", with: ",") : s }
    private func describe(_ url: URL, _ src: AudioSource?) -> String {
        let r = (src?.sampleRate ?? 44100)/1000
        let rate = r == r.rounded() ? String(format: "%.0f kHz", r) : String(format: "%.1f kHz", r)
        let ch = (src?.channels ?? 2) == 1 ? "Mono" : Lang.t("Stereo", "Stéréo")
        let bpm = sourceBPM == sourceBPM.rounded() ? "\(Int(sourceBPM))" : String(format: "%.1f", sourceBPM)
        var parts = [url.pathExtension.uppercased(), rate, ch, fmt(Double(src?.frameCount ?? 0) / (src?.sampleRate ?? 44100)),
                     !tempoKnown ? "" : bpmFromName ? "\(bpm) BPM" : "≈\(bpm) BPM"]
        if let k = fileKey {
            let st = bypassButton.state == .on ? 0 : Int(pitchSlider.doubleValue.rounded())
            parts.append(st == 0 ? k.name : "\(k.name) → \(k.transposed(st).name)")
        }
        if levelButton.state == .on, abs(matchGain - 1) > 0.01 {
            parts.append(String(format: "%+.1f dB", LoudnessMatch.dB(matchGain)))
        }
        if siblings.count > 1 { parts.append("\(index+1)/\(siblings.count)") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
    /// Sous-titre de la fenêtre (infos du fichier) remis à jour.
    private func updateInfo() {
        guard let url = currentURL else { return }
        if isMidi { return }
        guard let src = player.source else { return }
        infoLabel.stringValue = describe(url, src)
    }
    private func describeMidi(_ url: URL, notes: Int) -> String {
        var parts = ["MIDI", "\(notes) " + Lang.t("notes", "notes"), fmt(midi.duration),
                     midi.tempoDetected ? "\(Int(sourceBPM)) BPM " + Lang.t("(detected)", "(détecté)")
                        : midi.tempo.isVariable ? "\(Int(sourceBPM)) BPM " + Lang.t("(variable tempo)", "(tempo variable)") : "≈\(Int(sourceBPM)) BPM"]
        if siblings.count > 1 { parts.append("\(index+1)/\(siblings.count)") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    deinit {
        timer?.invalidate(); reprocessTimer?.invalidate(); analyzer.cancel(); player.stop(); midi.stop()
        midiIn.stop()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        for o in accentObservers { NotificationCenter.default.removeObserver(o); DistributedNotificationCenter.default().removeObserver(o) }
    }
}

// MARK: Barre d'outils vide : elle ne sert qu'à afficher le titre et le sous-titre natifs,
// alignés sur les boutons de la fenêtre (le transport est sous la forme d'onde).
/// Menu du clic droit sur Lecture : coche « Lecture automatique » selon le réglage.
extension PlayerViewController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.items.first?.state = autoplayBadge.state
    }
}

extension PlayerViewController: NSToolbarDelegate {

    func makeToolbar() -> NSToolbar {
        let t = NSToolbar(identifier: "AudioLookToolbar")
        t.delegate = self; t.displayMode = .iconOnly; t.allowsUserCustomization = false
        return t
    }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        []
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? { nil }
}
