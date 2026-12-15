import SwiftUI
import AppKit

struct MacPlayerRootView: View {
    @AppStorage("macPlayerPRO.mode") private var mode = "Mini"
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var player: PlayerModel

    @AppStorage("macPlayerPRO.didCompleteFirstRun") private var didCompleteFirstRun = false
    @AppStorage("macPlayerPRO.language") private var language = "el"
    @State private var showingManual = false
    @State private var updateStatus = ""
    @State private var checkingUpdate = false

    var body: some View {
        Group {
            if didCompleteFirstRun {
                playerInterface
            } else {
                welcomeInterface
            }
        }
        .onAppear { mode = "Mini" }
    }

    private var welcomeInterface: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 12)
            Image(nsImage: NSImage(named: NSImage.applicationIconName) ?? NSImage())
                .resizable().interpolation(.high).frame(width: 104, height: 104)
            Text("Mac Player PRO")
                .font(.system(size: 29, weight: .bold, design: .rounded))
            Text("v1.2.40")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
            Button {
                Task { await checkForUpdates() }
            } label: {
                if checkingUpdate { ProgressView().controlSize(.small) }
                else { Label(language == "el" ? "Έλεγχος για νέες εκδόσεις" : "Check for Updates", systemImage: "arrow.clockwise") }
            }
            .disabled(checkingUpdate)
            .frame(maxWidth: 340)
            HStack(spacing: 12) {
                Text(language == "el" ? "Γλώσσα" : "Language")
                    .font(.headline)
                Picker("Language", selection: $language) {
                    Text("🇬🇷 Ελληνικά").tag("el")
                    Text("🇬🇧 English").tag("en")
                }
                .pickerStyle(.segmented).frame(width: 230)
            }
            Button {
                showingManual.toggle()
            } label: {
                Label(language == "el" ? "Εγχειρίδιο χρήσης" : "User Manual", systemImage: "book.closed")
            }
            if !updateStatus.isEmpty {
                Text(updateStatus).font(.callout).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).frame(maxWidth: 460)
            }
            if showingManual {
                ScrollView {
                    VStack(alignment: .leading, spacing: 9) {
                        Text(language == "el" ? "Πλήρες εγχειρίδιο χρήσης" : "Complete User Manual").font(.title3.bold())
                        Text(ManualDocument.load(language: language))
                            .font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                }
                .frame(maxWidth: 560, maxHeight: 270)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
            Button {
                didCompleteFirstRun = true
            } label: {
                Text(language == "el" ? "Έναρξη Player" : "Open Player")
                    .font(.headline).frame(width: 220)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            Text("Created by Βασίλειος Γκέκας")
                .font(.footnote).foregroundStyle(.tertiary)
            Spacer(minLength: 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(22)
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 620, minHeight: 500)
    }

    @MainActor
    private func checkForUpdates() async {
        checkingUpdate = true
        updateStatus = language == "el" ? "Έλεγχος στο GitHub…" : "Checking GitHub…"
        defer { checkingUpdate = false }
        guard let url = URL(string: "https://api.github.com/repos/gkevasi/BGK-MacPlayer-PRO/releases/latest") else { return }
        do {
            var request = URLRequest(url: url)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("MacPlayerPRO/1.2.40", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            if http.statusCode == 404 {
                updateStatus = language == "el" ? "Δεν έχει δημοσιευτεί ακόμη έκδοση στο GitHub. Έχεις την έκδοση v1.2.40." : "No GitHub release has been published yet. You have v1.2.40."
                return
            }
            guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
            let release = try JSONDecoder().decode(GitHubReleaseInfo.self, from: data)
            let latest = release.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            let current = "1.2.40"
            if latest.compare(current, options: .numeric) == .orderedDescending {
                updateStatus = language == "el" ? "Νέα έκδοση διαθέσιμη: v\(latest). Άνοιγμα σελίδας λήψης…" : "New version available: v\(latest). Opening download page…"
                if let releaseURL = URL(string: release.html_url) { NSWorkspace.shared.open(releaseURL) }
            } else {
                updateStatus = language == "el" ? "Έχεις την πιο πρόσφατη έκδοση (v1.2.40)." : "You have the latest version (v1.2.40)."
            }
        } catch {
            updateStatus = language == "el" ? "Δεν ήταν δυνατή η σύνδεση με το GitHub. Δοκίμασε ξανά αργότερα." : "Could not connect to GitHub. Please try again later."
        }
    }

    private var playerInterface: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "waveform")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.blue)
                Text("Mac Player PRO")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                Text("v1.2.40")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Color.blue.opacity(0.15), in: RoundedRectangle(cornerRadius: 5))
                Spacer()
                Picker("Mode", selection: $mode) {
                    Text("Mini").tag("Mini")
                    Text("Extended").tag("Extended")
                }
                .pickerStyle(.segmented)
                .frame(width: 190)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color(nsColor: .controlBackgroundColor))

            // Το πλαίσιο αναπαραγωγής είναι το ίδιο Mini PlayerWindow και στις δύο λειτουργίες.
            PlayerWindow()
        }
        .frame(minWidth: 620, minHeight: 390)
        .background(WindowFramePersistence(name: "MacPlayerPROMainWindow"))
        .onAppear {
            // Do not open an empty Extended list before the first folder is chosen
            // or before the saved security-scoped bookmark has been restored.
            if player.startupFolderResolutionComplete {
                if player.hasLoadedFolder && mode == "Extended" {
                    openExtendedBesidePlayer()
                } else if !player.hasLoadedFolder {
                    mode = "Mini"
                }
            }
        }
        .onChange(of: player.startupFolderResolutionComplete) { resolved in
            guard resolved else { return }
            if player.hasLoadedFolder {
                if mode == "Extended" { openExtendedBesidePlayer() }
            } else {
                mode = "Mini"
            }
        }
        .onChange(of: mode) { newMode in
            if newMode == "Extended" {
                if player.hasLoadedFolder {
                    openExtendedBesidePlayer()
                } else {
                    mode = "Mini"
                }
            } else {
                NSApp.windows.first(where: { $0.title.contains("Προτιμήσεις") })?.close()
            }
        }
    }

    // Open the independent playlist window, then arrange it beside the
    // dedicated player window. The player is a single Window scene, not a WindowGroup.
    private func openExtendedBesidePlayer() {
        openWindow(id: "playlist-window")
        arrangeWindows(attempt: 0)
    }

    private func arrangeWindows(attempt: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + (attempt == 0 ? 0.25 : 0.20)) {
            NSApp.activate(ignoringOtherApps: true)

            let playerWindow = NSApp.windows.first(where: {
                $0.identifier?.rawValue == "MacPlayerPROMainWindow"
            })
            let listWindow = NSApp.windows.first(where: {
                $0.identifier?.rawValue == "MacPlayerPROPlaylistWindow"
            })

            guard let playerWindow, let listWindow else {
                if attempt < 8 { arrangeWindows(attempt: attempt + 1) }
                return
            }

            let screen = playerWindow.screen ?? listWindow.screen ?? NSScreen.main
            if let visible = screen?.visibleFrame {
                let playerFrame = playerWindow.frame
                let listFrame = listWindow.frame
                let intersection = playerFrame.intersection(listFrame)
                let overlaps = !intersection.isNull && intersection.width > 80 && intersection.height > 80
                let playerOffscreen = !visible.intersects(playerFrame)
                let listOffscreen = !visible.intersects(listFrame)

                if overlaps || playerOffscreen || listOffscreen {
                    let margin: CGFloat = 12
                    var p = playerFrame
                    var l = listFrame
                    if p.width + l.width + margin <= visible.width - 20 {
                        p.origin.x = visible.minX + 10
                        l.origin.x = p.maxX + margin
                        p.origin.y = min(max(visible.minY + 10, visible.midY - p.height / 2), visible.maxY - p.height - 10)
                        l.origin.y = min(max(visible.minY + 10, visible.midY - l.height / 2), visible.maxY - l.height - 10)
                    } else {
                        p.origin.x = min(max(visible.minX + 10, p.origin.x), visible.maxX - p.width - 10)
                        l.origin.x = min(max(visible.minX + 10, l.origin.x), visible.maxX - l.width - 10)
                        p.origin.y = min(max(visible.minY + 10, visible.midY), visible.maxY - p.height - 10)
                        l.origin.y = min(max(visible.minY + 10, visible.midY - l.height - margin), visible.maxY - l.height - 10)
                        if p.intersects(l) { l.origin.y = max(visible.minY + 10, p.minY - l.height - margin) }
                    }
                    playerWindow.setFrame(p, display: true)
                    listWindow.setFrame(l, display: true)
                }
            }

            // Bring the player forward first, then leave the playlist active.
            playerWindow.orderFront(nil)
            listWindow.makeKeyAndOrderFront(nil)
        }
    }
}


private struct GitHubReleaseInfo: Decodable {
    let tag_name: String
    let html_url: String
}
