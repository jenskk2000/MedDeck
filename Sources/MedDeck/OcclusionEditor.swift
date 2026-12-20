import AppKit
import MedDeckCore
import SwiftUI

/// Native image occlusion: drag boxes over an image; each box becomes its own card ("hide all, guess one").
struct OcclusionEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let request: OcclusionRequest
    @State private var masks: [OcclusionMask] = []
    @State private var selectedMask: UUID?
    @State private var dragStart: CGPoint?
    @State private var dragRect: CGRect?
    @State private var header = ""
    @State private var extra = ""
    @State private var tagText = ""
    @State private var deckName = "Default"
    @State private var image: NSImage?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Image occlusion").font(.title2.bold())
                Spacer()
                Text("Drag to cover each structure. Every box becomes one card.").foregroundStyle(.secondary)
            }
            .padding(Space.l)
            HSplitView {
                canvas.frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
                sidePanel.frame(minWidth: 240, idealWidth: 270, maxWidth: 320)
            }
            Divider()
            HStack {
                Text("^[\(masks.count) card](inflect: true)").foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add ^[\(masks.count) card](inflect: true)") { save() }
                    .buttonStyle(.borderedProminent).disabled(masks.isEmpty)
                    .keyboardShortcut(.return, modifiers: [.command])
            }
            .padding(Space.l)
        }
        .frame(width: 1000, height: 700)
        .onAppear {
            image = NSImage(contentsOf: model.library.mediaDirectory.appendingPathComponent(request.imageFilename))
            tagText = request.tags.joined(separator: " ")
        }
        .onDeleteCommand { if let s = selectedMask { masks.removeAll { $0.id == s }; renumber() } }
    }

    var canvas: some View {
        GeometryReader { geo in
            let size = fittedSize(in: geo.size)
            let origin = CGPoint(x: (geo.size.width - size.width) / 2, y: (geo.size.height - size.height) / 2)
            ZStack(alignment: .topLeading) {
                Color(nsColor: .underPageBackgroundColor)
                if let image {
                    Image(nsImage: image).resizable().frame(width: size.width, height: size.height).offset(x: origin.x, y: origin.y)
                }
                ForEach(masks) { m in
                    let r = CGRect(x: origin.x + m.x * size.width, y: origin.y + m.y * size.height, width: m.w * size.width, height: m.h * size.height)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(selectedMask == m.id ? Color.orange.opacity(0.85) : Color(white: 0.78).opacity(0.95))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(selectedMask == m.id ? Color.orange : Color.gray, lineWidth: 1.5))
                        .overlay(Text(m.label.isEmpty ? "\(m.group + 1)" : m.label).font(.caption.bold()).foregroundStyle(.black.opacity(0.7)).padding(Space.xxs))
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                        .onTapGesture { selectedMask = m.id }
                }
                if let dragRect {
                    Rectangle().strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [5]))
                        .frame(width: dragRect.width, height: dragRect.height).offset(x: dragRect.minX, y: dragRect.minY)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4)
                .onChanged { v in
                    dragRect = CGRect(x: min(v.startLocation.x, v.location.x), y: min(v.startLocation.y, v.location.y),
                                      width: abs(v.location.x - v.startLocation.x), height: abs(v.location.y - v.startLocation.y))
                }
                .onEnded { _ in
                    guard let r = dragRect, size.width > 0, r.width > 6, r.height > 6 else { dragRect = nil; return }
                    let clipped = r.intersection(CGRect(origin: origin, size: size))
                    if !clipped.isNull {
                        let m = OcclusionMask(x: (clipped.minX - origin.x) / size.width, y: (clipped.minY - origin.y) / size.height,
                                              w: clipped.width / size.width, h: clipped.height / size.height, group: masks.count)
                        masks.append(m)
                        selectedMask = m.id
                    }
                    dragRect = nil
                })
        }
    }

    var sidePanel: some View {
        Form {
            Section("Boxes") {
                if masks.isEmpty { Text("No boxes yet").foregroundStyle(.secondary) }
                ForEach($masks) { $m in
                    HStack {
                        Text("\(m.group + 1)").monospacedDigit().foregroundStyle(.secondary).frame(width: 18)
                        TextField("Label (shown on answer)", text: $m.label)
                        Button { masks.removeAll { $0.id == m.id }; renumber() } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                    }
                    .background(selectedMask == m.id ? Color.orange.opacity(0.12) : .clear)
                    .onTapGesture { selectedMask = m.id }
                }
            }
            Section("Card") {
                TextField("Header / question", text: $header)
                TextField("Extra (back)", text: $extra)
                TextField("Tags", text: $tagText)
                Picker("Deck", selection: $deckName) { ForEach(model.decks.map(\.name), id: \.self) { Text($0).tag($0) } }
            }
        }
        .formStyle(.grouped)
    }

    func fittedSize(in container: CGSize) -> CGSize {
        guard let image, image.size.width > 0, image.size.height > 0 else { return .zero }
        let scale = min(container.width / image.size.width, container.height / image.size.height)
        return CGSize(width: image.size.width * scale, height: image.size.height * scale)
    }

    func renumber() { for i in masks.indices { masks[i].group = i } }

    func save() {
        do {
            let json = String(decoding: try JSONEncoder().encode(masks), as: UTF8.self)
            let deck = try model.library.ensureDeck(named: deckName)
            try model.library.addNote(noteTypeID: Library.imageOcclusionNoteTypeID,
                                      fields: [request.imageFilename, json, header, extra, request.source],
                                      tags: tagText.split(separator: " ").map(String.init), deckID: deck)
            model.reload()
            model.toast = String(localized: "Added \(masks.count) image occlusion cards")
            dismiss()
        } catch {
            model.errorMessage = error.localizedDescription
        }
    }
}
