import Foundation

/// Constants for the client-side synthetic weather channel.
enum WeatherChannel {
    static let id = "weather-local"
    static let number = 999
}

/// Synthetic channel showing a Home Assistant dashboard, rendered by the
/// ha-screencap companion container (tvOS has no web engine, so a box on
/// the network runs the browser and this channel displays its snapshots).
enum HADashboardChannel {
    static let id = "hadash-local"
    static let number = 996
}

/// Synthetic channel showing a slideshow of Immich favorite photos.
enum PhotosChannel {
    static let id = "photos-local"
    static let number = 998
}

/// Synthetic channel showing a live multi-camera grid, streamed straight
/// from Home Assistant's camera entities over HLS.
enum CamerasChannel {
    static let id = "cameras-local"
    static let number = 997
}

/// A camera configured for the security-camera channel. Each comma-separated
/// entry in settings is either a Home Assistant entity id — streamed through
/// HA's `camera/stream` API, the zero-setup default — or a direct HLS URL the
/// user supplies to bypass Home Assistant entirely. Point a direct entry at a
/// local go2rtc / MediaMTX / Frigate remux and the grid never touches HA's
/// transcoder, which is the difference between a responsive hub and a pegged
/// one when the whole wall is live at once.
///
/// Direct entries take the form `Name=https://host/stream.m3u8`; a bare URL
/// works too, with the name derived from its path. Playback is AVPlayer, so
/// the direct URL must be **HLS** — RTSP is intentionally unsupported (remux
/// to HLS on your own box). Entity and direct cameras mix freely in one list.
enum CameraSource: Equatable {
    case entity(String)
    case direct(name: String, url: URL)

    /// Classifies one raw settings token. Mirrors the dashboard channel's
    /// `NAME=URL` parsing: an entry carrying a URL scheme is a direct stream,
    /// anything else is treated as an entity id.
    init(token raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        var name = ""
        var urlText = trimmed
        // "NAME=URL" — but never split inside a bare URL's query string.
        if let eq = trimmed.firstIndex(of: "="), !trimmed[..<eq].contains("://") {
            name = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
            urlText = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
        }
        if urlText.contains("://"), let url = URL(string: urlText), url.scheme != nil {
            self = .direct(name: name.isEmpty ? Self.derivedName(from: url) : name, url: url)
        } else {
            self = .entity(trimmed)
        }
    }

    /// Entity cameras need the Home Assistant URL and token; direct URLs don't.
    var needsHomeAssistant: Bool {
        if case .entity = self { return true }
        return false
    }

    /// The uppercase label shown on the monitor and in the settings toggles.
    var displayName: String {
        switch self {
        case .entity(let id):
            let raw = id.split(separator: ".").last.map(String.init) ?? id
            return raw.replacingOccurrences(of: "_", with: " ").uppercased()
        case .direct(let name, _):
            return name.uppercased()
        }
    }

    /// A readable name pulled from a URL when the user didn't label it: the
    /// last path component without its extension, falling back to the host.
    private static func derivedName(from url: URL) -> String {
        let stem = url.deletingPathExtension().lastPathComponent
        let candidate = stem.isEmpty ? (url.host ?? "camera") : stem
        return candidate.replacingOccurrences(of: "_", with: " ")
                        .replacingOccurrences(of: "-", with: " ")
    }
}

struct Channel: Identifiable, Decodable, Hashable {
    let id: String
    let name: String
    let number: Int
    let icon: ChannelIcon?
    let groupTitle: String?

    struct ChannelIcon: Decodable, Hashable {
        let path: String?
    }

    /// Trims templated boilerplate from channel names so the guide column
    /// reads at a glance: "Directed by X" → "X", "Best of X" → "X",
    /// "X Marathon" → "X".
    static func displayName(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespaces)
        for prefix in ["directed by ", "best of "] where name.lowercased().hasPrefix(prefix) {
            name = String(name.dropFirst(prefix.count))
            break
        }
        if name.lowercased().hasSuffix(" marathon") {
            name = String(name.dropLast(" marathon".count))
        }
        return name.trimmingCharacters(in: .whitespaces)
    }

    /// The mix-family key for a channel (its non-default groupTitle), or
    /// nil when it isn't part of one. Lives here — compiled into both the
    /// app and the Top Shelf extension — so the guide and Top Shelf can
    /// never disagree about which channels are visible.
    var variantKey: String? {
        let group = (groupTitle ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        guard !group.isEmpty, group != "tunarr" else { return nil }
        return group
    }

    /// Collapses variant families to their primary (lowest-numbered)
    /// member: one guide row per family, everything in channel order.
    static func collapsingVariants(_ channels: [Channel]) -> [Channel] {
        var counts: [String: Int] = [:]
        for channel in channels {
            if let key = channel.variantKey { counts[key, default: 0] += 1 }
        }
        var seenFamilies = Set<String>()
        return channels.sorted { $0.number < $1.number }.filter { channel in
            guard let key = channel.variantKey, counts[key, default: 0] > 1 else { return true }
            return seenFamilies.insert(key).inserted
        }
    }
}

