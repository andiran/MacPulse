import Combine
import Foundation

/// 使用者暫時顯示的機密欄位，桌面面板與彈出面板分開記錄。
struct Reveal: Hashable {
    let label: String
    let popup: Bool
}

/// 取樣狀態與偏好。時間一律採單調時鐘（含睡眠時間），不受系統時鐘調整影響。
final class Monitor: ObservableObject {
    static let window: TimeInterval = 60
    static let diskInterval: TimeInterval = 15
    /// 兩次取樣相隔超過此秒數（睡眠、螢幕關閉），CPU 差值不再代表目前負載。
    static let staleGap: TimeInterval = 10
    static func now() -> TimeInterval { TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW))/1e9 }

    private let defaults: UserDefaults
    private let clock: () -> TimeInterval
    private let readTicks: () -> Ticks?
    private let readMemory: () -> Space?
    private let readPressure: () -> Pressure?
    private let readDisk: () -> Space?
    private var previous: Ticks?
    private var lastSample: TimeInterval
    private(set) var cpu: Double?
    private(set) var ram: Space?
    private(set) var pressure: Pressure?
    private(set) var disk: Space?
    private(set) var lastDisk: TimeInterval
    private(set) var history = [(TimeInterval,Double?,Double?)]()
    @Published var pinned: Bool { didSet { defaults.set(pinned,forKey:"pin") } }
    @Published var shown: Bool { didSet { defaults.set(!shown,forKey:"hidden") } }
    @Published var page: Page { didSet { defaults.set(page.rawValue,forKey:"page"); mask(popup:false) } }
    @Published var popupPage = Page.live { didSet { mask(popup:true) } }
    /// 只留在記憶體。換頁或看不到面板時清除，下次打開恢復遮蔽。
    @Published private(set) var revealed = Set<Reveal>()
    /// 桌面面板是否真的看得到（未隱藏、未被完全遮住）。
    var panelVisible = false { didSet { if !panelVisible { mask(popup:false) } else if !oldValue { objectWillChange.send() } } }
    var popupVisible = false { didSet { if !popupVisible { mask(popup:true) } else if !oldValue { objectWillChange.send() } } }

    init(defaults: UserDefaults = .standard, clock: @escaping () -> TimeInterval = Monitor.now,
         ticks: @escaping () -> Ticks? = Ticks.read, memory: @escaping () -> Space? = Space.memory,
         pressure: @escaping () -> Pressure? = Pressure.read,
         disk: @escaping () -> Space? = Space.disk) {
        self.defaults = defaults
        self.clock = clock
        readTicks = ticks
        readMemory = memory
        readPressure = pressure
        readDisk = disk
        let start = clock()
        previous = ticks()
        lastSample = start
        ram = memory()
        self.pressure = pressure()
        self.disk = disk()
        lastDisk = start
        pinned = defaults.bool(forKey:"pin")
        shown = !defaults.bool(forKey:"hidden")
        page = defaults.string(forKey:"page").flatMap(Page.init) ?? .live
    }
    func toggleReveal(_ label: String,popup: Bool) {
        revealed.formSymmetricDifference([Reveal(label:label,popup:popup)])
    }
    /// 沒有顯示中的欄位時不更動，避免多餘重畫。
    private func mask(popup: Bool) {
        if revealed.contains(where:{ $0.popup == popup }) { revealed = revealed.filter { $0.popup != popup } }
    }
    var visiblePages: Set<Page> {
        var pages = Set<Page>()
        if panelVisible { pages.insert(page) }
        if popupVisible { pages.insert(popupPage) }
        return pages
    }
    /// 永遠取樣以保持趨勢完整，只有看得到即時頁時才通知 SwiftUI 重畫。
    func refresh() {
        if visiblePages.contains(.live) { objectWillChange.send() }
        let now = clock()
        let current = readTicks()
        let stale = now-lastSample > Self.staleGap
        cpu = stale ? nil : previous.flatMap { current?.usage(from:$0) }
        previous = current
        lastSample = now
        ram = readMemory()
        pressure = readPressure()
        if now-lastDisk >= Self.diskInterval {
            disk = readDisk()
            lastDisk = now
        }
        history.removeAll { now-$0.0 > Self.window }
        history.append((now,cpu,ram?.ratio))
    }
}

/// 由左上角固定調整大小，超出可視範圍時移回。用於沿用舊版儲存的面板位置。
func resized(_ frame: CGRect,to size: CGSize,within area: CGRect) -> CGRect {
    let y = max(area.minY,min(frame.maxY,area.maxY)-size.height)
    return CGRect(x:frame.minX,y:y,width:size.width,height:size.height)
}
