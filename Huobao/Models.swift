import Foundation
import SwiftUI

enum PlayMode: String, Codable, CaseIterable, Identifiable {
    case renjiu = "任九"
    case shengfucai = "胜负彩"
    case jingcai = "竞彩"
    case beidan = "北单"
    var id: String { rawValue }
    var color: Color {
        switch self {
        case .renjiu: return .blue
        case .shengfucai: return .red
        case .jingcai: return .purple
        case .beidan: return .orange
        }
    }
    var icon: String {
        switch self {
        case .renjiu: return "9.circle.fill"
        case .shengfucai: return "trophy.fill"
        case .jingcai: return "soccerball"
        case .beidan: return "seal.fill"
        }
    }
    var iconGradient: [Color] {
        switch self {
        case .renjiu: return [Color(red: 59/255, green: 130/255, blue: 246/255), Color(red: 29/255, green: 78/255, blue: 216/255)]
        case .shengfucai: return [Color(red: 245/255, green: 158/255, blue: 11/255), Color(red: 217/255, green: 119/255, blue: 6/255)]
        case .jingcai: return [Color(red: 168/255, green: 85/255, blue: 247/255), Color(red: 109/255, green: 40/255, blue: 217/255)]
        case .beidan: return [Color(red: 249/255, green: 115/255, blue: 22/255), Color(red: 220/255, green: 38/255, blue: 38/255)]
        }
    }
    var homeIconText: String {
        switch self {
        case .renjiu: return "9"
        case .shengfucai: return "🏆"
        case .jingcai: return "⚽"
        case .beidan: return "单"
        }
    }
    var isTraditional: Bool { self == .renjiu || self == .shengfucai }
}

struct OddsOption: Codable, Hashable {
    var label: String
    var odds: String
}

struct MatchItem: Identifiable, Codable, Hashable {
    var id: String { no + "|" + home + "|" + away }
    var no: String
    var home: String
    var away: String
    var league: String = ""
    var time: String = ""
    var score: String = ""
    var halfScore: String = ""
    var handicap: Int = 0
    var plays: [String: [OddsOption]] = [:]  // 玩法 -> 选项[标签,赔率]，与安卓一致
    var single: Bool = false                 // 竞彩官方单关标注
    var canSale: Bool = true
    var euroOdds: [Double] = []              // 任九/胜负彩欧洲平均赔率[胜,平,负]，拉不到为空（同步安卓 v1.72）
    var homeInfo: String = ""                 // 联赛排名·全队身价，拉不到为空（同步安卓 v1.73）
    var awayInfo: String = ""
    var title: String { "\(home) vs \(away)" }
    /// 欧赔一行小字（全灰不标红），无赔率明说未同步不编数
    var euroOddsLine: String {
        guard euroOdds.count == 3 else { return "欧赔未同步" }
        return String(format: "胜 %.2f  ·  平 %.2f  ·  负 %.2f",
                      euroOdds[0], euroOdds[1], euroOdds[2])
    }
    /// 欧赔隐含概率（去水）：outcome 3胜/1平/0负，无赔率返回 1/3（与安卓 impliedProb 一致）
    func impliedProb(_ outcome: Int) -> Double {
        guard euroOdds.count == 3, euroOdds.allSatisfy({ $0 > 1 }) else { return 1.0 / 3 }
        let p = euroOdds.map { 1.0 / $0 }
        let sum = p[0] + p[1] + p[2]
        return (outcome == 3 ? p[0] : outcome == 1 ? p[1] : p[2]) / sum
    }
    var result310: String {
        let p = score.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2 else { return "" }
        return p[0] > p[1] ? "3" : (p[0] == p[1] ? "1" : "0")
    }
}

struct Pick: Identifiable, Codable, Hashable {
    var id = UUID()
    var no: String
    var match: String
    var play: String
    var selection: String
    var odds: Double? = nil
}

struct Scheme: Identifiable, Codable, Hashable {
    var id = UUID()
    var mode: PlayMode
    var issue: String = ""
    var picks: [Pick] = []
    var notes: Int = 1
    var amount: Int = 2
    var multiple: Int = 1
    var pass: String = ""
    var source: String = "机选"
    var rawText: String = ""
    var created: Date = Date()
    var summary: String {
        let head = picks.prefix(3).map { $0.no }.joined(separator: "·")
        return "\(head) · \(notes)注\(amount)元"
    }
}

