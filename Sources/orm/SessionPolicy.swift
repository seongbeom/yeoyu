import Foundation
import SwiftUI

// Preferences belong to YEOYU. Only a directory identity is saved on explicit
// request. A session override always has priority and expires with its owner.
enum SessionTier: String, Codable, CaseIterable {
  case focus, normal, background
  var title: String {
    switch self {
    case .focus: return "우선"
    case .normal: return "기본"
    case .background: return "백그라운드"
    }
  }
  var priority: Int { self == .focus ? 1 : self == .background ? -1 : 0 }
  var limits: (cpu: Int, memory: Int)? {
    guard self == .background else { return nil }
    return (max(100, cores * 10), max(1024, Int(ProcessInfo.processInfo.physicalMemory >> 23)))
  }
}

struct SessionBudget: Codable {
  let root: Identity
  let tier: SessionTier
  let time: Double
  let exceeded: Bool
  init(_ tree: AgentTree, tier: SessionTier, now: Double) {
    self.root = tree.id
    self.tier = tier
    self.time = now
    if let limits = tier.limits {
      let points = tree.history.suffix(2)
      exceeded =
        points.count == 2
        && points.allSatisfy {
          (0..<9).contains(now - $0.time)
            && (($0.cpu ?? 0) >= Double(limits.cpu) || $0.memory >= Double(limits.memory))
        }
    } else {
      exceeded = false
    }
  }
}

struct SessionPreferences {
  var overrides = [Identity: SessionTier]()
  var projects = [String: SessionTier]()
  static let key = "SessionBudgetProjects"
  static func token(_ path: String?) -> String? {
    var st = stat()
    guard let path, path.hasPrefix("/"), path != "/", lstat(path, &st) == 0,
      st.st_mode & S_IFMT == S_IFDIR, st.st_uid == getuid()
    else { return nil }
    return "\(st.st_dev)-\(st.st_ino)-\(st.st_birthtimespec.tv_sec)-\(st.st_birthtimespec.tv_nsec)"
  }
  func tier(_ tree: AgentTree) -> SessionTier {
    if let current = overrides[tree.id] { return current }
    guard !projects.isEmpty, let token = Self.token(tree.project) else { return .normal }
    return projects[token] ?? .normal
  }
  func readings(_ report: WatchReport, now: Double) -> [SessionBudget] {
    report.trees.compactMap { tree in
      guard tree.live else { return nil }
      let tier = tier(tree)
      return tier == .normal ? nil : SessionBudget(tree, tier: tier, now: now)
    }
  }
}

extension Scheduler {
  func budget(_ id: Identity?, now: Double) -> SessionBudget? {
    guard let id else { return nil }
    return budgets?.first { $0.root == id && (0..<10).contains(now - $0.time) }
  }
  func budgetBlock(_ job: Lease, now: Double) -> String? {
    guard let budget = budget(job.budgetRoot, now: now), budget.tier == .background else {
      return nil
    }
    if budget.exceeded { return "백그라운드 CPU·메모리 예산 초과" }
    if jobs.contains(where: { $0.budgetRoot == budget.root && $0.granted > 0 }) {
      return "백그라운드 세션 · 한 번에 하나씩"
    }
    return nil
  }
}

struct BudgetMenu: View {
  @ObservedObject var m: Monitor
  let tree: AgentTree
  var body: some View {
    let tier = m.preferences.tier(tree)
    Menu {
      ForEach(SessionTier.allCases, id: \.self) { option in
        Button((tier == option ? "✓ " : "") + option.title) {
          m.setBudget(option, tree: tree, project: false)
        }
      }
      if SessionPreferences.token(tree.project) != nil {
        Divider()
        Menu("이 프로젝트의 다음 세션에도 적용") {
          ForEach(SessionTier.allCases, id: \.self) { option in
            Button(option.title) { m.setBudget(option, tree: tree, project: true) }
          }
        }
      }
    } label: {
      Text("세션 예산 · " + tier.title)
    }
    .fixedSize().disabled(m.capture)
  }
}

extension Monitor {
  func setBudget(_ mode: SessionTier, tree: AgentTree, project: Bool) {
    guard !capture, tree.id.alive else { return }
    if project {
      guard let token = SessionPreferences.token(tree.project) else { return }
      preferences.projects[token] = mode == .normal ? nil : mode
      preferences.overrides[tree.id] = nil
      UserDefaults.standard.set(
        preferences.projects.mapValues(\.rawValue), forKey: SessionPreferences.key)
    } else {
      preferences.overrides[tree.id] = mode
    }
    refresh()
  }
}
