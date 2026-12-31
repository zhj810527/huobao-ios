import Foundation

@MainActor
final class Store: ObservableObject {
    @Published var schemes: [Scheme] = [] { didSet { save("schemes", schemes) } }
    @Published var trash: [Scheme] = [] { didSet { save("trash", trash) } }

    init() {
        schemes = load("schemes")
        trash = load("trash")
    }
    private func load(_ key: String) -> [Scheme] {
        guard let d = UserDefaults.standard.data(forKey: key),
              let v = try? JSONDecoder().decode([Scheme].self, from: d) else { return [] }
        return v
    }
    private func save(_ key: String, _ v: [Scheme]) {
        if let d = try? JSONEncoder().encode(v) { UserDefaults.standard.set(d, forKey: key) }
    }
    func add(_ s: Scheme) { schemes.insert(s, at: 0) }
    func moveToTrash(_ s: Scheme) {
        schemes.removeAll { $0.id == s.id }
        trash.insert(s, at: 0)
    }
    /// 只清当前玩法（进回收站）；mode 为 nil 才全清
    func clear(mode: PlayMode?) {
        let hit = schemes.filter { mode == nil || $0.mode == mode }
        trash.insert(contentsOf: hit, at: 0)
        schemes.removeAll { mode == nil || $0.mode == mode }
    }
    func restore(_ s: Scheme) {
        trash.removeAll { $0.id == s.id }
        schemes.insert(s, at: 0)
    }
    func deleteForever(_ s: Scheme) { trash.removeAll { $0.id == s.id } }
    func emptyTrash() { trash.removeAll() }
}