func combo(_ n: Int, _ k: Int) -> Int {
    guard k >= 0, k <= n else { return 0 }
    if k == 0 || k == n { return 1 }
    var r = 1
    for i in 1...min(k, n - k) { r = r * (n - i + 1) / i }
    return r
}

/// 过关注数：单选每场一个选项时按组合数；单关=场数
func passNotes(fields: Int, pass: String) -> Int {
    if pass.contains("单关") { return max(fields, 1) }
    // 形如 3串4 / 5场-2,3,4关
    let nums = pass.components(separatedBy: CharacterSet.decimalDigits.inverted)
        .compactMap { Int($0) }
    if pass.contains("场-"), nums.count >= 2 {
        return nums.dropFirst().reduce(0) { $0 + combo(fields, $1) }
    }
    if pass.contains("串"), nums.count >= 2 {
        let m = nums[1]
        if m == 1 { return 1 }
        // N串M 常见：3串4=3个2串1+1个3串1
        var total = 0
        for k in 2...fields where combo(fields, k) <= m { total += combo(fields, k) }
        return max(total, 1)
    }
    return 1
}

func pickColor(_ s: String) -> Color {
    if s.contains("3") || s == "胜" || s.contains("让胜") { return .blue }
    if s.contains("1") || s == "平" || s.contains("让平") { return .orange }
    return .red
}

/// 规则(与安卓同步): 总场次上限与单注最高关数分开。竞彩官方总选≤10场;
/// 北单官方只限单注最高关数(胜平负15/比分3/进球·半全场·上下单双6),
/// 总选场可超最高关数自由过关(如16场14,15关); app单票最多选20场防注数爆炸
func maxMatches(mode: PlayMode) -> Int { mode == .beidan ? 20 : 10 }
func maxPass(mode: PlayMode, play: String) -> Int {
    if mode == .beidan {
        if play.contains("比分") { return 3 }
        if play.contains("进球") || play.contains("上下") || play.contains("单双") || play.contains("半全场") { return 6 }
        return 15
    }
    if play.contains("比分") || play.contains("半全场") { return 4 }
    if play.contains("进球") { return 6 }
    return 8
}
func playOptions(mode: PlayMode) -> [String] {
    mode == .beidan ? ["胜平负", "比分", "进球数", "半全场", "上下单双"]
                    : ["胜平负", "让球", "比分", "进球数", "半全场", "混合"]
}
/// 多选关数 -> 过关方式串(单关/N串1/N场-a,b关), 与安卓 passTypeForSizes 一致
func passType(fields: Int, sizes: Set<Int>) -> String {
    let set = sizes.filter { $0 >= 1 && $0 <= fields }.sorted()
    if set == [1] { return "单关" }
    if set.count == 1, set[0] == fields, fields > 1 { return "\(fields)串1" }
    return "\(fields)场-" + set.map(String.init).joined(separator: ",") + "关"
}
func multiPassNotes(fields: Int, sizes: Set<Int>) -> Int {
    sizes.filter { $0 >= 1 && $0 <= fields }.reduce(0) { $0 + combo(fields, $1) }
}
/// 全部核对完中奖徽章: 奖金可算直接显示中多少钱, 不可算只显中奖
func winBadgeText(win: Bool, pending: Int, prize: Double) -> String {
    guard win else { return "" }
    if pending == 0, prize > 0 {
        let amt = prize == prize.rounded() ? String(Int(prize)) : String(format: "%.2f", prize)
        return "中奖 \(amt)元"
    }
    return "中奖"
}


// MARK: - 手动选单（与安卓 v1.52 同步）

