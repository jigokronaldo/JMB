import Foundation

@main struct RelayEndpointTests {
    @MainActor static func main() async throws {
        let invalid = [
            "http://localhost:8765/ask", "http://127.0.0.1/ask", "http://[::1]/ask",
            "https://fixture:fixture@localhost/ask", "https://localhost/ask#fragment", "file:///test"
        ]
        for address in invalid {
            precondition(RelayClient.endpoint(address) == nil)
            do {
                try await RelayClient().send(url: URL(string: address)!, token: "fixture", input: Data(), hasImage: false) { _ in }
                preconditionFailure("Invalid relay endpoint accepted")
            } catch is BrowserError {}
        }
        precondition(RelayClient.endpoint("https://localhost:8765/ask") != nil)
        print("PASS relay transport policy at configuration and send")
    }
}
