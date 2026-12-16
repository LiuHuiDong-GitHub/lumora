import SwiftUI
import LumoraCore
import LumoraUI
import PhotosUI
#if canImport(AppKit)
import AppKit
#endif

/// Three-mode note workspace: text, live handwriting canvas, and ordered image gallery.
struct WriteNotesSheet: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.dismiss) private var dismiss

    let annotationID: String
    let pageNumber: Int
    /// When set, the sheet is a pure editor: on save it hands the text back to
    /// the caller (e.g. a study-guide fill-in field) and does **not** write a
    /// note to the page.
    var onCommit: ((String) -> Void)? = nil

    @State private var text = ""
    @State private var source: NoteSource = .keyboard
    @State private var selectedImageItems: [PhotosPickerItem] = []
    @State private var images: [Data] = []
    @State private var selectedImageIndex = 0
    @State private var handwriting: [CGPoint] = []
    @State private var savedStrokes: [[CGPoint]] = []
    @State private var activeMode: NotesMode = .text
    @State private var persistedNoteID: String?
    @State private var galleryProxy: ScrollViewProxy?

    private enum NotesMode: String, CaseIterable, Identifiable {
        case text = "文字"
        case handwriting = "手稿"
        case images = "稿图"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 18) {
            header
            modePicker
            Group {
                switch activeMode {
                case .text: textEditor
                case .handwriting: handwritingCanvas
                case .images: imageGallery
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            footer
        }
        .padding(24)
        .frame(width: 640, height: 507)
        .onChange(of: selectedImageItems) { _, items in
            Task { await loadImages(items) }
        }
        .onChange(of: text) { _, _ in persistDraft() }
        .onAppear(perform: loadExistingNote)
        .onDisappear { persistDraft() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "square.and.pencil").foregroundStyle(.green)
            Text("write notes").font(.system(size: 19, weight: .semibold))
            Spacer()
            Text(l10n.t("第") + " \(pageNumber) " + l10n.t("页"))
                .font(.system(size: 13)).foregroundStyle(.secondary)
        }
    }

    private var modePicker: some View {
        HStack(spacing: 0) {
            ForEach(NotesMode.allCases) { mode in
                Button {
                    withAnimation(.snappy(duration: 0.22)) { activeMode = mode }
                    switch mode {
                    case .text: source = .keyboard
                    case .handwriting: source = .applePencil
                    case .images: source = .photoUpload
                    }
                } label: {
                    Text(l10n.t(mode.rawValue))
                        .font(.system(size: 13, weight: activeMode == mode ? .semibold : .regular))
                        .foregroundStyle(activeMode == mode ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background {
                            if activeMode == mode {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.white.opacity(0.9))
                                    .shadow(color: .black.opacity(0.10), radius: 3, y: 1)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
    }

    private var textEditor: some View {
        TextEditor(text: $text)
            .font(.system(size: 14))
            .scrollContentBackground(.hidden)
            .padding(12)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09)))
    }

    private var handwritingCanvas: some View {
        VStack(spacing: 8) {
            HStack {
                Image(systemName: "applepencil.gen2").foregroundStyle(.secondary)
                Text(l10n.t("在画布上书写；连接 iPad 或手写板后可用触控笔输入"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button(l10n.t("清空")) { savedStrokes = []; handwriting = [] }
                    .buttonStyle(.plain).font(.system(size: 11))
            }
            GeometryReader { canvas in
                Canvas { context, size in
                    for stroke in savedStrokes + [handwriting] where stroke.count > 1 {
                        var path = Path()
                        path.move(to: CGPoint(x: stroke[0].x * size.width, y: stroke[0].y * size.height))
                        for point in stroke.dropFirst() {
                            path.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height))
                        }
                        context.stroke(path, with: .color(.primary), lineWidth: 2)
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        handwriting.append(CGPoint(x: value.location.x / max(canvas.size.width, 1),
                                                   y: value.location.y / max(canvas.size.height, 1)))
                    }
                    .onEnded { _ in
                        if handwriting.count > 1 { savedStrokes.append(handwriting) }
                        handwriting = []
                        persistDraft()
                    })
            }
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09)))
        }
    }

    private var imageGallery: some View {
        HStack(spacing: 12) {
            if !images.isEmpty {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(Array(images.enumerated()), id: \.offset) { index, data in
                            if let image = platformImage(data) {
                                Button { selectedImageIndex = index } label: {
                                    image.resizable().scaledToFill()
                                        .frame(width: 62, height: 72)
                                        .clipShape(RoundedRectangle(cornerRadius: 7))
                                        .overlay(RoundedRectangle(cornerRadius: 7)
                                            .strokeBorder(selectedImageIndex == index ? Color.accentColor : .clear, lineWidth: 2))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .frame(width: 68)
            }

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(spacing: 14) {
                        ForEach(Array(images.enumerated()), id: \.offset) { index, data in
                            if let image = platformImage(data) {
                                image.resizable().scaledToFit()
                                    .frame(maxWidth: .infinity)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .id(index)
                            }
                        }
                        if images.isEmpty {
                            ContentUnavailableView(l10n.t("添加手稿图片"), systemImage: "photo.on.rectangle.angled",
                                                   description: Text(l10n.t("按顺序添加的图片会显示在图库中")))
                        }
                    }
                    .padding(10)
                }
                .onAppear { galleryProxy = proxy }
                .onChange(of: selectedImageIndex) { _, index in
                    withAnimation(.easeInOut) { proxy.scrollTo(index, anchor: .center) }
                }
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09)))
            .overlay(alignment: .topTrailing) {
                PhotosPicker(selection: $selectedImageItems, maxSelectionCount: 30,
                             matching: .images, photoLibrary: .shared()) {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 32, height: 32)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .padding(10)
            }
        }
    }

    private var footer: some View {
        HStack {
            Spacer()
            Button(l10n.t("取消")) { dismiss() }
            Button(l10n.t("保存")) {
                if let onCommit {
                    onCommit(text)
                    dismiss()
                } else {
                    persistDraft()
                    dismiss()
                }
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && images.isEmpty && savedStrokes.isEmpty)
        }
    }

    private func persistDraft() {
        if onCommit != nil { return }   // editor mode: caller owns the text
        let strokes = savedStrokes.map { points in
            Stroke(points: points.map { Point(x: Double($0.x), y: Double($0.y)).clamped() },
                   colorHex: "#202020", lineWidth: 2)
        }
        let imageStrings = images.map { $0.base64EncodedString() }
        guard !text.isEmpty || !imageStrings.isEmpty || !strokes.isEmpty else { return }
        let now = ISO8601DateFormatter().string(from: Date())
        if let id = persistedNoteID, let index = reader.notes.firstIndex(where: { $0.id == id }) {
            reader.notes[index].content = text
            reader.notes[index].source = source
            reader.notes[index].imageDataBase64s = imageStrings
            reader.notes[index].imageDataBase64 = imageStrings.first
            reader.notes[index].handwritingStrokes = strokes
            reader.notes[index].updatedAt = now
            reader.isDirty = true
        } else {
            let note = Note(pageNumber: pageNumber, annotationId: annotationID,
                            content: text, source: source,
                            imageDataBase64: imageStrings.first, imageDataBase64s: imageStrings,
                            handwritingStrokes: strokes,
                            createdAt: now, updatedAt: now)
            reader.addNote(note)
            persistedNoteID = note.id
        }
    }

    private func loadExistingNote() {
        if onCommit != nil { return }
        guard let note = reader.notes.first(where: { $0.annotationId == annotationID }) else { return }
        persistedNoteID = note.id
        text = note.content
        source = note.source
        images = note.imageDataBase64s.compactMap { Data(base64Encoded: $0) }
        if images.isEmpty, let encoded = note.imageDataBase64,
           let legacy = Data(base64Encoded: encoded) {
            images = [legacy]
        }
        savedStrokes = note.handwritingStrokes.map { stroke in
            stroke.points.map { CGPoint(x: CGFloat($0.x) * 640, y: CGFloat($0.y) * 330) }
        }
    }

    private func loadImages(_ items: [PhotosPickerItem]) async {
        var loaded: [Data] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self) { loaded.append(data) }
        }
        await MainActor.run {
            images.append(contentsOf: loaded)
            if !images.isEmpty { selectedImageIndex = images.count - 1 }
            persistDraft()
        }
    }

    private func platformImage(_ data: Data) -> Image? {
        #if canImport(AppKit)
        guard let image = NSImage(data: data) else { return nil }
        return Image(nsImage: image)
        #else
        guard let image = UIImage(data: data) else { return nil }
        return Image(uiImage: image)
        #endif
    }
}
