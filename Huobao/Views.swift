import SwiftUI
import PhotosUI
import UIKit

struct ContentView: View {
    @EnvironmentObject var store: Store
    @State private var updateMsg = ""
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(PlayMode.allCases) { m in
                        NavigationLink { MachineView(mode: m) } label: {
                            HStack(spacing: 12) {
                                // 第七版摆正图标: 渐变圆角方底, 任九大9无勾, 北单单字摆正不斜
                                ZStack {
                                    RoundedRectangle(cornerRadius: 10)
                                        .fill(LinearGradient(colors: m.iconGradient,
                                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                                    Text(m.homeIconText)
                                        .font(.system(size: m == .renjiu || m == .beidan ? 19 : 17, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                                .frame(width: 36, height: 36)
                                Text(m.rawValue).foregroundStyle(m.color)
                            }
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
    // 手动选单（与安卓 v1.52 同步）
    @State private var manual = false
    @State private var manualFilter = "混合过关"
    @State private var manualSel: [String: [String: Set<String>]] = [:]
    @State private var moreMatch: MatchItem? = nil   // 更多玩法弹窗(澳客式一页)
    @State private var moreSnapshot: [String: Set<String>]? = nil // 打开弹窗前本场选号, 取消回退
    @State private var moreConfirmed = false
    @State private var moreSnapshotMatch: MatchItem? = nil
    @State private var moreCollapsed: Set<String> = []  // 弹窗每节收缩状态
    @State private var manualPassSizes: Set<Int> = [2]
    @State private var manualMult = 1
    @State private var tradSel: [Int: Set<String>] = [:]
    @State private var tradMult = 1
    @State private var showManualDetail = false
    @State private var showPrizeEval = false
    @State private var collapsedGroups: Set<String> = []  // 日期/期号分组折叠
    @State private var manualSavedMsg = ""
    @State private var lastSavedScheme: Scheme? = nil  // 生成报号用
    @State private var showReport = false

    var body: some View {
        List {
            Section {
                Picker("", selection: $manual) {
                    Text("🎲 机选").tag(false)
                    Text("✋ 手动选单").tag(true)
                }.pickerStyle(.segmented)
                Text(status).font(.footnote).foregroundStyle(.secondary)
            }
            if manual {
                manualContent
            } else {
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
                            .tint(passSizes.contains(k) ? Color.red : Color.gray)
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
                    Button("🎟 生成报号") { lastSavedScheme = s; showReport = true }
                        .foregroundStyle(.red).bold()
                    ShareSchemeButton(scheme: s)
                }
            }
            if mode.isTraditional {
            Section("当期对阵（\(matches.count)场）· 点场次号定胆★") {
                ForEach(Array(matches.enumerated()), id: \.element.id) { i, m in
                    tradMachineCard(i, m)
                        .listRowInsets(EdgeInsets(top: 3, leading: 12, bottom: 3, trailing: 12))
                        .listRowSeparator(.hidden)
                }
            }
            } else {
                groupedSections(matches, manual: false)
            }
            }
        }
        .navigationTitle(manual ? "\(mode.homeIconText) \(mode.rawValue)手动选单" : "\(mode.homeIconText) \(mode.rawValue)机选")
        .safeAreaInset(edge: .bottom) { if manual { manualBar } }
        .sheet(isPresented: $showManualDetail) { manualDetailView }
        .sheet(isPresented: $showPrizeEval) { prizeEvalView }
        .sheet(item: $moreMatch, onDismiss: {
            if !moreConfirmed, let m = moreSnapshotMatch {
                manualSel[m.id] = (moreSnapshot?.isEmpty ?? true) ? nil : moreSnapshot
            }
            moreSnapshot = nil; moreSnapshotMatch = nil; moreConfirmed = false
        }) { m in morePlaysView(m) }
        .alert("方案已保存", isPresented: Binding(
            get: { !manualSavedMsg.isEmpty },
            set: { if !$0 { manualSavedMsg = "" } })) {
            if lastSavedScheme != nil {
                Button("🎟 生成报号") { manualSavedMsg = ""; showReport = true }
            }
            Button("知道了") { manualSavedMsg = "" }
        } message: { Text(manualSavedMsg) }
        .sheet(isPresented: $showReport) {
            if let s = lastSavedScheme { ReportView(scheme: s) }
        }
        .task { await load() }
        .refreshable { await load() }
    }


    // MARK: - 手动选单

    var onSaleMatches: [MatchItem] {
        if mode.isTraditional { return matches }
        let sale = matches.filter { $0.canSale }
        return sale.isEmpty ? matches : sale
    }
    func manualCount(_ m: MatchItem) -> Int {
        manualSel[m.id]?.values.reduce(0) { $0 + $1.count } ?? 0
    }
    func manualPlay(_ m: MatchItem) -> String {
        manualSel[m.id]?.first(where: { !$0.value.isEmpty })?.key ?? ""
    }
    var manualSelected: [MatchItem] { onSaleMatches.filter { manualCount($0) > 0 } }
    var manualMaxPass: Int {
        var limit = mode == .beidan ? 15 : 8
        for m in manualSelected { limit = min(limit, maxPass(mode: mode, play: manualPlay(m))) }
        return limit
    }
    var manualEffectiveSizes: Set<Int> {
        let n = manualSelected.count
        let limit = min(max(n, 1), manualMaxPass)
        let sizes = manualPassSizes.filter { $0 >= 1 && $0 <= limit }
        return sizes.isEmpty ? [min(2, limit)] : sizes
    }
    var manualNotesAmount: (Int, Int) {
        if mode.isTraditional {
            let sel = tradSel.values.filter { !$0.isEmpty }
            if sel.isEmpty { return (0, 0) }
            let notes = sel.reduce(1) { $0 * $1.count }
            return (notes, notes * 2 * tradMult)
        }
        let counts = manualSelected.map { manualCount($0) }
        if counts.isEmpty { return (0, 0) }
        let notes = calcPassNotes(sizes: manualEffectiveSizes, counts: counts)
        return (notes, notes * 2 * manualMult)
    }
    var manualPrize: Double {
        var best: [Double] = []
        for m in manualSelected {
            let play = manualPlay(m)
            let picks = manualSel[m.id]?[play] ?? []
            let odds = (m.plays[play] ?? []).filter { picks.contains($0.label) }
                .compactMap { Double($0.odds) }
            guard let b = odds.max() else { return -1 }
            best.append(b)
        }
        let na = manualNotesAmount
        return manualMaxPrize(mode: mode, sizes: manualEffectiveSizes,
                              bestOdds: best, notes: na.0, amount: na.1)
    }
    var manualError: String {
        if mode.isTraditional {
            let need = mode == .renjiu ? 9 : 14
            let n = tradSel.values.filter { !$0.isEmpty }.count
            if n != need { return "\(mode.rawValue)需选\(need)场，已选\(n)场" }
            let na = manualNotesAmount
            if na.0 > 10000 || na.1 > 20000 { return "单票\(na.0)注\(na.1)元超官方上限10000注/20000元" }
            return ""
        }
        let sel = manualSelected
        if sel.isEmpty { return "还没选场次，点选项选号" }
        if sel.count > maxMatches(mode: mode) {
            return mode == .beidan ? "已选\(sel.count)场，单票最多选\(maxMatches(mode: mode))场，请减场" : "已选\(sel.count)场，超官方上限\(maxMatches(mode: mode))场"
        }
        if mode == .beidan, Set(sel.map { manualPlay($0) }).count > 1 {
            return "北单一张票只能选一种玩法，请清空后重选"
        }
        if mode == .jingcai, manualEffectiveSizes.contains(1) {
            for m in sel where ["胜平负", "让球"].contains(manualPlay(m)) && !m.single {
                return "\(m.no)\(manualPlay(m))未标单关，不能选单场，请去掉单场或换玩法"
            }
        }
        let na = manualNotesAmount
        if na.1 > 6000 { return "单票\(na.1)元超官方上限6000元" }
        return ""
    }

    @ViewBuilder var manualContent: some View {
        if mode.isTraditional {
            Section("逐场点 3/1/0，可双选三选") {
                ForEach(Array(onSaleMatches.enumerated()), id: \.element.id) { i, m in
                    tradManualCard(i, m)
                        .listRowInsets(EdgeInsets(top: 3, leading: 12, bottom: 3, trailing: 12))
                        .listRowSeparator(.hidden)
                }
            }
        } else {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(manualTabs(mode: mode), id: \.self) { t in
                            Button(t) { manualFilter = t }
                                .font(.caption).bold()
                                .padding(.horizontal, 8).frame(height: 24)
                                .background(manualFilter == t ? mode.color : Color.gray.opacity(0.15))
                                .foregroundStyle(manualFilter == t ? Color.white : Color.secondary)
                                .clipShape(Capsule())
                        }
                    }
                }
            }
            Section { singleLegend }
            groupedSections(onSaleMatches, manual: true)
        }
    }


    // MARK: - 任九/胜负彩浅边框小卡（同步安卓 v1.72）

    /// 小卡边框色 rgb(203,213,225)
    var tradCardBorder: Color {
        Color(red: 203/255, green: 213/255, blue: 225/255)
    }

    /// 编号小圆 20pt：玩法色，胆金色带★；机选页点按定胆
    func tradNumChip(_ i: Int, isDan: Bool, tapDan: Bool, no: String) -> some View {
        Button {
            guard tapDan else { return }
            if dan.contains(no) { dan.remove(no) } else { dan.insert(no) }
        } label: {
            Text("\(i + 1)\(isDan ? "★" : "")")
                .font(.system(size: isDan ? 10 : 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(isDan ? Color(red: 234/255, green: 179/255, blue: 8/255)
                                  : mode.color)
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
    }

    /// 队名左右等宽居中、vs 正中 14pt，长队名缩字号不换行；
    /// 每队名字下面一行居中灰字11pt「联赛排名 · 全队身价」，都缺不占行（同步安卓 v1.73）
    func tradTeamsRow(_ m: MatchItem) -> some View {
        let hasInfo = !m.homeInfo.isEmpty || !m.awayInfo.isEmpty
        return HStack(alignment: .top, spacing: 0) {
            tradTeamCol(m.home, info: hasInfo ? m.homeInfo : nil)
            Text("vs").font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(width: 26).padding(.top, 2)
            tradTeamCol(m.away, info: hasInfo ? m.awayInfo : nil)
        }
    }

    func tradTeamCol(_ name: String, info: String?) -> some View {
        VStack(spacing: 2) {
            Text(name).font(.system(size: 14, weight: .bold))
                .lineLimit(1).minimumScaleFactor(0.6)
            if let info = info {
                Text(info).font(.system(size: 11)).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    /// 机选页对阵卡：小编号+队名行，下面一行居中灰色欧赔小字（全灰不标红）
    func tradMachineCard(_ i: Int, _ m: MatchItem) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 8) {
                tradNumChip(i, isDan: dan.contains(m.no), tapDan: true, no: m.no)
                tradTeamsRow(m)
                if !m.score.isEmpty { Text(m.score).font(.system(size: 13, weight: .bold)) }
            }
            Text(m.euroOddsLine)
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(.horizontal, 9).padding(.vertical, 7)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(tradCardBorder, lineWidth: 1))
    }

    /// 手动选单卡：队名行 + 3/1/0 三个等宽按钮（赔率小一号并进按钮），选中红底白字
    func tradManualCard(_ i: Int, _ m: MatchItem) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                tradNumChip(i, isDan: false, tapDan: false, no: m.no)
                tradTeamsRow(m)
            }
            HStack(spacing: 6) {
                ForEach(Array([("3", "胜"), ("1", "平"), ("0", "负")].enumerated()),
                        id: \.offset) { j, o in
                    let on = tradSel[i]?.contains(o.0) ?? false
                    Button {
                        var cur = tradSel[i] ?? []
                        if cur.contains(o.0) { cur.remove(o.0) } else {
                            if mode == .renjiu, cur.isEmpty,
                               tradSel.values.filter({ !$0.isEmpty }).count >= 9 {
                                manualSavedMsg = "任九选9场，已选满9场，先取消一场再选"
                                return
                            }
                            cur.insert(o.0)
                        }
                        tradSel[i] = cur.isEmpty ? nil : cur
                    } label: {
                        HStack(spacing: 3) {
                            Text("\(o.0) \(o.1)").font(.system(size: 13, weight: on ? .bold : .regular))
                            if m.euroOdds.count == 3 {
                                Text(String(format: "%.2f", m.euroOdds[j]))
                                    .font(.system(size: 11)).opacity(0.75)
                            }
                        }
                        .frame(maxWidth: .infinity).frame(height: 36)
                    }
                    .buttonStyle(.plain)
                    .background(on ? Color(red: 230/255, green: 57/255, blue: 70/255)
                                   : Color.white)
                    .foregroundStyle(on ? Color.white : Color.primary)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9)
                        .stroke(on ? Color.clear : tradCardBorder, lineWidth: 1))
                }
            }
        }
        .padding(.horizontal, 9).padding(.vertical, 7)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(tradCardBorder, lineWidth: 1))
    }

    // MARK: - 日期/期号分组折叠（借鉴澳客，与安卓 v1.53 同步）

    func groupedMatches(_ list: [MatchItem]) -> [(String, [MatchItem])] {
        var order: [String] = []
        var map: [String: [MatchItem]] = [:]
        for m in list {
            let k = matchGroupKey(mode: mode, no: m.no, time: m.time, issue: issue)
            if map[k] == nil { order.append(k) }
            map[k, default: []].append(m)
        }
        return order.map { ($0, map[$0] ?? []) }
    }

    @ViewBuilder
    func groupedSections(_ list: [MatchItem], manual: Bool) -> some View {
        ForEach(Array(groupedMatches(list).enumerated()), id: \.offset) { _, g in
            Section {
                if !collapsedGroups.contains(g.0) {
                    if manual {
                        ForEach(g.1) { m in manualCard(m) }
                    } else {
                        ForEach(g.1) { m in machineRow(m) }
                    }
                }
            } header: {
                let picked = g.1.filter {
                    manual ? manualCount($0) > 0 : fixed.contains($0.id)
                }.count
                Button {
                    if collapsedGroups.contains(g.0) { collapsedGroups.remove(g.0) }
                    else { collapsedGroups.insert(g.0) }
                } label: {
                    HStack {
                        Text(matchGroupLabel(mode: mode, key: g.0, count: g.1.count,
                                             firstNo: g.1.first?.no ?? "", issue: issue)
                             + (picked > 0 ? (manual ? " · 已选" : " · 已勾") + "\(picked)场" : ""))
                            .bold()
                        Spacer()
                        Text(collapsedGroups.contains(g.0) ? "展开 ▾" : "收起 ▴")
                    }
                    .frame(minHeight: 34)
                }
            }
        }
    }

    func machineRow(_ m: MatchItem) -> some View {
        HStack {
            Button {
                if fixed.contains(m.id) { fixed.remove(m.id) } else { fixed.insert(m.id) }
            } label: {
                Image(systemName: fixed.contains(m.id) ? "checkmark.square.fill" : "square")
                    .foregroundStyle(fixed.contains(m.id) ? mode.color : Color.secondary)
            }.buttonStyle(.plain)
            Text(fieldLabelDisplay(m.no, mode: mode)).font(.caption).padding(.horizontal, 5).padding(.vertical, 2)
                .background(mode.color).foregroundStyle(.white).clipShape(Capsule())
            if mode == .jingcai && m.single {
                Text("单").font(.caption)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(Color.red).foregroundStyle(.white).clipShape(Capsule())
            }
            VStack(alignment: .leading, spacing: 2) {
                tradTeamsRow(m)
                Text("\(m.league)\(m.time.isEmpty ? "" : " · \(m.time)")")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if !m.score.isEmpty { Text(m.score).bold() }
        }
    }

    // MARK: - 奖金评测（借鉴澳客）

    var manualOddsRange: ([Double], [Double])? {
        var mins: [Double] = [], maxs: [Double] = []
        for m in manualSelected {
            let play = manualPlay(m)
            let picks = manualSel[m.id]?[play] ?? []
            let odds = (m.plays[play] ?? []).filter { picks.contains($0.label) }
                .compactMap { Double($0.odds) }
            guard let lo = odds.min(), let hi = odds.max() else { return nil }
            mins.append(lo); maxs.append(hi)
        }
        return (mins, maxs)
    }

    var prizeEvalView: some View {
        NavigationStack {
            List {
                if manualSelected.isEmpty {
                    Text("还没选号，先选场次再评测")
                } else if let range = manualOddsRange {
                    Text(mode == .beidan
                         ? "北单奖金按固定奖金的65%计算，单注最高奖金限额500万元"
                         : "单场投注，单注最高奖金限额10万元；2场和3场过关投注，单注最高奖金限额20万元。4场和5场过关投注，单注最高奖金限额50万元。6场和6场以上过关投注，单注最高奖金限额100万元")
                        .font(.footnote).foregroundStyle(.secondary)
                    HStack {
                        Text("命中场次").bold().frame(maxWidth: .infinity, alignment: .leading)
                        Text("最小奖金").bold().frame(maxWidth: .infinity)
                        Text("~").frame(width: 20)
                        Text("最大奖金").bold().frame(maxWidth: .infinity)
                    }
                    ForEach(prizeEvalRows(mode: mode, sizes: manualEffectiveSizes,
                                          minOdds: range.0, maxOdds: range.1,
                                          base: 2.0 * Double(manualMult))) { r in
                        HStack {
                            Text("\(r.hits)").frame(maxWidth: .infinity, alignment: .leading)
                            Text(String(format: "%.2f", r.lo)).bold().foregroundStyle(.red)
                                .frame(maxWidth: .infinity)
                            Text("~").frame(width: 20)
                            Text(String(format: "%.2f", r.hi)).bold().foregroundStyle(.red)
                                .frame(maxWidth: .infinity)
                        }
                        .frame(minHeight: 44)
                    }
                    let na = manualNotesAmount
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(passType(fields: manualSelected.count, sizes: manualEffectiveSizes)) · \(manualMult)倍 · \(na.0)注")
                        Text("金额：\(na.1)元")
                        if manualPrize > 0 {
                            Text("最高奖：\(String(format: "%.2f", manualPrize))元")
                        }
                    }
                } else {
                    Text("赔率未同步，无法评测奖金，以票面为准")
                }
            }
            .navigationTitle("奖金评测")
            .toolbar { Button("知道了") { showPrizeEval = false } }
        }
    }

    func manualCard(_ m: MatchItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text(fieldLabelDisplay(m.no, mode: mode)).font(.caption).padding(.horizontal, 5).padding(.vertical, 2)
                    .background(mode.color).foregroundStyle(.white).clipShape(Capsule())
                if mode == .jingcai && m.single {
                    Text("单").font(.caption)
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(Color.red).foregroundStyle(.white)
                        .clipShape(Capsule())
                }
                Text("\(m.league)\(m.time.isEmpty ? "" : " · \(m.time)")")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                let cnt = manualCount(m)
                Text(cnt > 0 ? "已选\(cnt)项" : "未选").font(.caption)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(cnt > 0 ? Color.red : Color.gray.opacity(0.6))
                    .foregroundStyle(.white).clipShape(Capsule())
            }
            tradTeamsRow(m)
            if manualFilter == "混合过关" {
                HStack(alignment: .top, spacing: 4) {
                    VStack(alignment: .leading, spacing: 3) {
                        if m.plays["胜平负"] != nil {
                            manualPlaySection(m, play: "胜平负", rowLabel: "0")
                        }
                        if m.plays["让球"] != nil {
                            manualPlaySection(m, play: "让球",
                                              rowLabel: "\(m.handicap > 0 ? "+" : "")\(m.handicap)")
                        }
                    }
                    Button("更\n多\n玩\n法") {
                        moreSnapshot = manualSel[m.id]
                        moreSnapshotMatch = m
                        moreConfirmed = false
                        moreCollapsed = []
                        moreMatch = m
                    }
                    .font(.caption2).foregroundStyle(mode.color)
                    .frame(width: 38).frame(maxHeight: .infinity)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.gray.opacity(0.3)))
                }
            } else {
                manualPlaySection(m, play: manualFilter)
            }
        }
        .padding(7)
        .background(Color.gray.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // 更多玩法弹窗(澳客式一页): 顶部胜平负/让球两行, 下面比分/总进球/半全场
    // (北单再加上下单双)一页; 每节标题右红色已选n, 点标题收缩展开;
    // 底部确定(左红宽)保留/取消(右)回退, 下滑关闭同取消
    func dialogSectionHeader(_ title: String, selected: Int, key: String) -> some View {
        Button {
            if moreCollapsed.contains(key) { moreCollapsed.remove(key) }
            else { moreCollapsed.insert(key) }
        } label: {
            HStack {
                Text(title).bold().foregroundStyle(.primary)
                Spacer()
                if selected > 0 {
                    Text("已选\(selected)").foregroundStyle(.red)
                }
                Text(moreCollapsed.contains(key) ? "▼" : "▲")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(width: 28)
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    func morePlaysView(_ m: MatchItem) -> some View {
        VStack(spacing: 6) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 0) {
                        Text(m.home).bold().frame(maxWidth: .infinity, alignment: .center)
                            .lineLimit(1).minimumScaleFactor(0.6)
                        Text("vs").font(.caption).foregroundStyle(.secondary).frame(width: 30)
                        Text(m.away).bold().frame(maxWidth: .infinity, alignment: .center)
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                    Text("\(fieldLabelDisplay(m.no, mode: mode)) · \(m.league)\(m.time.isEmpty ? "" : " · \(m.time)") · 更多玩法")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button("✕") { moreMatch = nil }
                    .font(.headline).foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
            }
            singleLegend
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if m.plays["胜平负"] != nil || m.plays["让球"] != nil {
                        dialogSectionHeader("胜平负",
                            selected: (manualSel[m.id]?["胜平负"]?.count ?? 0)
                                + (manualSel[m.id]?["让球"]?.count ?? 0),
                            key: "胜平负")
                        if !moreCollapsed.contains("胜平负") {
                            if m.plays["胜平负"] != nil {
                                manualPlaySection(m, play: "胜平负", rowLabel: "0")
                            }
                            if m.plays["让球"] != nil {
                                manualPlaySection(m, play: "让球",
                                    rowLabel: "\(m.handicap > 0 ? "+" : "")\(m.handicap)")
                            }
                        }
                    }
                    ForEach(mode == .beidan
                            ? ["比分", "进球数", "半全场", "上下单双"]
                            : ["比分", "进球数", "半全场"], id: \.self) { pl in
                        dialogSectionHeader(manualSectionTitle(m, pl),
                            selected: manualSel[m.id]?[pl]?.count ?? 0, key: pl)
                        if !moreCollapsed.contains(pl) {
                            manualPlaySection(m, play: pl, hideTitle: true)
                        }
                    }
                }.padding(.bottom, 6)
            }
            HStack(spacing: 8) {
                Button("确定") { moreConfirmed = true; moreMatch = nil }
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .background(Color.red).foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12)).bold()
                Button("取消") { moreMatch = nil }
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .background(Color.white)
                    .foregroundStyle(Color(red: 0.07, green: 0.18, blue: 0.32))
                    .clipShape(RoundedRectangle(cornerRadius: 12)).bold()
                    .overlay(RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.gray.opacity(0.35)))
            }
        }
        .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 10)
        .presentationDetents([.large])
    }

    // 官方红蓝框: 红框=可买单关, 蓝框=禁止单关(只能串关)。
    // 竞彩比分/总进球/半全场每场可单关恒红; 胜平负/让球仅官方标「单」场次红, 没标蓝;
    // 北单全部玩法可单关恒红。
    func singleStrokeColor(_ m: MatchItem, play: String) -> Color {
        if mode == .beidan { return .red }
        if ["比分", "进球数", "半全场"].contains(play) { return .red }
        return m.single ? .red : Color(red: 0.15, green: 0.39, blue: 0.92)
    }

    var singleLegend: some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 4).stroke(Color.red)
                .frame(width: 18, height: 12)
            Text("红框可买单关").font(.caption2).foregroundStyle(.secondary)
            RoundedRectangle(cornerRadius: 4)
                .stroke(Color(red: 0.15, green: 0.39, blue: 0.92))
                .frame(width: 18, height: 12).padding(.leading, 10)
            Text("蓝框禁止单关（只能串关）").font(.caption2).foregroundStyle(.secondary)
            Spacer()
        }
    }

    func manualSectionTitle(_ m: MatchItem, _ play: String) -> String {
        if play == "让球" || (play == "胜平负" && mode == .beidan && m.handicap != 0) {
            return "让球胜平负（\(m.handicap > 0 ? "+" : "")\(m.handicap)）"
        }
        if play == "进球数" { return "总进球" }
        return play
    }

    func manualPlaySection(_ m: MatchItem, play: String,
                           rowLabel: String? = nil,
                           hideTitle: Bool = false) -> some View {
        HStack(alignment: .center, spacing: 3) {
            if let rowLabel {
                Text(rowLabel).font(.caption)
                    .foregroundStyle(rowLabel == "0" ? Color.secondary : Color.red)
                    .frame(width: 24)
            }
            VStack(alignment: .leading, spacing: 3) {
            if rowLabel == nil && !hideTitle {
                Text(manualSectionTitle(m, play)).font(.caption).bold()
                    .foregroundStyle(.secondary)
            }
            if let raw = m.plays[play], !raw.isEmpty {
                let order = confirmOptions(play: play, mode: mode)
                let opts = order.compactMap { o in raw.first { $0.label == o } }
                    + raw.filter { !order.contains($0.label) }
                // 半全场官方九宫格按半场分行, opts已按confirmOptions官方序,不按全场结果分组
                let groups: [(String, [OddsOption])] = play == "比分"
                    ? [("主胜比分", opts.filter { scoreGroup($0.label) == 0 }),
                       ("平局比分", opts.filter { scoreGroup($0.label) == 1 }),
                       ("客胜比分", opts.filter { scoreGroup($0.label) == 2 })]
                        .filter { !$0.1.isEmpty }
                    : [("", opts)]
                ForEach(groups, id: \.0) { g in
                    if !g.0.isEmpty {
                        Text(g.0).font(.caption2).bold().foregroundStyle(.secondary)
                    }
                    let perRow = play == "比分" ? 5 : play == "进球数" ? 4
                        : play == "上下单双" ? 2 : 3
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4),
                                             count: perRow), spacing: 4) {
                        ForEach(g.1, id: \.label) { opt in
                            let on = manualSel[m.id]?[play]?.contains(opt.label) ?? false
                            let disp = play == "胜平负" && opt.label == "胜" ? "主胜"
                                : play == "胜平负" && opt.label == "负" ? "主负"
                                : play == "半全场" && opt.label.count == 2
                                    ? opt.label.map(String.init).joined(separator: "/")
                                    : opt.label
                            Button {
                                toggleManual(m, play: play, label: opt.label)
                            } label: {
                                VStack(spacing: 0) {
                                    Text(disp).bold().font(.caption)
                                    if !opt.odds.isEmpty { Text(opt.odds).font(.caption2) }
                                }.frame(maxWidth: .infinity, minHeight: 34)
                            }
                            .buttonStyle(.plain)
                            .background(on ? Color.red : Color.white)
                            .foregroundStyle(on ? Color.white : Color.primary)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10)
                                .stroke(singleStrokeColor(m, play: play)))
                        }
                    }
                }
            } else {
                Text("该玩法未开售/赔率未同步").font(.caption).foregroundStyle(.secondary)
            }
            }
        }
    }

    func scoreGroup(_ label: String) -> Int {
        if label == "胜其他" { return 0 }
        if label == "平其他" { return 1 }
        if label == "负其他" { return 2 }
        let p = label.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2 else { return 1 }
        return p[0] > p[1] ? 0 : p[0] == p[1] ? 1 : 2
    }

    func toggleManual(_ m: MatchItem, play: String, label: String) {
        var map = manualSel[m.id] ?? [:]
        var cur = map[play] ?? []
        if cur.contains(label) {
            cur.remove(label)
        } else {
            // 官方混合过关每场只选一种玩法
            for k in map.keys where k != play { map[k] = [] }
            cur.insert(label)
        }
        map[play] = cur
        map = map.filter { !$0.value.isEmpty }
        manualSel[m.id] = map.isEmpty ? nil : map
    }

    var manualBar: some View {
        let na = manualNotesAmount
        let n = mode.isTraditional
            ? tradSel.values.filter { !$0.isEmpty }.count : manualSelected.count
        let err = manualError
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text("\(n) 已选").padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.red).foregroundStyle(.white).clipShape(Capsule())
                Text("\(na.0)注 \(na.1)元" + (!mode.isTraditional && manualPrize > 0
                     ? " · 最高奖\(String(format: "%.2f", manualPrize))元"
                     : !mode.isTraditional && n > 0 ? " · 赔率未同步" : ""))
                    .bold().font(.callout).lineLimit(1).minimumScaleFactor(0.7)
                Spacer()
                if !mode.isTraditional {
                    HStack(spacing: 8) {
                        Button("明细 ›") { showManualDetail = true }
                            .font(.caption)
                        Button("奖金评测 ›") { showPrizeEval = true }
                            .font(.caption).foregroundStyle(.yellow)
                    }
                }
            }
            if !mode.isTraditional {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(1...min(max(n, 1), manualMaxPass), id: \.self) { k in
                            let on = manualEffectiveSizes.contains(k)
                            Button(k == 1 ? "单场" : "\(k)关") {
                                var sizes = manualEffectiveSizes
                                if sizes.contains(k) {
                                    if sizes.count > 1 { sizes.remove(k) }
                                } else { sizes.insert(k) }
                                manualPassSizes = sizes
                            }
                            .frame(width: 54, height: 34)
                            .background(on ? Color.red : Color.white)
                            .foregroundStyle(on ? Color.white : Color(red: 0.07, green: 0.18, blue: 0.32))
                            .clipShape(RoundedRectangle(cornerRadius: 10)).bold()
                        }
                    }
                }
            }
            if !err.isEmpty, n > 0 {
                Text("⚠️ \(err)").font(.caption).bold().foregroundStyle(.yellow)
            }
            HStack(spacing: 8) {
                Text("倍数")
                Stepper("", value: mode.isTraditional ? $tradMult : $manualMult,
                        in: 1...(mode.isTraditional ? 99 : 50)).labelsHidden()
                Text("\(mode.isTraditional ? tradMult : manualMult)").bold()
                    .frame(minWidth: 28)
                Button("清空") {
                    if mode.isTraditional { tradSel = [:] } else { manualSel = [:] }
                }
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(Color.white)
                .foregroundStyle(Color(red: 0.07, green: 0.18, blue: 0.32))
                .clipShape(RoundedRectangle(cornerRadius: 12)).bold()
                Button("确定") { confirmManual() }
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(err.isEmpty ? Color.red : Color.gray)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12)).bold()
                    .disabled(!err.isEmpty)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Color(red: 0.07, green: 0.18, blue: 0.32))
        .foregroundStyle(.white)
    }

    var manualDetailView: some View {
        NavigationStack {
            List {
                ForEach(manualSelected) { m in
                    let play = manualPlay(m)
                    let picks = (manualSel[m.id]?[play] ?? [])
                        .sorted { confirmOptions(play: play, mode: mode)
                            .firstIndex(of: $0) ?? 99
                            < confirmOptions(play: play, mode: mode)
                            .firstIndex(of: $1) ?? 99 }
                    VStack(alignment: .leading) {
                        Text("\(m.no) \(m.title)").bold().lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Text("\(manualSectionTitle(m, play))：\(picks.joined(separator: "/"))")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                let na = manualNotesAmount
                Text("\(passType(fields: manualSelected.count, sizes: manualEffectiveSizes)) · \(manualMult)倍 · \(na.0)注 \(na.1)元")
                    .bold()
                if manualPrize > 0 {
                    Text("理论最高奖金约\(String(format: "%.2f", manualPrize))元")
                }
            }
            .navigationTitle("选单明细")
            .toolbar { Button("知道了") { showManualDetail = false } }
        }
    }

    func confirmManual() {
        let err = manualError
        guard err.isEmpty else { manualSavedMsg = err; return }
        let na = manualNotesAmount
        if mode.isTraditional {
            let picks = tradSel.keys.sorted().compactMap { i -> Pick? in
                guard i < onSaleMatches.count, let sel = tradSel[i], !sel.isEmpty
                else { return nil }
                let code = ["3", "1", "0"].filter { sel.contains($0) }.joined()
                return Pick(no: onSaleMatches[i].no, match: onSaleMatches[i].title,
                            play: "胜平负", selection: code)
            }
            let s = Scheme(mode: mode, issue: issue, picks: picks, notes: na.0,
                           amount: na.1, multiple: tradMult, source: "手动")
            store.add(s)
            lastSavedScheme = s
            manualSavedMsg = "\(mode.rawValue) · \(na.0)注 \(na.1)元，已存到我的方案"
        } else {
            let picks = manualSelected.map { m -> Pick in
                let play = manualPlay(m)
                let sel = manualSel[m.id]?[play] ?? []
                let order = confirmOptions(play: play, mode: mode)
                let ordered = order.filter { sel.contains($0) }
                    + sel.filter { !order.contains($0) }.sorted()
                let odds = ordered.count == 1
                    ? (m.plays[play] ?? []).first { $0.label == ordered[0] }
                        .flatMap { Double($0.odds) } : nil
                return Pick(no: m.no, match: m.title,
                            play: manualSectionTitle(m, play),
                            selection: ordered.joined(separator: "/"), odds: odds)
            }
            let s = Scheme(mode: mode, issue: issue, picks: picks, notes: na.0,
                           amount: na.1, multiple: manualMult,
                           pass: passType(fields: picks.count,
                                          sizes: manualEffectiveSizes),
                           source: "手动")
            store.add(s)
            lastSavedScheme = s
            manualSavedMsg = "\(mode.rawValue) · \(s.pass) · \(na.0)注 \(na.1)元，已存到我的方案"
        }
    }

    func load() async {
        do {
            let r = mode.isTraditional ? try await DataService.traditional()
                                       : try await DataService.nowscore(mode: mode)
            issue = r.issue; matches = r.matches
            status = matches.isEmpty ? "没拉到对阵，下拉重试" :
                "\(issue.isEmpty ? "" : "第\(issue)期 · ")已同步\(matches.count)场"
            // 任九/胜负彩欧赔单独拉（500），按场次顺序对齐；拉不到不挡对阵，
            // 用同期本地缓存兜底，都没有就显示欧赔未同步（同步安卓 v1.72）
            if mode.isTraditional, !matches.isEmpty {
                var odds = await DataService.euroOdds()
                var ok = odds.filter { $0.count == 3 }.count
                if ok > 0 {
                    DataService.saveEuroOdds(issue: issue, odds: odds)
                } else {
                    odds = DataService.loadEuroOdds(issue: issue)
                    ok = odds.filter { $0.count == 3 }.count
                }
                if ok > 0 {
                    for i in matches.indices where i < odds.count && odds[i].count == 3 {
                        matches[i].euroOdds = odds[i]
                    }
                    status += " · 欧赔已同步\(ok)场（欧洲平均赔率）"
                }
                // 联赛排名+全队身价单独拉，拉不到不挡对阵，同期缓存兜底（同步安卓 v1.73）
                var info = await DataService.teamInfo(matches: matches)
                var infoOk = info.filter { $0.count == 2 && (!$0[0].isEmpty || !$0[1].isEmpty) }.count
                if infoOk > 0 {
                    DataService.saveTeamInfo(issue: issue, info: info)
                } else {
                    info = DataService.loadTeamInfo(issue: issue)
                    infoOk = info.filter { $0.count == 2 && (!$0[0].isEmpty || !$0[1].isEmpty) }.count
                }
                if infoOk > 0 {
                    for i in matches.indices where i < info.count && info[i].count == 2 {
                        matches[i].homeInfo = info[i][0]
                        matches[i].awayInfo = info[i][1]
                    }
                    status += " · 排名身价已同步\(infoOk)场（身价\(info.filter { $0.count == 2 && ($0[0].contains("€") || $0[1].contains("€")) }.count)场）"
                } else {
                    status += " · 排名身价未同步：\(DataService.lastTeamInfoDiag)"
                }
            }
            // 竞彩/北单排名+身价（转会市场联赛页，按联赛缓存；同步安卓 v1.73）
            if !mode.isTraditional, !matches.isEmpty {
                let info = await DataService.jcTeamInfo(matches: matches)
                var infoOk = 0
                for i in matches.indices where i < info.count && info[i].count == 2 {
                    matches[i].homeInfo = info[i][0]
                    matches[i].awayInfo = info[i][1]
                    if !info[i][0].isEmpty || !info[i][1].isEmpty { infoOk += 1 }
                }
                if infoOk > 0 { status += " · 排名身价已同步\(infoOk)场" }
                else { status += " · 排名身价未同步：数据源无响应" }
            }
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
            // 首选序列：先随机定 3/1/0 个数，有欧赔时个数不变、把主胜分到主胜
            // 隐含概率更高的场次、平局同理，带约 0.18 随机抖动保留变化；
            // 无赔率保持原随机（同步安卓 v1.72）。定胆场仍单选锁定不进双选/三选。
            var primary = chosen.map { _ in [3, 1, 0].randomElement()! }
            if chosen.contains(where: { $0.euroOdds.count == 3 }) {
                let c3 = primary.filter { $0 == 3 }.count
                let c1 = primary.filter { $0 == 1 }.count
                var jitter: [Int: Double] = [:]
                for i in chosen.indices { jitter[i] = Double.random(in: 0..<0.18) }
                var rest = Array(chosen.indices).sorted {
                    chosen[$0].impliedProb(3) + (jitter[$0] ?? 0)
                        > chosen[$1].impliedProb(3) + (jitter[$1] ?? 0)
                }
                for i in rest.prefix(c3) { primary[i] = 3 }
                rest = Array(rest.dropFirst(min(c3, rest.count))).sorted {
                    chosen[$0].impliedProb(1) + (jitter[$0] ?? 0)
                        > chosen[$1].impliedProb(1) + (jitter[$1] ?? 0)
                }
                for (k, i) in rest.enumerated() { primary[i] = k < c1 ? 1 : 0 }
            }
            var notes = 1
            let picks = chosen.enumerated().map { i, m -> Pick in
                if triples.contains(i) { notes *= 3; return Pick(no: m.no, match: m.title, play: "胜平负", selection: "310") }
                if doubles.contains(i) {
                    notes *= 2
                    let other = [3, 1, 0].filter { $0 != primary[i] }.randomElement()!
                    let sel = [primary[i], other].sorted(by: >).map { String($0) }.joined()
                    return Pick(no: m.no, match: m.title, play: "胜平负", selection: sel)
                }
                return Pick(no: m.no, match: m.title, play: "胜平负", selection: String(primary[i]))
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

// MARK: - 方案卡徽章（与安卓 v1.71 同步: 去分类图标/来源完整/首行紧凑）

/// 紧凑小徽章: 玩法/状态11pt、来源10pt, 内边距收紧不换行
struct SmallBadge: View {
    let text: String
    let color: Color
    var size: CGFloat = 11
    var body: some View {
        Text(text)
            .font(.system(size: size))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 7).padding(.vertical, 1)
            .background(Capsule().fill(color))
    }
}

/// 来源标识徽章: 机选/手动/扫票完整显示
struct SourceBadge: View {
    let source: String
    var body: some View {
        let t = source.isEmpty ? "机选" : source
        let c: Color = t.contains("扫票") ? Color(red: 123/255, green: 94/255, blue: 167/255)
            : t.contains("手动") ? Color(red: 245/255, green: 166/255, blue: 35/255)
            : Color(red: 42/255, green: 159/255, blue: 216/255)
        SmallBadge(text: t, color: c, size: 10)
    }
}

/// 状态徽章短文案: 待核对/中奖/命中x/y
func schemeStatusBadge(_ s: Scheme, matches: [MatchItem], checked: Bool) -> (String, Color) {
    guard checked else { return ("待核对", .gray) }
    var hit = 0, done = 0
    for p in s.picks {
        guard let m = matches.first(where: { $0.no == p.no }), !m.result310.isEmpty else { continue }
        done += 1
        if p.selection.contains(m.result310)
            || p.selection == ["3": "胜", "1": "平", "0": "负"][m.result310] { hit += 1 }
    }
    if done == 0 { return ("待核对", .gray) }
    if done == s.picks.count, hit == done { return ("中奖", .green) }
    return ("命中 \(hit)/\(done)", .orange)
}

// MARK: - 查看结果

struct ResultsView: View {
    @EnvironmentObject var store: Store
    @State private var mode: PlayMode = .jingcai
    @State private var issue = ""
    @State private var matches: [MatchItem] = []
    @State private var matchesByIssue: [String: [MatchItem]] = [:]
    @State private var status = "下拉刷新拉取开奖核对"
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
                    NavigationLink { SchemeDetail(scheme: s, matches: matchesFor(s)) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 4) {
                                SourceBadge(source: s.source)
                                let badge = schemeStatusBadge(s, matches: matchesFor(s),
                                                              checked: !matches.isEmpty)
                                SmallBadge(text: badge.0, color: badge.1)
                                Spacer()
                            }
                            Text("\(s.summary)　查看结果 ›")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                Button("清空\(mode.rawValue)方案", role: .destructive) { store.clear(mode: mode) }
            }
        }
        .navigationTitle("查看结果")
        // 不自动核查(只保留首页我的方案触发一次), 下拉手动刷新才拉
        .onChange(of: mode) { _ in
            matches = []; issue = ""; matchesByIssue = [:]
            status = "下拉刷新拉取开奖核对"
        }
        .refreshable { await load() }
    }
    /// 传统彩只用与方案期号完全一致的赛果核对: 27001未踢绝不拿上一期判未中奖
    func matchesFor(_ s: Scheme) -> [MatchItem] {
        if s.mode.isTraditional {
            let key = tradIssueKey(s.issue)
            return key.isEmpty ? [] : (matchesByIssue[key] ?? [])
        }
        return matches
    }
    func load() async {
        // 手动刷新才拉; 异步回来时若已切玩法/离开页面(task被取消),
        // 旧结果不再覆盖当前页面
        let startMode = mode
        status = "正在拉取…"
        do {
            let r = startMode.isTraditional ? try await DataService.traditional()
                                       : try await DataService.nowscore(mode: startMode)
            guard !Task.isCancelled, mode == startMode else { return }
            issue = r.issue; matches = r.matches
            if startMode.isTraditional {
                var byIssue: [String: [MatchItem]] = [:]
                if !r.issue.isEmpty { byIssue[r.issue] = r.matches }
                // 每个待核方案按自己期号逐期拉(历史期/未开奖期), 期号对不上不入缓存
                let issues = Set(store.schemes.filter { $0.mode.isTraditional }
                    .map { tradIssueKey($0.issue) }.filter { !$0.isEmpty })
                for iss in issues where byIssue[iss] == nil {
                    if let rr = try? await DataService.traditional(issue: iss),
                       rr.issue == iss { byIssue[iss] = rr.matches }
                }
                guard !Task.isCancelled, mode == startMode else { return }
                matchesByIssue = byIssue
            }
            status = "已拉到\(matches.count)场，比分/彩果以数据源为准"
        } catch {
            if !Task.isCancelled, mode == startMode {
                status = "拉取失败：\(error.localizedDescription)"
            }
        }
    }
    func checkText(_ s: Scheme) -> String {
        var hit = 0, done = 0
        for p in s.picks {
            guard let m = matchesFor(s).first(where: { $0.no == p.no }), !m.result310.isEmpty else { continue }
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
            NavigationLink { ReportView(scheme: scheme) } label: {
                Label("🎟 生成报号", systemImage: "ticket.fill")
                    .foregroundStyle(.red).bold()
            }
            ShareSchemeButton(scheme: scheme)
        }.navigationTitle("方案详情")
    }
}

// MARK: - 我的方案 / 回收站

struct SchemesView: View {
    @EnvironmentObject var store: Store
    @State private var filter: PlayMode?
    @State private var matchesByMode: [PlayMode: [MatchItem]] = [:]
    @State private var tradByIssue: [String: [MatchItem]] = [:]
    @State private var showCheck = false
    @State private var checking = false
    @State private var hasChecked = false
    // 单一跳转状态: 详情/报号共用一个 navigationDestination, 避免多个isPresented冲突
    private enum NavTarget { case detail(Scheme), report(Scheme) }
    @State private var navTarget: NavTarget? = nil
    var body: some View {
        List {
            if checking {
                Text("正在核对…").font(.footnote).foregroundStyle(.secondary)
            }
            Picker("玩法", selection: $filter) {
                Text("全部").tag(PlayMode?.none)
                ForEach(PlayMode.allCases) { Text($0.rawValue).tag(PlayMode?.some($0)) }
            }.pickerStyle(.segmented)
            NavigationLink { TrashView() } label: {
                Label("回收站（\(store.trash.count)）", systemImage: "trash")
            }
            ForEach(store.schemes.filter { filter == nil || $0.mode == filter }) { s in
                // 首行: 玩法徽章(无图标)+来源徽章+状态徽章靠左, 分享/报号靠右;
                // 删除左滑露出红色按钮, 点徽章行/摘要行查看结果
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        HStack(spacing: 4) {
                            SmallBadge(text: s.mode.rawValue, color: s.mode.color)
                            SourceBadge(source: s.source)
                            let badge = schemeStatusBadge(s, matches: matchesFor(s),
                                                          checked: hasChecked)
                            SmallBadge(text: badge.0, color: badge.1)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { navTarget = .detail(s) }
                        Spacer()
                        ShareSchemeButton(scheme: s, compact: true)
                        Button("报号") { navTarget = .report(s) }
                            .font(.system(size: 11)).foregroundStyle(.red)
                            .buttonStyle(.borderless)
                    }
                    Text("\(s.summary)　查看结果 ›")
                        .font(.footnote).foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                        .onTapGesture { navTarget = .detail(s) }
                }
                .swipeActions { Button("删除", role: .destructive) { store.moveToTrash(s) } }
            }
            Button(filter == nil ? "清空全部方案" : "清空\(filter!.rawValue)方案", role: .destructive) {
                store.clear(mode: filter)
            }
        }.navigationTitle("我的方案")
        .navigationDestination(isPresented: Binding(
            get: { navTarget != nil },
            set: { if !$0 { navTarget = nil } })) {
            switch navTarget {
            case .detail(let s): SchemeDetail(scheme: s, matches: matchesFor(s))
            case .report(let s): ReportView(scheme: s)
            case nil: EmptyView()
            }
        }
        // 只保留首页点「我的方案」进入触发一次核查(本页只从首页进);
        // 从方案详情返回不重复触发, 离开页面task取消不迟到弹窗
        .task {
            guard !hasChecked else { return }
            hasChecked = true
            await checkAll()
        }
        .sheet(isPresented: $showCheck) {
            NavigationStack {
                List(store.schemes) { s in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            SmallBadge(text: s.mode.rawValue, color: s.mode.color)
                            SourceBadge(source: s.source)
                            let badge = schemeStatusBadge(s, matches: matchesFor(s),
                                                          checked: hasChecked)
                            SmallBadge(text: badge.0, color: badge.1)
                            Spacer()
                        }
                        Text("\(s.issue.isEmpty ? "" : "\(s.issue) · ")\(checkText(s))")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .navigationTitle("核对结果")
                .toolbar {
                    Button("知道了") { showCheck = false }
                }
            }
        }
    }
    /// 传统彩只用与方案期号完全一致的赛果核对, 无期号/期号对不上待核对
    func matchesFor(_ s: Scheme) -> [MatchItem] {
        if s.mode.isTraditional {
            let key = tradIssueKey(s.issue)
            return key.isEmpty ? [] : (tradByIssue[key] ?? [])
        }
        return matchesByMode[s.mode] ?? []
    }
    func checkText(_ s: Scheme) -> String {
        var hit = 0, done = 0
        for p in s.picks {
            guard let m = matchesFor(s).first(where: { $0.no == p.no }), !m.result310.isEmpty else { continue }
            done += 1
            if p.selection.contains(m.result310) || p.selection == ["3": "胜", "1": "平", "0": "负"][m.result310] { hit += 1 }
        }
        if done == 0 { return "待核对" }
        let pending = s.picks.count - done
        if pending == 0, hit == done, done > 0 {
            return winBadgeText(win: true, pending: 0, prize: 0) + " · 命中 \(hit)/\(done)"
        }
        return "命中 \(hit)/\(done)（已出结果场次）"
    }
    func checkAll() async {
        guard !store.schemes.isEmpty else { return }
        checking = true
        var byMode: [PlayMode: [MatchItem]] = [:]
        var byIssue: [String: [MatchItem]] = [:]
        let modes = Set(store.schemes.map { $0.mode })
        for m in modes where !m.isTraditional {
            if let r = try? await DataService.nowscore(mode: m) { byMode[m] = r.matches }
        }
        let issues = Set(store.schemes.filter { $0.mode.isTraditional }
            .map { tradIssueKey($0.issue) }.filter { !$0.isEmpty })
        for iss in issues {
            if let r = try? await DataService.traditional(issue: iss), r.issue == iss {
                byIssue[iss] = r.matches
            }
        }
        checking = false
        matchesByMode = byMode
        tradByIssue = byIssue
        // 已离开本页(点进详情等)就不迟到弹窗, 赛果保留给列表/详情用
        guard !Task.isCancelled else { return }
        showCheck = true
    }
}

