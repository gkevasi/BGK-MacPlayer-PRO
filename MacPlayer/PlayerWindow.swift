import SwiftUI
import AVKit
import AppKit

struct PlayerWindow: View {
    @EnvironmentObject private var model: PlayerModel
    @State private var useLightAppearance = false
    @AppStorage("macPlayerPRO.language") private var language = "el"
    @State private var sessionHistory: [PlaybackRecord] = []
    @State private var lastObservedHistoryID: UUID? = nil
    @State private var showingAbout = false

    private var isEnglish: Bool { language == "en" }
    private var primaryText: Color { useLightAppearance ? .black : .white }
    private var secondaryText: Color { useLightAppearance ? Color.black.opacity(0.72) : Color.white.opacity(0.62) }
    private func tr(_ greek: String, _ english: String) -> String { isEnglish ? english : greek }

    private var nextItem: MediaItem? {
        guard let id = model.nextID else { return nil }
        return model.items.first { $0.id == id }
    }

    private var currentSilenceText: String {
        guard let item = model.currentItem, !item.isVideo else { return tr("Σιωπή: —", "Silence: —") }
        if let marker = model.silenceMarkersByPath[item.historyKey] {
            return tr("Σιωπή: Αρχή \(PlayerModel.clock(marker.start)), Τέλος \(PlayerModel.clock(marker.end))", "Silence: Start \(PlayerModel.clock(marker.start)), End \(PlayerModel.clock(marker.end))")
        }
        return tr("Σιωπή: \(model.silenceAnalysisStatusByPath[item.historyKey] ?? "Αναμονή ανάλυσης")", "Silence: \(model.silenceAnalysisStatusByPath[item.historyKey] ?? "Waiting for analysis")")
    }

    private var nextSilenceText: String {
        guard let item = nextItem, !item.isVideo else { return tr("Σιωπή: —", "Silence: —") }
        if let marker = model.silenceMarkersByPath[item.historyKey] {
            return tr("Σιωπή: Αρχή \(PlayerModel.clock(marker.start)), Τέλος \(PlayerModel.clock(marker.end))", "Silence: Start \(PlayerModel.clock(marker.start)), End \(PlayerModel.clock(marker.end))")
        }
        return tr("Σιωπή: \(model.silenceAnalysisStatusByPath[item.historyKey] ?? "Αναμονή ανάλυσης")", "Silence: \(model.silenceAnalysisStatusByPath[item.historyKey] ?? "Waiting for analysis")")
    }

    private var totalSize: String {
        ByteCountFormatter.string(fromByteCount: model.items.reduce(Int64(0)) { $0 + $1.fileSize }, countStyle: .file)
    }

    var body: some View {
        VStack(spacing: 0) {
            optionsBar
            contentPanel
            if model.currentItem?.isVideo != true {
                preferenceQueueSection
            }
            Spacer(minLength: 0)
        }
        .frame(minWidth: 620, minHeight: 390)
        .background(useLightAppearance ? Color.white : Color.black)
        .preferredColorScheme(useLightAppearance ? .light : .dark)
        .onAppear { lastObservedHistoryID = model.playbackHistory.first?.id }
        .onChange(of: model.playbackHistory.first?.id) { newID in
            observeHistoryChange(newID)
        }
    }

