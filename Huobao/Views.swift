import SwiftUI
import PhotosUI

struct ContentView: View {
    @EnvironmentObject var store: Store
    @State private var updateMsg = ""
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(PlayMode.allCases) { m in
                        NavigationLink { MachineView(mode: m) } label: {
                            Label("\(m.rawValue)机选", systemImage: m.icon)
                                .foregroundStyle(m.color)
                        }
                    }
                }
                Section {
                    NavigationLink { ScanView() } label: { Label("扫票识别保存", systemImage: "camera.fill") }
                    NavigationLink { ResultsView() } label: { Label("查看结果", systemImage: "medal.fill") }
                    NavigationLink { SchemesView() } label: {
                        HStack { Label("我的方案", systemImage: "doc.text.fill"); Spacer()
                            Text("\(store.schemes.count)").foregroundStyle(.secondary) }
                    }
                }
                Section {
                    Button("检查更新") { Task { updateMsg = await DataService.checkUpdate() } }
                    if !updateMsg.isEmpty { Text(updateMsg).font(.footnote).foregroundStyle(.secondary) }
                } footer: {
                    Text("活宝 iOS v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0") · 选号单不是正式彩票票据")
                }
            }
            .navigationTitle("⚽ 活宝")
        }
    }
}

// MARK: - 机选

struct MachineView: View {
    let mode: PlayMode
    @EnvironmentObject var store: Store
    @State private var issue = ""
    @State private var matches: [MatchItem] = []
    @State private var status = "正在同步对阵…"
    @State private var doubleCount = 2
    @State private var tripleCount = 0
    @State private var fieldCount = 3
    @State private var multiple = 1
    @State private var play = "胜平负"
    @State private var dan: Set<String> = []
    @State private var fixed: Set<String> = []   // 勾选固定场次: 非空只在勾选场次随机
    @State private var passSizes: Set<Int> = [3] // 过关方式多选(单场/2关..任意组合)
    @State private var scheme: Scheme?
    @State private var saved = false

