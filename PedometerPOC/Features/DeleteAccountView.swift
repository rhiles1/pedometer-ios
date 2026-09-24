import SwiftUI
import AuthenticationServices

struct DeleteAccountView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmation = ""
    @State private var eraseLocal = true
    @State private var busy = false
    @State private var error: String?
    @State private var exportURL: URL?
    var body: some View {
        NavigationStack {
            Form {
                Section("Permanent account deletion") {
                    Text("This deletes your profile, photo, private settings, memberships, and uploaded steps. Groups you own are deleted for every member. Apple sign-in authorization is revoked.")
                    Toggle("Also erase this account's local history", isOn: $eraseLocal)
                    Text("If you keep local records, they remain hidden under this deleted account's identity; they will not appear in guest mode or another account. Export a copy first if you want to use it later.").font(.footnote)
                    Button("Prepare a local history export") {
                        do { exportURL = try model.exportHistory() } catch { self.error = error.localizedDescription }
                    }
                    if let exportURL { ShareLink("Save history CSV", item: exportURL) }
                    TextField("Type DELETE to confirm", text: $confirmation).textInputAutocapitalization(.characters).autocorrectionDisabled()
                    Text("Confirm with Apple to delete. If interrupted, a durable server job retries cleanup. No deletion is reported complete until Auth and stored data have been removed.").font(.footnote)
                    SignInWithAppleButton(.continue, onRequest: { model.social.prepareApple($0) }, onCompletion: { result in
                        busy = true; error = nil
                        Task {
                            defer { busy = false }
                            do {
                                let authorization = try result.get()
                                guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                                      let data = credential.authorizationCode, let code = String(data: data, encoding: .utf8) else { throw SensorFailure(message: "Apple did not return a deletion authorization code.") }
                                try await model.deleteAccount(authorizationCode: code, eraseLocal: eraseLocal)
                                dismiss()
                            } catch { self.error = error.localizedDescription }
                        }
                    }).frame(height: 46).disabled(confirmation != "DELETE" || busy)
                }
                if busy { ProgressView("Deleting…") }
                if let error { Text(error).foregroundStyle(.red) }
            }.navigationTitle("Delete account").toolbar { Button("Cancel") { dismiss() }.disabled(busy) }
        }
    }
}
