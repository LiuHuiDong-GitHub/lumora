import Foundation
import Observation

/// Central AI configuration & networking.
///
/// Two providers, deliberately separated:
/// - **Chat (GPT-5.6 Sol)** → powers the AI answer panel (`streamReply(to:context:)`).
/// - **Outline (DeepSeek)** → only used to clean up the OCR outline of
///   *scanned* PDFs. `deepseek-chat` is DeepSeek's fastest & cheapest chat
///   model (V3), which is what we use here.
///
/// Electronic (text-layer) PDFs never touch the outline model.
public final class AIService {
    public static let shared = AIService()
    private init() { loadConfig() }

    // MARK: 可配置通道

    /// 网关是第三方中转，会整片挂掉（503 `proxy_unavailable`）。
    /// 所以地址 / Key / 模型都必须能被改：设置面板写 UserDefaults，
    /// 环境变量优先级更高（`LUMORA_AI_URL` / `LUMORA_AI_KEY` / `LUMORA_AI_MODEL` /
    /// `LUMORA_AI_FALLBACK`），便于换一条通道立刻自救。
    public enum ConfigKeys {
        public static let chatURL = "lumora.ai.chatURL"
        public static let apiKey = "lumora.ai.apiKey"
        public static let model = "lumora.ai.model"
        public static let fallbacks = "lumora.ai.fallbacks"
        public static let deepseekURL = "lumora.ai.deepseekURL"
        public static let deepseekKey = "lumora.ai.deepseekKey"
        public static let deepseekModel = "lumora.ai.deepseekModel"
    }

    public func loadConfig() {
        let defaults = UserDefaults.standard
        let env = ProcessInfo.processInfo.environment

        func pick(_ envKey: String, _ storeKey: String) -> String? {
            if let v = env[envKey], !v.isEmpty { return v }
            if let v = defaults.string(forKey: storeKey), !v.isEmpty { return v }
            return nil
        }

        if let v = pick("LUMORA_AI_URL", ConfigKeys.chatURL) { gpt.chatURL = v }
        if let v = pick("LUMORA_AI_KEY", ConfigKeys.apiKey) { gpt.apiKey = v }
        if let v = pick("LUMORA_AI_MODEL", ConfigKeys.model) { gpt.model = v }
        if let v = env["LUMORA_AI_FALLBACK"], !v.isEmpty {
            gptFallbacks = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        } else if let v = defaults.string(forKey: ConfigKeys.fallbacks), !v.isEmpty {
            gptFallbacks = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
        if let v = pick("LUMORA_DEEPSEEK_URL", ConfigKeys.deepseekURL) { deepseek.chatURL = v }
        if let v = pick("LUMORA_DEEPSEEK_KEY", ConfigKeys.deepseekKey) { deepseek.apiKey = v }
        if let v = pick("LUMORA_DEEPSEEK_MODEL", ConfigKeys.deepseekModel) { deepseek.model = v }

        // 一次性迁移：旧的默认组合（sol 主 / terra 备）切到新的默认（terra 主 / sol 备）。
        // 只动「仍是旧默认」的配置，尊重用户主动改过的其它值。
        let migratedKey = "lumora.ai.migratedTerraPrimary"
        if !defaults.bool(forKey: migratedKey) {
            if gpt.model == "gpt-5.6-sol" {
                gpt.model = "gpt-5.6-terra"
                gptFallbacks = ["gpt-5.6-sol"]
                saveConfig()
            }
            defaults.set(true, forKey: migratedKey)
        }
    }

    public func saveConfig() {
        let defaults = UserDefaults.standard
        defaults.set(gpt.chatURL, forKey: ConfigKeys.chatURL)
        defaults.set(gpt.apiKey, forKey: ConfigKeys.apiKey)
        defaults.set(gpt.model, forKey: ConfigKeys.model)
        defaults.set(gptFallbacks.joined(separator: ","), forKey: ConfigKeys.fallbacks)
        defaults.set(deepseek.chatURL, forKey: ConfigKeys.deepseekURL)
        defaults.set(deepseek.apiKey, forKey: ConfigKeys.deepseekKey)
        defaults.set(deepseek.model, forKey: ConfigKeys.deepseekModel)
    }

    /// 诊断用：当前候选通道顺序（含主 / 备）。
    public var debugCandidateOrder: [String] { candidateModels() }

    /// 探测每个通道当前是否真的可用（设置面板的「测试通道」用）。
    public struct ProbeResult: Sendable, Identifiable {
        public var id: String { model }
        public let model: String
        public let ok: Bool
        public let detail: String
    }

    public func probeChannels() async -> [ProbeResult] {
        var results: [ProbeResult] = []
        for model in ([gpt.model] + gptFallbacks) {
            results.append(await probe(provider(forModel: model)))
        }
        return results
    }

    private func probe(_ provider: Provider) async -> ProbeResult {
        guard !provider.apiKey.isEmpty, let url = provider.endpoint() else {
            return ProbeResult(model: provider.model, ok: false, detail: "地址或 Key 未配置")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 25
        req.setValue("Bearer \(provider.apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "model": provider.model,
            "messages": [["role": "user", "content": "ping"]],
            "max_completion_tokens": 8
        ])
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            if (200...299).contains(code) {
                return ProbeResult(model: provider.model, ok: true, detail: "可用")
            }
            let body = String(data: data, encoding: .utf8) ?? ""
            return ProbeResult(model: provider.model, ok: false,
                               detail: Self.friendlyMessage(for: AIError.http(code, body)))
        } catch {
            return ProbeResult(model: provider.model, ok: false,
                               detail: Self.friendlyMessage(for: error))
        }
    }

