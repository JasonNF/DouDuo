import SwiftUI

enum DDReleaseNotes {
    static func fetch(version: String) async -> String? {
        let build = DDUpdateChecker.currentBuild
        for tag in ["v\(version)-build\(build)", "v\(version)", version] {
            do {
                return try await DDUpdateChecker.release("tags/\(tag)").notes
            } catch DDUpdateChecker.Failure.noRelease {
                continue
            } catch {
                return nil
            }
        }
        return ""
    }

    // MARK: 把发版说明的 Markdown 拆成段落

    enum Block: Hashable {
        case title(String), heading(String), sub(String), bullet(String), text(String)
    }

    static func parse(_ md: String) -> [Block] {
        var out: [Block] = []
        var para: [String] = []
        func flush() { if !para.isEmpty { out.append(.text(para.joined(separator: " "))); para.removeAll() } }
        for raw in md.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flush(); continue }
            if line.hasPrefix("### ") { flush(); out.append(.sub(String(line.dropFirst(4)))) }
            else if line.hasPrefix("## ") { flush(); out.append(.heading(String(line.dropFirst(3)))) }
            else if line.hasPrefix("# ") { flush(); out.append(.title(String(line.dropFirst(2)))) }
            else if line.hasPrefix("- ") || line.hasPrefix("* ") { flush(); out.append(.bullet(String(line.dropFirst(2)))) }
            else if line.hasPrefix("!["), line.hasSuffix(")") { continue }   // 截图不在 App 里显示
            else { para.append(line) }
        }
        flush()
        return out
    }

    static func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}

/// 手动检查更新与当前版本说明共用。
struct DDReleaseNotesSheet: View {
    enum Mode: Equatable { case update(DDUpdate), whatsNew(String) }
    let mode: Mode
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var text: String?
    @State private var failed = false

    private var version: String {
        switch mode { case .update(let u): u.version; case .whatsNew(let v): v }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if case .update(let update) = mode {
                        Text("新版本 \(update.display)（当前 \(DDUpdateChecker.currentVersion) · \(DDUpdateChecker.currentBuild)）")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .padding(.bottom, 4)
                    }
                    if let text, text.isEmpty {
                        Text("仓库暂无此版本的更新说明。").foregroundStyle(.secondary)
                    } else if let text {
                        ForEach(Array(DDReleaseNotes.parse(text).enumerated()), id: \.offset) { _, b in
                            block(b)
                        }
                    } else if failed {
                        Text("更新说明暂时读不到。")
                            .foregroundStyle(.secondary)
                    } else {
                        HStack { Spacer(); ProgressView(); Spacer() }.padding(.top, 40)
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 16)
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Color.ddBackground)
            .navigationTitle(mode == .whatsNew(version) ? "本次更新内容" : "有新版本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.accessibilityIdentifier("whatsnew.close")
                }
                if case .update(let update) = mode {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("查看发行版") { openURL(update.pageURL); dismiss() }.accessibilityIdentifier("whatsnew.update")
                    }
                }
            }
        }
        .task {
            if text != nil { return }
            if case .update(let update) = mode {
                text = update.notes
            } else if let notes = await DDReleaseNotes.fetch(version: version) {
                text = notes
            } else {
                failed = true
            }
        }
    }

    @ViewBuilder private func block(_ b: DDReleaseNotes.Block) -> some View {
        switch b {
        case .title(let s):
            Text(DDReleaseNotes.inline(s)).font(.title3.weight(.bold)).padding(.bottom, 2)
        case .heading(let s):
            Text(DDReleaseNotes.inline(s)).font(.headline).padding(.top, 10)
        case .sub(let s):
            Text(DDReleaseNotes.inline(s)).font(.subheadline.weight(.semibold)).padding(.top, 4)
        case .bullet(let s):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•").foregroundStyle(.secondary)
                Text(DDReleaseNotes.inline(s)).font(.body)
            }
        case .text(let s):
            Text(DDReleaseNotes.inline(s)).font(.body)
        }
    }
}

struct DDCheckUpdateButton: View {
    @State private var checking = false
    @State private var status = ""
    @State private var update: DDUpdate?

    var body: some View {
        Button {
            checking = true
            status = ""
            Task { await check() }
        } label: {
            HStack {
                Label("检查更新", systemImage: "arrow.triangle.2.circlepath")
                Spacer()
                if checking {
                    ProgressView().controlSize(.small)
                } else {
                    Text(status).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .disabled(checking)
        .accessibilityIdentifier("douyin.about.check")
        .sheet(item: $update) { DDReleaseNotesSheet(mode: .update($0)) }
    }

    private func check() async {
        defer { checking = false }
        do {
            let release = try await DDUpdateChecker.latest()
            if DDUpdateChecker.isNewer(release) {
                update = release
            } else {
                status = "已是最新版本"
            }
        } catch {
            status = error.localizedDescription
        }
    }
}
