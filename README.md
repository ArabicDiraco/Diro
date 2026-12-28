# Diro

An iOS app for Xcode written in **Swift**, **C++** and **C#**. It has no storyboard and no
SwiftUI: the window shows an onboarding landing page built in UIKit, and the app prints its
results to the Xcode console.

```
Diro/
  AppDelegate.swift          Swift entry point (@main), shows the onboarding screen
  Onboarding/                Landing page: OnboardingViewController, BrandFonts
  Login/                     Sign-in screen in the ArabicDiraco.auth design
  Bank/                      Bank screens: Home, Add money, Activity, Cards, Profile (sample data)
  Resources/                 Assets.xcassets (logo from the brand kit), Plus Jakarta Sans fonts
  DiroEngine.swift           Swift code that calls into C++ and C#
  Diro-Bridging-Header.h     Makes the C APIs below visible to Swift
  Cpp/DiroCore.hpp/.cpp      C++ core (Fibonacci, prime sieve, string reverse)
  Cpp/DiroCoreBridge.h/.cpp  extern "C" wrapper over the C++ core
  CSharp/DiroManaged.h       C declarations of the functions C# exports
DiroManaged/
  DiroManaged.csproj         C# library, compiled with NativeAOT to a static lib
  Exports.cs, Logic.cs       C# code; [UnmanagedCallersOnly] exports
Diro/DiracoServices.swift    DIRACO API, Diraco Pay and DIRACO auth, as the app uses them
Packages/DiracoKit/          Swift package with the DIRACO SDKs (DiracoAPI, DiracoAuth, DiracoPay)
scripts/build-dotnet.sh      Xcode build phase that compiles the C# part
Diro.xcodeproj               The Xcode project
```

## All screens

![All screens](docs/all-screens.png)

Every screen of the app, in order: onboarding (3 pages), sign in (2 steps), Home, Pay a link,
Add money, Confirm, Activity, Cards, Choose your card, Profile, Look ahead, Payments, Contacts,
Send money, Confirm payment, Your account, Account details, Statements, Linked accounts,
Limits, Receive money, then the Profile hub, Identity verification, Security, Transaction
details, Card settings, Notifications, Help and support, Live chat, Report fraud, and the money screens: More ways
to pay, Your accounts, Exchange, Beneficiaries, Send abroad, Scheduled payments, Direct debits, Requests, Spending and
Virtual card. Each one is also in
`docs/screens/` as its own picture. These are HTML mock-ups with the same sizes, fonts and
colours, not simulator screenshots; the striped blue on the onboarding pages stands in for the
background video.

## Icons

![Diro icons](docs/icons.png)

The app draws its own icons: 34 SVGs in `Resources/Assets.xcassets/Icons` on a 24-point grid with
a 1.75 stroke and round ends, in one colour so they take the tint (bottom tabs, quick actions, the
••• menu, buttons, cards, activity rows, close buttons). `Bank/DiroIcons.swift` maps SF Symbol
names to them, and `Bank.symbol(_:_:_:)` uses them first, so the screens keep their SF Symbol
names. The Apple Pay logo stays Apple's own symbol. To change an icon, edit its SVG; to add one,
add an imageset with "Preserve Vector Data" and "Render As: Template", and a line in
`DiroIcons.names`.

## Onboarding screen

![Onboarding](docs/onboarding.png)

`Onboarding/OnboardingViewController.swift`: white page with near-black type, a muted background
video that fills the whole screen under a soft white veil at the bottom, the Arabic Diraco logo, three short
pages, a page indicator and a round arrow button (swipe works too). The last page calls
`onFinish`. Change the text in `pages`.

The video is not in the repository. Put your own at
`Diro/Resources/Video/onboarding-background.mp4` (the folder is already in the Xcode project, so
nothing else changes). It plays with no sound, does not stop music that is playing, pauses in the
background and stays on its first frame when Reduce Motion is on. Without the file the page is
plain white. Use a video you own or have a licence for; a video taken from YouTube is not
allowed by YouTube's terms. In the mock-up below the coloured stripes stand in for the video.

## Logo

All logos come from the newest brand kit (`ArabicDiraco.kitpack`, branch
`claude/elegant-maxwell-d9740e`): the man with ghutra and agal whose headcloth turns into palm
leaves. The kit makes it the only logo for websites and apps; the round globe with the falcon is
now only for the intro video. In `Resources/Assets.xcassets`:

