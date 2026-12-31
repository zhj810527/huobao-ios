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

    /// 票面玩法/期号/注数金额粗解析；选号逐场解析不如安卓版完整，原文随方案保存供核对。
    static func parseTicket(_ text: String) -> Scheme {
        let t = text.replacingOccurrences(of: " ", with: "")
        var mode: PlayMode = .jingcai
        if t.contains("任选9") || t.contains("任九") { mode = .renjiu }
        else if t.contains("胜负彩") || t.contains("14场") { mode = .shengfucai }
        else if t.contains("北京单场") || t.contains("单场") && t.contains("第") && !t.contains("竞彩") { mode = .beidan }
        let issue = DataService.groups(#"第(\d{5,7})期"#, t).first?[1] ?? ""
        let amount = Int(DataService.groups(#"合计(\d+)元"#, t).first?[1] ?? "") ?? 0
        let notes = Int(DataService.groups(#"共(\d+)注"#, t).first?[1] ?? "") ?? 0
        var picks: [Pick] = []
        for g in DataService.groups(#"(周[一二三四五六日天]\d{3})"#, t) {
            if !picks.contains(where: { $0.no == g[1] }) {
                picks.append(Pick(no: g[1], match: "", play: "扫票", selection: "见原文"))
            }
        }
        return Scheme(mode: mode, issue: issue, picks: picks,
                      notes: max(notes, 1), amount: max(amount, 2),
                      source: "扫票", rawText: text)
    }
}
