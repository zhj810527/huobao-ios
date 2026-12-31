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
        case .renjiu: return "target"
        case .shengfucai: return "trophy.fill"
        case .jingcai: return "soccerball"
        case .beidan: return "dice.fill"
        }
    }
    var isTraditional: Bool { self == .renjiu || self == .shengfucai }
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
    var title: String { "\(home) vs \(away)" }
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
