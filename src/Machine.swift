import CoreGraphics
import CoreWLAN
import Foundation
import IOKit
import IOKit.ps
import SystemConfiguration

enum Page: String, CaseIterable {
    case live, machine, system, battery, network, security
    var title: String {
        switch self {
        case .live: "即時"
        case .machine: "本機"
        case .system: "系統"
        case .battery: "電池"
        case .network: "網路"
        case .security: "安全"
        }
    }
    /// 資料過期秒數。只有該頁看得到時才會重讀。
    var interval: TimeInterval {
        switch self {
        case .live: .infinity
        case .system, .battery, .network, .security: 5
        case .machine: 60
        }
    }
    var settings: URL {
        let pane = switch self {
        case .live, .machine: "com.apple.SystemProfiler.AboutExtension"
        case .system: "com.apple.Software-Update-Settings.extension"
        case .battery: "com.apple.Battery-Settings.extension"
        case .network: "com.apple.Network-Settings.extension"
        case .security: "com.apple.settings.PrivacySecurity.extension"
        }
        return URL(string:"x-apple.systempreferences:\(pane)")!
    }
}

struct Fact: Equatable {
    let label: String
    let value: String?
    var secret = false
    var warn = false
    init(_ label: String,_ value: String?,secret: Bool = false,warn: Bool = false) {
        self.label = label
        self.value = value
        self.secret = secret
        self.warn = warn
    }
}

/// 依需要在背景讀取各頁資訊，結果只留在記憶體。
final class Machine: ObservableObject {
    @Published private(set) var facts = [Page:[Fact]]()
    private var loadedAt = [Page:TimeInterval]()
    private var loading = Set<Page>()
    private let clock: () -> TimeInterval
    private let load: (Page) -> [Fact]
    private let work: (@escaping () -> Void) -> Void
    private let deliver: (@escaping () -> Void) -> Void
    private static let queue = DispatchQueue(label:"MacPulse.machine",qos:.utility)

    init(clock: @escaping () -> TimeInterval = Monitor.now,load: @escaping (Page) -> [Fact] = Facts.load,
         work: @escaping (@escaping () -> Void) -> Void = { Machine.queue.async(execute:$0) },
         deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute:$0) }) {
        self.clock = clock
        self.load = load
        self.work = work
        self.deliver = deliver
    }
    /// opened：使用者剛打開或切到該頁，不沿用快取，只避免一秒內重複讀取。
    func refresh(_ page: Page,opened: Bool = false) {
        guard page != .live, !loading.contains(page) else { return }
        if let t = loadedAt[page], clock()-t < (opened ? 1 : page.interval) { return }
        loading.insert(page)
        work { [load,deliver] in
            let result = load(page)
            deliver { [weak self] in
                guard let self else { return }
                loading.remove(page)
                loadedAt[page] = clock()
                if facts[page] != result { facts[page] = result }
            }
        }
    }
}

enum Facts {
    static func load(_ page: Page) -> [Fact] {
        switch page {
        case .live: []
        case .machine: machine()
        case .system: system()
        case .battery: battery()
        case .network: network()
        case .security: security()
        }
    }

