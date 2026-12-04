import Foundation
import CoreGraphics
let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
for w in list where (w[kCGWindowOwnerName as String] as? String) == "Beachball" {
  let b = w[kCGWindowBounds as String] as? [String: CGFloat] ?? [:]
  print(w[kCGWindowNumber as String]!, "layer", w[kCGWindowLayer as String]!, "on", w[kCGWindowIsOnscreen as String] ?? 0, "alpha", w[kCGWindowAlpha as String]!, b["X"]!, b["Y"]!, b["Width"]!, b["Height"]!, w[kCGWindowName as String] ?? "")
}
