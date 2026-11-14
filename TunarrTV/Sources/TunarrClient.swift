import Foundation

struct TunarrClient {
    let baseURL: URL

    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    init?(baseURLString: String) {
        let trimmed = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme != nil else { return nil }
        baseURL = url
    }

    func fetchChannels() async throws -> [Channel] {
        let url = baseURL.appendingPathComponent("api/channels")
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        let (data, _) = try await URLSession.shared.data(for: request)
        let channels = try JSONDecoder().decode([Channel].self, from: data)
        return channels
            .map { Channel(id: $0.id, name: Channel.displayName($0.name), number: $0.number,
                           icon: $0.icon, groupTitle: $0.groupTitle) }
            .sorted { $0.number < $1.number }
    }

    func fetchGuide(from: Date, to: Date) async throws -> [String: [GuideEntry]] {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("api/guide/channels"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            URLQueryItem(name: "dateFrom", value: Self.isoFormatter.string(from: from)),
            URLQueryItem(name: "dateTo", value: Self.isoFormatter.string(from: to)),
        ]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 15
        let (data, _) = try await URLSession.shared.data(for: request)
        let raw = try JSONDecoder().decode([String: RawGuideChannel].self, from: data)

        var guide: [String: [GuideEntry]] = [:]
        for (channelId, rawChannel) in raw {
            let entries = rawChannel.programs
                .compactMap { GuideEntry(raw: $0, channelId: channelId,
                                         channelName: Channel.displayName(rawChannel.name)) }
                .sorted { $0.start < $1.start }
            guide[channelId] = entries
        }
        return guide
    }

    func streamURL(for channel: Channel) -> URL {
        baseURL.appendingPathComponent("stream/channels/\(channel.id).m3u8")
    }

    /// 16:9 backdrop for a program (Tunarr redirects to the signed Plex
    /// URL). Used by the Top Shelf carousel.
    func bannerURL(programId: String) -> URL {
        baseURL.appendingPathComponent("api/programs/\(programId)/artwork/banner")
    }

    /// Poster/thumbnail, proxied by Tunarr. Fallback when no banner exists.
    func thumbURL(programId: String) -> URL {
        baseURL.appendingPathComponent("api/programs/\(programId)/thumb")
    }

    func fetchVersion() async throws -> String {
        struct VersionResponse: Decodable { let tunarr: String }
        let url = baseURL.appendingPathComponent("api/version")
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        let (data, _) = try await URLSession.shared.data(for: request)
        return try JSONDecoder().decode(VersionResponse.self, from: data).tunarr
    }

    /// One live server session (≈ one ffmpeg transcode) for the stats panel.
    struct SessionDetail: Identifiable {
        let id: String
        let channelId: String
        let type: String
        let numConnections: Int
        /// Seconds since the freshest client heartbeat; nil = no clients attached.
        let newestHeartbeatAge: Int?
    }

    /// Every session with its client count and heartbeat freshness —
    /// backs the SERVER STATS readout in the quick panel.
    func fetchSessionDetails() async throws -> [SessionDetail] {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/sessions"))
        request.timeoutInterval = 5
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        struct Connection: Decodable { let lastHeartbeat: Double? }
        struct Session: Decodable {
            let type: String?
            let numConnections: Int?
            let connections: [Connection]?
        }
        let sessions = try JSONDecoder().decode([String: [Session]].self, from: data)
        let nowMs = Date().timeIntervalSince1970 * 1000
        var details: [SessionDetail] = []
        for (channelId, list) in sessions {
            for (index, session) in list.enumerated() {
                let newest = (session.connections ?? [])
                    .compactMap { $0.lastHeartbeat }.max()
                details.append(SessionDetail(
                    id: "\(channelId)#\(index)",
                    channelId: channelId,
                    type: session.type ?? "?",
                    numConnections: session.numConnections ?? 0,
                    newestHeartbeatAge: newest.map { max(0, Int((nowMs - $0) / 1000)) }))
            }
        }
        return details
    }

    /// Total HLS sessions on the server and each channel's connection
    /// count — feeds the surf guard and abandoned-session cleanup.
    func sessionSnapshot() async throws -> (total: Int, connectionsByChannel: [String: Int]) {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/sessions"))
        request.timeoutInterval = 5
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        struct Session: Decodable {
            let type: String?
            let numConnections: Int?
        }
        let sessions = try JSONDecoder().decode([String: [Session]].self, from: data)
        var connections: [String: Int] = [:]
        var total = 0
        for (channelId, list) in sessions {
            total += list.count
            connections[channelId] = list.map { $0.numConnections ?? 0 }.max() ?? 0
        }
        return (total, connections)
    }
}
