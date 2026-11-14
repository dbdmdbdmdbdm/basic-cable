import SwiftUI
import WidgetKit

// MARK: - Model

/// One guide row as the widget draws it at a given moment.
struct OnNowRow: Identifiable, Hashable {
    let id: String
    let number: Int
    let name: String
    let title: String
    let subtitle: String?
    let start: Date?
    let stop: Date?
    let isFavorite: Bool
    let isOffAir: Bool

    var link: URL? { OnNow.deepLink(channelNumber: number) }

    func progress(at date: Date) -> Double {
        guard let start, let stop, stop > start else { return 0 }
        return min(max(date.timeIntervalSince(start) / stop.timeIntervalSince(start), 0), 1)
    }
}

struct OnNowEntry: TimelineEntry {
    enum Status { case ok, notConfigured, unreachable }

    let date: Date
    let status: Status
    let rows: [OnNowRow]
    /// Program still for the lead row (small widget backdrop).
    let leadImage: Data?

    static let placeholder = OnNowEntry(
        date: .now,
        status: .ok,
        rows: [
            OnNowRow(id: "1", number: 5, name: "LEBOWSKI", title: "The Big Lebowski",
                     subtitle: nil, start: .now.addingTimeInterval(-1800),
                     stop: .now.addingTimeInterval(3600), isFavorite: true, isOffAir: false),
            OnNowRow(id: "2", number: 1, name: "THE OFFICE", title: "The Office",
                     subtitle: "Dinner Party", start: .now.addingTimeInterval(-600),
                     stop: .now.addingTimeInterval(700), isFavorite: false, isOffAir: false),
            OnNowRow(id: "3", number: 3, name: "MUSIC VIDEOS", title: "Bang Bang Bang",
                     subtitle: "Mark Ronson", start: .now.addingTimeInterval(-60),
                     stop: .now.addingTimeInterval(180), isFavorite: false, isOffAir: false),
        ],
        leadImage: nil
    )
}

// MARK: - Timeline

struct OnNowProvider: TimelineProvider {
    /// Rows fetched per refresh — enough for the large family.
    private static let rowLimit = 8

    func placeholder(in context: Context) -> OnNowEntry { .placeholder }

    func getSnapshot(in context: Context, completion: @escaping (OnNowEntry) -> Void) {
        if context.isPreview {
            completion(.placeholder)
            return
        }
        Task { completion(await load(family: context.family).first ?? .placeholder) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<OnNowEntry>) -> Void) {
        Task {
            let entries = await load(family: context.family)
            let retry: TimeInterval = entries.first?.status == .ok ? 30 * 60 : 15 * 60
            completion(Timeline(entries: entries, policy: .after(.now.addingTimeInterval(retry))))
        }
    }

    /// Fetches the lineup once and lays out one entry per program boundary
    /// over the next two hours, so rows flip on time without a refetch.
    private func load(family: WidgetFamily) async -> [OnNowEntry] {
        let now = Date()
        guard let urlString = SharedConfig.get("serverURL"), !urlString.isEmpty,
              let client = TunarrClient(baseURLString: urlString) else {
            return [OnNowEntry(date: now, status: .notConfigured, rows: [], leadImage: nil)]
        }
        guard let all = try? await client.fetchChannels(), !all.isEmpty else {
            return [OnNowEntry(date: now, status: .unreachable, rows: [], leadImage: nil)]
        }
        let favoriteIds = OnNow.sharedFavoriteIds()
        let channels = Array(OnNow.orderedGuideChannels(all, favoriteIds: favoriteIds)
            .prefix(Self.rowLimit))
        let guide = (try? await client.fetchGuide(
            from: now.addingTimeInterval(-3600),
            to: now.addingTimeInterval(3 * 3600)
        )) ?? [:]

        let horizon = now.addingTimeInterval(2 * 3600)
        var boundaries: Set<Date> = [now]
        for channel in channels {
            for entry in guide[channel.id] ?? [] where entry.stop > now && entry.stop < horizon {
                boundaries.insert(entry.stop)
            }
        }

        // Only the small widget shows a still; fetch it once for the lead
        // channel's current program.
        var leadImage: Data?
        if family == .systemSmall, let lead = channels.first,
           let program = (guide[lead.id] ?? []).first(where: { $0.airs(at: now) }),
           let id = program.programId {
            leadImage = await fetchThumb(client.thumbURL(programId: id))
        }

        return boundaries.sorted().prefix(24).map { date in
            let rows = channels.map { channel in
                row(for: channel, at: date, guide: guide[channel.id] ?? [],
                    favorite: favoriteIds.contains(channel.id))
            }
            return OnNowEntry(date: date, status: .ok, rows: rows,
                              leadImage: date == now ? leadImage : nil)
        }
    }