- `DiracoLogo`: `logo/svg/arabic-diraco-logo.svg`, on the onboarding and sign-in screens and
  the physical card;
- `DiracoLogoNegative`: `logo/svg/arabic-diraco-logo-negative.svg` without its navy rectangle,
  on the digital card;
- `DiracoMark`: `icon/svg/arabic-diraco-mark.svg`, on the small cards in *Choose your card*.

Each `SOURCE.md` there says where the file came from. When the kit changes, export the SVGs again
at the same widths.

From the brand kit:
- the logos are exported as PNG at 1x, 2x and 3x (see above);
- the fonts are Plus Jakarta Sans ExtraBold and SemiBold, converted from `.woff2` to `.ttf` and
  registered at launch (`BrandFonts.swift`), so no Info.plist entry is needed.

`docs/onboarding.png` is an HTML mock-up with the same sizes, not a simulator screenshot.

## Sign-in screen

![Sign-in, step 1 and step 2](docs/login.png)

After onboarding the app shows `Login/LoginViewController.swift`, built after the newest sign-in
page of ArabicDiraco.auth (branch `claude/sharp-rubin-s0ev4h`, `frontend/src/app/features/login`):
white header with the Arabic Diraco logo and a thin grey line, *Step 1 of 2* with a two-part track,
an email field with a grey border (blue with a soft ring while typing), a navy pill button, and
blue *Forgot password?* and *Sign up* links. Step 2 shows the email with *Edit* and the Technology
Agreement checkbox. Colours are in `Login/AuthComponents.swift` (`AuthColors`), taken from the
page's `styles.scss`.

*Sign in* opens auth.diraco.com in Apple's secure sign-in sheet through `DiracoAuth`, with the
email passed on as `login_hint`. The password, passkey or code is typed there, never into the app,
as on the web page in its Auth0 mode. *Forgot password?* and *Sign up* open those pages of
auth.diraco.com with the email filled in. Until `authBrokerURL` is set in `DiracoServices.swift`,
*Sign in* shows "Sign-in is unavailable right now."

*Log in with AUTHENTIC* (under *or*) signs in on this iPhone with the AUTHENTIC app and Face ID,
through Diraco Pay, which holds the AUTHENTIC client secret (the app never does):

1. `POST {pay.siteURL}/api/app/authentic/start` gives a one-time `handle`, the code to check and the
   `authentic://login/...` link, which the app opens.
2. AUTHENTIC sends the person back to `diro://authentic/return?...` (the `diro` scheme in `Info.plist`).
   That link is only a hint to ask now.
   Diro asks only while it is on screen, and a lost connection is tried again (`waitForOutcome`): iOS cuts the
   app's connections while AUTHENTIC is in front.
3. `POST /api/app/authentic/finish` with the handle: Diraco Pay checks the signed approval and, once,
   returns a bearer session. The app keeps it in the Keychain (`DiracoPaySessionStore`) and sends it as
   `Authorization: Bearer` to Diraco Pay's `/api/app/*` (`GET /api/app/me` for the name).

The client is `DiracoPayAuthentic` in `Packages/DiracoKit/Sources/DiracoPay`; the link checks come from a
pinned copy of the AUTHENTIC Swift SDK (`Sources/AuthenticLogin`, commit in `UPSTREAM`). Sign out forgets
both sessions.

`docs/login.png` is an HTML mock-up with the same sizes, fonts and colours, not a simulator
screenshot.

## Bank screens

![Home](docs/home.png)

![Add money, Confirm, Choose your card](docs/bank.png)

After sign-in the app opens five tabs, Home, Payments, Activity, Cards and Profile
(`Bank/BankTabs.swift`):

