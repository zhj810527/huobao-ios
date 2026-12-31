import Foundation
import Vision
import UIKit

enum OCRService {
    static func recognize(_ image: UIImage) async -> String {
        guard let cg = image.cgImage else { return "" }
        return await withCheckedContinuation { cont in
            let req = VNRecognizeTextRequest { request, _ in
                let lines = (request.results as? [VNRecognizedTextObservation] ?? [])
                    .compactMap { $0.topCandidates(1).first?.string }
                cont.resume(returning: lines.joined(separator: "\n"))
            }
            req.recognitionLevel = .accurate
            req.recognitionLanguages = ["zh-Hans", "en-US"]
            req.usesLanguageCorrection = false
            let handler = VNImageRequestHandler(cgImage: cg, options: [:])
            DispatchQueue.global(qos: .userInitiated).async {
                try? handler.perform([req])
            }
        }
    }

    /// OCR 错字归一（与安卓一致）：克彩足球/单场圖定/周四O01
    static func normalize(_ text: String) -> String {
        var t = text.replacingOccurrences(of: "克彩足球", with: "竞彩足球")
            .replacingOccurrences(of: "克彩", with: "竞彩")
            .replacingOccurrences(of: "单场圖定", with: "单场固定")
            .replacingOccurrences(of: "单场图定", with: "单场固定")
        t = t.replacingOccurrences(of: #"(周[一二三四五六日天])[Oo](\d{2})(?!\d)"#,
                                   with: "${1}0$2", options: .regularExpression)
        return t
    }

    /// 多票同图切分：期号头「第2612311期」出现两次以上按期号切（两张单场
    /// 比分票上下叠放，第二张票头竞读成克、单场固定无过关字样，旧版串成
    /// 第一张金额配第二张选号）；无期号头时按「N场-单场固定」切。
    static func splitTickets(_ text: String) -> [String] {
        let norm = normalize(text)
        for pattern in [#"第\s*\d{5,7}\s*期"#, #"\d+\s*场\s*-?\s*单场固定"#] {
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            let ns = norm as NSString
            let starts = re.matches(in: norm,
                                    range: NSRange(location: 0, length: ns.length))
                .map { $0.range.location }
            guard starts.count >= 2 else { continue }
            var cuts = [0]
            for s in starts.dropFirst() where s - (cuts.last ?? 0) > 60 { cuts.append(s) }
            guard cuts.count >= 2 else { continue }
            return cuts.enumerated().map { i, from in
                let to = i + 1 < cuts.count ? cuts[i + 1] : ns.length
                return ns.substring(with: NSRange(location: from, length: to - from))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }.filter { !$0.isEmpty }
        }
        return [norm]
    }

    static func parseTickets(_ text: String) -> [Scheme] {
        splitTickets(text).map { parseTicket($0) }
    }

    /// 票面玩法/期号/注数金额粗解析；选号逐场解析不如安卓版完整，原文随方案保存供核对。
    static func parseTicket(_ text0: String) -> Scheme {
        let text = normalize(text0)
        let t = text.replacingOccurrences(of: " ", with: "")
        var mode: PlayMode = .jingcai
        if t.contains("任选9") || t.contains("任九") { mode = .renjiu }
        else if t.contains("胜负彩") || t.contains("14场") { mode = .shengfucai }
        else if t.contains("北京单场") || t.contains("单场") && t.contains("第") && !t.contains("竞彩") { mode = .beidan }
        let issue = DataService.groups(#"第(\d{5,7})期"#, t).first?[1] ?? ""
        let amount = Int(DataService.groups(#"合计(\d+)元"#, t).first?[1] ?? "") ?? 0
        let notes = Int(DataService.groups(#"共(\d+)注"#, t).first?[1] ?? "") ?? 0
        // 单场固定=单关，倍数取票面「N倍」；比分选号 (3:1)@35.00/(3:1)035,00
        let isSingleFixed = t.contains("单场固定")
        let multiple = Int(DataService.groups(#"单场固定(\d+)倍"#, t).first?[1] ?? "") ?? 1
        let scorePicks = DataService.groups(
            #"\((\d+:\d+)\)(?:@|0)?(\d+(?:[.,]\d{2,3})?)?元"#, t)
        var picks: [Pick] = []
        for g in DataService.groups(#"(周[一二三四五六日天]\d{3})"#, t) {
            if !picks.contains(where: { $0.no == g[1] }) {
                // 选号被涂掉读不到时不编，留空提示核对原文
                let sp = picks.count < scorePicks.count ? scorePicks[picks.count] : nil
                picks.append(Pick(no: g[1], match: "",
                                  play: t.contains("比分") ? "比分" : "扫票",
                                  selection: sp?[1] ?? "选号未识别，请核对原文",
                                  odds: sp.flatMap {
                                      Double($0[2].replacingOccurrences(of: ",", with: "."))
                                  }))
            }
        }
        return Scheme(mode: mode, issue: issue, picks: picks,
                      notes: max(notes, 1), amount: max(amount, 2),
                      multiple: max(multiple, 1),
                      pass: isSingleFixed ? "单关" : "",
                      source: "扫票", rawText: text)
    }
}