func manualTabs(mode: PlayMode) -> [String] {
    mode == .beidan ? ["胜平负", "比分", "进球数", "半全场", "上下单双"]
                    : ["混合过关", "胜平负", "让球", "比分", "进球数", "半全场"]
}
func scoreOptions(mode: PlayMode) -> [String] {
    var o = ["1:0","2:0","2:1","3:0","3:1","3:2","4:0","4:1","4:2"]
    if mode == .jingcai { o += ["5:0","5:1","5:2"] }
    o += ["胜其他","0:0","1:1","2:2","3:3","平其他",
          "0:1","0:2","1:2","0:3","1:3","2:3","0:4","1:4","2:4"]
    if mode == .jingcai { o += ["0:5","1:5","2:5"] }
    o += ["负其他"]
    return o
}
func confirmOptions(play: String, mode: PlayMode) -> [String] {
    if play.contains("让球") { return ["让胜", "让平", "让负"] }
    if play.contains("半全场") { return ["胜胜","胜平","胜负","平胜","平平","平负","负胜","负平","负负"] }
    if play.contains("比分") { return scoreOptions(mode: mode) }
    if play.contains("进球") { return ["0","1","2","3","4","5","6","7+"] }
    if play.contains("单双") { return ["上单","上双","下单","下双"] }
    return ["胜", "平", "负"]
}
/// 复式注数：单关=各场选号数之和；其余按组合乘积求和（与安卓 calcPassNotes 一致）
func calcPassNotes(sizes: Set<Int>, counts: [Int]) -> Int {
    if counts.isEmpty { return 0 }
    if sizes == [1] { return counts.reduce(0, +) }
    var e = [Int](repeating: 0, count: counts.count + 1); e[0] = 1
    for c in counts { for k in stride(from: counts.count, through: 1, by: -1) { e[k] += e[k - 1] * c } }
    return sizes.filter { $0 >= 1 && $0 <= counts.count }.reduce(0) { $0 + e[$1] }
}
func prizeCap(mode: PlayMode, legs: Int) -> Double {
    if mode == .beidan { return 5_000_000 }
    if legs <= 1 { return 100_000 }
    if legs <= 3 { return 200_000 }
    if legs <= 5 { return 500_000 }
    return 1_000_000
}
/// 理论最高奖金：每场取最高赔率选项全中（北单乘65%），单注封顶与安卓一致
func manualMaxPrize(mode: PlayMode, sizes: Set<Int>, bestOdds: [Double],
                    notes: Int, amount: Int) -> Double {
    guard !bestOdds.isEmpty, notes > 0 else { return -1 }
    let base = Double(amount) / Double(notes)
    let factor = mode == .beidan ? 0.65 : 1.0
    if sizes == [1] {
        return bestOdds.reduce(0) { $0 + min($1 * base * factor, prizeCap(mode: mode, legs: 1)) }
    }
    var total = 0.0
    for size in sizes where size >= 1 && size <= bestOdds.count {
        func rec(_ start: Int, _ left: Int, _ prod: Double) {
            if left == 0 {
                total += min(prod * factor, prizeCap(mode: mode, legs: size)); return
            }
            for i in start...bestOdds.count - left {
                rec(i + 1, left - 1, prod * bestOdds[i])
            }
        }
        rec(0, size, base)
    }
    return total
}

// MARK: - 借鉴澳客（与安卓 v1.53 同步）

/// 日期/期号分组键: 优先开赛日期, 竞彩无日期按星期编号, 北单无日期按期号
func matchGroupKey(mode: PlayMode, no: String, time: String, issue: String) -> String {
    if let r = time.range(of: "(?<!\\d)(1[0-2]|0?[1-9])-(3[01]|[12]\\d|0?[1-9])(?!\\d)",
                          options: .regularExpression) {
        let md = time[r].split(separator: "-").compactMap { Int($0) }
        if md.count == 2 { return String(format: "d%02d-%02d", md[0], md[1]) }
    }
    if mode == .jingcai, no.hasPrefix("周"), no.count >= 2 { return "w" + String(no.prefix(2)) }
    if !issue.isEmpty { return "i" + issue }
    return "x"
}
func matchGroupLabel(mode: PlayMode, key: String, count: Int, firstNo: String, issue: String) -> String {
    if key.hasPrefix("d") {
        let date = String(key.dropFirst())
        var wk = ""
        if firstNo.hasPrefix("周"), firstNo.count >= 2 {
            wk = String(firstNo.prefix(2)) + " "
        } else {
            let md = date.split(separator: "-").compactMap { Int($0) }
            if md.count == 2 {
                var cal = Calendar(identifier: .gregorian)
                cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
                var year = cal.component(.year, from: Date())
                if md[0] < cal.component(.month, from: Date()) - 6 { year += 1 }
                if let d = cal.date(from: DateComponents(year: year, month: md[0], day: md[1])) {
                    wk = "周" + String("日一二三四五六".dropFirst(cal.component(.weekday, from: d) - 1).prefix(1)) + " "
                }
            }
        }
        return wk + date + (mode == .beidan && !issue.isEmpty ? " · 第\(issue)期" : "")
            + " · 共\(count)场"
    }
    if key.hasPrefix("w") { return String(key.dropFirst()) + " · 共\(count)场" }
    if key.hasPrefix("i") { return "第" + String(key.dropFirst()) + "期 · 共\(count)场" }
    return "共\(count)场"
}