- **Home** (`HomeViewController`, see `docs/home.png`): a blue gradient top with the person's
  initials, "Good morning" and name, and a bell at the top right (opens Notifications, with a red badge
  counting the new ones); the available balance; *Add money*,
  *Withdraw* and a *•••* menu. Below it a white panel with rounded top corners: quick actions
  (*Pay a link*, *Card details* opens the Cards tab, *Lock card* locks the main card, *New card*,
  *Activity* opens the Activity tab), and *Savings accounts* (a list with a round + button: each account
  with its icon, name, who it belongs to and the amount, then the total; your own savings and
  family savings, sample accounts for now), then a carousel of Diraco products (`Bank/DiracoProducts.swift`,
  `docs/products.png`): *Diro* (opens Pay a link), *Diraco Invest* (coming soon), *Diraco Pay*
  (for businesses) and *Settings* (opens auth.diraco.com). Each card has a cover, the name, what
  it does, a short footer and an arrow. Covers are drawn in code in the logo colours; to use a
  picture, add an image named `product-<id>` (for example `product-invest`) to the asset catalog,
  using only pictures you have the rights to.
  Then *Diraco Points* (member number and points; sample points for now) and *More options*
  (*Look ahead*, and *Account settings*, which opens auth.diraco.com).
- **Look ahead** (`LookAheadViewController`, full screen from More options): payments planned for
  the next 30 days, filtered by *Scheduled*, *Projected* or *All*, under a landscape drawn in code
  (no artwork files). The info button explains the filters. The sample wallet has no planned
  payments, so it says how far ahead you can look and that nothing is planned until then.
  Cards and transactions are not on Home: they have their own tabs, Cards and Activity.
- **Payments** (`PaymentsViewController`, second tab, `docs/screens/15-payments.png`): *Send*,
  *Receive* and *Pay a link* tiles, your contacts in a row (tap one to pay them, *Add* for a new contact,
  *See all* for the list) and your last payments to contacts.
- **Receive money** (`ReceiveViewController`, `docs/screens/24-receive-money.png`; from Payments, the
  Home ••• menu and Your account): your personal pay link on the Diro site, `https://<diro>/t/{token}`,
  as a QR code made on the phone, with *Copy link* and *Share*; *Ask for an amount* shares the same
  link with `?amount=` so the Diro page fills it in; *Received* lists what came in; *Make a new
  address* gives the link a new secret token (the old one stops working).
  Whoever has the link pays on the Diro site (card, Wero, bank), with no account. The payment is made
  on your Diraco Pay account; the app checks for it every 20 seconds while open
  (`DiroAccountService`), adds it to the balance and Activity as "From …", and shows a green banner
  ("AED 40.00 received from Omar").
  Backend calls: `GET`/`POST /api/v1/diro/accounts/{reference}/pay-link` and
  `GET …/transactions` on the Diraco Pay backend. They need a short-lived token for the signed-in
  person, made with the Diraco Pay service key (`POST /api/v1/diraco-pay/session`). The Pay site does that
  (see *Connected to Diraco Pay* below); the key never ships in the app. Until you log in with AUTHENTIC
  and your Diro account is open, it is sandbox: a sample token and *Simulate a payment*.
- **Contacts** (`ContactsViewController`, `docs/screens/16-contacts.png`): search by name or IBAN,
  each contact with initials, name and masked IBAN; tap to send money, + to add one (name and IBAN,
  roughly checked; only the last four digits are kept on screen).
- **Send money** (`SendMoneyViewController`, a sheet, also in the Home ••• menu): who (with
  *Change*, which opens Contacts), amount with 25 / 50 / 100 / own amount and your balance, an
  optional note, then *Confirm* (to, account, from, note, fee) and *Money sent*. Sandbox only:
  it lowers the sample balance and adds a line to Activity; no money moves. Real transfers belong
  to Diraco Pay and its backend.
- **Your account** (`Bank/AccountViewController.swift`, from Home *More options*, the Home ••• menu
  and Profile, `docs/screens/19-…23-`): the balance and IBAN with *Copy IBAN* and *Share details*, then
  - **Account details**: holder, IBAN and account number, each with *Copy*; bank, type, opening
    date; *Share account details*.
  - **Statements**: the last six months and an account confirmation letter. Each is a real A4 PDF
    made on the phone from the sample transactions (`StatementPDF`), marked as a sandbox sample,
    opened in the share sheet (save to Files, print, send).
  - **Linked bank accounts**: accounts at other banks for Add money and Withdraw; *Make default*,
    *Remove*, *Link a bank account* (name and IBAN; only the last four digits are kept).
  - **Limits**: card payments, cash, transfers (per day) and adding money (per month), with how much
    is used and *Change*.
  - *Account agreement* and *Close account* explain that they come with the real account.
  The IBAN and all of this are sample data: the real account comes from Diraco Pay and its partner bank.
