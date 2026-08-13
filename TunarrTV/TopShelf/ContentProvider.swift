import TVServices

/// Top Shelf: what's ON NOW across the lineup, one tile per guide channel
/// (favorites first), each deep-linking into the app tuned to that channel.
final class ContentProvider: TVTopShelfContentProvider {

    override func loadTopShelfContent(completionHandler: @escaping (TVTopShelfContent?) -> Void) {
        Task {
            completionHandler(await content())
        }
    }

    private func content() async -> TVTopShelfContent? {
        guard let urlString = SharedConfig.get("serverURL"), !urlString.isEmpty,
              let client = TunarrClient(baseURLString: urlString) else { return nil }
        let favoriteIds = Set(
            (SharedConfig.get("favoriteChannels") ?? "")
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        )

        guard let all = try? await client.fetchChannels(), !all.isEmpty else { return nil }
        let now = Date()
        let guide = (try? await client.fetchGuide(
            from: now.addingTimeInterval(-3600),
            to: now.addingTimeInterval(3 * 3600)
        )) ?? [:]

        // Collapse mix families to their primary — the shared rule the
        // app's guide uses, straight from Channel so it can't drift.
        let visible = Channel.collapsingVariants(all)

        // Favorites lead, both groups in channel order.
        let ordered = visible.filter { favoriteIds.contains($0.id) }
            + visible.filter { !favoriteIds.contains($0.id) }

        let items: [TVTopShelfSectionedItem] = ordered.compactMap { channel in
            let item = TVTopShelfSectionedItem(identifier: channel.id)
            let onAir = (guide[channel.id] ?? []).first { $0.airs(at: now) }
            var title = "\(channel.number) · \(channel.name.uppercased())"
            if let program = onAir?.title, !program.isEmpty {
                title += " — \(program)"
            }
            item.title = title
            item.imageShape = .square
            if let path = channel.icon?.path, let url = URL(string: path) {
                item.setImageURL(url, for: [.screenScale1x, .screenScale2x])
            }
            if let link = URL(string: "basiccable://channel/\(channel.number)") {
                item.displayAction = TVTopShelfAction(url: link)
                item.playAction = TVTopShelfAction(url: link)
            }
            return item
        }
        guard !items.isEmpty else { return nil }

        let section = TVTopShelfItemCollection(items: items)
        section.title = "ON NOW"
        return TVTopShelfSectionedContent(sections: [section])
    }
}
