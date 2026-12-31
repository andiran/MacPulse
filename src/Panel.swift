import SwiftUI

let mint = Color(red:0.29, green:0.91, blue:0.76)
let lilac = Color(red:0.71, green:0.63, blue:1)
let gold = Color(red:1, green:0.74, blue:0.39)
let muted = Color(white:0.70)
let panelSize = NSSize(width:354,height:468)

struct Trend: View {
    let points: [(TimeInterval,Double?)]
    let tint: Color
    var body: some View {
        Canvas { ctx, size in
            let w = size.width-8, h = size.height-8
            for i in 0...2 {
                let y = 4+h*CGFloat(i)/2
                var line = Path()
                line.move(to:CGPoint(x:0,y:y))
                line.addLine(to:CGPoint(x:w+4,y:y))
                ctx.stroke(line,with:.color(.white.opacity(0.13)),style:StrokeStyle(lineWidth:1,dash:[3,4]))
            }
            guard let now = points.last?.0 else { return }
            var prior: CGPoint?
            for (time,value) in points {
                guard let v = value else { prior = nil; continue }
                let p = CGPoint(x:4+w*(1-(now-time)/Monitor.window), y:4+h*(1-v))
                if let a = prior, p.x-a.x < w/10 {
                    var segment = Path()
                    segment.move(to:a)
                    segment.addLine(to:p)
                    ctx.stroke(segment,with:.color(tint),style:StrokeStyle(lineWidth:2,lineCap:.round))
                    segment.addLine(to:CGPoint(x:p.x,y:h+4))
                    segment.addLine(to:CGPoint(x:a.x,y:h+4))
                    ctx.fill(segment,with:.linearGradient(Gradient(colors:[tint.opacity(0.38),tint.opacity(0.02)]),startPoint:.zero,endPoint:CGPoint(x:0,y:h+4)))
                }
                prior = p
                if time == now { ctx.fill(Path(ellipseIn:CGRect(x:p.x-3,y:p.y-3,width:6,height:6)),with:.color(tint)) }
            }
        }
    }
}
struct DragArea: NSViewRepresentable {
    final class Handle: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with:event) }
    }
    func makeNSView(context:Context) -> Handle { Handle() }
    func updateNSView(_ view:Handle,context:Context) {}
}
/// 一列資訊。點一下複製，機密內容預設遮蔽。
struct FactRow: View {
    let fact: Fact
    let revealed: Bool
    let toggle: () -> Void
    @State private var copied = false
    var shown: String {
        guard let v = fact.value else { return "無法讀取" }
        return fact.secret && !revealed ? "••••••••" : v
    }
    var body: some View {
        HStack(spacing:8) {
            Text(fact.label).foregroundStyle(muted)
            Spacer(minLength:8)
            if fact.warn { Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(gold).accessibilityLabel("請留意") }
            Button(action:copy) {
                Text(copied ? "已複製" : shown).lineLimit(1).truncationMode(.middle).monospacedDigit()
                    .foregroundStyle(copied ? mint : fact.warn ? gold : fact.value == nil ? muted : .white)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(fact.value == nil).help(fact.secret && !revealed ? "點一下複製" : shown)
            if fact.secret && fact.value != nil {
                Button(action:toggle) {
                    Image(systemName:revealed ? "eye.slash" : "eye").frame(width:18,height:18).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(muted).help(revealed ? "隱藏" : "顯示").accessibilityLabel(revealed ? "隱藏\(fact.label)" : "顯示\(fact.label)")
            }
        }.font(.system(size:12.5)).frame(maxHeight:34)
    }
    func copy() {
        guard let v = fact.value else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(v,forType:.string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline:.now()+1.2) { copied = false }
    }
}
struct FactList: View {
    let facts: [Fact]?
    let revealed: Set<String>
    let toggle: (String) -> Void
    var body: some View {
        VStack(spacing:0) {
            if let facts {
                ForEach(Array(facts.enumerated()),id:\.element.label) { i, fact in
                    if i > 0 { Rectangle().fill(.white.opacity(0.07)).frame(height:1) }
                    FactRow(fact:fact,revealed:revealed.contains(fact.label)) { toggle(fact.label) }
                }
            } else {
                Text("讀取中…").font(.system(size:12.5)).foregroundStyle(muted).frame(maxHeight:.infinity)
            }
            Spacer(minLength:0)
        }.padding(.horizontal,14).padding(.vertical,6).frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(.white.opacity(0.055),in:RoundedRectangle(cornerRadius:15))
    }
}
struct Panel: View {
    @ObservedObject var m: Monitor
    @ObservedObject var machine: Machine
    let popup: Bool
    let toggle, pin, options: () -> Void
    let select: (Page) -> Void
    var page: Page { popup ? m.popupPage : m.page }
    var tabs: some View {
        HStack(spacing:3) {
            ForEach(Page.allCases,id:\.self) { p in
                Button { select(p) } label: {
                    Text(p.title).font(.system(size:12.5,weight:p == page ? .semibold : .regular))
                        .foregroundStyle(p == page ? .white : muted)
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                        .background(.white.opacity(p == page ? 0.16 : 0),in:RoundedRectangle(cornerRadius:7))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(p == page ? .isSelected : [])
            }
        }.padding(3).frame(height:29).background(.white.opacity(0.055),in:RoundedRectangle(cornerRadius:10))
    }
    func control(_ symbol:String,_ hint:String,_ action:@escaping ()->Void) -> some View {
        Button(action:action) {
            Image(systemName:symbol).frame(width:26,height:26).contentShape(Rectangle())
        }.buttonStyle(.plain).help(hint).accessibilityLabel(hint)
    }
    func card(_ name:String,_ symbol:String,_ tint:Color,_ value:Double?,_ detail:String,_ index:Int,pressure:Pressure? = nil) -> some View {
        VStack(spacing:8) {
            HStack(spacing:7) {
                Image(systemName:symbol).foregroundStyle(tint)
                Text(name).font(.system(size:14,weight:.semibold))
                Spacer()
                Text(percent(value)).font(.system(size:23,weight:.semibold,design:.rounded)).monospacedDigit().foregroundStyle(tint)
            }
            if index == 2 {
                GeometryReader { g in
                    Capsule().fill(.white.opacity(0.12)).overlay(alignment:.leading) {
                        Capsule().fill(tint).frame(width:g.size.width*(value ?? 0))
                    }
                }.frame(height:9).padding(.vertical,3)
            } else {
                Trend(points:m.history.map { ($0.0,index == 0 ? $0.1 : $0.2) },tint:tint).frame(height:32)
            }
            HStack {
                Text(detail)
                if let pressure {
                    HStack(spacing:4) {
                        if pressure != .normal { Image(systemName:"exclamationmark.triangle.fill").accessibilityLabel("請留意") }
                        Text("壓力\(pressure.title)")
                    }.foregroundStyle(pressure == .normal ? muted : gold).padding(.leading,10)
                    .help("macOS 判定的記憶體壓力，比使用率更能反映記憶體是否吃緊")
                }
                Spacer()
                if index != 2 { Text("近 60 秒") }
            }.font(.system(size:12)).foregroundStyle(muted).monospacedDigit()
        }.padding(.horizontal,14).padding(.vertical,11)
        .background(.white.opacity(0.055),in:RoundedRectangle(cornerRadius:15))
        .accessibilityElement(children:.combine)
    }
    var body: some View {
        VStack(spacing:9) {
            HStack(spacing:4) {
                Image(systemName:"waveform.path.ecg").font(.title2).foregroundStyle(mint)
                Text("Mac 脈動").font(.system(size:17,weight:.bold))
                if popup { Spacer() } else { DragArea().frame(height:26).help("拖曳移動面板") }
                if popup {
                    control(m.shown ? "rectangle.slash" : "macwindow",m.shown ? "隱藏桌面面板" : "顯示桌面面板",toggle)
                } else {
                    control(m.pinned ? "pin.fill" : "pin",m.pinned ? "取消置頂" : "置頂",pin).foregroundStyle(m.pinned ? mint : .white)
                }
                control("ellipsis.circle","更多選項",options)
                if !popup { control("xmark","隱藏桌面面板",toggle) }
            }.padding(.horizontal,5).padding(.bottom,3)
            tabs
            if page == .live { live } else {
                FactList(facts:machine.facts[page],revealed:Set(m.revealed.filter { $0.popup == popup }.map(\.label))) { m.toggleReveal($0,popup:popup) }.id(page)
            }
            HStack(spacing:6) {
                if page == .live {
                    Circle().fill(mint).frame(width:6,height:6)
                    Text("系統 2 秒 · 磁碟 15 秒")
                } else {
                    Text("點一下內容即可複製")
                }
                Spacer()
                if page == .live {
                    Button("開啟活動監視器 ↗") {
                        NSWorkspace.shared.open(URL(fileURLWithPath:"/System/Applications/Utilities/Activity Monitor.app"))
                    }.buttonStyle(.plain)
                } else {
                    Button("開啟系統設定 ↗") { NSWorkspace.shared.open(page.settings) }.buttonStyle(.plain)
                }
            }.padding(.horizontal,6).padding(.top,3).font(.system(size:12)).foregroundStyle(muted)
        }.padding(14).frame(width:panelSize.width,height:panelSize.height,alignment:.top)
        .foregroundStyle(.white)
        .background(LinearGradient(colors:[Color(red:0.10,green:0.14,blue:0.18),Color(red:0.055,green:0.065,blue:0.095)],startPoint:.topLeading,endPoint:.bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius:21))
        .preferredColorScheme(.dark)
    }
    var live: some View {
        VStack(spacing:9) {
            card("CPU","cpu",mint,m.cpu,"\(ProcessInfo.processInfo.activeProcessorCount) 個邏輯核心",0)
            card("記憶體","memorychip",lilac,m.ram?.ratio,m.ram.map {
                String(format:"已用 %.1f / %.0f GB",$0.used/1073741824,$0.total/1073741824)
            } ?? "無法讀取",1,pressure:m.pressure)
            card("儲存空間","internaldrive",gold,m.disk?.ratio,m.disk.map {
                String(format:"已用 %.1f / %.1f GB     可用 %.1f GB",$0.used/1e9,$0.total/1e9,($0.total-$0.used)/1e9)
            } ?? "無法讀取",2)
        }
    }
}
