# Diro: backend and compliance

**Diro is a front end. It is not a bank and holds no money.** Every screen in the app can run in the sandbox
(sample data in memory, "No money moves"). Real accounts, balances and payments belong to **Diraco Pay** and its
backend, and through it to a licensed partner. This page lists what the app does itself, what it expects from the
backend, and what has to be in place before any of it handles real money.

This is an engineering list, not legal advice. The regulatory research and the list of open decisions are kept
with the backend: DiracoPay `COMPLIANCE_REQUIREMENTS.md`, `backend/docs/banking/REGULATORY.md` and
`backend/APPROVAL_REQUIRED.md`. Nothing there or here says Diro or Diraco Pay is licensed or compliant.

## Turning the backend on

It is on. In `Diro/DiracoServices.swift`:

| Setting | What it is now |
|---|---|
| `diroAccountBaseURL` | The Pay site's app gateway, `{DiroPaySiteURL}/api/app/backend`, which forwards to the private backend |
| `diroAccountReference`, `bankingCustomerReference` | Your active personal customer, found by `BankConnection` after you log in with AUTHENTIC |
| `diroAccessToken()` | Your Diraco Pay session from *Log in with AUTHENTIC*; the Pay site is the sign-in broker and makes the full-access backend token |

The Diraco Pay service key (`DIRACO_PAY_API_KEY`) and the backend tokens never ship in the app. Signed out, or
without an active customer, the screens stay in the sandbox.

## Feature by feature

| Feature in the app | Backend (DiracoPay, `/api/v1/banking/customers/{ref}`) | State |
|---|---|---|
| Accounts in AED, EUR, USD, GBP (`CurrencyAccountsViewController`) | `GET/POST …/accounts` | Endpoint exists; app calls it when connected |
| Currency exchange (`ExchangeViewController`) | `POST …/quotes` (rate, spread, expiry) then `POST …/transfers` type `fx` with the quote | Endpoints exist; app calls them when connected |
| Beneficiaries (`BeneficiariesViewController`) | `GET/POST/DELETE …/beneficiaries`; screened on creation (`screeningStatus`) | Endpoints exist; app calls them when connected |
| Transfers abroad (`SendAbroadViewController`) | `POST …/transfers` type `external` to a beneficiary | Endpoint exists, but the backend's external rail is a **sandbox rail**: not connected to UAEFTS, Aani/IPP, SWIFT or SEPA |
| Virtual cards (`NewVirtualCardViewController`) | `POST …/cards` form `virtual`, freeze/unfreeze/cancel, limits | Endpoints exist; the app still uses sample cards. No card issuer is connected |
| Scheduled and repeating payments (`ScheduledPaymentsViewController`) | **None yet.** Needs standing orders: create, pause, cancel, run on the day with the same checks as a transfer | Sandbox only; the app runs due payments itself when opened |
| Direct debits (`DirectDebitsViewController`) | **None yet.** Needs mandates from a direct-debit scheme (in the UAE: UAEDDS through a participating bank), caps, cancel, block new | Sandbox only |
| Payment requests (`PaymentRequestsViewController`) | Uses your pay link with `?amount=` (`/t/{token}` on the Diro site). Requests between Diro users need a **request endpoint** (create, pay, decline, cancel, notify) | Link works today; the list is sandbox |
| Spending per category (`SpendingViewController`) | `GET …/activity`; categories need a **merchant category** (MCC) on card postings | Worked out on the phone from Activity |
| Identity verification | KYC case at customer registration; a real provider is not connected | Sandbox only; photos are never stored or sent by the app |

## Compliance: who does what

