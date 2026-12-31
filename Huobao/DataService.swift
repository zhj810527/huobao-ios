import Foundation

/// 数据源与安卓版一致：新浪胜负彩对阵表、捷报竞彩/北单页。
/// 页面结构变化时解析会变少，界面会明说拉到几场，不凑数、不编造。
enum DataService {
    static func get(_ url: String, referer: String) async throws -> String {
        var req = URLRequest(url: URL(string: url)!)
        req.timeoutInterval = 15
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        req.setValue(referer, forHTTPHeaderField: "Referer")
        let (data, _) = try await URLSession.shared.data(for: req)
        return String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1) ?? ""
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

    /// 任九/胜负彩当期对阵（新浪）
    static func traditional() async throws -> (issue: String, matches: [MatchItem]) {
        let html = try await get("https://view.lottery.sina.com.cn/lottery_index/sfc/index/?num=&dpc=1",
                                 referer: "https://lottery.sina.com.cn/")
        let teams = groups(#"name="team\[\d+\]" value="([^"]+)""#, html).map { $0[1] }
        var out: [MatchItem] = []
        var i = 0
        while i + 1 < teams.count && out.count < 14 {
            out.append(MatchItem(no: "\(out.count + 1)场", home: teams[i], away: teams[i + 1]))
            i += 2
        }
        let issue = groups(#"value="(\d{5})"\s*selected>第\d{5}期"#, html).first?[1] ?? ""
        return (issue, out)
    }

    /// 竞彩 / 北单在售与赛果（捷报）
    static func nowscore(mode: PlayMode) async throws -> (issue: String, matches: [MatchItem]) {
        let url = mode == .beidan
            ? "https://cp.nowscore.com/buy/DanChang.aspx?TypeID=5"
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
            var score = ""
            if let s = groups(#">(\d{1,2})\s*[:：]\s*(\d{1,2})<"#, seg).first {
                score = "\(s[1]):\(s[2])"
            }
            out.append(MatchItem(no: no, home: home.trimmingCharacters(in: .whitespaces),
                                 away: away.trimmingCharacters(in: .whitespaces),
                                 league: league, score: score, handicap: poly))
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
