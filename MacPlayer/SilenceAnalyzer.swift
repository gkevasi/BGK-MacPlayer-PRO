import Foundation
import AVFoundation

/// Ανιχνεύει σιωπή στην αρχή και στο τέλος ενός αρχείου ήχου.
/// Η ανάλυση γίνεται σε PCM, με μικρά παράθυρα RMS.
enum SilenceAnalyzer {
    static let analysisVersion = 4
    private static let startThresholdDBFS: Float = -48
    // Για το τέλος χρησιμοποιούμε λίγο υψηλότερο όριο, ώστε να αναγνωρίζονται
    // και φυσικά fade-out, όχι μόνο απόλυτα ψηφιακά κενά.
    private static let endThresholdDBFS: Float = -55
    private static let windowDuration: Double = 0.05
    private static let requiredStartSilence: Double = 0.25
    private static let requiredEndSilence: Double = 1.0
    private static let maximumTrim: Double = 86_400.0

    static func analyze(url: URL) throws -> ID3LabelStore.SilenceMarkers {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let sampleRate = format.sampleRate
        guard sampleRate > 0, format.channelCount > 0 else {
            return .init(start: 0, end: 0, analysisVersion: analysisVersion)
        }

        let framesPerWindow = AVAudioFrameCount(max(1, Int((sampleRate * windowDuration).rounded())))
        let capacity = max(framesPerWindow, 8192)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(capacity)) else {
            throw NSError(domain: "MacPlayer.SilenceAnalyzer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Δεν δημιουργήθηκε buffer ανάλυσης ήχου."])
        }
        guard let channels = buffer.floatChannelData else {
            throw NSError(domain: "MacPlayer.SilenceAnalyzer", code: 2, userInfo: [NSLocalizedDescriptionKey: "Η μορφή ήχου δεν παρέχει δείγματα Float PCM."])
        }

        var windowLevels: [Float] = []
        let channelCount = Int(format.channelCount)
        while true {
            do {
                try file.read(into: buffer, frameCount: AVAudioFrameCount(capacity))
            } catch {
                // Σε ορισμένα αρχεία/decoders το AVAudioFile δηλώνει το φυσιολογικό
                // τέλος του αρχείου ως OSStatus -39 (eofErr), αντί για buffer μηδενικού μήκους.
                // Αυτό είναι κανονικό EOF, όχι αποτυχία ανάλυσης.
                let nsError = error as NSError
                if nsError.code == -39 || nsError.code == Int(kAudioFileEndOfFileError) {
                    break
                }
                throw error
            }
            let frames = Int(buffer.frameLength)
            if frames == 0 { break }
            var offset = 0
            while offset < frames {
                let count = min(Int(framesPerWindow), frames - offset)
                var sumSquares: Double = 0
                var samples = 0
                for channel in 0..<channelCount {
                    let pointer = channels[channel]
                    for index in offset..<(offset + count) {
                        let sample = Double(pointer[index])
                        sumSquares += sample * sample
                        samples += 1
                    }
                }
                let rms = samples > 0 ? sqrt(sumSquares / Double(samples)) : 0
                let db = rms > 0 ? Float(20 * log10(rms)) : -120
                windowLevels.append(db)
                offset += count
            }
        }

        let startQuietWindows = Int(ceil(requiredStartSilence / windowDuration))
        let endQuietWindows = Int(ceil(requiredEndSilence / windowDuration))
        let maxWindows = Int(maximumTrim / windowDuration)
        var startWindows = 0
        for level in windowLevels.prefix(maxWindows) {
            if level <= startThresholdDBFS { startWindows += 1 } else { break }
        }
        let start = startWindows >= startQuietWindows ? Double(startWindows) * windowDuration : 0

        var endWindows = 0
        // Σαρώνουμε από το τέλος προς τα πίσω. Μικρές αιχμές/αντηχήσεις
        // δεν ακυρώνουν αμέσως την ανίχνευση, αλλά παρατείνουν το όριο της ουράς.
        var quietRun = 0
        for level in windowLevels.suffix(maxWindows).reversed() {
            if level <= endThresholdDBFS {
                quietRun += 1
                endWindows = quietRun
            } else {
                // Επιτρέπουμε ένα σύντομο παράθυρο πάνω από το όριο για φυσική αντήχηση.
                if quietRun >= endQuietWindows { break }
                quietRun = 0
                endWindows = 0
            }
        }
        let end = endWindows >= endQuietWindows ? Double(endWindows) * windowDuration : 0
        return .init(start: start, end: end, analysisVersion: analysisVersion)
    }
}