| Requirement | Diro app | Diraco Pay backend today (per its own docs) | Still needed |
|---|---|---|---|
| **KYC / AML** | Verification screens; transfers abroad and other currencies need a verified identity; photos never stored | KYC/KYB cases; a person verifies in the ops console; sandbox provider | A real identity provider (for example UAE PASS or Emirates ID checks), a written CDD/EDD policy, an MLRO |
| **Sanctions screening** | Shows "Being checked" / "Needs review"; blocks sending until a beneficiary is cleared | Screening at onboarding, re-screening, on new beneficiaries; a possible match opens a case; sandbox list | A real screening service (UAE local lists, UN, OFAC, EU, UK) with list updates |
| **Fraud detection and transaction monitoring** | Face ID before money goes out (when on); security alerts; report fraud; freeze cards | Alerts on large transfers, velocity, new beneficiaries, high-risk countries; cases with decisions | Thresholds set by compliance, suspicious-transaction reporting (goAML), device and behaviour signals |
| **Double-entry ledger** | Never computes a real balance; shows what the backend says | Append-only double-entry ledger (`LedgerPlatform`) | Safeguarding account at a partner bank, mirrored in the ledger |
| **Payment reconciliation** | — | `POST /ops/ledger/reconcile` checks accounts, transactions and transfers | Daily reconciliation against the partner bank's statement and the rails' settlement files |
| **Idempotency** | Each confirm screen makes one key; a double tap or a retry pays once; the key is sent as `Idempotency-Key` | Required on every transfer; a retry with the same key returns the first transfer | — |
| **Audit logs** | No money decisions are made on the phone | Hash-chained audit trail; transfer state history; case decisions with who and why | A retention schedule per record type |
| **Card issuing and processing** | Card number only after Face ID, hidden after 30 s, clipboard expires; PIN never stored | Tokens and last four digits only | A scheme member as issuer and a PCI DSS certified issuer-processor |
| **Bank and payment integrations** | — | Sandbox rail only | A licensed participant for UAEFTS, Aani/IPP, SWIFT; an FX provider; a direct-debit sponsor bank |
| **UAE Central Bank regulation and licences** | Says "Sandbox" on every money screen; never claims to be a bank | Built to work with a licensed partner | The licensing route (partner bank, CBUAE stored-value or retail-payments licence, or a free zone), confirmed by UAE counsel |

## Rules for the app

- Never compute or store a real balance on the phone; show the backend's.
- Every request that moves money carries an idempotency key, made once per confirm screen.
- Never store ID photos, selfies, card numbers, CVVs or PINs. The card number comes from the issuer only after Face ID.
- No money screen without "Sandbox" while the backend isn't connected.
- Ask for the purpose of every transfer abroad; refuse until the beneficiary is cleared and the person is verified.

## Sign-in security: what the auth API still needs

Diraco Pay's auth API (`/api/v1/auth`) has sessions, refresh tokens and `POST /api/v1/users/me/security/revoke-all`
(used by Security → *Sign out everywhere else*). It has **no user two-factor and no passkeys** yet; only staff TOTP
exists (`/api/v1/diro/admin/mfa/...`). Until it does, the app sets up two-factor on the phone (secret in the Keychain,
this device only) and keeps passkeys switched off (`DiracoServices.passkeyRelyingParty = nil`).

Two-factor (TOTP, RFC 6238, 6 digits, 30 s, SHA-1, ±1 step):

| Call | Body | Answer |
|---|---|---|
| `POST /api/v1/auth/mfa/totp/setup` (signed in) | – | `{ secret (base32), otpauthUri }` |
| `POST /api/v1/auth/mfa/totp/confirm` | `{ code }` | `204`; turns it on, returns recovery codes once |
| `POST /api/v1/auth/login` | as now | `{ mfaRequired: true, mfaToken }` when on |
| `POST /api/v1/auth/mfa/verify` | `{ mfaToken, code }` | the usual tokens |
| `DELETE /api/v1/auth/mfa/totp` | `{ code }` | `204` |

The server keeps the secret encrypted, limits attempts, refuses a code used before, and writes each change to the audit log.

Passkeys (WebAuthn, relying party `auth.diraco.com`; the site's apple-app-site-association lists the app under
`webcredentials`, which `Diro.entitlements` already asks for):

| Call | Body | Answer |
|---|---|---|
| `POST /api/v1/auth/passkeys/register/options` (signed in) | – | `{ challenge, userId, userName }` (base64url) |
| `POST /api/v1/auth/passkeys/register` | `{ id, clientDataJSON, attestationObject }` | `204` |
| `POST /api/v1/auth/passkeys/login/options` | – | `{ challenge }` |
| `POST /api/v1/auth/passkeys/login` | `{ id, clientDataJSON, authenticatorData, signature, userHandle }` | the usual tokens |

`PasskeyService` (Diro/Bank/SignInSecurity.swift) already speaks this; set `passkeyRelyingParty` and `authAPIBaseURL` to turn it on.

## Still sandbox only

Scheduled and repeating payments, direct debits and the Aani / UAEFTS / SWIFT rails have no backend endpoints yet;
the app plays them in the sandbox (the payment engine moves a transfer through its steps on a timer). Budgets are kept
on the phone.
