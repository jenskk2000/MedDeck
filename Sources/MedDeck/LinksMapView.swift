import AppKit
import MedDeckCore
import SwiftUI

// The links map: every card and how it relates to the others through shared tags, the lecture
// it came from and explicit links, coloured by how well you know it. Inspired by Obsidian's graph view.

enum GraphColouring: String, CaseIterable { case mastery = "Mastery", kind = "Kind" }

@MainActor
final class LinksMapModel: ObservableObject {
    @Published var graph = KnowledgeGraph()
    @Published var positions: [CGPoint] = []
    @Published var loading = false
    private var layout: ForceLayout?
    private var simulation: Task<Void, Never>?
    private var generation = 0

    func load(_ library: Library, options: GraphOptions) {
        generation += 1
        let gen = generation
        loading = true
        simulation?.cancel()
        Task {
            let result = await Task.detached { () -> (KnowledgeGraph, ForceLayout) in
                let g = (try? library.knowledgeGraph(options)) ?? KnowledgeGraph()
                var l = ForceLayout(graph: g)
                l.run(steps: min(120, 40 + 40_000 / max(1, g.nodes.count)))
                return (g, l)
            }.value
            guard gen == self.generation else { return }
            self.graph = result.0
            self.layout = result.1
            self.publish()
            self.loading = false
            self.simulate()
        }
    }

    /// Lets the layout keep settling in the background, a few ticks per frame.
    func simulate() {
        simulation?.cancel()
        simulation = Task {
            while !Task.isCancelled, var l = layout, !l.isSettled {
                l = await Task.detached { l.run(steps: 3); return l }.value
                guard !Task.isCancelled else { return }
                layout = l
                publish()
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    func drag(_ index: Int, to p: CGPoint) {
        guard layout != nil else { return }
        layout!.pin(index, at: SIMD2(Double(p.x), Double(p.y)))
        publish()
        if simulation == nil || simulation!.isCancelled { simulate() } else { simulate() }
    }

    func stop() { simulation?.cancel() }

    private func publish() {
        positions = layout?.positions.map { CGPoint(x: $0.x, y: $0.y) } ?? []
    }

    func index(ofNote noteID: Int64) -> Int? { graph.nodes.firstIndex { $0.noteID == noteID } }
}

struct LinksMapView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var map = LinksMapModel()
    @State private var options = GraphOptions()
    @State private var scopeTitle = String(localized: "All cards")
    @State private var colouring = GraphColouring.mastery
    @State private var selected: Int?
    @State private var hovered: Int?
    @State private var query = ""
    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var dragStart: (node: Int?, offset: CGSize)?
    @State private var pinchStart: CGFloat?
    @State private var mouse: CGPoint?
    @State private var scrollMonitor: Any?
    @State private var viewSize: CGSize = .zero
    @State private var editingNote: Int64?

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            HStack(spacing: 0) {
                canvas
                if let selected, map.graph.nodes.indices.contains(selected) {
                    Divider()
                    GraphInspector(node: map.graph.nodes[selected], graph: map.graph,
                                   select: { select(noteID: $0) }, edit: { editingNote = $0 }, changed: reload)
                        .frame(width: 300)
                }
            }
        }
        .task(id: options) { map.load(model.library, options: options) }
        .onChange(of: model.revision) { _, _ in reload() }
        .onChange(of: map.graph.nodes.count) { _, _ in focusPending() }
        .onChange(of: map.loading) { _, loading in
            guard !loading else { return }
            Task { try? await Task.sleep(for: .milliseconds(700)); if model.graphFocus == nil && selected == nil { fit(animated: true) } }
        }
        .onAppear(perform: installScrollZoom)
        .onDisappear {
            map.stop()
            if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        }
        .sheet(item: Binding(get: { editingNote.map(NoteRef.init) }, set: { editingNote = $0?.id })) { ref in
            NoteEditorSheet(noteID: ref.id).environmentObject(model)
        }
    }

    func reload() { map.load(model.library, options: options) }

    // MARK: Toolbar

