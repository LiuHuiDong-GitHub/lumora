import SwiftUI
import LumoraCore

public struct SettingsView: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared
    @State private var gptKey = AIService.shared.gpt.apiKey
    @State private var deepseekKey = AIService.shared.deepseek.apiKey
    @State private var savedFlash = false

    public init() {}

    public var body: some View {
        TabView {
            Form {
                Section(l10n.t("语言")) {
                    Picker(l10n.t("语言"), selection: $l10n.language) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .pickerStyle(.inline)
                }
                Section(l10n.t("阅读背景")) {
                    Picker(l10n.t("阅读背景"), selection: Binding(
                        get: { reader.theme },
                        set: { reader.theme = $0 })) {
                        ForEach(BackgroundTheme.allCases) { theme in
                            Text(l10n.t(theme.displayName)).tag(theme)
                        }
                    }
                    .pickerStyle(.inline)
                }
                Section(l10n.t("标注工具")) {
                    HStack {
                        Text(l10n.t("文字大小"))
                        Slider(value: Binding(get: { reader.textSize },
                                              set: { reader.textSize = $0 }),
                               in: 10...40, step: 1)
                        Text("\(Int(reader.textSize)) pt")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label(l10n.t("通用"), systemImage: "gearshape") }

            Form {
                Section("AI · GPT-5.6 Sol") {
                    TextField(l10n.t("模型"), text: .constant(AIService.shared.gpt.model))
                        .disabled(true)
                    SecureField("API Key", text: $gptKey)
                }
                Section("DeepSeek（deepseek-chat）") {
                    TextField(l10n.t("模型"), text: .constant(AIService.shared.deepseek.model))
                        .disabled(true)
                    SecureField("API Key", text: $deepseekKey)
                    Text(l10n.t("仅用于扫描版 PDF 的目录整理；电子书版 PDF 不使用 AI。"))
                        .font(Lumora.Typo.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button(l10n.t("保存")) {
                        AIService.shared.gpt.apiKey = gptKey
                        AIService.shared.deepseek.apiKey = deepseekKey
                        savedFlash = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { savedFlash = false }
                    }
                    if savedFlash {
                        Label(l10n.t("已保存"), systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green).font(Lumora.Typo.caption)
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label(l10n.t("AI 接口"), systemImage: "sparkles") }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HelpContent()
                }
                .padding(20)
            }
            .tabItem { Label(l10n.t("帮助与快捷键"), systemImage: "questionmark.circle") }
        }
        .frame(width: 480, height: 420)
    }
}