    // Η σειρά προτίμησης εμφανίζεται κάτω από τον Player, όπως στη Mini έκδοση.
    // Η λίστα Extended απλώς επισημαίνει με μπλε πλαίσιο όσα τραγούδια έχουν επιλεγεί.
    @ViewBuilder
    private var preferenceQueueSection: some View {
        let preferredItems = model.preferenceSelectionItems
        if !preferredItems.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Label(tr("Σειρά προτίμησης", "Preference order"), systemImage: "list.number")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(primaryText)
                    Text("\(preferredItems.count)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(secondaryText)
                    Spacer()
                    Button(tr("Καθαρισμός", "Clear")) { model.clearPreferenceSelection() }
                        .font(.system(size: 10, weight: .medium))
                        .buttonStyle(.borderless)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(preferredItems.enumerated()), id: \.element.id) { index, item in
                            HStack(spacing: 6) {
                                Text("\(index + 1).")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.blue)
                                    .frame(width: 22, alignment: .trailing)
                                Text(item.title)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(primaryText)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 3)
                                Button {
                                    model.removeFromPreferenceSelection(item)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 13))
                                        .foregroundStyle(.red.opacity(0.9))
                                }
                                .buttonStyle(.plain)
                                .help(tr("Αφαίρεση από τη σειρά προτίμησης", "Remove from preference order"))
                            }
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.blue.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                        }
                    }
                }
                .frame(maxHeight: 112)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.blue.opacity(0.65), lineWidth: 1))
            .padding(.horizontal, 8)
            .padding(.bottom, 5)
        }
    }

    private var optionsBar: some View {
        HStack(spacing: 5) {
            Toggle(isOn: Binding(get: { model.shuffle }, set: { _ in model.toggleShuffle() })) {
                Label(model.shuffle ? tr("Τυχαία", "Shuffle") : tr("Σειρά", "Order"), systemImage: model.shuffle ? "shuffle" : "list.number")
            }
            .toggleStyle(.switch)
            Toggle(isOn: $model.crossfadeEnabled) {
                Label(model.crossfadeEnabled ? "Crossfade" : "Gapless", systemImage: "arrow.left.arrow.right")
            }
            .toggleStyle(.switch)
            Spacer(minLength: 4)
            Button { useLightAppearance.toggle() } label: {
                Label(tr("Εμφάνιση", "Appearance"), systemImage: "circle.lefthalf.filled")
            }
            .buttonStyle(.borderedProminent)
            .tint(.blue)
            Button { showingAbout = true } label: {
                Text(language == "el" ? "🇬🇷" : "🇬🇧")
                    .font(.system(size: 16))
                    .font(.system(size: 15, weight: .semibold))
                    .frame(minWidth: 28, minHeight: 24)
            }
            .buttonStyle(.borderedProminent)
            .tint(.blue)
            .help(tr("Γλώσσα και πλήρες εγχειρίδιο", "Language and complete manual"))
            Button { model.chooseFolder() } label: {
                Label(tr("Φάκελος", "Folder"), systemImage: "folder")
            }
            .buttonStyle(.borderedProminent)
            .tint(.blue)
        }
        .font(.system(size: 12, weight: .semibold))
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color.black)
        .sheet(isPresented: $showingAbout) {
            MacPlayerAboutPanel(language: $language)
        }
    }

    private var contentPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            metricsRow
            currentTrackSection
            if model.currentItem?.isVideo == true {
                // Keep the transport controls visible in the standard video layout.
                // The video preview is shorter and history/queue are hidden while video plays.
                nextTrackSection
                transportControls
                scanningStatus
            } else {
                Divider()
                nextTrackSection
                transportControls
                scanningStatus
                historySection
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).stroke(Color.yellow, lineWidth: 2.5))
        .padding(8)
    }

    private var metricsRow: some View {
        HStack(spacing: 7) {
            HStack(spacing: 3) {
                Text(tr("Φάκελος:", "Folder:")).fontWeight(.bold)
                Text(model.folderName).lineLimit(1).truncationMode(.middle)
            }
            .layoutPriority(1)
            metricSeparator
            metricPair(tr("Τραγούδια:", "Tracks:"), model.items.isEmpty ? "—" : model.items.count.formatted())
            metricSeparator
            metricPair(tr("Μέγεθος:", "Size:"), model.items.isEmpty ? "—" : totalSize)
                    }
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .foregroundStyle(secondaryText)
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var metricSeparator: some View {
        Text("|").foregroundStyle(secondaryText.opacity(0.7))
    }

    private func metricPair(_ label: String, _ value: String) -> some View {
        HStack(spacing: 3) {
            Text(label).fontWeight(.bold)
            Text(value).fontWeight(.bold).foregroundStyle(primaryText)
        }
        .fixedSize()
    }

    private var currentTrackSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.currentItem?.isVideo == true {
                HStack(spacing: 7) {
                    Text(model.currentItem?.title ?? "")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(videoTitleColor)
                        .lineLimit(1).truncationMode(.middle)
                    videoTypeBadge
                    favoriteStarButton
                    Spacer()
                    Button { VideoFullscreenWindowController.shared.present(model: model) } label: {
                        Label(tr("Μεγέθυνση", "Enlarge"), systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                    .buttonStyle(.borderedProminent).tint(.blue).controlSize(.small)
                }
                VideoPlayer(player: model.player)
                    .frame(maxWidth: .infinity)
                    .frame(height: 125)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                HStack {
                    Text("\(tr("Μέγεθος", "Size")): \(model.currentItem?.formattedSize ?? "—")")
                    Spacer()
                    Text("\(PlayerModel.clock(model.currentTime)) / \(PlayerModel.clock(model.duration))")
                    Text("\(tr("Υπόλοιπο", "Remaining")): \(PlayerModel.clock(model.remainingTime))")
                }
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(secondaryText)
                playbackTimeline
            } else {
                HStack(spacing: 7) {
                    Text(model.currentItem?.title ?? tr("Δεν έχει επιλεγεί τραγούδι", "No track selected"))
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(currentItemTitleColor)
                        .lineLimit(1).truncationMode(.middle)
                }
                currentTrackDetails
                playbackTimeline
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(useLightAppearance ? Color.yellow.opacity(0.20) : Color.white.opacity(0.075),
                    in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9)
            .stroke(useLightAppearance ? Color.orange.opacity(0.85) : Color.yellow.opacity(0.8), lineWidth: 1.8))
    }

    private var currentTrackDetails: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 7) {
                if model.currentItem?.isVideo != true {
                    Text(currentSilenceText).foregroundStyle(silenceColor)
                }
                favoriteStarButton
                Text("\(tr("Μέγεθος", "Size")): \(model.currentItem?.formattedSize ?? "—")").foregroundStyle(secondaryText)
                Text("\(tr("Χρόνος", "Duration")): \(PlayerModel.clock(model.duration))").foregroundStyle(secondaryText)
                Text("\(tr("Υπόλοιπο", "Remaining")): \(PlayerModel.clock(model.remainingTime))").foregroundStyle(remainingColor)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    if model.currentItem?.isVideo != true {
                        Text(currentSilenceText).foregroundStyle(silenceColor)
                    }
                    favoriteStarButton
                }
                Text("\(tr("Μέγεθος", "Size")): \(model.currentItem?.formattedSize ?? "—")   \(tr("Χρόνος", "Duration")): \(PlayerModel.clock(model.duration))   \(tr("Υπόλοιπο", "Remaining")): \(PlayerModel.clock(model.remainingTime))")
                    .foregroundStyle(secondaryText)
            }
        }
        .font(.system(size: 14, weight: .semibold, design: .monospaced))
        .fixedSize(horizontal: false, vertical: true)
    }

    private var favoriteStarButton: some View {
        let isFavorite = model.currentItem.map { model.labels(for: $0).contains(where: { $0.caseInsensitiveCompare("Αγαπημένο") == .orderedSame }) } ?? false
        return Button {
            guard let item = model.currentItem else { return }
            model.toggleLabel("Αγαπημένο", for: item)
        } label: {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(isFavorite ? Color.yellow : secondaryText)
        }
        .buttonStyle(.plain)
        .disabled(model.currentItem == nil)
        .help(isFavorite ? tr("Αφαίρεση από τα αγαπημένα", "Remove from favorites") : tr("Προσθήκη στα αγαπημένα", "Add to favorites"))
    }

    private var nextTrackSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 8) {
                Button { model.chooseAlternativeNext() } label: {
                    Text(tr("Επόμενο τραγούδι", "Next track"))
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                .fixedSize()

                if let item = nextItem {
                    let trackLabels = model.labels(for: item)
                    if !trackLabels.isEmpty {
                        Text(trackLabels.joined(separator: " · "))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(secondaryText)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("\(model.folderLabel(for: item))  |  \(tr("Αρχεία", "Files")): \(model.folderTrackCount(for: item))")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                Text(nextItem?.title ?? tr("Δεν υπάρχει επόμενο τραγούδι", "No next track"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(nextItem?.isVideo == true ? videoTitleColor : nextTrackColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                if nextItem?.isVideo == true {
                    videoTypeBadge
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            nextTrackDetails
        }
    }

    private var nextTrackDetails: some View {
        let nextDuration = nextItem.flatMap { model.durationByID[$0.id] }.map { PlayerModel.clock($0) } ?? "—"
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 9) {
                if nextItem?.isVideo != true {
                    Text(nextSilenceText).foregroundStyle(silenceColor)
                }
                Text("\(tr("Μέγεθος", "Size")): \(nextItem?.formattedSize ?? "—")").foregroundStyle(secondaryText)
                Text("\(tr("Χρόνος", "Duration")): \(nextDuration)").foregroundStyle(secondaryText)
            }
            VStack(alignment: .leading, spacing: 3) {
                if nextItem?.isVideo != true {
                    Text(nextSilenceText).foregroundStyle(silenceColor)
                }
                Text("\(tr("Μέγεθος", "Size")): \(nextItem?.formattedSize ?? "—")   \(tr("Χρόνος", "Duration")): \(nextDuration)")
                    .foregroundStyle(secondaryText)
            }
        }
        .font(.system(size: 14, weight: .semibold, design: .monospaced))
        .fixedSize(horizontal: false, vertical: true)
    }

    private var playbackTimeline: some View {
        Slider(value: Binding(get: { model.currentTime }, set: { model.seek(to: $0) }), in: 0...max(model.duration, 1))
            .disabled(model.duration <= 0)
            .padding(.top, 3)
    }

    private var transportControls: some View {
        HStack(spacing: 7) {
            Spacer(minLength: 0)
            transport("backward.end.fill", color: .blue) { model.playPrevious() }
            transport(model.isPlaying ? "pause.fill" : "play.fill", color: .green) { model.togglePlayback() }
            transport("stop.fill", color: .red) { model.stop() }
            transport("forward.end.fill", color: .orange) { model.playNext() }
            Image(systemName: "speaker.wave.2").foregroundStyle(secondaryText)
            Slider(value: Binding(get: { model.volume }, set: { model.setVolume($0) }))
                .frame(width: 90)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var scanningStatus: some View {
        if model.isScanningFolder {
            ProgressView(value: Double(model.scanProgress), total: 100)
            Text(tr("Σάρωση φακέλου… \(model.scanProgress)%", "Scanning folder… \(model.scanProgress)%"))
                .font(.caption)
                .foregroundStyle(secondaryText)
        }
    }

    @ViewBuilder
    private var historySection: some View {
        if !sessionHistory.isEmpty {
            Divider().padding(.top, 2)
            Text(tr("ΤΙΤΛΟΙ ΠΟΥ ΕΠΑΙΞΑΝ ΤΕΛΕΥΤΑΙΑ", "LAST PLAYED TRACKS"))
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(secondaryText)
            ForEach(Array(sessionHistory.prefix(5).enumerated()), id: \.element.id) { index, record in
                HStack(spacing: 6) {
                    Text("\(index + 1).")
                        .foregroundStyle(secondaryText)
                        .frame(width: 18, alignment: .trailing)
                    Text(record.title)
                        .foregroundStyle(primaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(.system(size: 11, weight: .medium))
            }
        }
    }

    private var currentItemTitleColor: Color {
        model.currentItem?.isVideo == true ? videoTitleColor : primaryText
    }

    // Video titles use yellow on the dark player and a darker golden yellow
    // on the light player. Silence remains orange, so the two meanings stay distinct.
    private var videoTitleColor: Color {
        useLightAppearance ? Color(red: 0.58, green: 0.42, blue: 0.00) : Color(red: 1.0, green: 0.86, blue: 0.20)
    }

    private var videoTypeBadge: some View {
        Text(tr("ΒΙΝΤΕΟ", "VIDEO"))
            .font(.system(size: 9, weight: .heavy, design: .rounded))
            .foregroundStyle(videoTitleColor)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(videoTitleColor.opacity(useLightAppearance ? 0.12 : 0.16), in: Capsule())
    }

    private var silenceColor: Color {
        useLightAppearance ? Color(red: 0.62, green: 0.28, blue: 0.02) : .orange
    }

    private var remainingColor: Color {
        useLightAppearance ? Color(red: 0.55, green: 0.36, blue: 0.00) : .yellow
    }

    private var nextTrackColor: Color {
        useLightAppearance ? Color(red: 0.00, green: 0.38, blue: 0.12) : .green
    }

    private func observeHistoryChange(_ newID: UUID?) {
        guard let newID, newID != lastObservedHistoryID,
              let newest = model.playbackHistory.first else { return }
        lastObservedHistoryID = newID
        sessionHistory.insert(newest, at: 0)
        if sessionHistory.count > 5 {
            sessionHistory = Array(sessionHistory.prefix(5))
        }
    }

    private func compactMetric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(secondaryText)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func transport(_ symbol: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 43, height: 39)
                .background(color, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }
}


// Native macOS video window with transport controls. It reuses the main AVPlayer
// and PlayerModel, so playback position and state remain shared with the main window.
@MainActor
private final class VideoFullscreenWindowController: NSObject, NSWindowDelegate {
    static let shared = VideoFullscreenWindowController()
    private var videoWindow: NSWindow?

    func present(model: PlayerModel) {
        if let window = videoWindow {
            window.makeKeyAndOrderFront(nil)
            if !window.styleMask.contains(.fullScreen) {
                window.toggleFullScreen(nil)
            }
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Mac Player PRO, Βίντεο"
        window.minSize = NSSize(width: 640, height: 360)
        window.collectionBehavior = [.fullScreenPrimary]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: VideoFullscreenWindowView(model: model))
        videoWindow = window
        window.center()
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { window.toggleFullScreen(nil) }
    }

    func windowWillClose(_ notification: Notification) { videoWindow = nil }

    func exitFullscreen() {
        // Close only the enlarged video window. The shared AVPlayer continues
        // in the main Player window at its current playback position.
        videoWindow?.close()
    }
}

@MainActor
private struct VideoFullscreenWindowView: View {
    @ObservedObject var model: PlayerModel
    @State private var showControls = true
    @State private var scrubbingValue: Double? = nil

    private var duration: Double { max(model.duration, 0) }
    private var displayedTime: Double { scrubbingValue ?? model.currentTime }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()
            VideoPlayer(player: model.player)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onHover { inside in if inside { showControls = true } }

            if showControls {
                VStack(spacing: 10) {
                    Slider(value: Binding(
                        get: { min(max(displayedTime, 0), max(duration, 0.1)) },
                        set: { scrubbingValue = $0 }
                    ), in: 0...max(duration, 0.1), onEditingChanged: { editing in
                        if !editing, let value = scrubbingValue {
                            model.seek(to: value)
                            scrubbingValue = nil
                        }
                    })
                    HStack(spacing: 22) {
                        transportButton("backward.end.fill", label: "Προηγούμενο") { model.playPrevious() }
                        transportButton(model.isPlaying ? "pause.fill" : "play.fill", label: model.isPlaying ? "Παύση" : "Αναπαραγωγή") {
                            if model.isPlaying { model.player.pause(); model.isPlaying = false }
                            else { model.player.play(); model.isPlaying = true }
                        }
                        transportButton("stop.fill", label: "Stop") { model.stop() }
                        transportButton("forward.end.fill", label: "Επόμενο") { model.playNext() }
                        HStack(spacing: 7) {
                            Image(systemName: "speaker.fill")
                            Slider(value: Binding(get: { model.volume }, set: { model.setVolume($0) }), in: 0...1)
                                .frame(width: 110)
                        }
                        Spacer()
                        Button {
                            VideoFullscreenWindowController.shared.exitFullscreen()
                        } label: {
                            Label("Επιστροφή", systemImage: "arrow.down.right.and.arrow.up.left")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
                    }
                    HStack {
                        Text(PlayerModel.clock(displayedTime))
                        Spacer()
                        Text("\(PlayerModel.clock(duration))  |  \(PlayerModel.clock(max(duration - displayedTime, 0)))")
                    }
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.9))
                }
                .padding(18)
                .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 14))
                .padding(22)
                .transition(.opacity)
            }
        }
        .frame(minWidth: 640, minHeight: 360)
        .background(Color.black)
        .onChange(of: model.currentTime) { _ in
            if scrubbingValue == nil { /* Keep the displayed timeline synchronized. */ }
        }
    }

    private func transportButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 42, height: 38)
                .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .help(label)
    }
}


