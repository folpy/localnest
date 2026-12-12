import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

// Vývojový nástroj pro vizuální kontrolu GUI (§10.8): výpis oken, kliky,
// klávesy a změna velikosti okna LocalNest přes CGEvent/AX.
// Požaduje Přístupnost (Accessibility) pro tento podpis (bundle cz.localnest.uiprobe).

let args = CommandLine.arguments
guard args.count >= 2 else {
    print("použití: Uiprobe <windows|click X Y|type TEXT|key NAZEV|resize W H>")
    exit(2)
}

func activateLocalNest() {
    for app in NSRunningApplication.runningApplications(withBundleIdentifier: "dev.localnest.app") {
        app.activate(options: [.activateAllWindows])
    }
    Thread.sleep(forTimeInterval: 0.8)
}

func postKey(_ vk: CGKeyCode, flags: CGEventFlags = [], unicode: UniChar? = nil) {
    let src = CGEventSource(stateID: .combinedSessionState)
    if let down = CGEvent(keyboardEventSource: src, virtualKey: vk, keyDown: true) {
        down.flags = flags
        if let unicode {
            var chars = [unicode]
            down.keyboardSetUnicodeString(stringLength: 1, unicodeString: &chars)
        }
        down.post(tap: .cgSessionEventTap)
    }
    Thread.sleep(forTimeInterval: 0.05)
    if let up = CGEvent(keyboardEventSource: src, virtualKey: vk, keyDown: false) {
        up.flags = flags
        if let unicode {
            var chars = [unicode]
            up.keyboardSetUnicodeString(stringLength: 1, unicodeString: &chars)
        }
        up.post(tap: .cgSessionEventTap)
    }
}

let keycodes: [Character: CGKeyCode] = [
    "a": 0x00, "b": 0x0B, "c": 0x08, "d": 0x02, "e": 0x0E, "f": 0x03, "g": 0x05,
    "h": 0x04, "i": 0x22, "j": 0x26, "k": 0x28, "l": 0x25, "m": 0x2E, "n": 0x2D,
    "o": 0x1F, "p": 0x23, "q": 0x0C, "r": 0x0F, "s": 0x01, "t": 0x11, "u": 0x20,
    "v": 0x09, "w": 0x0D, "x": 0x07, "y": 0x10, "z": 0x06,
    "0": 0x1D, "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15, "5": 0x17,
    "6": 0x16, "7": 0x1A, "8": 0x1C, "9": 0x19, "-": 0x1B, "_": 0x1B, " ": 0x31, ".": 0x2F,
]

switch args[1] {
case "trust":
    print("AXTrusted:", AXIsProcessTrusted())

case "windows":
    if let windows = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] {
        for w in windows {
            let owner = w[kCGWindowOwnerName as String] as? String ?? "?"
            guard owner.contains("LocalNest") else { continue }
            let num = w[kCGWindowNumber as String] ?? "?"
            let name = w[kCGWindowName as String] as? String ?? ""
            var x = 0, y = 0, wd = 0, ht = 0
            if let b = w[kCGWindowBounds as String] as? [String: Any] {
                x = (b["X"] as? NSNumber)?.intValue ?? 0
                y = (b["Y"] as? NSNumber)?.intValue ?? 0
                wd = (b["Width"] as? NSNumber)?.intValue ?? 0
                ht = (b["Height"] as? NSNumber)?.intValue ?? 0
            }
            print("id=\(num) name=\(name) x=\(x) y=\(y) w=\(wd) h=\(ht)")
        }
    }

case "click":
    guard args.count >= 4, let x = Double(args[2]), let y = Double(args[3]) else { exit(2) }
    activateLocalNest()
    let src = CGEventSource(stateID: .combinedSessionState)
    let point = CGPoint(x: x, y: y)
    if let move = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left) {
        move.post(tap: .cgSessionEventTap)
    }
    Thread.sleep(forTimeInterval: 0.25)
    if let down = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left) {
        down.post(tap: .cgSessionEventTap)
    }
    Thread.sleep(forTimeInterval: 0.15)
    if let up = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) {
        up.post(tap: .cgSessionEventTap)
    }
    Thread.sleep(forTimeInterval: 0.8)
    print("kliknuto \(x),\(y)")

case "type":
    let text = args.dropFirst(2).joined(separator: " ")
    activateLocalNest()
    // přímé doručení do procesu LocalNest (spolehlivější než session tap)
    let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "dev.localnest.app")
        .first?.processIdentifier ?? 0
    for ch in text {
        guard let vk = keycodes[ch] else { continue }
        let src = CGEventSource(stateID: .combinedSessionState)
        if let down = CGEvent(keyboardEventSource: src, virtualKey: vk, keyDown: true) {
            if pid > 0 { down.postToPid(pid) } else { down.post(tap: .cgSessionEventTap) }
        }
        Thread.sleep(forTimeInterval: 0.05)
        if let up = CGEvent(keyboardEventSource: src, virtualKey: vk, keyDown: false) {
            if pid > 0 { up.postToPid(pid) } else { up.post(tap: .cgSessionEventTap) }
        }
        Thread.sleep(forTimeInterval: 0.07)
    }
    print("napsáno: \(text)")
    Thread.sleep(forTimeInterval: 0.8)

case "key":
    guard args.count >= 3 else { exit(2) }
    let name = args[2]
    activateLocalNest()
    let vkMap: [String: CGKeyCode] = [
        "down": 0x7D, "up": 0x7E, "tab": 0x30, "return": 0x24, "escape": 0x35,
        "space": 0x31, "delete": 0x33, "fwddelete": 0x75, "left": 0x7B, "right": 0x7C,
        "pagedown": 0x79, "pageup": 0x74, "home": 0x73, "end": 0x77,
    ]
    if name == "cmdcomma" {
        postKey(0x2B, flags: .maskCommand)
    } else if name == "cmdw" {
        postKey(0x0D, flags: .maskCommand)
    } else if name == "cmdq" {
        postKey(0x0C, flags: .maskCommand)
    } else if let vk = vkMap[name] {
        postKey(vk)
    } else {
        print("neznámá klávesa: \(name)")
        exit(2)
    }
    Thread.sleep(forTimeInterval: 0.8)
    print("klávesa: \(name)")

case "resize":
    guard args.count >= 4, let w = Double(args[2]), let h = Double(args[3]) else { exit(2) }
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "dev.localnest.app").first else {
        print("LocalNest neběží")
        exit(1)
    }
    let axApp = AXUIElementCreateApplication(app.processIdentifier)
    var windowsRef: CFTypeRef?
    guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsRef) == .success,
          let windows = windowsRef as? [AXUIElement], let main = windows.first else {
        print("okna nenalezena (AX)")
        exit(1)
    }
    var size = CGSize(width: w, height: h)
    let result = AXUIElementSetAttributeValue(main, kAXSizeAttribute as CFString, size as CFTypeRef)
    print("resize \(Int(w))x\(Int(h)) výsledek: \(result.rawValue)")
    Thread.sleep(forTimeInterval: 0.8)

default:
    print("neznámý režim: \(args[1])")
    exit(2)
}