    private func row(for channel: Channel, at date: Date, guide: [GuideEntry], favorite: Bool) -> OnNowRow {
        let name = Channel.displayName(channel.name).uppercased()
        let onAir = guide.first { $0.airs(at: date) }
        return OnNowRow(
            id: channel.id,
            number: channel.number,
            name: name,
            title: onAir.map { $0.isFlex ? "Off Air" : $0.title } ?? name,
            subtitle: onAir?.subtitle,
            start: onAir?.start,
            stop: onAir?.stop,
            isFavorite: favorite,
            isOffAir: onAir?.isFlex ?? false
        )
    }

    /// Widgets have a tight memory budget: keep the still small.
    private func fetchThumb(_ url: URL) async -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              data.count < 1_500_000 else { return nil }
        return data
    }
}

// MARK: - Views

struct OnNowWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: OnNowEntry

    var body: some View {
        Group {
            switch entry.status {
            case .notConfigured:
                message("Open Basic Cable and add your Tunarr server.")
            case .unreachable:
                message("Can't reach your Tunarr server.")
            case .ok:
                switch family {
                case .systemSmall: small
                default: list
                }
            }
        }
        .containerBackground(for: .widget) { background }
    }

    @ViewBuilder private var background: some View {
        if family == .systemSmall, let data = entry.leadImage, let image = UIImage(data: data) {
            ZStack {
                Image(uiImage: image).resizable().scaledToFill()
                LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.9)],
                               startPoint: .top, endPoint: .bottom)
            }
        } else {
            Theme.background
        }
    }

    // Small: the lead channel (first favorite, else lowest number).
    @ViewBuilder private var small: some View {
        if let row = entry.rows.first {
            VStack(alignment: .leading, spacing: 4) {
                header
                Spacer(minLength: 0)
                channelChip(row)
                Text(row.title)
                    .font(Theme.mono(15))
                    .foregroundStyle(Theme.panelText)
                    .lineLimit(2)
                if let sub = row.subtitle {
                    Text(sub)
                        .font(Theme.mono(11, weight: .regular))
                        .foregroundStyle(Theme.dimText)
                        .lineLimit(1)
                }
                progress(row)
            }
            .widgetURL(row.link)
        } else {
            message("No channels yet.")
        }
    }

    // Medium/large: guide rows, each tappable straight into that channel.
    private var list: some View {
        let count = family == .systemLarge || family == .systemExtraLarge ? 7 : 3
        return VStack(alignment: .leading, spacing: 0) {
            header
            // Rows share the height evenly so the guide fills the widget.
            ForEach(entry.rows.prefix(count)) { row in
                Link(destination: row.link ?? URL(string: "basiccable://")!) {
                    guideRow(row)
                }
                .frame(maxHeight: .infinity)
            }
        }
    }

    private var header: some View {
        HStack {
            Text("ON NOW")
                .font(Theme.mono(11, weight: .heavy))
                .foregroundStyle(Theme.accent)
            Spacer()
            Text(entry.date, formatter: Theme.timeWithPeriodFormatter)
                .font(Theme.mono(11, weight: .semibold))
                .foregroundStyle(Theme.dimText)
        }
    }

    private func guideRow(_ row: OnNowRow) -> some View {
        HStack(spacing: 6) {
            channelChip(row)
                .frame(width: 92, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(row.title)
                        .font(Theme.mono(12))
                        .foregroundStyle(row.isOffAir ? Theme.dimText : Theme.panelText)
                        .lineLimit(1)
                    if let sub = row.subtitle, family != .systemMedium {
                        Text("· \(sub)")
                            .font(Theme.mono(11, weight: .regular))
                            .foregroundStyle(Theme.dimText)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if let stop = row.stop {
                        Text(stop, formatter: Theme.timeFormatter)
                            .font(Theme.mono(10, weight: .regular))
                            .foregroundStyle(Theme.dimText)
                    }
                }
                progress(row)
            }
        }
    }

    private func channelChip(_ row: OnNowRow) -> some View {
        HStack(spacing: 3) {
            Text("\(row.number)")
                .font(Theme.mono(11, weight: .heavy))
            Text(row.name)
                .font(Theme.mono(10, weight: .semibold))
                .lineLimit(1)
            if row.isFavorite {
                Text("★").font(.system(size: 9)).foregroundStyle(.yellow)
            }
        }
        .foregroundStyle(Theme.panelText)
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .background(Theme.channelColumn, in: RoundedRectangle(cornerRadius: 3))
    }

    private func progress(_ row: OnNowRow) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(white: 0.22))
                Capsule().fill(Theme.onAir)
                    .frame(width: geo.size.width * row.progress(at: entry.date))
            }
        }
        .frame(height: 3)
        .opacity(row.isOffAir || row.stop == nil ? 0 : 1)
    }

    private func message(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            Spacer(minLength: 0)
            Text(text)
                .font(Theme.mono(12, weight: .semibold))
                .foregroundStyle(Theme.panelText)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Widget

struct OnNowWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "BasicCableOnNow", provider: OnNowProvider()) { entry in
            OnNowWidgetView(entry: entry)
        }
        .configurationDisplayName("On Now")
        .description("What's playing on your channels. Tap a channel to tune in.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct BasicCableWidgets: WidgetBundle {
    var body: some Widget {
        OnNowWidget()
    }
}
