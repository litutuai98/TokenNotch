import AppKit
import SwiftUI
import TokenNotchCore

@main
@MainActor
struct TokenNotchAppMain {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        // 显式延长 delegate 生命周期，防止 Release(-O) 编译优化提前释放 weak app.delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var viewModel: AppViewModel!
    private var panelController: EdgePanelController!
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private let togglePanelItem = NSMenuItem(title: "", action: #selector(togglePanel), keyEquivalent: "")
    private let refreshItem = NSMenuItem(title: "", action: #selector(refreshQuotas), keyEquivalent: "r")
    private let recordingItem = NSMenuItem(title: "", action: #selector(toggleRecordingMode), keyEquivalent: "")
    private let settingsItem = NSMenuItem(title: "", action: #selector(openSettings), keyEquivalent: ",")
    private let quitItem = NSMenuItem(title: "", action: #selector(quitApp), keyEquivalent: "q")

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupHiddenEditMenu()

        viewModel = AppViewModel()
        panelController = EdgePanelController(viewModel: viewModel)

        viewModel.onLayoutChanged = { [weak self] in
            self?.panelController.rebuildLayout()
        }
        viewModel.onOpenSettings = { [weak self] in
            self?.openSettingsWindow()
        }
        viewModel.onQuotaAlert = { [weak self] ringID in
            self?.panelController.presentAlert(for: ringID)
        }

        setupMenuBarItem()
        panelController.show()
    }

    func applicationWillTerminate(_ notification: Notification) {
        panelController?.cleanup()
        viewModel?.cleanup()
    }

    /// 为 accessory 应用安装标准隐藏编辑菜单，确保设置页输入框中 ⌘V / ⌘C / ⌘X / ⌘A / ⌘Z 正常生效
    private func setupHiddenEditMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "退出 TokenNotch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(NSMenuItem(title: "撤销", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(NSMenuItem(title: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func setupMenuBarItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "circle.circle", accessibilityDescription: "TokenNotch")
            button.image?.isTemplate = true
        }

        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(togglePanelItem)
        menu.addItem(refreshItem)
        menu.addItem(recordingItem)
        menu.addItem(.separator())
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        menu.addItem(quitItem)

        for item in menu.items {
            item.target = self
        }
        updateMenuItems()
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        updateMenuItems()
    }

    private func updateMenuItems() {
        let lang = viewModel.settings.language
        togglePanelItem.title = viewModel.isExpanded
            ? L10n.t("隐藏面板", "Hide Panel", lang: lang)
            : L10n.t("显示面板", "Show Panel", lang: lang)
        refreshItem.title = L10n.t("立即刷新", "Refresh Now", lang: lang)
        recordingItem.title = L10n.t("录屏模式", "Recording Mode", lang: lang)
        recordingItem.state = viewModel.settings.panel.recordingMode ? .on : .off
        settingsItem.title = L10n.t("设置…", "Settings…", lang: lang)
        quitItem.title = L10n.t("退出 TokenNotch", "Quit TokenNotch", lang: lang)
    }

    @objc private func toggleRecordingMode() {
        viewModel.setRecordingMode(!viewModel.settings.panel.recordingMode)
    }

    @objc private func togglePanel() {
        panelController.toggleManualExpand()
    }

    @objc private func refreshQuotas() {
        viewModel.triggerRefresh()
    }

    @objc private func openSettings() {
        openSettingsWindow()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func openSettingsWindow() {
        panelController.collapseImmediately()

        if let existing = settingsWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 500),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "TokenNotch"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(red: 0.075, green: 0.080, blue: 0.095, alpha: 1.0)
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.isReleasedWhenClosed = false
        window.center()
        window.contentView = NSHostingView(rootView: SettingsView(viewModel: viewModel))
        self.settingsWindow = window

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