- **Style:** flat, with no grey outlines or separator lines: groups and rows sit on soft grey fills
  (`Bank.panel`), and only a selected option gets a blue outline.
- **Add money** (`AddMoneyViewController`, a sheet): amount with 100 / 200 / 500 / own amount,
  payment methods with *Pay by bank* recommended and pre-selected (the chosen method explains
  itself), then *Confirm* with the linked account and *Link a new account*, then *Money added*.
- **Pay a link** (`PayLinkViewController`, from Home): scan a Diraco Pay QR code with the camera,
  or paste a payment link or its code, then pay it in the Diro checkout (see below).
- **Activity**: every transaction, grouped by day. Tap one for its details.
- **Transaction details** (`TransactionDetailViewController`, `docs/screens/28-…`; from Activity and
  the Payments list): the full receipt (type, date, from / paid with, status, fee) and the reference
  (`DRO-XXXXXXXX`) with *Copy*; *Download PDF receipt* (an A4 PDF made on the phone, `StatementPDF.receipt`);
  *Report this transaction* (not recognised, wrong amount, not received, refund, charged twice, with a
  note), after which the page tracks the case: *Report sent*, *Under review*, *Decision and refund*.
- **Cards**: your cards with *Freeze* / *Unfreeze* and *Settings*; tap a card for its settings.
  *Get a new card* opens **Choose your card** (`ChooseCardViewController`): physical or digital.
- **Card settings** (`CardSettingsViewController`, `docs/screens/29-…`): *Show card details* (after
  Face ID: number, expiry, CVV with *Copy*; hidden again after 30 seconds and when you leave, copied
  numbers expire from the clipboard after a minute and stay on this phone); *Freeze card*; where it
  works: online, international, contactless, cash; *Change PIN* (after Face ID; refuses easy PINs like
  1234 or 1111; the PIN is never stored), *Limits*, *Replace card* (lost, stolen or damaged: the old
  card is stopped and a new number is made). Sample card numbers only.
- **Profile** (`docs/screens/25-profile.png`): name and email, then *Identity verification* (with its
  status), *Your account*, *Security*, *Notifications* (with how many are new), *Help and support*,
  *Account settings* (auth.diraco.com) and *Sign out*.
- **Identity verification** (`Bank/VerificationViewController.swift`, `docs/screens/26-…`): the overall
  status (*Not verified*, *In review*, *Verified*) with a progress bar and why it's needed, and four steps,
  each *To do*, *In review* or *Verified*: Emirates ID (front and back), passport (the photo page),
  selfie and liveness (front camera), home address (a form, with the kind of proof). Each step says what's
  needed and how to take a good photo. **The photos are never read, stored or sent**: the camera picture is
  dropped as soon as it's taken, and in the sandbox each step goes to *In review*, then *Verified*. For real,
  the camera flow belongs to Diraco Pay's verification partner and the pictures go straight to them.
- **Security** (`Bank/SecurityViewController.swift`, `docs/screens/27-…`): a status panel (blocked sign-ins);
  *Lock with Face ID / Touch ID* (asked when Diro opens and when you come back to it; the app is covered in the
  app switcher) and *Confirm sensitive steps* (card numbers and PIN); *Change password* opens your DIRACO
  account page at auth.diraco.com; *Two-factor authentication* and *Passkeys* say "Coming soon", because
  auth.diraco.com doesn't offer them yet; *Trusted devices* (sign one out) and *Login history* (sample data).
- **Notifications** (`Bank/NotificationsViewController.swift`, `docs/screens/30-…`): filters *All*, *Money in*,
  *Money out*, *Card*, *Security*, *Reminders*; new ones marked with a blue dot; *Payment reminders* you set
  yourself (what, amount, day: a notification on the phone at 9:00 that morning; nothing is paid
  automatically); the gear opens what to be told about (security alerts are always on) and asks iPhone
  for permission. Money in, money out and security events add a notification, also on the lock screen.
- **Help and support** (`Bank/SupportViewController.swift`, `docs/screens/31-…33-`): *Report fraud* (freeze
  all cards, sign out other devices, then a fraud report that goes first in the queue), *Live chat*,
  *Support tickets* (list and new ticket), *Make a complaint*, and frequent questions that open in place.
  Sandbox: chat answers are automatic and tickets stay on the phone; for real they go to Diraco Pay support.

