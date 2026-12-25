import Foundation
import UIKit
import AuthenticationServices
import GoogleSignIn

enum GoogleWebOAuthResult: Sendable {
    case callback(URL)
    case cancelled
    case failed(String)
}

private final class WebAuthContinuationGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<GoogleWebOAuthResult, Never>?

    init(_ continuation: CheckedContinuation<GoogleWebOAuthResult, Never>) {
        self.continuation = continuation
    }

    func resumeOnce(_ result: GoogleWebOAuthResult) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        guard let cont else { return }
        Task { @MainActor in
            GoogleSignInService.clearActiveSessionReferences()
        }
        cont.resume(returning: result)
    }
}

@MainActor
private final class WebAuthPresentationAnchorProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let activeWindow = scenes
            .first(where: { $0.activationState == .foregroundActive })?
            .windows
            .first(where: { $0.isKeyWindow }) {
            return activeWindow
        }
        if let anyWindow = scenes.flatMap(\.windows).first {
            return anyWindow
        }
        return ASPresentationAnchor()
    }
}

/// Google Sign-In bridge (`LOCK-216` parity with Android `UniversalLoginScreen.kt`):
///  - Uses native `GIDSignIn` when a real numeric Google Cloud iOS OAuth client ID (`^\d+-...`) is configured.
///  - Seamlessly launches an in-app `ASWebAuthenticationSession` (`callbackURLScheme: "lipslay"`,
///    `prefersEphemeralWebBrowserSession = false`) when `Info.plist` carries a non-numeric placeholder,
///    so 1-Tap Google Sign-In & Sign-Up always complete inside the app without opening external Safari.
final class GoogleSignInService {

    /// Web/server client ID used as the optional server-audience.
    static let serverClientID = "474000885772-u9h7m6954j9ebi8bb3bmtp9nv6hqi5en.apps.googleusercontent.com"

    @MainActor
    private static var activeWebSession: ASWebAuthenticationSession?
    @MainActor
    private static var activeAnchorProvider: WebAuthPresentationAnchorProvider?

    /// Strictly requires a real Google Cloud numeric project prefix (`<digits>-<hash>.apps.googleusercontent.com`)
    /// so placeholder values like `lipslay-ios-customer.apps.googleusercontent.com` route cleanly to in-app Web OAuth.
    static var hasValidIOSClientID: Bool {
        let id = AppConfig.googleIOSClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, id != "LIPSLAY_IOS_GOOGLE_CLIENT_ID" else { return false }
        return id.range(
            of: #"^\d+-[A-Za-z0-9._-]+\.apps\.googleusercontent\.com$"#,
            options: .regularExpression
        ) != nil
    }

    static func configure() {
        guard hasValidIOSClientID else { return }
        let config = GIDConfiguration(
            clientID: AppConfig.googleIOSClientID,
            serverClientID: serverClientID
        )
        GIDSignIn.sharedInstance.configuration = config
    }

    /// Presents native Google Sign-In and returns the ID token to exchange with `POST /customerGoogleLogin`.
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

    /// Presents an in-app `ASWebAuthenticationSession` for `https://lipslay.ae/auth/google/redirect`
    /// while sharing Safari Google cookies (`prefersEphemeralWebBrowserSession = false`).
    @MainActor
    static func startInAppWebOAuthSession(url: URL, callbackScheme: String = "lipslay") async -> GoogleWebOAuthResult {
        cancelActiveWebOAuthSession()
        let anchorProvider = WebAuthPresentationAnchorProvider()
        activeAnchorProvider = anchorProvider

        return await withCheckedContinuation { continuation in
            let gate = WebAuthContinuationGate(continuation)

            let session = ASWebAuthenticationSession(
                url: url,
                callbackURLScheme: callbackScheme
            ) { callbackURL, error in
                if let callbackURL {
                    gate.resumeOnce(.callback(callbackURL))
                    return
                }
                if let nsErr = error as? NSError,
                   nsErr.domain == ASWebAuthenticationSessionErrorDomain,
                   nsErr.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                    gate.resumeOnce(.cancelled)
                    return
                }
                gate.resumeOnce(.failed(error?.localizedDescription ?? "Google Sign-In could not be completed."))
            }
            session.presentationContextProvider = anchorProvider
            session.prefersEphemeralWebBrowserSession = false
            activeWebSession = session
            if !session.start() {
                gate.resumeOnce(.failed("Unable to present Google Sign-In sheet."))
            }
        }
    }

    @MainActor
    fileprivate static func clearActiveSessionReferences() {
        activeWebSession = nil
        activeAnchorProvider = nil
    }

    @MainActor
    static func cancelActiveWebOAuthSession() {
        activeWebSession?.cancel()
        activeWebSession = nil
        activeAnchorProvider = nil
    }

    static func signOut() {
        if hasValidIOSClientID {
            GIDSignIn.sharedInstance.signOut()
        }
    }
}
