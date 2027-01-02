import AppKit
import SwiftUI
import ServiceManagement

@main
@MainActor
struct QuotaFloat {
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if CommandLine.arguments.contains("--preview") {
            try preview()
            return
        }
        signal(SIGPIPE, SIG_IGN)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    static func preview() throws {
        let model = Model()
        for (index,provider) in Provider.allCases.enumerated() {
            let main = Limit(name:"每周", left: [16,85,76,64,100,45][index], reset: Date().addingTimeInterval(181800))
            let extra = Limit(name:"5 小时", left:98, reset:Date().addingTimeInterval(11200))
            model.rows[provider] = Account(limits: [main,extra], updated: Date())
        }
        for name in ["compact","panel","details"] {
            model.expanded = name != "compact"
            model.detail = name == "details" ? .kimi : nil
            let view = NSHostingView(rootView:PanelView(model:model))
            let rect = NSRect(origin:.zero, size:model.size)
            let window = NSPanel(contentRect:rect, styleMask:[.borderless],backing:.buffered,defer:false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.contentView = view
            view.frame = rect
            view.layoutSubtreeIfNeeded()
            window.display()
            guard let image = view.bitmapImageRepForCachingDisplay(in:rect) else { throw Issue.invalid }
            view.cacheDisplay(in:rect, to:image)
            guard let data = image.representation(using:.png, properties:[:]), data.count > 1000 else { throw Issue.invalid }
            try data.write(to:URL(fileURLWithPath:"\(name).png"))
        }
        print("Rendered compact, panel and details")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let model = Model()
    let prefs = UserDefaults.standard
    private var status: NSStatusItem!
    private var panel: NSPanel!
    private var timer: Timer?
    private var adjusting = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.expanded = prefs.bool(forKey:"expanded")
        model.pinned = !prefs.bool(forKey:"unpinned")
        let interval = prefs.integer(forKey:"interval")
        if [2,5,15,30].contains(interval) { model.interval = interval }
        model.hidden = Set((prefs.stringArray(forKey:"hidden") ?? []).compactMap(Provider.init(persisted:)))
        if model.visible.isEmpty { model.hidden = [] }
        panel = NSPanel(contentRect:NSRect(origin:.zero,size:model.size), styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        panel.contentView = NSHostingView(rootView:PanelView(model:model))
        let area = NSScreen.main?.visibleFrame ?? NSRect(x:0,y:0,width:1280,height:800)
        if let saved = prefs.string(forKey:"origin") { panel.setFrameOrigin(NSPointFromString(saved)) }
        else { panel.setFrameOrigin(NSPoint(x:area.maxX - model.size.width - 18,y:area.minY+18)) }
        panel.delegate = self
        model.resize = { [weak self] in self?.resize() }
        model.settings = { [weak self] in
            guard let self else { return }
            self.menu().popUp(positioning:nil,at:NSEvent.mouseLocation,in:nil)
        }
        status = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName:"gauge.medium",accessibilityDescription:"QuotaFloat")
        status.button?.toolTip = "QuotaFloat · 剩余额度"
        let dropdown = NSMenu()
        dropdown.delegate = self
        status.menu = dropdown
        resize()
        panel.orderFrontRegardless()
        if CommandLine.arguments.contains("--smoke") {
            DispatchQueue.main.async {
                precondition(self.panel.isVisible && self.status.button?.image != nil)
                let before = self.panel.frame
                self.model.toggle()
                precondition(before.height != self.panel.frame.height)
                self.model.toggle()
                precondition(before.size == self.panel.frame.size)
                precondition(self.menu().items.count >= 8)
                self.toggleVisibility()
                precondition(!self.panel.isVisible)
                self.toggleVisibility()
                precondition(self.panel.isVisible)
                print("Window, status menu, expand, collapse and visibility passed")
                NSApp.terminate(nil)
            }
            return
        }
        model.refresh()
        timer = Timer.scheduledTimer(withTimeInterval:15,repeats:true) { [weak self] _ in
            Task { @MainActor in self?.model.refresh(force:false) }
        }
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(woke),name:NSWorkspace.didWakeNotification,object:nil)
    }