### Money: currencies, abroad, scheduled, direct debits, requests, spending, virtual cards

![Money screens](docs/money-screens.png)

From Payments (*More ways to pay*), the Home ••• menu and *More options*, Activity (*Spending*) and Cards:

- **Your accounts** (`CurrencyAccountsViewController`): accounts in AED, EUR, USD and GBP with their balances, the
  total in dirhams, and *Open an account* for the currencies you don't have yet (needs a verified identity). Each
  account has its own IBAN with *Copy*, *Exchange* and its history.
- **Exchange** (`ExchangeViewController`): sell one currency, get another. The rate is held for 30 seconds with a
  countdown and refreshed when it runs out; no fee, a 0.5% margin in the rate. Sample rates (AED is pegged to USD at 3.6725).
- **Beneficiaries** and **Send abroad** (`TransfersAbroadViewController`): people and companies in the UAE and abroad
  (name, country, IBAN checked with its check digits, BIC/SWIFT, bank, currency). Each new one is screened against
  sanctions lists ("Being checked", then "Checked" or "Needs review") and you can't send until it's cleared. Sending
  needs a verified identity and the purpose of the payment, and shows what they receive, the rate, the fee, what you
  pay and when it arrives.
- **Scheduled and repeating payments** (`ScheduledPaymentsViewController`): once on a date, or every week, month or
  year, until you cancel or for a number of payments; pause, resume, cancel. Not enough money: a notification and a
  new try the next day.
- **Direct debits** (`DirectDebitsViewController`): companies allowed to collect (last amount, next collection,
  reference), a cap per company, *Cancel direct debit*, and *Block new direct debits*.
- **Requests** (`PaymentRequestsViewController`): ask a contact or anyone for an amount; it's your pay link with the
  amount filled in, shared from the phone. Requests sent to you: *Pay* or *Decline*. Remind, cancel.
- **Spending** (`SpendingViewController`): this month, last month or the one before; the total and the difference
  with the month before, then one bar per category (largest first). Tap a category for its payments.
- **Virtual cards** (`VirtualCardsViewController`): up to 10, each with a name, *stays the same* or *single use*, and
  a monthly limit; online only. Freeze or delete one without touching the others.

Every confirm screen makes one idempotency key, so a double tap or a retry pays once. All of this is sandbox until
Diraco Pay banking is connected (see *Connected to Diraco Pay*); then accounts, exchange,
beneficiaries and transfers abroad go to `/api/v1/banking` (`Bank/BankingAPI.swift`). Scheduled payments, direct
debits and requests between users have no backend endpoints yet. What the backend and a licensed partner must do
(KYC/AML, sanctions screening, monitoring, ledger, reconciliation, audit, card issuing, payment rails, licences):
[`docs/BACKEND-AND-COMPLIANCE.md`](docs/BACKEND-AND-COMPLIANCE.md).
Apache Fineract, Formance Ledger, Keycloak and Apache Kafka were checked against Diro's banking API (75 of 75
checks passed, behind a test gateway; cards, FX rates, screening and payment rails are not in them):
[`docs/BACKEND-STACK-CHECK.md`](docs/BACKEND-STACK-CHECK.md).

Verification, security, notification and support data lives in `Bank/ProfileStore.swift` (sample data in
memory; only the app lock and notification choices are saved on the phone).

Style: white pages, light grey panels, navy pill buttons and blue actions, Plus Jakarta Sans
(`Bank/BankTheme.swift`).

![Cards](docs/cards.png)

Cards (`Bank/PaymentCardView.swift`): the Arabic Diraco wordmark at the top left, the card type at
the top right, the last four digits at the bottom left, and three rising folded ribbons at the
bottom right in the logo mark's colours (peach, lavender, sky blue). Physical cards are light,
digital cards navy. The ribbons are drawn in code from fractions of the card, so they fit any size.
No card network logo is printed; add the network's official artwork once Diraco Pay has one.

**Sandbox.** Diro holds no money: balances, cards, top-ups and withdrawals belong to Diraco Pay
and its backend, which has no wallet endpoints yet. `Bank/WalletStore.swift` keeps sample data in
memory, every money screen says "Sandbox: … No money moves.", and confirming only adds a sample
transaction. *Sign in* uses Sign in with DIRACO (client `diraco-diro-ios`); in Debug builds a failed sign-in
still opens these screens with a sample user, in Release it shows an error.

