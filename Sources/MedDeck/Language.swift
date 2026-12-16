import SwiftUI

/// App language: follows macOS by default; can be forced to Danish or English (used at next launch).
struct LanguageSection: View {
    @State private var choice: String = {
        (UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?["AppleLanguages"] as? [String])?.first ?? ""
    }()

    var body: some View {
        Section("Language") {
            Picker("Language", selection: $choice) {
                Text("Same as macOS").tag("")
                Text(verbatim: "Dansk").tag("da")
                Text(verbatim: "English").tag("en")
            }
            .onChange(of: choice) { _, v in
                if v.isEmpty { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
                else { UserDefaults.standard.set([v], forKey: "AppleLanguages") }
            }
            Text("Takes effect the next time you open MedDeck.").font(.caption).foregroundStyle(.secondary)
        }
    }
}
