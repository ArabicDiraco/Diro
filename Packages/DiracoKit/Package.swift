// swift-tools-version:5.9
import PackageDescription

// DiracoKit: native Swift clients for the DIRACO platform, used by the Diro app.
//   DiracoAPI   DIRACO API (status, news, OAuth 2.0 with PKCE)
//   DiracoAuth  sign-in with auth.diraco.com (DIRACO auth / Prysel SSO)
//   DiracoPay   opens Diraco Pay payment links in the Diro checkout
//   DiroBanking money logic for the bank screens (no UI), with tests
// No secrets live in the app: the Diraco Pay service key and the SSO client
// secret stay on servers (see README.md).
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
        .target(name: "DiracoAuth", dependencies: ["DiracoCore"]),
        .target(name: "DiracoPay"),
        // Money logic with no UI: currencies, IBAN, exchange, transfer rails and statuses, cashflow and budgets,
        // recurrence, idempotency, one-time codes and the Diraco Pay banking types. Tested in DiroBankingTests.
        .target(name: "DiroBanking"),
        .testTarget(
            name: "DiracoKitTests",
            dependencies: ["DiracoAPI", "DiracoAuth", "DiracoPay", "DiracoCore"]
        ),
        .testTarget(name: "DiroBankingTests", dependencies: ["DiroBanking"]),
    ]
)
