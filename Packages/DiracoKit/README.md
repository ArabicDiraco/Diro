# DiracoKit

Swift package with the DIRACO SDKs for iOS 15+ and macOS 12+. It has no dependencies and is
linked into `Diro.xcodeproj` as a local package.

| Product | What it does | Talks to |
| --- | --- | --- |
| `DiracoAPI` | `DiracoAPIClient`: status, health, news (list, breaking, featured, by slug), any JSON endpoint. `DiracoOAuth`: OAuth 2.0 Authorization Code + PKCE (public client, no secret): authorize URL, code exchange, refresh, revoke | DIRACO API (`DIRACO-api`), `/api/v1/*`, `/oauth/*` |
| `DiracoAuth` | Sign in with DIRACO: OpenID Connect + PKCE as a public client (no secret), confirmed with the AUTHENTIC app; checks the ID token's signature, keeps the session in the Keychain (this phone only), refreshes tokens, sign-out. A pinned copy of `ArabicDiraco.auth/packages/diraco-auth-swift` | DIRACO Auth (`https://api.auth.diraco.com`, `ArabicDiraco.auth`) |
| `DiracoPay` | `PaymentLink`: reads a link or QR code (`https://…/l/{code}` or a bare code). `DiracoPay`: the Diro checkout URL for it, shows the checkout in an in-app Safari sheet, links to receipts and Get the App | Diro checkout (`DiracoDiro`), pay.diraco.com |

## Use it

```swift
import DiracoAPI
import DiracoAuth
import DiracoPay

let api = DiracoAPIClient(baseURL: URL(string: "https://api.example.com")!)
let status = try await api.status()
let posts = try await api.news(tag: "diraco-pay")

let pay = DiracoPay(checkoutBaseURL: URL(string: "https://diro.example.com")!)
if let link = PaymentLink(scannedQRText) {
    pay.presentCheckout(for: link, from: viewController)
}

let auth = DiracoAuth(configuration: .init(
    clientID: "diraco-diro-ios",
    redirectURI: URL(string: "com.diraco.diro:/oauth/callback")!))
try await auth.signIn()                  // DIRACO's sign-in sheet (AUTHENTIC)
auth.user?.email
let token = try await auth.accessToken() // refreshed when needed
await auth.signOut()
```

In the Diro app all of this sits in `Diro/DiracoServices.swift`; fill in the addresses there.

## What stays off the phone

Anything in an app can be read out of it, so the SDKs carry no keys:

- **Diraco Pay**: reading links and taking payments needs the service key (`X-Diraco-Pay-Key`).
  It stays on the Diro server, and the app only opens the Diro checkout. Card details are typed
  into the Diro page, never into the app. Making links, accounts and money movements belong to
  Diraco Pay and its backend.
- **DIRACO API**: no API keys (`w1_live_…`) in the app. People sign in with OAuth + PKCE
  (`DiracoOAuth`) and the app sends their access token (`Configuration.accessToken`).
- **DIRACO auth**: Diro is a *public* client with PKCE, so there is no client secret at all and no
  broker server is needed.

## Sign in with DIRACO

Every DIRACO app has its own client id. Diro on iPhone is registered once on the DIRACO Auth server:

```bash
npm run register-app -- --id diraco-diro-ios --name "Diro" --company "Arabic Diraco" --public --require-pkce \
  --callback com.diraco.diro:/oauth/callback --post-logout com.diraco.diro:/oauth/signed-out
```

The callback must match exactly. No URL type in Info.plist is needed: the sign-in sheet catches it.

`Sources/DiracoAuth` is a copy of `ArabicDiraco.auth/packages/diraco-auth-swift` at the commit in
`Sources/DiracoAuth/UPSTREAM` (that repository is private, so CI can't fetch it as a package). Don't edit it here;
change it in ArabicDiraco.auth and run `scripts/sync-diraco-auth.sh <path to ArabicDiraco.auth> <commit>`.

## OAuth for the DIRACO API

Register a public client (no secret) with a redirect URI such as `diro://oauth/callback`, then:

```swift
let oauth = DiracoOAuth(baseURL: apiURL, clientID: "w1_app_diro",
                        redirectURI: URL(string: "diro://oauth/callback")!,
                        authorizeURL: consentPageURL)
let request = oauth.authorizationRequest(scopes: ["news:read"])
let callback = try await WebSignIn(anchor: window).start(url: request.url, callbackScheme: "diro")
let tokens = try await oauth.exchange(callbackURL: callback, for: request)
```

`GET /oauth/authorize` on the API answers with JSON for a consent screen, not a web page, so
`authorizeURL` must point at the website page that shows that screen and posts the consent.

## Test

```bash
cd Packages/DiracoKit
swift test          # on a Mac
```
