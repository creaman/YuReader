import Foundation

struct PDFTextMatch:Sendable {
    let page:Int
    let range:NSRange
    let snippet:String
    var translated=false

    // Each output UTF-16 unit points back to the original PDFKit string.
    private static func normalized(_ text:String)->([UInt16],[Int]) {
        let input=Array(text.utf16)
        var units=[UInt16](), offsets=[Int]()
        units.reserveCapacity(input.count)
        offsets.reserveCapacity(input.count)
        func han(_ c:UInt16)->Bool {(0x3400...0x9fff).contains(c) || (0xf900...0xfaff).contains(c)}
        var gap=false, newline=false
        for (i,c) in input.enumerated() {
            if c==0xad {continue}
            if c==32 || (9...13).contains(c) || c==160 || c==0x3000 || (0x2000...0x200a).contains(c) {
                gap=true
                if c==10 || c==13 {newline=true}
                continue
            }
            if gap,let last=units.last, !(han(last) && han(c)), !(newline && last==45) {
                units.append(32);offsets.append(i-1)
            }
            gap=false;newline=false
            units.append((0xff01...0xff5e).contains(c) ? c-0xfee0:c)
            offsets.append(i)
        }
        return (units,offsets)
    }

    static func scan(_ text:String,page:Int,query:String,translated:Bool=false)->[Self] {
        let needle=String(decoding:normalized(query).0,as:UTF16.self)
        guard !needle.isEmpty,!text.isEmpty else {return []}
        let (units,offsets)=normalized(text)
        let source=text as NSString
        let searchable=String(decoding:units,as:UTF16.self) as NSString
        var matches=[Self]()
        var offset=0
        while offset<searchable.length && !Task.isCancelled {
            let hit=searchable.range(of:needle,options:[.caseInsensitive,.diacriticInsensitive],
                range:NSRange(location:offset,length:searchable.length-offset))
            guard hit.location != NSNotFound,hit.length>0 else {break}
            offset=NSMaxRange(hit)
            let start=offsets[hit.location],end=offsets[offset-1]+1
            let left=max(0,start-18),right=min(source.length,end+36)
            let snippet=source.substring(with:NSRange(location:left,length:right-left))
                .split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")
            matches.append(Self(page:page,range:NSRange(location:start,length:end-start),snippet:snippet,translated:translated))
        }
        return matches
    }
}
