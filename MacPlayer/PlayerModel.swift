import Foundation
import AVFoundation
import AVKit
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import MediaPlayer

struct MediaItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var url: URL
    var cachedFileSize: Int64?
    init(url: URL) {
        self.id = UUID()
        self.url = url
        self.cachedFileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
    }
    var title: String { url.deletingPathExtension().lastPathComponent }
    var fileExtension: String { url.pathExtension.uppercased() }
    var isVideo: Bool { PlayerModel.videoExtensions.contains(url.pathExtension.lowercased()) }
    var fileSize: Int64 { cachedFileSize ?? (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0 }
    var formattedSize: String { ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file) }
    var historyKey: String { url.standardizedFileURL.path }
}

struct NamedPlaylist: Codable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var items: [MediaItem]
}

struct PlaybackRecord: Codable, Identifiable {
    var id: UUID = UUID()
    var path: String
    var title: String
    var playedAt: Date
}

// Αποθηκεύει τους χαρακτηρισμούς σε ιδιωτικά TXXX frames του ID3 tag.
// Υποστηρίζει MP3 με ID3v2.3 και ID3v2.4, χωρίς να πειράζει τα υπόλοιπα frames.
enum ID3LabelStore {
    private static let frameID = "TXXX"
    private static let description = "MACPLAYER_LABEL"

    private struct Frame {
        let id: String
        let payload: Data
        let raw: Data
    }

    static func readLabels(from url: URL) -> Set<String> {
        // Διαβάζουμε μόνο το ID3 header και το tag, όχι ολόκληρο το MP3.
        // Έτσι η ανανέωση του SwiftUI δεν προκαλεί επαναλαμβανόμενη ανάγνωση
        // μεγάλων αρχείων ήχου.
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 10),
              header.count == 10,
              String(data: header[0..<3], encoding: .ascii) == "ID3",
              let tagSize = readSyncSafe(header, at: 6),
              tagSize <= 64 * 1024 * 1024,
              let tagBody = try? handle.read(upToCount: tagSize),
              tagBody.count == tagSize else { return [] }
        var data = header
        data.append(tagBody)
        guard let parsed = parse(data),
              let frames = parsed.frames else { return [] }
        return Set(frames.compactMap { frame in
            guard frame.id == frameID else { return nil }
            return decodeLabel(frame.payload, version: parsed.version)
        })
    }

    static func writeLabels(_ labels: Set<String>, to url: URL) throws {
        guard url.pathExtension.lowercased() == "mp3" else { throw ID3Error.notMP3 }
        let original = try Data(contentsOf: url)
        let parsed = try parseForWriting(original)
        let retained = parsed.frames.filter { frame in
            !(frame.id == frameID && decodeLabel(frame.payload, version: parsed.version) != nil)
        }
        var framesData = Data()
        for frame in retained { framesData.append(frame.raw) }
        for label in labels.sorted(by: { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }) {
            guard !label.isEmpty else { continue }
            framesData.append(encodeLabel(label, version: parsed.version))
        }
        let tagSize = framesData.count
        guard tagSize < 0x0FFFFFFF else { throw ID3Error.tagTooLarge }
        var output = Data([0x49, 0x44, 0x33, parsed.version, 0, 0])
        output.append(syncSafe(tagSize))
        output.append(framesData)
        output.append(original.subdata(in: parsed.audioOffset..<original.count))
        try output.write(to: url, options: .atomic)
    }

    // Αποθηκεύει τα σημεία σιωπής στα ίδια τα MP3, σε ιδιωτικά TXXX frames.
    // Τα υπάρχοντα Labels και όλα τα άλλα ID3 frames διατηρούνται.
    struct SilenceMarkers: Codable, Equatable {
        let start: Double
        let end: Double
        let analysisVersion: Int
    }

    static func readSilenceMarkers(from url: URL) -> SilenceMarkers? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 10), header.count == 10,
              String(data: header[0..<3], encoding: .ascii) == "ID3",
              let tagSize = readSyncSafe(header, at: 6), tagSize <= 64 * 1024 * 1024,
              let body = try? handle.read(upToCount: tagSize), body.count == tagSize else { return nil }
        var data = header
        data.append(body)
        guard let parsed = parse(data), let frames = parsed.frames else { return nil }
        var values: [String: String] = [:]
        for frame in frames where frame.id == "TXXX" {
            if let pair = decodeTXXX(frame.payload) { values[pair.0] = pair.1 }
        }
        guard let startText = values["MACPLAYER_SILENCE_START"], let start = Double(startText),
              let endText = values["MACPLAYER_SILENCE_END"], let end = Double(endText),
              let versionText = values["MACPLAYER_ANALYSIS_VERSION"], let version = Int(versionText),
              start.isFinite, end.isFinite, start >= 0, end >= 0 else { return nil }
        return SilenceMarkers(start: start, end: end, analysisVersion: version)
    }

    static func writeSilenceMarkers(_ markers: SilenceMarkers, to url: URL) throws {
        guard url.pathExtension.lowercased() == "mp3" else { throw ID3Error.notMP3 }
        let original = try Data(contentsOf: url)
        let parsed = try parseForWriting(original)
        let keys: Set<String> = ["MACPLAYER_SILENCE_START", "MACPLAYER_SILENCE_END", "MACPLAYER_ANALYSIS_VERSION"]
        let retained = parsed.frames.filter { frame in
            guard frame.id == "TXXX", let pair = decodeTXXX(frame.payload) else { return true }
            return !keys.contains(pair.0)
        }
        var framesData = Data()
        for frame in retained { framesData.append(frame.raw) }
        let values = [
            ("MACPLAYER_SILENCE_START", String(format: "%.4f", markers.start)),
            ("MACPLAYER_SILENCE_END", String(format: "%.4f", markers.end)),
            ("MACPLAYER_ANALYSIS_VERSION", String(markers.analysisVersion))
        ]
        for (description, value) in values { framesData.append(encodeTXXX(description: description, value: value, version: parsed.version)) }
        guard framesData.count < 0x0FFFFFFF else { throw ID3Error.tagTooLarge }
        var output = Data([0x49, 0x44, 0x33, parsed.version, 0, 0])
        output.append(syncSafe(framesData.count))
        output.append(framesData)
        output.append(original.subdata(in: parsed.audioOffset..<original.count))
        try output.write(to: url, options: .atomic)
    }

    private static func decodeTXXX(_ payload: Data) -> (String, String)? {
        guard let encoding = payload.first else { return nil }
        let body = payload.dropFirst()
        if encoding == 3 {
            guard let separator = body.firstIndex(of: 0),
                  let description = String(data: Data(body[..<separator]), encoding: .utf8),
                  let value = String(data: Data(body[(separator + 1)...]), encoding: .utf8) else { return nil }
            return (description, value)
        }
        guard encoding == 1 || encoding == 2 else { return nil }
        let bytes = Array(body)
        var separator: Int? = nil
        if bytes.count >= 2 {
            for index in stride(from: 0, to: bytes.count - 1, by: 2) where bytes[index] == 0 && bytes[index + 1] == 0 { separator = index; break }
        }
        guard let separator else { return nil }
        let encodingName: String.Encoding = encoding == 1 ? .utf16 : .utf16BigEndian
        let descriptionData = Data(bytes[0..<separator])
        let valueData = Data(bytes[(separator + 2)..<bytes.count])
        guard let description = String(data: descriptionData, encoding: encodingName) else { return nil }
        let decodedValue = encoding == 1 ? Data([0xFF, 0xFE]) + valueData : valueData
        guard let value = String(data: decodedValue, encoding: encodingName) else { return nil }
        return (description, value)
    }

    private static func encodeTXXX(description: String, value: String, version: UInt8) -> Data {
        var payload = Data()
        if version == 3 {
            payload.append(1)
            payload.append(contentsOf: [0xFF, 0xFE])
            payload.append(description.data(using: .utf16LittleEndian) ?? Data())
            payload.append(contentsOf: [0, 0])
            payload.append(value.data(using: .utf16LittleEndian) ?? Data())
        } else {
            payload.append(3)
            payload.append(description.data(using: .utf8) ?? Data())
            payload.append(0)
            payload.append(value.data(using: .utf8) ?? Data())
        }
        var frame = Data("TXXX".utf8)
        frame.append(version == 4 ? syncSafe(payload.count) : bigEndian(payload.count))
        frame.append(contentsOf: [0, 0])
        frame.append(payload)
        return frame
    }

    private struct ParsedTag {
        let version: UInt8
        let frames: [Frame]
        let audioOffset: Int
    }

    private static func parse(_ data: Data) -> (version: UInt8, frames: [Frame]?)? {
        guard data.count >= 10, String(data: data[0..<3], encoding: .ascii) == "ID3" else { return nil }
        let version = data[3]
        guard version == 3 || version == 4 else { return nil }
        let flags = data[5]
        guard flags & 0x80 == 0, flags & 0x40 == 0, flags & 0x10 == 0 else { return nil }
        guard let size = readSyncSafe(data, at: 6), size <= data.count - 10 else { return nil }
        let end = 10 + size
        guard let frames = parseFrames(data, version: version, start: 10, end: end) else { return nil }
        return (version, frames)
    }

    private static func parseForWriting(_ data: Data) throws -> ParsedTag {
        guard data.count >= 3, String(data: data[0..<3], encoding: .ascii) == "ID3" else {
            return ParsedTag(version: 4, frames: [], audioOffset: 0)
        }
        guard data.count >= 10 else { throw ID3Error.unsupportedTag }
        let version = data[3]
        guard version == 3 || version == 4 else { throw ID3Error.unsupportedTag }
        let flags = data[5]
        // Δεν αγγίζουμε tags με unsynchronisation, extended header ή footer,
        // ώστε να μη χαθούν ή αλλοιωθούν άγνωστα μεταδεδομένα.
        guard flags & 0xF0 == 0 else { throw ID3Error.unsupportedTag }
        guard let size = readSyncSafe(data, at: 6), size <= data.count - 10 else { throw ID3Error.unsupportedTag }
        let end = 10 + size
        guard let frames = parseFrames(data, version: version, start: 10, end: end) else { throw ID3Error.unsupportedTag }
        return ParsedTag(version: version, frames: frames, audioOffset: end)
    }

    private static func parseFrames(_ data: Data, version: UInt8, start: Int, end: Int) -> [Frame]? {
        var result: [Frame] = []
        var offset = start
        while offset + 10 <= end {
            if data[offset] == 0 { break }
            guard let id = String(data: data[offset..<(offset + 4)], encoding: .ascii), id.utf8.count == 4 else { return nil }
            let size: Int
            if version == 4 {
                guard let parsed = readSyncSafe(data, at: offset + 4) else { return nil }
                size = parsed
            } else {
                size = Int(data[offset + 4]) << 24 | Int(data[offset + 5]) << 16 | Int(data[offset + 6]) << 8 | Int(data[offset + 7])
            }
            guard size >= 0, offset + 10 + size <= end else { return nil }
            let frameEnd = offset + 10 + size
            let payload = data[(offset + 10)..<frameEnd]
            let raw = data[offset..<frameEnd]
            result.append(Frame(id: id, payload: Data(payload), raw: Data(raw)))
            offset = frameEnd
        }
        return result
    }

    private static func encodeLabel(_ label: String, version: UInt8) -> Data {
        var payload = Data()
        if version == 3 {
            payload.append(1) // UTF-16 με BOM, όπως απαιτεί το ID3v2.3
            payload.append(contentsOf: [0xFF, 0xFE])
            payload.append(description.data(using: .utf16LittleEndian) ?? Data())
            payload.append(contentsOf: [0, 0])
            payload.append(label.data(using: .utf16LittleEndian) ?? Data())
        } else {
            payload.append(3) // UTF-8 στο ID3v2.4
            payload.append(description.data(using: .utf8) ?? Data())
            payload.append(0)
            payload.append(label.data(using: .utf8) ?? Data())
        }
        var frame = Data(frameID.utf8)
        frame.append(version == 4 ? syncSafe(payload.count) : bigEndian(payload.count))
        frame.append(contentsOf: [0, 0])
        frame.append(payload)
        return frame
    }

    private static func decodeLabel(_ payload: Data, version: UInt8) -> String? {
        guard let encoding = payload.first else { return nil }
        let body = payload.dropFirst()
        let descriptionData: Data
        let valueData: Data
        if encoding == 3 {
            guard let separator = body.firstIndex(of: 0) else { return nil }
            descriptionData = Data(body[..<separator])
            valueData = Data(body[(separator + 1)...])
            guard String(data: descriptionData, encoding: .utf8) == description else { return nil }
            return String(data: valueData, encoding: .utf8)
        } else if encoding == 1 || encoding == 2 {
            let bytes = Array(body)
            var separator: Int? = nil
            if bytes.count >= 2 {
                for index in stride(from: 0, to: bytes.count - 1, by: 2) where bytes[index] == 0 && bytes[index + 1] == 0 { separator = index; break }
            }
            guard let separator else { return nil }
            descriptionData = Data(bytes[0..<separator])
            valueData = Data(bytes[(separator + 2)..<bytes.count])
            let encodingName: String.Encoding = encoding == 1 ? .utf16 : .utf16BigEndian
            guard String(data: descriptionData, encoding: encodingName) == description else { return nil }
            let decodedValueData: Data = encoding == 1 ? Data([0xFF, 0xFE]) + valueData : valueData
            return String(data: decodedValueData, encoding: encodingName)
        }
        return nil
    }

    private static func syncSafe(_ value: Int) -> Data {
        Data([UInt8((value >> 21) & 0x7F), UInt8((value >> 14) & 0x7F), UInt8((value >> 7) & 0x7F), UInt8(value & 0x7F)])
    }
    private static func bigEndian(_ value: Int) -> Data {
        Data([UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)])
    }
    private static func readSyncSafe(_ data: Data, at offset: Int) -> Int? {
        guard offset + 4 <= data.count else { return nil }
        let b = Array(data[offset..<(offset + 4)])
        guard b.allSatisfy({ $0 & 0x80 == 0 }) else { return nil }
        return Int(b[0]) << 21 | Int(b[1]) << 14 | Int(b[2]) << 7 | Int(b[3])
    }

    enum ID3Error: LocalizedError {
        case notMP3, unsupportedTag, tagTooLarge
        var errorDescription: String? {
            switch self {
            case .notMP3: return "Υποστηρίζονται μόνο αρχεία MP3."
            case .unsupportedTag: return "Το υπάρχον ID3 tag έχει μορφή που δεν υποστηρίζεται για ασφαλή τροποποίηση. Δεν άλλαξε το αρχείο."
            case .tagTooLarge: return "Το ID3 tag είναι υπερβολικά μεγάλο."
            }
        }
    }
}