    var toolbar: some View {
        HStack(spacing: 12) {
            Menu {
                Button("All cards") { setScope(.all, String(localized: "All cards")) }
                Menu("Deck") {
                    ForEach(model.decks) { d in Button(d.name) { setScope(.decks((try? model.library.deckFamily(d.id)) ?? [d.id]), d.name) } }
                }
                Menu("Tag") {
                    ForEach(topTags, id: \.self) { t in Button(t) { setScope(.tag(t), "#" + t) } }
                }
            } label: { Label(scopeTitle, systemImage: "scope") }
            .fixedSize()
            .help("Which cards to map")

            Menu {
                Toggle("Tags", isOn: $options.showTags)
                Toggle("Lectures", isOn: $options.showLectures)
                Toggle("Links", isOn: $options.showLinks)
                Divider()
                Picker("Tag level", selection: Binding(get: { options.tagDepth ?? 0 }, set: { options.tagDepth = $0 == 0 ? nil : $0 })) {
                    Text("Full tags").tag(0)
                    Text("Level 1").tag(1)
                    Text("Level 2").tag(2)
                    Text("Level 3").tag(3)
                }
                .disabled(!options.showTags)
                Divider()
                Toggle("Also show suspended (locked) premade cards", isOn: $options.includeSuspended)
            } label: { Label("Show", systemImage: "line.3.horizontal.decrease.circle") }
            .fixedSize()
            .help("Group cards by broader tags (Level 1 = top of the A::B::C hierarchy)")
            Picker("Colour", selection: $colouring) {
                ForEach(GraphColouring.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
            }.pickerStyle(.segmented).fixedSize().labelsHidden()
            Button { fit(animated: true) } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                .help("Fit the whole map in the window")
            Spacer()
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Find a card or tag", text: $query).textFieldStyle(.plain).frame(minWidth: 100, maxWidth: 170)
                    .onSubmit { if let first = matches.first { select(first, centre: true) } }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 7))
            Button { model.exportMarkdown(scope: options.scope) } label: { Image(systemName: "square.and.arrow.up") }
                .help("Export these cards as Markdown files (opens in Obsidian)")
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    var topTags: [String] {
        Array(Set(model.tags.map { $0.components(separatedBy: "::").first ?? $0 })).sorted().prefix(200).map { $0 }
    }

    func setScope(_ scope: StudyScope, _ title: String) {
        options.scope = scope
        scopeTitle = title
        selected = nil
    }

    var matches: [Int] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard q.count >= 2 else { return [] }
        return map.graph.nodes.indices.filter { map.graph.nodes[$0].label.lowercased().contains(q) }
    }

    // MARK: Canvas

    var canvas: some View {
        GeometryReader { geo in
            let highlight = highlightSet
            let matchSet = Set(matches)
            ZStack(alignment: .bottomLeading) {
                Canvas { ctx, size in
                    draw(ctx, size: size, highlight: highlight, matches: matchSet)
                }
                .background(Color(nsColor: .textBackgroundColor))
                .contentShape(Rectangle())
                .gesture(dragGesture(geo.size))
                .simultaneousGesture(magnifyGesture)
                .onTapGesture(count: 2, coordinateSpace: .local) { p in
                    if let i = hit(p, geo.size), let note = map.graph.nodes[i].noteID { editingNote = note }
                }
                .onTapGesture(coordinateSpace: .local) { p in select(hit(p, geo.size)) }
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let p): mouse = p; hovered = hit(p, geo.size)
                    case .ended: mouse = nil; hovered = nil
                    }
                }
                .onAppear { viewSize = geo.size }
                .onChange(of: geo.size) { _, s in viewSize = s }