`docs/bank.png` is an HTML mock-up with the same sizes, fonts and colours, not a simulator
screenshot.

## Paying a Diraco Pay link (Diro checkout)

![Pay a link](docs/paylink.png)

Diraco Pay links and QR codes are paid in **Diraco Diro**, the hosted checkout
([ArabicDiraco/DiracoDiro](https://github.com/ArabicDiraco/DiracoDiro), `https://<diro>/l/{code}`).
The app does not rebuild that checkout: Diro reads the link and takes the payment with the Diraco
Pay service key, which stays on the Diro server. So *Pay a link* opens Diro's own page in an
in-app Safari sheet (`DiracoPay.presentCheckout`), and card details are typed there, never into
this app.

- Accepted: a full link (`https://<diro>/l/{code}` or the old `https://pay.diraco.com/l/{code}`) or,
  when pasted, a bare code. From a QR code only a full link counts.
- Only the code is kept. The address opened is always `checkoutBaseURL` + `/l/{code}`, so a QR
  code cannot send people to another website.
- Set `checkoutBaseURL` in `Diro/DiracoServices.swift` to Diro's public address (the same address
  as `DIRO_URL` in Diraco Pay). The default `https://diro.diraco.com` is a placeholder.
- The camera permission text is the `NSCameraUsageDescription` build setting of the Diro target.
- Diro is in sandbox mode: no card is charged and no crypto moves until a licensed payment partner
  is connected in the Diraco Pay backend.

### Links open in the app

When Diro is installed, tapping a payment link (`/l/{code}`), someone's pay link (`/t/{token}`) or
a payment request (`/r/{id}`) anywhere (Messages, Mail, WhatsApp, a website)
opens the app and shows the checkout for that link in the in-app sheet. Without the app the link
opens the web checkout, as before.

- **Universal links:** `Diro/Diro.entitlements` lists `applinks:diro.diraco.com`, and the Diro site
  serves `/.well-known/apple-app-site-association` for `/l/*` once `DIRO_IOS_APP_IDS` is set there
  to `<Apple team ID>.<bundle ID>`. Change the domain in the entitlements if Diro lives elsewhere.
- **`diro://l/{code}`:** the URL scheme in `Diro/Info.plist`, used by the *Open in the app*
  button the checkout shows on iPhone and iPad.
- `AppDelegate` passes both to `DiracoServices.paymentLink(from:)`: only links on the Diro or Pay
  site (or `diro://l/…`) count, only the code is kept, and the checkout is rebuilt from
  `checkoutBaseURL`. Paying needs no sign-in, so a link works from onboarding too.
- Associated Domains needs a paid Apple Developer team: set your team and a real bundle ID (not
  `com.example.Diro`) in Signing & Capabilities. Test on a device; Apple caches the site file, so
  a new install may take a moment to pick it up. The `diro://` link works without any of this.

## Connected to Diraco Pay

```
Diro app ──AUTHENTIC session──▶ Diraco Pay site (pay.diraco.com)  ──full-access token──▶ Diraco Pay backend (private)
   │                             /api/app/authentic/*  sign in            /api/v1/banking/customers/{ref}/…
   │                             /api/app/backend/api/v1/…  banking  ──▶  /api/v1/diro/accounts/{ref}/…
   └──links──▶ Diro checkout (diro.diraco.com, repo DiracoDiro) ── service key ──▶ backend payment links
```

- **Sign in:** *Log in with AUTHENTIC* gives the app a Diraco Pay session (Keychain, this phone only). It is the
  token `DiracoServices.diroAccessToken()` returns.
- **Banking and receiving money:** the app calls `https://pay.diraco.com/api/app/backend/api/v1/…`. The Pay site
  checks the session, swaps it for a short-lived backend token with full access (made with the service key), and
  forwards the call. Only the app's own routes pass (`banking/customers…`, `diro/accounts/{ref}…`,
  `users/me/security/revoke-all`); staff routes don't. The backend stays private.
- **Which customer:** after the sign-in, and at each launch, `BankConnection` asks for your customers
  (`GET /api/v1/banking/customers`) and keeps your active personal one. Without one, Profile › Identity verification
  offers *Open your Diro account* (name, date of birth, country, phone, currency; `POST /api/v1/banking/customers`).
  Diraco Pay screens the person and a compliance officer approves it; until then the screens stay in the sandbox and
  the panel says the account is being checked.
