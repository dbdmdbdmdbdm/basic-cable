import SwiftUI
#if os(iOS)
import UIKit
#endif

struct ContentView: View {
    @EnvironmentObject var state: AppState
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize
    private let isPad = UIDevice.current.userInterfaceIdiom == .pad
    #endif

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            #if os(tvOS)
            tvBody
            #else
            // Pick the layout from the space we actually have, not the device
            // idiom: an unfolded iPhone Duo reports `.phone` but its inner
            // screen is iPad-sized, and folding/unfolding resizes the scene
            // live — this GeometryReader re-evaluates on every change. iPad
            // (regular width) keeps the two-pane layout as before; iPhone,
            // iPhone landscape, a folded Duo and iPad slide-over stay stacked.
            GeometryReader { outer in
                let size = Self.debugLayoutSize ?? outer.size
                let layout = Self.layout(for: size, isPad: isPad, hSize: hSize, vSize: vSize)
                // iPhone Duo reserves a side column for its vertical status
                // bar, but only the top of it holds anything. Let the guide
                // (well below the clock) run into that strip. Skipped for
                // .phone in landscape: an iPhone on its side uses that inset
                // for the Dynamic Island. (Upright iPhones have no side
                // inset, so portrait .phone only bleeds on the folded Duo.)
                let phoneLandscape = layout == .phone && size.width > size.height
                let bleed = (phoneLandscape || Self.debugLayoutSize != nil)
                    ? EdgeInsets()
                    : EdgeInsets(top: 0, leading: outer.safeAreaInsets.leading,
                                 bottom: 0, trailing: outer.safeAreaInsets.trailing)
                Group {
                switch layout {
                case .wide:
                    padBody(guideBleed: bleed)
                case .tall:
                    // Big but portrait/squarish (iPad portrait, Duo): side-by-
                    // side would squeeze the preview into a sliver, so stack
                    // it full-width over a bigger guide.
                    let pad: CGFloat = 22
                    phoneBody(guideScale: Self.guideScale(width: size.width),
                              previewWidth: min(size.width - pad * 2,
                                                size.height * 0.4 * 16 / 9),
                              padding: pad,
                              guideBleed: bleed)
                case .phone:
                    phoneBody(guideBleed: bleed)
                }
                }
                .frame(width: size.width, height: size.height)
                .border(Self.debugLayoutSize == nil ? Color.clear : Color.yellow)
            }
            #endif
        }
        .overlay(alignment: .top) {
            if !state.isServerReachable {
                OfflineBanner()
                    .padding(.top, 18)
            }
        }
        .overlay(alignment: .topTrailing) {
            // The badge marks demo mode in normal use; `--hide-demo-badge`
            // suppresses it for clean App Store / README screenshots.
            if state.isDemoMode, !CommandLine.arguments.contains("--hide-demo-badge") {
                DemoBadge()
                    .padding(.top, 18)
                    .padding(.trailing, 24)
            }
        }
        .sheet(isPresented: $state.showSettings) {
            SettingsView()
        }
        .task {
            await state.bootstrap()
        }
    }

    // MARK: - tvOS

    #if os(tvOS)
    @ViewBuilder
    private var tvBody: some View {
        if state.isFullscreen {
            FullscreenPlayerView()
        } else {
            VStack(spacing: 26) {
                HStack(alignment: .top, spacing: 36) {
                    // Focusable so up-navigation from the channel column has
                    // somewhere to land; select goes fullscreen.
                    Button {
                        if state.tunedChannel != nil { state.isFullscreen = true }
                    } label: {
                        MiniPlayerPreview()
                    }
                    .buttonStyle(RetroCellButtonStyle())
                    .frame(width: 660, height: 371)
                    InfoPanelView()
                        .frame(height: 371)
                    GuideStatusPanel()
                        .frame(width: 340, height: 371)
                }
                GuideView()
            }
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 12)
            // Fill the screen edge-to-edge; modern TVs don't overscan.
            .ignoresSafeArea()
            // Back/Menu from the guide returns to watching (exit the app
            // from fullscreen or via the Home button instead).
            .onExitCommand {
                if state.tunedChannel != nil { state.isFullscreen = true }
            }
            .onPlayPauseCommand {
                if state.tunedChannel != nil { state.isFullscreen = true }
            }
        }
    }
    #else

    // MARK: - iOS

    enum IOSLayout { case phone, tall, wide }

    /// DEBUG-only `--layout-size WxH`: lay the app out in a WxH box so
    /// screen sizes we have no simulator for (iPhone Duo) can be checked.
    static let debugLayoutSize: CGSize? = {
        #if DEBUG
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--layout-size"), i + 1 < args.count else { return nil }
        let parts = args[i + 1].split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2 else { return nil }
        return CGSize(width: parts[0], height: parts[1])
        #else
        return nil
        #endif
    }()

    /// Layout comes from the space on screen, not the device idiom. Big
    /// layouts need room in BOTH directions (a landscape iPhone is ~930pt
    /// wide but only ~430pt tall and vertically compact, so it stays `.phone`). Among big ones,
    /// only a clearly landscape shape gets the side-by-side `.wide` layout.
    static func layout(for size: CGSize, isPad: Bool,
                       hSize: UserInterfaceSizeClass?,
                       vSize: UserInterfaceSizeClass?) -> IOSLayout {
        // Unfolded iPhone Duo reports regular/regular at ~669×951pt, so
        // trust the size classes first and keep the point floor under 669.
        let big = (isPad && hSize == .regular)
            || (hSize == .regular && vSize == .regular)
            || (size.width >= 600 && size.height >= 600)
        guard big else { return .phone }
        return size.width >= size.height * 1.15 ? .wide : .tall
    }

    static func guideScale(width: CGFloat) -> CGFloat {
        max(0.62, min(0.92, width / 1500))
    }

    static let widePadding: CGFloat = 22
    static let wideGap: CGFloat = 20
    static let statusWidth: CGFloat = 220
    /// Height the info panel was designed at (the tvOS top row).
    static let infoDesignHeight: CGFloat = 371

    struct WideMetrics {
        let topHeight: CGFloat, previewWidth: CGFloat, infoWidth: CGFloat
        let infoScale: CGFloat, showStatus: Bool
    }

    /// Sizes for the side-by-side layout. Short landscape screens (an
    /// unfolded iPhone Duo is ~951×669pt) get a smaller top row, a scaled
    /// info panel and no status column instead of overflowing.
    static func wideMetrics(for size: CGSize) -> WideMetrics {
        let usable = size.width - widePadding * 2
        let topHeight = (size.height * 0.40).rounded()
        let previewWidth = min(topHeight * 16 / 9, usable * 0.45).rounded()
        let previewHeight = previewWidth * 9 / 16
        var infoWidth = usable - previewWidth - wideGap
        let showStatus = infoWidth - statusWidth - wideGap >= 340
        if showStatus { infoWidth -= statusWidth + wideGap }
        let infoScale = min(1, max(0.5, max(previewHeight, topHeight * 0.85) / infoDesignHeight))
        return WideMetrics(topHeight: topHeight, previewWidth: previewWidth,
                           infoWidth: infoWidth, infoScale: infoScale,
                           showStatus: showStatus)
    }

    private func phoneBody(guideScale: CGFloat = 0.55,
                           previewWidth: CGFloat? = nil,
                           padding: CGFloat = 10,
                           guideBleed: EdgeInsets = EdgeInsets()) -> some View {
        VStack(spacing: 10) {
            ZStack {
                if state.isSyntheticTuned {
                    SyntheticChannelView(compact: true, scale: 0.85)
                } else {
                    PlayerLayerView(player: state.player)
                    if state.isBuffering, let channel = state.tunedChannel {
                        TuningIndicator(channel: channel)
                    } else if let trouble = state.streamTrouble, let channel = state.tunedChannel {
                        StreamTroubleIndicator(channel: channel, trouble: trouble)
                    }
                }
            }
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            // An explicit width keeps the box hugging the 16:9 picture; a
            // capped flexible frame left black bars above and below it.
            .frame(width: previewWidth, height: previewWidth.map { $0 * 9 / 16 })
            .background(Color.black)
            .overlay(
                Rectangle()
                    .stroke(Color(white: 0.25), lineWidth: 1)
            )
            .onTapGesture {
                if state.tunedChannel != nil { state.isFullscreen = true }
            }
            .frame(maxWidth: .infinity)

            CompactInfoBar()
            GuideView(scale: guideScale)
                .padding(.leading, -guideBleed.leading)
                .padding(.trailing, -guideBleed.trailing)
        }
        .padding(.horizontal, padding)
        .padding(.top, 4)
        .fullScreenCover(isPresented: $state.isFullscreen) {
            FullscreenPlayerIOS()
                .environmentObject(state)
        }
    }

    // MARK: - iPad

    /// Two-pane layout for the roomier iPad screen: a large video preview and
    /// the program info side by side up top, the full EPG grid below — the
    /// same shape as the Apple TV guide, driven by touch.
    private func padBody(guideBleed: EdgeInsets) -> some View {
        GeometryReader { geo in
            let m = Self.wideMetrics(for: geo.size)
            VStack(spacing: 14) {
                HStack(alignment: .top, spacing: Self.wideGap) {
                    ZStack {
                        if state.isSyntheticTuned {
                            SyntheticChannelView(compact: true, scale: 0.85)
                        } else {
                            PlayerLayerView(player: state.player)
                            if state.isBuffering, let channel = state.tunedChannel {
                                TuningIndicator(channel: channel)
                            } else if let trouble = state.streamTrouble, let channel = state.tunedChannel {
                                StreamTroubleIndicator(channel: channel, trouble: trouble)
                            }
                        }
                    }
                    // Explicit 16:9 box: a flexible frame let the info panel
                    // squeeze this into a tall black column on short screens.
                    .frame(width: m.previewWidth, height: m.previewWidth * 9 / 16)
                    .background(Color.black)
                    .overlay(Rectangle().stroke(Color(white: 0.25), lineWidth: 1))
                    .onTapGesture {
                        if state.tunedChannel != nil { state.isFullscreen = true }
                    }

                    // InfoPanelView is drawn at Apple TV point sizes; lay it
                    // out at its design height and scale the whole panel to
                    // the top row so it never spills into the guide.
                    InfoPanelView()
                        .frame(width: m.infoWidth / m.infoScale,
                               height: m.topHeight / m.infoScale,
                               alignment: .topLeading)
                        .scaleEffect(m.infoScale, anchor: .topLeading)
                        .frame(width: m.infoWidth, height: m.topHeight, alignment: .topLeading)
                        .clipped()
                    if m.showStatus {
                        GuideStatusPanel(scale: 0.62)
                            .frame(width: Self.statusWidth, height: m.topHeight, alignment: .top)
                            .clipped()
                    }
                }
                .frame(height: m.topHeight, alignment: .top)

                GuideView(scale: Self.guideScale(width: geo.size.width))
                    .padding(.leading, -guideBleed.leading)
                    .padding(.trailing, -guideBleed.trailing)
            }
            .padding(.horizontal, Self.widePadding)
            .padding(.top, 10)
        }
        .fullScreenCover(isPresented: $state.isFullscreen) {
            FullscreenPlayerIOS()
                .environmentObject(state)
        }
    }
    #endif
}