/// 奖金评测行: 命中场次 -> 最小~最大奖金(复式每场赔率区间, 北单x65%, 单注封顶)
struct PrizeEvalRow: Identifiable {
    var id: Int { hits }
    let hits: Int
    let lo: Double
    let hi: Double
}
func prizeEvalRows(mode: PlayMode, sizes: Set<Int>, minOdds: [Double],
                   maxOdds: [Double], base: Double) -> [PrizeEvalRow] {
    let n = minOdds.count
    guard n > 0, !sizes.isEmpty, base > 0, let minSize = sizes.min() else { return [] }
    let factor = mode == .beidan ? 0.65 : 1.0
    func subsetPrize(_ odds: [Double], _ mask: Int) -> Double {
        for size in sizes {
            let inside = (0..<n).filter { mask & (1 << $0) != 0 }.map { odds[$0] }
                .sorted(by: >)
            if inside.count < size { continue }
            let prod = inside.prefix(size).reduce(base * factor, *)
            if prod > prizeCap(mode: mode, legs: size) {
                var sum = 0.0
                var sub = mask
                while sub > 0 {
                    let pc = sub.nonzeroBitCount
                    if sizes.contains(pc) {
                        let pr = (0..<n).filter { sub & (1 << $0) != 0 }
                            .reduce(base * factor) { $0 * odds[$1] }
                        sum += min(pr, prizeCap(mode: mode, legs: pc))
                    }
                    sub = (sub - 1) & mask
                }
                return sum
            }
        }
        var e = [Double](repeating: 0, count: n + 1)
        e[0] = 1
        for i in 0..<n where mask & (1 << i) != 0 {
            for k in stride(from: n, through: 1, by: -1) { e[k] += e[k - 1] * odds[i] }
        }
        return sizes.filter { $0 <= n }.reduce(0) { $0 + e[$1] } * base * factor
    }
    // 奖金对赔率单调: 命中h场最小=最小h场, 最大=最大h场, 不枚举全部子集
    let loSorted = minOdds.sorted(), hiSorted = maxOdds.sorted()
    var rows: [PrizeEvalRow] = []
    for h in stride(from: n, through: minSize, by: -1) {
        let loMask = (0..<h).reduce(0) { $0 | (1 << $1) }
        let hiMask = ((n - h)..<n).reduce(0) { $0 | (1 << $1) }
        let lo = subsetPrize(loSorted, loMask)
        let hi = subsetPrize(hiSorted, hiMask)
        if hi > 0 { rows.append(PrizeEvalRow(hits: h, lo: lo, hi: hi)) }
    }
    return rows
}


// MARK: - 打票报号（同步安卓 v1.60：过关单关二串一、注数金额只出现一次）

/// 报号选号展示：去掉玩法前缀（中间小字已写玩法），任九/胜负彩代码原样
func reportPickText(play: String, pick: String) -> String {
    let pk = pick.trimmingCharacters(in: .whitespaces)
    let pl = play.trimmingCharacters(in: .whitespaces)
    var prefixes: [String] = []
    if !pl.isEmpty { prefixes.append(pl) }
    var sh = pl.replacingOccurrences(of: "\\([+-]\\d+\\)", with: "",
                                     options: .regularExpression)
        .trimmingCharacters(in: .whitespaces)
    if sh == "让球胜平负" { sh = "让球" }
    if sh == "总进球数" { sh = "进球数" }
    if !sh.isEmpty, !prefixes.contains(sh) { prefixes.append(sh) }
    if let r = pl.range(of: "\\([+-]\\d+\\)", options: .regularExpression) {
        prefixes.append("让球" + String(pl[r]))
    }
    prefixes.sort { $0.count > $1.count }
    for pre in prefixes {
        if pk.hasPrefix(pre + " "), pk.count > pre.count + 1 {
            return String(pk.dropFirst(pre.count + 1))
                .trimmingCharacters(in: .whitespaces)
        }
        if pk.hasPrefix(pre), pk.count > pre.count {
            return String(pk.dropFirst(pre.count))
                .trimmingCharacters(in: .whitespaces)
        }
    }
    return pk
}

