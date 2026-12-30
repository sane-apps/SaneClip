import AppKit
import KeyboardShortcuts
import SaneUI
import SwiftUI
#if !APP_STORE
    @preconcurrency import ApplicationServices
#endif
import LocalAuthentication
import os.log

let appLogger = Logger(subsystem: "com.saneclip.app", category: "App")

@MainActor
func menuBarTemplateImage(named systemName: String) -> NSImage? {
    let image = NSImage(systemSymbolName: systemName, accessibilityDescription: "SaneClip")
    image?.isTemplate = true
    return image
}

extension KeyboardShortcuts.Name {
    static let showClipboardHistory = Self("showClipboardHistory")
    static let pasteAsPlainText = Self("pasteAsPlainText")
    static let pasteFromStack = Self("pasteFromStack")
    static let pasteSmartMode = Self("pasteSmartMode")
    static let ignoreNextCopy = Self("ignoreNextCopy")
    static let captureScreenshot = Self("captureScreenshot")
    static let captureText = Self("captureText")
    // Quick paste shortcuts for items 1-9
    static let pasteItem1 = Self("pasteItem1")
    static let pasteItem2 = Self("pasteItem2")
    static let pasteItem3 = Self("pasteItem3")
    static let pasteItem4 = Self("pasteItem4")
    static let pasteItem5 = Self("pasteItem5")
    static let pasteItem6 = Self("pasteItem6")
    static let pasteItem7 = Self("pasteItem7")
    static let pasteItem8 = Self("pasteItem8")
    static let pasteItem9 = Self("pasteItem9")
}

// MARK: - AppDelegate

/// Feature lists for the welcome pages. Setapp review rejects pricing words (free, trial, price,
/// subscription), so the Setapp build gets neutral lines; direct and App Store keep their wording.
enum SaneClipOnboardingCopy {
    enum Channel {
        case direct
        case appStore
        case setapp
    }

    static func basicFeatures(for channel: Channel) -> [(icon: String, text: String)] {
        // Setapp unlocks everything, so it names no Basic limit and no price.
        let history = channel == .setapp
            ? "Clipboard history you can search and recover"
            : "Clipboard history — last 50 items"
        let companion = channel == .setapp
            ? "iPhone & iPad companion app with optional private iCloud sync"
            : "Free iPhone & iPad companion app with optional private iCloud sync"
        return [
            ("clipboard", history),
            ("magnifyingglass", "Search, source-aware filtering, and pinning"),
            ("cursorarrow.motionlines", "Open history at the menu bar icon or mouse cursor"),
            ("camera.viewfinder", "Capture Screenshot saves images into history"),
            ("iphone", companion),
            ("lock.shield", "On-device privacy defaults and excluded apps")
        ]
    }

    static func proFeatures(for channel: Channel) -> [(icon: String, text: String)] {
        let first: (icon: String, text: String) = channel == .direct
            ? ("checkmark", "Enjoy 14 days of Pro")
            : ("checkmark", "Everything in Basic, plus:")
        return [
            first,
            ("infinity", "Unlimited clipboard history"),
            ("textformat.alt", "Paste as plain text, Smart Paste, and text transforms"),
            ("text.viewfinder", "OCR Capture for text grabs and searchable screenshot sidecars"),
            ("square.stack.3d.up", "Paste Stack for forms and structured workflows"),
            ("text.quote", "Snippets with placeholders"),
            ("tag.fill", "Titles, tags, collections, and item notes"),
            ("ruler", "Clipboard Rules to auto-clean what you copy"),
            ("touchid", "Touch ID history lock and history encryption"),
            ("arrow.up.arrow.down.circle", "Export / import history")
        ]
    }
}

