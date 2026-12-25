import Foundation
// Package existing PNG assets, without resampling.
func size(_ value:Int) -> Data {
    var n = UInt32(value).bigEndian
    return Data(bytes:&n,count:4)
}
var icons = Data()
for (code,name) in [("icp4","16x16"),("icp5","32x32"),("icp6","32x32@2x"),("ic07","128x128"),("ic08","256x256"),("ic09","512x512"),("ic10","512x512@2x")] {
    let bytes = try Data(contentsOf:URL(fileURLWithPath:"SoundMax/Assets.xcassets/AppIcon.appiconset/icon_\(name).png"))
    icons += Data(code.utf8) + size(bytes.count+8) + bytes
}
try (Data("icns".utf8)+size(icons.count+8)+icons).write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
