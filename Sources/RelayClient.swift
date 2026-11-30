import Foundation

struct BrowserError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

private final class NoRelayRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
final class RelayClient {
    private var network: URLSession?
    func cancel() { network?.invalidateAndCancel() }

    static func endpoint(_ value: String, allowLoopback: Bool = false) -> URL? {
        guard let url = URL(string: value), let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.fragment == nil else { return nil }
        if url.scheme == "https" { return url }
        let loopbacks = ["127.0.0.1", "localhost", "::1", "[::1]"]
        return allowLoopback && url.scheme == "http" && loopbacks.contains(host) ? url : nil
    }

    func send(url: URL, token: String, input: Data, hasImage: Bool, onText: (String) -> Void) async throws {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 75
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = input
        let session = URLSession(configuration: .ephemeral, delegate: NoRelayRedirects(), delegateQueue: nil)
        network = session
        defer { session.invalidateAndCancel(); if network === session { network = nil } }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw BrowserError("중계 서버가 요청을 처리하지 못했습니다 (HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)).") }
        var received = false
        if hasImage && http.value(forHTTPHeaderField:"X-JMB-Screen") != "accepted" {
            throw BrowserError("현재 화면을 보내려면 중계 서버도 JMB 0.3.0 이상으로 업데이트해 주세요.")
        }
        for try await line in bytes.lines where line.hasPrefix("data:") {
            try Task.checkCancellation()
            let body = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if body == "[DONE]" { break }
            guard let event = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any] else { continue }
            switch event["type"] as? String {
            case "response.output_text.delta", "response.refusal.delta":
                if let delta = event["delta"] as? String { onText(delta); received = true }
            case "response.completed": if received { return }
            case "error","response.failed","response.incomplete": throw BrowserError("응답이 중단되었습니다. 다시 시도해 주세요.")
            default: break
            }
        }
        throw BrowserError("중계 서버 연결이 답변 완료 전에 끝났습니다.")
    }
}
