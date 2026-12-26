import Foundation

extension ModelProvider {
    var isSubscription: Bool { quotaRoute != nil }

    // M Plan has its own keys and a narrower catalogue than the metered API.
    static let miniMaxPlanModels = ["MiniMax-M4", "MiniMax-M3.1-Flash", "DeepSeek-Flash"]

    var quotaRoute: String? {
        switch self {
        case .miniMaxPlan: return "backend/account/token_plan/remains_percent"
        case .openCodeGo: return "v1/usage"
        case .nanoGPT: return "subscription/v1/usage"
        case .synthetic: return "v2/quotas"
        case .ollamaCloud: return "api/balance"
        default: return nil
        }
    }

    var modelsRoute: String {
        switch self {
        case .openCodeGo: return "v1/models"
        case .nanoGPT: return "subscription/v1/models"
        case .synthetic: return "openai/v1/models"
        case .ollamaCloud: return "v1/models"
        default: return "models"
        }
    }

    var chatRoute: String {
        switch self {
        case .openCodeGo, .synthetic: return "openai/v1/chat/completions"
        case .miniMaxPlan, .nanoGPT, .ollamaCloud: return "v1/chat/completions"
        default: return "chat/completions"
        }
    }

    var planNote: String {
        switch self {
        case .miniMaxPlan:
            return "Нужен ключ M Plan для личной интерактивной работы. Чтобы не расходовать дополнительные Credits, отключите их автоматическое использование в MiniMax."
        case .openCodeGo:
            return "Go, Go Plus и Go Teams. Перед каждым вызовом проверяются три лимита. Для исключения доплат выключите Use balance в OpenCode. Сервис ориентирован на агентов для программирования."
        case .nanoGPT:
            return "Для личного использования. Укажите ключ Pro в режиме Subscription only. Ключи с доступом к денежному балансу не принимаются."
        case .synthetic:
            return "Доступны модели Always-On. Проверьте лимиты подписки и отключите Usage fallback в Synthetic."
        case .ollamaCloud:
            return "Облачный план Pro, Max или Team. Проверяется включённый остаток. Ограничьте дополнительные расходы в Ollama. Для работы на Mac выберите отдельный вариант Ollama."
        default: return ""
        }
    }

    func includesChatModel(_ row: [String: Any]) -> Bool {
        switch self {
        case .openCodeGo:
            return row["type"] as? String == "chat"
        case .synthetic:
            return row["always_on"] as? Bool == true &&
                (row["output_modalities"] as? [String])?.contains("text") == true &&
                (row["id"] as? String)?.hasPrefix("infinite:") == false
        default: return true
        }
    }
}

struct PlanQuota: Equatable, Sendable {
    var summary: String
    var blocked: String?

    func requireAvailable() throws {
        if let blocked { throw NetworkFailure.decoding(blocked) }
    }

