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

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }

        button.target = self
        button.action = #selector(handleStatusItemClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.toolTip = L10n.statusTooltip(viewModel.language)
    }

    private func setupPopover() {
        popover = NSPopover()
        popover.contentSize = loadSavedPopoverSize()
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = NSHostingController(
            rootView: PopoverView(
                viewModel: viewModel,
                onQuit: { NSApp.terminate(nil) },
                currentPopoverSize: { [weak self] in
                    self?.popover.contentSize ?? Self.defaultPopoverSize
                },
                onResizePopover: { [weak self] proposedSize in
                    self?.applyPopoverSize(proposedSize)
                },
                onResetPopoverSize: { [weak self] in
                    self?.applyPopoverSize(Self.defaultPopoverSize)
                },
                onOpenAbout: { [weak self] in
                    self?.popover.performClose(nil)
                    self?.showAboutWindow()
                }
            )
        )
    }

    private func loadSavedPopoverSize() -> NSSize {
        let defaults = UserDefaults.standard
        let savedW = defaults.double(forKey: Self.widthDefaultsKey)
        let savedH = defaults.double(forKey: Self.heightDefaultsKey)
        guard savedW > 0, savedH > 0 else { return Self.defaultPopoverSize }
        return clampedPopoverSize(NSSize(width: savedW, height: savedH))
    }

    private func clampedPopoverSize(_ size: NSSize) -> NSSize {
        let screenHeight = NSScreen.main?.visibleFrame.height ?? 900
        let maxHeight = max(420, min(960, screenHeight * 0.85))
        let width = min(max(size.width, 330), 680)
        let height = min(max(size.height, 320), maxHeight)
        return NSSize(width: round(width), height: round(height))
    }

    private func applyPopoverSize(_ proposed: NSSize) {
        let clamped = clampedPopoverSize(proposed)
        popover.contentSize = clamped
        UserDefaults.standard.set(clamped.width, forKey: Self.widthDefaultsKey)
        UserDefaults.standard.set(clamped.height, forKey: Self.heightDefaultsKey)
    }

    private func updateStatusItemAppearance() {
        guard let button = statusItem?.button else { return }

        let symbolName = viewModel.isRefreshing
            ? "arrow.triangle.2.circlepath"
            : "gauge.with.dots.needle.67percent"

        if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Agent Usage") {
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            let configured = image.withSymbolConfiguration(config) ?? image
            configured.isTemplate = true
            button.image = configured
            button.imagePosition = .imageLeading
        }

        button.title = viewModel.menuBarBadgeText
        button.toolTip = L10n.statusTooltip(viewModel.language)
    }

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover(sender)
            return
        }

        let isRightClick = event.type == .rightMouseUp
            || (event.type == .leftMouseUp && event.modifierFlags.contains(.control))

        if isRightClick {
            popover.performClose(nil)
            showContextMenu()
        } else {
            togglePopover(sender)
        }
    }

    private func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func showContextMenu() {
        let lang = viewModel.language
        let menu = NSMenu()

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

        let launchAtLoginItem = NSMenuItem(
            title: L10n.launchAtLogin(lang),
            action: #selector(handleToggleLaunchAtLogin),
            keyEquivalent: ""
        )
        launchAtLoginItem.target = self
        launchAtLoginItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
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

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func handleUpdateNow() {
        viewModel.refreshNow()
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
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = L10n.launchAtLoginErrorTitle(lang)
            alert.informativeText = L10n.launchAtLoginErrorBody(error.localizedDescription, lang)
            alert.alertStyle = .warning
            alert.runModal()
        }
    }

    @objc private func handleOpenPopover() {
        if let button = statusItem.button, !popover.isShown {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    @objc private func handleResetSize() {
        applyPopoverSize(Self.defaultPopoverSize)
    }

    @objc private func handleShowAbout() {
        showAboutWindow()
    }

    private func showAboutWindow() {
        if let existing = aboutWindow {
            existing.title = L10n.aboutMenu(viewModel.language)
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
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
        window.level = .floating
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        aboutWindow = window
    }

    @objc private func handleQuit() {
        NSApp.terminate(nil)
    }
}
