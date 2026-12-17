import SwiftUI

extension DiskKind {
  fileprivate var title: String {
    switch self {
    case .build: return "빌드 · 배포"
    case .dependencies: return "의존성"
    case .cache: return "캐시"
    case .tests: return "테스트"
    case .git: return "Git 저장소"
    case .other: return "기타 파일"
    }
  }
  fileprivate var color: Color {
    switch self {
    case .build: return .blue
    case .dependencies: return .teal
    case .cache: return .indigo
    case .tests: return .orange
    case .git: return .secondary
    case .other: return .gray.opacity(0.45)
    }
  }
}

private func sizeLabel(_ bytes: Int64) -> String {
  let n = Double(bytes)
  if n >= bytesPerGiB { return decimal(n / bytesPerGiB) + " GiB" }
  if n >= bytesPerMiB { return decimal(n / bytesPerMiB) + " MiB" }
  return bytes == 0 ? "0 B" : decimal(n / 1024) + " KiB"
}

private struct DiskBar: View {
  let bytes: [DiskKind: Int64]
  let scale: Int64
  var body: some View {
    GeometryReader { box in
      HStack(spacing: 0) {
        ForEach(DiskKind.allCases, id: \.self) { kind in
          kind.color.frame(
            width: box.size.width * CGFloat(bytes[kind] ?? 0) / CGFloat(max(1, scale)))
        }
      }
    }.background(Color.secondary.opacity(0.09)).clipShape(RoundedRectangle(cornerRadius: 3))
      .accessibilityHidden(true)
  }
}

struct DiskPane: View {
  @ObservedObject var model: DiskModel
  let links: [DiskLink]
  let free: Double
  let preview: Bool
  @State private var cleanup: CleanupProject?
  @State private var filter = 0
  @State private var search = ""
  @State private var order = TableOrder(field: DiskField.size)
  private var rows: [DiskFolder] { model.report.folders }

  private func scanJobs() {
    filter = 0
    search = ""
    model.scan(links.map(\.path))
  }

