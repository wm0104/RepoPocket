import SwiftUI

struct CollaborationComposer: View {
    @ObservedObject var api: GitHub
    let repo: String
    let number: Int?
    var replyContext: CommentReplyContext? = nil
    let completed: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @StateObject private var draft = CollaborationPhotoDraft()
    @State private var preview = false
    @State private var confirming = false
    @State private var pickingPhotos = false
    @State private var photoResult: Result<PhotoLibrarySelection?, Error>?
    private var action: CommunityMutation { number.map { .comment($0) } ?? .createIssue }
    private var submittedText: String {
        guard let replyContext, let number else { return draft.text }
        return (try? replyContext.submission(draft.text, repo: repo, number: number)) ?? ""
    }
    private var valid: Bool {
        (try? draft.submission(repo: repo, number: number, title: title, replyContext: replyContext, reservingPhotos: true)) != nil
    }
    var body: some View {
        AppNavigationStack {
            Form {
                Section {
                    SoftGroupRows {
                        SoftGroupRow("target") { Text(repo + (number.map { " #\($0)" } ?? "")).font(.caption) }
                        if let replyContext {
                            SoftGroupRow("reply-target") { ReplyQuoteView(context: replyContext) }
                        }
                        if number == nil { SoftGroupRow("title") { TextField("议题标题", text: $title).disabled(draft.busy) } }
                        SoftGroupRow("body") { TextEditor(text: $draft.text).frame(minHeight: 220).disabled(draft.busy).accessibilityLabel("Markdown 正文") }
                        SoftGroupRow("choose-photos") {
                            Button { pickingPhotos = true } label: { Label("选择照片", systemImage: "photo.on.rectangle") }
                                .disabled(draft.busy || !draft.canChoosePhotos || !api.isCurrentSession)
                                .accessibilityIdentifier("comment-choose-photos")
                        }
                        SoftGroupRow("photo-access") {
                            Text(draft.accessReason).font(.caption).foregroundStyle(.secondary)
                            if !draft.canChoosePhotos {
                                Button("重新检查照片权限") { Task { await draft.checkAccess(api: api, repo: repo) } }.disabled(draft.busy)
                            }
                        }
                        for photo in draft.photos {
                            SoftGroupRow("photo-" + photo.id.uuidString) {
                                HStack {
                                    Label(photo.file.lastPathComponent, systemImage: "photo")
                                    Spacer()
                                    Button("移除", role: .destructive) { draft.remove(photo.id) }.disabled(draft.busy)
                                        .accessibilityLabel("移除照片 " + photo.file.lastPathComponent)
                                }
                            }
                        }
                        if !draft.photos.isEmpty, !valid {
                            SoftGroupRow("photo-budget") { Text("请检查标题和正文长度；照片链接与引用也计入 60 KB 正文上限。").font(.caption).foregroundStyle(.secondary) }
                        }
                        SoftGroupRow("preview-toggle") { Toggle("预览 Markdown", isOn: $preview) }
                        if preview { SoftGroupRow("preview") { CommunityMarkdown(text: submittedText, api: api) } }
                        if !draft.error.isEmpty { SoftGroupRow("error") { Text(draft.error).foregroundStyle(.red) } }
                        if draft.busy { SoftGroupRow("busy") { ProgressView(draft.progress) } }
                    }
                }
            }.navigationTitle(number == nil ? "新建议题" : (replyContext.map { "回复 " + $0.author } ?? "发表评论"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { draft.cancel(); dismiss() }.disabled(draft.busy) }
                ToolbarItem(placement: .confirmationAction) { Button("发送") { confirming = true }.disabled(!valid || draft.busy || !api.isCurrentSession) }
            }
            .confirmationDialog("确认发送到 \(repo)？", isPresented: $confirming, titleVisibility: .visible) {
                Button("确认发送") { submit() }; Button("取消", role: .cancel) {}
            }
        }.interactiveDismissDisabled(draft.busy)
        .task { await draft.checkAccess(api: api, repo: repo) }
        .sheet(isPresented: $pickingPhotos, onDismiss: {
            let result = photoResult; photoResult = nil
            guard api.isCurrentSession else { return }
            switch result {
            case .success(let selection): if let selection { draft.prepare(selection, api: api) }
            case .failure(let error): draft.selectionFailed(error)
            case nil: break
            }
        }) {
            PhotoLibraryPicker(isValid: { api.isCurrentSession }) { result in photoResult = result; pickingPhotos = false }
        }
        .onDisappear { draft.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: .githubAccountChanged)) { _ in
            pickingPhotos = false; photoResult = nil; draft.cancel()
        }
    }
    private func submit() {
        guard valid, api.isCurrentSession else { return }
        draft.send(api: api, repo: repo, number: number, title: title, replyContext: replyContext, send: { submittedText in
            _ = try await api.communityMutate(repo, action: action, title: title, text: submittedText)
        }, completed: {
            completed(); dismiss()
        })
    }
}

private struct ReplyQuoteView: View {
    let context: CommentReplyContext
    @State private var expanded = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("回复 " + context.author).font(.headline).accessibilityIdentifier("reply-recipient")
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.3)).frame(width: 3)
                Text(context.quote).font(.callout).foregroundStyle(.secondary)
                    .lineLimit(expanded ? nil : 4).frame(maxWidth: .infinity, alignment: .leading)
            }.fixedSize(horizontal: false, vertical: true)
            Button(expanded ? "收起原评论" : "展开原评论") { expanded.toggle() }.font(.caption)
        }.padding(.vertical, 4)
    }
}
