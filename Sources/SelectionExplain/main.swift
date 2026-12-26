import AppKit

if CommandLine.arguments.contains("--selftest") {
    CLI.selftest()
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
