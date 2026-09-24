import Foundation
import Supabase

struct WalkingGroup: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let name: String
    let timezone: String
    let owner_id: UUID
    let created_at: Date
    let membership_id: UUID
    let eligible_from: String
}
struct GroupMember: Decodable, Identifiable, Sendable {
    let id: UUID
    let user_id: UUID
    let role: String
    let display_name: String
    let avatar_path: String?
}
struct InvitePreview: Decodable, Sendable {
    let id: UUID?
    let name: String?
    let timezone: String?
    let error: String?
}
struct JoinResult: Decodable { let id: UUID?; let error: String? }

@MainActor struct GroupRepository {
    let backend: ScopedBackend
    func groups() async throws -> [WalkingGroup] {
        let client = try await backend.client()
        return try await client.rpc("get_my_groups").execute().value
    }
    func create(name: String) async throws -> UUID {
        let client = try await backend.client()
        return try await client.rpc("create_group", params: ["p_name": name, "p_consent": "2026-09-24"]).execute().value
    }
    func preview(code: String) async throws -> InvitePreview {
        let client = try await backend.client()
        let result: InvitePreview = try await client.rpc("preview_invite", params: ["p_code": code]).execute().value
        if let error = result.error { throw SensorFailure(message: error) }; return result
    }
    func join(code: String) async throws {
        let client = try await backend.client()
        let result: JoinResult = try await client.rpc("join_group", params: ["p_code": code, "p_consent": "2026-09-24"]).execute().value
        if let error = result.error { throw SensorFailure(message: error) }
    }
    func invite(group: UUID) async throws -> String {
        let client = try await backend.client()
        return try await client.rpc("create_or_rotate_invite", params: ["p_group_id": group.uuidString]).execute().value
    }
    func members(group: UUID) async throws -> [GroupMember] {
        let client = try await backend.client()
        return try await client.rpc("get_group_members", params: ["p_group_id": group.uuidString]).execute().value
    }
    func leaderboard(group: UUID, period: String) async throws -> [LeaderboardRow] {
        let client = try await backend.client()
        return try await client.rpc("get_group_leaderboard", params: ["p_group_id": group.uuidString, "p_period": period]).execute().value
    }
    func action(_ action: String, group: UUID, extra: [String: String] = [:]) async throws {
        let client = try await backend.client()
        var params = extra; params["p_group_id"] = group.uuidString
        try await client.rpc(action, params: params).execute()
    }
}
