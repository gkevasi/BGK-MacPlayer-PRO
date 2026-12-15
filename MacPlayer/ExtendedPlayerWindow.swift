import SwiftUI
import AVKit
import Combine

/// Lightweight projection for the Extended song list. It deliberately does not
/// observe playback time, volume, silence analysis or other frequent player updates.
@MainActor
private final class PlaylistListProjection: ObservableObject {
    @Published private(set) var items: [MediaItem]
    @Published private(set) var preferenceSelectionIDs: Set<UUID>
    @Published private(set) var labelsByID: [UUID: [String]] = [:]
    @Published private(set) var folderName: String
    @Published private(set) var rootFolderPath: String
    @Published private(set) var playCountsByPath: [String: Int]
    @Published private(set) var currentID: UUID?
    @Published private(set) var playbackHistory: [PlaybackRecord]
    @Published private(set) var rankedItems: [MediaItem]
    @Published var searchText = ""
    @Published var selectedLabel = ""
    @Published var selectedCategory = ""

    private let player: PlayerModel
    private var isEditing = false
    private var cancellables: Set<AnyCancellable> = []

    init(player: PlayerModel) {
        self.player = player
        self.items = player.items
        self.preferenceSelectionIDs = Set(player.preferenceSelectionIDs)
        self.labelsByID = Self.makeLabels(player.items, player: player)
        self.folderName = player.folderName
        self.rootFolderPath = player.selectedFolderPath
        self.playCountsByPath = player.playCounts
        self.currentID = player.currentID
        self.playbackHistory = player.playbackHistory
        self.rankedItems = player.rankedItems

        player.$folderName
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                Task { @MainActor in self?.folderName = value; self?.rootFolderPath = player.selectedFolderPath }
            }
            .store(in: &cancellables)

        player.$labelsByPath
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.labelsByID = Self.makeLabels(self.items, player: self.player)
                }
            }
            .store(in: &cancellables)

        player.$items
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newItems in
                Task { @MainActor in
                    guard let self, self.items != newItems else { return }
                    self.items = newItems
                    self.labelsByID = Self.makeLabels(newItems, player: self.player)
                }
            }
            .store(in: &cancellables)

        player.$currentID
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                Task { @MainActor in
                    guard let self, !self.isEditing else { return }
                    self.currentID = value
                }
            }
            .store(in: &cancellables)

        player.$playbackHistory
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in Task { @MainActor in self?.playbackHistory = value } }
            .store(in: &cancellables)

        player.$playCounts
            .receive(on: DispatchQueue.main)
            .sink { [weak self] counts in
                Task { @MainActor in
                guard let self else { return }
                self.playCountsByPath = counts
                self.rankedItems = self.player.rankedItems
            }
            }
            .store(in: &cancellables)

        player.$preferenceSelectionIDs
            .receive(on: DispatchQueue.main)
            .sink { [weak self] ids in
                Task { @MainActor in
                    guard let self else { return }
                    let updated = Set(ids)
                    guard self.preferenceSelectionIDs != updated else { return }
                    self.preferenceSelectionIDs = updated
                }
            }
            .store(in: &cancellables)

        player.$embeddedLabelsRevision
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.labelsByID = Self.makeLabels(self.items, player: self.player)
                }
            }
            .store(in: &cancellables)

        // Read embedded MP3 labels only when this window is opened.
        player.preloadEmbeddedLabelsForExtendedList()
    }

    func setEditing(_ editing: Bool) {
        isEditing = editing
        // While editing, freeze the current-track marker and its automatic list tracking.
        // Refresh it once when leaving edit mode.
        if !editing { currentID = player.currentID }
    }

    private func relativeFolders(for item: MediaItem) -> [String] {
        let root = rootFolderPath
        let path = item.url.standardizedFileURL.path
        guard !root.isEmpty, path.hasPrefix(root + "/") else { return [] }
        let relative = String(path.dropFirst(root.count + 1))
        let parts = relative.split(separator: "/").dropLast().map(String.init)
        return parts
    }

    var availableCategories: [String] {
        let values = items.compactMap { relativeFolders(for: $0).first }
        return Array(Set(values)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    var availableLabels: [String] {
        guard !selectedCategory.isEmpty else { return [] }
        let folderLabels = items.compactMap { item -> String? in
            let parts = relativeFolders(for: item)
            guard parts.count > 1, parts[0].localizedCaseInsensitiveCompare(selectedCategory) == .orderedSame else { return nil }
            return parts[1]
        }
        let folderSet = Set(folderLabels.map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) })
        return player.allTrackLabels.filter { label in
            folderSet.contains(label.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current))
        }
    }

    var filteredItems: [MediaItem] {
        items.filter { item in
            let parts = relativeFolders(for: item)
            let matchesCategory = selectedCategory.isEmpty || (parts.first?.localizedCaseInsensitiveCompare(selectedCategory) == .orderedSame)
            let matchesSubfolder = selectedLabel.isEmpty || (parts.count > 1 && parts[1].localizedCaseInsensitiveCompare(selectedLabel) == .orderedSame)
            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            let matchesSearch = query.isEmpty
                || item.title.localizedCaseInsensitiveContains(query)
                || item.url.lastPathComponent.localizedCaseInsensitiveContains(query)
            return matchesCategory && matchesSubfolder && matchesSearch
        }
    }

    func addToPreferenceOrder(_ item: MediaItem) {
        player.addToPreferenceSelection(item)
    }

    func removeFromPreferenceOrder(_ item: MediaItem) {
        player.removeFromPreferenceSelection(item)
    }

    func rename(_ item: MediaItem, to name: String) { player.rename(item, to: name) }
    func remove(_ item: MediaItem) { player.remove(item) }
    func moveToTrash(_ item: MediaItem) { player.moveToTrash(item) }
    func addLabels(_ labels: Set<String>, to item: MediaItem) {
        var merged = Set(player.labels(for: item))
        merged.formUnion(labels)
        player.setLabels(merged, for: item)
        labelsByID[item.id] = player.labels(for: item)
    }

    func setLabels(_ labels: Set<String>, for item: MediaItem) {
        player.setLabels(labels, for: item)
        labelsByID[item.id] = player.labels(for: item)
    }

    func rank(for item: MediaItem) -> Int { playCountsByPath[item.historyKey, default: 0] }

    private static func makeLabels(_ items: [MediaItem], player: PlayerModel) -> [UUID: [String]] {
        var result: [UUID: [String]] = [:]
        result.reserveCapacity(items.count)
        for item in items {
            let labels = player.labels(for: item)
            if !labels.isEmpty { result[item.id] = labels }
        }
        return result
    }
}

