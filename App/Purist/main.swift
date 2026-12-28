import AppKit

// Windows are not restored, so macOS has nothing to ask after a crash. Its question would keep quick add from working until answered.
UserDefaults.standard.register(defaults: ["ApplePersistenceIgnoreState": true])
let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.run()
