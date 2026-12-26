import Foundation

/// Only the routing table and public model metadata belong in defaults.
struct ModelConfiguration: Codable, Equatable {
    static let preference = "modelConfiguration.v1"
    var profiles = [ModelProfile.legacyXAI]
    var primaryID = ModelProfile.legacyXAI.id
    var overrides: [AgentRole: UUID] = [:]

    // Enabling X is independent of the role assignments and never inferred from a saved API key.
    var xSearchID: UUID? = nil
    var xProfile: ModelProfile? {
        profiles.first { $0.id == xSearchID && $0.provider == .xai }
    }

    var primary: ModelProfile {
        profiles.first { $0.id == primaryID } ?? profiles.first ?? .legacyXAI
    }

    var valid: Bool {
        let ids = Set(profiles.map(\.id))
        return ids.count == profiles.count && ids.contains(primaryID) && overrides.values.allSatisfy(ids.contains)
    }

    var resolved: [AgentRole: ModelProfile] {
        overrides.compactMapValues { id in profiles.first { $0.id == id } }
    }

    func selected(for roles: [AgentRole]) -> [ModelProfile] {
        var used: Set<UUID> = []
        let routes = resolved
        let fallback = primary
        return roles.map { routes[$0] ?? fallback }.filter { used.insert($0.id).inserted }
    }

    func label(for roles: [AgentRole]) -> String {
        selected(for: roles).map(\.displayName).joined(separator: ", ")
    }

    // Workload reference only. The provider reports actual usage after each call.
    func estimate(for roles: [AgentRole]) -> Double? {
        let routes = resolved
        let fallback = primary
        var total: Double = 0
        for role in roles {
            guard let cost = (routes[role] ?? fallback).estimate(input: 3000, output: 1000),
                  cost.isFinite, cost >= 0 else { return nil }
            total += cost
        }
        return total
    }

    func priceLabel(for roles: [AgentRole]) -> String {
        let profiles = selected(for: roles)
        let paid = estimate(for: roles)
        if profiles.contains(where: { $0.provider.isSubscription }) {
            return paid == 0 ? "По подписке" : "Подписка + ≈ " + DisplayValue.price(paid)
        }
        return "≈ " + DisplayValue.price(paid)
    }

    mutating func upsert(_ profile: ModelProfile, makePrimary: Bool) {
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) { profiles[index] = profile }
        else { profiles.append(profile) }
        if makePrimary { primaryID = profile.id }
    }

    mutating func remove(_ id: UUID) {
        guard profiles.count > 1 else { return }
        if xSearchID == id { xSearchID = nil }
        profiles.removeAll { $0.id == id }
        overrides = overrides.filter { $0.value != id }
        if primaryID == id, let first = profiles.first { primaryID = first.id }
    }
}

extension ModelProfile {
    var priceLabel: String {
        provider.isSubscription ? "По подписке" : "≈ " + DisplayValue.price(estimate(input: 3000, output: 1000))
    }

    var displayName: String { provider.title + " · " + model }
}

extension DisplayValue {
    static func price(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0 else { return "Укажите тариф" }
        if value == 0 { return "$0.00" }
        if value < 0.0001 { return "< $0.0001" }
        return String(format: value < 1 ? "$%.4f" : "$%.2f", value)
    }
}
