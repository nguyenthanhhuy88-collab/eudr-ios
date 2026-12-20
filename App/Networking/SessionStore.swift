import Foundation
import SwiftUI

/// App-wide auth state. Owns login/logout and reacts to session expiry.
@MainActor
final class SessionStore: ObservableObject {
    @Published var isLoggedIn = false
    @Published var isBusy = false
    @Published var errorMessage: String?

    private let api = APIClient.shared

    init() {
        api.onSessionExpired = { [weak self] in
            Task { @MainActor in
                self?.isLoggedIn = false
            }
        }
        // If cookies from a previous run exist, assume logged in; the first
        // API call will silently re-login (Keychain) or bounce to Login.
        isLoggedIn = api.hasSessionCookie && Keychain.load() != nil
    }

    func login(email: String, password: String) async {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            try await api.login(email: email, password: password)
            Keychain.save(email: email, password: password)
            isLoggedIn = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func logout() {
        api.logout()
        isLoggedIn = false
    }
}
