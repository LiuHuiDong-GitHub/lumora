import SwiftUI
import LumoraCore

public struct SettingsView: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared
    @State private var gptKey = AIService.shared.gpt.apiKey
    @State private var deepseekKey = AIService.shared.deepseek.apiKey
    @State private var savedFlash = false
    @State private var gptURL = AIService.shared.gpt.chatURL
    @State private var gptModel = AIService.shared.gpt.model
    @State private var gptFallbacks = AIService.shared.gptFallbacks.joined(separator: ",")
    @State private var probing = false
    @State private var probes: [AIService.ProbeResult] = []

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
                Section("AI · 主通道") {
                    TextField(l10n.t("接口地址"), text: $gptURL,
                              prompt: Text("https://…/v1/chat/completions"))
                        .font(.system(size: 11, design: .monospaced))
                    TextField(l10n.t("主模型"), text: $gptModel)
                        .font(.system(size: 11, design: .monospaced))
                    TextField(l10n.t("备用模型（逗号分隔，主模型不可用时自动接替）"),
                              text: $gptFallbacks,
                              prompt: Text("gpt-5.6-terra"))
                        .font(.system(size: 11, design: .monospaced))
                    SecureField("API Key", text: $gptKey)
                    Text(l10n.t("主模型失败时自动切到备用模型；备用模型失败会自动退避重试。网关整体不可用时请换一条接口地址。"))
                        .font(Lumora.Typo.caption).foregroundStyle(.secondary)
                }
                Section(l10n.t("通道状态")) {
                    Button {
                        probing = true
                        probes = []
                        Task {
                            let results = await AIService.shared.probeChannels()
                            await MainActor.run {
                                probes = results
                                probing = false
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if probing { ProgressView().controlSize(.small) }
                            Text(probing ? l10n.t("正在测试…") : l10n.t("测试通道可用性"))
                        }
                    }
                    .disabled(probing)
                    ForEach(probes) { result in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: result.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(result.ok ? .green : .red)
                                .font(.system(size: 11))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(result.model)
                                    .font(.system(size: 11, design: .monospaced))
                                if !result.ok {
                                    Text(result.detail)
                                        .font(Lumora.Typo.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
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
                        AIService.shared.gpt.chatURL = gptURL.trimmingCharacters(in: .whitespacesAndNewlines)
                        AIService.shared.gpt.model = gptModel.trimmingCharacters(in: .whitespacesAndNewlines)
                        AIService.shared.gptFallbacks = gptFallbacks
                            .split(separator: ",")
                            .map { $0.trimmingCharacters(in: .whitespaces) }
                            .filter { !$0.isEmpty }
                        AIService.shared.gpt.apiKey = gptKey
                        AIService.shared.deepseek.apiKey = deepseekKey
                        AIService.shared.saveConfig()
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
