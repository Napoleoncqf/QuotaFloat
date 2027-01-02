import SwiftUI

struct Account {
    var limits = [Limit]()
    var issue: Issue?
    var busy = false
    var attempted = Date.distantPast
    var updated: Date?
    func stale(_ now: Date) -> Bool { issue != nil || (limits.first?.reset ?? .distantFuture) <= now }
}

@MainActor
final class Model: ObservableObject {
    @Published var rows: [Provider:Account] = [:]
    @Published var expanded = false
    @Published var detail: Provider?
    @Published var pinned = true
    @Published var hidden = Set<Provider>()
    @Published var interval = 5
    @Published var now = Date()
    var resize: () -> Void = {}
    var settings: () -> Void = {}

    var visible: [Provider] { Provider.allCases.filter { !hidden.contains($0) } }
    var compact: [Provider] {
        let ready = visible.filter { !(rows[$0]?.limits.isEmpty ?? true) }
        return ready.isEmpty ? visible : ready
    }
    var size: CGSize {
        if !expanded { return CGSize(width: CGFloat(47 + 69 * compact.count), height: 36) }
        let count = detail.flatMap { rows[$0]?.limits.count } ?? 0
        return CGSize(width: 370, height: CGFloat(77 + 44 * visible.count + 24 * count))
    }

    func toggle() {
        expanded.toggle()
        detail = nil
        UserDefaults.standard.set(expanded, forKey: "expanded")
        resize()
    }
    func refresh(force: Bool = true) {
        now = Date()
        for p in visible {
            let r = rows[p] ?? Account()
            let period = p == .cursor ? 30 : interval
            let reset = r.limits.first?.reset ?? .distantFuture
            if force || now.timeIntervalSince(r.attempted) >= Double(period * 60) || (reset <= now && reset > r.attempted) {
                request(p)
            }
        }
    }
    func select(_ p: Provider) {
        let row = rows[p] ?? Account()
        if row.issue != nil || row.limits.isEmpty {
            request(p, interactive: true)
        } else {
            detail = detail == p ? nil : p
            resize()
        }
    }
    func request(_ p: Provider, interactive: Bool = false) {
        var r = rows[p] ?? Account()
        guard !r.busy else { return }
        r.busy = true
        r.attempted = Date()
        rows[p] = r
        Task {
            do {
                if p == .cursor { r.limits = try await CursorSession.shared.query(interactive: interactive) }
                else { r.limits = try await Clients.query(p, interactive: interactive) }
                r.issue = nil
                r.updated = Date()
            } catch let issue as Issue { r.issue = issue }
              catch { r.issue = .network }
            r.busy = false
            rows[p] = r
            now = Date()
            resize()
        }
    }
}

private struct Handle: NSViewRepresentable {
    class DragView: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    }
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}
}

private struct Badge: View {
    let provider: Provider
    var body: some View {
        Group {
            switch provider {
            case .mini: Image(systemName: "waveform").foregroundStyle(.pink)
            case .agy: Image(systemName: "triangle.fill").foregroundStyle(LinearGradient(colors: [.red,.yellow,.green,.blue], startPoint: .top, endPoint: .bottom))
            case .kimi: Text("K").font(.system(size: 12, weight: .heavy)).foregroundColor(.white)
                    .frame(width: 17, height: 17).background(Color.black, in: RoundedRectangle(cornerRadius: 5))
            case .codex: Image(systemName: "hexagon").overlay(Image(systemName: "circle.hexagongrid").font(.system(size: 10)))
            case .cursor: Image(systemName: "cube.fill")
            case .claude: Image(systemName: "sun.max.fill").foregroundStyle(.orange)
            }
        }.font(.system(size: 16, weight: .semibold)).frame(width: 20, height: 20)
        .accessibilityLabel(provider.name)
    }
}

