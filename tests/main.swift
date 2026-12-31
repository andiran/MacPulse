import Combine
import Foundation

func expect(_ ok: Bool,_ name: String,line: Int = #line) {
    guard ok else { print("FAIL line \(line): \(name)"); exit(1) }
    print("ok  \(name)")
}

// 指標計算
let base = Ticks(user:0,system:0,idle:0,nice:0)
expect(Ticks(user:2,system:1,idle:7,nice:0).usage(from:base) == 0.3,"CPU 差值")
expect(base.usage(from:base) == nil,"CPU 零差值")
expect(Ticks(user:1,system:0,idle:1,nice:0).usage(from:Ticks(user:.max,system:0,idle:.max,nice:0)) == 0.5,"CPU 計數器溢位")
expect(percent(nil) == "—" && percent(0.756) == "76%","百分比與缺值文字")

expect([nil,0.09,0.42,1].map { menuPercent($0).count } == [4,4,4,4] && menuPercent(1) == "100%","選單列數值長度固定")

// 真實系統讀取
let real = Ticks.read()
Thread.sleep(forTimeInterval:0.5)
let usage = real.flatMap { Ticks.read()?.usage(from:$0) }
expect(usage.map { (0...1).contains($0) } == true,"真實 CPU 讀取 \(percent(usage))")
for (name,space) in [("記憶體",Space.memory()),("磁碟",Space.disk())] {
    expect(space.map { $0.total > 0 && (0...1).contains($0.ratio) } == true,"真實\(name)讀取 \(percent(space?.ratio))")
}
expect(Pressure.read() != nil,"真實記憶體壓力讀取 \(Pressure.read()?.title ?? "—")")
let before = Monitor.now()
Thread.sleep(forTimeInterval:0.05)
expect((0.04...1).contains(Monitor.now()-before),"單調時鐘以秒為單位前進")

// Monitor：以假時鐘與假讀數驗證時間邏輯
let suite = "local.andiran.MacPulse.tests"
let defaults = UserDefaults(suiteName:suite)!
defaults.removePersistentDomain(forName:suite)
var time: TimeInterval = 1000
var ticks: Ticks? = base
var diskReads = 0
var level: Pressure? = .normal
func advance(_ seconds: TimeInterval) {
    time += seconds
    if let t = ticks { ticks = Ticks(user:t.user+1,system:t.system,idle:t.idle+3,nice:t.nice) }
}
func make() -> Monitor {
    Monitor(defaults:defaults,clock:{ time },ticks:{ ticks },memory:{ Space(used:1,total:2) },pressure:{ level },
            disk:{ diskReads += 1; return Space(used:Double(diskReads),total:100) })
}
let m = make()
expect(diskReads == 1 && m.cpu == nil,"啟動時讀一次磁碟，CPU 尚無差值")
for _ in 0..<7 { advance(2); m.refresh() }
expect(diskReads == 1 && m.cpu == 0.25,"滿 15 秒前不重讀磁碟")
advance(2); m.refresh()
expect(diskReads == 2 && m.disk?.used == 2,"滿 15 秒後更新磁碟")
for _ in 0..<60 { advance(2); m.refresh() }
expect(m.history.count == 31 && time-m.history[0].0 == 60,"歷史只保留 60 秒")

let reads = diskReads
advance(3600); m.refresh()
expect(m.cpu == nil && m.history.count == 1 && diskReads == reads+1,"長時間中斷後重設 CPU 並更新磁碟")
advance(2); m.refresh()
expect(m.cpu == 0.25,"中斷後下一次取樣恢復")

let saved = ticks
ticks = nil; advance(2); m.refresh()
expect(m.cpu == nil,"CPU 讀取失敗顯示缺值")
ticks = saved; advance(2); m.refresh()
advance(2); m.refresh()
expect(m.cpu == 0.25,"CPU 讀取失敗後恢復")

expect(m.pressure == .normal,"記憶體壓力初值")
level = .critical; advance(2); m.refresh()
expect(m.pressure == .critical,"記憶體壓力隨取樣更新")
level = nil; advance(2); m.refresh()
expect(m.pressure == nil,"記憶體壓力讀取失敗時顯示缺值")
level = .normal

