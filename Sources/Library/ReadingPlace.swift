import Foundation

enum ReadingMode: String, Codable, CaseIterable {
    case original = "原文", chinese = "中文", comparison = "原中对照"
}

struct PDFPosition: Codable, Equatable {
    var page:Int
    var fraction:CGFloat
    func valid(_ pages:Int)->Self {
        Self(page:max(0,min(page,pages-1)),fraction:min(1,max(0,fraction)))
    }
}

struct ArticleBookmark: Codable, Equatable {
    var section = 0
    var fraction = 0.0
    var folds: [Int]?
    var block: Int?
    var offset: Double?
}

struct ReadingPlace: Codable, Equatable {
    let id: String
    var page = 0
    var fraction: CGFloat = 0
    var zoom: CGFloat = 1
    var mode = ReadingMode.original
    var expanded = true
    var quick = true
    var synced = true
    var other:PDFPosition?
    var rightActive=false
    var section=0
    var sectionFraction:Double=0
    var briefPosition:ArticleBookmark?
    var deepPosition:ArticleBookmark?
    var zoomByMode:[String:CGFloat]?
    var twoPages:Bool?
    var fitPage:Bool?
    var preferredWholePage:Bool?

    func valid(pages: Int, translated: Bool) -> Self {
        var value = self
        value.page = max(0, min(page, pages - 1))
        value.fraction = min(1, max(0, fraction))
        value.zoom = min(5, max(0.4, zoom))
        value.section=max(0,section)
        value.sectionFraction=min(1,max(0,sectionFraction))
        value.other=translated && !synced ? other?.valid(pages):nil
        if !translated { value.mode = .original }
        return value
    }

    static func load(_ id: String, defaults: UserDefaults = .standard) -> Self {
        if let data = defaults.data(forKey: id),
           let saved = try? JSONDecoder().decode(Self.self, from: data), saved.id == id {
            return saved
        }
        return Self(id: id)
    }

    func save(_ defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: id)
        if defaults.string(forKey: "reading.last") != id { defaults.set(id, forKey: "reading.last") }
    }
}

struct ReadingHistory {
    private(set) var past = [ReadingPlace]()
    private(set) var future = [ReadingPlace]()

    mutating func record(_ place: ReadingPlace) {
        if past.last != place { past.append(place) }
        if past.count > 100 { past.removeFirst() }
        future.removeAll()
    }

    mutating func step(forward: Bool, from current: ReadingPlace) -> ReadingPlace? {
        if forward {
            guard let next = future.popLast() else { return nil }
            past.append(current)
            return next
        }
        guard let previous = past.popLast() else { return nil }
        future.append(current)
        return previous
    }

    mutating func remove(_ id: String) {
        past.removeAll { $0.id == id }
        future.removeAll { $0.id == id }
    }
}