                overlayInfo
            }
        }
    }

    @ViewBuilder var overlayInfo: some View {
        VStack(alignment: .leading, spacing: 8) {
            if map.loading { HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Mapping cards…") } }
            if map.graph.truncated {
                Label("Showing \(map.graph.nodes.filter { $0.kind == .note }.count) of \(map.graph.totalNotes) cards. Pick a deck or tag to see all of them.",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            } else if !map.loading && map.graph.nodes.isEmpty {
                Text("No cards here yet. Add cards, or include locked cards.").foregroundStyle(.secondary)
            }
            legend
        }
        .font(.caption)
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .padding(12)
    }

    var legend: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                Text("\(map.graph.nodes.filter { $0.kind == .note }.count) cards")
                Text("\(map.graph.edges.filter { $0.kind == .link }.count) links").foregroundStyle(.secondary)
            }.font(.caption.weight(.semibold))
            if colouring == .mastery {
                HStack(spacing: 4) {
                    Text("Weak").foregroundStyle(.secondary)
                    LinearGradient(colors: [0.5, 0.65, 0.8, 0.95].map { MasteryColour.recall($0) }, startPoint: .leading, endPoint: .trailing)
                        .frame(width: 90, height: 8).clipShape(Capsule())
                    Text("Strong").foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    dot(MasteryColour.new, "New")
                    dot(MasteryColour.suspended, "Locked")
                }
            }
            HStack(spacing: 10) {
                Label("Card", systemImage: "circle.fill").foregroundStyle(.secondary)
                Label("Tag", systemImage: "number").foregroundStyle(.purple)
                Label("Lecture", systemImage: "doc.richtext").foregroundStyle(.blue)
            }
            Text("Drag to move · pinch or scroll to zoom · click for details · double-click to edit").foregroundStyle(.tertiary)
        }
    }

    func dot(_ c: Color, _ label: LocalizedStringKey) -> some View {
        HStack(spacing: 4) { Circle().fill(c).frame(width: 8, height: 8); Text(label).foregroundStyle(.secondary) }
    }

    /// The selected or hovered node and its neighbours; everything else dims, as in Obsidian.
    var highlightSet: Set<Int>? {
        guard let focus = hovered ?? selected else { return nil }
        return Set(map.graph.neighbours(of: focus) + [focus])
    }

    func toScreen(_ p: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: size.width / 2 + offset.width + p.x * scale, y: size.height / 2 + offset.height + p.y * scale)
    }

    func toGraph(_ p: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: (p.x - size.width / 2 - offset.width) / scale, y: (p.y - size.height / 2 - offset.height) / scale)
    }

    func radius(_ node: GraphNode) -> CGFloat {
        switch node.kind {
        case .note: return 4.5
        case .tag, .lecture: return 6 + 2.2 * CGFloat(Double(node.size).squareRoot()).clamped(max: 14)
        }
    }

    func colour(_ node: GraphNode) -> Color {
        switch colouring {
        case .mastery: return MasteryColour.of(node.mastery)
        case .kind:
            switch node.kind {
            case .note: return .gray
            case .tag: return .purple
            case .lecture: return .blue
            }
        }
    }

    func draw(_ ctx: GraphicsContext, size: CGSize, highlight: Set<Int>?, matches: Set<Int>) {
        let g = map.graph
        let pos = map.positions
        guard pos.count == g.nodes.count else { return }
        let screen = pos.map { toScreen($0, size) }

        // Edges, grouped by kind so each is one path.
        for kind in [GraphEdge.Kind.tag, .lecture, .link] {
            var dim = Path(), bright = Path()
            for e in g.edges where e.kind == kind {
                let lit = highlight.map { $0.contains(e.from) && $0.contains(e.to) && (e.from == (hovered ?? selected) || e.to == (hovered ?? selected)) } ?? false
                if lit { bright.move(to: screen[e.from]); bright.addLine(to: screen[e.to]) }
                else { dim.move(to: screen[e.from]); dim.addLine(to: screen[e.to]) }
            }
            let base: Color = kind == .link ? .orange : (kind == .lecture ? .blue : .purple)
            let dimOpacity = highlight == nil ? (kind == .link ? 0.55 : 0.16) : 0.05
            ctx.stroke(dim, with: .color(base.opacity(dimOpacity)), lineWidth: kind == .link ? 1.4 : 0.7)
            ctx.stroke(bright, with: .color(base.opacity(0.85)), lineWidth: kind == .link ? 2 : 1.3)
        }

        // Nodes.
        for (i, node) in g.nodes.enumerated() {
            let p = screen[i]
            let r = radius(node) * max(0.7, min(scale, 1.6))
            guard p.x > -40, p.y > -40, p.x < size.width + 40, p.y < size.height + 40 else { continue }
            let faded = highlight.map { !$0.contains(i) } ?? false
            let fill = colour(node).opacity(faded ? 0.18 : 1)
            let rect = CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)
            switch node.kind {
            case .note:
                ctx.fill(Path(ellipseIn: rect), with: .color(fill))
            case .tag:
                ctx.fill(Path(ellipseIn: rect), with: .color(fill.opacity(faded ? 0.18 : 0.85)))
                ctx.stroke(Path(ellipseIn: rect.insetBy(dx: -2, dy: -2)), with: .color(.purple.opacity(faded ? 0.2 : 0.9)), lineWidth: 2)
            case .lecture:
                let shape = Path(roundedRect: rect, cornerRadius: r * 0.3)
                ctx.fill(shape, with: .color(fill.opacity(faded ? 0.18 : 0.85)))
                ctx.stroke(Path(roundedRect: rect.insetBy(dx: -2, dy: -2), cornerRadius: r * 0.35), with: .color(.blue.opacity(faded ? 0.2 : 0.9)), lineWidth: 2)
            }
            if i == selected || matches.contains(i) {
                ctx.stroke(Path(ellipseIn: rect.insetBy(dx: -4, dy: -4)), with: .color(.accentColor), lineWidth: 2.5)
            }
        }

        // Labels: hubs always (when there is room), cards when zoomed in or in focus.
        for (i, node) in g.nodes.enumerated() {
            let inFocus = i == hovered || i == selected || matches.contains(i) || (highlight?.contains(i) ?? false)
            let show: Bool
            switch node.kind {
            case .note: show = inFocus && (highlight?.count ?? 0) < 40 || scale > 1.8 || i == hovered || i == selected
            case .tag, .lecture: show = inFocus || scale > 0.55 || node.size >= 12
            }
            guard show, !(highlight.map { !$0.contains(i) } ?? false) || i == selected else { continue }
            let p = screen[i]
            guard p.x > -100, p.y > -40, p.x < size.width + 100, p.y < size.height + 40 else { continue }
            let label = node.label.count > 42 ? String(node.label.prefix(40)) + "…" : node.label
            let weight: Font.Weight = node.kind == .note ? .regular : .semibold
            let text = Text(label).font(.system(size: node.kind == .note ? 10.5 : 11.5, weight: weight)).foregroundColor(.primary)
            ctx.draw(text, at: CGPoint(x: p.x, y: p.y + radius(node) * max(0.7, min(scale, 1.6)) + 9))
        }
    }

    func hit(_ p: CGPoint, _ size: CGSize) -> Int? {
        let pos = map.positions
        var best: (Int, CGFloat)?
        for (i, node) in map.graph.nodes.enumerated() where i < pos.count {
            let s = toScreen(pos[i], size)
            let d = hypot(s.x - p.x, s.y - p.y)
            let r = radius(node) * max(0.7, min(scale, 1.6)) + 5
            if d <= r, d < (best?.1 ?? .infinity) { best = (i, d) }
        }
        return best?.0
    }

    // MARK: Gestures

    func dragGesture(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { v in
                if dragStart == nil { dragStart = (hit(v.startLocation, size), offset) }
                if let node = dragStart?.node {
                    map.drag(node, to: toGraph(v.location, size))
                } else if let start = dragStart?.offset {
                    offset = CGSize(width: start.width + v.translation.width, height: start.height + v.translation.height)
                }
            }
            .onEnded { _ in dragStart = nil }
    }

    var magnifyGesture: some Gesture {
        MagnifyGesture()
            .onChanged { v in
                if pinchStart == nil { pinchStart = scale }
                zoom(to: (pinchStart ?? 1) * v.magnification, around: mouse)
            }
            .onEnded { _ in pinchStart = nil }
    }

    func zoom(to newScale: CGFloat, around point: CGPoint?) {
        let s = newScale.clamped(min: 0.08, max: 6)
        if let point, viewSize != .zero {
            let g = toGraph(point, viewSize)
            scale = s
            offset = CGSize(width: point.x - viewSize.width / 2 - g.x * s, height: point.y - viewSize.height / 2 - g.y * s)
        } else {
            scale = s
        }
    }

    func installScrollZoom() {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            guard let mouse else { return event }
            let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 8
            zoom(to: scale * exp(dy * 0.004), around: mouse)
            return nil
        }
    }

    // MARK: Selection

    func select(_ index: Int?, centre: Bool = false) {
        selected = index
        guard centre, let index, index < map.positions.count else { return }
        let p = map.positions[index]
        withAnimation(.easeInOut(duration: 0.35)) {
            scale = max(scale, 1.4)
            offset = CGSize(width: -p.x * scale, height: -p.y * scale)
        }
    }

    /// Zooms and centres so every node is in view.
    func fit(animated: Bool) {
        let pos = map.positions
        guard !pos.isEmpty, viewSize.width > 50, viewSize.height > 50 else { return }
        let xs = pos.map(\.x), ys = pos.map(\.y)
        let w = max(xs.max()! - xs.min()!, 60), h = max(ys.max()! - ys.min()!, 60)
        let s = min((viewSize.width - 120) / w, (viewSize.height - 160) / h).clamped(min: 0.08, max: 2.2)
        let cx = (xs.max()! + xs.min()!) / 2, cy = (ys.max()! + ys.min()!) / 2
        let apply = { scale = s; offset = CGSize(width: -cx * s, height: -cy * s - 30) }
        if animated { withAnimation(.easeInOut(duration: 0.4), apply) } else { apply() }
    }

    func select(noteID: Int64) {
        if let i = map.index(ofNote: noteID) { select(i, centre: true) } else { editingNote = noteID }
    }

    func focusPending() {
        guard let note = model.graphFocus else { return }
        if let i = map.index(ofNote: note) {
            model.graphFocus = nil
            select(i, centre: true)
        } else if !map.loading, options.scope != .all {
            options.scope = .all
            scopeTitle = String(localized: "All cards")
        } else if !map.loading {
            model.graphFocus = nil
        }
    }
}

