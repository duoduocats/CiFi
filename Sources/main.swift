import AppKit
import SwiftUI
import Combine

@MainActor final class MenuBarController: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private let model=AppModel()
    private let popover=NSPopover()
    private var item:NSStatusItem!
    private var settingsWindow:NSWindow?
    private var updates:AnyCancellable?
    private var needsStatusDraw = false
    private var updateNotice:AnyCancellable?
    private var updateBadge:(source:NSImage, image:NSImage)?

    func applicationDidFinishLaunching(_ note:Notification) {
        let args=CommandLine.arguments
        let fromWorker = args.contains("--update-work") || args.contains("--update-restored")
        if let id=Bundle.main.bundleIdentifier,
           let other=NSRunningApplication.runningApplications(withBundleIdentifier:id)
            .first(where:{ $0.processIdentifier != ProcessInfo.processInfo.processIdentifier &&
                !(fromWorker && $0.processIdentifier == getppid()) }) {
            other.activate(options:[]); NSApp.terminate(nil);return
        }
        NSApp.setActivationPolicy(.accessory)
        let main=NSMenu()
        let menu=NSMenu()
        menu.addItem(withTitle:L("退出 CiFi","Quit CiFi"),action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let fileItem=NSMenuItem();main.addItem(fileItem);fileItem.submenu=menu
        let edit=NSMenu(title:L("编辑","Edit"))
        edit.addItem(withTitle:L("剪切","Cut"),action:#selector(NSText.cut(_:)),keyEquivalent:"x")
        edit.addItem(withTitle:L("复制","Copy"),action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        edit.addItem(withTitle:L("粘贴","Paste"),action:#selector(NSText.paste(_:)),keyEquivalent:"v")
        edit.addItem(withTitle:L("全选","Select All"),action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        let editItem=NSMenuItem();main.addItem(editItem);editItem.submenu=edit
        NSApp.mainMenu=main
        item=NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        item.button?.target=self;item.button?.action=#selector(toggle)
        popover.behavior = .transient
        popover.delegate=self
        let panel=DevicePanel(model:model,settings:{[weak self] in self?.settings()},
                              quit:{NSApp.terminate(nil)})
        let hosting=NSHostingController(rootView:panel)
        hosting.sizingOptions=[.preferredContentSize]
        popover.contentViewController=hosting
        if let i=args.firstIndex(of:"--device"), i+1<args.count, let ep=try? Endpoint(args[i+1]) {
            model.preferences.manualAddress=ep.url.absoluteString
        }
        model.presentDevice={ [weak self] in self?.settings() }
        updates=model.objectWillChange.sink { [weak self] in self?.scheduleStatusDraw() }
        drawStatus()
        model.start()
        let updater=model.updater
        updater.mayRestart={ [weak self] background in
            guard let self, !self.model.busy else {return false}
            return !background || (!self.popover.isShown && self.settingsWindow == nil)
        }
        updateNotice=updater.objectWillChange.sink { [weak self] in self?.scheduleStatusDraw() }
        let restored=UpdateHealth.restoredVersion(arguments:args,bundleURL:Bundle.main.bundleURL)
        updater.start(restored:restored)
        if args.contains("--update-work") {
            DispatchQueue.main.asyncAfter(deadline:.now()+3) { [weak self] in
                guard let self, self.item.button != nil, self.popover.contentViewController != nil else {return}
                UpdateHealth.acknowledge(arguments:args,bundleURL:Bundle.main.bundleURL,version:updater.currentVersion)
            }
        }
        if args.contains("--show-general") { model.section = .general; settings() }
        if args.contains("--settings") { model.connectSettings() }
        if args.contains("--panel") {
            DispatchQueue.main.asyncAfter(deadline:.now()+1.6){ [weak self] in self?.toggle() }
        }
    }
    // Append a template glyph to the cached device image only while there is an offer.
    private func statusImage() -> NSImage {
        let source = model.menuImage
        guard model.updater.available != nil,
              let symbol = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)
        else { updateBadge = nil; return source }
        if updateBadge?.source === source, let image = updateBadge?.image { return image }
        let size = NSSize(width: source.size.width + 17, height: source.size.height)
        let image = NSImage(size: size, flipped: false) { rect in
            source.draw(in: NSRect(origin: .zero, size: source.size))
            symbol.draw(in: NSRect(x: rect.maxX - 14, y: rect.midY - 7, width: 14, height: 14))
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = source.accessibilityDescription
        updateBadge = (source, image)
        return image
    }
    // A single device refresh publishes several related values. Render only
    // their final state, without introducing a timer or delaying interaction.
    private func scheduleStatusDraw() {
        guard !needsStatusDraw else { return }
        needsStatusDraw = true
        DispatchQueue.main.async { [weak self] in
            self?.needsStatusDraw = false
            self?.drawStatus()
        }
    }

    private func drawStatus(){
        let image=statusImage()
        guard let button=item.button else {return}
        if button.image !== image {button.image=image}
        let stale = model.retryingRead && model.snapshot != nil
        button.alphaValue = stale ? 0.6 : 1
        var label=image.accessibilityDescription ?? model.statusText
        if stale { label = model.statusText + " · " + label }
        if let release=model.updater.available {
            label += L(" · CiFi \(release.version) 可更新", " · CiFi \(release.version) available")
        }
        let description = "CiFi · " + label
        if button.toolTip != description {
            button.toolTip = description
            button.setAccessibilityLabel(description)
        }
    }
    @objc private func toggle(){
        if popover.isShown {popover.performClose(nil);return}
        guard let button=item.button else {return}
        model.panel(true)
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        popover.show(relativeTo:button.bounds,of:button,preferredEdge:.minY)
    }
    func popoverDidClose(_ notification:Notification){model.panel(false)}
    private func settings(){
        popover.performClose(nil)
        if settingsWindow == nil {
            let host=NSHostingController(rootView:SettingsView(model:model))
            host.sizingOptions=[]
            let win=NSWindow(contentRect:NSRect(x:0,y:0,width:760,height:540),
                             styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
            win.contentViewController=host
            win.contentMinSize=NSSize(width:660,height:480)
            win.setContentSize(NSSize(width:760,height:540))
            win.title="CiFi"
            win.isReleasedWhenClosed=false
            win.delegate=self
            win.center()
            settingsWindow=win
        }
        NSApp.activate(ignoringOtherApps:true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification:Notification){settingsWindow=nil}
    func applicationShouldHandleReopen(_ sender:NSApplication, hasVisibleWindows flag:Bool)->Bool{
        settings();return false
    }
    func applicationWillTerminate(_ notification:Notification){model.stop()}
}

if let result = UpdateInstaller.helperExitCode(arguments: CommandLine.arguments) { exit(result) }

MainActor.assumeIsolated {
    let app=NSApplication.shared
    let controller=MenuBarController()
    app.delegate=controller
    withExtendedLifetime(controller) {app.run()}
}
