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

        // 5a) AI panel with a formula-heavy answer (math block layout check)
        state.conversations = [AIConversation(
            title: "平衡态为什么需要零导数",
            messages: [
                AIMessage(role: .user, content: "请解释我引用的这段内容。", timestamp: "2026-01-01T00:00:00Z"),
                AIMessage(role: .assistant, content: """
                第 29 页的公式应是在讨论一个由微分方程描述的系统，例如：

                \\[ \\frac{d^n y}{dt^n} = f(y) \\]

                或等价形式。文中列出：

                \\[ \\frac{dy}{dt} = \\frac{d^2y}{dt^2} = \\frac{d^3y}{dt^3} = \\cdots = 0 \\]

                表示系统处于静止不变的状态，此时若方程右端为 f(y)，还必须满足：

                \\[ f(y) = 0 \\]

                也就是说，常数状态 y=y₀ 只有在 y₀ 是 f(y) 的一个零点时，才可能成为系统的平衡状态。
                """, timestamp: "2026-01-01T00:00:01Z", model: "gpt-5.6-sol")
            ],
            createdAt: "2026-01-01T00:00:00Z", updatedAt: "2026-01-01T00:00:01Z")]
        state.currentConversationID = state.conversations[0].id
        render(AiPanelView().environment(state).frame(width: 900, height: 640), "ai_panel_math")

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

        // 7) AI 导学 deck — the virtual pages are ONE continuous sheet with a
        //    single 提交 button right under the last question.
        StudyGuideCenter.shared.installDeck(Snapshot.demoDeck(), pdfURL: nil)
        state.rebuildDisplayDocument()
        let deckIDs = StudyGuideCenter.shared.doc?.cards.map(\.id) ?? []
        render(StudyDeckView(cardIDs: deckIDs)
                .frame(width: 612, height: state.virtualPageSize.height), "study_deck")
        StudyGuideCenter.shared.documentClosed()
        state.rebuildDisplayDocument()

        // 8) Page gaps collapsed (double-click a gap merges every page)
        state.pageGapsCollapsed = true
        render(ReaderView().environment(state).frame(width: 1100, height: 720), "reader_gap0")
        state.pageGapsCollapsed = false

        print("SNAPSHOTS_WRITTEN")
        NSApplication.shared.terminate(nil)
    }

    /// Small stand-in deck used only for snapshots.
    private static func demoDeck() -> StudyGuideDoc {
        var cards: [StudyCard] = [
            StudyCard(kind: .preStudy, title: "第一章前 · 前置数学与推导训练",
                      prompt: "复习导数与极限的关系。")
        ]
        cards.append(StudyCard(kind: .question, title: "梯度为零意味着什么？", level: 1,
                               chapter: "第 1 章", prompt: "下列哪一项正确？",
                               questionKind: .singleChoice,
                               choices: [StudyChoice(text: "局部极值的必要条件"),
                                         StudyChoice(text: "函数必然取最大值"),
                                         StudyChoice(text: "函数一定可微")],
                               correctIndex: 0))
        cards.append(StudyCard(kind: .question, title: "用一句话解释泰勒展开", level: 2,
                               chapter: "第 1 章", prompt: "请写下你的理解。",
                               questionKind: .shortAnswer))
        return StudyGuideDoc(bookFileName: "Lumora 示例文档.pdf", subject: "微积分",
                             isMathBook: true, firstChapterPage: 1, cards: cards,
                             generatedAt: "2026-01-01T00:00:00Z",
                             updatedAt: "2026-01-01T00:00:00Z")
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
