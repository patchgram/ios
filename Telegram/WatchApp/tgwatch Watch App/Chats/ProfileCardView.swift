import SwiftUI
import TDShim

/// The peer card behind the avatar in a chat's toolbar, laid out the way the iOS Patchgram
/// profile is: header (artwork, name flanked by badge strips, online status), then grouped
/// blocks of lowercase-labelled rows — the id/datacenter block first, the username/phone/
/// birthday/business/about block second, the badges last. Rows the peer does not have simply
/// do not exist; the one deliberate exception is the phone, which prints "hidden" when privacy
/// withholds it, because for a user row the absence IS the information.
struct ProfileCardView: View {
    let row: ChatRow

    @Environment(TDClient.self) private var client
    @State private var details = PatchgramProfileDetails()

    private var store: PatchgramBadgeStore { .shared }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                AvatarView(avatar: row.avatar, size: 72)

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    PatchgramBadgeStrip(peerId: row.id, side: .left, iconSize: 16, maxIcons: 2)
                    Text(row.title)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                    PatchgramBadgeStrip(peerId: row.id, side: .right, iconSize: 16, maxIcons: 3)
                }

                if let subtitle {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                infoBlock {
                    labeledRow("peer id", String(row.id), monospaced: true)
                    if let datacenter = details.datacenter {
                        rowDivider
                        labeledRow("datacenter", datacenter)
                    }
                }

                // Its own block, exactly as on iOS: the joined date is about this membership,
                // not the peer, so it does not share a card with either.
                if let joined = details.joinedDate {
                    infoBlock {
                        labeledRow("joined date", joined)
                    }
                }

                if details.isUser || details.username != nil || details.about != nil {
                    infoBlock {
                        if let username = details.username {
                            // Users show the bare @username; channels and groups show the share
                            // link, both under the labels the iOS profile uses.
                            VStack(alignment: .leading, spacing: 1) {
                                rowLabel(details.isUser ? "username" : "share link")
                                Text(details.isUser ? "@\(username)" : "https://t.me/\(username)")
                                    .font(.caption)
                                    .foregroundStyle(Color.accentColor)
                                if !details.otherUsernames.isEmpty {
                                    Text("also " + details.otherUsernames.map { "@\($0)" }.joined(separator: ", "))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if details.isUser && !details.isBot {
                            if details.username != nil { rowDivider }
                            labeledRow("phone", details.phone ?? "hidden")
                        }
                        if let birthday = details.birthday {
                            rowDivider
                            labeledRow("birthday", birthday)
                        }
                        if let address = details.businessAddress {
                            rowDivider
                            labeledRow("business address", address)
                        }
                        if let about = details.about {
                            if details.username != nil || details.isUser || details.birthday != nil || details.businessAddress != nil {
                                rowDivider
                            }
                            labeledRow(details.isUser ? "about" : "description", about)
                        }
                    }
                }

                if let badge = store.badge(for: row.id) {
                    infoBlock {
                        ForEach(Array(badge.items.enumerated()), id: \.offset) { index, item in
                            if index > 0 { rowDivider }
                            HStack(alignment: .top, spacing: 5) {
                                PatchgramBadgeIcon(item: item, size: 14)
                                VStack(alignment: .leading, spacing: 1) {
                                    if let title = item.title, !title.isEmpty {
                                        Text(title)
                                            .font(.caption2.weight(.semibold))
                                    }
                                    Text(patchgramBadgeDescription(item, legacyDescription: badge.description))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 2)
        }
        .navigationTitle("Profile")
        .task {
            details = await client.fetchProfileDetails(chatId: row.id, chatType: row.chatType)
        }
    }

    /// Under the name: a user's online status; a group or channel's kind and size.
    private var subtitle: String? {
        switch row.chatType {
        case .chatTypePrivate:
            return details.statusText
        case .chatTypeBasicGroup:
            return details.memberCount.map { "Group · \($0) members" } ?? "Group"
        case .chatTypeSupergroup(let value):
            if value.isChannel {
                return details.memberCount.map { "Channel · \($0) subscribers" } ?? "Channel"
            }
            return details.memberCount.map { "Group · \($0) members" } ?? "Group"
        case .chatTypeSecret:
            return "Secret Chat"
        default:
            return nil
        }
    }

    // MARK: - Block scaffolding, shaped after the iOS grouped info cards

    private func infoBlock(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var rowDivider: some View {
        Divider().padding(.vertical, 1)
    }

    private func rowLabel(_ label: String) -> some View {
        Text(label)
            .font(.caption2)
            .foregroundStyle(.secondary)
    }

    private func labeledRow(_ label: String, _ value: String, monospaced: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            rowLabel(label)
            Text(value)
                .font(monospaced ? .system(.caption, design: .monospaced) : .caption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