#if os(tvOS)
/// The guide screen's live preview box. Focus shows the standard white
/// ring plus a fullscreen glyph so it reads as "select to go fullscreen".
struct MiniPlayerPreview: View {
    @EnvironmentObject var state: AppState
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        ZStack {
            if state.isSyntheticTuned {
                SyntheticChannelView(compact: true)
            } else {
                PlayerLayerView(player: state.player)
                if state.isBuffering, let channel = state.tunedChannel {
                    TuningIndicator(channel: channel)
                } else if let trouble = state.streamTrouble, let channel = state.tunedChannel {
                    StreamTroubleIndicator(channel: channel, trouble: trouble)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .overlay(alignment: .bottomTrailing) {
            if isFocused {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(.white)
                    .padding(12)
                    .background(Color.black.opacity(0.7))
                    .cornerRadius(8)
                    .padding(14)
            }
        }
        .overlay(
            Rectangle()
                .stroke(isFocused ? Color.white : Color(white: 0.25),
                        lineWidth: isFocused ? 4 : 2)
        )
    }
}
#endif

/// Yellow tag pinned top-right whenever demo mode is active, so sample
/// content is never mistaken for a live lineup.
struct DemoBadge: View {
    var body: some View {
        Text("DEMO")
            .font(Theme.mono(18))
            .foregroundColor(.black)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Color(red: 0.95, green: 0.78, blue: 0.12))
            .cornerRadius(6)
            .shadow(color: .black.opacity(0.5), radius: 6, y: 2)
            .allowsHitTesting(false)
    }
}

/// Red pill shown at the top of every screen while Tunarr is unreachable.
struct OfflineBanner: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 18, weight: .bold))
            Text("TUNARR UNREACHABLE — RETRYING...")
                .font(Theme.mono(18))
        }
        .foregroundColor(.white)
        .padding(.horizontal, 22)
        .padding(.vertical, 10)
        .background(Theme.accent)
        .cornerRadius(8)
        .shadow(color: .black.opacity(0.5), radius: 8, y: 2)
    }
}

