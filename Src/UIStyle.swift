import Cocoa

/// Couleurs propres à l'interface (suivent le mode clair / sombre).
enum UIStyle {
    static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light }
    }
    /// Fond des cartes de réglages et de la forme d'onde.
    static let cardFill = dynamic(light: NSColor.black.withAlphaComponent(0.035), dark: NSColor.white.withAlphaComponent(0.06))
    static let cardBorder = dynamic(light: NSColor.black.withAlphaComponent(0.05), dark: NSColor.white.withAlphaComponent(0.07))
    /// Fond de la carte de la forme d'onde : blanc en clair, presque noir en sombre (elle ressort du verre).
    static let waveFill = dynamic(light: .white, dark: NSColor(srgbRed: 0.082, green: 0.082, blue: 0.09, alpha: 1))
    /// Voile sur la forme d'onde hors de la région A/B (plus léger en mode clair).
    static let outsideLoop = dynamic(light: NSColor.black.withAlphaComponent(0.035), dark: NSColor.black.withAlphaComponent(0.30))
    /// Barres de la forme d'onde pas encore jouées.
    static let waveIdle = dynamic(light: NSColor(srgbRed: 0.78, green: 0.79, blue: 0.82, alpha: 1),
                                  dark: NSColor(srgbRed: 0.29, green: 0.294, blue: 0.32, alpha: 1))
    /// Surfaces des tuiles (blanc en clair, voile blanc léger en sombre) et de la bande MIDI.
    static let surface = dynamic(light: .white, dark: NSColor.white.withAlphaComponent(0.06))
    static let surface2 = dynamic(light: NSColor.black.withAlphaComponent(0.04), dark: NSColor.white.withAlphaComponent(0.05))
    static let line = dynamic(light: NSColor.black.withAlphaComponent(0.08), dark: NSColor.white.withAlphaComponent(0.09))
    /// Pastille A/B posée sur l'onde.
    static let chipFill = dynamic(light: .white, dark: NSColor(srgbRed: 0.173, green: 0.173, blue: 0.188, alpha: 1))
    /// Teinte d'accent très légère (région A/B, bouton actif).
    /// Région A/B sur l'onde (plus discrète que la teinte des boutons).
    static let waveRegion = dynamic(light: NSColor.controlAccentColor.withAlphaComponent(0.09), dark: NSColor.controlAccentColor.withAlphaComponent(0.12))
    static let regionTint = dynamic(light: NSColor.controlAccentColor.withAlphaComponent(0.09), dark: NSColor.controlAccentColor.withAlphaComponent(0.22))
    /// Fond des champs de valeur (BPM, %, demi-tons, note).
    static let fieldFill = dynamic(light: NSColor.black.withAlphaComponent(0.06), dark: NSColor.black.withAlphaComponent(0.25))
}

/// Carte arrondie qui empile des rangées séparées par un filet, comme dans Réglages Système.
final class CardView: NSView {
    init(rows: [NSView], rowHeight: CGFloat = 34) {
        super.init(frame: .zero)
        wantsLayer = true
        let stack = NSStackView(); stack.orientation = .vertical; stack.spacing = 0; stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        for (i, r) in rows.enumerated() {
            if i > 0 {
                let sep = NSBox(); sep.boxType = .separator
                stack.addArrangedSubview(sep)
                sep.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            }
            stack.addArrangedSubview(r)
            r.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            r.heightAnchor.constraint(equalToConstant: rowHeight).isActive = true
        }
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) non utilisé") }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        guard let layer else { return }
        layer.cornerRadius = 11; layer.cornerCurve = .continuous; layer.borderWidth = 0.5
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.backgroundColor = UIStyle.cardFill.cgColor
            layer.borderColor = UIStyle.cardBorder.cgColor
        }
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
}

/// Champ de valeur éditable au clavier : texte en gras sur une petite pastille, sans bordure.
final class ValueField: NSTextField {
    private var heightConstraint: NSLayoutConstraint!
    /// Hauteur de la pastille (20 pt par défaut ; plus haute pour les grandes valeurs des tuiles).
    var height: CGFloat { get { heightConstraint.constant } set { heightConstraint.constant = newValue } }
    private var widthConstraint: NSLayoutConstraint?
    /// Ajuste la largeur au texte affiché (grandes valeurs des tuiles : l'unité suit la valeur).
    func fitWidth(minimum: CGFloat = 20) {
        let f = font ?? .systemFont(ofSize: 12)
        let w = max(minimum, ceil((stringValue as NSString).size(withAttributes: [.font: f]).width) + 8)
        if let widthConstraint { widthConstraint.constant = w }
        else { let c = widthAnchor.constraint(equalToConstant: w); c.isActive = true; widthConstraint = c }
    }
    override class var cellClass: AnyClass? { get { CenteredTextFieldCell.self } set {} }
    override init(frame: NSRect) { super.init(frame: frame); setup() }
    required init?(coder: NSCoder) { super.init(coder: coder); setup() }
    private func setup() {
        isEditable = true; isSelectable = true
        isBordered = false; isBezeled = false; focusRingType = .none
        // pas de cadre ni de fond : la valeur se lit comme un texte, et devient éditable au clic
        // (une pastille discrète apparaît seulement pendant la saisie)
        drawsBackground = false; backgroundColor = UIStyle.fieldFill
        wantsLayer = true; layer?.cornerRadius = 5; layer?.masksToBounds = true
        heightConstraint = heightAnchor.constraint(equalToConstant: 20); heightConstraint.isActive = true
        (cell as? NSTextFieldCell)?.usesSingleLineMode = true
        cell?.isScrollable = true
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { drawsBackground = true }
        return ok
    }
    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification); drawsBackground = false
    }
    // curseur texte au survol : on comprend que la valeur se modifie au clavier
    override func resetCursorRects() { addCursorRect(bounds, cursor: .iBeam) }
}

