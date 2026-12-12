# DiracoKit

Swift package with the DIRACO SDKs for iOS 15+ and macOS 12+. It has no dependencies and is
linked into `Diro.xcodeproj` as a local package.

| Product | What it does | Talks to |
| --- | --- | --- |
| `DiracoAPI` | `DiracoAPIClient`: status, health, news (list, breaking, featured, by slug), any JSON endpoint. `DiracoOAuth`: OAuth 2.0 Authorization Code + PKCE (public client, no secret): authorize URL, code exchange, refresh, revoke | DIRACO API (`DIRACO-api`), `/api/v1/*`, `/oauth/*` |
| `DiracoAuth` | `DiracoAuth`: sign-in with auth.diraco.com in a secure browser sheet (`ASWebAuthenticationSession`), checks `state`, keeps the user in the Keychain, sign-out. `WebSignIn` for any web sign-in | Your sign-in broker, then auth.diraco.com (`ArabicDiraco.auth`) |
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
    startURL: URL(string: "https://diro.example.com/auth/mobile/start")!,
    tokenURL: URL(string: "https://diro.example.com/auth/mobile/token")!,
    callbackURL: URL(string: "diro://auth/callback")!))
let session = try await auth.signIn(presentingFrom: window)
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
- **DIRACO auth**: `/api/sso/sessions` and `/api/sso/token` need the app's client secret, so a
  small server of yours (the broker) holds it.

## The sign-in broker

Two routes on any server you run, with `@prysel/sso` from `ArabicDiraco.auth/packages/prysel-sso`:

```ts
import express from 'express';
import { PryselSSO } from '@prysel/sso';

const sso = new PryselSSO({
  appId: process.env.AUTH_APP_ID!,            // for example 'diro-ios'
  clientSecret: process.env.AUTH_CLIENT_SECRET!,
  authBaseUrl: process.env.AUTH_BASE_URL!,    // https://auth.diraco.com
  redirectUri: 'diro://auth/callback',
});

const app = express();

app.get('/auth/mobile/start', async (req, res) => {
  const state = String(req.query.state ?? '');
  if (!/^[\w-]{16,128}$/.test(state)) return res.sendStatus(400);
  const { url } = await sso.createAuthorizeUrl(state);
  res.redirect(url);
});

app.post('/auth/mobile/token', express.json(), async (req, res) => {
  try {
    res.json(await sso.exchangeCode(String(req.body?.code ?? '')));   // { user, scopes }
  } catch {
    res.sendStatus(400);
  }
});
```

The app also sends `login_hint` (the email typed in the app); the broker may pass it on to the
sign-in page or ignore it.

Register the app once on the auth platform with the callback `diro://auth/callback`.
The auth platform checks the scheme and host of the callback (`diro:` and `auth`).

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
