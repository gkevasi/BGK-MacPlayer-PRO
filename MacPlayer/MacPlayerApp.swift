import SwiftUI

@main
struct MacPlayerApp: App {
    @StateObject private var player = PlayerModel()
    @State private var showingAbout = false

    var body: some Scene {
        WindowGroup("Mac Player PRO v1.2.40", id: "player-window") {
            MacPlayerRootView()
                .environmentObject(player)
                .frame(minWidth: 620, minHeight: 390)
                .sheet(isPresented: $showingAbout) {
                    MacPlayerAboutView()
                }
        }
        .defaultSize(width: 660, height: 500)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("Σχετικά με το Mac Player PRO") { showingAbout = true }
            }
            CommandGroup(replacing: .newItem) {
                Button("Άνοιγμα φακέλου…") { player.chooseFolder() }
                    .keyboardShortcut("o", modifiers: .command)
            }
            CommandGroup(after: .windowArrangement) {
                Button("Αναπαραγωγή / Παύση") { player.togglePlayback() }
                    .keyboardShortcut(.space, modifiers: [])
                Button("Προηγούμενο") { player.playPrevious() }
                    .keyboardShortcut(.leftArrow, modifiers: [.command])
                Button("Επόμενο") { player.playNext() }
                    .keyboardShortcut(.rightArrow, modifiers: [.command])
                Button("Διακοπή") { player.stop() }
                    .keyboardShortcut(".", modifiers: [.command])
            }
        }

        Window("Mac Player PRO v1.2.40, Προτιμήσεις", id: "playlist-window") {
            ExtendedPlayerWindow(player: player)
                .frame(minWidth: 380, minHeight: 420)
                .background(WindowFramePersistence(name: "MacPlayerPROPlaylistWindow"))
        }
        .defaultSize(width: 540, height: 720)

    }
}

private struct MacPlayerAboutView: View {
    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                Image(nsImage: NSImage(named: NSImage.applicationIconName) ?? NSImage())
                    .resizable()
                    .frame(width: 76, height: 76)
                Text("Mac Player PRO")
                    .font(.system(size: 24, weight: .semibold))
                Text("Έκδοση v1.2.40")
                    .foregroundStyle(.secondary)
                Text("Created by Βασίλειος Γκέκας & OpenAI (ChatGPT)")
                    .multilineTextAlignment(.center)
                Text("Σχεδιασμός και ιδέα: Βασίλειος Γκέκας\nΣυνεργασία στην υλοποίηση: OpenAI (ChatGPT)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 22)
            .padding(.horizontal, 24)
            Divider().padding(.vertical, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(ManualDocument.load(language: "el"))
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.bottom, 22)
            }
        }
        .frame(width: 560, height: 680)
    }

    private func guideSection(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