struct TrashView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        List {
            ForEach(store.trash) { s in
                // 恢复保留在卡面, 彻底删除左滑露出红色按钮
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            SmallBadge(text: s.mode.rawValue, color: s.mode.color)
                            SourceBadge(source: s.source)
                            SmallBadge(text: "回收站", color: .gray)
                        }
                        Text(s.summary).font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("恢复") { store.restore(s) }
                        .buttonStyle(.borderless)
                }
                .swipeActions {
                    Button("彻底删除", role: .destructive) { store.deleteForever(s) }
                }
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
    @State private var schemes: [Scheme] = []
    @State private var busy = false
    var body: some View {
        List {
            PhotosPicker(selection: $item, matching: .images) {
                Label("从相册选票面照片", systemImage: "photo.on.rectangle")
            }
            if busy { ProgressView("识别中…") }
            if !schemes.isEmpty {
                Section(schemes.count > 1
                        ? "识别到 \(schemes.count) 张票（逐张核对保存）"
                        : "识别结果（保存前请核对）") {
                    ForEach(schemes) { s in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("玩法 \(s.mode.rawValue) · 期号 \(s.issue.isEmpty ? "未识别" : s.issue) · \(s.notes)注 \(s.amount)元")
                            ForEach(s.picks) { p in Text("\(p.no) \(p.selection)") }
                            Button("保存这张") {
                                store.add(s)
                                schemes.removeAll { $0.id == s.id }
                            }
                        }
                    }
                    if schemes.count > 1 {
                        Button("全部保存") {
                            schemes.forEach { store.add($0) }
                            schemes = []
                        }
                    }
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
                    schemes = OCRService.parseTickets(text)
                }
                busy = false
            }
        }
    }
}

