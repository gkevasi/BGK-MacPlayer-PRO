import Foundation

enum ManualDocument {
    static func load(language: String) -> String {
        let name = language == "en" ? "README-EN" : "README-GR"
        if let url = Bundle.main.url(forResource: name, withExtension: "txt"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            return text
        }
        return language == "en" ? "The complete English manual is included in the project folder." : "Το πλήρες ελληνικό εγχειρίδιο περιλαμβάνεται στον φάκελο του project."
    }
}