- **Addresses:** `DiroPaySiteURL` and `DiroCheckoutURL` in `Diro/Info.plist`. For a test build, point them at your
  own computer (for example `http://192.168.1.20:3003` for the Pay site and `:3006` for Diro); plain http is accepted
  only for local network addresses.
- Signing in with DIRACO (auth.diraco.com) alone gives no Diraco Pay session, so the bank stays in the sandbox.

## Wireless Gateway

Profile › Wireless Gateway turns this iPhone into the gateway for the Diraco Pay website
(`pay.diraco.com/gateway`). The computer shows a round AUTHENTIC code; you scan it with the AUTHENTIC
app and approve, both screens show the same six-digit code, and the computer then opens your bank
(view only) through this iPhone. Files (PDF, PNG, JPEG, HEIC, CSV, up to 100 MB) move straight between
the two over Wi-Fi or Personal Hotspot, in 48 KB chunks checked with SHA-256, and resume after a drop.

- `Packages/DiracoKit/Sources/DiracoWave`: the DWP/1 protocol, sessions, transfers, inbox, the gateway
  state machine and the connectivity checks (local network, internet, Diraco Pay, AUTHENTIC, bank).
- `Packages/DiracoKit/Sources/DiracoWaveRTC`: the WebRTC data channel (no STUN/TURN, host candidates
  only, cellular excluded). There is no HTTP server on the iPhone: browsers can't trust a certificate
  for a local IP, so the link is WebRTC (DTLS) with the keys bound to the AUTHENTIC approval.
- `Diro/Bank/WirelessGatewayViewController.swift`: the screen. Needs the Local Network permission
  (`NSLocalNetworkUsageDescription`, Bonjour `_dirowave._tcp` to detect it).
- iOS pauses apps in the background, so the gateway stops when you leave Diro; keep it open.
- A failed pairing locks Wireless for an hour; a second one blocks Wireless and sending money and opens
  a fraud case (3 hours to 30 days). Tests: `swift test` in `Packages/DiracoKit` (DiracoWaveTests).