  private func choose() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.prompt = "이 프로젝트 분석"
    panel.message = "Git 프로젝트는 등록된 워크트리도 함께 분석합니다."
    guard panel.runModal() == .OK, let path = panel.url?.path else { return }
    filter = 0
    search = ""
    model.scan([path], selection: path)
  }

  var body: some View {
    let matches = DiskLink.grouped(links, folders: rows)
    let shown = rows.filter { row in
      (filter == 0 || (filter == 1) == (matches[row.path] != nil))
        && (search.isEmpty || ProjectMap.label(row.path).localizedCaseInsensitiveContains(search)
          || matches[row.path]?.contains { $0.title.localizedCaseInsensitiveContains(search) }
            == true)
    }.sorted { a, b in
      let tie = a.path < b.path
      switch order.field {
      case .name: return order.name(ProjectMap.label(a.path), ProjectMap.label(b.path), tie: tie)
      case .size: return order.before(a.total, b.total, tie: tie)
      case .delta:
        return order.before(
          a.change(from: model.previous[a.key]), b.change(from: model.previous[b.key]), tie: tie)
      case .links:
        return order.before(matches[a.path]?.count ?? 0, matches[b.path]?.count ?? 0, tie: tie)
      }
    }
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        VStack(alignment: .leading, spacing: 6) {
          Text("프로젝트 디스크 사용량").font(.title2.weight(.semibold))
          Text(
            preview
              ? "예시 데이터 · 실제 폴더를 읽지 않은 화면입니다."
              : "측정은 읽기 전용입니다. 정리할 항목은 직접 선택하고 확인합니다."
          )
          .foregroundStyle(.secondary)
        }
        Spacer()
        if let status = model.progress {
          ProgressView().controlSize(.small)
          Text(status)
          Button("취소") { model.cancel() }
        } else {
          if !rows.isEmpty {
            Button("초기화") { model.reset() }.help("메모리에 있는 분석 결과만 지웁니다.")
          }
          Button("폴더 선택…", action: choose)
          if let selected = model.selected {
            Button("작업 분석", action: scanJobs)
            Button("다시 측정") { model.scan([selected], selection: selected) }
              .buttonStyle(.borderedProminent)
          } else {
            Button(rows.isEmpty ? "작업 분석" : "다시 측정", action: scanJobs)
              .buttonStyle(.borderedProminent)
          }
        }
      }.padding(22)
      if let message = model.message {
        Text(message).foregroundStyle(.primary).padding(.horizontal, 22).padding(.bottom, 12)
      }
      Divider()
      if rows.isEmpty {
        welcome
      } else {
        summary(matches)
        Divider()
        HStack(spacing: 0) {
          VStack(spacing: 14) {
            HStack {
              Picker("연결", selection: $filter) {
                Text("전체 \(rows.count)").tag(0)
                Text("연결 \(matches.count)").tag(1)
                Text("미확인 \(rows.count - matches.count)").tag(2)
              }.pickerStyle(.segmented).labelsHidden().frame(width: 262)
              TextField("폴더 · 도구 검색", text: $search).textFieldStyle(.roundedBorder)
            }
            HStack(spacing: 18) {
              SortTitle("폴더", .name, $order, text: true)
              Spacer()
              SortTitle("연결 수", .links, $order)
              SortTitle("변화량", .delta, $order).disabled(model.previous.isEmpty)
              SortTitle("사용량", .size, $order)
            }.font(.callout).padding(.horizontal, 12)
            ScrollView {
              LazyVStack(spacing: 0) {
                if shown.isEmpty { Text("조건에 맞는 폴더가 없습니다.").padding(28) }
                ForEach(shown) { row in
                  folderRow(
                    row, matches[row.path] ?? [],
                    selected: row.id == focused(shown)?.id)
                }
              }
            }
          }.padding(20)
          Divider()
          ScrollView {
            if let current = focused(shown) { detail(current, matches[current.path] ?? []) }
          }.frame(width: 326)
        }
      }
      Divider()
      HStack {
        if let time = model.updated {
          Text(time, style: .time)
          Text("측정 · 폴더 구성과 측정 범위가 같을 때 이전 대비 변화 표시")
        } else {
          Text("측정 결과는 앱을 종료하면 사라집니다.")
        }
        Spacer()
        Text("APFS 공유 블록에 따라 실제 확보 가능한 공간은 달라집니다.")
      }.foregroundStyle(.secondary).font(.caption).padding(.horizontal, 22).padding(.vertical, 11)
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private func focused(_ rows: [DiskFolder]) -> DiskFolder? {
    rows.first { $0.id == model.focus } ?? rows.first
  }

  private var welcome: some View {
    VStack(spacing: 14) {
      Image(systemName: "externaldrive").font(.system(size: 38, weight: .light)).foregroundStyle(
        .blue)
      Text("어떤 작업이 공간을 많이 쓸까요?").font(.title2.weight(.semibold))
      Text("감지한 프로젝트 경로 \(Set(links.map(\.path)).count)개 · Mac 여유 " + freeLabel)
      Text(
        "‘작업 분석’으로 연결된 프로젝트를 한 번에 확인하거나, ‘폴더 선택’으로 한 프로젝트만 살펴보세요.\n다시 측정하면 늘거나 줄어든 용량도 알 수 있습니다."
      )
      .multilineTextAlignment(.center).lineSpacing(5).foregroundStyle(.secondary)
      Button("작업 분석", action: scanJobs).controlSize(.large).buttonStyle(.borderedProminent)
        .disabled(model.progress != nil)
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var freeLabel: String { free < 0 ? "미확인" : decimal(free) + " GiB" }

  private func summary(_ matches: [String: [DiskLink]]) -> some View {
    let unlinked = rows.filter { matches[$0.path] == nil }.reduce(0) { $0 + $1.total }
    let partial = rows.filter(\.partial).count
    return VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .firstTextBaseline, spacing: 14) {
        Text(sizeLabel(model.report.total)).font(.system(size: 29, weight: .semibold))
        Text("폴더 \(rows.count)개")
        Text("연결 미확인  " + sizeLabel(unlinked)).foregroundStyle(.secondary)
        Spacer()
        Text("Mac 여유  " + freeLabel)
          .foregroundStyle(free >= 0 && free < 5 ? Color.primary : Color.secondary)
      }
      let totals = rows.reduce(into: [DiskKind: Int64]()) {
        $0.merge($1.bytes, uniquingKeysWith: +)
      }
      DiskBar(bytes: totals, scale: model.report.total).frame(height: 12)
      HStack(spacing: 16) {
        ForEach(DiskKind.allCases, id: \.self) { kind in
          if let value = totals[kind], value > 0 {
            HStack(spacing: 5) {
              Circle().fill(kind.color).frame(width: 8, height: 8)
              Text(kind.title + " " + sizeLabel(value))
            }
          }
        }
      }.font(.caption)
      if partial > 0 || model.report.skipped > 0 {
        Text("부분 측정 \(partial)개 · 제외 \(model.report.skipped)개 — 권한, 경로, 연결 정보 또는 검사 한도를 확인하세요.")
          .foregroundStyle(.primary).font(.caption)
      }
    }.padding(.horizontal, 22).padding(.vertical, 17)
      .background(Color.secondary.opacity(0.045))
  }

  private func folderRow(_ row: DiskFolder, _ jobs: [DiskLink], selected: Bool) -> some View {
    Button {
      model.focus = row.path
    } label: {
      VStack(spacing: 7) {
        HStack {
          Text(ProjectMap.label(row.path)).fontWeight(.semibold).lineLimit(1)
          if row.partial { Text("부분 측정").foregroundStyle(.primary) }
          Spacer()
          if let change = row.change(from: model.previous[row.key]), change != 0 {
            Text((change > 0 ? "+" : "−") + sizeLabel(abs(change))).font(.caption)
              .foregroundStyle(change > 0 ? Color.primary : Color.secondary)
          }
          Text(sizeLabel(row.total)).fontWeight(.medium)
        }
        DiskBar(bytes: row.bytes, scale: rows.first?.total ?? 1).frame(height: 6)
        HStack {
          Text(jobs.isEmpty ? "연결 미확인" : jobs.map(\.title).joined(separator: " · ")).lineLimit(1)
          Spacer()
          if jobs.count > 1 { Text("\(jobs.count)개 연결 · 공유") }
        }.font(.caption).foregroundStyle(.secondary)
      }.padding(12).contentShape(Rectangle())
        .background(
          selected ? Color.blue.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 9))
    }.buttonStyle(.plain).help(row.path)
  }

  private func detail(_ row: DiskFolder, _ jobs: [DiskLink]) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(ProjectMap.label(row.path)).font(.title3.weight(.semibold)).lineLimit(2)
      Text((row.path as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(
        .secondary
      )
      .textSelection(.enabled)
      HStack {
        Button("Finder에서 보기") {
          NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: row.path)])
        }
        Button("정리 후보 보기…") { cleanup = CleanupProject(id: row.path) }
      }.disabled(preview)
        .sheet(item: $cleanup) { CleanupSheet(project: $0) }
      Divider()
      ForEach(DiskKind.allCases, id: \.self) { kind in
        if let value = row.bytes[kind], value > 0 {
          HStack {
            Circle().fill(kind.color).frame(width: 8, height: 8)
            Text(kind.title)
            Spacer()
            Text(sizeLabel(value))
          }
        }
      }
      Divider()
      Text("연결된 작업").fontWeight(.semibold)
      ForEach(jobs.indices, id: \.self) { i in
        VStack(alignment: .leading, spacing: 3) {
          Text(jobs[i].title)
          Text(jobs[i].detail).font(.caption).foregroundStyle(.secondary)
        }
      }
      Text(
        jobs.isEmpty
          ? "현재 연결을 확인할 수 없습니다. 사용 중인 폴더일 수 있습니다."
          : "같은 폴더의 용량은 한 번만 계산합니다. 작업별로 생성한 용량은 구별할 수 없습니다."
      )
      .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
    }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
  }
}
