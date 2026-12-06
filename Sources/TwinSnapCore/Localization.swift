import Foundation

public enum AppLanguage: String, CaseIterable, Codable {
    case korean = "ko", japanese = "ja", english = "en", chinese = "zh-Hans", spanish = "es"

    public var name: String {
        switch self {
        case .korean: return "한국어"
        case .japanese: return "日本語"
        case .english: return "English"
        case .chinese: return "简体中文"
        case .spanish: return "Español"
        }
    }

    public static var system: Self {
        for identifier in Locale.preferredLanguages {
            if let language = allCases.first(where:{ identifier.lowercased().hasPrefix($0.rawValue.prefix(2)) }) {
                return language
            }
        }
        return .english
    }
}

public enum L10n {
    public static var language = AppLanguage.system
    private static let catalog: [String: [String]] = {
        guard let url = Bundle.main.url(forResource:"Localizations",withExtension:"json"),
              let data = try? Data(contentsOf:url),
              let catalog = try? JSONDecoder().decode([String: [String]].self,from:data) else { return [:] }
        return catalog
    }()
    private static let placeholders = try! NSRegularExpression(pattern:#"\{([0-9]+)\}"#)

    public static func text(_ key: String, _ arguments: String...) -> String {
        let translations = catalog[key]
        let index = AppLanguage.allCases.firstIndex(of:language) ?? 0
        let original = translations.flatMap { $0.indices.contains(index) ? $0[index] : nil } ?? key
        guard !arguments.isEmpty else { return original }
        let source = original as NSString
        var result = original
        for match in placeholders.matches(in:original,range:NSRange(location:0,length:source.length)).reversed() {
            guard let index = Int(source.substring(with:match.range(at:1))), arguments.indices.contains(index),
                  let range = Range(match.range,in:result) else { continue }
            result.replaceSubrange(range,with:arguments[index])
        }
        return result
    }
}
