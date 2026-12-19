import Foundation

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
func words(_ numbers: UInt32...) -> Data {
    Data(numbers.flatMap { value in withUnsafeBytes(of: value.bigEndian) { Array($0) } })
}
func record(_ name: String, _ key: String, _ data: Data) -> Data {
    let prefix = words(UInt32(name.utf16.count)) + name.data(using: .utf16BigEndian)!
    return prefix + Data(key.utf8) + data
}
func blob(_ value: Data) -> Data {
    Data("blob".utf8) + words(UInt32(value.count)) + value
}
func plist(_ values: [String:Any]) throws -> Data {
    try blob(PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0))
}
let records = try [
    record(".", "bwsp", plist([
        "WindowBounds": "{{160, 140}, {640, 408}}", "ShowToolbar": false,
        "ShowSidebar": false, "ShowStatusBar": false, "ShowPathbar": false,
        "ShowTabView": false, "ContainerShowSidebar": false
    ])),
    record(".", "icvp", plist([
        "viewOptionsVersion": 1, "arrangeBy": "none", "backgroundType": 2,
        "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
        "backgroundImageAlias": Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])), "iconSize": 112.0,
        "textSize": 14.0, "labelOnBottom": true, "showItemInfo": false,
        "showIconPreview": true, "gridSpacing": 100.0, "gridOffsetX": 0.0,
        "gridOffsetY": 0.0, "scrollPositionX": 0.0, "scrollPositionY": 0.0
    ])),
    record(".", "vSrn", Data("long".utf8) + words(1)),
    record(".", "vstl", Data("typeicnv".utf8)),
    record("Applications", "Iloc", blob(words(480, 210, 0xffffffff, 0xffff0000))),
    record("YuReader.app", "Iloc", blob(words(160, 210, 0xffffffff, 0xffff0000)))
]

// One read-only Finder store. Buddy block offsets are relative to byte 4.
// Block 0 is the allocator, block 1 the tree header, block 2 its only leaf.
var store = Data(count: 8196)
func put(_ offset: Int, _ data: Data) {
    store.replaceSubrange(offset..<(offset + data.count), with: data)
}
put(0, words(1, 0x42756431, 2048, 2048, 2048))
put(4 + 32, words(2, 0, UInt32(records.count), 1, 4096))
let leaf = records.reduce(words(0, UInt32(records.count)), +)
precondition(leaf.count <= 4096)
put(4 + 4096, leaf)
put(4 + 2048, words(3, 0, 2048 + 11, 32 + 5, 4096 + 12))
var directory = words(1) + Data([4]) + Data("DSDB".utf8) + words(1)
for power in 0..<32 {
    let free = (6...10).contains(power) || power >= 13
    directory += free ? words(1, 1 << power) : words(0)
}
put(4 + 2048 + 8 + 256 * 4, directory)
try store.write(to: root.appendingPathComponent(".DS_Store"))
