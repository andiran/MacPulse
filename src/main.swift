import SwiftUI

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}
final class Delegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate {
    static let checking = CommandLine.arguments.contains("--check")
    static let checkSuite = "local.andiran.MacPulse.check"
    /// 自我檢查使用獨立偏好，不改動使用者的隱藏與置頂設定。
    let monitor: Monitor = {
        guard checking, let suite = UserDefaults(suiteName:checkSuite) else { return Monitor() }
        suite.removePersistentDomain(forName:checkSuite)
        return Monitor(defaults:suite)
    }()
    let machine = Machine()
    var timer: Timer?
    var window: FloatingPanel!
    var status: NSStatusItem!
    let pop = NSPopover()
    func view(_ popup: Bool) -> NSHostingView<Panel> {
        NSHostingView(rootView:Panel(m:monitor,machine:machine,popup:popup,toggle:toggleWindow,pin:togglePin,options:options) { [unowned self] in select($0,popup:popup) })
    }
    func applicationDidFinishLaunching(_ note: Notification) {
        status = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        if let b = status.button {
            b.target = self
            b.action = #selector(click)
            b.sendAction(on:[.leftMouseUp,.rightMouseUp])
            b.font = .monospacedDigitSystemFont(ofSize:11,weight:.medium)
        }
        pop.behavior = .transient
        pop.delegate = self
        let controller = NSViewController()
        controller.view = view(true)
        pop.contentViewController = controller
        pop.contentSize = panelSize
        pop.appearance = NSAppearance(named:.darkAqua)
        let w = FloatingPanel(contentRect:NSRect(origin:.zero,size:panelSize),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        window = w
        w.hidesOnDeactivate = false
        w.isMovableByWindowBackground = true
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = true
        w.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        w.contentView = view(false)
        if let screen = NSScreen.main?.visibleFrame {
            w.setFrameTopLeftPoint(NSPoint(x:screen.maxX-panelSize.width-22,y:screen.maxY-22))
        }
        w.setFrameAutosaveName("PulseWindow")
        if w.frame.size != panelSize, let area = (w.screen ?? NSScreen.main)?.visibleFrame {
            w.setFrame(resized(w.frame,to:panelSize,within:area),display:false)
        }
        w.level = monitor.pinned ? .floating : .normal
        w.delegate = self
        if monitor.shown { showWindow() }
        updateStatus()
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self,selector:#selector(pause),name:NSWorkspace.screensDidSleepNotification,object:nil)
        workspace.addObserver(self,selector:#selector(resume),name:NSWorkspace.screensDidWakeNotification,object:nil)
        workspace.addObserver(self,selector:#selector(resume),name:NSWorkspace.didWakeNotification,object:nil)
        startTimer()
        if Self.checking {
            // 截圖前先移到最前面，避免被遮住時留下舊畫面。
            DispatchQueue.main.asyncAfter(deadline:.now()+17.5) { self.showWindow() }
            DispatchQueue.main.asyncAfter(deadline:.now()+18.5) { self.check() }
        }
    }
    func startTimer() {
        let t = Timer(timeInterval:2,repeats:true) { [weak self] _ in self?.sample() }
        t.tolerance = 0.15
        RunLoop.main.add(t,forMode:.common)
        timer = t
    }
    func sample() {
        monitor.refresh()
        updateStatus()
        refreshFacts()
    }
    /// 只讀目前看得到的頁面，是否過期由 Machine 判斷。
    func refreshFacts(opened: Bool = false) { monitor.visiblePages.forEach { machine.refresh($0,opened:opened) } }
    func select(_ page: Page,popup: Bool) {
        if popup { monitor.popupPage = page } else { monitor.page = page }
        machine.refresh(page,opened:true)
    }
    /// 螢幕關閉時沒有人看得到數值，停止取樣。
    @objc func pause() {
        timer?.invalidate()
        timer = nil
    }
    @objc func resume() {
        guard timer == nil else { return }
        sample()
        startTimer()
    }
    func windowDidChangeOcclusionState(_ note: Notification) {
        monitor.panelVisible = window.occlusionState.contains(.visible)
        if monitor.panelVisible { resume(); refreshFacts(opened:true) }
    }
    func popoverWillShow(_ note: Notification) { monitor.popupVisible = true; refreshFacts(opened:true) }
    func popoverDidClose(_ note: Notification) { monitor.popupVisible = false }
    /// 先視為可見，之後由遮蔽通知修正。通知若未送達，只會多重畫，不會停在舊數值。
    func showWindow() {
        monitor.panelVisible = true
        window.orderFrontRegardless()
        refreshFacts(opened:true)
    }
    func setShown(_ shown: Bool) {
        monitor.shown = shown
        if shown { showWindow() } else {
            window.orderOut(nil)
            monitor.panelVisible = false
        }
    }
    func snapshot(_ path: String) {
        let v = window.contentView!
        v.layoutSubtreeIfNeeded()
        let rep = v.bitmapImageRepForCachingDisplay(in:v.bounds)!
        v.cacheDisplay(in:v.bounds,to:rep)
        try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:path))
    }
    func check() {
        let output = CommandLine.arguments.last!
        snapshot(output)
        precondition(monitor.history.count >= 8 && Monitor.now()-monitor.lastDisk < 8)
        precondition(monitor.cpu != nil && monitor.disk != nil && monitor.ram != nil)
        // 檢查途中面板可能被使用者關閉，先回到已知狀態。
        setShown(true)
        toggleWindow()
        precondition(!window.isVisible && !monitor.panelVisible)
        precondition(!Monitor(defaults:UserDefaults(suiteName:Self.checkSuite)!).shown)
        click()
        precondition(pop.isShown && monitor.popupVisible)
        monitor.toggleReveal("序號",popup:true)
        toggleWindow()
        precondition(window.isVisible && monitor.panelVisible)
        precondition(Monitor(defaults:UserDefaults(suiteName:Self.checkSuite)!).shown)
        pause()
        precondition(timer == nil)
        let samples = monitor.history.count
        resume()
        precondition(timer?.isValid == true && monitor.history.count == samples+1)
        checkPages(Page.allCases.filter { $0 != .live },output)
    }
    /// 逐頁切換、等待背景讀取、截圖，最後才算通過。
    func checkPages(_ rest: [Page],_ output: String) {
        guard let page = rest.first else { return finishCheck() }
        select(page,popup:false)
        DispatchQueue.main.asyncAfter(deadline:.now()+1.5) {
            precondition(self.machine.facts[page]?.isEmpty == false,"\(page) 沒有資料")
            self.snapshot(output.replacingOccurrences(of:".png",with:"-\(page.rawValue).png"))
            self.checkPages(Array(rest.dropFirst()),output)
        }
    }
    func finishCheck() {
        precondition(Monitor(defaults:UserDefaults(suiteName:Self.checkSuite)!).page == .security)
        precondition(window.frame.size == panelSize)
        precondition(monitor.pressure != nil)
        precondition(!pop.isShown && monitor.revealed.isEmpty,"關閉彈出面板後未恢復遮蔽")
        monitor.toggleReveal("MAC 位址",popup:false)
        setShown(false)
        precondition(monitor.revealed.isEmpty,"隱藏桌面面板後未恢復遮蔽")
        UserDefaults.standard.removePersistentDomain(forName:Self.checkSuite)
        print("PASS",status.button!.title,Bundle.main.bundleIdentifier!,Bundle.main.bundlePath)
        NSApp.terminate(nil)
    }
    func updateStatus() {
        guard let b = status.button else { return }
        let title = "CPU \(menuPercent(monitor.cpu))  RAM \(menuPercent(monitor.ram?.ratio))"
        let tip = "Mac 脈動 · 磁碟已用 \(percent(monitor.disk?.ratio))"
        if b.title != title { b.title = title }
        if b.toolTip != tip { b.toolTip = tip }
    }
    @objc func click() {
        resume()
        if NSApp.currentEvent?.type == .rightMouseUp { options(); return }
        if pop.isShown { pop.performClose(nil) }
        else if let b = status.button { pop.show(relativeTo:b.bounds,of:b,preferredEdge:.minY) }
    }
    @objc func toggleWindow() {
        pop.performClose(nil)
        setShown(!monitor.shown)
    }
    @objc func togglePin() {
        monitor.pinned.toggle()
        window.level = monitor.pinned ? .floating : .normal
    }
    func options() {
        let menu = NSMenu()
        func item(_ title:String,_ action:Selector) {
            menu.addItem(withTitle:title,action:action,keyEquivalent:"").target = self
        }
        item(monitor.shown ? "隱藏桌面面板" : "顯示桌面面板",#selector(toggleWindow))
        item(monitor.pinned ? "取消置頂" : "桌面面板置頂",#selector(togglePin))
        item("面板移到螢幕中央",#selector(resetPosition))
        menu.addItem(.separator())
        item("結束 Mac 脈動",#selector(quit))
        menu.popUp(positioning:nil,at:NSEvent.mouseLocation,in:nil)
    }
    @objc func resetPosition() {
        window.center()
        setShown(true)
        pop.performClose(nil)
    }
    @objc func quit() { NSApp.terminate(nil) }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {
        setShown(true)
        return true
    }
}
let app = NSApplication.shared
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
