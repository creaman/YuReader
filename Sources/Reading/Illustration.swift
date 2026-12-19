import Foundation

struct Illustration:Codable,Equatable {
    let page:Int
    let id:String
    let box:[Double]
    let read:String
    let rows:[[String]]?
    var key:String { "P\(page+1)-\(id)" }
    var label:String { (id.hasPrefix("T") ? "表 " : "图 ") + id.dropFirst() }
    var crop:[Double] {
        [max(0,box[0]-0.005),max(0,box[1]-0.004),min(1,box[2]+0.005),min(1,box[3]+0.001)]
    }
    var citation:Citation {
        Citation(page:page,quote:nil,rect:[box[0],box[1],box[2]-box[0],box[3]-box[1]],start:-2,end:-2)
    }

    static func validID(_ id:String) -> Bool {
        id.range(of:"^[FT][A-Z0-9.-]{1,10}$",options:.regularExpression) != nil
    }

    static func parse(_ images:[Int:String]) -> [Illustration] {
        var result = [Illustration](), seen = Set<String>()
        for page in images.keys.sorted() {
            guard let text = images[page], let a = text.firstIndex(of:"{"),let b = text.lastIndex(of:"}"), a < b,
                  let root = try? JSONSerialization.jsonObject(with:Data(text[a...b].utf8)) as? NoteParser.Row,
                  let items = root["items"] as? [NoteParser.Row] else { continue }
            for item in items.prefix(24) {
                guard let id = NoteParser.string(item["id"])?.uppercased(),
                      validID(id),
                      let box = NoteParser.box(item["box"]), let read = NoteParser.string(item["read"]),
                      seen.insert("\(page)-"+id).inserted else { continue }
                var rows:[[String]]?
                if id.hasPrefix("T"), let data = item["rows"] as? [[Any]], let width = data.first?.count,
                   (2...32).contains(width), (2...100).contains(data.count), data.allSatisfy({ $0.count == width }) {
                    rows = data.map { $0.map { NoteParser.string($0) ?? ($0 as? NSNumber)?.stringValue ?? "—" } }
                }
                result.append(Illustration(page:page,id:id,box:box,read:read,rows:rows))
            }
        }
        return result
    }

    static func assigned(_ images:[Illustration],plan:Outline,index:Int) -> [Illustration] {
        images.filter { image in
            let owner = plan.topics.firstIndex { $0.assets?.contains(image.key) == true }
                ?? plan.topics.firstIndex { $0.pages.contains(image.page+1) }
            return owner == index
        }
    }
}