    // MARK: 本機
    static func machine() -> [Fact] {
        [
            Fact("型號",text(property("IODeviceTree:/product","product-name")) ?? text(sysctl:"hw.model")),
            Fact("機型識別碼",text(sysctl:"hw.model")),
            Fact("晶片",text(sysctl:"machdep.cpu.brand_string")),
            Fact("核心",cores()),
            Fact("記憶體",String(format:"%.0f GB",Double(ProcessInfo.processInfo.physicalMemory)/1073741824)),
            Fact("主螢幕",display()),
            Fact("電腦名稱",SCDynamicStoreCopyComputerName(nil,nil) as String?),
            Fact("序號",text(service("IOPlatformExpertDevice",kIOPlatformSerialNumberKey)),secret:true),
            Fact("已連續運行",uptime()),
        ]
    }
    static func cores() -> String? {
        let names = ["Performance":"效能","Efficiency":"節能","Super":"超級"]
        var parts = [String]()
        for level in 0..<(number(sysctl:"hw.nperflevels") ?? 0) {
            guard let n = number(sysctl:"hw.perflevel\(level).logicalcpu") else { continue }
            let name = text(sysctl:"hw.perflevel\(level).name") ?? ""
            parts.append("\(n) \(names[name] ?? name)")
        }
        guard !parts.isEmpty else { return nil }
        let gpu = (service("AGXAccelerator","gpu-core-count") as? NSNumber).map { " · GPU \($0) 核" } ?? ""
        return "CPU "+parts.joined(separator:" + ")+gpu
    }
    static func display() -> String? {
        let id = CGMainDisplayID()
        guard let mode = CGDisplayCopyDisplayMode(id) else { return nil }
        let options = [kCGDisplayShowDuplicateLowResolutionModes:true] as CFDictionary
        let modes = CGDisplayCopyAllDisplayModes(id,options) as? [CGDisplayMode] ?? []
        // kDisplayModeNativeFlag：面板的實際像素，而非縮放後的解析度。
        let native: CGDisplayMode = modes.first { $0.ioFlags & 0x0200_0000 != 0 } ?? mode
        let hz = mode.refreshRate > 0 ? String(format:" · %.0f Hz",mode.refreshRate) : ""
        return "\(native.pixelWidth) × \(native.pixelHeight)\(hz)"
    }
    static func uptime() -> String? {
        var boot = timeval(), size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime",&boot,&size,nil,0) == 0 else { return nil }
        return duration(minutes:Int(Date().timeIntervalSince1970-Double(boot.tv_sec))/60)
    }

    // MARK: 系統
    static func system() -> [Fact] {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let version = "\(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "")
        let plist = NSDictionary(contentsOfFile:"/Library/Preferences/com.apple.SoftwareUpdate.plist") as? [String:Any]
        let history = NSArray(contentsOfFile:"/Library/Receipts/InstallHistory.plist") as? [[String:Any]] ?? []
        // 未曾變更的項目不會寫入設定檔。
        func auto(_ keys: String...) -> Fact.State? {
            guard let plist else { return nil }
            let values = keys.compactMap { plist[$0] as? Bool }
            return values.isEmpty ? .unset : values.allSatisfy { $0 } ? .on : .off
        }
        // macOS 與其他軟體分開檢查，取較近的一次。
        let checked = ["LastSuccessfulDate","LastSuccessfulMSUScanDate"].compactMap { plist?[$0] as? Date }.max()
        let found = checked.map { _ in updates(plist?["RecommendedUpdates"] as? [[String:Any]] ?? [],current:version) }
        return [
            Fact("macOS 版本",version),
            Fact("組建編號",text(sysctl:"kern.osversion")),
            Fact("核心版本",text(sysctl:"kern.osrelease").map { "Darwin \($0)" }),
            Fact("此版本安裝於",installed(version,history).map(stamp)),
            Fact("macOS 更新",found.map { $0.macOS.map { "可更新至 \($0)" } ?? "沒有可用更新" },warn:found?.macOS != nil),
            Fact("其他軟體更新",found.map { $0.others.isEmpty ? "沒有可用更新" : $0.others.joined(separator:"、") }),
            Fact("上次檢查更新",checked.map(stamp)),
            Fact("自動下載更新",auto("AutomaticDownload")),
            Fact("自動安裝 macOS",auto("AutomaticallyInstallMacOSUpdates")),
            Fact("自動安裝安全更新",auto("CriticalUpdateInstall","ConfigDataInstall")),
        ]
    }
    /// 系統上次檢查時列出的更新。剛更新完、尚未重新檢查時，略過不高於目前版本的 macOS 項目。
    static func updates(_ list: [[String:Any]],current: String) -> (macOS: String?,others: [String]) {
        var macOS: String?, others = [String]()
        for item in list {
            let name = item["Display Name"] as? String ?? "未命名更新"
            guard name.hasPrefix("macOS "), let version = item["Display Version"] as? String else { others.append(name); continue }
            if version.compare(macOS ?? current,options:.numeric) == .orderedDescending { macOS = version }
        }
        return (macOS,others)
    }
    static func installed(_ version: String,_ history: [[String:Any]]) -> Date? {
        history.filter { ($0["displayName"] as? String)?.hasPrefix("macOS") == true && $0["displayVersion"] as? String == version }
            .compactMap { $0["date"] as? Date }.max()
    }

