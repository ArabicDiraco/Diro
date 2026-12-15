#if canImport(SwiftUI) && canImport(AuthenticationServices) && canImport(Combine)
import SwiftUI

/// The "Sign in with DIRACO" button. Calls `auth.signIn()`; errors other than cancelling go to `onError`.
///
/// ```swift
/// DiracoSignInButton(auth: auth) { error in self.error = error }
/// ```
public struct DiracoSignInButton: View {
    @ObservedObject private var auth: DiracoAuth
    private let onError: (DiracoAuthError) -> Void
    @State private var busy = false

    public init(auth: DiracoAuth, onError: @escaping (DiracoAuthError) -> Void = { _ in }) {
        self.auth = auth
        self.onError = onError
    }

    public var body: some View {
        Button {
            busy = true
            Task {
                defer { busy = false }
                do {
                    try await auth.signIn()
                } catch let error as DiracoAuthError {
                    if error.code != .cancelled { onError(error) }
                } catch {
                    onError(DiracoAuthError(.network, error.localizedDescription))
                }
            }
        } label: {
            HStack(spacing: 10) {
                if busy {
                    ProgressView().tint(.white)
                } else {
                    Text("D")
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundColor(Color(red: 0.13, green: 0.21, blue: 0.84))
                        .frame(width: 22, height: 22)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 6))
                }
                Text("Sign in with DIRACO").fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundColor(.white)
            .background(Color(red: 0.13, green: 0.21, blue: 0.84), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .accessibilityLabel("Sign in with DIRACO")
    }
}
#endif