struct PanelView: View {
    @ObservedObject var model: Model
    var body: some View {
        Group {
            if model.expanded { panel } else { strip }
        }
        .frame(width: model.size.width, height: model.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: model.expanded ? 14 : 18))
        .overlay(RoundedRectangle(cornerRadius: model.expanded ? 14 : 18).strokeBorder(.primary.opacity(0.12)))
        .buttonStyle(.plain)
    }
    private var grip: some View {
        Image(systemName: "circle.grid.2x2.fill").font(.system(size: 10)).foregroundStyle(.tertiary)
            .frame(width: 16, height: 30).overlay(Handle()).help("拖动悬浮窗")
    }
    private var strip: some View {
        HStack(spacing: 0) {
            grip
            Button { model.toggle() } label: {
                HStack(spacing: 0) {
                    ForEach(model.compact) { p in
                        let row = model.rows[p] ?? Account()
                        HStack(spacing: 4) {
                            Badge(provider: p)
                            if let limit = row.limits.first {
                                Text(limit.percent).foregroundColor(tone(limit, row))
                                    .overlay(alignment:.topTrailing) {
                                        if row.stale(model.now) { Circle().fill(.orange).frame(width: 5,height: 5).offset(x: 3,y: -1) }
                                    }
                            } else { Text(row.busy ? "···" : "—").foregroundStyle(.secondary) }
                        }.frame(width: 69).help(hint(p, row))
                    }
                    Image(systemName: "chevron.up").font(.caption.bold()).foregroundStyle(.secondary).frame(width: 19)
                }.frame(height: 36).contentShape(Rectangle())
            }
        }.font(.system(size: 12,weight: .semibold).monospacedDigit())
    }
    private var panel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                grip
                Text("剩余额度").font(.system(size: 15,weight: .bold))
                if model.rows.values.contains(where: { $0.busy }) {
                    Text("刷新中…").font(.caption).foregroundStyle(.secondary)
                } else if let date = model.rows.values.compactMap(\.updated).max() {
                    Text(date, format: .dateTime.hour().minute()).font(.caption).foregroundStyle(.secondary)
                }
                Spacer().frame(minWidth: 1).overlay(Handle())
                Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }.help("立即刷新")
                Button {
                    model.pinned.toggle()
                    UserDefaults.standard.set(!model.pinned, forKey: "unpinned")
                    model.resize()
                } label: { Image(systemName: model.pinned ? "pin.fill" : "pin").foregroundColor(model.pinned ? .accentColor : .secondary) }.help("置顶")
                Button { model.toggle() } label: { Image(systemName: "chevron.down") }.help("收起")
            }.padding(.horizontal,14).frame(height:46).overlay(alignment:.bottom) { Divider() }
            ForEach(model.visible) { p in
                let r = model.rows[p] ?? Account()
                Button { model.select(p) } label: {
                    HStack(spacing: 7) {
                        Badge(provider: p)
                        Text(p.name).font(.system(size:p == .agy ? 11.5 : 13, weight:.semibold)).lineLimit(1)
                        Spacer(minLength: 1)
                        if let limit = r.limits.first {
                            Text(r.stale(model.now) ? "待更新" : limit.countdown(model.now))
                                .font(.caption).foregroundColor(r.stale(model.now) ? .orange : .secondary)
                            Capsule().fill(.secondary.opacity(0.18)).frame(width: 34,height: 5)
                                .overlay(alignment:.leading) {
                                    Capsule().fill(limit.left <= 20 ? Color.orange : Color.accentColor)
                                        .frame(width:34 * limit.left / 100,height:5)
                                }
                            Text(limit.percent).font(.system(size:13,weight:.semibold).monospacedDigit())
                                .foregroundColor(tone(limit,r)).frame(width:47,alignment:.trailing)
                        } else {
                            Text(r.busy ? "查询中…" : r.issue?.rawValue ?? "待刷新").font(.system(size:12))
                                .foregroundColor(r.issue == .connect || r.issue == .keychain ? .accentColor : .secondary)
                        }
                    }.padding(.horizontal,16).frame(height:44).contentShape(Rectangle())
                }.help(hint(p,r))
                if model.detail == p {
                    ForEach(r.limits.indices, id:\.self) { i in
                        let limit = r.limits[i]
                        HStack {
                            Text(limit.name)
                            Spacer()
                            Text(limit.percent).monospacedDigit()
                            if let t = limit.reset {
                                Text(t,format:.dateTime.month(.twoDigits).day(.twoDigits).hour().minute())
                                Text("重置")
                            }
                        }.font(.caption).foregroundStyle(.secondary).padding(.leading,44)
                        .padding(.trailing,16).frame(height:24).background(.primary.opacity(0.035))
                    }
                }
            }
            HStack {
                Text("每 \(model.interval) 分钟刷新")
                Spacer()
                Button { model.settings() } label: { Label("设置",systemImage:"slider.horizontal.3") }
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal,16)
            .frame(height:31).overlay(alignment:.top) { Divider() }
        }
    }
    private func tone(_ limit: Limit, _ row: Account) -> Color {
        if row.stale(model.now) { return .secondary }
        return limit.left <= 20 ? .orange : .primary
    }
    private func hint(_ provider: Provider, _ row: Account) -> String {
        var lines = [provider.name]
        if let issue = row.issue { lines.append(issue.rawValue + " · 点击账户重试") }
        if let latest = row.updated { lines.append("上次更新 " + latest.formatted(date:.omitted, time:.shortened)) }
        for item in row.limits { lines.append("\(item.name)  \(item.percent)  \(item.countdown(model.now))") }
        return lines.joined(separator:"\n")
    }
}
