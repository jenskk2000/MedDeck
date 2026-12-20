import MedDeckCore
import SwiftUI
import UniformTypeIdentifiers

struct TreeNode: Identifiable, Hashable {
    let id: String          // full path, e.g. "Step1::Cardio"
    let name: String
    var deckID: Int64?
    var children: [TreeNode]?

    static func build(_ paths: [(String, Int64?)]) -> [TreeNode] {
        final class Box { var name: String; var path: String; var deckID: Int64?; var kids: [String: Box] = [:]; var order: [String] = []
            init(_ n: String, _ p: String) { name = n; path = p } }
        let root = Box("", "")
        for (path, id) in paths {
            var node = root
            var acc: [String] = []
            for part in path.components(separatedBy: "::") {
                acc.append(part)
                if node.kids[part] == nil { node.kids[part] = Box(part, acc.joined(separator: "::")); node.order.append(part) }
                node = node.kids[part]!
            }
            node.deckID = id
        }
        func convert(_ b: Box) -> TreeNode {
            let kids = b.order.map { convert(b.kids[$0]!) }
            return TreeNode(id: b.path, name: b.name, deckID: b.deckID, children: kids.isEmpty ? nil : kids)
        }
        return root.order.map { convert(root.kids[$0]!) }
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @State private var pendingImport: URL?


    var body: some View {
        NavigationSplitView {
            List(selection: $model.selection) {
                Section {
                    Label("Today", systemImage: "sun.max").tag(SidebarItem.today)
                    Label("Lectures", systemImage: "doc.richtext").tag(SidebarItem.lectures)
                    Label("Exams", systemImage: "calendar.badge.clock").tag(SidebarItem.exams)
                    Label("Browse", systemImage: "magnifyingglass").tag(SidebarItem.browse)
                    Label("Links map", systemImage: "point.3.connected.trianglepath.dotted").tag(SidebarItem.linksMap)
                    LeechSidebarLabel().tag(SidebarItem.leeches)
                    Label("Stats", systemImage: "chart.bar.xaxis").tag(SidebarItem.stats)
                }
                Section("Decks") {
                    OutlineGroup(model.deckTree, children: \.children) { node in
                        Label(node.name, systemImage: "rectangle.stack").tag(SidebarItem.deck(node.deckID ?? -1))
                    }
                }
                Section("Tags") {
                    OutlineGroup(model.tagTree, children: \.children) { node in
                        Label(node.name, systemImage: "tag").lineLimit(1).tag(SidebarItem.tag(node.id))
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 220, ideal: 260)
            .toolbar {
                ToolbarItem {
                    Menu {
                        Button("Add Card…") { model.composer = ComposerRequest() }
                        Button("New Image Occlusion…") { model.pickImageForOcclusion() }
                        Divider()
                        Button("Import Anki Deck…") { model.showImporter = true }
                        Button("Missed Questions…") { model.showMissedQuestions = true }
                    } label: { Image(systemName: "plus") }
                }
            }
        } detail: {
            Group {
                if let scope = model.studyScope {
                    StudyView(scope: scope, minimumDay: model.minimumDay)
                } else {
                    switch model.selection ?? .today {
                    case .today: TodayView()
                    case .browse: BrowseView()
                    case .lectures: LecturesView()
                    case .leeches: LeechInboxView()
                    case .stats: StatsView()
                    case .exams: ExamsView()
                    case .linksMap: LinksMapView()
                    case .deck(let id): ScopeDetailView(scope: .decks((try? model.library.deckFamily(id)) ?? [id]),
                                                       title: model.decks.first { $0.id == id }?.name ?? "Deck")
                    case .tag(let tag): ScopeDetailView(scope: .tag(tag), title: tag)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
        }
        .tint(Theme.accent)
        .groupBoxStyle(MDGroupBoxStyle())
        .onChange(of: model.selection) { _, _ in model.studyScope = nil }
        .fileImporter(isPresented: $model.showImporter,
                      allowedContentTypes: [UTType(filenameExtension: "apkg") ?? .data, UTType(filenameExtension: "colpkg") ?? .data]) { result in
            if case .success(let url) = result { pendingImport = url }
        }
        .confirmationDialog("What kind of deck is this?", isPresented: Binding(get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } })) {
            Button("Premade deck (AnKing etc.): import suspended") { if let u = pendingImport { model.importDeck(url: u, premade: true) } }
            Button("My own cards: ready to study") { if let u = pendingImport { model.importDeck(url: u, premade: false) } }
            Button("New version of a deck I already have (keeps my progress)") { if let u = pendingImport { model.deckUpdate = DeckUpdateRequest(url: u) } }
        } message: {
            Text("Premade decks arrive suspended so you only study what you've been taught. Unlock cards by tag or from a lecture.")
        }
        .sheet(item: $model.deckUpdate) { req in DeckUpdateSheet(request: req).environmentObject(model) }
        .sheet(isPresented: $model.showMissedQuestions) { MissedQuestionsSheet().environmentObject(model) }
        .sheet(item: $model.composer) { req in CardComposer(request: req).environmentObject(model) }
        .sheet(item: $model.occlusion) { req in OcclusionEditor(request: req).environmentObject(model) }
        .overlay(alignment: .bottom) {
            VStack(spacing: Space.s) {
                if let status = model.importStatus {
                    HStack(spacing: Space.s) { ProgressView().controlSize(.small); Text(status) }
                        .padding(.horizontal, Space.l).padding(.vertical, Space.s)
                        .background(.regularMaterial, in: Capsule())
                }
                if let toast = model.toast {
                    Text(toast).padding(.horizontal, Space.l).padding(.vertical, Space.s)
                        .background(.regularMaterial, in: Capsule())
                        .task { try? await Task.sleep(for: .seconds(5)); model.toast = nil }
                }
            }
            .padding(.bottom, Space.l)
        }
        .alert("Something went wrong", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
    }
}

struct LeechSidebarLabel: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let n = (try? model.library.leeches().count) ?? 0
        Label("Leech inbox", systemImage: "tray")
            .badge(n)
            .id(model.revision)
    }
}