    func windowDidMove(_ notification: Notification) {
        if !adjusting { prefs.set(NSStringFromPoint(panel.frame.origin), forKey:"origin") }
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) { if panel != nil { resize() } }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        panel.orderFrontRegardless()
        return false
    }
    private func resize() {
        guard let area = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        let old = panel.frame, size = model.size
        let x = old.midX > area.midX ? old.maxX - size.width : old.minX
        let y = old.midY > area.midY ? old.maxY - size.height : old.minY
        adjusting = true
        panel.level = model.pinned ? .floating : .normal
        panel.setFrame(NSRect(x:max(area.minX,min(area.maxX-size.width,x)),
                              y:max(area.minY,min(area.maxY-size.height,y)),width:size.width,height:size.height), display:true)
        adjusting = false
        panel.invalidateShadow()
        prefs.set(NSStringFromPoint(panel.frame.origin), forKey:"origin")
    }

    func menuNeedsUpdate(_ menu:NSMenu) { _ = self.menu(menu) }
    private func menu(_ menu:NSMenu = NSMenu()) -> NSMenu {
        menu.removeAllItems()
        func add(_ title:String, _ action:Selector, checked:Bool = false, to target:NSMenu? = nil) -> NSMenuItem {
            let item = (target ?? menu).addItem(withTitle:title,action:action,keyEquivalent:"")
            item.target = self
            item.state = checked ? .on : .off
            return item
        }
        _ = add(panel.isVisible ? "隐藏悬浮窗" : "显示悬浮窗",#selector(toggleVisibility))
        _ = add("立即刷新",#selector(refresh))
        _ = add("始终置顶",#selector(togglePin),checked:model.pinned)
        let intervals = NSMenu()
        for minutes in [2,5,15,30] {
            add("每 \(minutes) 分钟",#selector(changeInterval(_:)),checked:model.interval == minutes,to:intervals).tag = minutes
        }
        menu.addItem(withTitle:"自动刷新",action:nil,keyEquivalent:"").submenu = intervals
        let accounts = NSMenu()
        for p in Provider.allCases {
            let item = add(p.menuName,#selector(changeProvider(_:)),checked:!model.hidden.contains(p),to:accounts)
            item.representedObject = p
        }
        menu.addItem(withTitle:"显示账户",action:nil,keyEquivalent:"").submenu = accounts
        _ = add("登录时启动",#selector(toggleStartup),checked:SMAppService.mainApp.status == .enabled)
        if prefs.bool(forKey:"cursor.connected") { _ = add("停止自动查询 Grok Build",#selector(stopCursor)) }
        menu.addItem(.separator())
        _ = add("退出 QuotaFloat",#selector(quit))
        return menu
    }

    @objc private func toggleVisibility() {
        if panel.isVisible { panel.orderOut(nil) } else { resize(); panel.orderFrontRegardless() }
    }
    @objc private func refresh() { model.refresh() }
    @objc private func woke() { resize(); model.refresh(force:false) }
    @objc private func togglePin() {
        model.pinned.toggle()
        prefs.set(!model.pinned, forKey:"unpinned")
        resize()
    }
    @objc private func changeInterval(_ sender:NSMenuItem) {
        model.interval = sender.tag
        prefs.set(model.interval,forKey:"interval")
    }
    @objc private func changeProvider(_ sender:NSMenuItem) {
        guard let p = sender.representedObject as? Provider else { return }
        if model.hidden.contains(p) {
            model.hidden.remove(p)
            model.request(p)
        } else if model.visible.count > 1 { model.hidden.insert(p) }
        model.detail = nil
        prefs.set(model.hidden.map(\.id),forKey:"hidden")
        resize()
    }
    @objc private func stopCursor() {
        prefs.removeObject(forKey:"cursor.connected")
        model.rows[.cursor] = Account(issue:.connect)
        model.detail = nil
        resize()
    }
    @objc private func toggleStartup() {
        do {
            let service = SMAppService.mainApp
            if service.status == .enabled { try service.unregister() }
            else if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            else {
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch { NSAlert(error:error).runModal() }
    }
    @objc private func quit() { NSApp.terminate(nil) }
}
