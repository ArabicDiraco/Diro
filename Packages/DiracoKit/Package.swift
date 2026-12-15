// swift-tools-version:5.9
import PackageDescription

// DiracoKit: native Swift clients for the DIRACO platform, used by the Diro app.
//   DiracoAPI   DIRACO API (status, news, OAuth 2.0 with PKCE)
//   DiracoAuth  Sign in with DIRACO (OpenID Connect + PKCE, public client: no secret in the app).
//               A pinned copy of ArabicDiraco.auth/packages/diraco-auth-swift: update it with
//               scripts/sync-diraco-auth.sh, never by hand (the commit is in Sources/DiracoAuth/UPSTREAM).
//   DiracoPay   opens Diraco Pay payment links in the Diro checkout, and "Log in with AUTHENTIC"
//               through the Diraco Pay backend (the AUTHENTIC client secret stays on that server)
//   AuthenticLogin  a pinned copy of the Foundation part of ArabicDiraco/authenticatie sdk/swift
//               (commit in Sources/AuthenticLogin/UPSTREAM)
//   DiroBanking money logic for the bank screens (no UI), with tests
// No secrets live in the app: the Diraco Pay service key stays on the server (see README.md).
let package = Package(
    name: "DiracoKit",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "DiracoAPI", targets: ["DiracoAPI"]),
        .library(name: "DiracoAuth", targets: ["DiracoAuth"]),
        .library(name: "DiracoPay", targets: ["DiracoPay"]),
        .library(name: "DiroBanking", targets: ["DiroBanking"]),
    ],
    targets: [
        .target(name: "DiracoCore"),
        .target(name: "DiracoAPI", dependencies: ["DiracoCore"]),
        .target(name: "DiracoAuth", exclude: ["UPSTREAM"]),
        .target(name: "AuthenticLogin", exclude: ["UPSTREAM"]),
        .target(name: "DiracoPay", dependencies: ["AuthenticLogin"]),
        // Money logic with no UI: currencies, IBAN, exchange, transfer rails and statuses, cashflow and budgets,
        // recurrence, idempotency, one-time codes and the Diraco Pay banking types. Tested in DiroBankingTests.
        .target(name: "DiroBanking"),
        .testTarget(
            name: "DiracoKitTests",
            dependencies: ["DiracoAPI", "DiracoPay", "DiracoCore"]
        ),
        .testTarget(name: "DiracoAuthTests", dependencies: ["DiracoAuth"]),
        .testTarget(name: "DiroBankingTests", dependencies: ["DiroBanking"]),
    ]
)
