import TVServices

/// Top Shelf: a full-screen carousel of what's ON NOW, one slide per guide
/// channel (favorites first). Focusing a slide plays that channel live as the
/// home-screen preview; Play/Select deep-links into the app tuned to it.
final class ContentProvider: TVTopShelfContentProvider {

    override func loadTopShelfContent(completionHandler: @escaping (TVTopShelfContent?) -> Void) {
        Task {
            completionHandler(await content())
        }
    }

    private func content() async -> TVTopShelfContent? {
        guard let urlString = SharedConfig.get("serverURL"), !urlString.isEmpty,
              let client = TunarrClient(baseURLString: urlString) else { return nil }
        let favoriteIds = OnNow.sharedFavoriteIds()

        guard let all = try? await client.fetchChannels(), !all.isEmpty else { return nil }
        let now = Date()
        let guide = (try? await client.fetchGuide(
            from: now.addingTimeInterval(-3600),
            to: now.addingTimeInterval(3 * 3600)
        )) ?? [:]

        let ordered = OnNow.orderedGuideChannels(all, favoriteIds: favoriteIds)

        // Full-screen carousel: each channel's current program backdrop, and
        // when focused the home screen plays the channel itself, live, as the
        // preview video (the same HLS stream the app tunes).
        let items: [TVTopShelfCarouselItem] = ordered.prefix(Self.maxItems).compactMap { channel in
            let entries = guide[channel.id] ?? []
            let onAir = entries.first { $0.airs(at: now) }
            // Flex/off-air slots have no artwork; borrow the next real program's.
            let artSource = (onAir?.programId != nil ? onAir : nil)
                ?? entries.first { $0.programId != nil && $0.stop > now }

            let item = TVTopShelfCarouselItem(identifier: channel.id)
            let name = Channel.displayName(channel.name).uppercased()
            item.contextTitle = "ON NOW · CH \(channel.number) \(name)"
            if let onAir, !onAir.isFlex {
                var title = onAir.title
                if let sub = onAir.subtitle, !sub.isEmpty { title += " — \(sub)" }
                item.title = title
                item.summary = onAir.summary
                item.duration = onAir.stop.timeIntervalSince(onAir.start)
                var details: [String] = []
                if let ep = onAir.episodeLabel { details.append(ep) }
                if let year = onAir.year { details.append(String(year)) }
                if !details.isEmpty { item.genre = details.joined(separator: " · ") }
                if let next = entries.first(where: { $0.start >= onAir.stop && !$0.isFlex }) {
                    item.namedAttributes = [
                        TVTopShelfNamedAttribute(name: "Up Next", values: [next.title]),
                    ]
                }
            } else {
                item.title = name
            }

            if let id = artSource?.programId {
                item.setImageURL(client.bannerURL(programId: id), for: [.screenScale1x, .screenScale2x])
            } else if let path = channel.icon?.path, let url = URL(string: path) {
                item.setImageURL(url, for: [.screenScale1x, .screenScale2x])
            }
            item.previewVideoURL = client.streamURL(for: channel)
            item.mediaOptions = [.videoResolutionHD]

            if let link = OnNow.deepLink(channelNumber: channel.number) {
                item.displayAction = TVTopShelfAction(url: link)
                item.playAction = TVTopShelfAction(url: link)
            }
            return item
        }
        guard !items.isEmpty else { return nil }

        return TVTopShelfCarouselContent(style: .details, items: items)
    }

    /// Each focused tile starts a live Tunarr session for its preview, so
    /// keep the carousel to the channels people actually surf to.
    private static let maxItems = 12
}
