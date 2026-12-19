import Foundation

@main enum TransportTests {
    @MainActor static func main() async throws {
        let fm = FileManager.default
        precondition(Library.root.path == ProcessInfo.processInfo.environment["TEST_LIBRARY"])
        let file = Library.settings.appendingPathComponent("prefs.json")
        let prefs = Preferences()
        let saved = try Vault.persist(prefs, edits:[prefs.connections[0].id:"sentinel"], to:file)
        let disk = try Data(contentsOf:file)
        precondition(disk.range(of:Data("sentinel".utf8)) == nil)
        let clientKey = try saved.resolve(.reading).key
        precondition(clientKey == "sentinel")
        var replaced = saved.connections[0]
        replaced.address = "https://other.invalid"
        precondition((try? Vault.key(replaced, edits:[:])) == nil)
        Journal.write("HTTP 401 Bearer sentinel")
        for _ in 0..<100 {
            if let bytes = try? Data(contentsOf:Journal.file), !bytes.isEmpty {break}
            try await Task.sleep(for:.milliseconds(20))
        }
        let log = try String(contentsOf:Journal.file, encoding:.utf8)
        precondition(log.contains("HTTP 401") && !log.contains("sentinel"))
        for url in [Library.settings.appendingPathComponent("device.key"),Journal.file] {
            let attributes = try fm.attributesOfItem(atPath:url.path)
            precondition(attributes[.posixPermissions] as? Int == 0o600)
        }
        print("PASS isolated encrypted key, endpoint binding, diagnostic redaction and permissions")
        let base = URL(string: CommandLine.arguments[1])!
        func client(_ path: String) -> Client {
            Client(base: base.appendingPathComponent(path), model: "fixture", key: "sentinel")
        }
        let direct = client("direct")
        let text = try await direct.send("sample", image: Data([0,1]))
        let vector = try await direct.embed(["sample"])
        let stream = try await direct.chatText("sample") { _ in }
        precondition(text == "ok" && vector == [[0,1]] && stream == "ok")
        print("PASS direct model POST, image, embedding and stream")
        for status in [301,302,303,307,308,401] {
            let remote = client(String(status))
            do {
                _ = try await remote.send("sample")
                fatalError("Expected refusal")
            } catch {
                precondition(error.localizedDescription.contains("HTTP \(status)") && !error.localizedDescription.contains("sentinel"))
            }
        }
        do { _ = try await client("307").embed(["sample"]); fatalError() }
        catch { precondition(error.localizedDescription.contains("HTTP 307")) }
        do { _ = try await client("308").chatText("sample") { _ in }; fatalError() }
        catch { precondition(error.localizedDescription.contains("HTTP 308")) }
        let session = ModelTransport.session()
        defer { session.invalidateAndCancel() }
        precondition(session.configuration.urlCache == nil && session.configuration.httpCookieStorage == nil && session.configuration.urlCredentialStorage == nil)
        let (result, _) = try await session.data(from: base.appendingPathComponent("audit"))
        precondition(String(decoding:result,as:UTF8.self) == "11/0")
        print("PASS redirects blocked, error redaction, no cookie or credential storage, no URL cache")
    }
}
