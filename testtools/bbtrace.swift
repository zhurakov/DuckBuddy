import Foundation
import CoreGraphics
// prints "t x y" of the Beachball ball window (200x200, layer>0) every ~8 ms for N seconds (CG top-left coords, changes only)
let secs = Double(CommandLine.arguments.dropFirst().first ?? "3") ?? 3
let t0 = Date()
var last = ""
while Date().timeIntervalSince(t0) < secs {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    if let w = list.first(where: { ($0[kCGWindowOwnerName as String] as? String) == "Beachball" && ($0[kCGWindowLayer as String] as? Int ?? 0) > 0 }),
       let b = w[kCGWindowBounds as String] as? [String: CGFloat] {
        let s = String(format: "%.0f %.0f", b["X"]!, b["Y"]!)
        if s != last { print(String(format: "%.3f ", Date().timeIntervalSince(t0)) + s); last = s; fflush(stdout) }
    }
    usleep(8000)
}
