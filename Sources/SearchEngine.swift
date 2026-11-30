import Foundation

enum SearchEngine: String, CaseIterable {
    case google = "Google"
    case duckDuckGo = "DuckDuckGo"

    private var endpoint: URL {
        switch self {
        case .google: return URL(string:"https://www.google.com/search")!
        case .duckDuckGo: return URL(string:"https://duckduckgo.com/")!
        }
    }

    func search(_ query: String) -> URL {
        var components = URLComponents(url:endpoint,resolvingAgainstBaseURL:false)!
        var items = [URLQueryItem(name:"q",value:query)]
        if self == .google {
            items.append(URLQueryItem(name: "hl", value: "ko"))
            items.append(URLQueryItem(name: "gl", value: "hk"))
        }
        components.queryItems = items
        // Search providers interpret a raw plus as a space in form-encoded queries.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        return components.url!
    }

    static func alternative(for url: URL?) -> (engine: SearchEngine, query: String)? {
        guard let url, var parts = URLComponents(url:url,resolvingAgainstBaseURL:false),
              parts.scheme == "https", parts.user == nil, parts.password == nil,
              parts.port == nil || parts.port == 443 else { return nil }
        let engine: SearchEngine
        switch (parts.host?.lowercased(), parts.path) {
        case ("duckduckgo.com",""), ("duckduckgo.com","/"), ("www.duckduckgo.com","/"): engine = .google
        case ("www.google.com","/search"), ("google.com","/search"): engine = .duckDuckGo
        default: return nil
        }
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%20")
        guard let query = parts.queryItems?.first(where:{ $0.name == "q" })?.value,
              !query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return nil }
        return (engine,query)
    }
}
