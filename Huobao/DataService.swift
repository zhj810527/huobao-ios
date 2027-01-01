import Foundation

/// 数据源与安卓版一致：新浪胜负彩对阵表、捷报竞彩/北单页。
/// 页面结构变化时解析会变少，界面会明说拉到几场，不凑数、不编造。
enum DataService {
    static func get(_ url: String, referer: String, timeout: TimeInterval = 15) async throws -> String {
        var req = URLRequest(url: URL(string: url)!)
        req.timeoutInterval = timeout
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        req.setValue(referer, forHTTPHeaderField: "Referer")
        let (data, _) = try await URLSession.shared.data(for: req)
        return String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1) ?? ""
    }

    /// 500 页面是 GBK 编码，单独按 GB18030 解码（与安卓 httpGet GBK 一致）
    static func getGBK(_ url: String, referer: String, timeout: TimeInterval = 10) async throws -> String {
        var req = URLRequest(url: URL(string: url)!)
        req.timeoutInterval = timeout
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        req.setValue(referer, forHTTPHeaderField: "Referer")
        let (data, _) = try await URLSession.shared.data(for: req)
        let gbk = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        return String(data: data, encoding: gbk)
            ?? String(data: data, encoding: .utf8) ?? ""
    }

    static func groups(_ pattern: String, _ text: String) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { i in
                m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i))
            }
        }
    }

    /// 任九/胜负彩对阵+比分（新浪）；issue非空按该期拉，返回期号与请求不一致时调用方不得核对(防27001串上一期)
    static func traditional(issue want: String = "") async throws -> (issue: String, matches: [MatchItem]) {
        let html = try await get("https://view.lottery.sina.com.cn/lottery_index/sfc/index?num=\(want)&dpc=1",
                                 referer: "https://lottery.sina.com.cn/")
        let teams = groups(#"name="team\[\d+\]" value="([^"]+)""#, html).map { $0[1] }
        // 逐场行 cells: 联赛,时间,主队,比分,客队,彩果...
        let rows = groups(#"<tr>\s*<td class="c_999">\d+</td>(.*?)</tr>"#, html).map { row in
            groups(#"<td[^>]*>(.*?)</td>"#, row[1]).map {
                $0[1].replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        var out: [MatchItem] = []
        var i = 0
        while i + 1 < teams.count && out.count < 14 {
            var m = MatchItem(no: "\(out.count + 1)场", home: teams[i], away: teams[i + 1])
            if out.count < rows.count {
                let cells = rows[out.count]
                if cells.count > 0 { m.league = cells[0] }
                if cells.count > 1 { m.time = cells[1] }
                if cells.count > 3 {
                    let sc = cells[3].replacingOccurrences(of: "-", with: ":")
                    if sc.range(of: #"^\d+:\d+$"#, options: .regularExpression) != nil { m.score = sc }
                }
            }
            out.append(m)
            i += 2
        }
        let issue = groups(#"value="(\d{5})"\s*selected>第\d{5}期"#, html).first?[1] ?? ""
        return (issue, out)
    }

    /// 任九/胜负彩欧洲平均赔率（同步安卓 v1.72）：500 胜负彩页取每场欧赔页 id，
    /// 逐场拉平均欧赔[胜,平,负]，按场次顺序与对阵对齐（14场）。
    /// 拉不到的场次返回空数组，不挡对阵同步、不编数。
    static func euroOdds() async -> [[Double]] {
        guard let html = try? await getGBK("https://trade.500.com/sfc/",
                                           referer: "https://trade.500.com/") else { return [] }
        var ids: [String] = []
        for g in groups(#"fenxi/ouzhi-(\d+)\.shtml"#, html) {
            if !ids.contains(g[1]) { ids.append(g[1]) }
            if ids.count >= 14 { break }
        }
        // 14场并行拉（短超时5s），保序（同步安卓 v1.75 性能）
        var arr: [[Double]] = Array(repeating: [], count: ids.count)
        await withTaskGroup(of: (Int, [Double]).self) { group in
            for (i, id) in ids.enumerated() {
                group.addTask {
                    var odds: [Double] = []
                    if let page = try? await getGBK(
                        "https://odds.500.com/fenxi/ouzhi-\(id).shtml",
                        referer: "https://trade.500.com/sfc/", timeout: 5) {
                        odds = parseAvgOdds(page)
                    }
                    return (i, odds)
                }
            }
            for await (i, odds) in group { arr[i] = odds }
        }
        return arr
    }

    /// 欧赔页取“平均”后前三个 1.0–30 的两位小数赔率；找不到返回空（与安卓 parseAvgOdds 一致）
    static func parseAvgOdds(_ html: String) -> [Double] {
        let text = html.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
        guard let r = text.range(of: "平均") else { return [] }
        var vals: [Double] = []
        for g in groups(#"(\d+\.\d{2})"#, String(text[r.lowerBound...])) {
            if let v = Double(g[1]), v > 1.0, v < 30.0 { vals.append(v) }
            if vals.count >= 3 { break }
        }
        return vals.count == 3 ? vals : []
    }

    /// 欧赔本地持久化：按期号缓存，拉不到时用同期的缓存兜底（不串期）
    static func saveEuroOdds(issue: String, odds: [[Double]]) {
        guard !issue.isEmpty, let d = try? JSONEncoder().encode(odds) else { return }
        UserDefaults.standard.set(d, forKey: "sfcEuroOdds_\(issue)")
    }
    static func loadEuroOdds(issue: String) -> [[Double]] {
        guard !issue.isEmpty,
              let d = UserDefaults.standard.data(forKey: "sfcEuroOdds_\(issue)"),
              let v = try? JSONDecoder().decode([[Double]].self, from: d) else { return [] }
        return v
    }


    // MARK: - 联赛排名 + 全队身价（同步安卓 v1.73）
    // 排名：500 胜负彩页每场联赛 -> liansai.500.com 积分榜；身价：转会市场联赛页
    // 一次拉全联赛俱乐部总身价，中英队名对照表对上才显示，对不上不显示、不编数。

    /// 500 胜负彩页每场联赛（名 + liansai id），按欧赔入口顺序对齐场次
    static func parseSfcLeagues(_ html: String) -> [(name: String, id: String)] {
        guard let re = try? NSRegularExpression(pattern: #"fenxi/ouzhi-(\d+)\.shtml"#) else { return [] }
        let ns = html as NSString
        var out: [(String, String)] = []
        var seen: Set<String> = []
        var prev = 0
        for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            if out.count >= 14 { break }
            let oid = ns.substring(with: m.range(at: 1))
            if seen.contains(oid) { continue }
            seen.insert(oid)
            let seg = ns.substring(with: NSRange(location: prev, length: m.range.location - prev))
            prev = m.range.location + m.range.length
            var name = "", lid = ""
            for g in groups(#"liansai\.500\.com/zuqiu-(\d+)[^>]*>([^<]{1,12})</a>"#, seg) {
                lid = g[1]; name = g[2].trimmingCharacters(in: .whitespaces)
            }
            out.append((name, lid))
        }
        return out
    }

    /// 500 联赛积分榜：队名 -> 排名。从"联赛积分榜"标题段按单元格解析
    /// （旧版取最后一次出现"积分榜"之后，页脚再出现该词就解析0行，同步安卓 v1.74）
    static func parse500Standings(_ html: String) -> [String: Int] {
        var seg = html
        if let r = html.range(of: "联赛积分榜") {
            seg = String(html[r.lowerBound...])
        } else if let r = html.range(of: "积分榜") {
            seg = String(html[r.lowerBound...])
        }
        var out: [String: Int] = [:]
        for row in seg.components(separatedBy: "<tr") {
            var cells: [String] = []
            for g in groups(#"<t[dh][^>]*>(.*?)</t[dh]>"#, row) {
                let cell = g[1].replacingOccurrences(
                    of: "<[^>]+>", with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                cells.append(cell)
            }
            guard cells.count >= 2 else { continue }
            let rankTxt = cells[0].filter { $0.isNumber }
            guard rankTxt.count >= 1, rankTxt.count <= 2,
                  let rank = Int(rankTxt), rank >= 1, rank <= 30 else { continue }
            let team = cells[1].trimmingCharacters(in: .whitespaces)
            if team.isEmpty || team.count > 12 { continue }
            if team.range(of: "[\\u4e00-\\u9fa5]", options: .regularExpression) == nil { continue }
            if team.contains("队伍") || team.contains("排名") { continue }
            if out[team] == nil { out[team] = rank }
        }
        return out
    }

    static let cnTeamAlias: [String: String] = [
        "伍尔弗": "狼队", "伍尔弗汉普顿": "狼队",
        "加的夫": "卡迪夫城", "加的夫城": "卡迪夫城",
        "谢菲尔德联": "谢菲联", "南安普敦": "南安普顿",
        "布里斯托城": "布里斯托尔城",
        "布里斯": "布里斯托尔城",
        "摩雷伦斯": "莫雷拉人",
        "弗洛西诺": "弗罗西诺内",
        "马竞": "马德里竞技",
        "巴伦西亚": "瓦伦西亚",
        "墨胜利": "墨尔本胜利",
        "巴黎圣曼": "巴黎圣日耳曼",
        "里奥阿维": "阿维河",
        "里斯本": "葡萄牙体育",
        "巴萨": "巴塞罗那",
        "朴次茅斯": "朴茨茅斯", "朴次茅": "朴茨茅斯",
        "巡游者": "女王公园巡游者", "女王巡游": "女王公园巡游者",
        "雷克斯": "雷克瑟姆", "雷克瑟姆": "雷克瑟姆",
        "米德尔": "米德尔斯堡", "米尔沃": "米尔沃尔",
        "普雷斯": "普雷斯顿", "布莱克": "布莱克本",
        "西布罗": "西布罗姆维奇", "南安普": "南安普顿",
        "斯托克": "斯托克城", "谢菲联": "谢菲尔德联",
        "谢周三": "谢菲尔德星期三", "哈德斯": "哈德斯菲尔德",
        "罗瑟汉": "罗瑟汉姆", "北安普": "北安普顿",
        "什鲁斯": "什鲁斯伯里", "斯蒂文": "斯蒂文尼奇",
        "曼斯菲": "曼斯菲尔德", "沃特福": "沃特福德",
        "莱顿": "莱顿东方", "森林": "诺丁汉森林",
        "枪手": "阿森纳", "大巴黎": "巴黎圣日耳曼",
        "老妇人": "尤文图斯", "大黄蜂": "多特蒙德",
    ]
    static func canonicalCn(_ team: String) -> String {
        let t = team.trimmingCharacters(in: .whitespaces)
        return cnTeamAlias[t] ?? t
    }

    /// 队名对齐积分榜：精确优先；否则前缀互含且候选唯一才认
    static func rankOf(_ team: String, _ standings: [String: Int]) -> Int? {
        let t = team.trimmingCharacters(in: .whitespaces)
        if let r = standings[t] { return r }
        if let alias = cnTeamAlias[t], let r = standings[alias] { return r }
        if let alias = cnTeamAlias[t] {
            var f2: Int? = nil
            var c2 = 0
            for (name, rank) in standings where name.count >= 2 && alias.hasPrefix(name) {
                c2 += 1
                f2 = rank
            }
            if c2 == 1 { return f2 }
        }
        var found: Int? = nil
        var candidates = 0
        for (name, rank) in standings where name.hasPrefix(t) || t.hasPrefix(name) {
            candidates += 1
            found = rank
        }
        return candidates == 1 ? found : nil
    }

    /// 联赛中文名 -> 转会市场联赛页 slug/代码
    static let tmLeague: [String: String] = [
        "英超": "premier-league/GB1", "英冠": "championship/GB2",
        "英甲": "league-one/GB3", "英乙": "league-two/GB4",
        "西甲": "laliga/ES1", "西乙": "laliga2/ES2",
        "意甲": "serie-a/IT1", "意乙": "serie-b/IT2",
        "德甲": "bundesliga/L1", "德乙": "2-bundesliga/L2",
        "法甲": "ligue-1/FR1", "法乙": "ligue-2/FR2",
        "荷甲": "eredivisie/NL1", "荷乙": "eerste-divisie/NL2",
        "葡超": "liga-portugal/PO1", "苏超": "scottish-premiership/SC1",
        "比甲": "jupiler-pro-league/BE1", "土超": "super-lig/TR1",
        "俄超": "premier-liga/RU1", "奥甲": "bundesliga/A1",
        "瑞士超": "super-league/C1", "丹超": "superligaen/DK1",
        "挪超": "eliteserien/NO1", "瑞典超": "allsvenskan/SE1",
        "芬超": "veikkausliiga/FI1", "希腊超": "super-league-1/GR1",
        "捷甲": "first-league/TS1", "波兰超": "ekstraklasa/PL1",
        "克甲": "hnl/KR1", "日职": "j1-league/JAP1",
        "韩职": "k-league-1/RSK1", "美职": "major-league-soccer/MLS1",
        "巴甲": "brasileirao-serie-a/BRA1", "阿甲": "liga-profesional/ARG1",
        "墨超": "liga-mx/MEX1", "澳超": "a-league/AUS1",
        "沙特联": "saudi-pro-league/SA1", "中超": "chinese-super-league/CSL",
        "澳A联": "a-league/AUS1", "澳洲甲": "a-league/AUS1",
        "日职联": "j1-league/JAP1", "韩K联": "k-league-1/RSK1",
        "美职业": "major-league-soccer/MLS1", "巴西甲": "brasileirao-serie-a/BRA1",
        "阿根廷甲": "liga-profesional/ARG1", "墨西哥超": "liga-mx/MEX1",
        "沙特超": "saudi-pro-league/SA1", "英格兰冠": "championship/GB2",
        "英格兰超": "premier-league/GB1", "苏格兰超": "scottish-premiership/SC1",
    ]

    /// 转会市场联赛页：英文队名 -> 全队总身价（百万欧元），俱乐部行取最后一个€数
    static func parseTmValues(_ html: String) -> [String: Double] {
        var out: [String: Double] = [:]
        for row in html.components(separatedBy: "<tr") {
            if !row.contains("/verein/") { continue }
            guard let nm = groups(#"href="[^"]*/verein/\d+[^"]*"[^>]*>([^<]+)</a>"#, row).first
            else { continue }
            let name = nm[1].trimmingCharacters(in: .whitespaces)
            var vals: [Double] = []
            for g in groups(#"€([\d.,]+)\s*([MBK])"#, row) {
                if var v = Double(g[1].replacingOccurrences(of: ",", with: "")) {
                    if g[2] == "B" { v *= 1000 } else if g[2] == "K" { v /= 1000 }
                    vals.append(v)
                }
            }
            if vals.count >= 2 && !name.isEmpty && out[name] == nil {
                out[name] = vals[vals.count - 1]
            }
        }
        return out
    }

    static let teamEnMap: [String: [String]] = {
        var map: [String: [String]] = [:]
        for line in teamEnTable.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1)
            if parts.count != 2 { continue }
            let ens = parts[1].split(separator: "|").map { String($0) }
            for cn in parts[0].split(separator: "/") {
                map[String(cn).trimmingCharacters(in: .whitespaces)] = ens
            }
        }
        return map
    }()

    /// 中文队名 -> 英文名候选；截断名是表内别名前缀且候选唯一才认
    static func englishNames(_ cnTeam: String) -> [String]? {
        let t = cnTeam.trimmingCharacters(in: .whitespaces)
        if let hit = teamEnMap[t] { return hit }
        if t.count < 2 { return nil }
        var found: [String]? = nil
        var candidates = 0
        for (cn, ens) in teamEnMap where cn.hasPrefix(t) {
            if found == nil || found! != ens {
                candidates += 1
                found = ens
            }
        }
        return candidates == 1 ? found : nil
    }

    // 当日持久化缓存（按联赛/球队+日期，当天重复进入不重拉，同步安卓 v1.75）
    static func todayKey() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "zh_CN")
        return f.string(from: Date())
    }
    static func loadDailyCache(_ key: String) -> [String: String]? {
        guard let raw = UserDefaults.standard.string(
            forKey: "cache_\(todayKey())_\(key)"), !raw.isEmpty else { return nil }
        var out: [String: String] = [:]
        for line in raw.split(separator: "\n") {
            if let eq = line.lastIndex(of: "=") {
                out[String(line[..<eq])] = String(line[line.index(after: eq)...])
            }
        }
        return out.isEmpty ? nil : out
    }
    static func saveDailyCache(_ key: String, _ map: [String: String]) {
        if map.isEmpty { return }
        let raw = map.map { "\($0.key)=\($0.value)" }.joined(separator: "\n")
        UserDefaults.standard.set(raw, forKey: "cache_\(todayKey())_\(key)")
    }

    // 懂球帝身价（国内可达，首选源；转会市场兜底，同步安卓 v1.75）
    static var dqdValueCache: [String: Double] = [:]
    // 懂球帝搜索名与全名不一致的队(实测: 西布罗姆维奇搜不到, 懂球帝叫西布朗)
    static let dqdSearchName: [String: String] = [
        "西布罗姆维奇": "西布朗", "布莱克本": "布莱克本流浪者",
        "博尔顿": "博尔顿流浪者",
    ]
    static func dongqiudiValue(_ team: String) async -> Double? {
        let canon = canonicalCn(team)
        if canon.isEmpty { return nil }
        if let v = dqdValueCache[canon] { return v }
        let searchName = dqdSearchName[canon] ?? canon
        let kw = searchName.addingPercentEncoding(
            withAllowedCharacters: .urlQueryAllowed) ?? canon
        guard let json = try? await get(
            "https://api.dongqiudi.com/search?keywords=\(kw)",
            referer: "https://m.dongqiudi.com/", timeout: 5),
            let teamId = parseDqdTeamId(json, canon: searchName,
                                        raw: team.trimmingCharacters(in: .whitespaces)),
            let page = try? await get(
                "https://m.dongqiudi.com/en/market-values/team/\(teamId)",
                referer: "https://m.dongqiudi.com/", timeout: 5),
            let v = parseDqdValue(page), v > 0 else { return nil }
        dqdValueCache[canon] = v
        return v
    }
    static func parseDqdTeamId(_ json: String, canon: String, raw: String) -> String? {
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let teams = obj["teams"] as? [[String: Any]] else { return nil }
        var fallback: String? = nil
        var fallbackCount = 0
        for o in teams {
            let name = ((o["team_name"] as? String) ?? "")
                .replacingOccurrences(of: "<[^>]+>", with: "",
                                      options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            if name.contains("女足") || name.contains("U21") || name.contains("U23")
                || name.contains("U19") || name.contains("青年") { continue }
            guard let id = o["team_id"] as? String, !id.isEmpty else { continue }
            if name == canon || name == raw { return id }
            if name.count >= 2, name.hasPrefix(canon) || canon.hasPrefix(name) {
                fallbackCount += 1
                fallback = id
            }
        }
        return fallbackCount == 1 ? fallback : nil
    }
    static func parseDqdValue(_ html: String) -> Double? {
        // 只认 worth €xm combined 全队总价; 首个 worth 可能是最高身价球员
        for pat in [#"worth\s*€([\d.,]+)\s*([mk])\s+combined"#,
                    #"€([\d.,]+)\s*([mk])[^<]{0,40}Total value"#] {
            if let g = groups(pat, html).first, var v = Double(
                g[1].replacingOccurrences(of: ",", with: "")) {
                if g[2].lowercased() == "k" { v /= 1000 }
                return v > 0 ? v : nil
            }
        }
        return nil
    }
    /// 并行预拉懂球帝身价（当日缓存先行）
    static func prefetchDqdValues(_ teams: [String]) async {
        if let daily = loadDailyCache("dqd_values2") {
            for (k, v) in daily where dqdValueCache[k] == nil {
                if let d = Double(v) { dqdValueCache[k] = d }
            }
        }
        var uniq: [String] = []
        for t in teams {
            let c = canonicalCn(t)
            if !c.isEmpty, dqdValueCache[c] == nil, !uniq.contains(t) { uniq.append(t) }
        }
        await withTaskGroup(of: Void.self) { group in
            for t in uniq {
                group.addTask { _ = await dongqiudiValue(t) }
            }
        }
        saveDailyCache("dqd_values2",
                       dqdValueCache.mapValues { String($0) })
    }

    static func fmtTeamValue(_ millions: Double) -> String {
        millions >= 100 ? String(format: "€%.2f亿", millions / 100.0) : String(format: "€%.0f万", millions * 100)
    }

    static func teamInfoText(_ team: String, leagueName: String,
                             standings: [String: Int]?, values: [String: Double]?) -> String {
        return teamInfoText(team, leagueName: leagueName, standings: standings,
                            tmStandings: nil, values: values)
    }
    static func teamInfoText(_ team: String, leagueName: String,
                             standings: [String: Int]?,
                             tmStandings: [String: Int]?,
                             values: [String: Double]?) -> String {
        var parts: [String] = []
        var rank: Int? = nil
        if let standings = standings {
            rank = rankOf(team, standings)
        }
        if rank == nil, let tmStandings = tmStandings, !tmStandings.isEmpty,
           let ens = englishNames(team) {
            for en in ens {
                if let r = tmStandings[en.trimmingCharacters(in: .whitespaces)] {
                    rank = r
                    break
                }
            }
        }
        if let rank = rank, !leagueName.isEmpty {
            parts.append("\(leagueName)\(rank)")
        }
        if let dqd = dqdValueCache[canonicalCn(team)], dqd > 0 {
            parts.append(fmtTeamValue(dqd))
            return parts.joined(separator: " · ")
        }
        if let values = values, !values.isEmpty, let ens = englishNames(team) {
            for en in ens {
                if let v = values[en.trimmingCharacters(in: .whitespaces)], v > 0 {
                    parts.append(fmtTeamValue(v))
                    break
                }
            }
        }
        return parts.joined(separator: " · ")
    }

    /// 每队信息行[[主,客]]：排名（500积分榜）+ 身价（转会市场），按联赛缓存，拉不到为空串
    static var lastTeamInfoDiag = "解析失败"
    static func teamInfo(matches: [MatchItem]) async -> [[String]] {
        guard let html = try? await getGBK("https://trade.500.com/sfc/",
                                           referer: "https://trade.500.com/") else {
            lastTeamInfoDiag = "数据源无响应"
            return []
        }
        var diagLeagues = 0, diagStandings = 0, diagValues = 0
        let leagues = parseSfcLeagues(html)
        await prefetchDqdValues(matches.flatMap { [$0.home, $0.away] })
        await prefetchTmLeagues(leagues.compactMap { tmLeague[$0.name] })
        var standingsCache: [String: [String: Int]] = [:]
        var out: [[String]] = []
        for i in matches.indices {
            if i >= 14 { break }
            let leagueName = i < leagues.count ? leagues[i].name : ""
            let leagueId = i < leagues.count ? leagues[i].id : ""
            var standings: [String: Int]? = nil
            if !leagueId.isEmpty {
                if standingsCache[leagueId] == nil {
                    var parsed: [String: Int] = [:]
                    if let daily = loadDailyCache("stand_\(leagueId)") {
                        for (k, v) in daily { if let r = Int(v) { parsed[k] = r } }
                    }
                    if parsed.isEmpty,
                       let page = try? await getGBK(
                        "https://liansai.500.com/zuqiu-\(leagueId)/",
                        referer: "https://trade.500.com/sfc/", timeout: 5) {
                        parsed = parse500Standings(page)
                        saveDailyCache("stand_\(leagueId)",
                                       parsed.mapValues { String($0) })
                    }
                    standingsCache[leagueId] = parsed
                }
                standings = standingsCache[leagueId]
            }
            var values: [String: Double]? = nil
            var tmStandings: [String: Int]? = nil
            if let tmPath = tmLeague[leagueName] {
                await loadTmLeague(tmPath)
                values = tmValueCache[tmPath]
                tmStandings = tmStandCache[tmPath]
            }
            if !leagueName.isEmpty { diagLeagues += 1 }
            diagStandings += standings?.count ?? 0
            diagValues += values?.count ?? 0
            out.append([
                teamInfoText(matches[i].home, leagueName: leagueName,
                             standings: standings, tmStandings: tmStandings, values: values),
                teamInfoText(matches[i].away, leagueName: leagueName,
                             standings: standings, tmStandings: tmStandings, values: values),
            ])
        }
        lastTeamInfoDiag = diagLeagues == 0 ? "联赛解析失败"
            : (diagStandings == 0 && diagValues == 0) ? "数据源无响应"
            : diagStandings == 0 ? "积分榜解析失败" : "队名未对上"
        return out
    }

    /// 转会市场联赛页积分榜：英文短名 -> 排名（无€行，积分榜在射手榜前先到先得）
    static func parseTmStandings(_ html: String) -> [String: Int] {
        var out: [String: Int] = [:]
        for row in html.components(separatedBy: "<tr") {
            if row.contains("€") || !row.contains("/verein/") { continue }
            guard let rm = groups(#"<td[^>]*>\s*(\d{1,2})\s*</td>"#, row).first,
                  let rank = Int(rm[1]) else { continue }
            var name = ""
            for g in groups(#"href="[^"]*/verein/\d+[^"]*"[^>]*>([^<]+)</a>"#, row) {
                let t = g[1].trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { name = t; break }
            }
            if !name.isEmpty && out[name] == nil { out[name] = rank }
        }
        return out
    }

    // 转会市场联赛页缓存（进程内，任九/竞彩/北单共用）
    static var tmValueCache: [String: [String: Double]] = [:]
    static var tmStandCache: [String: [String: Int]] = [:]
    static func prefetchTmLeagues(_ tmPaths: [String]) async {
        let uniq = Array(Set(tmPaths))
        await withTaskGroup(of: Void.self) { group in
            for tp in uniq { group.addTask { await loadTmLeague(tp) } }
        }
    }
    static func loadTmLeague(_ tmPath: String) async {
        if let cached = tmValueCache[tmPath], !cached.isEmpty { return }
        let key = tmPath.replacingOccurrences(of: "/", with: "_")
        let dv = loadDailyCache("tmv_\(key)")
        let ds = loadDailyCache("tms_\(key)")
        if dv != nil || ds != nil {
            var v2: [String: Double] = [:]
            if let dv = dv { for (k, v) in dv { if let d = Double(v) { v2[k] = d } } }
            var s2: [String: Int] = [:]
            if let ds = ds { for (k, v) in ds { if let r = Int(v) { s2[k] = r } } }
            tmValueCache[tmPath] = v2
            tmStandCache[tmPath] = s2
            return
        }
        var values: [String: Double] = [:]
        var standings: [String: Int] = [:]
        // 多域名兜底：co.uk 国内常连不上，依次试 .com/.com.cn（同步安卓 v1.74）
        for domain in ["www.transfermarkt.co.uk", "www.transfermarkt.com",
                       "www.transfermarkt.com.cn"] {
            let url = "https://\(domain)/"
                + tmPath.replacingOccurrences(of: "/", with: "/startseite/wettbewerb/")
            if let page = try? await get(url, referer: "https://\(domain)/", timeout: 5) {
                values = parseTmValues(page)
                standings = parseTmStandings(page)
                if !values.isEmpty || !standings.isEmpty { break }
            }
        }
        tmValueCache[tmPath] = values
        tmStandCache[tmPath] = standings
        saveDailyCache("tmv_\(key)", values.mapValues { String($0) })
        saveDailyCache("tms_\(key)", standings.mapValues { String($0) })
    }

    /// 竞彩/北单每队信息行[[主,客]]：联赛名用场次已有联赛，
    /// 排名+身价同走转会市场联赛页，按联赛缓存（同步安卓 v1.73）
    static func jcTeamInfo(matches: [MatchItem]) async -> [[String]] {
        await prefetchDqdValues(matches.flatMap { [$0.home, $0.away] })
        await prefetchTmLeagues(matches.compactMap {
            tmLeague[$0.league.trimmingCharacters(in: .whitespaces)] })
        var out: [[String]] = []
        for m in matches {
            let leagueName = m.league.trimmingCharacters(in: .whitespaces)
            guard let tmPath = tmLeague[leagueName] else {
                out.append(["", ""])
                continue
            }
            await loadTmLeague(tmPath)
            let values = tmValueCache[tmPath]
            let standings = tmStandCache[tmPath]
            out.append([
                teamInfoText(m.home, leagueName: leagueName,
                             standings: standings, values: values),
                teamInfoText(m.away, leagueName: leagueName,
                             standings: standings, values: values),
            ])
        }
        return out
    }

    /// 排名身价本地持久化：按期号缓存（与欧赔一致，不串期）
    static func saveTeamInfo(issue: String, info: [[String]]) {
        guard !issue.isEmpty, let d = try? JSONEncoder().encode(info) else { return }
        UserDefaults.standard.set(d, forKey: "sfcTeamInfo_\(issue)")
    }
    static func loadTeamInfo(issue: String) -> [[String]] {
        guard !issue.isEmpty,
              let d = UserDefaults.standard.data(forKey: "sfcTeamInfo_\(issue)"),
              let v = try? JSONDecoder().decode([[String]].self, from: d) else { return [] }
        return v
    }

    static let teamEnTable = """
阿森纳=Arsenal|Arsenal FC
曼城=Man City|Manchester City
曼联=Man Utd|Manchester United
利物浦=Liverpool|Liverpool FC
切尔西=Chelsea|Chelsea FC
热刺/托特纳姆热刺=Tottenham|Tottenham Hotspur
纽卡斯尔/纽卡=Newcastle|Newcastle United
阿斯顿维拉/维拉=Aston Villa
布莱顿=Brighton|Brighton & Hove Albion
西汉姆联/西汉姆=West Ham|West Ham United
埃弗顿=Everton|Everton FC
狼队/伍尔弗/伍尔弗汉普顿=Wolves|Wolverhampton Wanderers
水晶宫=Crystal Palace
富勒姆=Fulham|Fulham FC
布伦特福德=Brentford|Brentford FC
伯恩茅斯=Bournemouth|AFC Bournemouth
诺丁汉森林/森林=Nott'm Forest|Nottingham Forest
莱斯特城/莱切斯特=Leicester|Leicester City
南安普顿/南安普敦/南安普=Southampton|Southampton FC
伊普斯维奇=Ipswich|Ipswich Town
利兹联=Leeds|Leeds United
伯恩利=Burnley|Burnley FC
桑德兰=Sunderland|Sunderland AFC
考文垂=Coventry|Coventry City
赫尔城=Hull|Hull City
米德尔斯堡/米德尔=Middlesbrough|Middlesbrough FC
斯托克城/斯托克=Stoke|Stoke City
西布罗姆维奇/西布朗=West Brom|West Bromwich Albion
伯明翰=Birmingham|Birmingham City
谢菲联/谢菲尔德联=Sheff Utd|Sheffield United
斯旺西=Swansea|Swansea City
诺维奇=Norwich|Norwich City
雷克瑟姆/雷克瑟姆/雷克斯=Wrexham|Wrexham AFC
女王公园/女王公园巡游者/巡游者/女王巡游=QPR|Queens Park Rangers
沃特福德=Watford|Watford FC
米尔沃尔/米尔沃=Millwall|Millwall FC
布里斯托尔城/布里斯托城=Bristol City
布里斯托流浪=Bristol Rovers
德比郡=Derby|Derby County
普雷斯顿/普雷斯=Preston|Preston North End
布莱克本/布莱克=Blackburn|Blackburn Rovers
朴茨茅斯/朴次茅斯/朴次茅=Portsmouth|Portsmouth FC
查尔顿=Charlton|Charlton Athletic
卡迪夫城/加的夫城/加的夫=Cardiff|Cardiff City
博尔顿=Bolton|Bolton Wanderers
林肯城=Lincoln City
谢周三/谢菲尔德星期三=Sheff Wed|Sheffield Wednesday
牛津联=Oxford Utd|Oxford United
卢顿=Luton|Luton Town
普利茅斯=Plymouth|Plymouth Argyle
哈德斯菲尔德=Huddersfield|Huddersfield Town
斯托克波特=Stockport|Stockport County
雷丁=Reading|Reading FC
巴恩斯利=Barnsley|Barnsley FC
维冈/维冈竞技=Wigan|Wigan Athletic
伯顿=Burton|Burton Albion
埃克塞特=Exeter|Exeter City
彼得堡=Peterborough|Peterborough United
曼斯菲尔德=Mansfield|Mansfield Town
韦康比=Wycombe|Wycombe Wanderers
布莱克浦=Blackpool|Blackpool FC
罗瑟汉姆=Rotherham|Rotherham United
北安普顿=Northampton|Northampton Town
莱顿东方=Leyton Orient
斯蒂文尼奇=Stevenage|Stevenage FC
克劳利=Crawley|Crawley Town
剑桥联=Cambridge Utd|Cambridge United
什鲁斯伯里=Shrewsbury|Shrewsbury Town
皇家马德里/皇马=Real Madrid
巴塞罗那/巴萨=Barca|FC Barcelona|Barcelona
马德里竞技/马竞=Atletico Madrid|Atlético de Madrid|Atletico de Madrid
毕尔巴鄂/毕尔巴鄂竞技=Athletic|Atheltic Club|Athletic Club
皇家社会=Real Sociedad
比利亚雷亚尔=Villarreal|Villarreal CF
皇家贝蒂斯/贝蒂斯=Real Betis
塞维利亚=Sevilla|Sevilla FC
巴伦西亚/瓦伦西亚=Valencia|Valencia CF
赫罗纳=Girona|Girona FC
奥萨苏纳=Osasuna|CA Osasuna
塞尔塔=Celta|Celta de Vigo|Celta Vigo
马略卡=Mallorca|RCD Mallorca
赫塔费=Getafe|Getafe CF
巴列卡诺=Rayo Vallecano
阿拉维斯=Alaves|Deportivo Alavés|Alavés
西班牙人=Espanyol|RCD Espanyol
莱万特=Levante|Levante UD
埃尔切=Elche|Elche CF
奥维耶多/皇家奥维耶多=Oviedo|Real Oviedo
拉斯帕尔马斯=Las Palmas|UD Las Palmas
巴拉多利德=Valladolid|Real Valladolid
莱加内斯=Leganes|CD Leganés|Leganés
国际米兰/国米=Inter|Inter Milan
AC米兰=Milan|AC Milan
尤文图斯=Juventus
那不勒斯=Napoli|SSC Napoli
罗马=Roma|AS Roma
拉齐奥=Lazio|SS Lazio
亚特兰大=Atalanta|Atalanta BC
佛罗伦萨=Fiorentina|ACF Fiorentina
博洛尼亚=Bologna|Bologna FC
都灵=Torino|Torino FC
乌迪内斯=Udinese|Udinese Calcio
热那亚=Genoa|Genoa CFC
卡利亚里=Cagliari|Cagliari Calcio
维罗纳=Verona|Hellas Verona
帕尔马=Parma|Parma Calcio
科莫=Como|Como 1907
恩波利=Empoli|Empoli FC
莱切=Lecce|US Lecce
威尼斯=Venezia|Venezia FC
蒙扎=Monza|AC Monza
萨索洛=Sassuolo|US Sassuolo
弗洛西诺尼=Frosinone|Frosinone Calcio
克雷莫内塞=Cremonese|US Cremonese
比萨=Pisa|Pisa SC
拜仁/拜仁慕尼黑=Bayern|Bayern Munich|FC Bayern München
多特蒙德=Dortmund|Borussia Dortmund
勒沃库森=Leverkusen|Bayer 04 Leverkusen
莱比锡=RB Leipzig
斯图加特=Stuttgart|VfB Stuttgart
法兰克福=Frankfurt|Eintracht Frankfurt
沃尔夫斯堡=Wolfsburg|VfL Wolfsburg
门兴/门兴格拉德巴赫=Gladbach|Borussia Mönchengladbach
弗赖堡=Freiburg|SC Freiburg
霍芬海姆=Hoffenheim|TSG Hoffenheim
美因茨=Mainz|Mainz 05|1.FSV Mainz 05
不来梅/云达不来梅=Bremen|Werder Bremen
奥格斯堡=Augsburg|FC Augsburg
柏林联合=Union Berlin|1.FC Union Berlin
波鸿=Bochum|VfL Bochum
海登海姆=Heidenheim|1.FC Heidenheim
圣保利=St. Pauli|FC St. Pauli
基尔=Kiel|Holstein Kiel
科隆=Cologne|1.FC Köln|FC Cologne
汉堡=Hamburg|Hamburger SV
沙尔克=Schalke|Schalke 04|FC Schalke 04
巴黎圣日耳曼/巴黎=PSG|Paris Saint-Germain
马赛=Marseille|Olympique Marseille|Olympique de Marseille
摩纳哥=Monaco|AS Monaco
里尔=Lille|LOSC Lille
里昂=Lyon|Olympique Lyon
尼斯=Nice|OGC Nice
朗斯=Lens|RC Lens
雷恩=Rennes|Stade Rennais
斯特拉斯堡=Strasbourg|RC Strasbourg
图卢兹=Toulouse|Toulouse FC
布雷斯特=Brest|Stade Brestois
南特=Nantes|FC Nantes
欧塞尔=Auxerre|AJ Auxerre
昂热=Angers|SCO Angers
勒阿弗尔=Le Havre|Le Havre AC
梅斯=Metz|FC Metz
洛里昂=Lorient|FC Lorient
巴黎FC=Paris FC
特鲁瓦=Troyes|ESTAC Troyes
圣埃蒂安=Saint-Etienne|AS Saint-Étienne|Saint-Étienne
蒙彼利埃=Montpellier|Montpellier HSC
兰斯=Reims|Stade de Reims
阿贾克斯=Ajax|Ajax Amsterdam
埃因霍温=PSV|PSV Eindhoven
费耶诺德=Feyenoord|Feyenoord Rotterdam
阿尔克马尔=AZ|AZ Alkmaar
特温特=Twente|FC Twente
乌得勒支=Utrecht|FC Utrecht
本菲卡=Benfica|SL Benfica
波尔图=Porto|FC Porto
葡萄牙体育/里斯本竞技=Sporting CP|Sporting Lisbon
布拉加=Braga|SC Braga
凯尔特人=Celtic|Celtic FC
流浪者/格拉斯哥流浪者=Rangers|Rangers FC
布鲁日=Club Brugge
安德莱赫特=Anderlecht|RSC Anderlecht
亨克=Genk|KRC Genk
加拉塔萨雷=Galatasaray
费内巴切=Fenerbahce|Fenerbahçe
贝西克塔斯=Besiktas|Beşiktaş
特拉布宗=Trabzonspor
萨尔茨堡=Salzburg|RB Salzburg
巴塞尔=Basel|FC Basel
年轻人=Young Boys|BSC Young Boys
哥本哈根=Copenhagen|FC Copenhagen
中日德兰=Midtjylland|FC Midtjylland
博德闪耀=Bodo/Glimt|FK Bodø/Glimt
罗森博格=Rosenborg|Rosenborg BK
马尔默=Malmo|Malmö FF
赫尔辛基=HJK|HJK Helsinki
奥林匹亚科斯=Olympiacos|Olympiakos
帕纳辛奈科斯=Panathinaikos
布拉格斯拉维亚=Slavia Prague|SK Slavia Prague
布拉格斯巴达=Sparta Prague|AC Sparta Prague
华沙莱吉亚=Legia|Legia Warsaw
萨格勒布迪纳摩=Dinamo Zagreb|GNK Dinamo Zagreb
泽尼特=Zenit|Zenit St. Petersburg
莫斯科斯巴达=Spartak Moscow
莫斯科中央陆军=CSKA Moscow
基辅迪纳摩=Dynamo Kyiv|Dynamo Kiev
神户胜利船=Vissel Kobe
川崎前锋=Kawasaki Frontale
横滨水手=Yokohama F. Marinos
浦和红钻=Urawa|Urawa Red Diamonds
全北现代=Jeonbuk|Jeonbuk Hyundai Motors
蔚山现代=Ulsan|Ulsan HD|Ulsan Hyundai
迈阿密国际=Inter Miami|Inter Miami CF
洛杉矶FC=LAFC|Los Angeles FC
洛杉矶银河=LA Galaxy|Los Angeles Galaxy
弗拉门戈=Flamengo|CR Flamengo
帕尔梅拉斯=Palmeiras|SE Palmeiras
博塔弗戈=Botafogo|Botafogo FR
圣保罗=Sao Paulo|São Paulo FC
科林蒂安=Corinthians|SC Corinthians
河床=River Plate|CA River Plate
博卡青年=Boca Juniors|CA Boca Juniors
墨西哥美洲=Club America|Club América
蒙特雷=Monterrey|CF Monterrey
悉尼FC=Sydney FC
墨尔本胜利=Melbourne Victory
利雅得新月=Al-Hilal|Al Hilal
利雅得胜利=Al-Nassr|Al Nassr
吉达联合=Al-Ittihad|Al Ittihad
吉达国民=Al-Ahli|Al Ahli
上海海港=Shanghai Port
上海申花=Shanghai Shenhua
山东泰山=Shandong Taishan
北京国安=Beijing Guoan
成都蓉城=Chengdu Rongcheng
墨尔本城=Melbourne City|Melbourne City FC
墨尔本胜利=Melbourne Victory
西悉尼流浪者=Western Sydney|Western Sydney Wanderers
布里斯班狮吼=Brisbane Roar
阿德莱德联=Adelaide United
珀斯光荣=Perth Glory
惠灵顿凤凰=Wellington|Wellington Phoenix
中央海岸水手/中央海岸=Central Coast|Central Coast Mariners
纽卡斯尔喷气机=Newcastle Jets|Newcastle United Jets
麦克阿瑟FC/麦克阿瑟=Macarthur|Macarthur FC
奥克兰FC=Auckland FC
西部联=Western United
鹿岛鹿角=Kashima Antlers
大阪钢巴=Gamba Osaka
大阪樱花=Cerezo Osaka
名古屋鲸鱼=Nagoya Grampus
广岛三箭=Sanfrecce Hiroshima
神户胜利船2=Vissel Kobe
FC东京=FC Tokyo
柏太阳神=Kashiwa Reysol
町田泽维亚=FC Machida Zelvia|Machida Zelvia
京都不死鸟=Kyoto Sanga
福冈黄蜂=Avispa Fukuoka
清水心跳=Shimizu S-Pulse
东京绿茵=Tokyo Verdy
湘南海洋=Shonan Bellmare
新潟天鹅=Albirex Niigata
横滨FC=Yokohama FC
冈山绿雉=Fagiano Okayama
首尔FC=FC Seoul
浦项制铁=Pohang Steelers
蔚山HD=Ulsan HD
金泉尚武=Gimcheon Sangmu
江原FC=Gangwon FC
大田市民=Daejeon Hana Citizen|Daejeon Citizen
光州FC=Gwangju FC
济州联=Jeju United|Jeju SK
水原FC=Suwon FC
大邱FC=Daegu FC
安养FC=FC Anyang
"""

    /// 竞彩 / 北单在售与赛果（捷报），含各玩法赔率（手动选单用，与安卓解析一致）
    static func nowscore(mode: PlayMode) async throws -> (issue: String, matches: [MatchItem]) {
        if mode == .beidan {
            var r = try await nowscorePage(mode: mode, bdPlay: "胜平负", typeID: 5)
            for (play, tid) in [("进球数", 6), ("上下单双", 7), ("比分", 8), ("半全场", 9)] {
                if let pr = try? await nowscorePage(mode: mode, bdPlay: play, typeID: tid) {
                    for i in r.matches.indices {
                        if let om = pr.matches.first(where: {
                            $0.no == r.matches[i].no && $0.home == r.matches[i].home
                        }), let opts = om.plays[play], !opts.isEmpty {
                            r.matches[i].plays[play] = opts
                        }
                    }
                }
            }
            return r
        }
        return try await nowscorePage(mode: mode, bdPlay: "胜平负", typeID: 5)
    }

    static func bdOptions(play: String) -> [String] {
        switch play {
        case "比分":
            return ["1:0","2:0","2:1","3:0","3:1","3:2","4:0","4:1","4:2","胜其他",
                    "0:0","1:1","2:2","3:3","平其他",
                    "0:1","0:2","1:2","0:3","1:3","2:3","0:4","1:4","2:4","负其他"]
        case "进球数": return ["0","1","2","3","4","5","6","7+"]
        case "半全场": return ["胜胜","胜平","胜负","平胜","平平","平负","负胜","负平","负负"]
        case "上下单双": return ["上单","上双","下单","下双"]
        default: return ["胜","平","负"]
        }
    }

    static func nowscorePage(mode: PlayMode, bdPlay: String, typeID: Int)
        async throws -> (issue: String, matches: [MatchItem]) {
        let url = mode == .beidan
            ? "https://cp.nowscore.com/buy/DanChang.aspx?TypeID=\(typeID)"
            : "https://cp.nowscore.com/buy/JingCaiHunhe.aspx"
        let html = try await get(url, referer: "https://cp.nowscore.com/")
        let issue = groups(#"/sp/danchang/(\d+)_"#, html).first?[1] ?? ""
        var out: [MatchItem] = []
        let rows = html.components(separatedBy: "<tr id=\"row_")
        for seg in rows.dropFirst() {
            guard let home = groups(#"id="HomeTeam_\d+">([^<]+)</a>"#, seg).first?[1],
                  let away = groups(#"id="GuestTeam_\d+">([^<]+)</a>"#, seg).first?[1] else { continue }
            var no = groups(#"<img[^>]*>(\d+)</td>"#, seg).first?[1] ?? "\(out.count + 1)"
            if mode == .jingcai, let w = groups(#"name="周([一二三四五六日天])""#, seg).first?[1],
               let n = Int(no) {
                no = "周\(w)\(String(format: "%03d", n))"
            }
            let league = groups(#"gamename="([^"]*)""#, seg).first?[1] ?? ""
            let poly = Int(groups(#"polygoal="(-?\d+)""#, seg).first?[1] ?? "") ?? 0
            let canSale = groups(#"cansale="(\w+)""#, seg).first?[1] == "true"
            let time = groups(#"display:none;?">([^<]+)</td>"#, seg).first?[1] ?? ""
            var score = ""
            if let sc = groups(#">(\d{1,2})\s*[:：]\s*(\d{1,2})<"#, seg).first {
                score = "\(sc[1]):\(sc[2])"
            }
            var plays: [String: [OddsOption]] = [:]
            if mode == .jingcai {
                // 详情表 hunhe 行: 5胜平负 1让球 3进球数 4半全场 2比分
                for chunk in seg.components(separatedBy: "<tr class=\"hunhe_").dropFirst() {
                    guard let cls = chunk.first.flatMap({ Int(String($0)) }) else { continue }
                    let play = [5: "胜平负", 1: "让球", 3: "进球数", 4: "半全场", 2: "比分"][cls] ?? ""
                    if play.isEmpty { continue }
                    var opts = plays[play] ?? []
                    for c in groups(#"id="cell_\d+_\d+"><b>([^<]+)</b><br><span[^>]*>([\d.]+)</span>"#, chunk) {
                        var label = c[1].trimmingCharacters(in: .whitespaces)
                        if play == "让球" {
                            label = label == "胜" ? "让胜" : label == "平" ? "让平" : "让负"
                        }
                        if !opts.contains(where: { $0.label == label }) {
                            opts.append(OddsOption(label: label, odds: c[2]))
                        }
                    }
                    if !opts.isEmpty { plays[play] = opts }
                }
            } else if bdPlay == "胜平负" {
                let labels = poly != 0 ? ["让胜", "让平", "让负"] : ["胜", "平", "负"]
                var opts: [OddsOption] = []
                for k in 1...3 {
                    if let c = groups("id=\"cell_\\d+_\(k)\"[^>]*>\\s*<span[^>]*>([\\d.]+)</span>", seg).first {
                        opts.append(OddsOption(label: labels[k - 1], odds: c[1]))
                    }
                }
                if !opts.isEmpty { plays["胜平负"] = opts }
            } else {
                // 北单其他玩法页单元格：带标签用标签，无标签按序号映射
                let expect = bdOptions(play: bdPlay)
                var cells: [(Int, String, String)] = []
                for c in groups(#"id="cell_\d+_(\d+)"[^>]*>(.*?)</td>"#, seg) {
                    guard let odds = groups(#"<span[^>]*>\s*([\d.]+)\s*</span>"#, c[2]).first?[1],
                          let idx = Int(c[1]) else { continue }
                    var label = groups(#"<b[^>]*>([^<]+)</b>"#, c[2]).first?[1] ?? ""
                    label = label.trimmingCharacters(in: .whitespaces)
                        .replacingOccurrences(of: "其它", with: "其他")
                        .replacingOccurrences(of: "+", with: "")
                        .replacingOccurrences(of: "-", with: "")
                    if label.hasSuffix("球") { label = String(label.dropLast()) }
                    cells.append((idx, label, odds))
                }
                cells.sort { $0.0 < $1.0 }
                var opts: [OddsOption] = []
                let labeled = cells.filter { expect.contains($0.1) }.count
                if labeled >= max(2, expect.count / 2) {
                    for c in cells where expect.contains(c.1)
                        && !opts.contains(where: { $0.label == c.1 }) {
                        opts.append(OddsOption(label: c.1, odds: c.2))
                    }
                    opts.sort { expect.firstIndex(of: $0.label)! < expect.firstIndex(of: $1.label)! }
                } else if cells.count == expect.count {
                    opts = zip(expect, cells).map { OddsOption(label: $0.0, odds: $0.1.2) }
                }
                if !opts.isEmpty { plays[bdPlay] = opts }
            }
            out.append(MatchItem(no: no, home: home.trimmingCharacters(in: .whitespaces),
                                 away: away.trimmingCharacters(in: .whitespaces),
                                 league: league, time: time.trimmingCharacters(in: .whitespaces),
                                 score: score, handicap: poly, plays: plays,
                                 single: seg.contains("单关") || seg.contains("dantiao")
                                     || seg.contains("isSingle"),
                                 canSale: canSale))
            if out.count >= 150 { break }
        }
        return (issue, out)
    }

    /// 在线更新检查（与安卓共用主机 version.json；IPA 本身需自签/TestFlight 分发）
    static func checkUpdate() async -> String {
        do {
            let s = try await get("http://www.qx169.cn/huobao/version.json", referer: "http://www.qx169.cn/")
            let name = groups(#""versionName"\s*:\s*"([^"]+)""#, s).first?[1] ?? "?"
            let notes = groups(#""notes"\s*:\s*"([^"]*)""#, s).first?[1] ?? ""
            let cur = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
            return name == cur ? "已是最新版 v\(cur)" : "主机版本 v\(name)（\(notes)），本机 v\(cur)。iOS 需用新 IPA 自签或 TestFlight 更新。"
        } catch {
            return "检查更新失败：\(error.localizedDescription)"
        }
    }
}
