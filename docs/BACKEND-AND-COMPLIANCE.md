# Diro: backend and compliance

**Diro is a front end. It is not a bank and holds no money.** Every screen in the app can run in the sandbox
(sample data in memory, "No money moves"). Real accounts, balances and payments belong to **Diraco Pay** and its
backend, and through it to a licensed partner. This page lists what the app does itself, what it expects from the
backend, and what has to be in place before any of it handles real money.

This is an engineering list, not legal advice. The regulatory research and the list of open decisions are kept
with the backend: DiracoPay `COMPLIANCE_REQUIREMENTS.md`, `backend/docs/banking/REGULATORY.md` and
`backend/APPROVAL_REQUIRED.md`. Nothing there or here says Diro or Diraco Pay is licensed or compliant.

## Turning the backend on

In `Diro/DiracoServices.swift`:

| Setting | What it does |
|---|---|
| `diroAccountBaseURL` | The Diraco Pay backend (receive money and banking) |
| `diroAccountReference` | Your account for receiving money (`/api/v1/diro/accounts/{ref}`) |
| `bankingCustomerReference` | Your customer in Diraco Pay banking (`/api/v1/banking/customers/{ref}`) |
| `diroAccessToken()` | A short-lived token for the signed-in person, made by the app's own server (the sign-in broker) |

The Diraco Pay service key (`DIRACO_PAY_API_KEY`) never ships in the app. While any of these is missing, the
screens stay in the sandbox.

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