@MainActor
class SaneClipAppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!
    var popover: NSPopover!
    var historyWindow: NSWindow?, historyWindowOutsideClickMonitor: Any?, historyWindowOutsideClickLocalMonitor: Any?
    var lastExternalPasteTargetApplication: NSRunningApplication?
    var licenseGateWindow: NSWindow?
    var clipboardManager: ClipboardManager!
    let screenCaptureService = ScreenCaptureService()
    let captureOCRService = CaptureOCRService()
    #if !APP_STORE && !SETAPP
        var updateService: UpdateService!
    #endif
    /// Track when user last authenticated with Touch ID (grace period)
    var lastAuthenticationTime: Date? // internal: +HistoryWindow auth gate reads/writes
    let authGracePeriod: TimeInterval = 30.0 // seconds - stays unlocked for 30s

    // MARK: - License

    #if APP_STORE
        let licenseService = LicenseService(
            appName: "SaneClip",
            purchaseBackend: .appStore(productID: "com.saneclip.app.pro.unlock"),
            keychain: NonBlockingKeychainService.appLicenseKeychain(),
            userDefaults: ClipPreferences.current
        )
    #elseif SETAPP
        let licenseService = LicenseService(
            appName: "SaneClip",
            purchaseBackend: .setapp,
            keychain: NonBlockingKeychainService.appLicenseKeychain(),
            userDefaults: ClipPreferences.current
        )
    #else
        let licenseService = LicenseService(
            appName: "SaneClip",
            checkoutURL: LicenseService.directCheckoutURL(appSlug: "saneclip"),
            keychain: NonBlockingKeychainService.appLicenseKeychain(),
            proTrial: .init(storageKeyPrefix: "saneclip.pro_trial"),
            userDefaults: ClipPreferences.current
        )
    #endif

    private let hasSeenWelcomeKey = "hasSeenWelcome"
    private let welcomeResumePageKey = "welcomeResumePage"
    private let historyShortcutReliableDefaultMigrationKey = "historyShortcutReliableDefaultMigration_v234_controlY"
    private let permissionsWelcomePage = 5
    nonisolated static let isolatedAIQAFlag = ClipboardManager.isolatedAIQAFlag
    nonisolated static let noKeychainFlag = ClipboardManager.noKeychainFlag

    nonisolated static func isIsolatedAIQAModeEnabled(
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> Bool {
        ClipboardManager.isIsolatedAIQAModeEnabled(arguments: arguments)
    }

    var isIsolatedAIQAMode: Bool {
        Self.isIsolatedAIQAModeEnabled()
    }

    var requiresHistoryAuth: Bool { // internal: +HistoryWindow auth gate
        SettingsModel.shared.requireTouchID
    }

    private var hasSeenWelcome: Bool {
        get { UserDefaults.standard.bool(forKey: hasSeenWelcomeKey) }
        set {
            guard !isIsolatedAIQAMode else { return }
            UserDefaults.standard.set(newValue, forKey: hasSeenWelcomeKey)
        }
    }

    private var welcomeResumePage: Int {
        get { isIsolatedAIQAMode ? 0 : UserDefaults.standard.object(forKey: welcomeResumePageKey) as? Int ?? 0 }
        set {
            guard !isIsolatedAIQAMode else { return }
            UserDefaults.standard.set(newValue, forKey: welcomeResumePageKey)
        }
    }

    private func clearWelcomeResumePage() {
        guard !isIsolatedAIQAMode else { return }
        UserDefaults.standard.removeObject(forKey: welcomeResumePageKey)
    }

    deinit {
        NotificationCenter.default.removeObserver(self, name: .menuBarIconChanged, object: nil)
        NotificationCenter.default.removeObserver(self, name: .menuBarVisibilityChanged, object: nil)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    /// macOS refuses Quit while a sheet is open, so Cmd-Q, logout and update restarts were blocked.
    private func allowQuitWhileSheetIsOpen() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowDidUpdate(_:)),
            name: NSWindow.didUpdateNotification,
            object: nil
        )
    }

    /// Clearing this once as the sheet opens is not enough: macOS switches it back on
    /// about two seconds later for a confirmation question.
    @objc private func windowDidUpdate(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window.isSheet, window.preventsApplicationTerminationWhenModal else { return }
        window.preventsApplicationTerminationWhenModal = false
    }

    func applicationDidFinishLaunching(_: Notification) {
        guard !ClipPreferences.isTestHost else { return }
        guard !terminateDuplicateIfNeeded() else { return }
        let isolatedAIQA = isIsolatedAIQAMode
        appLogger.info("SaneClip starting...")
        if isolatedAIQA {
            appLogger.info("SaneClip isolated AI QA mode enabled (in-memory synthetic fixture; persistence, monitoring, widgets, and sync disabled)")
        }
        NSApp.appearance = NSAppearance(named: .darkAqua)
        allowQuitWhileSheetIsOpen()

        #if !DEBUG && !APP_STORE && !SETAPP
            SaneAppMover.showInstallGuidanceIfNeeded(isolated: isolatedAIQA)
        #endif

        #if !APP_STORE && !SETAPP
            SaneClipDirectSupport.install()

            if !isolatedAIQA {
                if let testFeedOverride = UpdateService.testFeedOverride() {
                    UserDefaults.standard.set(testFeedOverride, forKey: "SUFeedURL")
                    appLogger.info("Using test Sparkle feed override: \(testFeedOverride, privacy: .public)")
                }

                // Initialize update service (Sparkle)
                if UpdateService.shouldInitialize() {
                    updateService = UpdateService.shared
                } else {
                    appLogger.info("Skipping Sparkle updater during XCTest host run")
                }

                if UpdateService.shouldAutoCheckOnLaunch() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                        self?.updateService?.checkForUpdates()
                    }
                }
            }
        #endif

        licenseService.checkCachedLicense()

        // Check grandfathering status for users who purchased before the free-download model
        #if APP_STORE
            if !isolatedAIQA {
                Task {
                    await EntitlementService.verifyGrandfatheringStatus()
                    // If user is grandfathered, they get Pro automatically
                    if EntitlementService.isGrandfatheredPro {
                        appLogger.info("User is grandfathered into Pro from original purchase")
                    }
                }
            }
        #endif

        if presentExpiredTrialGateIfNeeded() {
            return
        }

        setupApp()
        // Re-enforce Dock policy with retries after Launch Services registration.
        // Raw setActivationPolicy at launch can lose a race and leave a ghost tile
        // when tests or Sparkle briefly force .regular on this accessory app.
        SaneActivationPolicy.applyInitialPolicy(showDockIcon: SettingsModel.shared.showInDock)
        initializeSyncOnLaunch()
        if isolatedAIQA, ProcessInfo.processInfo.arguments.contains("--show-sample-tour") {
            ClipSampleTour.show()
        }
        if isolatedAIQA, ProcessInfo.processInfo.arguments.contains("--show-welcome") {
            showWelcomeWindow()
        }
        if isolatedAIQA, ProcessInfo.processInfo.arguments.contains("--show-settings") {
            SettingsWindowController.open(tab: .clipboard)
        }
        if !isolatedAIQA {
            SetappIntegration.logPurchaseType()
            if hasSeenWelcome {
                clearWelcomeResumePage()
                SetappIntegration.showReleaseNotesIfNeeded()
            }

            SaneLoginItemPolicy.scheduleDefaultLaunchAtLoginPrompt(appName: "SaneClip")

            // Show welcome screen on first install (menu bar apps need standalone window)
            if !hasSeenWelcome {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                    guard let self else { return }
                    if welcomeResumePage == 0 {
                        ClipSampleTour.show(firstRun: true) { [weak self] in
                            guard let self else { return }
                            // The tour covers the welcome and feature pages. Keep the
                            // existing permission, trial and purchase flow intact.
                            welcomeResumePage = permissionsWelcomePage
                            showWelcomeWindow()
                        }
                    } else {
                        showWelcomeWindow()
                    }
                }
            }
        }
    }

    func applicationWillTerminate(_: Notification) {
        if isIsolatedAIQAMode {
            clipboardManager?.prepareForIsolatedAIQATermination()
        }
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        if presentExpiredTrialGateIfNeeded() {
            return false
        }

        withHistoryAuth { [weak self] in self?.showHistoryPopover() }
        return false
    }

    nonisolated static func shouldInitializeSyncOnLaunch(
        hasClipboardManager: Bool,
        syncFeatureCompiled: Bool,
        isolatedAIQAMode: Bool = false
    ) -> Bool {
        hasClipboardManager && syncFeatureCompiled && !isolatedAIQAMode
    }

    private func initializeSyncOnLaunch() {
        #if ENABLE_SYNC
            guard Self.shouldInitializeSyncOnLaunch(
                hasClipboardManager: ClipboardManager.shared != nil,
                syncFeatureCompiled: true,
                isolatedAIQAMode: isIsolatedAIQAMode
            ) else { return }
            _ = SyncCoordinator.shared
        #endif
    }

    private func showWelcomeWindow() {
        #if SETAPP
            let onboardingChannel = SaneClipOnboardingCopy.Channel.setapp
        #elseif APP_STORE
            let onboardingChannel = SaneClipOnboardingCopy.Channel.appStore
        #else
            let onboardingChannel = SaneClipOnboardingCopy.Channel.direct
        #endif
        let onboardingBasicFeatures = SaneClipOnboardingCopy.basicFeatures(for: onboardingChannel)
        let onboardingProFeatures = SaneClipOnboardingCopy.proFeatures(for: onboardingChannel)

        WelcomeWindow.show(
            appName: "SaneClip",
            appIcon: "list.clipboard.fill",
            freeFeatures: onboardingBasicFeatures,
            proFeatures: onboardingProFeatures,
            permissionConfig: welcomePermissionConfig(),
            licenseService: licenseService,
            initialPage: welcomeResumePage,
            onPageChange: { [weak self] page in
                self?.welcomeResumePage = page
            },
            onDismiss: { [weak self] in
                self?.clearWelcomeResumePage()
                self?.hasSeenWelcome = true
                SetappIntegration.showReleaseNotesIfNeeded(delay: 0.2)
            }
        )
    }

    @discardableResult
    func presentExpiredTrialGateIfNeeded() -> Bool {
        guard licenseService.hasExpiredProTrial else { return false }
        showExpiredTrialGate()
        return true
    }

    private func showExpiredTrialGate() {
        if let window = licenseGateWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let rootView = LicenseGateView(
            licenseService: licenseService,
            appIcon: "list.clipboard.fill",
            sinceTrialUpdates: [
                "Nine-tab Settings",
                "On-device Rewrite and Summarize",
                "Compact snippet library"
            ]
        )
            .preferredColorScheme(.dark)
            .onChange(of: licenseService.isLicensed) { _, licensed in
                guard licensed else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                    self?.licenseGateWindow?.close()
                    self?.licenseGateWindow = nil
                    if self?.clipboardManager == nil {
                        self?.setupApp()
                        self?.initializeSyncOnLaunch()
                    }
                }
            }

        let window = NSWindow(contentViewController: NSHostingController(rootView: rootView))
        window.title = "SaneClip Trial Ended"
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 560, height: 680))
        window.center()
        window.makeKeyAndOrderFront(nil)
        licenseGateWindow = window
        NSApp.activate(ignoringOtherApps: true)
    }

    var captureTextMenuItemTitle: String {
        licenseService.isPro ? CaptureWorkflow.text.menuTitle : "Capture Text from Screen Pro 🔒"
    }

    private func requestAccessibilityAccess() {
        #if APP_STORE
            return
        #else
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            if AXIsProcessTrustedWithOptions(options) || AXIsProcessTrusted() {
                return
            }

            SaneSystemSettingsDestination.accessibility.open()
        #endif
    }

    private func requestScreenRecordingAccess() {
        welcomeResumePage = permissionsWelcomePage

        if ScreenCapturePermissionService.isGranted() {
            return
        }

        if !ScreenCapturePermissionService.requestAccess() {
            ScreenCapturePermissionService.openSettings()
        }
    }

    private func welcomePermissionConfig() -> WelcomeGatePermissionConfig {
        #if APP_STORE
            return WelcomeGatePermissionConfig(
                title: "Grant Access",
                sections: [
                    .init(
                        title: "Screen Recording",
                        bullets: [
                            ("text.viewfinder", "Capture Screenshot and Capture Text from Screen need Screen Recording."),
                            ("lock.shield.fill", "macOS should prompt right away or open the correct Settings pane."),
                            ("arrow.clockwise", "After granting it, quit and reopen SaneClip once before testing capture.")
                        ],
                        grantedMessage: "Screen Recording is enabled. If capture still fails, quit and reopen SaneClip once.",
                        actionLabel: "Request Screen Recording",
                        actionHint: "If macOS does not finish the request inline, SaneClip will open the right Settings pane.",
                        initiallyGranted: ScreenCapturePermissionService.isGranted(),
                        refreshGranted: { ScreenCapturePermissionService.isGranted() },
                        action: {
                            self.requestScreenRecordingAccess()
                        }
                    )
                ]
            )
        #else
            return WelcomeGatePermissionConfig(
                title: "Grant Access",
                sections: [
                    .init(
                        title: "Accessibility",
                        bullets: [
                            ("cursorarrow.click.2", "Accessibility enables one-click paste and keyboard workflows."),
                            ("checkmark.circle", "Click once and macOS should request SaneClip directly."),
                            ("hand.tap.fill", "You only need this if you want SaneClip to paste for you.")
                        ],
                        grantedMessage: "Accessibility is enabled. One-click paste is ready.",
                        actionLabel: "Request Accessibility Access",
                        actionHint: "If macOS does not finish the request inline, SaneClip will open the right Settings pane.",
                        initiallyGranted: AXIsProcessTrusted(),
                        refreshGranted: { AXIsProcessTrusted() },
                        action: {
                            self.requestAccessibilityAccess()
                        }
                    ),
                    .init(
                        title: "Screen Recording",
                        bullets: [
                            ("text.viewfinder", "Capture Screenshot and Capture Text from Screen need Screen Recording."),
                            ("lock.shield.fill", "macOS should prompt right away or open the correct Settings pane."),
                            ("arrow.clockwise", "After granting it, quit and reopen SaneClip once before testing capture.")
                        ],
                        grantedMessage: "Screen Recording is enabled. If capture still fails, quit and reopen SaneClip once.",
                        actionLabel: "Request Screen Recording",
                        actionHint: "If macOS does not finish the request inline, SaneClip will open the right Settings pane.",
                        initiallyGranted: ScreenCapturePermissionService.isGranted(),
                        refreshGranted: { ScreenCapturePermissionService.isGranted() },
                        action: {
                            self.requestScreenRecordingAccess()
                        }
                    )
                ]
            )
        #endif
    }

    private func setupApp() {
        // Make license service available to settings
        let appLicenseService = licenseService
        SettingsWindowController.licenseService = appLicenseService
        let appLicenseIsPro = appLicenseService.isPro
        appLogger.info("Settings license service seeded with isPro=\(appLicenseIsPro)")

        // Apply dock visibility setting (must happen early)
        _ = SettingsModel.shared

        // Initialize clipboard manager and wire license service for Pro gating
        let isolatedAIQA = isIsolatedAIQAMode
        clipboardManager = isolatedAIQA
            ? ClipboardManager(isolatedAIQAMode: true)
            : Self.isRunningUnderTestHost()
            // The test host must never read, trim or save the clips of the person at this Mac.
            ? ClipboardManager(startMonitoring: false, loadPersistedState: false, persistenceEnabled: false)
            : ClipboardManager()
        clipboardManager.licenseService = appLicenseService
        ClipboardManager.shared = clipboardManager

        // Create status bar item
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        if let button = statusItem.button {
            // Use SF Symbol from settings
            let iconName = SettingsModel.shared.menuBarIcon
            button.image = menuBarTemplateImage(named: iconName)
            button.action = #selector(togglePopover)
            button.target = self
            // Right-click menu
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem.isVisible = SettingsModel.shared.showMenuBarIcon

        // Listen for icon changes
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleMenuBarIconChanged(_:)),
            name: .menuBarIconChanged,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleMenuBarVisibilityChanged(_:)),
            name: .menuBarVisibilityChanged,
            object: nil
        )

        // Dismiss popover when paste is about to simulate Cmd+V
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDismissForPaste(_:)),
            name: .dismissForPaste,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleReopenHistoryAfterPaste),
            name: .reopenHistoryAfterPaste,
            object: nil
        )
        // URL-scheme entry (saneclip://history) posts .showHistory; without
        // this observer that path silently did nothing.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleShowHistoryNotification),
            name: .showHistory,
            object: nil
        )
        observeDataSafetyRequests()
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleWorkspaceDidActivateApplication(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )

        // Register as macOS Services provider (right-click → Services → "Save to SaneClip")
        #if !APP_STORE
            if !isolatedAIQA {
                NSApp.servicesProvider = self
                NSApp.registerServicesMenuSendTypes([.string], returnTypes: [])
            }
        #endif

        // Create popover — pass licenseService so history view can check Pro status
        popover = NSPopover()
        resetHistoryPopoverSize()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: historyRootView())

        installMainMenu()

        // Set up keyboard shortcuts
        setupKeyboardShortcuts()
        ScreenshotFolderImporter.shared.startIfNeeded()

        appLogger.info("SaneClip ready")
    }

    private func setupKeyboardShortcuts() {
        // Set defaults if not configured
        setDefaultShortcutsIfNeeded()

        // Register handlers
        KeyboardShortcuts.onKeyUp(for: .showClipboardHistory) { [weak self] in
            Task { @MainActor in
                self?.toggleHistoryWindow()
            }
        }

        KeyboardShortcuts.onKeyUp(for: .pasteAsPlainText) { [weak self] in
            Task { @MainActor in
                self?.withHistoryAuth { [weak self] in self?.clipboardManager.pasteAsPlainText() }
            }
        }

        KeyboardShortcuts.onKeyUp(for: .pasteFromStack) { [weak self] in
            Task { @MainActor in
                self?.withHistoryAuth { [weak self] in self?.clipboardManager.pasteFromStack() }
            }
        }

        KeyboardShortcuts.onKeyUp(for: .pasteSmartMode) { [weak self] in
            Task { @MainActor in
                self?.withHistoryAuth { [weak self] in
                    guard let item = self?.clipboardManager.history.first else { return }
                    self?.clipboardManager.pasteSmartMode(item: item)
                }
            }
        }

        KeyboardShortcuts.onKeyUp(for: .ignoreNextCopy) { [weak self] in
            Task { @MainActor in
                self?.clipboardManager.ignoreNextCopy()
            }
        }

        KeyboardShortcuts.onKeyUp(for: .captureScreenshot) { [weak self] in
            Task { @MainActor in
                await self?.runCaptureWorkflow(.screenshot)
            }
        }

        KeyboardShortcuts.onKeyUp(for: .captureText) { [weak self] in
            Task { @MainActor in
                await self?.runCaptureWorkflow(.text)
            }
        }

        // Quick paste shortcuts 1-9
        let shortcuts: [KeyboardShortcuts.Name] = [
            .pasteItem1, .pasteItem2, .pasteItem3, .pasteItem4, .pasteItem5,
            .pasteItem6, .pasteItem7, .pasteItem8, .pasteItem9
        ]
        for (index, shortcut) in shortcuts.enumerated() {
            KeyboardShortcuts.onKeyUp(for: shortcut) { [weak self] in
                Task { @MainActor in
                    guard let owner = self, owner.clipboardManager.history.indices.contains(index) else { return }
                    let id = owner.clipboardManager.history[index].id
                    owner.withHistoryAuth { [weak self] in
                        guard let owner = self, let item = owner.clipboardManager.history.first(where: { $0.id == id }) else { return }
                        owner.clipboardManager.paste(item: item)
                    }
                }
            }
        }
    }

    private func setDefaultShortcutsIfNeeded() {
        guard !isIsolatedAIQAMode else { return }
        clearLegacyProShortcutDefaultsForBasicUsers()
        migrateHistoryShortcutFromCommandShiftVIfNeeded()

        // Show clipboard history: Cmd+Shift+Control+Y. V-based shortcuts collide with common paste commands.
        // H-based variants are avoided because macOS treats Command-H as a system hide action.
        if KeyboardShortcuts.getShortcut(for: .showClipboardHistory) == nil {
            KeyboardShortcuts.setShortcut(.init(.y, modifiers: [.command, .shift, .control]), for: .showClipboardHistory)
            appLogger.info("Set default shortcut: Cmd+Shift+Control+Y for clipboard history")
        }

        // Pro-only defaults should not be assigned for Basic users.
        if licenseService.isPro {
            // Paste as plain text: Cmd+Shift+Option+V
            if KeyboardShortcuts.getShortcut(for: .pasteAsPlainText) == nil {
                KeyboardShortcuts.setShortcut(.init(.v, modifiers: [.command, .shift, .option]), for: .pasteAsPlainText)
                appLogger.info("Set default shortcut: Cmd+Shift+Option+V for paste as plain text")
            }

            // Paste from stack: Cmd+Ctrl+V
            if KeyboardShortcuts.getShortcut(for: .pasteFromStack) == nil {
                KeyboardShortcuts.setShortcut(.init(.v, modifiers: [.command, .control]), for: .pasteFromStack)
                appLogger.info("Set default shortcut: Cmd+Ctrl+V for paste from stack")
            }

            // Smart paste: Cmd+Shift+Ctrl+V
            if KeyboardShortcuts.getShortcut(for: .pasteSmartMode) == nil {
                KeyboardShortcuts.setShortcut(.init(.v, modifiers: [.command, .shift, .control]), for: .pasteSmartMode)
                appLogger.info("Set default shortcut: Cmd+Shift+Ctrl+V for smart paste")
            }
        }

        if KeyboardShortcuts.getShortcut(for: .ignoreNextCopy) == nil {
            KeyboardShortcuts.setShortcut(.init(.i, modifiers: [.command, .shift, .control]), for: .ignoreNextCopy)
            appLogger.info("Set default shortcut: Cmd+Shift+Ctrl+I for ignore next copy")
        }

        if KeyboardShortcuts.getShortcut(for: .captureScreenshot) == nil {
            KeyboardShortcuts.setShortcut(.init(.s, modifiers: [.command, .shift, .control]), for: .captureScreenshot)
            appLogger.info("Set default shortcut: Cmd+Shift+Ctrl+S for capture screenshot")
        }

        if licenseService.isPro, KeyboardShortcuts.getShortcut(for: .captureText) == nil {
            KeyboardShortcuts.setShortcut(.init(.t, modifiers: [.command, .shift, .control]), for: .captureText)
            appLogger.info("Set default shortcut: Cmd+Shift+Ctrl+T for capture text")
        }

        // Quick paste shortcuts: Cmd+Ctrl+1 through 9
        let keys: [KeyboardShortcuts.Key] = [.one, .two, .three, .four, .five, .six, .seven, .eight, .nine]
        let shortcuts: [KeyboardShortcuts.Name] = [
            .pasteItem1, .pasteItem2, .pasteItem3, .pasteItem4, .pasteItem5,
            .pasteItem6, .pasteItem7, .pasteItem8, .pasteItem9
        ]
        for (key, shortcut) in zip(keys, shortcuts) where KeyboardShortcuts.getShortcut(for: shortcut) == nil {
            KeyboardShortcuts.setShortcut(.init(key, modifiers: [.command, .control]), for: shortcut)
        }
    }

    private func migrateHistoryShortcutFromCommandShiftVIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: historyShortcutReliableDefaultMigrationKey) else { return }
        defer { UserDefaults.standard.set(true, forKey: historyShortcutReliableDefaultMigrationKey) }

        let unreliableDefaults = [
            KeyboardShortcuts.Shortcut(.v, modifiers: [.command, .shift]),
            KeyboardShortcuts.Shortcut(.v, modifiers: [.command, .option])
        ]
        guard let current = KeyboardShortcuts.getShortcut(for: .showClipboardHistory),
              unreliableDefaults.contains(current) else { return }

        KeyboardShortcuts.setShortcut(.init(.y, modifiers: [.command, .shift, .control]), for: .showClipboardHistory)
        appLogger.info("Migrated clipboard history shortcut to Cmd+Shift+Control+Y")
    }

    /// Migration cleanup: old builds auto-assigned Pro shortcuts even for Basic users.
    /// Remove only those legacy defaults (preserves intentional custom mappings).
    private func clearLegacyProShortcutDefaultsForBasicUsers() {
        guard !licenseService.isPro else { return }

        let legacyDefaults: [(name: KeyboardShortcuts.Name, shortcut: KeyboardShortcuts.Shortcut)] = [
            (.pasteAsPlainText, .init(.v, modifiers: [.command, .shift, .option])),
            (.pasteFromStack, .init(.v, modifiers: [.command, .control])),
            (.pasteSmartMode, .init(.v, modifiers: [.command, .shift, .control])),
            (.captureText, .init(.t, modifiers: [.command, .shift, .control]))
        ]

        for legacy in legacyDefaults
            where KeyboardShortcuts.getShortcut(for: legacy.name) == legacy.shortcut {
            KeyboardShortcuts.reset(legacy.name)
            appLogger.info("Cleared legacy Pro shortcut for Basic user")
        }
    }

    @objc func clearHistoryFromMenu() {
        confirmAndClearHistory()
    }

    @objc func openSettings() {
        SettingsWindowController.open()
    }

    @objc func showReleaseNotes() {
        SetappIntegration.showReleaseNotes()
    }

    @objc func openGeneralSettings() {
        SettingsWindowController.open(tab: .general)
    }

    @objc func openShortcutsSettings() {
        SettingsWindowController.open(tab: .shortcuts)
    }

    @objc func openSnippetsSettings() {
        SettingsWindowController.open(tab: .snippets)
    }

    #if ENABLE_SYNC
        @objc func openSyncSettings() {
            SettingsWindowController.open(tab: .sync)
        }
    #endif

    @objc func openStorageSettings() {
        SettingsWindowController.open(tab: .history)
    }

    @objc func openLicenseSettings() {
        SettingsWindowController.open(tab: .license)
    }

    @objc func openAboutSettings() {
        SettingsWindowController.open(tab: .about)
    }

    @objc func requestExcludedAppPicker() {
        appLogger.info("Settings command requested excluded app picker")
        SettingsWindowController.schedulePendingAction(.excludedAppPicker)
        SettingsWindowController.open(tab: .privacy)
        NotificationCenter.default.post(name: .settingsAddExcludedAppRequested, object: nil)
    }

    /// URL-scheme history entry: same auth-gated popover path
    /// as the menu-bar click. The posting thread is not guaranteed to be
    /// main, so hop explicitly before touching UI.
    @objc private func handleShowHistoryNotification() {
        DispatchQueue.main.async { [weak self] in self?.showPopover() }
    }

    @objc func focusHistorySearch() {
        if isHistoryPopoverVisible {
            requestHistorySearchFocus()
            return
        }
        withHistoryAuth { [weak self] in
            guard let self else { return }
            self.showHistoryPopover()
            self.requestHistorySearchFocus()
        }
    }

    private func requestHistorySearchFocus() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            NotificationCenter.default.post(name: .historySearchShortcutRequested, object: nil)
        }
    }

    // MARK: - Biometric Authentication

    nonisolated static func historyAuthenticationPolicy(
        biometricsAvailable: Bool,
        deviceOwnerAuthenticationAvailable: Bool
    ) -> LAPolicy? {
        if biometricsAvailable {
            return .deviceOwnerAuthenticationWithBiometrics
        }
        if deviceOwnerAuthenticationAvailable {
            return .deviceOwnerAuthentication
        }
        return nil
    }

    func authenticateWithBiometrics(completion: @escaping @Sendable (Bool) -> Void) {
        let context = LAContext()
        var biometricsError: NSError?
        let biometricsAvailable = context.canEvaluatePolicy(
            .deviceOwnerAuthenticationWithBiometrics,
            error: &biometricsError
        )
        var deviceOwnerAuthenticationError: NSError?
        let deviceOwnerAuthenticationAvailable = context.canEvaluatePolicy(
            .deviceOwnerAuthentication,
            error: &deviceOwnerAuthenticationError
        )

        guard let policy = Self.historyAuthenticationPolicy(
            biometricsAvailable: biometricsAvailable,
            deviceOwnerAuthenticationAvailable: deviceOwnerAuthenticationAvailable
        ) else {
            // A configured history lock must never silently become unlocked.
            completion(false)
            return
        }

        context.evaluatePolicy(
            policy,
            localizedReason: "Authenticate to view clipboard history"
        ) { success, _ in
            DispatchQueue.main.async {
                completion(success)
            }
        }
    }

    @MainActor
    @objc private func togglePopover() {
        if presentExpiredTrialGateIfNeeded() {
            return
        }

        guard statusItem.button != nil else { return }
        SetappIntegration.reportMenuBarInteraction()

        // Check if right-click
        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            showContextMenu()
            return
        }

        if isHistoryPopoverVisible {
            popover.performClose(nil)
        } else if SettingsModel.shared.useFloatingHistoryWindow,
                  licenseService.isPro,
                  let historyWindow, historyWindow.isVisible {
            removeHistoryWindowOutsideClickMonitor()
            historyWindow.close() // second menu-bar click closes the floating window
        } else {
            // Check if Touch ID is required
            if requiresHistoryAuth {
                // Check if within grace period
                if let lastAuth = lastAuthenticationTime,
                   Date().timeIntervalSince(lastAuth) < authGracePeriod {
                    // Within grace period, no auth needed
                    showHistoryPopover()
                } else {
                    authenticateWithBiometrics { [weak self] success in
                        guard success else { return }
                        Task { @MainActor in
                            self?.lastAuthenticationTime = Date()
                            // Small delay to let Touch ID dialog fully dismiss
                            try? await Task.sleep(nanoseconds: 150_000_000)
                            self?.showHistoryPopover()
                        }
                    }
                }
            } else {
                showHistoryPopover()
            }
        }
    }

    @objc func showSnippetsUpsell() {
        ProUpsellWindow.show(feature: ProFeature.snippets, licenseService: licenseService)
    }

    @objc func openSnippetsSettingsFromMenu() {
        SettingsWindowController.open(tab: .snippets)
    }

    @objc func showPopover() {
        if presentExpiredTrialGateIfNeeded() {
            return
        }

        // Check if Touch ID is required
        if requiresHistoryAuth {
            // Check if within grace period
            if let lastAuth = lastAuthenticationTime,
               Date().timeIntervalSince(lastAuth) < authGracePeriod {
                // Within grace period, no auth needed
                showHistoryPopover()
            } else {
                authenticateWithBiometrics { [weak self] success in
                    guard success else { return }
                    Task { @MainActor in
                        self?.lastAuthenticationTime = Date()
                        // Small delay to let Touch ID dialog fully dismiss
                        try? await Task.sleep(nanoseconds: 150_000_000)
                        self?.showHistoryPopover()
                    }
                }
            }
        } else {
            showHistoryPopover()
        }
    }

    @objc func pasteFromMenu(_ sender: NSMenuItem) {
        if presentExpiredTrialGateIfNeeded() {
            return
        }

        guard let rawID = sender.representedObject as? String, let id = UUID(uuidString: rawID) else { return }
        withHistoryAuth { [weak self] in
            guard let self, let item = clipboardManager.history.first(where: { $0.id == id }) else { return }
            clipboardManager.paste(item: item)
        }
    }

    @objc func pasteSnippetFromMenu(_ sender: NSMenuItem) {
        if presentExpiredTrialGateIfNeeded() {
            return
        }

        guard let idString = sender.representedObject as? String,
              let id = UUID(uuidString: idString),
              let snippet = SnippetManager.shared.snippets.first(where: { $0.id == id })
        else { return }

        if requiresHistoryAuth {
            if let lastAuth = lastAuthenticationTime,
               Date().timeIntervalSince(lastAuth) < authGracePeriod {
                clipboardManager.pasteSnippet(snippet)
            } else {
                authenticateWithBiometrics { [weak self] success in
                    guard success else { return }
                    Task { @MainActor in
                        self?.lastAuthenticationTime = Date()
                        self?.clipboardManager.pasteSnippet(snippet)
                    }
                }
            }
        } else {
            clipboardManager.pasteSnippet(snippet)
        }
    }

    @objc private func handleMenuBarIconChanged(_ notification: Notification) {
        guard let iconName = notification.object as? String,
              let button = statusItem.button else { return }
        button.image = menuBarTemplateImage(named: iconName)
    }

    @objc private func handleMenuBarVisibilityChanged(_ notification: Notification) {
        guard let isVisible = notification.object as? Bool else { return }
        statusItem.isVisible = isVisible
        if !isVisible, popover.isShown {
            popover.performClose(nil)
        }
    }

    // MARK: - URL Scheme Handling

    func application(_: NSApplication, open urls: [URL]) {
        guard !isIsolatedAIQAMode else { return }
        for url in urls {
            URLSchemeHandler.shared.handle(url)
        }
    }

    // MARK: - Dock Menu

    func applicationDockMenu(_: NSApplication) -> NSMenu? {
        buildContextMenu()
    }
}
