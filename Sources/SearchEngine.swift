import Foundation

enum SearchEngine: String, CaseIterable {
    case google = "Google"
    case duckDuckGo = "DuckDuckGo"

    private static let queryCharacters = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~!$'()*,;:@/?")

    func search(_ query: String) -> URL {
        let prefix = self == .google ? "https://www.google.com/search?hl=ko&gl=hk&q=" : "https://duckduckgo.com/?q="
        // Keep a literal plus distinct from a form-encoded space, including for the fallback engine.
        let value = query.addingPercentEncoding(withAllowedCharacters: Self.queryCharacters)!
        return URL(string: prefix + value)!
    }

    static func alternative(for url: URL?) -> (engine: SearchEngine, query: String)? {
        guard let url, url.query != nil else { return nil }
        let engine: SearchEngine
        switch url.host?.lowercased() {
        case "www.google.com" where url.path(percentEncoded:false) == "/search": engine = .duckDuckGo
        case "duckduckgo.com", "www.duckduckgo.com":
            let path = url.path(percentEncoded:false)
            guard path.isEmpty || path == "/" else { return nil }
            engine = .google
        default: return nil
        }
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443,
              var parts = URLComponents(url:url,resolvingAgainstBaseURL:false) else { return nil }
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%20")
        guard let query = parts.queryItems?.first(where:{ $0.name == "q" })?.value,
              !query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return nil }
        return (engine,query)
    }
}