/// Extended mode is a separate, resizable song-list window.
/// Clicking a song adds it to the preference order, without starting playback.
@MainActor
struct ExtendedPlayerWindow: View {
    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var projection: PlaylistListProjection
    @State private var showingRankHistory = false
    @State private var isEditing = false
    @State private var selectedEditIDs: Set<UUID> = []
    @State private var lastSelectedEditID: UUID?
    @State private var showingDeleteConfirmation = false
    @State private var showingRename = false
    @State private var renameText = ""
    @State private var showingTagEditor = false
    @State private var tagText = ""
    @State private var tagEditMode = "add"

    init(player: PlayerModel) {
        _projection = StateObject(wrappedValue: PlaylistListProjection(player: player))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Label("Λίστα Πολυμέσων", systemImage: "play.rectangle.on.rectangle")
                    .font(.headline)
                Text("| \(projection.folderName)")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Text(projection.items.count.formatted())
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                if isEditing {
                    Text("Επιλογή: \(selectedEditIDs.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Button("Ετικέτες…") { showingTagEditor = true }
                        .disabled(selectedEditIDs.isEmpty)
                        .controlSize(.small)
                    Button("Μετονομασία…") { beginRename() }
                        .disabled(selectedEditIDs.count != 1)
                        .controlSize(.small)
                    Button("Διαγραφή…") { showingDeleteConfirmation = true }
                        .disabled(selectedEditIDs.isEmpty || selectedEditIDs.contains(projection.currentID ?? UUID()))
                        .controlSize(.small)
                } else {
                    Button("Rank / Ιστορικό") { showingRankHistory = true }
                        .controlSize(.small)
                }
                Button(isEditing ? "Τέλος" : "Διόρθωση / Edit") {
                    isEditing.toggle()
                    projection.setEditing(isEditing)
                    selectedEditIDs.removeAll()
                    lastSelectedEditID = nil
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 7)

            HStack(spacing: 8) {
                Text("Προτιμήσεις")
                    .font(.subheadline.weight(.semibold))
                Picker("Φάκελος", selection: $projection.selectedCategory) {
                    Text("Όλοι οι φάκελοι").tag("")
                    ForEach(projection.availableCategories, id: \.self) { category in
                        Text(category).tag(category)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 190)
                .onChange(of: projection.selectedCategory) { _ in projection.selectedLabel = "" }
                Picker("Ετικέτα", selection: $projection.selectedLabel) {
                    Text(projection.selectedCategory.isEmpty ? "Επίλεξε φάκελο" : "Όλες οι ετικέτες").tag("")
                    ForEach(projection.availableLabels, id: \.self) { label in
                        Text(label).tag(label)
                    }
                }
                .labelsHidden()
                .disabled(projection.selectedCategory.isEmpty)
                .frame(maxWidth: 180)
                Spacer(minLength: 2)
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(isEditing ? "Αναζήτηση, π.χ. copy" : "Αναζήτηση πολυμέσου", text: $projection.searchText)
                        .textFieldStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
                .frame(minWidth: 130, maxWidth: 210)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)

            Divider()

            if projection.items.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "music.note.list")
                        .font(.system(size: 30))
                        .foregroundStyle(.secondary)
                    Text("Δεν υπάρχουν αρχεία πολυμέσων")
                        .font(.headline)
                    Text("Επίλεξε φάκελο από το παράθυρο Mini.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if projection.filteredItems.isEmpty {
                ContentUnavailableViewCompat(searchText: projection.searchText, selectedLabel: projection.selectedLabel)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { scrollProxy in
                  ScrollView {
                    LazyVStack(spacing: 0) {
                        HStack(spacing: 8) {
                            Text("#")
                                .frame(width: 30, alignment: .trailing)
                            Text("Πολυμέσο")
                            Spacer(minLength: 4)
                            Text(isEditing ? "Μέγεθος" : "Rank")
                                .frame(width: isEditing ? 92 : 42, alignment: .trailing)
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(Color(nsColor: .controlBackgroundColor))

                        ForEach(Array(projection.filteredItems.enumerated()), id: \.element.id) { index, item in
                            songRow(item, number: index + 1, isAlternate: index.isMultiple(of: 2))
                                .id(item.id)
                        }
                    }
                    .padding(.vertical, 2)
                  }
                  .onChange(of: projection.currentID) { newID in
                    guard !isEditing, let newID, projection.filteredItems.contains(where: { $0.id == newID }) else { return }
                    withAnimation(.easeInOut(duration: 0.2)) { scrollProxy.scrollTo(newID, anchor: .center) }
                  }
                }
            }
        }
        .sheet(isPresented: $showingRankHistory) {
            RankHistoryView(items: projection.rankedItems, history: projection.playbackHistory, rank: { projection.rank(for: $0) })
                .frame(minWidth: 520, minHeight: 480)
        }
        .sheet(isPresented: $showingRename) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Μετονομασία τραγουδιού").font(.headline)
                TextField("Νέο όνομα", text: $renameText)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Spacer()
                    Button("Ακύρωση") { showingRename = false }
                    Button("Αποθήκευση") {
                        if let id = selectedEditIDs.first, let item = projection.items.first(where: { $0.id == id }) {
                            projection.rename(item, to: renameText)
                        }
                        showingRename = false
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(18)
            .frame(width: 360)
        }
        .sheet(isPresented: $showingTagEditor) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Επεξεργασία ετικετών").font(.headline)
                Text("Επιλεγμένα τραγούδια: \(selectedEditIDs.count)")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Ενέργεια", selection: $tagEditMode) {
                    Text("Προσθήκη").tag("add")
                    Text("Αντικατάσταση").tag("replace")
                    Text("Κατάργηση").tag("remove")
                }
                .pickerStyle(.segmented)
                Text(tagModeHelp)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                TextField(tagEditMode == "remove" ? "Ετικέτες προς κατάργηση, κενό = όλες" : "Νέες ετικέτες, χωρισμένες με κόμμα", text: $tagText)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Spacer()
                    Button("Ακύρωση") { showingTagEditor = false }
                    Button(tagModeButtonTitle) { applyTagEdit() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(tagEditMode != "remove" && tagText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(18)
            .frame(width: 440)
        }
        .confirmationDialog("Διαγραφή επιλεγμένων τραγουδιών", isPresented: $showingDeleteConfirmation, titleVisibility: .visible) {
            Button("Αφαίρεση μόνο από τη λίστα", role: .destructive) { deleteSelected(fromDisk: false) }
            Button("Διαγραφή και από τον δίσκο (στον Κάδο)", role: .destructive) { deleteSelected(fromDisk: true) }
            Button("Ακύρωση", role: .cancel) {}
        } message: {
            Text("Θα επηρεαστούν \(selectedEditIDs.count) τραγούδια. Το τραγούδι που αναπαράγεται προστατεύεται και δεν θα διαγραφεί.")
        }
        .frame(minWidth: 420, idealWidth: 560, minHeight: 420, idealHeight: 720)
        .background(Color(nsColor: .windowBackgroundColor))
        .background(WindowFramePersistence(name: "MacPlayerPROPlaylistWindow"))
    }

    private func songRow(_ item: MediaItem, number: Int, isAlternate: Bool) -> some View {
        let isInPreferenceOrder = projection.preferenceSelectionIDs.contains(item.id)
        let isCurrentlyPlaying = projection.currentID == item.id
        let rawLabels = projection.labelsByID[item.id] ?? []
        let labels = rawLabels.filter { $0.caseInsensitiveCompare("Αγαπημένο") != .orderedSame }
            + (rawLabels.contains(where: { $0.caseInsensitiveCompare("Αγαπημένο") == .orderedSame }) ? ["Αγαπημένο"] : [])
        let rank = projection.rank(for: item)
        let isEditSelected = selectedEditIDs.contains(item.id)
        return Button {
            if isEditing {
                guard item.id != projection.currentID else { return }
                let modifiers = NSEvent.modifierFlags
                if modifiers.contains(.shift), let anchor = lastSelectedEditID,
                   let a = projection.filteredItems.firstIndex(where: { $0.id == anchor }),
                   let b = projection.filteredItems.firstIndex(where: { $0.id == item.id }) {
                    let range = min(a, b)...max(a, b)
                    selectedEditIDs = Set(projection.filteredItems[range].map(\.id).filter { $0 != projection.currentID })
                } else if modifiers.contains(.command) {
                    if selectedEditIDs.contains(item.id) { selectedEditIDs.remove(item.id) }
                    else { selectedEditIDs.insert(item.id) }
                    lastSelectedEditID = item.id
                } else {
                    selectedEditIDs = [item.id]
                    lastSelectedEditID = item.id
                }
            } else {
                projection.addToPreferenceOrder(item)
            }
        } label: {
            HStack(spacing: 8) {
                Text(String(number))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, alignment: .trailing)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 7) {
                        Text(item.title)
                            .font(.system(size: 12, weight: isInPreferenceOrder ? .semibold : .regular))
                            .foregroundStyle(item.isVideo ? (colorScheme == .dark ? Color(red: 1.0, green: 0.86, blue: 0.20) : Color(red: 0.58, green: 0.42, blue: 0.00)) : .primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if item.isVideo {
                            Text("ΒΙΝΤΕΟ")
                                .font(.system(size: 8, weight: .heavy))
                                .foregroundStyle(colorScheme == .dark ? Color(red: 1.0, green: 0.86, blue: 0.20) : Color(red: 0.58, green: 0.42, blue: 0.00))
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background((colorScheme == .dark ? Color(red: 1.0, green: 0.86, blue: 0.20) : Color(red: 0.58, green: 0.42, blue: 0.00)).opacity(0.12), in: Capsule())
                        }
                        Spacer(minLength: 3)
                        Text(isEditing ? item.formattedSize : "\(rank)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: isEditing ? 92 : 42, alignment: .trailing)
                            .fixedSize()
                    }
                    if !labels.isEmpty {
                        Text(labels.joined(separator: " · "))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.orange)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, labels.isEmpty ? 3 : 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isEditSelected ? Color.orange.opacity(0.18) : (isCurrentlyPlaying ? Color.green.opacity(0.13) : (isInPreferenceOrder
                        ? Color.accentColor.opacity(0.10)
                        : (isAlternate ? Color.primary.opacity(0.045) : Color.clear))))
            .overlay(RoundedRectangle(cornerRadius: 5)
                .stroke(isCurrentlyPlaying ? Color.green : (isEditSelected ? Color.orange : (isInPreferenceOrder ? Color.accentColor : Color.clear)), lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 5)
        .help(isEditing ? (item.id == projection.currentID ? "Το τραγούδι που παίζει είναι προστατευμένο" : "Επιλογή για επεξεργασία, Shift για εύρος, Command για μεμονωμένη επιλογή") : (isInPreferenceOrder ? "Έχει προστεθεί στη σειρά προτίμησης" : "Προσθήκη στη σειρά προτίμησης"))
    }

    private var tagModeHelp: String {
        switch tagEditMode {
        case "replace": return "Οι υπάρχουσες ετικέτες θα καταργηθούν και θα αντικατασταθούν από τις νέες."
        case "remove": return "Γράψε τις ετικέτες που θέλεις να αφαιρέσεις. Άφησε το πεδίο κενό για να καθαριστούν όλες."
        default: return "Οι νέες ετικέτες θα προστεθούν, διατηρώντας όσες υπάρχουν ήδη."
        }
    }

    private var tagModeButtonTitle: String {
        switch tagEditMode {
        case "replace": return "Αντικατάσταση"
        case "remove": return tagText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Κατάργηση όλων" : "Κατάργηση"
        default: return "Προσθήκη"
        }
    }

    private func applyTagEdit() {
        let requested = Set(tagText.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        for item in projection.items where selectedEditIDs.contains(item.id) && item.id != projection.currentID {
            let existing = Set(projection.labelsByID[item.id] ?? [])
            switch tagEditMode {
            case "replace":
                projection.setLabels(requested, for: item)
            case "remove":
                if requested.isEmpty {
                    projection.setLabels([], for: item)
                } else {
                    let remaining = Set(existing.filter { value in
                        !requested.contains(where: { $0.compare(value, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame })
                    })
                    projection.setLabels(remaining, for: item)
                }
            default:
                projection.addLabels(requested, to: item)
            }
        }
        showingTagEditor = false
        tagText = ""
        tagEditMode = "add"
    }

    private func beginRename() {
        guard let id = selectedEditIDs.first,
              let item = projection.items.first(where: { $0.id == id }) else { return }
        renameText = item.title
        showingRename = true
    }

    private func deleteSelected(fromDisk: Bool) {
        let targets = projection.items.filter { selectedEditIDs.contains($0.id) && $0.id != projection.currentID }
        for item in targets {
            if fromDisk { projection.moveToTrash(item) }
            else { projection.remove(item) }
        }
        selectedEditIDs.removeAll()
        lastSelectedEditID = nil
    }

}

private struct ContentUnavailableViewCompat: View {
    let searchText: String
    let selectedLabel: String
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 28)).foregroundStyle(.secondary)
            Text("Δεν βρέθηκαν τραγούδια").font(.headline)
            Text(searchText.isEmpty ? "Δεν υπάρχουν τραγούδια με αυτή την ετικέτα." : "Δοκίμασε διαφορετική αναζήτηση.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}


private struct RankHistoryView: View {
    let items: [MediaItem]
    let history: [PlaybackRecord]
    let rank: (MediaItem) -> Int
    @Environment(\.dismiss) private var dismiss
    @State private var tab = "Rank"

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Rank / Ιστορικό").font(.title2.bold())
                Spacer()
                Picker("Προβολή", selection: $tab) {
                    Text("Rank").tag("Rank")
                    Text("Ιστορικό").tag("Ιστορικό")
                }.pickerStyle(.segmented).frame(width: 210)
                Button(action: { dismiss() }) {
                    Label("Κλείσιμο", systemImage: "xmark.circle.fill")
                }
                .buttonStyle(.bordered)
                .help("Κλείσιμο Rank / Ιστορικού")
            }.padding(.horizontal).padding(.top)
            Divider()
            if tab == "Rank" {
                List(items.sorted { rank($0) > rank($1) }, id: \.id) { item in
                    HStack { Text(item.title); Spacer(); Text("\(rank(item))").monospacedDigit().foregroundStyle(.secondary) }
                }
            } else {
                List(history, id: \.playedAt) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.title)
                        Text(entry.playedAt.formatted(date: .numeric, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
