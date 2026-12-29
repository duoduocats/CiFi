import AppKit
import SwiftUI
import Combine

@MainActor final class MenuBarController: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private let model=AppModel()
    private let popover=NSPopover()
    private var item:NSStatusItem!
    private var settingsWindow:NSWindow?
    private var updates:AnyCancellable?

    func applicationDidFinishLaunching(_ note:Notification) {
        if let id=Bundle.main.bundleIdentifier,
           let other=NSRunningApplication.runningApplications(withBundleIdentifier:id)
            .first(where:{$0.processIdentifier != ProcessInfo.processInfo.processIdentifier}) {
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
        let args=CommandLine.arguments
        if let i=args.firstIndex(of:"--device"), i+1<args.count, let ep=try? Endpoint(args[i+1]) {
            model.preferences.manualAddress=ep.url.absoluteString
        }
        model.presentDevice={ [weak self] in self?.settings() }
        updates=model.objectWillChange.receive(on:DispatchQueue.main).sink { [weak self] in self?.drawStatus() }
        drawStatus()
        model.start()
        if args.contains("--settings") { model.connectSettings() }
        if args.contains("--panel") {
            DispatchQueue.main.asyncAfter(deadline:.now()+1.6){ [weak self] in self?.toggle() }
        }
    }
    private func drawStatus(){
        let image=model.menuImage
        guard let button=item.button else {return}
        if button.image !== image {button.image=image}
        let label=image.accessibilityDescription ?? model.statusText
        button.toolTip="CiFi · "+label
        button.setAccessibilityLabel("CiFi · "+label)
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

MainActor.assumeIsolated {
    let app=NSApplication.shared
    let controller=MenuBarController()
    app.delegate=controller
    withExtendedLifetime(controller) {app.run()}
}
