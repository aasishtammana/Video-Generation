import Foundation

// skytest in.ppm out.pgm : runs SkyMask on a binary PPM and writes the mask as a PGM.
func readPPM(_ path: String) -> (Int, Int, [UInt8])? {
    guard let data = FileManager.default.contents(atPath: path) else { return nil }
    let bytes = [UInt8](data)
    var fields: [String] = []
    var i = 0
    while fields.count < 4 && i < bytes.count {
        while i < bytes.count && (bytes[i] == 32 || bytes[i] == 10 || bytes[i] == 13 || bytes[i] == 9) { i += 1 }
        if i < bytes.count && bytes[i] == 35 { while i < bytes.count && bytes[i] != 10 { i += 1 }; continue }
        var tok = ""
        while i < bytes.count && !(bytes[i] == 32 || bytes[i] == 10 || bytes[i] == 13 || bytes[i] == 9) {
            tok.append(Character(UnicodeScalar(bytes[i]))); i += 1
        }
        fields.append(tok)
    }
    i += 1
    guard fields.count == 4, fields[0] == "P6", let w = Int(fields[1]), let h = Int(fields[2]) else { return nil }
    var rgba = [UInt8](repeating: 255, count: w * h * 4)
    for p in 0..<(w * h) {
        rgba[p * 4] = bytes[i + p * 3]; rgba[p * 4 + 1] = bytes[i + p * 3 + 1]; rgba[p * 4 + 2] = bytes[i + p * 3 + 2]
    }
    return (w, h, rgba)
}

let args = CommandLine.arguments
guard args.count >= 3, let (w, h, rgba) = readPPM(args[1]) else { print("bad input"); exit(1) }
let t0 = Date()
let mask = SkyMask.compute(rgba: rgba, width: w, height: h)
let ms = Date().timeIntervalSince(t0) * 1000
let skyline = mask.skylineRow(from: w / 5, to: w * 4 / 5, person: nil)
print("\(args[1]) \(w)x\(h) sky \(String(format: "%.3f", mask.fraction)) skyline \(skyline) \(Int(ms)) ms")
var out = Array("P5\n\(w) \(h)\n255\n".utf8)
out += mask.sky.map { $0 != 0 ? UInt8(255) : 0 }
FileManager.default.createFile(atPath: args[2], contents: Data(out))
