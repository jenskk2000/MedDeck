import AppKit
import MedDeckCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        // `-MDAppearance light|dark` forces a theme (screenshots, design review); default follows the system.
        switch UserDefaults.standard.string(forKey: "MDAppearance") {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct MedDeckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("MedDeck") {
            RootView()
                .environmentObject(model)
                .environment(\.locale, Locale(identifier: "da_DK"))
                .frame(minWidth: 1000, minHeight: 660)
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("Add Card…") { model.composer = ComposerRequest() }
                    .keyboardShortcut("n", modifiers: [.command])
                Button("Import Anki Deck…") { model.showImporter = true }
                    .keyboardShortcut("i", modifiers: [.command])
                Button("Open Lecture PDF…") { model.selection = .lectures; model.showLectureImporter = true }
                    .keyboardShortcut("o", modifiers: [.command])
                Button("New Image Occlusion…") { model.pickImageForOcclusion() }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                Divider()
                Button("Missed Questions…") { model.showMissedQuestions = true }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
                Divider()
                Button("Links Map") { model.studyScope = nil; model.selection = .linksMap }
                    .keyboardShortcut("g", modifiers: [.command])
                Button("Export as Markdown…") { model.exportMarkdown() }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
            }
        }

        Settings {
            SettingsView().environmentObject(model).environment(\.locale, Locale(identifier: "da_DK"))
        }
    }
}

enum SidebarItem: Hashable {
    case today, browse, lectures, leeches, stats, exams, linksMap
    case deck(Int64)
    case tag(String)
}

struct ComposerRequest: Identifiable {
    let id = UUID()
    var front = ""
    var back = ""
    var cloze = false
    var source = ""
    var tags: [String] = []
}

struct OcclusionRequest: Identifiable {
    let id = UUID()
    let imageFilename: String
    var source = ""
    var tags: [String] = []
}

struct LectureTarget: Equatable {
    let id: Int64
    let page: Int
}

@MainActor
final class AppModel: ObservableObject {
    let library: Library
    @Published var decks: [DeckInfo] = []
    @Published var tags: [String] = []
    @Published var deckTree: [TreeNode] = []
    @Published var tagTree: [TreeNode] = []
    @Published var selection: SidebarItem? = .today
    @Published var studyScope: StudyScope?
    @Published var minimumDay = false
    @Published var importStatus: String?
    @Published var errorMessage: String?
    @Published var toast: String?
    @Published var showImporter = false
    @Published var showLectureImporter = false
    @Published var composer: ComposerRequest?
    @Published var occlusion: OcclusionRequest?
    @Published var openLecture: LectureTarget?
    @Published var deckUpdate: DeckUpdateRequest?
    @Published var showMissedQuestions = false
    /// A note to centre the links map on when it opens.
    @Published var graphFocus: Int64?
    @Published var revision = 0
    @Published var settings: SchedulingSettings

    init() {
        do {
            if let custom = ProcessInfo.processInfo.environment["MEDDECK_LIBRARY"] {
                library = try Library(directory: URL(fileURLWithPath: custom))
            } else {
                library = try Library()
            }
        } catch {
            fatalError("Could not open the MedDeck library: \(error)")
        }
        settings = library.schedulingSettings
        reload()
    }

    func reload() {
        decks = (try? library.decks()) ?? []
        tags = (try? library.allTags()) ?? []
        deckTree = TreeNode.build(decks.map { ($0.name, $0.id) })
        tagTree = TreeNode.build(tags.map { ($0, nil) })
        revision += 1
    }

    func saveSettings() {
        library.schedulingSettings = settings
        revision += 1
    }

    func startStudy(_ scope: StudyScope, minimumDay: Bool = false) {
        self.minimumDay = minimumDay
        studyScope = scope
    }

    func importDeck(url: URL, premade: Bool) {
        importStatus = String(localized: "Starting import…")
        let lib = library
        Task.detached {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let r = try ApkgImporter(library: lib).importPackage(at: url, premade: premade) { msg in
                    Task { @MainActor in self.importStatus = msg }
                }
                await MainActor.run {
                    self.importStatus = nil
                    self.reload()
                    self.toast = premade
                        ? String(localized: "Imported \(r.notes) notes and \(r.cards) cards. They start suspended: unlock them by tag or lecture.")
                        : String(localized: "Imported \(r.notes) notes and \(r.cards) cards.")
                }
            } catch {
                await MainActor.run {
                    self.importStatus = nil
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func pickImageForOcclusion(source: String = "") {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let name = try addMedia(from: url)
            occlusion = OcclusionRequest(imageFilename: name, source: source)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Copies a file into the media folder under a unique name and returns that name.
    func addMedia(from url: URL) throws -> String {
        let fm = FileManager.default
        var name = url.lastPathComponent
        var dest = library.mediaDirectory.appendingPathComponent(name)
        var i = 1
        while fm.fileExists(atPath: dest.path) {
            name = "\(url.deletingPathExtension().lastPathComponent)-\(i).\(url.pathExtension)"
            dest = library.mediaDirectory.appendingPathComponent(name)
            i += 1
        }
        try fm.copyItem(at: url, to: dest)
        return name
    }

    func addMedia(data: Data, preferredName: String) throws -> String {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(preferredName)
        try data.write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        return try addMedia(from: tmp)
    }
}
