import Foundation
import Supabase

/// Network operations pin their bearer token to the initiating account. A later
/// sign-in cannot retarget an already queued write to another account.
struct ScopedBackend: Sendable {
    let sessionClient: SupabaseClient
    let owner: UUID
    func client() async throws -> SupabaseClient {
        let session = try await sessionClient.auth.session
        guard session.user.id == owner else { throw CancellationError() }
        let info = Bundle.main.infoDictionary ?? [:]
        guard let raw = info["SUPABASE_URL"] as? String, let url = URL(string: raw),
              let key = info["SUPABASE_PUBLISHABLE_KEY"] as? String else { throw SensorFailure(message: "Backend configuration missing.") }
        let token = session.accessToken
        return SupabaseClient(supabaseURL: url, supabaseKey: key, options: .init(auth: .init(storage: EphemeralAuthStorage(), accessToken: { token })))
    }
}
private struct EphemeralAuthStorage: AuthLocalStorage {
    func store(key: String, value: Data) throws {}
    func retrieve(key: String) throws -> Data? { nil }
    func remove(key: String) throws {}
}
