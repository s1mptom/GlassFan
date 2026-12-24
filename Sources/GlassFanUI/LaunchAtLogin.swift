import AppKit
import ServiceManagement

/// Opening GlassFan with the Mac. The daemon starts by itself and drives the curves; what
/// was missing after a restart was the menu bar's number, until someone opened the app.
@MainActor
enum LaunchAtLogin {
    static var status: SMAppService.Status { SMAppService.mainApp.status }

    static func set(_ on: Bool) throws {
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }

    /// Whether this launch was the login's doing rather than the user's - then the menu
    /// bar is all that is wanted, and no window.
    private(set) static var openedApp = false

    /// Only the event that opened the app says so, and only while it is being handled.
    static func noteLaunch() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didFinishLaunchingNotification, object: nil, queue: nil
        ) { _ in
            MainActor.assumeIsolated {
                let event = NSAppleEventManager.shared().currentAppleEvent
                openedApp = (event?.eventID == kAEOpenApplication
                    && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem)
                    || ProcessInfo.processInfo.environment["GLASSFAN_LOGIN_LAUNCH"] == "1"
            }
        }
    }

    /// Puts the window away, unseen: transparent while it is set up, which takes a moment,
    /// then closed as a user would close it.
    /// Once: the window asks again each time it appears, and would shut itself on whoever
    /// opened it from the menu bar.
    static func putWindowAway() async {
        openedApp = false
        guard let window = NSApp.windows.first(where: { $0.canBecomeMain && $0.styleMask.contains(.titled) })
        else { return }
        window.alphaValue = 0
        try? await Task.sleep(for: .milliseconds(600))
        window.close()
        window.alphaValue = 1
    }
}
