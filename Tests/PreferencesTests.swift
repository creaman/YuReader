import Foundation

@main struct PreferencesTests {
    static func main() throws {
        let fm = FileManager.default
        let identifier = "com.xueqiusoft.yureader"
        precondition(Library.root.lastPathComponent == identifier)
        precondition(Library.logs.lastPathComponent == identifier)
        precondition(Library.cache.lastPathComponent == identifier)
        precondition(Library.downloads.deletingLastPathComponent().path == Library.cache.path)
        precondition(Library.root.path != Library.cache.path)
        precondition(Library.clearableStorage == [Library.downloads, Library.logs])
        precondition(!Library.clearableStorage.contains(Library.cache))
        for url in [Library.settings, Library.papers, Library.engines] {
            precondition(url.deletingLastPathComponent().path == Library.root.path)
        }
        let kept = Library.cleanupTargets(keepPapers: true)
        precondition(kept.contains(Library.engines) && kept.contains(Library.settings) && kept.contains(Library.tasks))
        precondition(!kept.contains { Library.papers.path == $0.path || Library.papers.path.hasPrefix($0.path + "/") })
        let erased = Library.cleanupTargets(keepPapers: false)
        precondition(erased.contains(Library.root) && erased.contains(Library.cache) && erased.contains(Library.logs))
        precondition((kept + erased).allSatisfy { $0.pathComponents.contains { $0.hasPrefix(identifier) } })
        let id = String(repeating: "a", count: 64)
        let name = UUID().uuidString
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        d.set(9, forKey: id)
        d.set("global", forKey: "componentSource")
        d.set(0.51, forKey: "reading.notesFraction")
        d.set("dark", forKey: "appearance")
        d.set(Data([1]), forKey: "sideChat.frame")
        Library.resetPreferences(d)
        precondition(d.integer(forKey: id) == 9)
        for key in ["appearance", "componentSource", "reading.notesFraction", "sideChat.frame"] {
            precondition(d.object(forKey: key) == nil)
        }
        let folder = fm.temporaryDirectory.appendingPathComponent(name)
        defer { try? fm.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Papers/papers.json")
        try Library.save([id], to: file)
        precondition(Library.load(file, fallback: [String]()) == [id])
        precondition(Library.diskSize(folder) > 0)
        precondition(Library.diskSize(folder.appendingPathComponent("absent")) == 0)
        print("PASS storage separation, settings reset, retained reading positions and nested disk usage")
    }
}