// MARK: - 打票报号（整页黑底报号卡，同步安卓 v1.60）

/// 黑底报号卡：标题带玩法/过关（单关 二串一）/倍数/注数金额只出现一次，
/// 每场一行场次左/队名玩法中/选号金色大字右，不带赔率
struct ReportCard: View {
    let scheme: Scheme
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(scheme.reportTitle).bold().foregroundStyle(.white)
                .lineLimit(2).minimumScaleFactor(0.7)
                .padding(.bottom, 8)
            if scheme.picks.isEmpty {
                Text("这张方案没解析出逐场选号，去我的方案点开核对。")
                    .foregroundStyle(.secondary).padding(.vertical, 10)
            }
            ForEach(Array(scheme.picks.enumerated()), id: \.offset) { i, p in
                if i > 0 { Divider().background(Color.gray.opacity(0.5)) }
                HStack(spacing: 10) {
                    Text(p.no.hasPrefix("周") ? p.no : p.no + "场")
                        .font(.caption)
                        .foregroundStyle(Color(red: 0.58, green: 0.77, blue: 0.99))
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Color(red: 0.20, green: 0.25, blue: 0.33))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .lineLimit(1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.match).bold().foregroundStyle(.white)
                            .lineLimit(1).minimumScaleFactor(0.6)
                        Text(p.play).font(.caption2)
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Text(reportPickText(play: p.play, pick: p.selection))
                        .font(.title3).bold().foregroundStyle(.yellow)
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .frame(maxWidth: 160, alignment: .trailing)
                }.frame(minHeight: 52)
            }
        }
        .padding(16)
        .background(Color(red: 0.10, green: 0.13, blue: 0.20))
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }
}