    // MARK: 電池
    static func battery() -> [Fact] {
        let info = ProcessInfo.processInfo
        let heat = switch info.thermalState {
        case .nominal: "正常"
        case .fair: "略高"
        case .serious: "偏高，效能可能降低"
        case .critical: "過高，效能受限"
        @unknown default: "未知"
        }
        let common = [
            Fact("低耗電模式",info.isLowPowerModeEnabled ? "開啟" : "關閉"),
            Fact("系統溫度狀態",heat,warn:info.thermalState == .serious || info.thermalState == .critical),
        ]
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef],
              let source = list.lazy.compactMap({ IOPSGetPowerSourceDescription(blob,$0)?.takeUnretainedValue() as? [String:Any] })
                .first(where:{ $0[kIOPSTypeKey] as? String == kIOPSInternalBatteryType })
        else { return [Fact("電池","這台 Mac 沒有內建電池")]+common }
        let raw = registry("AppleSmartBattery")
        let data = raw["BatteryData"] as? [String:Any] ?? [:]
        func value(_ key: String) -> Int? { ((raw[key] ?? data[key]) as? NSNumber)?.intValue }
        let plugged = source[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
        let charging = source[kIOPSIsChargingKey] as? Bool ?? false
        let charged = source[kIOPSIsChargedKey] as? Bool ?? false
        let level = source[kIOPSCurrentCapacityKey] as? Int
        let health = health(nominal:value("NominalChargeCapacity"),design:value("DesignCapacity"))
        let minutes = source[charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int
        let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String:Any]
        let watts = (adapter?[kIOPSPowerAdapterWattsKey] as? Int).map { "\($0) W" }
        // 正值為充電，負值為放電（毫瓦）。
        let power = (data["BatteryPower"] as? NSNumber).map { Double($0.int64Value)/1000 }
        return [
            Fact("電量",level.map { "\($0)%" },warn:(level ?? 100) <= 20 && !plugged),
            Fact("電源狀態",charged ? "已充飽" : charging ? "充電中" : plugged ? "已接電源，未充電" : "使用電池"),
            Fact(charging ? "充飽還需" : "預估可用",plugged && !charging ? "—" : minutes.map { $0 > 0 ? duration(minutes:$0) : "計算中" }),
            Fact("電池功率",power.map { String(format:"%.1f W",abs($0))+($0 < 0 ? " 放電" : $0 > 0 ? " 充電" : "") }),
            Fact("最大容量",health.map { "\($0)%" },warn:(health ?? 100) < 80),
            Fact("循環次數",value("CycleCount").map { "\($0) 次" }),
            Fact("變壓器",plugged ? watts ?? "已連接" : "未連接"),
        ]+common
    }
    static func health(nominal: Int?,design: Int?) -> Int? {
        guard let nominal, let design, nominal > 0, design > 0 else { return nil }
        return min(100,Int((Double(nominal)/Double(design)*100).rounded()))
    }