struct NoteRef: Identifiable { let id: Int64 }

enum MasteryColour {
    static let new = Color(nsColor: .systemTeal).opacity(0.55)
    static let suspended = Color.gray.opacity(0.4)

    /// Red below 60% recall, through amber, to green at 95%.
    static func recall(_ r: Double) -> Color {
        let t = ((r - 0.6) / 0.35).clamped(min: 0, max: 1)
        return Color(hue: 0.33 * t, saturation: 0.72, brightness: 0.86)
    }

    static func of(_ m: MasteryLevel) -> Color {
        switch m {
        case .new: return new
        case .suspended: return suspended
        case .studied(let r): return recall(r)
        }
    }

    static func describe(_ m: MasteryLevel) -> String {
        switch m {
        case .new: return String(localized: "Not studied yet")
        case .suspended: return String(localized: "Locked")
        case .studied(let r): return String(localized: "Recall now \(Int((r * 100).rounded()))%")
        }
    }
}

extension Comparable {
    func clamped(min lo: Self? = nil, max hi: Self? = nil) -> Self {
        var v = self
        if let lo, v < lo { v = lo }
        if let hi, v > hi { v = hi }
        return v
    }
}

// MARK: - Inspector

struct GraphInspector: View {
    @EnvironmentObject var model: AppModel
    let node: GraphNode
    let graph: KnowledgeGraph
    var select: (Int64) -> Void
    var edit: (Int64) -> Void
    var changed: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: icon).foregroundStyle(node.kind == .tag ? .purple : (node.kind == .lecture ? .blue : .secondary))
                    Text(node.kind == .tag ? (node.tag ?? node.label) : node.label).font(.headline).textSelection(.enabled)
                }
                HStack(spacing: 8) {
                    Circle().fill(MasteryColour.of(node.mastery)).frame(width: 10, height: 10)
                    Text(node.kind == .note ? MasteryColour.describe(node.mastery) : String(localized: "\(MasteryColour.describe(node.mastery)) on average")).foregroundStyle(.secondary)
                }.font(.callout)

                switch node.kind {
                case .note: if let id = node.noteID { NoteLinksSection(noteID: id, onOpenNote: select, onChange: changed, showMapButton: false) ; noteButtons(id) }
                case .tag: hubSection(study: node.tag.map { StudyScope.tag($0) })
                case .lecture: lectureButtons; hubSection(study: nil)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(.background)
    }

    var icon: String {
        switch node.kind {
        case .note: return "rectangle.on.rectangle"
        case .tag: return "number"
        case .lecture: return "doc.richtext"
        }
    }

    func noteButtons(_ id: Int64) -> some View {
        HStack {
            Button("Edit card") { edit(id) }
        }
    }

    var lectureButtons: some View {
        Button { openLecture(node.lectureID ?? 0, page: nil) } label: { Label("Open lecture", systemImage: "doc.richtext") }
    }

    func openLecture(_ id: Int64, page: Int?) {
        let last = (try? model.library.db.scalarInt("SELECT last_page FROM lectures WHERE id=?", [id])) ?? 0
        model.selection = .lectures
        model.openLecture = LectureTarget(id: id, page: page ?? Int(last))
    }

    /// The cards on a tag or lecture, weakest first: where to look next.
    @ViewBuilder func hubSection(study: StudyScope?) -> some View {
        let index = graph.nodes.firstIndex { $0.id == node.id }
        let members = index.map { graph.neighbours(of: $0).filter { graph.nodes[$0].kind == .note } } ?? []
        let sorted = members.sorted { (graph.nodes[$0].mastery.recall ?? 2) < (graph.nodes[$1].mastery.recall ?? 2) }
        Text("^[\(node.size) card](inflect: true)").foregroundStyle(.secondary)
        if let study {
            Button { model.selection = nil; model.startStudy(study) } label: { Label("Study these cards", systemImage: "play.fill") }
                .buttonStyle(.borderedProminent)
        }
        Text("Weakest first").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        ForEach(sorted.prefix(40), id: \.self) { i in
            let n = graph.nodes[i]
            Button { if let id = n.noteID { select(id) } } label: {
                HStack(spacing: 8) {
                    Circle().fill(MasteryColour.of(n.mastery)).frame(width: 8, height: 8)
                    Text(n.label).lineLimit(2).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
            }.buttonStyle(.plain)
        }
    }
}

