import Foundation

/// Lineup helpers shared by the app extensions (Top Shelf, widget): which
/// guide rows to show and in what order, using the same rules as the app's
/// guide so the surfaces agree.
enum OnNow {
    /// Mix families collapse to their primary (a non-default groupTitle
    /// shared by several channels shows one row, the lowest number), then
    /// favorites lead, both groups in channel order.
    static func orderedGuideChannels(_ all: [Channel], favoriteIds: Set<String>) -> [Channel] {
        var familyCounts: [String: Int] = [:]
        for channel in all {
            if let key = familyKey(channel) { familyCounts[key, default: 0] += 1 }
        }
        var seenFamilies = Set<String>()
        let visible = all.sorted { $0.number < $1.number }.filter { channel in
            guard let key = familyKey(channel), familyCounts[key, default: 0] > 1 else { return true }
            return seenFamilies.insert(key).inserted
        }
        return visible.filter { favoriteIds.contains($0.id) }
            + visible.filter { !favoriteIds.contains($0.id) }
    }

    /// Favorite channel ids as mirrored into the shared keychain by the app.
    static func sharedFavoriteIds() -> Set<String> {
        Set(
            (SharedConfig.get("favoriteChannels") ?? "")
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        )
    }

    static func deepLink(channelNumber: Int) -> URL? {
        URL(string: "basiccable://channel/\(channelNumber)")
    }

    private static func familyKey(_ channel: Channel) -> String? {
        let group = (channel.groupTitle ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        guard !group.isEmpty, group != "tunarr" else { return nil }
        return group
    }
}