    // MARK: 網路
    static func network() -> [Fact] {
        guard let store = SCDynamicStoreCreate(nil,"MacPulse" as CFString,nil,nil) else { return [Fact("連線",String?.none)] }
        func state(_ key: String) -> [String:Any]? { SCDynamicStoreCopyValue(store,key as CFString) as? [String:Any] }
        let global = state("State:/Network/Global/IPv4") ?? state("State:/Network/Global/IPv6")
        guard let name = global?["PrimaryInterface"] as? String else { return [Fact("連線","未連線",warn:true)] }
        let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
        let kind = all.first { SCNetworkInterfaceGetBSDName($0) as String? == name }
            .flatMap { SCNetworkInterfaceGetLocalizedDisplayName($0) as String? }
        let dns = state("State:/Network/Global/DNS")?["ServerAddresses"] as? [String] ?? []
        let address = addresses(name)
        var rows = [
            Fact("連線",(kind ?? (name.hasPrefix("utun") ? "VPN" : "其他"))+"（\(name)）"),
            Fact("本機 IP",address.ip),
            Fact("路由器",global?["Router"] as? String ?? "—"),
            Fact("DNS",dns.first.map { dns.count > 1 ? "\($0) 等 \(dns.count) 組" : $0 }),
        ]
        // VPN 是虛擬介面，底層連線仍是 Wi-Fi，改讀已連線的 Wi-Fi 介面。有線網路則不顯示。
        let client = CWWiFiClient.shared()
        let hardware = all.compactMap { SCNetworkInterfaceGetBSDName($0) as String? }
        if let wifi = wifiName(primary:name,hardware:hardware,wifi:client.interface()?.interfaceName).flatMap({ client.interface(withName:$0) }),
           wifi.powerOn(), wifi.interfaceName == name || wifi.rssiValue() < 0 {
            let signal = wifi.rssiValue()
            rows += [
                Fact("Wi-Fi 速率",wifi.transmitRate() > 0 ? String(format:"%.0f Mbps",wifi.transmitRate()) : nil),
                Fact("Wi-Fi 頻道",wifi.wlanChannel().map(channel)),
                Fact("Wi-Fi 訊號",signal < 0 ? "\(signal) dBm（\(quality(signal))）" : nil,warn:signal < -75),
            ]
        }
        if let mac = address.mac { rows.append(Fact("MAC 位址",mac,secret:true)) }
        return rows
    }
    /// 要顯示哪個 Wi-Fi 介面：主要連線本身，或主要連線是虛擬介面（VPN）時的預設 Wi-Fi。
    static func wifiName(primary: String,hardware: [String],wifi: String?) -> String? {
        hardware.contains(primary) ? primary : wifi
    }
    static func quality(_ dbm: Int) -> String { dbm >= -60 ? "良好" : dbm >= -75 ? "普通" : "偏弱" }
    static func channel(_ c: CWChannel) -> String {
        let band = switch c.channelBand { case .band2GHz: " · 2.4 GHz"; case .band5GHz: " · 5 GHz"; case .band6GHz: " · 6 GHz"; default: "" }
        let width = switch c.channelWidth { case .width20MHz: " · 20 MHz"; case .width40MHz: " · 40 MHz"; case .width80MHz: " · 80 MHz"; case .width160MHz: " · 160 MHz"; default: "" }
        return "\(c.channelNumber)\(band)\(width)"
    }
    static func addresses(_ name: String) -> (ip: String?,mac: String?) {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return (nil,nil) }
        defer { freeifaddrs(head) }
        var v4: String?, v6: String?, mac: String?
        for p in sequence(first:head!,next:{ $0.pointee.ifa_next }) where String(cString:p.pointee.ifa_name) == name {
            guard let a = p.pointee.ifa_addr else { continue }
            switch Int32(a.pointee.sa_family) {
            case AF_INET, AF_INET6:
                var host = [CChar](repeating:0,count:Int(NI_MAXHOST))
                guard getnameinfo(a,socklen_t(a.pointee.sa_len),&host,socklen_t(host.count),nil,0,NI_NUMERICHOST) == 0 else { continue }
                let s = String(cString:host)
                if a.pointee.sa_family == UInt8(AF_INET) { v4 = v4 ?? s } else if !s.hasPrefix("fe80") { v6 = v6 ?? s }
            case AF_LINK:
                a.withMemoryRebound(to:sockaddr_dl.self,capacity:1) { link in
                    guard link.pointee.sdl_alen == 6 else { return }
                    let start = MemoryLayout<sockaddr_dl>.offset(of:\.sdl_data)!+Int(link.pointee.sdl_nlen)
                    let bytes = UnsafeRawPointer(link)
                    mac = (0..<6).map { String(format:"%02x",bytes.load(fromByteOffset:start+$0,as:UInt8.self)) }.joined(separator:":")
                }
            default: break
            }
        }
        return (v4 ?? v6,mac)
    }

    // MARK: 安全
    /// fdesetup 占安全頁大部分的讀取成本，而 FileVault 很少變動，單獨保留 60 秒。
    private static var vault: (time: TimeInterval,state: Fact.State?)?
    private static let vaultLock = NSLock()
    static func fileVault() -> Fact.State? {
        vaultLock.lock()
        defer { vaultLock.unlock() }
        if let v = vault, v.state != nil, Monitor.now()-v.time < 60 { return v.state }
        let state = onOff(run("/usr/bin/fdesetup","status"))
        vault = (Monitor.now(),state)
        return state
    }
    static func security() -> [Fact] {
        return [
            Fact("FileVault 加密",fileVault()),
            Fact("防火牆",onOff(run("/usr/libexec/ApplicationFirewall/socketfilterfw","--getglobalstate"))),
            Fact("系統完整性保護",onOff(run("/usr/bin/csrutil","status"))),
            Fact("Gatekeeper",onOff(run("/usr/sbin/spctl","--status"))),
            Fact("XProtect 版本",NSDictionary(contentsOfFile:"/Library/Apple/System/Library/CoreServices/XProtect.bundle/Contents/Info.plist")?["CFBundleShortVersionString"] as? String),
        ]
    }
    static func onOff(_ output: String?) -> Fact.State? {
        guard let s = output?.lowercased() else { return nil }
        if s.contains("disabled") || s.contains("is off") { return .off }
        if s.contains("enabled") || s.contains("is on") { return .on }
        return nil
    }

    // MARK: 工具
    static func duration(minutes: Int) -> String {
        let d = minutes/1440, h = minutes/60%24, m = minutes%60
        return d > 0 ? "\(d) 天 \(h) 小時" : h > 0 ? "\(h) 小時 \(m) 分" : "\(m) 分"
    }
    static func stamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier:"zh_TW")
        f.dateFormat = "yyyy/M/d HH:mm"
        return f.string(from:date)
    }
    static func run(_ path: String,_ arguments: String...) -> String? {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath:path)
        p.arguments = arguments
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let limit = DispatchWorkItem { p.terminate() }
        DispatchQueue.global().asyncAfter(deadline:.now()+3,execute:limit)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        limit.cancel()
        return String(data:data,encoding:.utf8)
    }
    static func text(sysctl name: String) -> String? {
        var size = 0
        guard sysctlbyname(name,nil,&size,nil,0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating:0,count:size)
        guard sysctlbyname(name,&buffer,&size,nil,0) == 0 else { return nil }
        return String(cString:buffer)
    }
    static func number(sysctl name: String) -> Int? {
        var value: Int32 = 0, size = MemoryLayout<Int32>.size
        return sysctlbyname(name,&value,&size,nil,0) == 0 ? Int(value) : nil
    }
    static func text(_ value: Any?) -> String? {
        if let s = value as? String { return s }
        return (value as? Data).map { String(decoding:$0.prefix { $0 != 0 },as:UTF8.self) }
    }
    static func property(_ path: String,_ key: String) -> Any? {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault,path)
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        return IORegistryEntryCreateCFProperty(entry,key as CFString,nil,0)?.takeRetainedValue()
    }
    static func service(_ name: String,_ key: String) -> Any? {
        let entry = IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching(name))
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        return IORegistryEntryCreateCFProperty(entry,key as CFString,nil,0)?.takeRetainedValue()
    }
    static func registry(_ name: String) -> [String:Any] {
        let entry = IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching(name))
        guard entry != 0 else { return [:] }
        defer { IOObjectRelease(entry) }
        var all: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(entry,&all,nil,0) == KERN_SUCCESS else { return [:] }
        return all?.takeRetainedValue() as? [String:Any] ?? [:]
    }
}

extension Fact {
    enum State { case on, off, unset }
    init(_ label: String,_ state: State?) {
        self.init(label,state.map { $0 == .on ? "開啟" : $0 == .off ? "關閉" : "系統預設" },warn:state == .off)
    }
}
