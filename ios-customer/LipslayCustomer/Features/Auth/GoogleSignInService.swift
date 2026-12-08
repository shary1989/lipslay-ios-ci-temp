import Foundation
import UIKit
import GoogleSignIn

/// Google Sign-In bridge (parity with the Android `LoginScreen.kt` Google flow).
final class GoogleSignInService {

    /// Web/server client ID used as the optional server-audience.
    static let serverClientID = "474000885772-u9h7m6954j9ebi8bb3bmtp9nv6hqi5en.apps.googleusercontent.com"

    static var hasValidIOSClientID: Bool {
        let id = AppConfig.googleIOSClientID
        return !id.isEmpty && id != "LIPSLAY_IOS_GOOGLE_CLIENT_ID" && id.contains(".apps.googleusercontent.com")
    }

    static func configure() {
        guard hasValidIOSClientID else { return }
        let config = GIDConfiguration(
            clientID: AppConfig.googleIOSClientID,
            serverClientID: serverClientID
        )
        GIDSignIn.sharedInstance.configuration = config
    }

    /// Presents Google Sign-In and returns the ID token to exchange with
    /// `POST /customerGoogleLogin`.
    @MainActor
    static func signIn(presenting viewController: UIViewController) async throws -> String {
        guard hasValidIOSClientID else {
            throw ApiError(message: "Use Web Google Sign-In fallback", code: 400)
        }
        return try await withCheckedThrowingContinuation { continuation in
            GIDSignIn.sharedInstance.signIn(withPresenting: viewController) { result, error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else if let token = result?.user.idToken?.tokenString {
                    continuation.resume(returning: token)
                } else {
                    continuation.resume(throwing: ApiError(message: "Google Sign-In failed. Please try again.", code: 0))
                }
            }
        }
    }

    static func signOut() {
        GIDSignIn.sharedInstance.signOut()
    }
}