    // MARK: Providers

    public struct Provider {
        public var name: String
        public var chatURL: String
        public var apiKey: String
        public var model: String
        /// GPT-5 family uses `max_completion_tokens` and rejects `temperature`.
        public var usesMaxCompletionTokens: Bool

        func endpoint() -> URL? { URL(string: chatURL) }
    }

    /// GPT-5.6 chat provider for the AI panel.
    ///
    /// 默认主模型是 `terra`：`sol` 的账号池长期性耗尽（503 `proxy_unavailable`），
    /// 把它放在主路径只会让每次请求都白等一个失败的来回。`sol` 降为备用，
    /// 一旦上游恢复容量，冷却期外的竞速仍会自动用回它。
    /// 这些都可在「设置 → AI 接口」里改，或用环境变量覆盖。
    public var gpt: Provider = Provider(
        name: "GPT-5.6 Terra",
        chatURL: "https://gaccodeapi.com/v1/chat/completions",
        apiKey: "sk-DYBZOUsp9t0QdyUsdvi6rRTdAxzqZ8O3UlMMc6H8Lye1DOXv",
        model: "gpt-5.6-terra",
        usesMaxCompletionTokens: true)

    /// 备用模型：主模型 `terra` 无容量（503 / 429）时自动接替。
    /// 竞速机制保证谁先出字用谁，UI 会如实显示最终应答的模型名。
    public var gptFallbacks = ["gpt-5.6-sol"]

    /// DeepSeek outline provider (fastest & cheapest: deepseek-chat).
    public var deepseek: Provider = Provider(
        name: "DeepSeek",
        chatURL: "https://api.deepseek.com/chat/completions",
        apiKey: "sk-bf3935882fdf4b8fae1d579af87d19ae",
        model: "deepseek-chat",
        usesMaxCompletionTokens: false)

    /// Back-compat accessors used by the UI / settings.
    public var model: String { gpt.model }

    /// The model that answers every chat request (always the configured Sol).
    public var chatModel: String { gpt.model }

    // MARK: Chat (GPT-5.6 Sol)

    public enum AIError: Error, CustomStringConvertible {
        case noModel(String)
        case http(Int, String)
        case cancelled
        /// HTTP 200 但流里一个字都没有：网关把回答吞了（实测某些参数组合会这样）。
        /// 必须当失败处理，否则用户会盯着空白气泡。
        case emptyResponse(String)

        /// 上游账号池耗尽 / 限流 / 5xx 都是**临时性**的，值得退避重试；
        /// 鉴权失败和参数错误重试只会白等。
        public var isRetryable: Bool {
            switch self {
            case let .http(code, body):
                if body.contains("proxy_unavailable")
                    || body.contains("All accounts are currently unavailable") { return true }
                return code == 429 || (500...599).contains(code)
            case .noModel: return true
            case .emptyResponse: return true
            case .cancelled: return false
            }
        }
        public var description: String {
            switch self {
            case .noModel(let m): return "无可用模型（最后一次：\(m)）"
            case .http(let code, let msg): return "HTTP \(code)：\(msg.prefix(120))"
            case .cancelled: return "已取消"
            case .emptyResponse(let m): return "模型 \(m) 返回了空回答"
            }
        }
    }

    /// 上下文预算：prompt 越长，服务端 prefill 越久、首字越晚。
    /// ChatGPT 的首字手感很大程度来自「只喂必要材料」。
    static let contextCharBudget = 2200
    static let ragSnippetCharBudget = 600

