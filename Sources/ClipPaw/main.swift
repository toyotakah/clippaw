import AppKit

// Entry point. Menu-bar only app (Info.plist also sets LSUIElement).
let clipPawApplication = NSApplication.shared
let clipPawDelegate = AppDelegate()
clipPawApplication.delegate = clipPawDelegate
clipPawApplication.setActivationPolicy(.accessory)
clipPawApplication.run()
