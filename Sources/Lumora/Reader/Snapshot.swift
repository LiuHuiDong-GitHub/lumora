import SwiftUI
import AppKit
import LumoraCore
import LumoraUI

/// Debug-only: when LUMORA_SNAPSHOT is set, render key screens offscreen to
/// /tmp so the UI can be visually verified without Screen Recording permission.
@MainActor
enum Snapshot {
    static func runIfRequested() {
        guard ProcessInfo.processInfo.environment["LUMORA_SNAPSHOT"] != nil else { return }
        let state = ReaderState.shared

        // 1) Welcome / empty state (no document)
        render(ReaderView().environment(state).frame(width: 1100, height: 720), "welcome")

        // 2) Full reader with the demo document (PDF pixels may be blank offline)
        state.loadSample()
        state.aiPanelMode = .collapsed
        render(ReaderView().environment(state).frame(width: 1100, height: 720), "reader")

        // 3) Sidebar — outline
        state.sidebarTab = .outline
        render(SidebarView().environment(state).frame(width: 288, height: 720), "sidebar_outline")

        // 4) Sidebar — search results
        state.sidebarTab = .search
        state.searchText = "机器学习"
        state.runSearch()
        render(SidebarView().environment(state).frame(width: 288, height: 720), "sidebar_search")

        // 5) AI panel (bottom)
        state.aiPanelMode = .bottom
        state.sendAiMessage("什么是监督学习？")
        render(AiPanelView().environment(state).frame(width: 900, height: 640), "ai_panel")

        // 5b) AI panel docked to the right rail (full reader)
        state.aiPanelMode = .side
        render(ReaderView().environment(state).frame(width: 1100, height: 720), "reader_side")

        // 5c) Collapsed ask pill (liquid glass)
        state.aiPanelMode = .collapsed
        render(ReaderView().environment(state).frame(width: 1100, height: 720), "reader_pill")

        // 5d) Dark-grey ("暗灰") reading background
        state.theme = .chrome
        state.aiPanelMode = .collapsed
        render(ReaderView().environment(state).frame(width: 1100, height: 720), "reader_darkgray")
        state.theme = .glass

        // 5e) Text annotation placed on the page (text tool)
        _ = state.addTextAnnotation(page: 1, anchor: Point(x: 0.2, y: 0.3), text: "重点：监督学习")
        state.editingTextAnnotationID = nil
        render(ReaderView().environment(state).frame(width: 1100, height: 720), "reader_text")

        // 6) Toolbar
        render(ToolbarView().environment(state).frame(width: 120, height: 260), "toolbar")

        print("SNAPSHOTS_WRITTEN")
        NSApplication.shared.terminate(nil)
    }

    private static func render(_ view: some View, _ name: String) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        #if canImport(AppKit)
        guard let img = renderer.nsImage,
              let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: "/tmp/snap_\(name).png"))
        #endif
    }
}
