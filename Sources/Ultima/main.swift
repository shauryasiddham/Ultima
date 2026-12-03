import AppKit

// Ultima is an agent app (LSUIElement): no Dock icon and no main window; it lives in the notch.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