// 看不到時照常取樣，但不觸發重畫
var redraws = 0
let watch = m.objectWillChange.sink { redraws += 1 }
let count = m.history.count
advance(2); m.refresh()
expect(redraws == 0 && m.history.count == count+1,"看不到時只取樣不重畫")
m.popupVisible = true
expect(redraws == 1,"開啟彈出面板立即重畫")
advance(2); m.refresh()
expect(redraws == 2,"彈出面板開啟時持續重畫")
m.popupVisible = false; m.panelVisible = true
expect(redraws == 3,"桌面面板重現立即重畫")
watch.cancel()

// 偏好
expect(m.shown && !m.pinned,"舊版沒有隱藏偏好時預設顯示")
m.shown = false; m.pinned = true
expect(!make().shown && make().pinned,"重啟後保留隱藏與置頂")
m.shown = true
expect(make().shown,"重新顯示也會保留")

// 分頁
expect(m.page == .live,"預設停在即時頁")
var pageRedraws = 0
m.panelVisible = true; m.page = .battery
let pageWatch = m.objectWillChange.sink { pageRedraws += 1 }
advance(2); m.refresh()
expect(pageRedraws == 0 && m.visiblePages == [.battery],"資訊頁不隨每 2 秒取樣重畫")
m.popupVisible = true; pageRedraws = 0
advance(2); m.refresh()
expect(pageRedraws == 1 && m.visiblePages == [.battery,.live],"彈出即時頁時恢復重畫")
pageWatch.cancel()
expect(make().page == .battery,"重啟後保留分頁")
defaults.set("unknown",forKey:"page")
expect(make().page == .live,"無法辨識的分頁回到即時")

// 機密欄位：看不到或換頁後恢復遮蔽，兩個面板互不影響
m.panelVisible = true; m.popupVisible = true
m.toggleReveal("序號",popup:false); m.toggleReveal("序號",popup:true)
expect(m.revealed.count == 2,"兩個面板各自顯示")
m.popupVisible = false
expect(m.revealed == [Reveal(label:"序號",popup:false)],"關閉彈出面板只遮蔽彈出面板")
m.panelVisible = false
expect(m.revealed.isEmpty,"隱藏桌面面板後恢復遮蔽")
m.panelVisible = true; m.toggleReveal("序號",popup:false); m.toggleReveal("序號",popup:false)
expect(m.revealed.isEmpty,"再按一次恢復遮蔽")
m.toggleReveal("序號",popup:false); m.page = .network
expect(m.revealed.isEmpty,"換頁後恢復遮蔽")
m.toggleReveal("MAC 位址",popup:true); m.popupPage = .machine
expect(m.revealed.isEmpty,"彈出面板換頁後恢復遮蔽")
var maskRedraws = 0
let maskWatch = m.objectWillChange.sink { maskRedraws += 1 }
m.panelVisible = false
expect(maskRedraws == 0,"沒有顯示中的欄位時，隱藏不觸發重畫")
maskWatch.cancel()

// Machine：只在過期時讀取，不重疊
var loads = 0, pending = [() -> Void]()
let machine = Machine(clock:{ time },load:{ _ in loads += 1; return [Fact("n","\(loads)")] },work:{ pending.append($0) },deliver:{ $0() })
func drain() { let jobs = pending; pending = []; jobs.forEach { $0() } }
machine.refresh(.live)
expect(pending.isEmpty,"即時頁不觸發資訊讀取")
machine.refresh(.battery); machine.refresh(.battery)
expect(pending.count == 1,"讀取中不重複排入")
drain()
expect(machine.facts[.battery] == [Fact("n","1")],"讀取完成後更新內容")
time += 4; machine.refresh(.battery)
expect(pending.isEmpty,"未過期不重讀")
time += 1; machine.refresh(.battery); drain()
expect(loads == 2,"過期後重讀")
time += 2; machine.refresh(.battery,opened:true); drain()
expect(loads == 3 && machine.facts[.battery] == [Fact("n","3")],"打開頁面時不沿用快取")
machine.refresh(.battery,opened:true)
expect(pending.isEmpty,"一秒內不重複讀取")
expect([Page.battery,.network,.security].allSatisfy { $0.interval <= 5 },"會變動的頁面 5 秒內過期")

