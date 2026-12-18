import AppKit

// pellicle-windows list <pid>: one line per on-screen window of that process,
//   "<id> <width>x<height> layer=<n> under=<n> behind-all=<yes|no>": under counts other apps' normal-level
//   windows ordered in front of it, behind-all means none of them is ordered behind it.
// pellicle-windows frontmost: the PID of the frontmost app.

let arguments = CommandLine.arguments
switch arguments.count > 1 ? arguments[1] : "" {
case "frontmost":
    print(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0)
case "list" where arguments.count > 2:
    guard let pid = Int(arguments[2]) else { exit(2) }
    let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
    let windows = (CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]) ?? []
    for (index, window) in windows.enumerated() where window[kCGWindowOwnerPID as String] as? Int == pid {
        guard let id = window[kCGWindowNumber as String] as? Int,
              let boundsInfo = window[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: boundsInfo),
              bounds.width >= 4, bounds.height >= 4 else { continue }
        let layer = window[kCGWindowLayer as String] as? Int ?? 0
        func otherApps(_ slice: ArraySlice<[String: Any]>) -> Int {
            slice.filter { $0[kCGWindowOwnerPID as String] as? Int != pid && $0[kCGWindowLayer as String] as? Int == 0 }.count
        }
        let under = otherApps(windows[..<index])
        let behindAll = otherApps(windows[(index + 1)...]) == 0
        print("\(id) \(Int(bounds.width))x\(Int(bounds.height)) layer=\(layer) under=\(under) behind-all=\(behindAll ? "yes" : "no")")
    }
default:
    FileHandle.standardError.write("usage: pellicle-windows list <pid> | frontmost\n".data(using: .utf8)!)
    exit(2)
}
