import AppKit

MainActor.assumeIsolated {
    // The custom document controller must be the first one created.
    _ = DocumentController()

    let app = NSApplication.shared
    let appDelegate = AppDelegate()
    app.delegate = appDelegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(appDelegate) {
        app.run()
    }
}