struct GuideEntry: Identifiable, Hashable {
    let id: String
    let channelId: String
    let start: Date
    let stop: Date
    let kind: Kind
    let title: String
    let subtitle: String?
    let summary: String?
    let year: Int?
    let episodeLabel: String?
    /// Music videos and live sets (Tunarr program type "other_video"):
    /// the current track is the headline, so the ticker promotes it to a
    /// first-class now-playing item instead of the plain fallback line.
    var isMusic: Bool = false

    enum Kind: Hashable {
        case content
        case flex
        case weather
        case haDashboard
        case photos
        case cameras
        case other
    }

    var isFlex: Bool { kind == .flex }

    /// Client-rendered channels: always-on, no video stream, no progress bar.
    var isSynthetic: Bool {
        kind == .weather || kind == .haDashboard || kind == .photos || kind == .cameras
    }

    func airs(at date: Date) -> Bool {
        date >= start && date < stop
    }
}

// MARK: - Raw guide decoding

struct RawGuideChannel: Decodable {
    let id: String
    let name: String
    let number: Int
    let programs: [RawGuideProgram]
}

struct RawGuideProgram: Decodable {
    let type: String?
    let id: String?
    let start: Double?
    let stop: Double?
    let duration: Double?
    let program: RawProgram?
}

struct RawProgram: Decodable {
    let title: String?
    let type: String?
    let episodeNumber: Int?
    let year: Int?
    let summary: String?
    let show: RawShow?
    let season: RawSeason?

    struct RawShow: Decodable {
        let title: String?

        init(from decoder: Decoder) throws {
            // `show` may be an object, a string id, or absent — decode defensively.
            if let container = try? decoder.container(keyedBy: CodingKeys.self) {
                title = try? container.decodeIfPresent(String.self, forKey: .title)
            } else {
                title = nil
            }
        }

        enum CodingKeys: String, CodingKey { case title }
    }

    struct RawSeason: Decodable {
        let index: Int?

        init(from decoder: Decoder) throws {
            if let container = try? decoder.container(keyedBy: CodingKeys.self) {
                index = try? container.decodeIfPresent(Int.self, forKey: .index)
            } else {
                index = nil
            }
        }

        enum CodingKeys: String, CodingKey { case index }
    }
}

extension GuideEntry {
    init?(raw: RawGuideProgram, channelId: String, channelName: String) {
        guard let startMs = raw.start else { return nil }
        let stopMs = raw.stop ?? (startMs + (raw.duration ?? 0))
        guard stopMs > startMs else { return nil }

        let start = Date(timeIntervalSince1970: startMs / 1000)
        let stop = Date(timeIntervalSince1970: stopMs / 1000)

        switch raw.type {
        case "content":
            let program = raw.program
            let showTitle = program?.show?.title
            let episodeTitle = program?.title
            let isEpisode = program?.type == "episode"
            // Sports libraries number their seasons by year (Formula 1's
            // season 2021 is the 2021 championship). There the episode IS
            // the event — show "France (Race) · 2021", not "Formula 1".
            let seasonIndex = program?.season?.index
            let seasonIsYear = (1950...2100).contains(seasonIndex ?? 0)

            let title: String
            let subtitle: String?
            if isEpisode, let showTitle, !showTitle.isEmpty {
                if seasonIsYear, let episodeTitle, !episodeTitle.isEmpty, let seasonIndex {
                    title = "\(episodeTitle) · \(seasonIndex)"
                    subtitle = showTitle
                } else {
                    title = showTitle
                    subtitle = episodeTitle
                }
            } else {
                title = episodeTitle ?? channelName
                subtitle = nil
            }

            var episodeLabel: String?
            if let ep = program?.episodeNumber {
                if seasonIsYear {
                    episodeLabel = nil // the year is already in the title
                } else if let season = seasonIndex {
                    episodeLabel = "S\(season) E\(ep)"
                } else {
                    episodeLabel = "E\(ep)"
                }
            }

            self.init(
                id: "\(raw.id ?? "p")-\(Int(startMs))",
                channelId: channelId,
                start: start,
                stop: stop,
                kind: .content,
                title: title,
                subtitle: subtitle,
                summary: program?.summary,
                year: program?.year ?? (seasonIsYear ? seasonIndex : nil),
                episodeLabel: episodeLabel,
                isMusic: program?.type == "other_video"
            )
        case "flex":
            self.init(
                id: "flex-\(channelId)-\(Int(startMs))",
                channelId: channelId,
                start: start,
                stop: stop,
                kind: .flex,
                title: "OFF AIR",
                subtitle: nil,
                summary: nil,
                year: nil,
                episodeLabel: nil
            )
        default:
            self.init(
                id: "\(raw.id ?? raw.type ?? "x")-\(Int(startMs))",
                channelId: channelId,
                start: start,
                stop: stop,
                kind: .other,
                title: raw.program?.title ?? channelName,
                subtitle: nil,
                summary: raw.program?.summary,
                year: raw.program?.year,
                episodeLabel: nil
            )
        }
    }
}