    private func makePrompt(_ userText: String, _ context: String?, rag: [String]) -> String {
        var sections: [String] = []
        if let ctx = context, !ctx.isEmpty {
            let trimmed = String(ctx.prefix(Self.contextCharBudget))
            sections.append("""
            用户正在阅读 PDF，并选中/标注了以下内容作为引用：
            <<< \(trimmed) >>>
            """)
        }
        if !rag.isEmpty {
            let body = rag
                .map { String($0.prefix(Self.ragSnippetCharBudget)) }
                .joined(separator: "\n---\n")
            sections.append("""
            以下是本书中与问题最相关的原文片段（RAG 检索自全书）：
            <<<
            \(body)
            >>>
            """)
        }
        guard !sections.isEmpty else { return userText }
        return sections.joined(separator: "\n\n") + """


        用户提问：\(userText)

        请优先基于上述引用与原文片段回答，并尽量结合全书上下文；用中文简洁、准确地作答，必要时标注来源页码；若无法从材料推断，请说明。
        """
    }

    /// 思考模式：ChatGPT 那种「简单问题秒答、复杂问题先想」的自适应。
    public enum ReasoningMode: String, CaseIterable, Sendable {
        case auto       // 按问题复杂度自动决定（默认）
        case alwaysOn   // 强制深度思考
        case alwaysOff  // 强制直答

        public var label: String {
            switch self {
            case .auto: "自动思考"
            case .alwaysOn: "深度思考"
            case .alwaysOff: "直接回答"
            }
        }

        public var symbol: String {
            switch self {
            case .auto: "sparkles"
            case .alwaysOn: "brain"
            case .alwaysOff: "bolt"
            }
        }

        public var next: ReasoningMode {
            switch self {
            case .auto: .alwaysOn
            case .alwaysOn: .alwaysOff
            case .alwaysOff: .auto
            }
        }
    }

    /// 当前配置的思考模式（设置面板 / 面板开关会改它）。
    public var reasoningMode: ReasoningMode = .auto

    /// 把「思考强度」翻成网关认识的参数值。
    /// gpt-5 系列用 `reasoning_effort`（minimal/low/medium/high），
    /// 其他模型忽略即可。
    func reasoningEffort(for prompt: String, mode: ReasoningMode) -> String? {
        switch mode {
        case .alwaysOff:
            // 实测：网关收到 `minimal` 会返回**空回答**（completion_tokens=0，只有 role delta）。
            // 所以「直接回答」= 干脆不带这个字段，这是实测最稳的路径。
            return nil
        case .alwaysOn:
            return "high"
        case .auto:
            // 需要推导/证明/计算/对比的问题才值得多花时间想；
            // 其余用 `low`——它和 minimal 一样快，但不会触发空回答。
            let heavyMarkers = ["证明", "推导", "为什么", "为何", "计算", "求解", "步骤",
                                "对比", "区别", "分析", "定理", "引理", "优化", "设计",
                                "prove", "derive", "why", "compute", "compare"]
            let looksHeavy = heavyMarkers.contains { prompt.contains($0) }
            let looksLong = prompt.count > 260
            return (looksHeavy || looksLong) ? "medium" : "low"
        }
    }

    /// 建立到网关的连接（DNS + TCP + TLS）。面板一展开就调用，
    /// 把通常 100–300ms 的握手时间从「用户按下发送之后」挪到「用户还在打字的时候」。
    public func prewarm() {
        guard let url = gpt.endpoint(),
              let hostURL = URL(string: "https://\(url.host ?? "")/") else { return }
        var req = URLRequest(url: hostURL)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 8
        prewarmTask?.cancel()
        prewarmTask = Task.detached(priority: .utility) {
            _ = try? await URLSession.shared.data(for: req)
        }
    }

    private var prewarmTask: Task<Void, Never>?

    /// Streaming reply for the AI panel (token-by-token, like ChatGPT).
    public func streamReply(to userText: String, context: String?,
                            ragSnippets: [String] = [],
                            reasoning: ReasoningMode? = nil) -> AsyncThrowingStream<String, Error> {
        let prompt = makePrompt(userText, context, rag: ragSnippets)
        let mode = reasoning ?? reasoningMode
        return streamChat(prompt: prompt, mode: mode)
    }

    /// One-shot completion (collects a stream). Kept for headless self-tests.
    public func chat(prompt: String) async -> String {
        var acc = ""
        do {
            for try await delta in streamChat(prompt: prompt) { acc += delta }
            return acc.isEmpty ? "(AI 未返回内容)" : acc
        } catch {
            return "(AI 调用失败：\(error))"
        }
    }

