import SwiftUI
#if SETAPP
import Setapp
#else
import Sparkle
#endif

@main
struct TransLiteApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        // Empty scene - we're a menubar-only app
        Settings {
            EmptyView()
        }
    }
}

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    static var shared: AppDelegate!

    var statusBarController: StatusBarController?
    var hotkeyManager: HotkeyManager?
    var viewModel: AppViewModel?

    #if !SETAPP
    // Sparkle updater controller. The Setapp build must not ship an update
    // mechanism of its own — Setapp handles updates.
    var updaterController: SPUStandardUpdaterController!
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self

        #if SETAPP
        #if DEBUG
        // Surface the framework's activation chatter while testing locally
        SetappManager.logLevel = .debug
        SetappManager.setLogHandle { message, level in
            print("[Setapp:\(level)] \(message)")
        }
        #endif
        // Setapp updated the app in the background: offer its release notes
        SetappManager.shared.showReleaseNotesWindowIfNeeded()
        #elseif !LICENSE_SANDBOX
        // Initialize Sparkle updater
        updaterController = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        #endif

        #if LICENSE_SANDBOX
        // This build tests licensing only and needs no Accessibility access.
        UserDefaults.standard.register(defaults: ["hasSeenWelcome": true, "onboardingComplete": true])
        #endif

        // Initialize the view model
        viewModel = AppViewModel()

        AnalyticsClient.track("app_opened", properties: [
            "onboarding_complete": .boolean(viewModel?.onboardingStep == .complete),
            "accessibility_granted": .boolean(viewModel?.hasAccessibilityPermission ?? false)
        ])

        // Initialize the status bar controller
        if let viewModel = viewModel {
            statusBarController = StatusBarController(viewModel: viewModel)
            
            // Show popover on first launch (when onboarding is not complete)
            if viewModel.onboardingStep != .complete {
                // Delay so the status item is laid out and launch noise
                // (Gatekeeper, DMG windows) has settled
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                    self?.statusBarController?.showPopover(activating: true)
                }
            }
        }

        #if LICENSE_SANDBOX
        statusBarController?.showPopover(activating: true)
        #else
        // Initialize the hotkey manager with double-tap support
        hotkeyManager = HotkeyManager(
            onSingleTap: { [weak self] in
                self?.viewModel?.translateClipboard()
            },
            onDoubleTap: { [weak self] in
                self?.viewModel?.improveText()
            }
        )

        // Register the global hotkey with saved key code
        let savedKeyCode = UserDefaults.standard.integer(forKey: "hotkeyKeyCode")
        let keyCode = savedKeyCode > 0 ? UInt32(savedKeyCode) : HotkeyManager.defaultKeyCode
        hotkeyManager?.registerHotkey(keyCode: keyCode)
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkeyManager?.unregisterHotkey()
    }
}