    var body: some View {
        List {
            Section {
                Text(status).font(.footnote).foregroundStyle(.secondary)
                if mode.isTraditional {
                    Stepper("双选场次 \(doubleCount)", value: $doubleCount, in: 0...6)
                    Stepper("三选场次 \(tripleCount)", value: $tripleCount, in: 0...3)
                    Text("点场次号定胆（胆场单选锁定）").font(.footnote).foregroundStyle(.secondary)
                } else {
                    Picker("玩法", selection: $play) {
                        ForEach(playOptions(mode: mode), id: \.self) { Text($0) }
                    }
                    Stepper("场数 \(fieldCount)", value: $fieldCount,
                            in: 1...max(1, fixed.isEmpty ? maxMatches(mode: mode)
                                                         : min(maxMatches(mode: mode), fixed.count)))
                    Stepper("倍数 \(multiple)", value: $multiple, in: 1...50)
                    Text("过关方式（可多选）").font(.footnote).foregroundStyle(.secondary)
                    HStack {
                        ForEach(1...max(1, min(fieldCount, maxPass(mode: mode, play: play))), id: \.self) { k in
                            Button(k == 1 ? "单场" : "\(k)关") {
                                if passSizes.contains(k) {
                                    if passSizes.count > 1 { passSizes.remove(k) }
                                } else { passSizes.insert(k) }
                            }
                            .buttonStyle(.bordered)
                            .tint(passSizes.contains(k) ? .red : .gray)
                            .font(.caption)
                        }
                    }
                    Text(fixed.isEmpty ? "勾选固定场次（不勾=全部在售随机）"
                                       : "已勾选 \(fixed.count) 场，只在这 \(fixed.count) 场里随机")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button { generate() } label: {
                    Text("一键机选").frame(maxWidth: .infinity).font(.headline)
                }.buttonStyle(.borderedProminent).tint(mode.color)
            }
            if let s = scheme {
                Section("机选方案 · \(s.notes)注 \(s.amount)元") {
                    ForEach(s.picks) { p in
                        HStack {
                            Text(p.no).font(.caption).padding(4)
                                .background(mode.color.opacity(0.15)).clipShape(RoundedRectangle(cornerRadius: 6))
                            Text(p.match).lineLimit(1).minimumScaleFactor(0.6)
                            Spacer()
                            Text("\(p.play) \(p.selection)").bold().foregroundStyle(pickColor(p.selection))
                        }
                    }
                    Button(saved ? "已保存" : "保存方案") { store.add(s); saved = true }
                        .disabled(saved)
                    ShareSchemeButton(scheme: s)
                }
            }
            Section("对阵（\(matches.count)场）") {
                ForEach(matches) { m in
                    HStack {
                        if !mode.isTraditional {
                            Button {
                                if fixed.contains(m.id) { fixed.remove(m.id) } else { fixed.insert(m.id) }
                            } label: {
                                Image(systemName: fixed.contains(m.id) ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(fixed.contains(m.id) ? mode.color : .secondary)
                            }.buttonStyle(.plain)
                        }
                        Button(m.no) {
                            if dan.contains(m.no) { dan.remove(m.no) } else { dan.insert(m.no) }
                        }.font(.caption).foregroundStyle(dan.contains(m.no) ? .orange : mode.color)
                        Text(m.title).lineLimit(1).minimumScaleFactor(0.6)
                        if dan.contains(m.no) { Text("⭐胆").font(.caption) }
                        Spacer()
                        if !m.score.isEmpty { Text(m.score).bold() }
                    }
                }
            }
        }
        .navigationTitle("\(mode.rawValue)机选")
        .task { await load() }
        .refreshable { await load() }
    }

    func load() async {
        do {
            let r = mode.isTraditional ? try await DataService.traditional()
                                       : try await DataService.nowscore(mode: mode)
            issue = r.issue; matches = r.matches
            status = matches.isEmpty ? "没拉到对阵，下拉重试" :
                "\(issue.isEmpty ? "" : "第\(issue)期 · ")已同步\(matches.count)场"
        } catch {
            status = "同步失败：\(error.localizedDescription)，下拉重试"
        }
    }

    func generate() {
        saved = false
        if mode.isTraditional {
            let need = mode == .renjiu ? 9 : 14
            var pool = matches
            if pool.count < need {
                pool = (1...14).map { MatchItem(no: "\($0)场", home: "主队\($0)", away: "客队\($0)") }
                status = "对阵未同步，用占位队名机选，保存前请核对"
            }
            let chosen = mode == .renjiu ? Array(pool.shuffled().prefix(need)).sorted { (Int($0.no.filter(\.isNumber)) ?? 0) < (Int($1.no.filter(\.isNumber)) ?? 0) } : Array(pool.prefix(14))
            var idx = Array(chosen.indices).filter { !dan.contains(chosen[$0].no) }.shuffled()
            let doubles = Set(idx.prefix(doubleCount)); idx.removeFirst(min(doubleCount, idx.count))
            let triples = Set(idx.prefix(tripleCount))
            var notes = 1
            let picks = chosen.enumerated().map { i, m -> Pick in
                let opts = ["3", "1", "0"].shuffled()
                if triples.contains(i) { notes *= 3; return Pick(no: m.no, match: m.title, play: "胜平负", selection: "310") }
                if doubles.contains(i) { notes *= 2; return Pick(no: m.no, match: m.title, play: "胜平负", selection: opts.prefix(2).sorted().reversed().joined()) }
                return Pick(no: m.no, match: m.title, play: "胜平负", selection: opts[0])
            }
            scheme = Scheme(mode: mode, issue: issue, picks: picks, notes: notes, amount: notes * 2)
        } else {
            let allPool = matches.isEmpty
                ? (1...8).map { MatchItem(no: "\($0)", home: "主队\($0)", away: "客队\($0)") }
                : matches
            let pool = fixed.isEmpty ? allPool : allPool.filter { fixed.contains($0.id) }
            fieldCount = max(1, min(fieldCount, maxMatches(mode: mode), max(pool.count, 1)))
            let chosen = Array(pool.shuffled().prefix(fieldCount))
            let options: [String]
            switch play {
            case "让球": options = ["让胜", "让平", "让负"]
            case "比分": options = ["1:0", "2:0", "2:1", "1:1", "0:0", "0:1", "1:2", "0:2", "3:1"]
            case "进球数": options = ["0", "1", "2", "3", "4", "5", "6", "7+"]
            case "半全场": options = ["胜胜", "胜平", "胜负", "平胜", "平平", "平负", "负胜", "负平", "负负"]
            case "上下单双": options = ["上单", "上双", "下单", "下双"]
            case "混合": options = ["胜", "平", "负", "让胜", "让平", "让负"]
            default: options = ["胜", "平", "负"]
            }
            let sizes = passSizes.filter { $0 >= 1 && $0 <= min(fieldCount, maxPass(mode: mode, play: play)) }
            let useSizes = sizes.isEmpty ? [min(fieldCount, maxPass(mode: mode, play: play))] : Array(sizes)
            let pass = passType(fields: fieldCount, sizes: Set(useSizes))
            let notes = multiPassNotes(fields: fieldCount, sizes: Set(useSizes))
            scheme = Scheme(mode: mode, issue: issue,
                            picks: chosen.map { Pick(no: $0.no, match: $0.title, play: play, selection: options.randomElement()!) },
                            notes: notes, amount: notes * 2 * multiple, multiple: multiple, pass: pass)
        }
    }
}

// MARK: - 查看结果

struct ResultsView: View {
    @EnvironmentObject var store: Store
    @State private var mode: PlayMode = .jingcai
    @State private var issue = ""
    @State private var matches: [MatchItem] = []
    @State private var status = ""
    var body: some View {
        List {
            Picker("玩法", selection: $mode) {
                ForEach(PlayMode.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            if !status.isEmpty { Text(status).font(.footnote).foregroundStyle(.secondary) }
            Section("最近开奖结果\(issue.isEmpty ? "" : " · 第\(issue)期")") {
                ForEach(matches) { m in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(m.no) · \(m.league)").font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Text(m.title).lineLimit(1).minimumScaleFactor(0.6)
                            Spacer()
                            Text(m.score.isEmpty ? "未赛" : m.score).bold()
                            if !m.result310.isEmpty {
                                Text(m.result310).bold().foregroundStyle(pickColor(m.result310))
                            }
                        }
                    }
                }
            }
            Section("我的方案核对") {
                ForEach(store.schemes.filter { $0.mode == mode }) { s in
                    NavigationLink { SchemeDetail(scheme: s, matches: matches) } label: {
                        VStack(alignment: .leading) {
                            Text("\(s.source)方案 · \(s.summary)")
                            Text(checkText(s)).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                Button("清空\(mode.rawValue)方案", role: .destructive) { store.clear(mode: mode) }
            }
        }
        .navigationTitle("查看结果")
        .task(id: mode) { await load() }
        .refreshable { await load() }
    }
    func load() async {
        status = "正在拉取…"
        do {
            let r = mode.isTraditional ? try await DataService.traditional()
                                       : try await DataService.nowscore(mode: mode)
            issue = r.issue; matches = r.matches
            status = "已拉到\(matches.count)场，比分/彩果以数据源为准"
        } catch { status = "拉取失败：\(error.localizedDescription)" }
    }
    func checkText(_ s: Scheme) -> String {
        var hit = 0, done = 0
        for p in s.picks {
            guard let m = matches.first(where: { $0.no == p.no }), !m.result310.isEmpty else { continue }
            done += 1
            if p.selection.contains(m.result310) || p.selection == ["3": "胜", "1": "平", "0": "负"][m.result310] { hit += 1 }
        }
        if done == 0 { return "待核对" }
        let pending = s.picks.count - done
        // 全部核对完且全中: 徽章显中奖(iOS 无票面赔率精算, 金额以官方为准不编)
        if pending == 0, hit == done, done > 0 {
            return winBadgeText(win: true, pending: 0, prize: 0) + " · 命中 \(hit)/\(done)"
        }
        return "命中 \(hit)/\(done)（已出结果场次）"
    }
}

struct SchemeDetail: View {
    let scheme: Scheme
    var matches: [MatchItem] = []
    var body: some View {
        List {
            Section("\(scheme.mode.rawValue) · \(scheme.notes)注 \(scheme.amount)元") {
                ForEach(scheme.picks) { p in
                    HStack {
                        Text(p.no).font(.caption)
                        Text(p.match).lineLimit(1).minimumScaleFactor(0.6)
                        Spacer()
                        if let m = matches.first(where: { $0.no == p.no }), !m.score.isEmpty {
                            Text(m.score).foregroundStyle(.secondary)
                        }
                        Text("\(p.play) \(p.selection)").bold().foregroundStyle(pickColor(p.selection))
                    }
                }
            }
            if !scheme.rawText.isEmpty {
                Section("识别原文") { Text(scheme.rawText).font(.footnote).textSelection(.enabled) }
            }
            ShareSchemeButton(scheme: scheme)
        }.navigationTitle("方案对照")
    }
}

// MARK: - 我的方案 / 回收站

struct SchemesView: View {
    @EnvironmentObject var store: Store
    @State private var filter: PlayMode?
    var body: some View {
        List {
            Picker("玩法", selection: $filter) {
                Text("全部").tag(PlayMode?.none)
                ForEach(PlayMode.allCases) { Text($0.rawValue).tag(PlayMode?.some($0)) }
            }.pickerStyle(.segmented)
            NavigationLink { TrashView() } label: {
                Label("回收站（\(store.trash.count)）", systemImage: "trash")
            }
            ForEach(store.schemes.filter { filter == nil || $0.mode == filter }) { s in
                NavigationLink { SchemeDetail(scheme: s) } label: {
                    VStack(alignment: .leading) {
                        Text("\(s.mode.rawValue) · \(s.source)方案")
                        Text(s.summary).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .swipeActions { Button("删除", role: .destructive) { store.moveToTrash(s) } }
            }
            Button(filter == nil ? "清空全部方案" : "清空\(filter!.rawValue)方案", role: .destructive) {
                store.clear(mode: filter)
            }
        }.navigationTitle("我的方案")
    }
}

struct TrashView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        List {
            ForEach(store.trash) { s in
                HStack {
                    VStack(alignment: .leading) {
                        Text("\(s.mode.rawValue) · \(s.source)方案")
                        Text(s.summary).font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("恢复") { store.restore(s) }
                    Button("彻底删除", role: .destructive) { store.deleteForever(s) }
                }.font(.footnote)
            }
            if !store.trash.isEmpty {
                Button("清空回收站", role: .destructive) { store.emptyTrash() }
            }
        }.navigationTitle("回收站")
    }
}

// MARK: - 扫票

struct ScanView: View {
    @EnvironmentObject var store: Store
    @State private var item: PhotosPickerItem?
    @State private var text = ""
    @State private var scheme: Scheme?
    @State private var busy = false
    var body: some View {
        List {
            PhotosPicker(selection: $item, matching: .images) {
                Label("从相册选票面照片", systemImage: "photo.on.rectangle")
            }
            if busy { ProgressView("识别中…") }
            if let s = scheme {
                Section("识别结果（保存前请核对）") {
                    Text("玩法 \(s.mode.rawValue) · 期号 \(s.issue.isEmpty ? "未识别" : s.issue) · \(s.notes)注 \(s.amount)元")
                    ForEach(s.picks) { p in Text("\(p.no) \(p.selection)") }
                    Button("保存方案") { store.add(s); scheme = nil }
                }
            }
            if !text.isEmpty {
                Section("识别原文") { Text(text).font(.footnote).textSelection(.enabled) }
            }
        }
        .navigationTitle("扫票识别")
        .onChange(of: item) { new in
            guard let new else { return }
            busy = true
            Task {
                if let data = try? await new.loadTransferable(type: Data.self),
                   let img = UIImage(data: data) {
                    text = await OCRService.recognize(img)
                    scheme = OCRService.parseTicket(text)
                }
                busy = false
            }
        }
    }
}

// MARK: - 分享图

struct ShareCard: View {
    let scheme: Scheme
    var body: some View {
        VStack(spacing: 12) {
            Text("⚽ 活宝").font(.headline)
            Text("\(scheme.mode.rawValue) · \(scheme.pass.isEmpty ? "\(scheme.notes)注" : scheme.pass) · \(scheme.amount)元")
                .font(.title3).bold()
            ForEach(scheme.picks.prefix(14)) { p in
                HStack {
                    Text(p.no).font(.caption)
                    Text(p.match).lineLimit(1).minimumScaleFactor(0.6)
                    Spacer()
                    Text("\(p.play) \(p.selection)" + (p.odds.map { String(format: " @%.2f", $0) } ?? ""))
                        .bold()
                }.font(.footnote)
            }
            Text("选号单不是正式彩票票据").font(.caption2).opacity(0.8)
        }
        .padding(20).frame(width: 360)
        .background(LinearGradient(colors: [.indigo, .purple, .pink],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .foregroundStyle(.white)
    }
}

struct ShareSchemeButton: View {
    let scheme: Scheme
    @State private var showShare = false
    @State private var image: UIImage?
    var body: some View {
        Button {
            let renderer = ImageRenderer(content: ShareCard(scheme: scheme))
            renderer.scale = 3
            image = renderer.uiImage
            showShare = image != nil
        } label: { Label("分享图片", systemImage: "square.and.arrow.up") }
        .sheet(isPresented: $showShare) {
            if let image { ActivityView(items: [image]) }
        }
    }
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
