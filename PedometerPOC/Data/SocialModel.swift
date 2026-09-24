import Foundation
import Observation
import Supabase
import AuthenticationServices
import CryptoKit
import UIKit
import ImageIO

struct Profile: Codable, Sendable {
    let id: UUID
    var display_name: String
    var avatar_path: String?
}
struct RemoteSettings: Codable, Sendable {
    let home_timezone: String
    let daily_goal: Int
}
struct SetupProfile: Encodable { let p_name: String; let p_timezone: String; let p_goal: Int; let p_consent: String }
struct AvatarParams: Encodable { let p_path: String? }

@MainActor @Observable final class SocialModel {
    let client: SupabaseClient?
    var groups: [WalkingGroup] = []
    var groupRepository: GroupRepository? {
        guard let client, let userID else { return nil }
        return GroupRepository(backend: ScopedBackend(sessionClient: client, owner: userID))
    }
    var userID: UUID?
    var profile: Profile?
    var avatar: Data?
    var error: String?
    var busy = false
    var profileFetchedAt: Date?
    var configurationMessage: String?
    private var nonce: String?

    init(isDemo: Bool) {
        #if DEMO
        client = nil
        configurationMessage = "Demo is isolated. Synthetic measurements cannot be uploaded."
        #else
        let info = Bundle.main.infoDictionary ?? [:]
        if !isDemo, let raw = info["SUPABASE_URL"] as? String, let url = URL(string: raw), url.scheme == "https", url.host != nil,
           let key = info["SUPABASE_PUBLISHABLE_KEY"] as? String, !key.isEmpty, !key.contains("$(") {
            client = SupabaseClient(supabaseURL: url, supabaseKey: key, options: .init(auth: .init(storage: SecureStore(), emitLocalSessionAsInitialSession: true)))
        } else {
            client = nil
            configurationMessage = "Cloud is not configured. Add your Supabase URL and publishable key to Config/Local.xcconfig and rebuild. Personal tracking still works."
        }
        #endif
    }
    func authorizedClient() async throws -> SupabaseClient {
        guard let client, let userID else { throw SensorFailure(message: "Sign in required.") }
        return try await ScopedBackend(sessionClient: client, owner: userID).client()
    }
    func prepareApple(_ request: ASAuthorizationAppleIDRequest) {
        nonce = nil
        do {
            let nonce = try SecureStore.randomToken()
            self.nonce = nonce
            request.requestedScopes = [.fullName]
            request.nonce = SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
        } catch { self.error = error.localizedDescription }
    }
    func signIn(_ authorization: ASAuthorization) async throws -> UUID {
        guard let client, let nonce,
              let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let tokenData = credential.identityToken, let token = String(data: tokenData, encoding: .utf8) else {
            throw SensorFailure(message: "Apple did not return a usable sign-in credential.")
        }
        self.nonce = nil
        let session = try await client.auth.signInWithIdToken(credentials: .init(provider: .apple, idToken: token, nonce: nonce))
        userID = session.user.id
        return session.user.id
    }
    func restore() async -> UUID? {
        guard let client else { return nil }
        // A cached identity scopes offline local data; privileged requests still require a valid server token.
        userID = client.auth.currentUser?.id
        return userID
    }
    func downloadAvatar(_ path: String) async throws -> Data {
        let client = try await authorizedClient()
        return try AvatarProcessor.prepare(await client.storage.from("avatars").download(path: path))
    }
    func loadSettings() async throws -> RemoteSettings? {
        guard let userID else { return nil }
        let client = try await authorizedClient()
        let values: [RemoteSettings] = try await client.from("user_settings").select("home_timezone,daily_goal").eq("user_id", value: userID).execute().value
        return values.first
    }
    func loadProfile() async throws {
        guard client != nil, let userID else { return }
        let captured = userID
        let client = try await authorizedClient()
        let fetched: [Profile] = try await client.from("profiles").select().eq("id", value: userID).execute().value
        guard self.userID == captured else { return }
        profile = fetched.first; profileFetchedAt = Date(); avatar = nil
        if let path = profile?.avatar_path {
            let data = try AvatarProcessor.prepare(await client.storage.from("avatars").download(path: path))
            guard self.userID == captured else { return }
            avatar = data
        }
    }
    func saveProfile(name: String, settings: PersonalSettings, consent: Bool) async throws {
        guard client != nil, let captured = userID, consent else { throw SensorFailure(message: "Cloud sharing consent is required.") }
        let client = try await authorizedClient()
        let value: Profile = try await client.rpc("setup_profile", params: SetupProfile(p_name: name, p_timezone: settings.timezone, p_goal: settings.goal, p_consent: "2026-09-24")).execute().value
        guard userID == captured else { return }
        profile = value; profileFetchedAt = Date()
    }
    func uploadAvatar(_ raw: Data) async throws {
        guard client != nil, let captured = userID else { return }
        let client = try await authorizedClient()
        let data = try AvatarProcessor.prepare(raw)
        let path = "\(captured.uuidString.lowercased())/\(UUID().uuidString.lowercased()).jpg"
        let old = profile?.avatar_path
        try await client.storage.from("avatars").upload(path, data: data, options: FileOptions(contentType: "image/jpeg", upsert: false))
        guard userID == captured else { return }
        do { try await client.rpc("set_avatar", params: AvatarParams(p_path: path)).execute() }
        catch { try? await client.storage.from("avatars").remove(paths: [path]); throw error }
        guard userID == captured else { return }
        profile?.avatar_path = path; avatar = data
        if let old { try await client.storage.from("avatars").remove(paths: [old]) }
    }
    func removeAvatar() async throws {
        guard client != nil, let captured = userID else { return }
        let client = try await authorizedClient()
        let old = profile?.avatar_path
        try await client.rpc("set_avatar", params: AvatarParams(p_path: nil)).execute()
        guard userID == captured else { return }
        avatar = nil; profile?.avatar_path = nil
        if let old { try await client.storage.from("avatars").remove(paths: [old]) }
    }
    func loadGroups() async {
        guard let captured = userID, let groupRepository else { groups = []; return }
        do { let result = try await groupRepository.groups(); guard userID == captured else { return }; groups = result; error = nil }
        catch { self.error = error.localizedDescription }
    }
    func signOut() async throws {
        guard let client else { return }
        defer { groups = []; userID = nil; profile = nil; avatar = nil; profileFetchedAt = nil }
        // SDK removes the local secure session before its optional network logout.
        do { try await client.auth.signOut(scope: .local) }
        catch { self.error = "Signed out on this phone. Server logout could not be reached." }
    }
}

@MainActor enum AvatarProcessor {
    static func prepare(_ data: Data) throws -> Data {
        guard data.count <= 20 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 1024,
                kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary) else { throw SensorFailure(message: "Choose a valid photo smaller than 20 MB.") }
        let image = UIImage(cgImage: cg)
        let size = CGSize(width: 512, height: 512)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let clean = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.systemBackground.setFill(); context.fill(CGRect(origin: .zero, size: size))
            let scale = max(512 / image.size.width, 512 / image.size.height)
            let width = image.size.width * scale, height = image.size.height * scale
            image.draw(in: CGRect(x: (512 - width) / 2, y: (512 - height) / 2, width: width, height: height))
        }
        guard let encoded = clean.jpegData(compressionQuality: 0.82), encoded.count <= 1048576 else {
            throw SensorFailure(message: "Photo could not be resized below 1 MB.")
        }
        return encoded
    }
}