Third-party: [stasel/WebRTC](https://github.com/stasel/WebRTC) 159.0.0, a build of Google's WebRTC,
BSD 3-Clause licence (© The WebRTC project authors); its licence and patent grant ship in the package.

## DIRACO SDKs

`Packages/DiracoKit` is a local Swift package linked into the app with three products:

- **DiracoAPI**: the DIRACO API (status, news, OAuth 2.0 with PKCE).
- **DiracoAuth**: Sign in with DIRACO (OpenID Connect + PKCE, public client `diraco-diro-ios`, no
  secret), a pinned copy of the package in ArabicDiraco.auth (`scripts/sync-diraco-auth.sh`).
- **DiracoPay**: reads Diraco Pay links and QR codes and opens them in the Diro checkout.

Fill in the addresses at the top of `Diro/DiracoServices.swift`. No keys or secrets go in the app;
see `Packages/DiracoKit/README.md` for why, and for registering the app.

## How the languages connect

- **Swift → C++**: Swift can't call C++ classes through a bridging header, so
  `DiroCoreBridge.cpp` wraps them in plain C functions (`diro_cpp_*`).
- **Swift → C#**: the C# library is compiled ahead of time by .NET NativeAOT into a
  static native library. Methods marked `[UnmanagedCallersOnly(EntryPoint = ...)]`
  become C functions (`diro_cs_*`), declared in `DiroManaged.h`.
- Strings returned by either side are allocated there and must be released with
  `diro_cpp_free` / `diro_cs_free`. `DiroEngine.swift` does this for you.

## Requirements

- A Mac with **Xcode 26** for Apple's iOS 26 design (Liquid Glass buttons and tab bar).
  Xcode 15 or 16 still builds the app; it then keeps the flat look everywhere. iOS 15 or later on the phone.
- The **.NET 10 SDK** from Microsoft: https://dotnet.microsoft.com/download
  (no .NET workloads needed; NativeAOT for iOS only runs on macOS)

## Apple's iOS 26 design

Built with Xcode 26 and running on iOS 26, Diro uses Apple's Liquid Glass: the main buttons are
prominent glass in brand navy, secondary and small buttons clear glass, the round quick actions a
tinted glass circle, and the tab bar is the system's floating glass bar that shrinks while you scroll.
On iOS 15–18 the same buttons stay flat. It all lives in `Bank.glass` / `Bank.glassCircle`
(`Diro/Bank/BankTheme.swift`), guarded by `#available(iOS 26.0, *)`.

**Home background.** People choose the top of Home themselves: six colour themes (Diraco blue,
Night, Sunset, Oasis, Desert, Graphite) or their own photo (More → Change background, the
"Home background" row, or touch and hold the top of Home). The photo comes from Apple's photo
picker, so no photo library permission is asked. It is made smaller, kept only on the phone in the
app's folder with file protection, and never uploaded (`Diro/Bank/HomeBackground.swift`).

## Languages

Diro is in **English, Arabic, French, Dutch and Spanish**. iOS picks the language: the phone's own
language, or iPhone Settings → Diro → Language (Profile → Language opens that page). Arabic is
shown right to left, with arrows and chevrons mirrored.

The text in the code stays English. The translations are in
`Diro/Resources/<ar|fr|nl|es>.lproj/Localizable.strings`, with the English text as the key, and
`Diro/Localizer.swift` swaps them in when text is shown (labels, buttons, titles, tabs, alerts,
placeholders and VoiceOver labels). Text with a value in it uses `%@` in the key, for example
`"%@ waiting" = "%@ en attente";`; `%2$@` puts the values in another order. New English text
on screen needs a line in each of the four files, or it stays English. PDFs (statements,
receipts) stay English for now.

## Tests and CI

`Packages/DiracoKit` holds `DiroBanking`, the money logic without UI (amounts, IBAN/BIC, exchange
quotes, transfer rails and statuses, cashflow and budgets, recurrence, idempotency, one-time codes,
the Diraco Pay banking types), with tests: `cd Packages/DiracoKit && swift test`.
`.github/workflows/ios.yml` runs those tests and an unsigned simulator build on every push.

## Build and run

1. Open `Diro.xcodeproj`.
2. For a real device, pick your team under *Signing & Capabilities*, and change the
   bundle ID `com.example.Diro` if needed.
3. Pick a simulator or device and press Run. The first build downloads the .NET
   runtime packs from NuGet and takes a minute or two.

Expected console output:

```
=== Diro: Swift + C++ + C# ===
[C++] fibonacci(50)       = 12586269025
[C++] primes <= 1_000_000 = 78498
[C++] reverse("Diro")     = oriD
[C#]  add(40, 2)          = 42
[C#]  greeting            = Hello, Swift! Greetings from C#.
[C#]  runtime             = .NET 10.0.x on iossimulator-arm64
[Mix] C# add(C++ fib(20), 1) = 6766
=== Diro: DIRACO SDKs (DiracoKit 1.0.0) ===
[Pay]  link https://pay.diraco.com/l/DEMO42 -> checkout https://diro.diraco.com/l/DEMO42
[Auth] not configured (set authBrokerURL)
[API]  not configured (set apiBaseURL)
```

## How the C# build works

The *Build C# (NativeAOT)* build phase runs `scripts/build-dotnet.sh`, which:

1. picks the runtime identifier (`ios-arm64`, `iossimulator-arm64` or
   `iossimulator-x64`) from the platform and architecture Xcode is building for;
2. runs `dotnet publish -r <rid> -p:PublishAot=true -p:NativeLib=Static`;
3. writes `link.rsp`, a list of the C# library and the NativeAOT runtime libraries,
   which the linker reads through `OTHER_LDFLAGS = @$(DIRO_DOTNET_OUT)/link.rsp`.

Notes:
- Each build handles one architecture (`ONLY_ACTIVE_ARCH = YES`).
- Xcode reruns the C# build only when `Exports.cs`, `Logic.cs`, the `.csproj` or the
  script changes. If you add a `.cs` file, add it to the build phase's input files.
- User script sandboxing is off for the target, since the script reads the NuGet
  cache and runs `dotnet`.

## Adding code

- **C++**: add a function to `DiroCoreBridge.h/.cpp`, then call it from Swift.
- **C#**: add an `[UnmanagedCallersOnly(EntryPoint = "diro_cs_...")]` method to
  `Exports.cs` (only blittable types such as `int`, `double` and `IntPtr`), declare
  it in `DiroManaged.h`, then call it from Swift.
