import AppKit
import ServiceManagement
import SwiftUI
import UsageCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let defaultPopoverSize = NSSize(width: 368, height: 500)
    private static let widthDefaultsKey = "AgentBaro.popoverWidth"
    private static let heightDefaultsKey = "AgentBaro.popoverHeight"

    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var aboutWindow: NSWindow?
    private let viewModel = UsageViewModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        setupPopover()

        viewModel.onStatusChanged = { [weak self] in
            self?.updateStatusItemAppearance()
        }

        updateStatusItemAppearance()
        viewModel.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        viewModel.shutdown()
        CommandRunner.shared.terminateAllActiveProcesses()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }

        button.target = self
        button.action = #selector(handleStatusItemClick(_:))
        // Trigger on mouseDown so `.transient` popover toggles cleanly without closing-and-reopening.
        button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize(for: .regular), weight: .medium)
        button.toolTip = L10n.statusTooltip(viewModel.language)
    }

    private func setupPopover() {
        popover = NSPopover()
        popover.contentSize = loadSavedPopoverSize()
        popover.behavior = .transient
        popover.animates = true

        let hostingController = NSHostingController(
            rootView: PopoverView(
                viewModel: viewModel,
                onQuit: { NSApp.terminate(nil) },
                currentPopoverSize: { [weak self] in
                    self?.popover.contentSize ?? Self.defaultPopoverSize
                },
                onResizePopover: { [weak self] proposedSize in
                    self?.previewPopoverSize(proposedSize)
                },
                onEndResizePopover: { [weak self] finalSize in
                    self?.commitPopoverSize(finalSize)
                },
                onResetPopoverSize: { [weak self] in
                    self?.commitPopoverSize(Self.defaultPopoverSize)
                },
                onOpenAbout: { [weak self] in
                    self?.popover.performClose(nil)
                    self?.showAboutWindow()
                },
                onToggleLaunchAtLogin: { [weak self] in
                    self?.handleToggleLaunchAtLogin()
                },
                launchAtLoginStatus: {
                    SMAppService.mainApp.status
                }
            )
        )
        // Prevent SwiftUI's preferred size from snapping back over manual drag sizes.
        hostingController.sizingOptions = []
        popover.contentViewController = hostingController
    }

    private func loadSavedPopoverSize() -> NSSize {
        let defaults = UserDefaults.standard
        let savedW = defaults.double(forKey: Self.widthDefaultsKey)
        let savedH = defaults.double(forKey: Self.heightDefaultsKey)
        guard savedW > 0, savedH > 0 else { return Self.defaultPopoverSize }
        return clampedPopoverSize(NSSize(width: savedW, height: savedH))
    }

    private func clampedPopoverSize(_ size: NSSize) -> NSSize {
        let screenHeight = statusItem?.button?.window?.screen?.visibleFrame.height
            ?? NSScreen.main?.visibleFrame.height
            ?? 900
        let maxHeight = max(420, min(960, screenHeight * 0.85))
        let width = min(max(size.width, 330), 680)
        let height = min(max(size.height, 320), maxHeight)
        return NSSize(width: round(width), height: round(height))
    }

    private func previewPopoverSize(_ proposed: NSSize) {
        let clamped = clampedPopoverSize(proposed)
        let wasAnimating = popover.animates
        popover.animates = false
        popover.contentSize = clamped
        popover.animates = wasAnimating
    }

    private func commitPopoverSize(_ proposed: NSSize) {
        let clamped = clampedPopoverSize(proposed)
        popover.contentSize = clamped
        UserDefaults.standard.set(clamped.width, forKey: Self.widthDefaultsKey)
        UserDefaults.standard.set(clamped.height, forKey: Self.heightDefaultsKey)
    }

    private func updateStatusItemAppearance() {
        let lang = viewModel.language
        if let existingAbout = aboutWindow {
            existingAbout.title = L10n.aboutMenu(lang)
        }

        guard let button = statusItem?.button else { return }

        let symbolName = viewModel.isRefreshing
            ? "arrow.triangle.2.circlepath"
            : "gauge.with.dots.needle.67percent"

        if let image = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: L10n.accessibilityStatusLabel(lang)
        ) {
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            let configured = image.withSymbolConfiguration(config) ?? image
            configured.isTemplate = true
            button.image = configured
            button.imagePosition = .imageLeading
        }

        button.title = viewModel.menuBarBadgeText
        button.toolTip = L10n.statusTooltip(lang)
    }

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover(sender)
            return
        }

        let isRightClick = event.type == .rightMouseDown
            || event.type == .rightMouseUp
            || (event.modifierFlags.contains(.control))

        if isRightClick {
            if popover.isShown {
                popover.performClose(nil)
            }
            showContextMenu(from: sender)
        } else {
            togglePopover(sender)
        }
    }

    private func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            // Re-clamp to the screen where the user actually clicked the status item.
            popover.contentSize = clampedPopoverSize(popover.contentSize)
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            NSApp.activate()
        }
    }

    private func showContextMenu(from button: NSStatusBarButton) {
        let lang = viewModel.language
        let menu = NSMenu()
        menu.autoenablesItems = false

        let updateItem = NSMenuItem(
            title: viewModel.isRefreshing ? L10n.updating(lang) : L10n.updateNow(lang),
            action: #selector(handleUpdateNow),
            keyEquivalent: "r"
        )
        updateItem.target = self
        updateItem.isEnabled = !viewModel.isRefreshing
        menu.addItem(updateItem)

        let lastUpdatedItem = NSMenuItem(
            title: L10n.lastUpdatedMenu(viewModel.lastUpdatedDisplayText, lang),
            action: nil,
            keyEquivalent: ""
        )
        lastUpdatedItem.isEnabled = false
        menu.addItem(lastUpdatedItem)

        menu.addItem(.separator())

        // Refresh interval submenu
        let intervalMenu = NSMenu()
        for interval in RefreshInterval.allCases {
            let item = NSMenuItem(
                title: L10n.intervalDisplayName(interval, lang),
                action: #selector(handleSelectInterval(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = interval.rawValue
            item.state = (viewModel.refreshInterval == interval) ? .on : .off
            intervalMenu.addItem(item)
        }

        let intervalRoot = NSMenuItem(title: L10n.refreshIntervalMenu(lang), action: nil, keyEquivalent: "")
        intervalRoot.submenu = intervalMenu
        menu.addItem(intervalRoot)

        // Language submenu
        let languageMenu = NSMenu()
        for option in AppLanguage.allCases {
            let item = NSMenuItem(
                title: option.nativeDisplayName,
                action: #selector(handleSelectLanguage(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = option.rawValue
            item.state = (viewModel.language == option) ? .on : .off
            languageMenu.addItem(item)
        }

        let languageRoot = NSMenuItem(title: L10n.languageMenu(lang), action: nil, keyEquivalent: "")
        languageRoot.submenu = languageMenu
        menu.addItem(languageRoot)

        let loginStatus = SMAppService.mainApp.status
        let launchTitle = (loginStatus == .requiresApproval)
            ? L10n.launchAtLoginApproval(lang)
            : L10n.launchAtLogin(lang)
        let launchAtLoginItem = NSMenuItem(
            title: launchTitle,
            action: #selector(handleToggleLaunchAtLogin),
            keyEquivalent: ""
        )
        launchAtLoginItem.target = self
        switch loginStatus {
        case .enabled: launchAtLoginItem.state = .on
        case .requiresApproval: launchAtLoginItem.state = .mixed
        default: launchAtLoginItem.state = .off
        }
        menu.addItem(launchAtLoginItem)

        let openItem = NSMenuItem(
            title: L10n.openDashboard(lang),
            action: #selector(handleOpenPopover),
            keyEquivalent: ""
        )
        openItem.target = self
        menu.addItem(openItem)

        let resetSizeItem = NSMenuItem(
            title: L10n.resetWindowSize(lang),
            action: #selector(handleResetSize),
            keyEquivalent: ""
        )
        resetSizeItem.target = self
        menu.addItem(resetSizeItem)

        let aboutItem = NSMenuItem(
            title: L10n.aboutMenu(lang),
            action: #selector(handleShowAbout),
            keyEquivalent: ""
        )
        aboutItem.target = self
        menu.addItem(aboutItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: L10n.quitApp(lang),
            action: #selector(handleQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func handleUpdateNow() {
        viewModel.refreshNow(manual: true)
    }

    @objc private func handleSelectInterval(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? Int,
           let interval = RefreshInterval(rawValue: raw) {
            viewModel.refreshInterval = interval
        }
    }

    @objc private func handleSelectLanguage(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let selected = AppLanguage(rawValue: raw) {
            viewModel.language = selected
        }
    }

    @objc private func handleToggleLaunchAtLogin() {
        let lang = viewModel.language
        do {
            switch SMAppService.mainApp.status {
            case .enabled:
                try SMAppService.mainApp.unregister()
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
            default:
                try SMAppService.mainApp.register()
            }
            viewModel.objectWillChange.send()
        } catch {
            NSApp.activate()
            let alert = NSAlert()
            alert.messageText = L10n.launchAtLoginErrorTitle(lang)
            alert.informativeText = L10n.launchAtLoginErrorBody(error.localizedDescription, lang)
            alert.alertStyle = .warning
            alert.runModal()
            viewModel.objectWillChange.send()
        }
    }

    @objc private func handleOpenPopover() {
        if let button = statusItem.button, !popover.isShown {
            popover.contentSize = clampedPopoverSize(popover.contentSize)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate()
        }
    }

    @objc private func handleResetSize() {
        commitPopoverSize(Self.defaultPopoverSize)
    }

    @objc private func handleShowAbout() {
        showAboutWindow()
    }

    private func showAboutWindow() {
        if let existing = aboutWindow {
            existing.title = L10n.aboutMenu(viewModel.language)
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }

        let aboutView = AboutView(viewModel: viewModel) { [weak self] in
            self?.aboutWindow?.close()
        }
        let hostingController = NSHostingController(rootView: aboutView)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.aboutMenu(viewModel.language)
        window.contentViewController = hostingController
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()

        aboutWindow = window
    }

    @objc private func handleQuit() {
        NSApp.terminate(nil)
    }
}