// MARK: - Links and backlinks on a card

/// Links, backlinks and cards from the same slide: Obsidian's backlinks pane, for one card.
struct NoteLinksSection: View {
    @EnvironmentObject var model: AppModel
    let noteID: Int64
    var onOpenNote: ((Int64) -> Void)? = nil
    var onChange: () -> Void = {}
    var showMapButton = true
    @State private var outgoing: [Int64] = []
    @State private var incoming: [Int64] = []
    @State private var sameSlide: [Int64] = []
    @State private var lecture: LectureRef?
    @State private var lectureTitle = ""
    @State private var picking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let lecture {
                Button { open(lecture) } label: {
                    Label("\(lectureTitle) · slide \(lecture.page + 1)", systemImage: "doc.richtext")
                }
                .help("Open the lecture PDF at the slide this card came from")
            }
            group(String(localized: "Links"), outgoing, removable: true, empty: String(localized: "None yet. Link related cards to build your map."))
            group(String(localized: "Backlinks"), incoming, removable: true, empty: String(localized: "No card links here yet."))
            if !sameSlide.isEmpty { group(String(localized: "From the same slide"), sameSlide, removable: false, empty: "") }
            HStack {
                Button { picking = true } label: { Label("Link to another card…", systemImage: "link.badge.plus") }
                    .popover(isPresented: $picking, arrowEdge: .bottom) {
                        NoteLinkPicker(excluding: noteID) { other in
                            try? model.library.linkNotes(from: noteID, to: other)
                            picking = false
                            load()
                            onChange()
                        }.environmentObject(model)
                    }
                if showMapButton {
                    Button { model.graphFocus = noteID; model.selection = .linksMap } label: { Label("Show in links map", systemImage: "point.3.connected.trianglepath.dotted") }
                }
            }
        }
        .onAppear(perform: load)
        .onChange(of: noteID) { _, _ in load() }
    }

    @ViewBuilder func group(_ title: String, _ ids: [Int64], removable: Bool, empty: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(title) (\(ids.count))").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if ids.isEmpty {
                Text(empty)
                    .font(.caption).foregroundStyle(.tertiary)
            }
            ForEach(ids, id: \.self) { id in
                HStack(spacing: 6) {
                    Button { openNote(id) } label: {
                        Text(model.library.noteTitle(id)).lineLimit(2).multilineTextAlignment(.leading)
                    }.buttonStyle(.link)
                    Spacer(minLength: 0)
                    if removable {
                        Button { try? model.library.unlinkNotes(from: noteID, to: id); load(); onChange() } label: { Image(systemName: "xmark.circle") }
                            .buttonStyle(.borderless).foregroundStyle(.secondary).help("Remove link")
                    }
                }.font(.callout)
            }
        }
    }

    func load() {
        let lib = model.library
        outgoing = (try? lib.outgoingLinks(of: noteID)) ?? []
        incoming = (try? lib.backlinks(of: noteID)) ?? []
        sameSlide = Array(((try? lib.lectureSiblings(of: noteID)) ?? []).prefix(20))
        let fields = (try? lib.noteContent(noteID: noteID))?.fields.joined(separator: " ") ?? ""
        lecture = LectureRef.find(in: fields)
        if let lecture {
            lectureTitle = (try? lib.db.query("SELECT title FROM lectures WHERE id=?", [lecture.lectureID]) { $0.string(0) })?.first ?? String(localized: "Lecture")
        }
    }

    func openNote(_ id: Int64) {
        if let onOpenNote { onOpenNote(id) } else { model.graphFocus = id; model.selection = .linksMap }
    }

    func open(_ ref: LectureRef) {
        model.studyScope = nil
        model.selection = .lectures
        model.openLecture = LectureTarget(id: ref.lectureID, page: ref.page)
    }
}