struct ReportView: View {
    let scheme: Scheme
    @Environment(\.dismiss) private var dismiss
    @State private var saved = false
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    ReportCard(scheme: scheme)
                    HStack(spacing: 8) {
                        Button(saved ? "已保存到相册" : "🖼 保存报号图片") {
                            let renderer = ImageRenderer(
                                content: ReportCard(scheme: scheme)
                                    .frame(width: 360))
                            renderer.scale = 3
                            if let img = renderer.uiImage {
                                UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
                                saved = true
                            }
                        }
                        .disabled(scheme.picks.isEmpty)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Color.red).foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 16)).bold()
                        Button("继续选单") { dismiss() }
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(Color.green).foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 16)).bold()
                    }
                    Text("报号只是选号参考，不是正式票据；请到线下正规体彩店购票，赔率以出票时为准。")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(16)
            }
            .navigationTitle("🎟 打票报号")
            .toolbar { Button("关闭") { dismiss() } }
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
    var compact = false // 方案卡首行: 纯文字「分享」11pt, 无箭头图标
    @State private var showShare = false
    @State private var image: UIImage?
    var body: some View {
        Button {
            let renderer = ImageRenderer(content: ShareCard(scheme: scheme))
            renderer.scale = 3
            image = renderer.uiImage
            showShare = image != nil
        } label: {
            if compact {
                Text("分享").font(.system(size: 11))
                    .foregroundStyle(Color(red: 14/255, green: 165/255, blue: 164/255))
            } else {
                Label("分享图片", systemImage: "square.and.arrow.up")
            }
        }
        .buttonStyle(.borderless)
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