@MainActor
final class PlayerModel: ObservableObject {
    nonisolated static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "aiff", "aif", "caf", "alac", "flac", "ogg"]
    nonisolated static let videoExtensions: Set<String> = ["mp4", "m4v", "mov", "avi", "mpg", "mpeg"]

    private var mediaCommandTargets: [Any] = []

    @Published var items: [MediaItem] = []
    @Published var customPlaylists: [NamedPlaylist] = []
    @Published var labelsByPath: [String: Set<String>] = [:]
    // Οι ετικέτες συνδέονται με σταθερό UUID τραγουδιού, όχι με όνομα ή διαδρομή.
    private var labelsByTrackID: [UUID: Set<String>] = [:]
    private var trackIDsByPath: [String: UUID] = [:]
    @Published private(set) var embeddedLabelsRevision = 0
    @Published var selectedLabelFilter: String = ""
    private var embeddedLabelsByPath: [String: Set<String>] = [:]
    private var embeddedLabelsLoadedPaths: Set<String> = []
    private var id3PreloadTask: Task<Void, Never>?
    @Published var preferenceSequences: [NamedPlaylist] = []
    @Published var playedItems: [MediaItem] = []
    @Published var playbackHistory: [PlaybackRecord] = []
    @Published var playCounts: [String: Int] = [:]
    @Published var problematicPaths: Set<String> = []
    @Published var problematicItemForDecision: MediaItem?
    // Η γκρι επισήμανση αφορά μόνο την τρέχουσα εκτέλεση της εφαρμογής.
    @Published var playedThisSessionIDs: Set<UUID> = []
    @Published var durationByID: [UUID: Double] = [:]
    @Published var currentID: UUID?
    @Published var selectedID: UUID?
    @Published var preferenceSelectionIDs: [UUID] = []
    @Published var completedPreferenceIDs: [UUID] = []
    @Published var isPlaying = false
    @Published var shuffle = false
    @Published var includeSubfolders = true
    @Published var crossfadeEnabled = true
    @Published private(set) var silenceMarkersByPath: [String: ID3LabelStore.SilenceMarkers] = [:]
    @Published private(set) var silenceAnalysisStatusByPath: [String: String] = [:]
    private var silenceAnalysisTasks: [String: Task<Void, Never>] = [:]
    // Αποφεύγουμε πολλαπλές ταυτόχρονες αναγνώσεις διάρκειας για το ίδιο αρχείο.
    private var durationLoadingIDs: Set<UUID> = []
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var volume: Double = 0.75
    @Published var folderName = "Δεν έχει επιλεγεί φάκελος"
    @Published private(set) var startupFolderResolutionComplete = false
    var hasLoadedFolder: Bool { folderURL != nil }
    @Published var status = "Επίλεξε έναν φάκελο για να ξεκινήσεις"
    @Published var isScanningFolder = false
    @Published var scanProgress = 0
    @Published var searchText = ""
    @Published var player = AVPlayer()
    @Published private(set) var smartTransitionInProgress = false
    private var standbyPlayer = AVPlayer()
    private var smartTransitionTask: Task<Void, Never>?
    private var smartTransitionTargetID: UUID?
    private var silenceTransitionHandledID: UUID?
    private let smartCrossfadeDuration: Double = 5.0

    private var folderBookmark: Data?
    private var folderURL: URL?
    var selectedFolderPath: String { folderURL?.standardizedFileURL.path ?? "" }
    private var isFolderAccessing = false
    private var shuffleQueue: [UUID] = [] // legacy queue, retained for older saved-state compatibility
    private var shufflePlayedIDs: Set<UUID> = []
    private var shuffleNextID: UUID?
    private var priorityQueue: [UUID] = []
    private var timeObserver: Any?
    private weak var timeObserverPlayer: AVPlayer?
    private var endObserver: NSObjectProtocol?
    private var failureObserver: NSObjectProtocol?
    private var itemStatusObservation: NSKeyValueObservation?
    private var handledFailurePaths: Set<String> = []
    private var problematicPromptTask: Task<Void, Never>?
    // Κάθε νέα αναπαραγωγή αποκτά γενιά. Το STOP ακυρώνει όλες τις παλαιότερες
    // ασύγχρονες εντολές και ειδοποιήσεις, ώστε να μην ξεκινήσει ξανά τραγούδι.
    private var playbackGeneration: UInt64 = 0
    private var userStoppedPlayback = false
    private var isRestoring = false
    private var folderScanTask: Task<Void, Never>?
    private var folderEnumerationTask: Task<[URL], Never>?
    private var indexByID: [UUID: Int] = [:]
    private var itemByID: [UUID: MediaItem] = [:]
    // Cached number of playable files per containing folder.
    private var folderCountsByPath: [String: Int] = [:]
    private let stateWriteQueue = DispatchQueue(label: "gr.macplayer.state-writer", qos: .utility)

    private func rebuildItemIndexes() {
        indexByID.removeAll(keepingCapacity: true)
        itemByID.removeAll(keepingCapacity: true)
        indexByID.reserveCapacity(items.count)
        itemByID.reserveCapacity(items.count)
        folderCountsByPath.removeAll(keepingCapacity: true)
        for (index, item) in items.enumerated() {
            indexByID[item.id] = index
            itemByID[item.id] = item
            let parentPath = item.url.deletingLastPathComponent().standardizedFileURL.path
            folderCountsByPath[parentPath, default: 0] += 1
        }
    }

    var currentItem: MediaItem? { currentID.flatMap { itemByID[$0] } ?? items.first { $0.id == currentID } }
    var nextID: UUID? {
        // Η χειροκίνητη επιλογή από το μπλε «Επόμενο τραγούδι» υπερισχύει
        // προσωρινά της σειράς προτίμησης, χωρίς να ξεκινά αναπαραγωγή.
        if let queued = priorityQueue.first, let item = itemByID[queued], !problematicPaths.contains(item.historyKey) { return queued }
        if let preferred = preferenceSelectionIDs.first, let item = itemByID[preferred], !problematicPaths.contains(item.historyKey) { return preferred }
        if shuffle {
            if let queued = shuffleNextID, queued != currentID, let item = itemByID[queued], !problematicPaths.contains(item.historyKey) { return queued }
            return randomUnplayedID()
        }
        guard let currentID, let index = indexByID[currentID] else { return nil }
        return items.dropFirst(index + 1).first(where: { !problematicPaths.contains($0.historyKey) })?.id
    }
    var selectedItem: MediaItem? { selectedID.flatMap { itemByID[$0] } ?? items.first { $0.id == selectedID } }
    var preferenceSelectionItems: [MediaItem] { preferenceSelectionIDs.compactMap { itemByID[$0] } }
    var completedPreferenceItems: [MediaItem] { completedPreferenceIDs.compactMap { itemByID[$0] } }
    func preferenceNumber(for item: MediaItem) -> Int? {
        if let index = preferenceSelectionIDs.firstIndex(of: item.id) { return index + 1 }
        if let index = completedPreferenceIDs.firstIndex(of: item.id) { return index + 1 }
        return nil
    }
    // Τα Labels των MP3 διαβάζονται από τα ID3 tags. Τα υπόλοιπα formats
    // εξακολουθούν να χρησιμοποιούν τοπικό αρχείο TrackLabels.json.
    private func labelIdentity(_ value: String) -> String {
        let cleaned = value
            .replacingOccurrences(of: "\u{200B}", with: "")
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let folded = cleaned.decomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "el_GR"))
        return String(folded.unicodeScalars.filter { scalar in
            scalar.properties.generalCategory != .nonspacingMark &&
            scalar.properties.generalCategory != .spacingMark &&
            scalar.properties.generalCategory != .format
        }).lowercased()
    }

    private func uniqueLabels<S: Sequence>(_ values: S) -> [String] where S.Element == String {
        var canonical: [String: String] = [:]
        for raw in values {
            let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            guard !cleaned.isEmpty else { continue }
            let key = labelIdentity(cleaned)
            if let existing = canonical[key] {
                // Κρατάμε μία μόνο γραφή, προτιμώντας εκείνη με σωστή ελληνική κεφαλαιογράφηση.
                if cleaned.localizedStandardCompare(existing) == .orderedAscending { canonical[key] = cleaned }
            } else { canonical[key] = cleaned }
        }
        return canonical.values.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    var allTrackLabels: [String] {
        uniqueLabels(labelsByTrackID.values.flatMap { $0 } + labelsByPath.values.flatMap { $0 } + embeddedLabelsByPath.values.flatMap { $0 })
    }

    func labels(for item: MediaItem) -> [String] {
        let key = item.historyKey
        // Συνδυάζουμε τα Labels του ID3 με το τοπικό αντίγραφο ασφαλείας.
        // Έτσι ένα tag που δεν μπορεί να αναγνωστεί από κάποιο MP3 δεν
        // εξαφανίζει χαρακτηρισμούς που έχουν ήδη αποθηκευτεί από το MacPlayer.
        let embedded = embeddedLabelsByPath[key] ?? []
        let backup = labelsByTrackID[item.id] ?? labelsByPath[key] ?? []
        return uniqueLabels(embedded.union(backup))
    }

    private func preloadEmbeddedLabels(for media: [MediaItem]) {
        id3PreloadTask?.cancel()
        let mp3s = media.filter {
            $0.url.pathExtension.lowercased() == "mp3" && !embeddedLabelsLoadedPaths.contains($0.historyKey)
        }
        guard !mp3s.isEmpty else { return }
        id3PreloadTask = Task { [weak self] in
            let result = await Task.detached(priority: .background) {
                var values: [String: Set<String>] = [:]
                values.reserveCapacity(mp3s.count)
                for item in mp3s {
                    if Task.isCancelled { break }
                    values[item.historyKey] = ID3LabelStore.readLabels(from: item.url)
                }
                return values
            }.value
            guard !Task.isCancelled, let self else { return }
            for (path, labels) in result {
                self.embeddedLabelsByPath[path] = labels
                self.embeddedLabelsLoadedPaths.insert(path)
            }
            self.embeddedLabelsRevision += 1
            self.objectWillChange.send()
        }
    }

    // Η ανάγνωση των ID3 Labels ξεκινά μόνο όταν ανοίξει το Extended.
    // Εκτελείται σε background task και δεν συμμετέχει στον χρόνο αναπαραγωγής.
    func preloadEmbeddedLabelsForExtendedList() {
        preloadEmbeddedLabels(for: items)
    }

    // Αντικαθιστά συνολικά τους χαρακτηρισμούς ενός τραγουδιού.
    // Χρησιμοποιείται από το παράθυρο επεξεργασίας ώστε προσθήκες και αφαιρέσεις
    // πολλαπλών Labels να αποθηκεύονται ως μία συνεπής αλλαγή.
    func setLabels(_ values: Set<String>, for item: MediaItem) {
        saveLabels(Set(uniqueLabels(values)), for: item)
        objectWillChange.send()
    }

    func toggleLabel(_ label: String, for item: MediaItem) {
        var values = Set(labels(for: item))
        let identity = labelIdentity(label)
        values = Set(values.filter { labelIdentity($0) != identity })
        if !labels(for: item).contains(where: { labelIdentity($0) == identity }) { values.insert(label) }
        saveLabels(Set(uniqueLabels(values)), for: item)
    }

    func addLabel(_ rawLabel: String, to item: MediaItem) {
        let label = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { return }
        let canonical = allTrackLabels.first { labelIdentity($0) == labelIdentity(label) } ?? label
        var values = Set(labels(for: item))
        values.insert(canonical)
        saveLabels(Set(uniqueLabels(values)), for: item)
    }

    // Μετονομασία Label σε όλα τα τραγούδια του φορτωμένου καταλόγου.
    // Οι αντιστοιχίσεις των τραγουδιών διατηρούνται και τα MP3 ενημερώνονται στα ID3 tags.
    func renameLabel(_ oldLabel: String, to rawNewLabel: String) {
        let newLabel = rawNewLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !newLabel.isEmpty else {
            status = "Το όνομα του Label δεν μπορεί να είναι κενό."
            return
        }
        let oldIdentity = labelIdentity(oldLabel)
        let newIdentity = labelIdentity(newLabel)
        guard !oldIdentity.isEmpty else { return }
        if oldIdentity == newIdentity && oldLabel == newLabel { return }

        let affectedItems = items.filter { item in
            labels(for: item).contains { labelIdentity($0) == oldIdentity }
        }
        guard !affectedItems.isEmpty else {
            status = "Δεν βρέθηκαν τραγούδια με το Label «\(oldLabel)»."
            return
        }

        // Αν υπάρχει ήδη Label με το νέο όνομα, γίνεται συγχώνευση χωρίς διπλοεγγραφές.
        for item in affectedItems {
            var values = Set(labels(for: item).filter { labelIdentity($0) != oldIdentity })
            values.insert(newLabel)
            saveLabels(Set(uniqueLabels(values)), for: item)
        }
        status = "Το Label «\(oldLabel)» μετονομάστηκε σε «\(newLabel)» σε \(affectedItems.count) τραγούδια."
        objectWillChange.send()
    }

    private func saveLabels(_ values: Set<String>, for item: MediaItem) {
        // Το σταθερό UUID είναι η κύρια ταυτότητα. Το path διατηρείται μόνο
        // ως συμβατότητα με παλαιότερες εκδόσεις και για τα υπάρχοντα φίλτρα.
        trackIDsByPath[item.historyKey] = item.id
        if values.isEmpty {
            labelsByTrackID.removeValue(forKey: item.id)
            labelsByPath.removeValue(forKey: item.historyKey)
        } else {
            labelsByTrackID[item.id] = values
            labelsByPath[item.historyKey] = values
        }
        persistTrackLabels()

        if item.url.pathExtension.lowercased() == "mp3" {
            do {
                try ID3LabelStore.writeLabels(values, to: item.url)
                embeddedLabelsByPath[item.historyKey] = values
                embeddedLabelsLoadedPaths.insert(item.historyKey)
                status = "Οι χαρακτηρισμοί αποθηκεύτηκαν στο ID3 και στο αντίγραφο ασφαλείας του MacPlayer."
            } catch {
                // Δεν διαγράφουμε το τοπικό αντίγραφο αν το ID3 δεν υποστηρίζεται.
                status = "Οι χαρακτηρισμοί διατηρήθηκαν στο MacPlayer. Δεν ήταν δυνατή η εγγραφή ID3: \(error.localizedDescription)"
            }
        } else {
            status = "Οι χαρακτηρισμοί αποθηκεύτηκαν στο MacPlayer."
        }
        objectWillChange.send()
    }
    private var trackLabelsURL: URL { supportURL("TrackLabels.json") }
    private var trackIDsURL: URL { supportURL("TrackIDs.json") }
    private var trackLabelsByIDURL: URL { supportURL("TrackLabelsByID.json") }
    private func supportURL(_ name: String) -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MacPlayer", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name)
    }
    private func persistTrackLabels() {
        if let data = try? JSONEncoder().encode(labelsByPath.mapValues { Array($0) }) { try? data.write(to: trackLabelsURL, options: .atomic) }
        if let data = try? JSONEncoder().encode(trackIDsByPath) { try? data.write(to: trackIDsURL, options: .atomic) }
        if let data = try? JSONEncoder().encode(labelsByTrackID.mapValues { Array($0) }) { try? data.write(to: trackLabelsByIDURL, options: .atomic) }
    }
    private func restoreTrackLabels() {
        if let data = try? Data(contentsOf: trackLabelsURL), let saved = try? JSONDecoder().decode([String: [String]].self, from: data) {
            labelsByPath = saved.mapValues { Set($0) }
        }
        if let data = try? Data(contentsOf: trackIDsURL), let saved = try? JSONDecoder().decode([String: UUID].self, from: data) {
            trackIDsByPath = saved
        }
        if let data = try? Data(contentsOf: trackLabelsByIDURL), let saved = try? JSONDecoder().decode([UUID: [String]].self, from: data) {
            labelsByTrackID = saved.mapValues { Set($0) }
        }
    }
    var filteredItems: [MediaItem] {
        var result = items
        if !selectedLabelFilter.isEmpty { result = result.filter { labels(for: $0).contains(selectedLabelFilter) } }
        if !searchText.isEmpty { result = result.filter { $0.title.localizedCaseInsensitiveContains(searchText) } }
        return result
    }
    // Το ranking δεν ταξινομείται ξανά σε κάθε ανανέωση του player (π.χ. κάθε 0,5 sec).
    private var rankedItemsCache: [MediaItem] = []
    private func rebuildRankedItems() {
        rankedItemsCache = items.sorted {
            let a = playCounts[$0.historyKey, default: 0]
            let b = playCounts[$1.historyKey, default: 0]
            return a == b ? $0.title.localizedStandardCompare($1.title) == .orderedAscending : a > b
        }
    }
    var rankedItems: [MediaItem] { rankedItemsCache }
    func playCount(for item: MediaItem) -> Int { playCounts[item.historyKey, default: 0] }
    var formattedTime: String { "\(Self.clock(currentTime)) / \(Self.clock(duration))" }
    var remainingTime: Double { max(0, duration - currentTime) }
    var totalPlaylistDuration: Double { items.reduce(0) { $0 + (durationByID[$1.id] ?? 0) } }
    var remainingPlaylistDuration: Double {
        items.reduce(0) { total, item in
            total + (item.id == currentID ? max(0, (durationByID[item.id] ?? duration) - currentTime) : (durationByID[item.id] ?? 0))
        }
    }

    init() {
        player.volume = Float(volume)
        restoreState()
        restoreCustomPlaylists()
        restoreTrackLabels()
        restoreSilenceMarkers()
        restorePreferenceSequences()
        installTimeObserver(on: player)
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] notification in
            Task { @MainActor in
                guard let self, let endedItem = notification.object as? AVPlayerItem,
                      self.isPlaying, !self.userStoppedPlayback,
                      endedItem === self.player.currentItem, !self.smartTransitionInProgress else { return }
                self.recordSuccessfulCompletion()
                self.playNext()
            }
        }
        failureObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: nil, queue: .main) { [weak self] notification in
            Task { @MainActor in
                guard let self, let failedItem = notification.object as? AVPlayerItem,
                      self.isPlaying, !self.userStoppedPlayback else { return }
                self.handlePlaybackFailure(failedItem)
            }
        }
        installMediaKeyCommands()
        // Restore the last selected folder only after the application has finished
        // initializing its playback observers and command handlers.
        Task { @MainActor [weak self] in
            await Task.yield()
            self?.restoreLastFolderIfAvailable()
        }
    }

    private func installMediaKeyCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true
        center.stopCommand.isEnabled = true

        mediaCommandTargets.append(center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if !self.isPlaying { self.togglePlayback() }
            }
            return .success
        })
        mediaCommandTargets.append(center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.isPlaying { self.togglePlayback() }
            }
            return .success
        })
        mediaCommandTargets.append(center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayback() }
            return .success
        })
        mediaCommandTargets.append(center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playNext() }
            return .success
        })
        mediaCommandTargets.append(center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playPrevious() }
            return .success
        })
        mediaCommandTargets.append(center.stopCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.stop() }
            return .success
        })
    }

    private func installTimeObserver(on observedPlayer: AVPlayer) {
        if let timeObserver, let owner = timeObserverPlayer { owner.removeTimeObserver(timeObserver) }
        timeObserverPlayer = observedPlayer
        timeObserver = observedPlayer.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            Task { @MainActor in
                guard let self, observedPlayer === self.player else { return }
                self.currentTime = time.seconds.isFinite ? max(0, time.seconds) : 0
                let seconds = observedPlayer.currentItem?.duration.seconds ?? 0
                self.duration = seconds.isFinite ? max(0, seconds) : 0
                if let id = self.currentID, self.duration > 0 { self.durationByID[id] = self.duration }
                self.considerSmartTransition(at: self.currentTime)
            }
        }
    }

    var folderTrackCount: Int { items.count }

    func addFilesFromFolders() {
        let panel = NSOpenPanel()
        panel.title = "Επίλεξε τραγούδια από διαφορετικούς φακέλους"
        panel.prompt = "Προσθήκη τραγουδιών"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls.filter { url in
            let ext = url.pathExtension.lowercased()
            return Self.audioExtensions.contains(ext) || Self.videoExtensions.contains(ext)
        }
        var known = Set(items.map { $0.historyKey })
        let additions = urls.filter { known.insert($0.standardizedFileURL.path).inserted }.map { MediaItem(url: $0) }
        items.append(contentsOf: additions)
        rebuildItemIndexes()
        selectedID = additions.first?.id ?? selectedID
        saveState()
        status = "Προστέθηκαν \(additions.count) αρχεία από διαφορετικούς φακέλους"
    }

    func saveCustomPlaylist(named rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { status = "Δώσε όνομα στη λίστα"; return }
        guard !items.isEmpty else { status = "Η λίστα δεν περιέχει τραγούδια"; return }
        let playlist = NamedPlaylist(name: name, items: items)
        if let index = customPlaylists.firstIndex(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            customPlaylists[index] = playlist
        } else {
            customPlaylists.append(playlist)
        }
        persistCustomPlaylists()
        status = "Αποθηκεύτηκε η προσωπική λίστα «\(name)»"
    }

    func loadCustomPlaylist(_ playlist: NamedPlaylist) {
        stop()
        player.replaceCurrentItem(with: nil)
        items = playlist.items.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        rebuildItemIndexes()
        currentID = nil
        selectedID = items.first?.id
        shuffleQueue.removeAll()
        shufflePlayedIDs.removeAll()
        shuffleNextID = nil
        priorityQueue.removeAll()
        if shuffle { prepareNextShuffleItem() }
        saveState()
        status = "Φορτώθηκε η λίστα «\(playlist.name)», \(items.count) αρχεία"
    }

    func deleteCustomPlaylist(_ playlist: NamedPlaylist) {
        customPlaylists.removeAll { $0.id == playlist.id }
        persistCustomPlaylists()
        status = "Διαγράφηκε η προσωπική λίστα «\(playlist.name)»"
    }

    private var customPlaylistsURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MacPlayer", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("PersonalPlaylists.json")
    }
    private func persistCustomPlaylists() {
        if let data = try? JSONEncoder.pretty.encode(customPlaylists) { try? data.write(to: customPlaylistsURL, options: .atomic) }
    }
    private func restoreCustomPlaylists() {
        guard let data = try? Data(contentsOf: customPlaylistsURL), let saved = try? JSONDecoder().decode([NamedPlaylist].self, from: data) else { return }
        customPlaylists = saved
    }

    private var preferenceSequencesURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MacPlayer", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("PreferenceSequences.json")
    }

    private func persistPreferenceSequences() {
        if let data = try? JSONEncoder.pretty.encode(preferenceSequences) { try? data.write(to: preferenceSequencesURL, options: .atomic) }
    }

    private func restorePreferenceSequences() {
        guard let data = try? Data(contentsOf: preferenceSequencesURL), let saved = try? JSONDecoder().decode([NamedPlaylist].self, from: data) else { return }
        preferenceSequences = saved
    }

    func savePreferenceSequence(named rawName: String) {
        guard !shuffle else { status = "Η αποθήκευση σειράς προτίμησης γίνεται μόνο στην κανονική σειρά"; return }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { status = "Δώσε όνομα στη σειρά προτίμησης"; return }
        let chosenItems = preferenceSelectionItems
        guard !chosenItems.isEmpty else { status = "Επίλεξε πρώτα τραγούδια στη λίστα για τη σειρά προτίμησης"; return }
        let sequence = NamedPlaylist(name: name, items: chosenItems)
        if let index = preferenceSequences.firstIndex(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            preferenceSequences[index] = sequence
        } else {
            preferenceSequences.append(sequence)
        }
        persistPreferenceSequences()
        status = "Αποθηκεύτηκε η σειρά προτίμησης «\(name)»"
    }

    func loadPreferenceSequence(_ sequence: NamedPlaylist) {
        guard !shuffle else { return }
        stop()
        player.replaceCurrentItem(with: nil)
        items = sequence.items.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        rebuildItemIndexes()
        currentID = nil
        selectedID = items.first?.id
        preferenceSelectionIDs = items.map(\.id)
        completedPreferenceIDs.removeAll()
        priorityQueue.removeAll()
        saveState()
        status = "Φορτώθηκε η σειρά προτίμησης «\(sequence.name)», \(items.count) αρχεία"
    }

    func deletePreferenceSequence(_ sequence: NamedPlaylist) {
        preferenceSequences.removeAll { $0.id == sequence.id }
        persistPreferenceSequences()
        status = "Διαγράφηκε η σειρά προτίμησης «\(sequence.name)»"
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "Επίλεξε φάκελο μουσικής και βίντεο"
        panel.prompt = "Επιλογή φακέλου"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false

        // Η επιλογή γίνεται με σαφή ερώτηση μετά την επιλογή φακέλου,
        // επειδή το accessory checkbox του NSOpenPanel δεν εμφανίζεται αξιόπιστα σε όλες τις εκδόσεις macOS.
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let choice = NSAlert()
        choice.messageText = "Να συμπεριληφθούν οι υποφάκελοι;"
        choice.informativeText = "Επίλεξε αν η καταμέτρηση θα γίνει μόνο στον φάκελο που διάλεξες ή και σε όλους τους υποφακέλους του."
        choice.addButton(withTitle: "Με υποφακέλους")
        choice.addButton(withTitle: "Μόνο αυτός ο φάκελος")
        choice.addButton(withTitle: "Άκυρο")
        switch choice.runModal() {
        case .alertFirstButtonReturn:
            includeSubfolders = true
        case .alertSecondButtonReturn:
            includeSubfolders = false
        default:
            return
        }
        loadFolder(url)
    }

    private func restoreLastFolderIfAvailable() {
        guard let bookmark = folderBookmark else {
            // First launch: start in Mini and request the initial folder.
            UserDefaults.standard.set("Mini", forKey: "macPlayerPRO.mode")
            status = "Δεν έχει επιλεγεί φάκελος, επίλεξε τον φάκελο μουσικής σου"
            startupFolderResolutionComplete = true
            chooseFolder()
            return
        }

        var isStale = false
        do {
            let url = try URL(
                resolvingBookmarkData: bookmark,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else {
                folderBookmark = nil
                folderURL = nil
                saveState()
                UserDefaults.standard.set("Mini", forKey: "macPlayerPRO.mode")
                startupFolderResolutionComplete = true
                chooseFolder()
                return
            }

            if isStale {
                folderBookmark = try? url.bookmarkData(
                    options: [.withSecurityScope],
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )
            }
            startupFolderResolutionComplete = true
            loadFolder(url)
        } catch {
            // The bookmark can no longer be resolved (for example, the folder
            // was deleted or its volume is unavailable). Ask for a new folder.
            folderBookmark = nil
            folderURL = nil
            saveState()
            UserDefaults.standard.set("Mini", forKey: "macPlayerPRO.mode")
            startupFolderResolutionComplete = true
            chooseFolder()
        }
    }

    func cancelFolderScan() {
        folderScanTask?.cancel()
        folderEnumerationTask?.cancel()
        folderScanTask = nil
        folderEnumerationTask = nil
        isScanningFolder = false
        status = "Η αναζήτηση φακέλου ακυρώθηκε"
    }

    func loadFolder(_ url: URL) {
        folderScanTask?.cancel()
        folderEnumerationTask?.cancel()
        id3PreloadTask?.cancel()
        embeddedLabelsByPath.removeAll(keepingCapacity: true)
        embeddedLabelsLoadedPaths.removeAll(keepingCapacity: true)
        let hasAccess = url.startAccessingSecurityScopedResource()
        if isFolderAccessing, let oldURL = folderURL { oldURL.stopAccessingSecurityScopedResource() }
        isFolderAccessing = hasAccess
        do { folderBookmark = try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) }
        catch { folderBookmark = nil }
        folderURL = url
        folderName = url.lastPathComponent
        // Save the security-scoped bookmark immediately so the folder is remembered
        // even if the user quits while the initial scan is still running.
        saveState()
        isScanningFolder = true
        scanProgress = 0
        status = "Αναζήτηση τραγουδιών και βίντεο…"

        let audio = Self.audioExtensions
        let video = Self.videoExtensions
        let shouldIncludeSubfolders = includeSubfolders
        let scan = Task.detached(priority: .utility) { () -> [URL] in
            var found: [URL] = []
            let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey]
            if shouldIncludeSubfolders {
                if let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys,
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
                    while let fileURL = enumerator.nextObject() as? URL {
                        if Task.isCancelled { break }
                        let values = try? fileURL.resourceValues(forKeys: Set(keys))
                        guard values?.isRegularFile == true else { continue }
                        let ext = fileURL.pathExtension.lowercased()
                        if audio.contains(ext) || video.contains(ext) { found.append(fileURL) }
                    }
                }
            } else {
                let children = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys,
                    options: [.skipsHiddenFiles, .skipsPackageDescendants])) ?? []
                for fileURL in children {
                    if Task.isCancelled { break }
                    let values = try? fileURL.resourceValues(forKeys: Set(keys))
                    guard values?.isRegularFile == true else { continue }
                    let ext = fileURL.pathExtension.lowercased()
                    if audio.contains(ext) || video.contains(ext) { found.append(fileURL) }
                }
            }
            if !Task.isCancelled {
                found.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            }
            return found
        }
        folderEnumerationTask = scan
        folderScanTask = Task { [weak self] in
            let found = await scan.value
            guard !Task.isCancelled, let self else { return }
            let oldByPath = Dictionary(self.items.map { ($0.historyKey, $0) }, uniquingKeysWith: { first, _ in first })
            self.items = found.map { fileURL in
                let path = fileURL.standardizedFileURL.path
                if let existing = oldByPath[path] {
                    self.trackIDsByPath[path] = existing.id
                    if self.labelsByTrackID[existing.id] == nil, let legacy = self.labelsByPath[path] {
                        self.labelsByTrackID[existing.id] = legacy
                    }
                    return existing
                }
                var fresh = MediaItem(url: fileURL)
                if let stableID = self.trackIDsByPath[path] {
                    fresh.id = stableID
                } else {
                    self.trackIDsByPath[path] = fresh.id
                }
                if self.labelsByTrackID[fresh.id] == nil, let legacy = self.labelsByPath[path] {
                    self.labelsByTrackID[fresh.id] = legacy
                }
                return fresh
            }
            self.persistTrackLabels()
            self.rebuildItemIndexes()
            self.rebuildRankedItems()
            self.playedItems = self.items.filter { self.playCounts[$0.historyKey, default: 0] > 0 }
                .sorted { self.playCounts[$0.historyKey, default: 0] > self.playCounts[$1.historyKey, default: 0] }
            self.rebuildItemIndexes()
            // Select the first track for display, but do not start playback automatically.
            self.currentID = self.items.first?.id
            self.selectedID = self.items.first?.id
            self.shuffleQueue.removeAll()
            self.shufflePlayedIDs.removeAll()
            self.shuffleNextID = nil
            self.priorityQueue.removeAll()
            if self.shuffle { self.prepareNextShuffleItem() }
            self.isScanningFolder = false
            self.folderScanTask = nil
            self.folderEnumerationTask = nil
            self.status = "Βρέθηκαν \(self.items.count) αρχεία στον επιλεγμένο φάκελο"
            self.saveState()
        }
    }

    private func loadDurations(for media: [MediaItem]) {
        // Περιορισμένος αριθμός ταυτόχρονων αναγνώσεων, ώστε μεγάλες λίστες
        // να μη δημιουργούν χιλιάδες εργασίες AVFoundation ταυτόχρονα.
        Task { [weak self] in
            await withTaskGroup(of: (UUID, Double?).self) { group in
                var iterator = media.makeIterator()
                let concurrencyLimit = 6
                for _ in 0..<min(concurrencyLimit, media.count) {
                    guard let item = iterator.next() else { break }
                    group.addTask {
                        do {
                            let asset = AVURLAsset(url: item.url)
                            let seconds = try await asset.load(.duration).seconds
                            return (item.id, seconds.isFinite && seconds > 0 ? seconds : nil)
                        } catch { return (item.id, nil) }
                    }
                }
                while let (id, seconds) = await group.next() {
                    if let seconds, let self { self.durationByID[id] = seconds }
                    if let item = iterator.next() {
                        group.addTask {
                            do {
                                let asset = AVURLAsset(url: item.url)
                                let seconds = try await asset.load(.duration).seconds
                                return (item.id, seconds.isFinite && seconds > 0 ? seconds : nil)
                            } catch { return (item.id, nil) }
                        }
                    }
                }
            }
        }
    }

    // A normal click only highlights the row. Preference ordering is an explicit action.
    func select(_ item: MediaItem) {
        guard !problematicPaths.contains(item.historyKey) else { return }
        selectedID = item.id
    }

    // Το απλό κλικ προσθέτει αμέσως στη Σειρά προτίμησης.
    // Δεν μετακινεί ούτε αναδιατάσσει την κεντρική λίστα.
    func addToPreferenceSelection(_ item: MediaItem) {
        guard !problematicPaths.contains(item.historyKey) else { return }
        selectedID = item.id
        guard !preferenceSelectionIDs.contains(item.id), !completedPreferenceIDs.contains(item.id) else { return }
        preferenceSelectionIDs.append(item.id)
        saveState()
    }

    // Η εναλλαγή παραμένει διαθέσιμη από το μενού ενεργειών.
    func togglePreferenceSelection(_ item: MediaItem) {
        guard !problematicPaths.contains(item.historyKey) else { return }
        selectedID = item.id
        if let index = preferenceSelectionIDs.firstIndex(of: item.id) {
            preferenceSelectionIDs.remove(at: index)
        } else {
            completedPreferenceIDs.removeAll { $0 == item.id }
            preferenceSelectionIDs.append(item.id)
        }
        saveState()
    }

    func removeFromPreferenceSelection(_ item: MediaItem) {
        preferenceSelectionIDs.removeAll { $0 == item.id }
        saveState()
    }

    func clearPreferenceSelection() {
        preferenceSelectionIDs.removeAll()
        completedPreferenceIDs.removeAll()
        saveState()
    }

    func play(_ item: MediaItem) {
        guard !problematicPaths.contains(item.historyKey), (itemByID[item.id] != nil || items.contains(where: { $0.id == item.id })) else { return }
        playbackGeneration &+= 1
        userStoppedPlayback = false
        cancelSmartTransition(resetStandby: true)
        itemStatusObservation = nil
        currentID = item.id
        selectedID = item.id
        silenceTransitionHandledID = nil
        playedThisSessionIDs.insert(item.id)
        playedItems.removeAll { $0.id == item.id }
        playedItems.insert(item, at: 0)
        // Στην τυχαία αναπαραγωγή σημειώνουμε μόνο το κομμάτι που παίχτηκε.
        // Δεν ανακατεύουμε ούτε αντιγράφουμε ολόκληρη τη λίστα.
        if shuffle {
            shufflePlayedIDs.insert(item.id)
            if shuffleNextID == item.id { shuffleNextID = nil }
            prepareNextShuffleItem()
        }
        if let preferredIndex = preferenceSelectionIDs.firstIndex(of: item.id) {
            preferenceSelectionIDs.remove(at: preferredIndex)
            if !completedPreferenceIDs.contains(item.id) { completedPreferenceIDs.append(item.id) }
        }
        priorityQueue.removeAll { $0 == item.id }
        let playerItem = AVPlayerItem(url: item.url)
        player.replaceCurrentItem(with: playerItem)
        itemStatusObservation = playerItem.observe(\.status, options: [.initial, .new]) { [weak self, weak playerItem] observedItem, _ in
            guard observedItem.status == .failed, let playerItem else { return }
            Task { @MainActor in self?.handlePlaybackFailure(playerItem) }
        }
        player.volume = Float(volume)
        // Αναζητούμε την αρχή του ήχου πριν ξεκινήσει η αναπαραγωγή,
        // όταν υπάρχει ήδη αποθηκευμένη ανάλυση. Αν δεν υπάρχει, η
        // ασύγχρονη ανάλυση θα κάνει seek μόλις ολοκληρωθεί, εφόσον
        // το τραγούδι βρίσκεται ακόμη μέσα στην αρχική σιωπή.
        if !item.isVideo { prepareSilenceAnalysis(for: item) }
        player.play()
        isPlaying = true
        status = "Αναπαραγωγή: \(item.title)"
        prepareNextCandidateSilently()
        saveState()
    }

    private func cancelSmartTransition(resetStandby: Bool) {
        smartTransitionTask?.cancel()
        smartTransitionTask = nil
        smartTransitionTargetID = nil
        smartTransitionInProgress = false
        if resetStandby {
            standbyPlayer.pause()
            standbyPlayer.replaceCurrentItem(with: nil)
            standbyPlayer.volume = 0
        }
        player.volume = Float(volume)
    }

    private func considerSmartTransition(at time: Double) {
        guard isPlaying, !smartTransitionInProgress,
              let current = currentItem, !current.isVideo,
              silenceTransitionHandledID != current.id,
              let next = nextID, let nextItem = itemByID[next], !nextItem.isVideo,
              duration > 0 else { return }
        let currentMarkers = silenceMarkersByPath[current.historyKey] ?? ID3LabelStore.readSilenceMarkers(from: current.url)
        guard let currentMarkers,
              currentMarkers.analysisVersion == SilenceAnalyzer.analysisVersion,
              currentMarkers.end >= 0.25 else { return }

        // Το end είναι η διάρκεια της συνεχόμενης σιωπής στο τέλος.
        // Η μετάβαση ξεκινά στην αρχή της σιωπής, όχι στα τελευταία 5 sec.
        let trailingSilence = min(currentMarkers.end, duration)
        let transitionStart = max(0, duration - trailingSilence)
        guard time >= transitionStart else { return }
        silenceTransitionHandledID = current.id

        if !crossfadeEnabled {
            recordSuccessfulCompletion()
            playNext()
            return
        }
        let nextMarkers = silenceMarkersByPath[nextItem.historyKey]
            ?? ID3LabelStore.readSilenceMarkers(from: nextItem.url)
        let leadingSilence = nextMarkers?.analysisVersion == SilenceAnalyzer.analysisVersion
            ? (nextMarkers?.start ?? 0) : 0
        // Η μίξη διαρκεί έως 5 sec, αλλά δεν περιμένει να τελειώσει όλη
        // η ουρά σιωπής του τρέχοντος τραγουδιού.
        let fadeDuration = min(smartCrossfadeDuration, max(0.75, trailingSilence))
        beginSmartCrossfade(to: nextItem, leadingSilence: leadingSilence, fadeDuration: fadeDuration)
    }

    private func beginSmartCrossfade(to nextItem: MediaItem, leadingSilence: Double, fadeDuration: Double) {
        guard !smartTransitionInProgress else { return }
        smartTransitionInProgress = true
        smartTransitionTargetID = nextItem.id
        let transitionGeneration = playbackGeneration
        // Η έναρξη της προγραμματισμένης μετάβασης θεωρείται ολοκληρωμένη ακρόαση.
        recordSuccessfulCompletion()
        let nextAVItem = AVPlayerItem(url: nextItem.url)
        standbyPlayer.pause()
        standbyPlayer.replaceCurrentItem(with: nextAVItem)
        standbyPlayer.volume = 0
        status = "Έξυπνη μετάβαση: \(nextItem.title)"

        smartTransitionTask = Task { [weak self] in
            guard let self else { return }
            // Περιμένουμε να είναι έτοιμο το δεύτερο AVPlayer πριν ξεκινήσει το overlap.
            for _ in 0..<100 {
                if Task.isCancelled { return }
                if nextAVItem.status == .readyToPlay { break }
                if nextAVItem.status == .failed {
                    await MainActor.run {
                        guard self.playbackGeneration == transitionGeneration,
                              !self.userStoppedPlayback, self.isPlaying else { return }
                        self.cancelSmartTransition(resetStandby: true)
                        self.markAsNonSelectableSilently(nextItem)
                        self.playNext()
                    }
                    return
                }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            guard !Task.isCancelled else { return }
            guard nextAVItem.status == .readyToPlay else {
                await MainActor.run {
                    guard self.playbackGeneration == transitionGeneration,
                          !self.userStoppedPlayback, self.isPlaying else { return }
                    self.cancelSmartTransition(resetStandby: true)
                    // Αν το standby δεν ετοιμαστεί εγκαίρως, συνεχίζουμε
                    // με κανονική φόρτωση αντί να μείνει ο player στη σιωπή.
                    self.play(nextItem)
                }
                return
            }
            let start = CMTime(seconds: max(0, leadingSilence), preferredTimescale: 600)
            await withCheckedContinuation { continuation in
                self.standbyPlayer.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero) { _ in continuation.resume() }
            }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard self.playbackGeneration == transitionGeneration,
                      !self.userStoppedPlayback, self.isPlaying else { return }
                self.standbyPlayer.play()
            }
            guard !Task.isCancelled else { return }
            let steps = max(6, Int(ceil(fadeDuration / 0.10)))
            let stepNanoseconds = UInt64((fadeDuration / Double(steps)) * 1_000_000_000)
            for step in 1...steps {
                if Task.isCancelled { return }
                let fraction = Double(step) / Double(steps)
                await MainActor.run {
                    guard self.playbackGeneration == transitionGeneration,
                          !self.userStoppedPlayback, self.isPlaying else { return }
                    self.player.volume = Float(self.volume * (1 - fraction))
                    self.standbyPlayer.volume = Float(self.volume * fraction)
                }
                guard !Task.isCancelled else { return }
                try? await Task.sleep(nanoseconds: stepNanoseconds)
            }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard self.playbackGeneration == transitionGeneration,
                      !self.userStoppedPlayback, self.isPlaying else { return }
                self.finishSmartCrossfade(to: nextItem)
            }
        }
    }

    private func finishSmartCrossfade(to item: MediaItem) {
        guard smartTransitionTargetID == item.id else { return }
        let oldPlayer = player
        oldPlayer.pause()
        oldPlayer.replaceCurrentItem(with: nil)
        player = standbyPlayer
        standbyPlayer = oldPlayer
        standbyPlayer.volume = 0
        player.volume = Float(volume)
        installTimeObserver(on: player)
        itemStatusObservation = player.currentItem?.observe(\.status, options: [.initial, .new]) { [weak self] observedItem, _ in
            guard observedItem.status == .failed else { return }
            Task { @MainActor in self?.handlePlaybackFailure(observedItem) }
        }
        currentID = item.id
        selectedID = item.id
        playedThisSessionIDs.insert(item.id)
        playedItems.removeAll { $0.id == item.id }
        playedItems.insert(item, at: 0)
        if shuffle {
            shufflePlayedIDs.insert(item.id)
            if shuffleNextID == item.id { shuffleNextID = nil }
            prepareNextShuffleItem()
        }
        if let preferredIndex = preferenceSelectionIDs.firstIndex(of: item.id) {
            preferenceSelectionIDs.remove(at: preferredIndex)
            if !completedPreferenceIDs.contains(item.id) { completedPreferenceIDs.append(item.id) }
        }
        priorityQueue.removeAll { $0 == item.id }
        smartTransitionInProgress = false
        smartTransitionTargetID = nil
        smartTransitionTask = nil
        currentTime = max(0, silenceMarkersByPath[item.historyKey]?.start ?? 0)
        duration = player.currentItem?.duration.seconds ?? 0
        status = "Αναπαραγωγή: \(item.title)"
        saveState()
        prepareNextCandidateSilently()
    }


    private var silenceMarkersDatabaseURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let directory = base.appendingPathComponent("MacPlayer", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("SilenceMarkers.json")
    }

    private func restoreSilenceMarkers() {
        guard let data = try? Data(contentsOf: silenceMarkersDatabaseURL),
              let saved = try? JSONDecoder().decode([String: ID3LabelStore.SilenceMarkers].self, from: data) else { return }
        silenceMarkersByPath = saved
        for key in saved.keys { silenceAnalysisStatusByPath[key] = "Έτοιμη αποθηκευμένη ανάλυση" }
    }

    private func persistSilenceMarkers() {
        guard let data = try? JSONEncoder().encode(silenceMarkersByPath) else { return }
        try? data.write(to: silenceMarkersDatabaseURL, options: .atomic)
    }

    private func skipLeadingSilenceIfNeeded(for item: MediaItem, markers: ID3LabelStore.SilenceMarkers) {
        guard !item.isVideo, currentID == item.id, isPlaying, !userStoppedPlayback,
              markers.analysisVersion == SilenceAnalyzer.analysisVersion else { return }
        let leadingSilence = max(0, markers.start)
        // Αγνοούμε μόνο ουσιαστική αρχική σιωπή, όχι αμελητέα κενά.
        guard leadingSilence >= 0.35,
              currentTime < leadingSilence - 0.10 else { return }
        let target = CMTime(seconds: leadingSilence, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            guard finished else { return }
            Task { @MainActor in
                guard let self, self.currentID == item.id else { return }
                self.currentTime = leadingSilence
            }
        }
    }

    /// Φορτώνει τη διάρκεια του επιλεγμένου επόμενου τραγουδιού χωρίς να
    /// αγγίζει τον ενεργό AVPlayer ή την αναπαραγωγή. Έτσι το μπλε κουμπί
    /// εμφανίζει χρόνο μόλις ολοκληρωθεί η ανάγνωση του metadata.
    private func loadDurationIfNeeded(for item: MediaItem) {
        guard durationByID[item.id] == nil, !durationLoadingIDs.contains(item.id) else { return }
        durationLoadingIDs.insert(item.id)
        let itemID = item.id
        let url = item.url
        Task { [weak self] in
            let seconds: Double?
            do {
                let asset = AVURLAsset(url: url)
                let value = try await asset.load(.duration).seconds
                seconds = value.isFinite && value > 0 ? value : nil
            } catch {
                seconds = nil
            }
            guard let self else { return }
            self.durationLoadingIDs.remove(itemID)
            guard self.itemByID[itemID] != nil, let seconds else { return }
            self.durationByID[itemID] = seconds
        }
    }

    /// Προελέγχει αποκλειστικά το επιλεγμένο επόμενο τραγούδι σε χαμηλή
    /// προτεραιότητα. Αποτυχία αποκωδικοποίησης σημαίνει μη επιλέξιμο αρχείο.
    /// Δεν αλλάζει ποτέ τον τρέχοντα player και δεν εμφανίζει μήνυμα κατάστασης.
    private func prepareNextCandidateSilently() {
        guard let candidateID = nextID,
              let candidate = itemByID[candidateID],
              !candidate.isVideo,
              !problematicPaths.contains(candidate.historyKey) else { return }
        loadDurationIfNeeded(for: candidate)
        let key = candidate.historyKey
        if let cached = silenceMarkersByPath[key], cached.analysisVersion == SilenceAnalyzer.analysisVersion { return }
        if let stored = ID3LabelStore.readSilenceMarkers(from: candidate.url),
           stored.analysisVersion == SilenceAnalyzer.analysisVersion {
            silenceMarkersByPath[key] = stored
            silenceAnalysisStatusByPath[key] = "Έτοιμη αποθηκευμένη ανάλυση"
            persistSilenceMarkers()
            return
        }
        guard silenceAnalysisTasks[key] == nil else { return }
        silenceAnalysisStatusByPath[key] = "Ανάλυση σε εξέλιξη..."
        let url = candidate.url
        silenceAnalysisTasks[key] = Task { [weak self] in
            let result = await Task.detached(priority: .utility) { () -> Result<ID3LabelStore.SilenceMarkers, Error> in
                do { return .success(try SilenceAnalyzer.analyze(url: url)) }
                catch { return .failure(error) }
            }.value
            guard let self else { return }
            self.silenceAnalysisTasks.removeValue(forKey: key)
            // Αν άλλαξε η επιλογή όσο γινόταν η ανάλυση, δεν επηρεάζουμε
            // τον νέο υποψήφιο. Το αρχείο παραμένει ελεγμένο μόνο αν είναι
            // ακόμη διαθέσιμο στη βιβλιοθήκη.
            guard self.itemByID[candidate.id] != nil else { return }
            switch result {
            case .success(let markers):
                if url.pathExtension.lowercased() == "mp3" {
                    try? ID3LabelStore.writeSilenceMarkers(markers, to: url)
                }
                self.silenceMarkersByPath[key] = markers
                self.silenceAnalysisStatusByPath[key] = "Έτοιμη αποθηκευμένη ανάλυση"
                self.persistSilenceMarkers()
            case .failure:
                // Αν αυτός ήταν ο υποψήφιος που περιμένει ο χρήστης στην
                // τυχαία λειτουργία, τον χαρακτηρίζουμε προβληματικό και
                // δοκιμάζουμε αυτόματα έναν άλλον τυχαίο. Δεν αλλάζουμε
                // ποτέ το τραγούδι που ήδη παίζει.
                let wasSelectedShuffleCandidate = self.shuffle && self.shuffleNextID == candidate.id
                self.markAsNonSelectableSilently(candidate)
                if wasSelectedShuffleCandidate {
                    self.prepareNextShuffleItem()
                    self.objectWillChange.send()
                    self.prepareNextCandidateSilently()
                }
            }
        }
    }

    private func markAsNonSelectableSilently(_ item: MediaItem) {
        let key = item.historyKey
        guard !problematicPaths.contains(key) else { return }
        problematicPaths.insert(key)
        preferenceSelectionIDs.removeAll { $0 == item.id }
        completedPreferenceIDs.removeAll { $0 == item.id }
        priorityQueue.removeAll { $0 == item.id }
        if shuffleNextID == item.id { shuffleNextID = nil }
        if shuffle { shufflePlayedIDs.insert(item.id) }
        silenceAnalysisStatusByPath.removeValue(forKey: key)
        saveState()
        // Δεν ξεκινάμε νέα ανάλυση από εδώ. Αν το επιλεγμένο επόμενο
        // αποτύχει, το nextID θα δείξει το επόμενο μη χαρακτηρισμένο
        // αρχείο, αλλά δεν θα αρχίσει αλυσιδωτός έλεγχος όλης της λίστας.
        // Η ανάλυση του νέου υποψηφίου θα γίνει μόνο όταν επιλεγεί ρητά
        // ή όταν αρχίσει η αναπαραγωγή του.
    }

    private func prepareSilenceAnalysis(for item: MediaItem) {
        let key = item.historyKey
        // Πρώτα χρησιμοποιούμε την τοπική βάση, ώστε να μη γίνεται επανάλυση
        // σε κάθε εκκίνηση. Έπειτα ελέγχουμε τα ενσωματωμένα ID3 του MP3.
        if let cached = silenceMarkersByPath[key], cached.analysisVersion == SilenceAnalyzer.analysisVersion {
            silenceAnalysisStatusByPath[key] = "Έτοιμη αποθηκευμένη ανάλυση"
            skipLeadingSilenceIfNeeded(for: item, markers: cached)
            return
        }
        if let stored = ID3LabelStore.readSilenceMarkers(from: item.url),
           stored.analysisVersion == SilenceAnalyzer.analysisVersion {
            silenceMarkersByPath[key] = stored
            silenceAnalysisStatusByPath[key] = "Έτοιμη αποθηκευμένη ανάλυση"
            persistSilenceMarkers()
            skipLeadingSilenceIfNeeded(for: item, markers: stored)
            return
        }
        guard silenceAnalysisTasks[key] == nil else { return }
        let url = item.url
        silenceAnalysisStatusByPath[key] = "Ανάλυση σε εξέλιξη..."
        silenceAnalysisTasks[key] = Task { [weak self] in
            let result = await Task.detached(priority: .background) { () -> Result<ID3LabelStore.SilenceMarkers, Error> in
                do { return .success(try SilenceAnalyzer.analyze(url: url)) }
                catch { return .failure(error) }
            }.value
            guard let self else { return }
            self.silenceAnalysisTasks.removeValue(forKey: key)
            switch result {
            case .failure:
                self.silenceAnalysisStatusByPath[key] = "Η ανάλυση δεν είναι διαθέσιμη"
            case .success(let markers):
                if url.pathExtension.lowercased() == "mp3" {
                    do { try ID3LabelStore.writeSilenceMarkers(markers, to: url) }
                    catch {
                        // Η τοπική βάση διατηρεί τα αποτελέσματα ακόμη κι αν
                        // δεν επιτρέπεται η εγγραφή στα ID3 του αρχείου.
                        self.status = "Η ανάλυση σιωπής αποθηκεύτηκε τοπικά."
                    }
                }
                self.silenceMarkersByPath[key] = markers
                self.silenceAnalysisStatusByPath[key] = "Η ανάλυση ολοκληρώθηκε"
                self.persistSilenceMarkers()
                self.skipLeadingSilenceIfNeeded(for: item, markers: markers)
            }
        }
    }

    private func recordSuccessfulCompletion() {
        guard let item = currentItem else { return }
        var updatedCounts = playCounts
        updatedCounts[item.historyKey] = updatedCounts[item.historyKey, default: 0] + 1
        playCounts = updatedCounts
        rebuildRankedItems()
        playbackHistory.insert(PlaybackRecord(path: item.historyKey, title: item.title, playedAt: Date()), at: 0)
        if playbackHistory.count > 5000 { playbackHistory = Array(playbackHistory.prefix(5000)) }
        saveState()
    }

    private func handlePlaybackFailure(_ failedPlayerItem: AVPlayerItem) {
        guard isPlaying, !userStoppedPlayback,
              failedPlayerItem === player.currentItem, let item = currentItem,
              !handledFailurePaths.contains(item.historyKey) else { return }
        handledFailurePaths.insert(item.historyKey)
        itemStatusObservation = nil
        problematicPaths.insert(item.historyKey)
        preferenceSelectionIDs.removeAll { $0 == item.id }
        completedPreferenceIDs.removeAll { $0 == item.id }
        priorityQueue.removeAll { $0 == item.id }
        if shuffleNextID == item.id { shuffleNextID = nil }
        if shuffle { shufflePlayedIDs.insert(item.id) }
        player.pause()
        player.replaceCurrentItem(with: nil)
        isPlaying = false
        status = "Προβληματικό αρχείο: \(item.title)"
        problematicItemForDecision = nil
        problematicPromptTask?.cancel()
        problematicPromptTask = nil
        saveState()
        playNext()
    }

    private func scheduleProblematicPromptTimeout(for item: MediaItem) {
        problematicPromptTask?.cancel()
        problematicPromptTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled, let self,
                  self.problematicItemForDecision?.historyKey == item.historyKey else { return }
            self.dismissProblematicPrompt()
        }
    }

    func dismissProblematicPrompt() {
        problematicPromptTask?.cancel()
        problematicPromptTask = nil
        problematicItemForDecision = nil
    }

    func deleteProblematicFile(_ item: MediaItem) {
        dismissProblematicPrompt()
        moveToTrash(item)
    }

    func togglePlayback() {
        if isPlaying { cancelSmartTransition(resetStandby: true); player.pause(); isPlaying = false }
        else if player.currentItem != nil {
            playbackGeneration &+= 1
            userStoppedPlayback = false
            player.play()
            isPlaying = true
        }
        else if items.isEmpty { chooseFolder() }
        else if shuffle { playNext() }
        else if let first = items.first { play(first) }
    }

    func stop() {
        playbackGeneration &+= 1
        userStoppedPlayback = true
        isPlaying = false
        problematicPromptTask?.cancel()
        problematicPromptTask = nil
        problematicItemForDecision = nil
        cancelSmartTransition(resetStandby: true)
        silenceTransitionHandledID = currentID
        standbyPlayer.pause()
        standbyPlayer.replaceCurrentItem(with: nil)
        player.pause()
        player.seek(to: .zero)
        currentTime = 0
        status = "Αναπαραγωγή σταματημένη"
    }

    // Επιλέγει ένα τυχαίο, μη παιγμένο τραγούδι χωρίς να ανακατεύει τη λίστα.
    // Η επιλογή αποθηκεύεται, ώστε η ένδειξη «ΕΠΟΜΕΝΟ» να παραμένει σταθερή.
    private func randomUnplayedID(excluding excludedIDs: Set<UUID> = []) -> UUID? {
        guard !items.isEmpty else { return nil }
        let current = currentID
        let eligible = items.filter {
            $0.id != current && !excludedIDs.contains($0.id) &&
            !shufflePlayedIDs.contains($0.id) && !problematicPaths.contains($0.historyKey)
        }
        return eligible.randomElement()?.id
    }

    private func prepareNextShuffleItem() {
        if let next = priorityQueue.first, let item = itemByID[next], !problematicPaths.contains(item.historyKey) {
            shuffleNextID = next
            return
        }
        if let next = randomUnplayedID() {
            shuffleNextID = next
            return
        }
        // Νέος κύκλος χωρίς επαναλήψεις, μόνο όταν εξαντληθούν τα διαθέσιμα τραγούδια.
        shufflePlayedIDs = Set(currentID.map { [$0] } ?? [])
        shuffleNextID = randomUnplayedID()
    }

    func chooseAlternativeNext() {
        // Στην κανονική σειρά το μπλε κουμπί έχει ακριβώς την ίδια
        // συμπεριφορά με το πορτοκαλί κουμπί «Επόμενο».
        guard shuffle else {
            playNext()
            return
        }

        // Στην τυχαία λειτουργία επιλέγουμε έναν νέο τυχαίο υποψήφιο,
        // τον αναλύουμε και απλώς τον εμφανίζουμε ως επόμενο αν περάσει.
        let excluded = Set(shuffleNextID.map { [$0] } ?? [])
        guard let candidateID = randomUnplayedID(excluding: excluded),
              let candidate = itemByID[candidateID] else {
            status = "Δεν υπάρχουν άλλα διαθέσιμα τραγούδια για έλεγχο"
            return
        }
        shuffleNextID = candidate.id
        objectWillChange.send()
        prepareNextCandidateSilently()
    }

    func folderLabel(for item: MediaItem?) -> String {
        guard let item else { return folderName }
        let parent = item.url.deletingLastPathComponent().lastPathComponent
        return parent == folderName ? folderName : parent
    }

    func folderTrackCount(for item: MediaItem?) -> Int {
        guard let item else { return 0 }
        let parentPath = item.url.deletingLastPathComponent().standardizedFileURL.path
        return folderCountsByPath[parentPath, default: 0]
    }

    func playNext() {
        guard !items.isEmpty else { return }
        // Πρώτα εκτελείται η ρητή επιλογή από το μπλε «Επόμενο τραγούδι»
        // ή η ουρά άμεσης αναπαραγωγής. Έπειτα ακολουθεί η σειρά προτίμησης.
        while !priorityQueue.isEmpty {
            let nextID = priorityQueue.removeFirst()
            guard let nextItem = itemByID[nextID], !problematicPaths.contains(nextItem.historyKey) else { continue }
            play(nextItem)
            return
        }
        // Η σειρά προτίμησης παραμένει ανέπαφη μέχρι να έρθει η σειρά της.
        while let preferredID = preferenceSelectionIDs.first {
            guard let preferredItem = itemByID[preferredID], !problematicPaths.contains(preferredItem.historyKey) else {
                preferenceSelectionIDs.removeFirst()
                continue
            }
            play(preferredItem)
            return
        }
        if shuffle {
            if shuffleNextID == nil { prepareNextShuffleItem() }
            guard let nextID = shuffleNextID, let nextItem = itemByID[nextID] else {
                isPlaying = false
                status = "Δεν υπάρχουν διαθέσιμα αρχεία"
                return
            }
            shuffleNextID = nil
            play(nextItem)
            return
        }
        // Resolve the current position defensively. After a media-type change
        // (video to audio or audio to video), the AVPlayer item URL is the
        // authoritative fallback if the in-memory UUID index is stale.
        let currentIndex: Int? = {
            if let currentID, let indexed = indexByID[currentID], items.indices.contains(indexed) {
                return indexed
            }
            if let assetURL = (player.currentItem?.asset as? AVURLAsset)?.url.standardizedFileURL {
                return items.firstIndex { $0.url.standardizedFileURL == assetURL }
            }
            if let current = currentItem {
                return items.firstIndex { $0.url.standardizedFileURL == current.url.standardizedFileURL }
            }
            return nil
        }()
        guard let currentIndex else {
            status = "Δεν εντοπίστηκε η θέση του τρέχοντος αρχείου στη λίστα"
            return
        }

        // Skip any files already marked problematic, but keep the same
        // sequence order for both the orange and blue Next controls.
        let nextIndex = items.indices.dropFirst(currentIndex + 1)
            .first { !problematicPaths.contains(items[$0].historyKey) }
        guard let nextIndex else {
            isPlaying = false
            status = "Ολοκληρώθηκε η λίστα"
            return
        }
        play(items[nextIndex])
    }

    func playPrevious() {
        guard let currentID, let index = indexByID[currentID], index > 0 else { return }
        play(items[index - 1])
    }

    func toggleShuffle() {
        shuffle.toggle()
        if shuffle {
            shufflePlayedIDs = Set(currentID.map { [$0] } ?? [])
            shuffleNextID = nil
            prepareNextShuffleItem()
            prepareNextCandidateSilently()
            status = "Τυχαία αναπαραγωγή χωρίς ανακάτεμα της λίστας"
        } else {
            shuffleQueue.removeAll()
            shufflePlayedIDs.removeAll()
            shuffleNextID = nil
            prepareNextCandidateSilently()
            status = "Κανονική σειρά playlist"
        }
        saveState()
    }

    func moveItem(_ item: MediaItem, to destination: Int) {
        guard !shuffle else { return }
        guard let source = items.firstIndex(of: item) else { return }
        let moved = items.remove(at: source)
        let target = max(0, min(destination, items.count))
        items.insert(moved, at: target)
        rebuildItemIndexes()
        saveState()
    }
    func moveSelectedUp() { moveSelected(by: -1) }
    func moveSelectedDown() { moveSelected(by: 1) }
    private func moveSelected(by offset: Int) {
        guard !shuffle else { return }
        guard let item = selectedItem, let index = items.firstIndex(of: item) else { return }
        let target = index + offset
        guard items.indices.contains(target) else { return }
        items.swapAt(index, target)
        rebuildItemIndexes()
        saveState()
    }
    func queueNext(_ item: MediaItem) {
        guard !problematicPaths.contains(item.historyKey) else { return }
        guard !shuffle else { status = "Η λίστα είναι κλειδωμένη στην Τυχαία αναπαραγωγή"; return }
        guard let currentID,
              item.id != currentID,
              items.contains(where: { $0.id == currentID }),
              items.contains(where: { $0.id == item.id }) else { return }

        // Αν το τραγούδι βρίσκεται ήδη στην ουρά προτεραιότητας, δεν το διπλασιάζουμε.
        guard !priorityQueue.contains(item.id) else {
            status = "\(item.title) βρίσκεται ήδη στην ουρά άμεσης αναπαραγωγής"
            return
        }

        items.removeAll { $0.id == item.id }
        rebuildItemIndexes()
        guard let newCurrentIndex = items.firstIndex(where: { $0.id == currentID }) else { return }
        let insertionIndex = min(newCurrentIndex + 1 + priorityQueue.count, items.count)
        items.insert(item, at: insertionIndex)
        rebuildItemIndexes()
        priorityQueue.append(item.id)
        selectedID = item.id
        saveState()
        status = "\(item.title) προστέθηκε στη σειρά άμεσης αναπαραγωγής"
    }

    func rename(_ item: MediaItem, to requestedName: String) {
        let baseName = requestedName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseName.isEmpty else {
            status = "Το όνομα δεν μπορεί να είναι κενό"
            return
        }
        guard !baseName.contains("/") && !baseName.contains(":") else {
            status = "Το όνομα δεν μπορεί να περιέχει / ή :"
            return
        }
        let oldURL = item.url
        let fileExtension = oldURL.pathExtension
        let cleanBaseName = (baseName as NSString).deletingPathExtension
        let newURL = oldURL.deletingLastPathComponent()
            .appendingPathComponent(cleanBaseName)
            .appendingPathExtension(fileExtension)
        guard newURL.standardizedFileURL != oldURL.standardizedFileURL else { return }
        guard !FileManager.default.fileExists(atPath: newURL.path) else {
            status = "Υπάρχει ήδη αρχείο με αυτό το όνομα"
            return
        }

        do {
            // Η μετονομασία γίνεται στο ίδιο σημείο του δίσκου, χωρίς μετακίνηση
            // του αρχείου σε άλλο φάκελο ή αλλαγή της επέκτασής του.
            try FileManager.default.moveItem(at: oldURL, to: newURL)
            let oldPath = oldURL.standardizedFileURL.path
            let newPath = newURL.standardizedFileURL.path

            // Μεταφέρουμε την αντιστοίχιση διαδρομής, αλλά το UUID και οι
            // ετικέτες του τραγουδιού παραμένουν αμετάβλητα.
            trackIDsByPath.removeValue(forKey: oldPath)
            trackIDsByPath[newPath] = item.id
            if let legacyLabels = labelsByPath.removeValue(forKey: oldPath) {
                labelsByTrackID[item.id] = labelsByTrackID[item.id] ?? legacyLabels
                labelsByPath[newPath] = labelsByTrackID[item.id] ?? legacyLabels
            }
            if let embedded = embeddedLabelsByPath.removeValue(forKey: oldPath) {
                embeddedLabelsByPath[newPath] = embedded
            }
            if embeddedLabelsLoadedPaths.remove(oldPath) != nil {
                embeddedLabelsLoadedPaths.insert(newPath)
            }

            items = items.map { current in
                guard current.id == item.id else { return current }
                var updated = current
                updated.url = newURL
                return updated
            }
            rebuildItemIndexes()
            rebuildRankedItems()
            rebuildItemIndexes()
            playedItems = playedItems.map { current in
                guard current.id == item.id else { return current }
                var updated = current
                updated.url = newURL
                return updated
            }

            // Διατηρείται το Rank, αλλάζοντας το κλειδί από την παλιά στη νέα διαδρομή.
            if let count = playCounts.removeValue(forKey: oldPath) {
                playCounts[newPath] = count
            }
            playbackHistory = playbackHistory.map { record in
                guard record.path == oldPath else { return record }
                var updated = record
                updated.path = newPath
                updated.title = cleanBaseName
                return updated
            }
            persistTrackLabels()
            saveState()
            status = "Το αρχείο μετονομάστηκε σε «\(cleanBaseName).\(fileExtension)», οι ετικέτες διατηρήθηκαν."
        } catch {
            status = "Δεν ήταν δυνατή η μετονομασία: \(error.localizedDescription)"
        }
    }

    func removeSelected() { if let item = selectedItem { remove(item) } }
    func remove(_ item: MediaItem) {
        if currentID == item.id { stop(); player.replaceCurrentItem(with: nil); currentID = nil }
        items.removeAll { $0.id == item.id }
        preferenceSelectionIDs.removeAll { $0 == item.id }
        completedPreferenceIDs.removeAll { $0 == item.id }
        rebuildItemIndexes()
        priorityQueue.removeAll { $0 == item.id }
        if selectedID == item.id { selectedID = items.first?.id }
        status = "Αφαιρέθηκε από τη λίστα, το αρχικό αρχείο δεν διαγράφηκε"
        saveState()
    }
    func moveToTrash(_ item: MediaItem) {
        do {
            var resultingURL: NSURL?
            try FileManager.default.trashItem(at: item.url, resultingItemURL: &resultingURL)
            if currentID == item.id { stop(); player.replaceCurrentItem(with: nil); currentID = nil }
            items.removeAll { $0.id == item.id }
            problematicPaths.remove(item.historyKey)
            rebuildItemIndexes()
            playedItems.removeAll { $0.id == item.id }
                if selectedID == item.id { selectedID = items.first?.id }
            status = "Το αρχείο μεταφέρθηκε στον Κάδο"
            saveState()
        } catch { status = "Δεν ήταν δυνατή η μεταφορά στον Κάδο: \(error.localizedDescription)" }
    }

    // Διαγράφει μόνο τις πρόσφατες αναπαραγωγές. Το Rank και οι μετρητές του
    // παραμένουν ανέπαφα, ώστε να λειτουργούν ως συνολική ψηφοφορία τραγουδιών.
    func clearPlaybackHistory() {
        playbackHistory.removeAll()
        saveState()
        status = "Το πρόσφατο ιστορικό διαγράφηκε, το Rank διατηρήθηκε"
    }

    func exportPlaybackHistoryCSV() {
        guard !playbackHistory.isEmpty else {
            status = "Δεν υπάρχει ιστορικό για αποθήκευση"
            return
        }
        let panel = NSSavePanel()
        panel.title = "Αποθήκευση ιστορικού αναπαραγωγών"
        panel.nameFieldStringValue = "MacPlayer-Istoriko.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        func csvField(_ value: String) -> String {
            "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let formatter = ISO8601DateFormatter()
        var rows = ["Τραγούδι;Ημερομηνία και ώρα;Διαδρομή αρχείου"]
        rows += playbackHistory.map { record in
            [csvField(record.title), csvField(formatter.string(from: record.playedAt)), csvField(record.path)].joined(separator: ";")
        }
        // UTF-8 BOM για σωστή εμφάνιση ελληνικών στο Excel.
        let csv = "\u{FEFF}" + rows.joined(separator: "\r\n")
        do {
            try csv.write(to: url, atomically: true, encoding: .utf8)
            status = "Το ιστορικό αποθηκεύτηκε σε CSV"
        } catch {
            status = "Σφάλμα αποθήκευσης CSV: \(error.localizedDescription)"
        }
    }

    func savePlaylist() {
        let panel = NSSavePanel()
        panel.title = "Αποθήκευση playlist"
        panel.nameFieldStringValue = "MacPlayer-Playlist.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try JSONEncoder.pretty.encode(items)
            try data.write(to: url, options: .atomic)
            status = "Η playlist αποθηκεύτηκε"
        } catch { status = "Σφάλμα αποθήκευσης playlist: \(error.localizedDescription)" }
    }

    func loadPlaylist() {
        let panel = NSOpenPanel()
        panel.title = "Φόρτωση playlist"
        panel.allowedContentTypes = [.json]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let loaded = try JSONDecoder().decode([MediaItem].self, from: Data(contentsOf: url))
            stop()
            player.replaceCurrentItem(with: nil)
            items = loaded.filter { FileManager.default.fileExists(atPath: $0.url.path) }
            rebuildItemIndexes()
            currentID = nil
            selectedID = items.first?.id
            shuffleQueue.removeAll()
            shufflePlayedIDs.removeAll()
            shuffleNextID = nil
            if shuffle { prepareNextShuffleItem() }
                saveState()
            status = "Φορτώθηκαν \(items.count) αρχεία από την playlist"
        } catch { status = "Σφάλμα φόρτωσης playlist: \(error.localizedDescription)" }
    }

    func seek(to value: Double) {
        guard duration > 0 else { return }
        if smartTransitionInProgress { cancelSmartTransition(resetStandby: true) }
        player.seek(to: CMTime(seconds: min(max(value, 0), duration), preferredTimescale: 600))
    }
    func setVolume(_ value: Double) { volume = value; if smartTransitionInProgress { /* the crossfade loop owns both gains */ } else { player.volume = Float(value) } }

    private var stateURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MacPlayer", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("Playlist.json")
    }
    private struct SavedState: Codable {
        var items: [MediaItem]
        var currentID: UUID?
        var shuffle: Bool
        var folderBookmark: Data?
        var includeSubfolders: Bool?
        var playedItems: [MediaItem]?
        var playCounts: [String: Int]?
        var playbackHistory: [PlaybackRecord]?
        var problematicPaths: [String]?
        var shuffleQueue: [UUID]?
        var shufflePlayedIDs: [UUID]?
        var shuffleNextID: UUID?
        var priorityQueue: [UUID]?
        var preferenceSelectionIDs: [UUID]?
        var completedPreferenceIDs: [UUID]?
        // Διαβάζει και παλαιότερες αποθηκευμένες λίστες της έκδοσης 2.0.1/2.0.2.
        var priorityNextID: UUID?
    }
    func saveState() {
        guard !isRestoring else { return }
        let state = SavedState(items: items, currentID: currentID, shuffle: shuffle,
                               folderBookmark: folderBookmark, includeSubfolders: includeSubfolders,
                               playedItems: playedItems, playCounts: playCounts, playbackHistory: playbackHistory, problematicPaths: Array(problematicPaths),
                               shuffleQueue: [], shufflePlayedIDs: Array(shufflePlayedIDs),
                               shuffleNextID: shuffleNextID, priorityQueue: priorityQueue,
                               preferenceSelectionIDs: preferenceSelectionIDs,
                               completedPreferenceIDs: completedPreferenceIDs,
                               priorityNextID: priorityQueue.first)
        let destination = stateURL
        stateWriteQueue.async {
            if let data = try? JSONEncoder().encode(state) {
                try? data.write(to: destination, options: .atomic)
            }
        }
    }
    private func restoreState() {
        let destination = stateURL

        // Νέα εγκατάσταση: δημιουργούμε το προσωπικό Playlist.json από το
        // καθαρό πρότυπο που περιλαμβάνεται στα Resources της εφαρμογής.
        // Αν υπάρχει ήδη αρχείο, δεν το αντικαθιστούμε ποτέ εδώ.
        if !FileManager.default.fileExists(atPath: destination.path) {
            let templateURL = Bundle.main.url(forResource: "Playlist-CLEAN", withExtension: "json")
            let templateData = templateURL.flatMap { try? Data(contentsOf: $0) }
            if let templateData,
               (try? JSONDecoder().decode(SavedState.self, from: templateData)) != nil {
                try? templateData.write(to: destination, options: .atomic)
            } else {
                // Ασφαλές fallback αν το resource λείπει ή δεν διαβάζεται.
                let cleanState = SavedState(items: [], currentID: nil, shuffle: false,
                                            folderBookmark: nil, includeSubfolders: true,
                                            playedItems: [], playCounts: [:],
                                            playbackHistory: [], problematicPaths: [], shuffleQueue: [],
                                            shufflePlayedIDs: [], shuffleNextID: nil, priorityQueue: [],
                                            preferenceSelectionIDs: [], completedPreferenceIDs: [],
                                            priorityNextID: nil)
                if let cleanData = try? JSONEncoder().encode(cleanState) {
                    try? cleanData.write(to: destination, options: .atomic)
                }
            }
        }

        guard let data = try? Data(contentsOf: destination),
              let state = try? JSONDecoder().decode(SavedState.self, from: data) else { return }
        isRestoring = true
        // Mini Mode starts empty. Restore only durable statistics and history,
        // never the previous folder's active queue or its scan state.
        items = []
        rebuildItemIndexes()
        rebuildRankedItems()
        playedItems = state.playedItems ?? []
        playCounts = state.playCounts ?? [:]
        playbackHistory = state.playbackHistory ?? []
        problematicPaths = Set(state.problematicPaths ?? [])
        shuffleQueue = [] // Discard the old fully shuffled queue from previous versions.
        shufflePlayedIDs = Set(state.shufflePlayedIDs ?? [])
        shuffleNextID = state.shuffleNextID
        priorityQueue = state.priorityQueue ?? state.priorityNextID.map { [$0] } ?? []
        // Οι προσωρινές επιλογές της τρέχουσας συνεδρίας δεν επαναφέρονται
        // όταν ανοίγει ξανά η εφαρμογή. Οι ονομασμένες σειρές προτίμησης
        // παραμένουν αποθηκευμένες χωριστά στο PreferenceSequences.json.
        preferenceSelectionIDs = []
        completedPreferenceIDs = []
        currentID = nil
        selectedID = items.first?.id
        shuffle = state.shuffle
        // Keep the last folder's security-scoped bookmark. The folder is
        // resolved and scanned after initialization by restoreLastFolderIfAvailable().
        folderBookmark = state.folderBookmark
        includeSubfolders = state.includeSubfolders ?? true
        folderURL = nil
        folderName = "Δεν έχει επιλεγεί φάκελος"
        isFolderAccessing = false
        shufflePlayedIDs = []
        shuffleNextID = nil
        status = "Επαναφορά τελευταίου φακέλου…"
        isRestoring = false
        // Do not overwrite the saved bookmark with an empty startup state.

    }
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "00:00" }
        let value = max(0, Int(seconds))
        let hours = value / 3600
        let minutes = (value % 3600) / 60
        let secs = value % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, secs) : String(format: "%02d:%02d", minutes, secs)
    }
}

private extension JSONEncoder {
    static var pretty: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}