/// Search for a card to link to.
struct NoteLinkPicker: View {
    @EnvironmentObject var model: AppModel
    let excluding: Int64
    var pick: (Int64) -> Void
    @State private var query = ""
    @State private var results: [Library.NoteSummary] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Search cards to link", text: $query).textFieldStyle(.roundedBorder)
                .onSubmit { if let first = results.first { pick(first.id) } }
            List(results) { n in
                Button { pick(n.id) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.library.noteTitle(n.id)).lineLimit(2)
                        Text(n.tags.prefix(2).joined(separator: " ")).font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                    }
                }.buttonStyle(.plain)
            }
            .listStyle(.plain)
        }
        .padding(12)
        .frame(width: 360, height: 320)
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(200))
            let q = query.trimmingCharacters(in: .whitespaces)
            results = q.isEmpty ? [] : ((try? model.library.searchNotes(q, limit: 30)) ?? []).filter { $0.id != excluding }
        }
    }
}

// MARK: - Export

extension AppModel {
    /// Asks for a folder and writes the cards in `scope` there as Markdown files.
    func exportMarkdown(scope: StudyScope = .all) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Export here")
        panel.message = String(localized: "MedDeck writes a new folder here with one Markdown file per card and per lecture. Open it in Obsidian or any editor.")
        guard panel.runModal() == .OK, let base = panel.url else { return }
        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
        let name = String(localized: "MedDeck export")
        var folder = base.appendingPathComponent("\(name) \(stamp)", isDirectory: true)
        var n = 2
        while FileManager.default.fileExists(atPath: folder.path) {
            folder = base.appendingPathComponent("\(name) \(stamp) \(n)", isDirectory: true)
            n += 1
        }
        importStatus = String(localized: "Exporting as Markdown…")
        let lib = library
        let target = folder
        Task.detached {
            do {
                let r = try MarkdownExport(library: lib, scope: scope).export(to: target)
                await MainActor.run {
                    self.importStatus = nil
                    self.toast = String(localized: "Exported \(r.notes) cards and \(r.lectures) lectures")
                    NSWorkspace.shared.activateFileViewerSelecting([target])
                }
            } catch {
                await MainActor.run {
                    self.importStatus = nil
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }
}