// 資訊格式
expect(Facts.duration(minutes:0) == "0 分" && Facts.duration(minutes:381) == "6 小時 21 分" && Facts.duration(minutes:20700) == "14 天 9 小時","時間長度文字")
expect(Facts.health(nominal:4648,design:4629) == 100 && Facts.health(nominal:3703,design:4629) == 80 && Facts.health(nominal:nil,design:4629) == nil && Facts.health(nominal:1,design:0) == nil,"電池最大容量")
expect(Facts.onOff("FileVault is On.") == .on && Facts.onOff("FileVault is Off.") == .off,"FileVault 狀態")
expect(Facts.onOff("Firewall is disabled. (State = 0)") == .off && Facts.onOff("Firewall is enabled. (State = 1)") == .on,"防火牆狀態")
expect(Facts.onOff("System Integrity Protection status: enabled.") == .on && Facts.onOff("assessments disabled") == .off,"SIP 與 Gatekeeper 狀態")
expect(Facts.onOff(nil) == nil && Facts.onOff("???") == nil,"無法判讀的狀態不猜測")
expect(Facts.run("/nonexistent") == nil,"指令不存在時回報缺值")

// Wi-Fi 介面選擇
expect(Facts.wifiName(primary:"en0",hardware:["en0","en5"],wifi:"en0") == "en0","Wi-Fi 為主要連線")
expect(Facts.wifiName(primary:"utun4",hardware:["en0","en5"],wifi:"en0") == "en0","VPN 時改讀底層 Wi-Fi")
expect(Facts.wifiName(primary:"en5",hardware:["en0","en5"],wifi:"en0") == "en5","有線網路時不改讀 Wi-Fi")
expect(Facts.wifiName(primary:"utun4",hardware:[],wifi:nil) == nil,"沒有 Wi-Fi 介面")

// 更新清單
let offers: [[String:Any]] = [["Display Name":"Command Line Tools for Xcode 27.3","Display Version":"27.3"],
                              ["Display Name":"macOS 27.3.1","Display Version":"27.3.1"],["Display Name":"macOS 27.10","Display Version":"27.10"]]
expect(Facts.updates(offers,current:"27.3").macOS == "27.10","多個 macOS 更新取最新版本")
expect(Facts.updates(offers,current:"27.10").macOS == nil,"更新完成後不再提示舊項目")
expect(Facts.updates(offers,current:"27.3").others == ["Command Line Tools for Xcode 27.3"],"其他軟體更新分開列出")
expect(Facts.updates([],current:"27.3") == (nil,[]) ,"沒有更新")
let early = Date(timeIntervalSince1970:1), late = Date(timeIntervalSince1970:2)
expect(Facts.installed("27.3",[["displayName":"macOS 27.3","displayVersion":"27.3","date":early],["displayName":"XProtect","displayVersion":"27.3","date":late]]) == early,"安裝日期只看 macOS 項目")
expect(Facts.installed("27.3",[]) == nil,"沒有安裝紀錄時回報缺值")

// 真實讀取：每頁都有內容，機密欄位有標記
for page in Page.allCases where page != .live {
    let facts = Facts.load(page)
    expect(!facts.isEmpty && Set(facts.map(\.label)).count == facts.count && facts.count <= 10,"真實\(page.title)頁 \(facts.count) 列")
}
expect(Facts.machine().first { $0.label == "序號" }?.secret == true,"序號預設遮蔽")

// 從舊版高度升級
let area = CGRect(x:0,y:0,width:1470,height:923), size = CGSize(width:354,height:468)
expect(resized(CGRect(x:1094,y:457,width:354,height:444),to:size,within:area) == CGRect(x:1094,y:433,width:354,height:468),"放大時左上角不動")
expect(resized(CGRect(x:10,y:5,width:354,height:444),to:size,within:area).minY == 0,"靠近底部時不超出螢幕")
defaults.removePersistentDomain(forName:suite)
print("PASS")