private struct MacPlayerAboutPanel: View {
    @Binding var language: String
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    private var english: Bool { language == "en" }
    private func tr(_ gr: String, _ en: String) -> String { english ? en : gr }

    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSImage(named: NSImage.applicationIconName) ?? NSImage())
                .resizable().frame(width: 68, height: 68)
            Text("Mac Player PRO").font(.title.bold())
            Text("v1.2.40").font(.headline).foregroundStyle(.secondary)

            Button {
                if let url = URL(string: "https://github.com/gkevasi/BGK-MacPlayer-PRO/releases/latest") { openURL(url) }
            } label: {
                Label(tr("Έλεγχος για νέες εκδόσεις", "Check for updates"), systemImage: "arrow.clockwise")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            Text(tr("Ο έλεγχος ανοίγει τη σελίδα εκδόσεων του GitHub.", "Update checking opens the GitHub Releases page."))
                .font(.caption).foregroundStyle(.secondary)

            Divider()
            HStack {
                Text(tr("Γλώσσα", "Language")).fontWeight(.semibold)
                Spacer()
                Picker(tr("Γλώσσα", "Language"), selection: $language) {
                    Text("🇬🇷 Ελληνικά").tag("el")
                    Text("🇬🇧 English").tag("en")
                }
                .labelsHidden().frame(width: 170)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("Πλήρες εγχειρίδιο χρήσης", "Complete User Manual")).font(.title3.bold())
                ScrollView {
                    Text(ManualDocument.load(language: language))
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 330)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 2)
            Button(tr("Κλείσιμο", "Close")) { dismiss() }
                .keyboardShortcut(.defaultAction)
                .frame(maxWidth: .infinity)
        }
        .padding(22)
        .frame(width: 600, height: 680)
    }
}