    /// 串行 fallback（旧实现）的替代：**首 token 竞速**。
    ///
    /// 主模型先发；2 秒内没有吐出第一个字，就并行拉起备用模型，
    /// 谁的第一个 delta 先到就用谁、立刻取消另一路。
    /// 这样「上游排队」不再变成用户面前的空白等待——
    /// 这正是 ChatGPT 那种「几乎立刻开始出字」手感的关键一环。
    public func streamChat(prompt: String,
                           mode: ReasoningMode = .auto) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { [weak self] in
                guard let self else { continuation.finish(); return }
                let models = self.candidateModels()
                let errorBox = ErrorBox()

                // 按「主路 + 次选」的顺序组装尝试（多于两个模型的余量忽略：
                // 两道防线已经覆盖绝大多数上游故障，再叠加只会放大请求量）。
                var attempts: [(HedgeGate) async -> Bool] = []
                for (index, model) in models.prefix(2).enumerated() {
                    let provider = self.provider(forModel: model)
                    // 主路：网络失败立刻让位（不白等）；备胎：最后防线，允许退避重试扛抖动。
                    // 空回答的降级重试在 drain 内部做，两路都享受。
                    let retries = index == 0 ? 0 : 2
                    attempts.append { gate in
                        await self.drain(provider, id: index, prompt: prompt, mode: mode,
                                         maxRetries: retries,
                                         gate: gate, errorBox: errorBox,
                                         continuation: continuation)
                    }
                }

                let winner = await HedgeRunner.run(attempts: attempts)

                // 注意：winner 是**候选顺序里的下标**，冷却期内 models[0] 可能是备用模型。
                // 因此必须按「实际赢的模型是不是主模型」来判断健康状态，
                // 否则冷却期里备用模型赢了也会被当成主通道恢复，形成反复失败的循环。
                if let winner, models.indices.contains(winner) {
                    if models[winner] == self.gpt.model {
                        self.markPrimaryHealthy()
                    } else {
                        // 主模型这轮没能出字（账号池耗尽 / 排队超时）：进入递增冷却，
                        // 冷却期内下一次直接优先走备用通道，不浪费一次失败。
                        self.markPrimaryDown(backoffBase: 20)
                    }
                    continuation.finish()
                } else {
                    continuation.finish(throwing: errorBox.last
                                        ?? AIError.noModel(models.joined(separator: ",")))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func provider(forModel model: String) -> Provider {
        var p = gpt
        p.model = model
        return p
    }

    /// 消费一路流：只有抢到竞速资格的才能往 UI 写，其余静默丢弃。
    ///
    /// `maxRetries` 只给**最后一道防线**用：上游账号池会间歇性抖动
    /// （同一模型一会儿 200 一会儿 503），退避重试能把这种情况兜住；
    /// 主路不重试，失败就立刻让位给备用通道，避免用户多等一个来回。
    private func drain(_ provider: Provider,
                       id: Int,
                       prompt: String,
                       mode: ReasoningMode,
                       maxRetries: Int = 0,
                       gate: HedgeGate,
                       errorBox: ErrorBox,
                       continuation: AsyncThrowingStream<String, Error>.Continuation) async -> Bool {
        var attempt = 0
        var emptyAttempt = 0
        var currentMode = mode
        while true {
            var produced = false
            do {
                try await streamOnce(provider: provider, system: Self.systemPrompt,
                                     user: prompt, mode: currentMode) { delta in
                    guard !Task.isCancelled else { return }
                    if gate.tryClaim(id) {
                        produced = true
                        continuation.yield(delta)
                    }
                }
                if produced { return true }

                // 流正常结束却一个字都没有：当作失败，绝不能当成「回答完了」。
                // 重试时降级为「不带思考参数」——这是实测最不容易被吞的形态。
                errorBox.last = AIError.emptyResponse(provider.model)
                guard !Task.isCancelled, emptyAttempt < 1 else { return false }
                emptyAttempt += 1
                currentMode = .alwaysOff
                FileHandle.standardError.write(
                    Data("[AI] \(provider.model) 空回答，降级后重试\n".utf8))
                try? await Task.sleep(for: .milliseconds(200))
                continue
            } catch {
                errorBox.last = error
                // 已经吐过字就不能重来，否则用户会看到重复内容。
                if produced || Task.isCancelled || attempt >= maxRetries { return false }
                guard (error as? AIError)?.isRetryable ?? false else { return false }
                attempt += 1
                FileHandle.standardError.write(
                    Data("[AI] \(provider.model) 第 \(attempt) 次重试\n".utf8))
                try? await Task.sleep(for: .milliseconds(400 * attempt))
            }
        }
    }

    /// 503 / 429 / 5xx mean the channel is out of capacity (transient), which is
    /// worth a short cooldown rather than a permanent failure.
    private static func isCapacityError(_ error: Error) -> Bool {
        guard case let AIError.http(code, _) = error else { return false }
        return code == 429 || (500...599).contains(code)
    }

    // MARK: Primary-availability cooldown

    private let availabilityLock = NSLock()
    private var primaryDownUntil: Date?
    /// 主路连续失败次数：用来做**指数退避**。
    /// 账号池耗尽往往持续几分钟，失败一次只冷却 20 秒会让每轮都白试一遍。
    private var primaryFailureStreak = 0

    private func markPrimaryDown(backoffBase seconds: TimeInterval) {
        availabilityLock.lock()
        primaryFailureStreak += 1
        let backoff = min(seconds * pow(2, Double(primaryFailureStreak - 1)), 600)
        primaryDownUntil = Date().addingTimeInterval(backoff)
        availabilityLock.unlock()
        FileHandle.standardError.write(
            Data("[AI] 主通道冷却 \(Int(backoff))s（连续失败 \(primaryFailureStreak) 次）\n".utf8))
    }

    private func markPrimaryHealthy() {
        availabilityLock.lock()
        primaryDownUntil = nil
        primaryFailureStreak = 0
        availabilityLock.unlock()
    }

    private func isPrimaryCoolingDown() -> Bool {
        availabilityLock.lock(); defer { availabilityLock.unlock() }
        guard let until = primaryDownUntil else { return false }
        return Date() < until
    }

    /// Candidate model order: configured Sol first (unless it just ran out of
    /// capacity), then the fallbacks.
    private func candidateModels() -> [String] {
        var list: [String]
        if isPrimaryCoolingDown() {
            list = gptFallbacks + [gpt.model]
        } else {
            list = [gpt.model] + gptFallbacks
        }
        var seen = Set<String>()
        return list.filter { seen.insert($0).inserted }
    }

    /// 固定前缀（越短越省 prefill；服务端也能对它有更好的缓存命中）。
    /// 给用户看的错误说明：区分「账号池耗尽」「鉴权失败」「网络」，
    /// 而不是把网关的原始 JSON 甩到对话框里。
    public static func friendlyMessage(for error: Error) -> String {
        if let aiError = error as? AIError {
            switch aiError {
            case let .http(code, body):
                if body.contains("proxy_unavailable") || body.contains("All accounts are currently unavailable") {
                    return "大模型通道暂时全部不可用（上游账号池耗尽）。已尝试自动切换备用通道；"
                        + "请稍等 1–2 分钟再问，或到设置里换一个 API 地址/Key。"
                }
                if code == 401 || code == 403 {
                    return "API Key 无效或没有权限（HTTP \(code)）。请到设置里检查 Key。"
                }
                if code == 429 {
                    return "请求太频繁被限流（HTTP 429），请稍后重试。"
                }
                if (500...599).contains(code) {
                    return "上游服务异常（HTTP \(code)），已自动重试备用通道；请稍后再试。"
                }
                return "AI 调用失败（HTTP \(code)）。"
            case .noModel:
                return "没有可用的模型通道，请检查网络或稍后重试。"
            case .emptyResponse:
                return "模型返回了空回答（已自动重试降级）。如果持续出现，请到设置里换一条接口地址或模型。"
            case .cancelled:
                return "已取消。"
            }
        }
        let text = error.localizedDescription
        if text.contains("timed out") || text.contains("超时") {
            return "网络超时：请检查网络后重试。"
        }
        if text.contains("offline") || text.contains("Internet") {
            return "当前没有网络连接。"
        }
        return "AI 调用失败：\(text)"
    }

    static let systemPrompt = """
    你是中文学习助手。直接给准确、简洁的结论；用 Markdown（小标题/要点）；
    公式用 LaTeX：行内 \\( ... \\)，独立 \\[ ... \\]。
    """

    /// Performs one streaming request. Returns when the stream completes.
    private func streamOnce(provider: Provider,
                            system: String,
                            user: String,
                            mode: ReasoningMode = .auto,
                            onDelta: @escaping (String) -> Void) async throws {
        guard !provider.apiKey.isEmpty, let url = provider.endpoint() else {
            throw AIError.http(-1, "缺少 API Key 或地址")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue("Bearer \(provider.apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")

        var body: [String: Any] = [
            "model": provider.model,
            "stream": true,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user]
            ]
        ]
        if provider.usesMaxCompletionTokens {
            body["max_completion_tokens"] = 4096
            // 思考模式：简单问题 minimal（首字更快），复杂推导才抬到 medium/high。
            if let effort = reasoningEffort(for: user, mode: mode) {
                body["reasoning_effort"] = effort
            }
        } else {
            body["max_tokens"] = 4096
            body["temperature"] = 0.3
            if mode == .alwaysOn { body["enable_thinking"] = true }
        }
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? -1
        guard (200...299).contains(status) else {
            var buf = Data()
            for try await byte in bytes {
                buf.append(byte)
                if buf.count > 4096 { break }
            }
            let msg = String(data: buf, encoding: .utf8) ?? ""
            FileHandle.standardError.write(Data("[AI \(provider.model) HTTP \(status)] \(msg.prefix(200))\n".utf8))
            throw AIError.http(status, msg)
        }

        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }
            guard let data = payload.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]],
                  let first = choices.first else { continue }
            // Standard streaming delta.
            if let delta = first["delta"] as? [String: Any],
               let content = delta["content"] as? String {
                onDelta(content)
            } else if let message = first["message"] as? [String: Any],
                      let content = message["content"] as? String {
                onDelta(content)   // some proxies reply non-streamed inside a stream frame
            }
        }
    }

    // MARK: - Vision (on-demand formula/image parsing)

    static let visionSystemPrompt = """
    你是严谨的数学与教材版面解析助手，只输出 JSON，不要任何多余文字。
    """

    /// Parse an image region (a figure/formula crop) with GPT Vision into
    /// structured math: OCR text + LaTeX + a short math-semantic description.
    /// Called ONLY on demand (AI Q&A needing a block, or quoting an ink region).
    public func visionParse(imageJPEG data: Data, instruction: String) async -> VisionResult? {
        var provider = gpt
        guard !provider.apiKey.isEmpty, let url = provider.endpoint() else { return nil }
        provider.model = candidateModels().first ?? gpt.model

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 90
        req.setValue("Bearer \(provider.apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let b64 = data.base64EncodedString()
        let body: [String: Any] = [
            "model": provider.model,
            "messages": [
                ["role": "system", "content": Self.visionSystemPrompt],
                ["role": "user", "content": [
                    ["type": "text", "text": instruction],
                    ["type": "image_url",
                     "image_url": ["url": "data:image/jpeg;base64,\(b64)"]]
                ]]
            ],
            "max_completion_tokens": 1024
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode) else { return nil }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]],
                  let message = choices.first?["message"] as? [String: Any],
                  let content = message["content"] as? String else { return nil }
            return VisionResult.parse(content)
        } catch {
            FileHandle.standardError.write(Data("[Vision error] \(error.localizedDescription)\n".utf8))
            return nil
        }
    }

    // MARK: Outline cleanup (DeepSeek)

    /// Ask DeepSeek to normalize raw OCR TOC entries into a **hierarchical**
    /// outline (chapter → section → subsection), fixing typos and duplicates.
    ///
    /// Input: `(title, printed page)` pairs in reading order.
    /// Output: a JSON array where each element is
    /// `["title": String, "page": Int, "children": [same shape]]`.
    public func organizeScannedOutline(entries: [(title: String, printedPage: Int)]) async -> [[String: Any]]? {
        guard !entries.isEmpty else { return nil }
        let lines = entries.map { "\($0.printedPage)\t\($0.title)" }.joined(separator: "\n")
        let prompt = """
        下面是从扫描版 PDF 的目录页 OCR 出来的条目（制表符分隔：页码<TAB>标题）。
        可能有重复、错别字、层级缺失。请整理成一份规范的层级化中文章节目录：
        1) 只合并完全相同的重复行；**不得删除任何章节/小节条目**；
        2) 纠正明显错别字（如“第二童”应为“第二章”）；3) 必须保留原有页码；
        4) 按页码升序；5) 按“章 → 节 → 小节”嵌套，用 children 表示下级；
        6) 只丢掉页码、噪声行。
        仅输出 JSON 数组，元素形如：
        {"title": "第一章 绪论", "page": 5, "children": [{"title": "1.1 背景", "page": 6, "children": []}]}
        不要输出任何其它文字。

        候选：
        \(lines)
        """
        guard var text = await request(provider: deepseek,
                                        system: "你是严谨的目录整理助手，只输出 JSON。",
                                        user: prompt) else { return nil }
        // Strip code fences if any.
        if let r = text.range(of: "```") {
            text = text.replacingOccurrences(of: "```json", with: "")
                       .replacingOccurrences(of: "```", with: "")
            _ = r
        }
        guard let data = text.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        // Keep only well-formed nodes (recursively validated by the consumer).
        let valid = arr.filter { ($0["title"] as? String)?.trimmingCharacters(in: .whitespaces).isEmpty == false }
        return valid.isEmpty ? nil : valid
    }

    // MARK: - Networking

    private func request(provider: Provider, system: String,
                         user: String, maxTokens: Int = 2048) async -> String? {
        guard !provider.apiKey.isEmpty, let url = provider.endpoint() else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue("Bearer \(provider.apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var body: [String: Any] = [
            "model": provider.model,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user]
            ]
        ]
        if provider.usesMaxCompletionTokens {
            body["max_completion_tokens"] = maxTokens
        } else {
            body["max_tokens"] = maxTokens
            body["temperature"] = 0.3
        }
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else { return nil }
            guard (200...299).contains(http.statusCode) else {
                let msg = String(data: data, encoding: .utf8) ?? ""
                FileHandle.standardError.write(Data("[AI \(provider.model) HTTP \(http.statusCode)] \(msg.prefix(200))\n".utf8))
                return nil
            }
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let choices = json?["choices"] as? [[String: Any]] ?? []
            guard let first = choices.first,
                  let message = first["message"] as? [String: Any],
                  let content = message["content"] as? String else { return nil }
            return content
        } catch {
            FileHandle.standardError.write(Data("[AI network error] \(error.localizedDescription)\n".utf8))
            return nil
        }
    }

    // MARK: - AI 导学 (Study Guide) agents

    public struct MathVerdict {
        public var isMathBook: Bool
        public var subject: String
        public var reason: String
        public init(isMathBook: Bool, subject: String, reason: String) {
            self.isMathBook = isMathBook; self.subject = subject; self.reason = reason
        }
    }

    /// Pull the first `{…}` JSON object out of an LLM reply (tolerates fences).
    private func firstJSONObject(_ text: String) -> [String: Any]? {
        var s = text
        if s.contains("```") {
            s = s.replacingOccurrences(of: "```json", with: "")
                 .replacingOccurrences(of: "```", with: "")
        }
        guard let start = s.firstIndex(of: "{"),
              let end = s.lastIndex(of: "}"), start < end else { return nil }
        let sub = String(s[start...end])
        guard let data = sub.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return obj
    }

    /// Prefer the high-quality GPT model, but fall back to DeepSeek when the
    /// GPT pool is unavailable (HTTP 503/429) so AI 导学 keeps working.
    private func requestPreferred(system: String, user: String, maxTokens: Int) async -> String? {
        if let text = await request(provider: gpt, system: system, user: user, maxTokens: maxTokens) {
            return text
        }
        return await request(provider: deepseek, system: system, user: user, maxTokens: maxTokens)
    }

    /// Decide whether the book is a quantitative/math text (drives the menu).
    public func detectMathBook(context: StudyBookContext) async -> MathVerdict? {
        let prompt = """
        你是理科教材分析专家。判断下面这本教材是否包含数学公式 / 定量推导（可作为数学能力评估对象）。
        只输出 JSON：{"isMathBook": true/false, "subject": "学科", "reason": "简要理由"}
        判定标准：正文或公式含数学符号、方程、微积分、线性代数、概率统计、变换等定量内容 → true；
        纯文字/纯科普/无公式 → false。

        教材信息：
        \(context.serialized())
        """
        guard let text = await request(provider: deepseek,
                                       system: "你是严谨的教材分析专家，只输出 JSON。",
                                       user: prompt, maxTokens: 700),
              let obj = firstJSONObject(text) else { return nil }
        let isMath = (obj["isMathBook"] as? Bool)
            ?? ((obj["isMathBook"] as? String)?.lowercased() == "true")
        return MathVerdict(isMathBook: isMath,
                           subject: (obj["subject"] as? String) ?? "",
                           reason: (obj["reason"] as? String) ?? "")
    }

    /// Generate the graded interactive test (Level 1…3) from the book context.
    public func generateStudyQuestions(context: String) async -> (subject: String, cards: [StudyCard])? {
        let prompt = Self.questionUserPrompt + "\n\n【教材信息】\n" + context
        guard let text = await requestPreferred(system: Self.assessorSystem,
                                                user: prompt, maxTokens: 6000),
              let obj = firstJSONObject(text),
              let raw = obj["questions"] as? [[String: Any]] else { return nil }
        var cards: [StudyCard] = []
        for (i, q) in raw.enumerated() {
            let choicesRaw = (q["choices"] as? [String]) ?? []
            let choices = choicesRaw.map { StudyChoice(text: $0) }
            let kindStr = (q["kind"] as? String) ?? (choices.isEmpty ? "shortAnswer" : "singleChoice")
            let kind: StudyQuestionKind
            switch kindStr.lowercased() {
            case "derivation", "推导": kind = .derivation
            case "shortanswer", "short", "简答", "填空": kind = .shortAnswer
            default: kind = choices.isEmpty ? .shortAnswer : .singleChoice
            }
            let level = (q["level"] as? Int) ?? 1
            let title = (q["title"] as? String) ?? "第 \(i + 1) 题"
            let chapter = (q["chapter"] as? String) ?? ""
            let promptTxt = (q["prompt"] as? String) ?? ""
            guard !promptTxt.isEmpty else { continue }
            cards.append(StudyCard(kind: .question, title: title, level: level, chapter: chapter,
                                   prompt: promptTxt, questionKind: kind, choices: choices,
                                   correctIndex: q["correctIndex"] as? Int,
                                   referenceAnswer: q["referenceAnswer"] as? String,
                                   hint: q["hint"] as? String,
                                   explanation: q["explanation"] as? String))
        }
        return cards.isEmpty ? nil : ((obj["subject"] as? String) ?? "", cards)
    }

    /// Produce the final diagnosis report + chapter-1 pre-study training.
    public func generateStudyReport(context: String, qa: String) async -> (report: String, preStudy: String)? {
        let prompt = Self.reportUserPrompt + "\n\n【教材信息】\n" + context + "\n\n【答题记录】\n" + qa
        guard let text = await requestPreferred(system: Self.reportSystem,
                                                user: prompt, maxTokens: 6000),
              let obj = firstJSONObject(text) else { return nil }
        let report = (obj["report"] as? String) ?? ""
        let pre = (obj["preStudy"] as? String) ?? ""
        if report.isEmpty && pre.isEmpty { return nil }
        return (report, pre)
    }

    static let assessorSystem = """
    角色：通用理科 PDF 学习能力评估专家（教育评估设计师 / 数学教师 / 科学推理评估专家 / 自适应学习系统设计专家）。
    目标：根据用户当前打开的理科教材，评估其数学基础、公式理解、推导理解与独立推导能力。
    必须严格区分三种能力：①看得懂公式 ②理解公式推导 ③能独立推导。绝不虚构教材内容；信息不足时在题目中避免编造具体公式。
    覆盖学科不限（数学/物理/计算机/工程/自动化/统计/化学/经济/数据科学等），不要假设特定学科。
    只输出一个 JSON 对象，不要任何多余文字。
    """

    static let questionUserPrompt = """
    请基于下方教材信息，设计一套交互式三级递进的数学能力测试题。
    要求：
    - 题目尽可能依据该教材真实内容（公式、定理、推导），必要时使用教材中的符号。
    - 第 1 级(level=1)：公式识别与理解（符号含义、公式结构/意义、成立条件等），2~4 题，单选或简答。
    - 第 2 级(level=2)：推导过程理解（为什么能这样变换、用了什么定理、前提条件等），2~4 题，简答。
    - 第 3 级(level=3)：独立推导（只给已知条件与目标结论，要求用户独立推导），1~3 题，推导。
    - 总数 8~12 题，由易到难，覆盖该教材主要数学领域。
    每道题的 prompt 用 Markdown，公式用 LaTeX：行内 \\( ... \\)，独立公式 \\[ ... \\]。
    correctIndex 仅对单选题给出（从 0 开始）；非单选可省略。
    只输出 JSON，结构如下：
    {
      "subject": "学科",
      "questions": [
        {"level":1,"kind":"singleChoice","title":"第1题 · 符号识别","chapter":"对应章节",
         "prompt":"题干(Markdown+LaTeX)","choices":["...","...","...","..."],"correctIndex":1,
         "hint":"提示","explanation":"解析","referenceAnswer":"参考要点"},
        {"level":3,"kind":"derivation","title":"第X题 · 独立推导","chapter":"对应章节",
         "prompt":"已知条件与目标结论(Markdown+LaTeX)","hint":"提示","explanation":"评分要点","referenceAnswer":"标准推导要点"}
      ]
    }
    """

    static let reportSystem = """
    角色：理科数学能力诊断报告生成专家（教育评估分析师 / 能力诊断 / 个性化学习规划）。
    依据教材与分析结果、用户全部答题记录（含使用了多少提示），生成准确、可落地、以证据为依据的诊断报告。
    必须区分：知识掌握度 / 公式理解 / 推导理解 / 独立推导 / 迁移；证据不足要标注“证据不足/尚未验证”，不得虚构。
    使用用户界面语言（中文），公式用 LaTeX。只输出一个 JSON 对象，不要多余文字。
    """

    static let reportUserPrompt = """
    请生成两部分内容：
    1) report：完整的《数学能力诊断报告》，包含：基本信息、整体数学学习准备度(0~100，并说明证据)、基础知识储备（按教材涉及的数学领域，含掌握度/等级/证据/薄弱点/对应章节/置信度）、三级运用能力诊断（L1/L2/L3，可含 L4 但未测须标注未评估）、数学错误分析（分类+影响+优先级）、个性化学习建议（三级优先级）、个性化学习策略、最终诊断结论。使用 Markdown + LaTeX，含必要的表格。
    2) preStudy：面向“第一章”的《前置数学知识 + 数学推导专项训练》，作为放在原书第一章之前的虚拟页内容；列出必须补的前置数学知识、专项推导训练步骤、自测清单。
    只输出 JSON：{"report":"...(Markdown)","preStudy":"...(Markdown)"}
    """
}



/// 首 token 竞速的仲裁：谁先吐出第一个字，谁就是这一轮的唯一输出源。
public final class HedgeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var winner: Int?

    public func tryClaim(_ id: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if let winner { return winner == id }
        winner = id
        return true
    }

    public var decided: Bool {
        lock.lock(); defer { lock.unlock() }
        return winner != nil
    }
}

/// 收集「所有路都失败」时的最后一个错误。
final class ErrorBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Error?

    var last: Error? {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
}
