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