    // The same word "usage" can refer to a used percentage, remaining
    // percentage, credits included in the plan, or number of requests.
    static func decode(_ dict: [String: Any], provider: ModelProvider, model: String) throws -> Self {
        let error = NetworkFailure.decoding("Не удалось проверить лимиты \(provider.title). Генерация остановлена.")
        let exhausted = "\(provider.title) · квота исчерпана. Проверьте лимиты в настройках."
        switch provider {
        case .miniMaxPlan:
            guard (dict["base_resp"] as? [String: Any])?["status_code"] as? Int == 0,
                  let pool = (dict["model_remains"] as? [[String: Any]])?.first(where: { $0["model_name"] as? String == "general" }),
                  let week = pool["current_weekly_status"] as? Int, [1, 2, 3].contains(week),
                  let interval = pool["current_interval_status"] as? Int, [1, 2, 3].contains(interval) else { throw error }
            func meter(_ key: String, _ status: Int) throws -> String {
                if status == 3 { return "без лимита" }
                guard let value = pool[key] as? String, value.hasSuffix("%"),
                      let percent = Double(value.dropLast()), percent.isFinite, percent >= 0 else { throw error }
                return "\(percent.formatted())%"
            }
            let weekly = try meter("current_weekly_used_percent", week)
            let short = model == "MiniMax-M3.1-Flash"
            let extra = short ? " · 5 ч " + (try meter("current_interval_used_percent", interval)) : ""
            return Self(summary: "Использовано · неделя " + weekly + extra,
                        blocked: week == 2 || (short && interval == 2) ? exhausted : nil)
        case .openCodeGo:
            guard let meters = dict["usage"] as? [String: [String: Any]] else { throw error }
            var details: [String] = []
            var limited = false
            for (id, name) in [("rolling", "5 ч"), ("weekly", "неделя"), ("monthly", "месяц")] {
                guard let value = meters[id], let percent = value["percent"] as? Int, (0...100).contains(percent),
                      let status = value["status"] as? String, ["ok", "rate-limited"].contains(status) else { throw error }
                let reached = status == "rate-limited" || percent >= 100
                var detail = "\(name) \(percent)%"
                if reached, let reset = value["resetsAt"] as? String {
                    let format = ISO8601DateFormatter()
                    format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                    if let date = format.date(from: reset) ?? ISO8601DateFormatter().date(from: reset) {
                        detail += " до " + date.formatted(date: .numeric, time: .shortened)
                    }
                }
                details.append(detail)
                limited = limited || reached
            }
            return Self(summary: "Использовано · " + details.joined(separator: " · "), blocked: limited ? exhausted : nil)
        case .synthetic:
            guard let plan = dict["subscription"] as? [String: Any],
                  let limit = plan["limit"] as? Double, limit > 0,
                  let used = plan["requests"] as? Double, used >= 0 else { throw error }
            return Self(summary: "Использовано · \(used.formatted()) из \(limit.formatted()) по плану", blocked: used >= limit ? exhausted : nil)
        case .nanoGPT:
            guard let routing = dict["routing"] as? [String: Any] else { throw error }
            guard routing["paidSpendPolicyAllowsBalance"] as? Bool == false else {
                return Self(summary: "Не подтверждён режим Subscription only", blocked: "Для NanoGPT выберите ключ Subscription only без оплаты с баланса.")
            }
            guard dict["active"] as? Bool == true, routing["recommendedMode"] as? String == "subscription",
                  routing["subscriptionQuotaAvailable"] as? Bool == true else {
                return Self(summary: "Нет доступной квоты", blocked: "NanoGPT не подтвердил действующую подписку с доступной квотой.")
            }
            var details: [String] = []
            for (id, name) in [("dailyInputTokens", "день"), ("weeklyInputTokens", "неделя"), ("tokens", "период")] {
                guard let meter = dict[id] as? [String: Any] else { continue }
                guard meter["degraded"] as? Bool != true, let count = meter["remaining"] as? Int else { throw error }
                guard count > 0 else { return Self(summary: "Лимит исчерпан · " + name, blocked: exhausted) }
                details.append("\(name) \(count.formatted())")
            }
            return Self(summary: details.isEmpty ? "Квота доступна" : "Осталось токенов · " + details.joined(separator: " · "))
        case .ollamaCloud:
            guard let included = dict["included"] as? [String: Any] else { throw error }
            if let balance = included["balance_usd"] as? Double, let total = included["allowance_usd"] as? Double, total > 0 {
                return Self(summary: "Осталось кредитов · \(DisplayValue.price(max(0, balance))) из \(DisplayValue.price(total))", blocked: balance <= 0 ? exhausted : nil)
            }
            guard let session = (included["session"] as? [String: Any])?["remaining_percent"] as? Double,
                  let week = (included["weekly"] as? [String: Any])?["remaining_percent"] as? Double,
                  (0...100).contains(session), (0...100).contains(week) else { throw error }
            return Self(summary: "Осталось · сеанс \(session.formatted())% · неделя \(week.formatted())%", blocked: min(session, week) <= 0 ? exhausted : nil)
        default: throw error
        }
    }
}
