import SwiftUI
import LumoraCore
import LumoraUI

/// Floating actions above a freshly drawn stroke, styled like ChatGPT's web
/// selection toolbar (“Ask ChatGPT” / “Comment”). The delete control below is
/// a macOS traffic-light–style red circle with an ✕, at 2× the old size.
struct AnnotationBubbleView: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared
    let annotation: Annotation
    let onEdit: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            // 与「选中文字」的快捷条共用同一套双按钮样式。
            DualActionBar(
                leading: .init(title: "Ask GPT") { reader.quoteAnnotation(annotation) },
                trailing: .init(title: "write notes") { onEdit() }
            )

            // macOS-style close button (shrunk to ~2/3)
            Button {
                reader.deleteAnnotation(annotation.id)
                // Deleting the stroke finishes the ink action → leave the tool.
                reader.exitTool()
            } label: {
                ZStack {
                    Circle().fill(Color(red: 1.0, green: 0.373, blue: 0.341)) // #FF5F57
                    Image(systemName: "xmark")
                        .font(.system(size: 6.5, weight: .bold))
                        .foregroundStyle(.white)
                }
                .frame(width: 13, height: 13)
                .overlay(Circle().strokeBorder(Color.black.opacity(0.18), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
            }
            .buttonStyle(.plain)
            .pointerHelp(l10n.t("删除笔迹"))
        }
    }
}
