import Foundation

enum AppConfig {
    private static let defaultPrimaryEndpoint = URL(string: "http://Iphone.Pro.local:5055/")!
    private static let defaultFallbackEndpoints: [URL] = [
        URL(string: "http://192.168.1.32:5055/")!
    ]

    static let primaryEndpoint = configuredURL(named: "CodexPrimaryEndpoint") ?? defaultPrimaryEndpoint
    static let fallbackEndpoints = configuredURLs(named: "CodexFallbackEndpoints")
        .filter { $0 != primaryEndpoint } + defaultFallbackEndpoints.filter { $0 != primaryEndpoint }

    private static func configuredURL(named key: String) -> URL? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String else {
            return nil
        }
        return url(from: value)
    }

    private static func configuredURLs(named key: String) -> [URL] {
        let rawValue = Bundle.main.object(forInfoDictionaryKey: key)
        if let values = rawValue as? [String] {
            return values.compactMap(url(from:))
        }
        if let value = rawValue as? String {
            return value.split(separator: ",").compactMap { url(from: String($0)) }
        }
        return []
    }

    private static func url(from value: String) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("$(") else {
            return nil
        }
        return URL(string: trimmed)
    }
}
