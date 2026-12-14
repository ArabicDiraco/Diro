# Backend stack check: Fineract, Formance Ledger, Keycloak and Kafka

Checked on 14 December 2026. The question was: **do these four open-source products work for Diro?**

**Short answer: yes, behind a backend; never inside the app.** Diro is an iPhone app. It talks to one API,
`/api/v1/banking/customers/{ref}/…` (`Diro/Bank/BankingAPI.swift`), and none of the four speaks that API
directly. A backend layer (Diraco Pay) has to sit in between and translate. To test that layer, a small test gateway
served Diro's API on top of the four products. Diro's own Swift decoder then read the gateway's replies
(`Packages/DiracoKit/Tests/DiroBankingTests/StackReplyTests.swift`).

**75 of 75 checks passed.** Test data only: no real money and no real people.

| Product | Version | What it does for Diro | Checks |
|---|---|---|---|
| [Apache Fineract](https://github.com/apache/fineract) | 1.16.1 | Core banking: customers, savings accounts, deposits, withdrawals, transfers, accounting | 13/13 |
| [Formance Ledger](https://github.com/formancehq/ledger) | 2.4.19 | Double-entry ledger: balances, postings, idempotency, reversals | 11/11 |
| [Keycloak](https://github.com/keycloak/keycloak) | 26.8.2 | Sign-in: PKCE for the app, 2FA, passkeys, sign out everywhere | 18/18 |
| [Apache Kafka](https://github.com/apache/kafka) | 4.4.0 | Events: transfer status changes to notifications and audit | 6/6 |
| Test gateway: Diro's API on the four | (prototype) | Diro's endpoints, called the way the app calls them | 27/27 |

All four are open source: Fineract, Keycloak and Kafka under Apache 2.0, Formance Ledger under MIT. They were
installed from the official release files with checksums checked. Docker was not available, so Formance Ledger was
built from its source at tag v2.4.19. PostgreSQL 16 served as the database for Fineract, Keycloak and Formance.

## What each one showed

**Fineract** (`tools/stack-check/tests/fineract_test.py`):
- Turned on the AED, EUR, USD and GBP currencies and made an AED savings product.
- Made two customers, then opened, approved and activated their accounts.
- Deposited 1,000, withdrew 100 and transferred 250 between the two accounts.
- **Refused an overdraft.**
- Showed the balance of 650 and each posting with its running balance.

**Formance Ledger** (`formance_test.py`):
- Added AED 1,000.00 as 100000 fils: whole numbers, no rounding errors.
- **A retry with the same `Idempotency-Key` did not pay twice.** The same reference twice was refused.
- A transfer and its fee went in one atomic transaction.
- **Overdraft refused** (`INSUFFICIENT_FUND`).
- Cancel is a revert: an opposite transaction, so the history stays.
- AED → EUR exchange: both legs in one transaction.
- Every currency balances to exactly zero (double entry).

**Keycloak** (`keycloak_test.py`):
- Realm `diraco`, with a public client `diro` that requires PKCE S256 and the redirect `diro://auth/callback`,
  the same callback as `DiracoServices.authCallbackURL`.
- A confidential `diraco-broker` client whose secret stays on the server, like DiracoAuth's broker.
- **A code with the wrong PKCE verifier is refused**, and a code cannot be used again.
- Tokens are RS256-signed, and the public keys (JWKS) are published for the backend to check them.
- Refresh tokens work.
- **2FA with an authenticator app (TOTP) and passkeys (WebAuthn passwordless) are both available.**
- "Sign out everywhere" ends every session, so old refresh tokens stop working.
- **Six wrong passwords lock the account for a time**, and even the right password is refused while it is locked.

**Kafka** (`kafka_test.sh`):
- Created topics for transfers, notifications and ledger postings.
- Sent status events with `acks=all` and an idempotent producer.
- Events with the same account key stay in order (created → screening → sent → completed).
- After a restart a service does not get the same events again.
- A second service (audit) reads the same events on its own.

**Diro's API on the stack** (`tools/stack-check/gateway/gateway.py` and `tests/gateway_test.py`):
- Two test users signed in through Keycloak with PKCE.
- Their tokens carry a `customer_ref` claim. **One customer's token on another customer's reference gets 403.**
  A missing or altered token gets 401, which Diro shows as "signed out".
- The money lives in Formance; every status change goes to Kafka.
- These endpoints worked as Diro calls them: `overview`, `accounts` (list and open), `activity` (paged, newest
  first, signed amounts and balance after), `transfers` (send, list, one with its history, cancel).
- A retry with the same `Idempotency-Key` returns the first transfer, so the money goes once.
- Errors come back as `{"error":{"message":…}}`, which Diro shows as-is.
- With `?core=fineract`, accounts and activity came from Fineract instead and fitted the same types.

## What the check found (for the Diraco Pay backend)

1. **UUIDs come from Diro in upper case.** Swift's `uuidString` gives `1CF4CA95-…`, so the backend must compare
   IDs without regard to case. The first gateway run missed this, and the activity filter came back empty.
2. **Follow Diro's status rules.** Diro allows cancelling only in *created*, *screening* or *awaiting approval*
   (`TransferStatus.canCancel`). It ignores moves it does not allow, such as *processing* → *cancelled*, and also
   *screening* → *completed*. So even an instant Diro-to-Diro transfer must go *created → screening → processing →
   completed* (CI caught this; the status page still shows the shorter list from `TransferStatus.steps`).
3. **Money in flight goes to a transit account**, not straight to the receiver. The first run booked it straight
   across, so after a cancel the receiver saw +100 and then −100.
4. **The customer comes from the token, not only from the URL.** The backend must check that `{ref}` in the path
   matches the signed-in person (the `customer_ref` claim).
5. **Dates:** Formance sends six fraction digits (`…41.814752Z`) and Fineract sends dates without a time. Diro's
   `BankingDTO.parseDate` handles both; `StackReplyTests` checks this on macOS in CI.

## What none of the four provides

These Diro features need other services or a licensed partner; the gateway answers them with 501:

| Diro feature | Needs |
|---|---|
| Cards (freeze, limits, virtual cards) | A card issuing processor and a scheme licence or partner |
| Exchange rates and quotes (`quotes`) | A rate source and a pricing service (Formance can book an FX deal it is given, but has no rates) |
| Beneficiaries and sanctions screening | A screening service and lists |
| Payments to other banks (Aani, UAEFTS, SWIFT) | Payment rails through a licensed bank or partner |
| Push notifications | APNs (Kafka carries the events, it does not deliver them to phones) |
| Identity checks (KYC) | A KYC provider |

See `docs/BACKEND-AND-COMPLIANCE.md` for everything a licensed setup needs.

## Fineract or Formance?

Pick **one** as the record of the money, not both:
- **Formance Ledger** fits Diro's accounts closely: wallet-style accounts in several currencies, idempotency built
  in, and atomic multi-leg transactions for fees and exchange. It is light, but the products (fees, limits,
  interest) have to be built around it.
- **Apache Fineract** is a complete core banking system: customers, savings and loan products, interest, and
  general-ledger accounting. It is heavy (Java 25, about 2 GB of memory), and its API is far from Diro's, so the
  translation layer is larger.

Keycloak (sign-in) and Kafka (events) work with either.

## How it connects to the app

The app needs no change: it already speaks the API the gateway serves. To connect it to a real backend, fill in
`diroAccountBaseURL`, `bankingCustomerReference` and `diroAccessToken()` in `Diro/DiracoServices.swift` (see
`docs/BACKEND-AND-COMPLIANCE.md`). The gateway itself is a test prototype. Production belongs in the Diraco Pay
backend, with:
- TLS everywhere;
- Keycloak in production mode with its own admin password;
- Kafka with three or more brokers, TLS and SASL;
- Fineract's demo login removed;
- secrets in a vault, never in the app or in git.

## Run it again

See [`tools/stack-check/README.md`](../tools/stack-check/README.md).
