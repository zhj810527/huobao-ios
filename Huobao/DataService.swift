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
        var out: [[Double]] = []
        for id in ids {
            var odds: [Double] = []
            if let page = try? await getGBK("https://odds.500.com/fenxi/ouzhi-\(id).shtml",
                                            referer: "https://trade.500.com/sfc/") {
                odds = parseAvgOdds(page)
            }
            out.append(odds)
        }
        return out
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
