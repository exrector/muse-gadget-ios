import Foundation
import SwiftUI

/// Runtime localization for text that passes through models before reaching SwiftUI.
enum PalL10n {
    private static var overrideBundle: Bundle?

    static func setLanguageCode(_ code: String?) {
        guard let code, !code.isEmpty,
              let path = Bundle.main.path(forResource: code, ofType: "lproj"),
              let bundle = Bundle(path: path) else {
            overrideBundle = nil
            return
        }
        overrideBundle = bundle
    }

    static func text(_ key: String) -> String {
        NSLocalizedString(key, tableName: "Localizable", bundle: overrideBundle ?? .main, value: key, comment: "")
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: Locale.current, arguments: arguments)
    }

    static func key(_ value: String) -> LocalizedStringKey {
        LocalizedStringKey(value)
    }
}

extension MuseChatDirectoryPresentation.Status {
    var localizedText: String {
        switch self {
        case .online: return PalL10n.text("mac.status.online")
        case .offline: return PalL10n.text("mac.status.offline")
        case .unlinked: return PalL10n.text("chat.directory.notLinked")
        case .notReported: return PalL10n.text("chat.directory.notReported")
        case .stale(let last):
            return PalL10n.format("chat.directory.lastChecked", DateFormatter.localizedString(from: last, dateStyle: .short, timeStyle: .short))
        }
    }
    var icon: String {
        switch self {
        case .online: return "circle.fill"
        case .offline: return "circle.slash"
        case .unlinked: return "bubble.left"
        case .notReported: return "circle.dotted"
        case .stale: return "clock"
        }
    }
}
