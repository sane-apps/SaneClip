import AppKit
import SaneUI

extension SaneClipAppDelegate {
    func installMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)

        let appMenu = NSMenu(title: "SaneClip")
        #if APP_STORE
            addAppStoreCoreUtilityItems(to: appMenu, settingsKeyEquivalent: ",")
        #else
            appMenu.addItem(SaneStandardMenu.aboutAndBugReportItem(target: self, action: #selector(openAboutSettings)))
            appMenu.addItem(SaneStandardMenu.settingsItem(target: self, action: #selector(openSettings)))
            appMenu.addItem(SaneStandardMenu.licenseItem(target: self, action: #selector(openLicenseSettings)))

            #if !SETAPP
                appMenu.addItem(SaneStandardMenu.checkForUpdatesItem(target: self, action: #selector(checkForUpdates)))
            #endif

            #if SETAPP
                appMenu.addItem(SaneStandardMenu.whatsNewItem(target: self, action: #selector(showReleaseNotes)))
            #endif
        #endif

        appMenu.addItem(sampleTourItem())
        appMenu.addItem(NSMenuItem.separator())

        #if APP_STORE
            appMenu.addItem(rateAppItem())
            appMenu.addItem(NSMenuItem.separator())
            addAppStoreQuitItem(to: appMenu)
        #else
            appMenu.addItem(SaneStandardMenu.quitItem(appName: "SaneClip", target: NSApplication.shared, action: #selector(NSApplication.terminate(_:))))
        #endif
        appMenuItem.submenu = appMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)

        let editMenu = NSMenu(title: String(localized: "Edit"))
        let captureScreenshotItem = NSMenuItem(
            title: CaptureWorkflow.screenshot.menuTitle,
            action: #selector(captureScreenshotFromMenu),
            keyEquivalent: ""
        )
        captureScreenshotItem.target = self
        editMenu.addItem(captureScreenshotItem)

        let captureTextItem = NSMenuItem(
            title: captureTextMenuItemTitle,
            action: #selector(captureTextFromMenu),
            keyEquivalent: ""
        )
        captureTextItem.target = self
        editMenu.addItem(captureTextItem)

        editMenu.addItem(NSMenuItem.separator())

        let searchHistoryItem = NSMenuItem(title: String(localized: "Search History"), action: #selector(focusHistorySearch), keyEquivalent: "f")
        searchHistoryItem.keyEquivalentModifierMask = [.command]
        searchHistoryItem.target = self
        editMenu.addItem(searchHistoryItem)

        let addExcludedAppItem = NSMenuItem(title: String(localized: "Add Excluded App..."), action: #selector(requestExcludedAppPicker), keyEquivalent: "n")
        addExcludedAppItem.keyEquivalentModifierMask = [.command]
        addExcludedAppItem.target = self
        editMenu.addItem(addExcludedAppItem)

        editMenu.addItem(NSMenuItem.separator())

        // Build-by-copying entry point that works even when the stack panel is
        // closed and empty. Checkmark reflects the current mode via
        // validateMenuItem(_:).
        let recordStackItem = NSMenuItem(
            title: String(localized: "Record Copies to Paste Stack"),
            action: #selector(toggleStackRecordingFromMenu),
            keyEquivalent: "r"
        )
        recordStackItem.keyEquivalentModifierMask = [.command, .shift]
        recordStackItem.target = self
        editMenu.addItem(recordStackItem)
        editMenuItem.submenu = editMenu

        let settingsMenuItem = NSMenuItem()
        mainMenu.addItem(settingsMenuItem)

        let settingsMenu = NSMenu(title: String(localized: "Settings"))
        for item in settingsMenuItems() {
            settingsMenu.addItem(item)
        }
        settingsMenuItem.submenu = settingsMenu

        NSApp.mainMenu = mainMenu
    }

    private func sampleTourItem() -> NSMenuItem {
        let item = NSMenuItem(title: String(localized: "Try Sample Clips…"), action: #selector(replaySampleTour), keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func replaySampleTour() {
        ClipSampleTour.show()
    }

    #if APP_STORE
        private func rateAppItem() -> NSMenuItem {
            let item = NSMenuItem(title: String(localized: "Rate SaneClip…"), action: #selector(openAppStoreReview), keyEquivalent: "")
            item.target = self
            return item
        }

        @objc private func openAppStoreReview() {
            AppReviewService.openAppStoreReviewPage()
        }
    #endif

    func showContextMenu() {
        guard let button = statusItem.button else { return }
        let menu = buildContextMenu()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY), in: button)
    }

    private func settingsMenuItems() -> [NSMenuItem] {
        SettingsView.SettingsTab.allCases.enumerated().map { index, tab in
            let item = NSMenuItem(title: tab.title, action: #selector(openSettingsTabFromMenu(_:)), keyEquivalent: String(index + 1))
            item.keyEquivalentModifierMask = [.command]
            item.representedObject = tab.rawValue
            item.target = self
            return item
        }
    }

    @objc private func openSettingsTabFromMenu(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String,
              let tab = SettingsView.SettingsTab(rawValue: value) else { return }
        SettingsWindowController.open(tab: tab)
    }

    func buildContextMenu() -> NSMenu {
        let menu = NSMenu()

        let captureScreenshotItem = NSMenuItem(
            title: CaptureWorkflow.screenshot.menuTitle,
            action: #selector(captureScreenshotFromMenu),
            keyEquivalent: ""
        )
        captureScreenshotItem.target = self
        menu.addItem(captureScreenshotItem)

        let captureTextItem = NSMenuItem(
            title: captureTextMenuItemTitle,
            action: #selector(captureTextFromMenu),
            keyEquivalent: ""
        )
        captureTextItem.target = self
        menu.addItem(captureTextItem)

        menu.addItem(NSMenuItem.separator())

        let showItem = NSMenuItem(title: String(localized: "Show History"), action: #selector(showPopover), keyEquivalent: "")
        showItem.target = self
        menu.addItem(showItem)
        menu.addItem(sampleTourItem())
        menu.addItem(NSMenuItem.separator())

        addRecentItemsToMenu(menu)
        if !isIsolatedAIQAMode { menu.addItem(buildSnippetsSubmenu()) }
        menu.addItem(NSMenuItem.separator())

        let clearItem = NSMenuItem(title: String(localized: "Clear History"), action: #selector(clearHistoryFromMenu), keyEquivalent: "")
        clearItem.target = self
        menu.addItem(clearItem)

        menu.addItem(NSMenuItem.separator())

        #if APP_STORE
            addAppStoreCoreUtilityItems(to: menu, settingsKeyEquivalent: "")
            menu.addItem(rateAppItem())
            menu.addItem(NSMenuItem.separator())
            addAppStoreQuitItem(to: menu)
        #else
            SaneStandardMenu.addCoreUtilityItems(
                to: menu,
                appName: "SaneClip",
                target: self,
                settingsAction: #selector(openSettings),
                licenseAction: #selector(openLicenseSettings),
                checkForUpdatesAction: directUpdateAction,
                aboutAndBugReportAction: #selector(openAboutSettings),
                whatsNewAction: setappWhatsNewAction,
                quitTarget: NSApplication.shared,
                quitAction: #selector(NSApplication.terminate(_:)),
                settingsKeyEquivalent: ""
            )
        #endif

        return menu
    }

    #if APP_STORE
        private func addAppStoreCoreUtilityItems(to menu: NSMenu, settingsKeyEquivalent: String) {
            let aboutItem = NSMenuItem(title: String(localized: "About / Report a Bug..."), action: #selector(openAboutSettings), keyEquivalent: "")
            aboutItem.target = self
            menu.addItem(aboutItem)

            let settingsItem = NSMenuItem(title: String(localized: "Settings..."), action: #selector(openSettings), keyEquivalent: settingsKeyEquivalent)
            settingsItem.target = self
            settingsItem.keyEquivalentModifierMask = settingsKeyEquivalent.isEmpty ? [] : [.command]
            menu.addItem(settingsItem)

            let licenseItem = NSMenuItem(title: String(localized: "License..."), action: #selector(openLicenseSettings), keyEquivalent: "")
            licenseItem.target = self
            menu.addItem(licenseItem)
        }

        private func addAppStoreQuitItem(to menu: NSMenu) {
            let quitItem = NSMenuItem(
                title: String(localized: "Quit SaneClip"),
                action: #selector(NSApplication.terminate(_:)),
                keyEquivalent: "q"
            )
            quitItem.target = NSApplication.shared
            menu.addItem(quitItem)
        }
    #endif

    static func menuPreviews(_ items: [ClipboardItem], protected: Bool) -> [ClipboardItem] {
        protected ? [] : Array(items.prefix(5))
    }

    private func addRecentItemsToMenu(_ menu: NSMenu) {
        let recentItems = Self.menuPreviews(clipboardManager.history, protected: requiresHistoryAuth)
        guard !recentItems.isEmpty else { return }
        for item in recentItems {
            let menuItem = NSMenuItem(
                title: String(item.preview.prefix(40)) + (item.preview.count > 40 ? "..." : ""),
                action: #selector(pasteFromMenu(_:)),
                keyEquivalent: ""
            )
            menuItem.representedObject = item.id.uuidString
            menuItem.target = self
            menu.addItem(menuItem)
        }
        menu.addItem(NSMenuItem.separator())
    }

    private func buildSnippetsSubmenu() -> NSMenuItem {
        guard licenseService.isPro else {
            let snippetsItem = NSMenuItem(title: String(localized: "Snippets Pro") + " \u{1F512}", action: #selector(showSnippetsUpsell), keyEquivalent: "")
            snippetsItem.target = self
            return snippetsItem
        }

        let snippetsItem = NSMenuItem(title: String(localized: "Snippets"), action: nil, keyEquivalent: "")
        let snippetsMenu = NSMenu()
        let sections = SnippetManager.librarySections(for: SnippetManager.shared.snippets)
        if !sections.isEmpty {
            let helpItem = NSMenuItem(title: String(localized: "Paste into the frontmost email or document"), action: nil, keyEquivalent: "")
            helpItem.isEnabled = false
            snippetsMenu.addItem(helpItem)
            snippetsMenu.addItem(NSMenuItem.separator())

            for section in sections {
                let categoryItem = NSMenuItem(title: section.title, action: nil, keyEquivalent: "")
                let categoryMenu = NSMenu()
                for snippet in section.snippets {
                    let snippetMenuItem = NSMenuItem(
                        title: snippet.name,
                        action: #selector(pasteSnippetFromMenu(_:)),
                        keyEquivalent: ""
                    )
                    snippetMenuItem.representedObject = snippet.id.uuidString
                    snippetMenuItem.target = self
                    categoryMenu.addItem(snippetMenuItem)
                }
                categoryItem.submenu = categoryMenu
                snippetsMenu.addItem(categoryItem)
            }
        } else {
            let emptyItem = NSMenuItem(title: String(localized: "No snippets"), action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            snippetsMenu.addItem(emptyItem)
        }
        snippetsMenu.addItem(NSMenuItem.separator())
        let settingsItem = NSMenuItem(title: String(localized: "Open Snippets Settings..."), action: #selector(openSnippetsSettingsFromMenu), keyEquivalent: "")
        settingsItem.target = self
        snippetsMenu.addItem(settingsItem)
        snippetsItem.submenu = snippetsMenu
        return snippetsItem
    }

    #if !APP_STORE && !SETAPP
        private var directUpdateAction: Selector? {
            #selector(checkForUpdates)
        }

        @objc private func checkForUpdates() {
            updateService.checkForUpdates()
        }
    #else
        private var directUpdateAction: Selector? {
            nil
        }
    #endif

    #if SETAPP
        private var setappWhatsNewAction: Selector? {
            #selector(showReleaseNotes)
        }
    #else
        private var setappWhatsNewAction: Selector? {
            nil
        }
    #endif

    @objc func toggleStackRecordingFromMenu() {
        clipboardManager.setStackRecording(!clipboardManager.isRecordingStack)
    }

    /// Reflects the current recording mode as a checkmark on the menu item.
    @objc func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleStackRecordingFromMenu) {
            menuItem.state = clipboardManager.isRecordingStack ? .on : .off
        }
        return true
    }
}