/// Shown once tune retries exhaust: names the failure instead of leaving
/// dead air. "Server busy" (API up, stream won't start — overloaded or a
/// bad source file) reads very differently from "server unreachable".
struct StreamTroubleIndicator: View {
    let channel: Channel
    let trouble: AppState.StreamTrouble

    var body: some View {
        ZStack {
            TVStaticView()
            VStack(spacing: 10) {
                Text(trouble == .busy ? "SERVER BUSY" : "NO SIGNAL")
                    .font(Theme.mono(24))
                    .foregroundColor(Theme.accent)
                Text(detail)
                    .font(Theme.mono(17, weight: .medium))
                    .foregroundColor(Theme.dimText)
                    .multilineTextAlignment(.center)
                Text(hint)
                    .font(Theme.mono(13))
                    .foregroundColor(Theme.dimText)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 18)
            .background(Color.black.opacity(0.65))
            .cornerRadius(8)
        }
    }

    private var detail: String {
        switch trouble {
        case .busy:
            return "CH \(channel.number) WON'T START — SERVER OVERLOADED OR BAD SOURCE"
        case .unreachable:
            return "CAN'T REACH THE TUNARR SERVER"
        }
    }

    private var hint: String {
        #if os(tvOS)
        return "PLAY/PAUSE TO RETRY · UP/DOWN FOR ANOTHER CHANNEL"
        #else
        return "PICK ANOTHER CHANNEL OR RETRY FROM THE GUIDE"
        #endif
    }
}

struct TuningIndicator: View {
    let channel: Channel

    var body: some View {
        ZStack {
            TVStaticView()
            label
                .padding(.horizontal, 28)
                .padding(.vertical, 18)
                .background(Color.black.opacity(0.65))
                .cornerRadius(8)
        }
    }

    private var label: some View {
        VStack(spacing: 10) {
            Text("TUNING")
                .font(Theme.mono(24))
                .foregroundColor(Theme.onAir)
            Text("CH \(channel.number)  \(channel.name.uppercased())")
                .font(Theme.mono(17, weight: .medium))
                .foregroundColor(Theme.dimText)
        }
    }
}
