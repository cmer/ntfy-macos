import AppKit
import SwiftUI

struct MessageRow: View {
    @Environment(AppModel.self) private var model
    let item: StoredMessage
    let showTopic: Bool
    @State private var hovering = false

    private var message: NtfyMessage { item.message }
    private var topic: Topic? { model.topic(id: item.topicID) }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(topic?.emoji ?? "🔔")
                .font(.system(size: 15))
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill((message.isAlert ? Color.red : Color.primary).opacity(message.isAlert ? 0.18 : 0.08))
                )

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.displayTitle(topicTitle: topic?.title ?? message.topic))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(message.isAlert ? Color.red : Color.primary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    TimelineView(.periodic(from: .now, by: 30)) { _ in
                        Text(RelativeTime.short(item.date))
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                            .monospacedDigit()
                    }
                    .help(item.date.formatted(date: .abbreviated, time: .standard))
                }

                if let body = message.message, !body.isEmpty {
                    Text(bodyText(body))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(6)
                        .textSelection(.enabled)
                }

                meta

                if let attachment = message.attachment {
                    AttachmentView(attachment: attachment)
                        .padding(.top, 5)
                }

                if !message.supportedActions.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(Array(message.supportedActions.enumerated()), id: \.offset) { index, action in
                            Button(action.label) { model.perform(action, of: item) }
                                .controlSize(.small)
                                .buttonStyle(.bordered)
                                .tint(index == 0 ? .accentColor : nil)
                        }
                    }
                    .padding(.top, 5)
                }
            }
        }
        .padding(.vertical, 9)
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .overlay(alignment: .topLeading) {
            if !item.read {
                Circle().fill(Color.accentColor).frame(width: 6, height: 6).offset(x: 5, y: 21)
            }
        }
        .background(hovering ? Color.primary.opacity(0.05) : .clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { model.open(item) }
        .contextMenu {
            if let url = message.clickURL {
                Button("Open \(url.host() ?? "Link")") { model.open(item) }
            }
            Button(item.read ? "Mark as Unread" : "Mark as Read") { model.setRead(!item.read, for: item) }
            Button("Copy Message") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(message.message ?? "", forType: .string)
            }
            Divider()
            Button("Delete", role: .destructive) { model.delete(item) }
        }
    }

    @ViewBuilder
    private var meta: some View {
        let tags = message.plainTags
        let priority = message.effectivePriority
        if showTopic || priority >= 4 || !tags.isEmpty {
            HStack(spacing: 5) {
                if priority >= 4 {
                    Text(priority == 5 ? "▲ urgent" : "▲ high")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(priority == 5 ? Color.red : Color.orange)
                }
                if showTopic, let topic {
                    Text(topic.title).font(.system(size: 11)).foregroundStyle(.tertiary)
                }
                ForEach(tags.prefix(4), id: \.self) { tag in
                    Text(tag)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.07)))
                }
            }
            .padding(.top, 3)
        }
    }

    private func bodyText(_ text: String) -> AttributedString {
        if message.isMarkdown,
           let attributed = try? AttributedString(
               markdown: text,
               options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
           ) {
            return attributed
        }
        return AttributedString(text)
    }
}

private struct AttachmentView: View {
    let attachment: NtfyMessage.Attachment

    var body: some View {
        if attachment.isImage, let url = URL(string: attachment.url) {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    Rectangle().fill(Color.primary.opacity(0.07))
                        .overlay { Image(systemName: "photo").foregroundStyle(.tertiary) }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 110)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        } else {
            Label(attachment.name, systemImage: "paperclip")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
    }
}

enum RelativeTime {
    static func short(_ date: Date, now: Date = .now) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        switch seconds {
        case ..<60: return "now"
        case ..<3600: return "\(Int(seconds / 60))m"
        case ..<86400: return "\(Int(seconds / 3600))h"
        case ..<(86400 * 7): return "\(Int(seconds / 86400))d"
        default: return date.formatted(.dateTime.month(.abbreviated).day())
        }
    }
}