/// Cellule qui centre le texte verticalement (et le décolle un peu des bords de la pastille).
final class CenteredTextFieldCell: NSTextFieldCell {
    override func titleRect(forBounds rect: NSRect) -> NSRect {
        let h = min(rect.height, cellSize(forBounds: rect).height)
        return NSRect(x: rect.minX + 2, y: rect.minY + (rect.height - h) / 2, width: max(rect.width - 4, 0), height: h)
    }
    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        super.drawInterior(withFrame: titleRect(forBounds: cellFrame), in: controlView)
    }
    override func edit(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, event: NSEvent?) {
        super.edit(withFrame: titleRect(forBounds: rect), in: controlView, editor: textObj, delegate: delegate, event: event)
    }
    override func select(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, start selStart: Int, length selLength: Int) {
        super.select(withFrame: titleRect(forBounds: rect), in: controlView, editor: textObj, delegate: delegate, start: selStart, length: selLength)
    }
}

/// Fond de fenêtre translucide : le bureau transparaît derrière (matériau le plus léger de chaque mode).
final class GlassView: NSVisualEffectView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        blendingMode = .behindWindow; state = .active
        applyMaterial()
    }
    required init?(coder: NSCoder) { super.init(coder: coder); applyMaterial() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); applyMaterial() }
    private func applyMaterial() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        material = dark ? .hudWindow : .popover
    }
}

/// Surface arrondie (tuile de réglage, carte de l'onde, bande MIDI, pastille A/B), claire en mode clair.
final class SurfaceView: NSView {
    var fill: NSColor = UIStyle.surface { didSet { needsDisplay = true } }
    var radius: CGFloat = 12
    var bordered = true
    var shadowed = true
    init(fill: NSColor = UIStyle.surface, radius: CGFloat = 12, bordered: Bool = true, shadowed: Bool = true) {
        self.fill = fill; self.radius = radius; self.bordered = bordered; self.shadowed = shadowed
        super.init(frame: .zero); wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) non utilisé") }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        guard let layer else { return }
        layer.cornerRadius = radius; layer.cornerCurve = .continuous
        layer.borderWidth = bordered ? 0.5 : 0
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.backgroundColor = fill.cgColor
            layer.borderColor = UIStyle.line.cgColor
        }
        // ombre douce en mode clair seulement (en sombre, le contraste suffit)
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = shadowed && !dark ? 0.07 : 0
        layer.shadowRadius = 5; layer.shadowOffset = CGSize(width: 0, height: -1.5)
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
}

/// Curseur qui revient à sa valeur par défaut au double-clic.
final class ResetSlider: NSSlider {
    var onReset: (() -> Void)?
    override func mouseDown(with e: NSEvent) {
        if e.clickCount == 2, let onReset { onReset(); return }
        super.mouseDown(with: e)
    }
}

/// Bouton rond (transport) : fond plein ou teinté posé sur le calque, sans bordure système
/// (le bouton dessine toujours son symbole lui-même).
final class RoundButton: NSButton {
    var fillColor: NSColor = .clear { didSet { applyStyle() } }
    var glow = false { didSet { applyStyle() } }
    /// Rayon fixe (pastille) ; nil = cercle.
    var radius: CGFloat? { didSet { applyStyle() } }
    var strokeColor: NSColor = .clear { didSet { applyStyle() } }
    override func layout() { super.layout(); applyStyle() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); applyStyle() }
    private func applyStyle() {
        wantsLayer = true
        guard let layer else { return }
        layer.cornerRadius = radius ?? bounds.height / 2; layer.cornerCurve = .continuous; layer.masksToBounds = false
        layer.borderWidth = 0.5
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.backgroundColor = fillColor.cgColor
            layer.borderColor = strokeColor.cgColor
            layer.shadowColor = NSColor.controlAccentColor.cgColor
        }
        layer.shadowOpacity = glow ? 0.35 : 0
        layer.shadowRadius = 6; layer.shadowOffset = CGSize(width: 0, height: -2)
    }
}
