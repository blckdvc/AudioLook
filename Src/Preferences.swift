import Foundation

/// Réglages choisis depuis le menu de l'icône de la barre des menus.
/// (En démonstration, les valeurs par défaut s'appliquent et rien n'est enregistré.)
enum Prefs {
    private static let d = UserDefaults.standard
    private static let autoplayKey = "autoplay", detectTempoKey = "detectTempo", infoPanelKey = "infoPanelVisible"

    /// Lecture automatique : un fichier ouvert (ou sélectionné dans le Finder) démarre tout de suite.
    static var autoplay: Bool {
        get { DemoData.isEnabled || (d.object(forKey: autoplayKey) as? Bool ?? true) }
        set { if !DemoData.isEnabled { d.set(newValue, forKey: autoplayKey) } }
    }
    /// Détection du tempo des fichiers audio. Coupée (bruitages, ambiances…), le tempo n'est plus
    /// estimé ni affiché, sauf s'il est écrit dans le nom du fichier.
    static var detectTempo: Bool {
        get { DemoData.isEnabled || (d.object(forKey: detectTempoKey) as? Bool ?? true) }
        set { if !DemoData.isEnabled { d.set(newValue, forKey: detectTempoKey) } }
    }
    /// Fenêtre « Infos » (métadonnées du fichier) ouverte : rouverte au prochain lancement.
    static var infoPanelVisible: Bool {
        get { !DemoData.isEnabled && d.bool(forKey: infoPanelKey) }
        set { if !DemoData.isEnabled { d.set(newValue, forKey: infoPanelKey) } }
    }
}