/// 过关方式店里说法（报号展示用，内部存储仍用原格式，同步安卓 v1.60）：
/// 2场-1,2关->单关 二串一；最高关数小于总场数时保留场数，如5场-3关->5场 三串一；
/// 2串1->二串一、3串4->三串四；单关原样；认不出原样返回
func passDisplayName(_ passType: String) -> String {
    func cnNum(_ n: Int) -> String {
        let cn = ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九",
                  "十", "十一", "十二", "十三", "十四", "十五"]
        return (0..<cn.count).contains(n) ? cn[n] : String(n)
    }
    let s = passType.trimmingCharacters(in: .whitespaces)
    if let m = s.range(of: "^(\\d+)\\s*场\\s*-\\s*([\\d][\\d,\\s]*?)\\s*关$",
                       options: .regularExpression) {
        let whole = String(s[m])
        let nums = whole.components(separatedBy: CharacterSet.decimalDigits.inverted)
            .filter { !$0.isEmpty }.compactMap { Int($0) }
        guard let n = nums.first, nums.count > 1 else { return s }
        let sizes = Array(Set(nums.dropFirst())).sorted()
        var out = (sizes.last ?? 0) < n ? "\(n)场 " : ""
        out += sizes.map { $0 == 1 ? "单关" : cnNum($0) + "串一" }
            .joined(separator: " ")
        return out
    }
    if s.range(of: "^\\d+串\\d+$", options: .regularExpression) != nil {
        let parts = s.components(separatedBy: "串").compactMap { Int($0) }
        if parts.count == 2 { return cnNum(parts[0]) + "串" + cnNum(parts[1]) }
    }
    return s
}

extension Scheme {
    /// 报号标题行：玩法(多玩法=混合过关)/过关/倍数/注数金额，不带赔率
    var reportFoot: String {
        var plays: [String] = []
        for p in picks {
            var sh = p.play.replacingOccurrences(of: "\\([+-]\\d+\\)", with: "",
                                                 options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            if sh.contains("半全场") { sh = "半全场" }
            else if sh.contains("让球") { sh = "让球" }
            else if sh == "总进球数" { sh = "进球数" }
            if !sh.isEmpty, !plays.contains(sh) { plays.append(sh) }
        }
        let playName = mode.isTraditional ? mode.rawValue
            : plays.count > 1 ? "混合过关" : (plays.first ?? mode.rawValue)
        var parts = [playName]
        if !pass.isEmpty { parts.append(passDisplayName(pass)) }
        if multiple > 1 { parts.append("\(multiple)倍") }
        parts.append("\(notes)注")
        parts.append("\(amount)元")
        return parts.joined(separator: " · ")
    }
    var reportTitle: String { "打票报号 · " + reportFoot }
    /// 复制用报号文本：标题 + 每场一行 + 底部行，不带赔率
    var reportText: String {
        var lines = [reportTitle]
        for p in picks {
            var line = p.no
            let play = p.play.replacingOccurrences(of: "\\([+-]\\d+\\)", with: "",
                                                   options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            if !play.isEmpty { line += " " + play }
            line += " " + reportPickText(play: p.play, pick: p.selection)
            if !p.match.isEmpty { line += "（\(p.match)）" }
            lines.append(line)
        }
        lines.append(reportFoot)
        return lines.joined(separator: "\n")
    }
}

/// 场次标号展示(同步安卓v1.62): 竞彩/北单补三位(001/周五001)，任九胜负彩不变；标号非粗体
func fieldLabelDisplay(_ no: String, mode: PlayMode) -> String {
    let t = no.trimmingCharacters(in: .whitespaces)
    guard mode == .jingcai || mode == .beidan else { return t }
    var prefix = t, digits = "", suffix = ""
    if prefix.hasSuffix("场") { suffix = "场"; prefix = String(prefix.dropLast()) }
    while let last = prefix.last, last.isNumber { digits = String(last) + digits; prefix = String(prefix.dropLast()) }
    guard let n = Int(digits) else { return t }
    return prefix + String(format: "%03d", n) + suffix
}

/// 传统彩方案期号归一: 取5位期号, 无期号返回空(不核对防串期, 与安卓 tradIssueOfScheme 一致)
func tradIssueKey(_ issue: String) -> String {
    guard let r = issue.range(of: #"\d{5}"#, options: .regularExpression) else { return "" }
    return String(issue[r])
}
