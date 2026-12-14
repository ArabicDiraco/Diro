# Arabic Diraco crypto wallet: audit, choices and architecture (phases 1 and 2)

Written on 14 December 2026, before any wallet code. This is an engineering report, not legal advice. **Nothing here
moves real crypto.** Development uses test networks only, and mainnet stays locked until the checks in
[Before mainnet](#before-mainnet) are done.

## Decisions made with you

| Question | Decision |
|---|---|
| Wallet model | **Protected (co-signed) wallet, 2 of 3 keys:** a key on the phone, a Diraco policy key, and the customer's recovery key. Diraco's server enforces the bank-like rules (60-minute hold, whitelist, risk checks) by signing only when they pass. Diraco can never move coins alone. The customer can always leave with the phone key plus the recovery key. |
| Where the rules run | In the **Diraco Pay backend** (ASP.NET Core / C#, PostgreSQL), not only in the app. |

Why co-signing: with a plain self-custodial wallet (Trust Wallet, or Diraco Pay's web wallet), the customer can type
the recovery phrase into any other wallet and send without Diraco. Then no server rule can stop a scammer who has
talked someone into sending. With 2 of 3 keys, every normal send needs Diraco's signature, and Diraco gives it only
after the whitelist, the timer, the questionnaire and the risk score have passed.

## Phase 1: what exists already

**Diro (this app).**
- UIKit, iOS 15 or later. Five tabs: Home, Payments, Activity, Cards, Profile.
- Sign-in through a broker with PKCE. Optional 2FA (TOTP), passkeys and an app lock.
- The house style is in `Bank/BankTheme.swift`: white pages, soft grey panels, navy pill buttons, Plus Jakarta Sans,
  and iOS 26 glass buttons.
- Languages: English, Arabic (RTL), French, Dutch and Spanish.
- `WalletStore` is the sandbox *money* wallet of the bank screens, not crypto. Nothing in the app holds a crypto key
  today.

**Diraco Pay backend** (`DiracoPay/backend`, branch `claude/sharp-dijkstra-ytd64g`):
- A banking sub-ledger: customers, members with roles, accounts, a double-entry ledger, holds, transfers with states,
  four-eyes approval, compliance cases, notifications and an audit chain.
- Sandbox crypto accounts held in that ledger (USDC, BTC, ETH), with address-shape checks and simulated sends.
- Migrations are a list of `CmsMigration` entries. Database triggers keep history tables append-only.
- Baseline before any change: **548 unit tests pass**, plus the banking integration tests (in-memory database).

**Diraco Pay web wallet** (`DiracoPay/WALLET.md`): a self-custodial browser wallet on Tether WDK, with 6 chains, test
networks only and mainnet locked. **The iPhone wallet must derive the same addresses from the same recovery phrase.**
WDK's source shows these paths:

| Chain | Path (account *i*) | Note |
|---|---|---|
| Bitcoin | `m/84'/0'/i'/0/0` (native SegWit) | Same as Trust Wallet Core's default |
| Ethereum, BNB, Polygon, Base, Arbitrum, Optimism, Avalanche | `m/44'/60'/i'/0/0` | Same |
| Solana | `m/44'/501'/i'/0'` | **Differs** from Trust Wallet Core's default `m/44'/501'/i'`, so the app sets this path explicitly |
| TRON | `m/44'/195'/i'/0/0` | Same |

## Open-source code: what was inspected and chosen

The source code was read; the descriptions were not trusted on their own.

| Project | Language | Licence | Finding | Use |
|---|---|---|---|---|
| [Trust Wallet Core](https://github.com/trustwallet/wallet-core) 4.2.9 | C++/Rust with Swift bindings | Apache-2.0 | BIP39/32/44; signing for 168 coins including all 12 we want; Swift package for **iOS 15** (same as Diro); public security audit (2023, in `audit/`); `BitcoinV2` signing | **Chosen** as the on-device key and signing engine |
| [Tether WDK](https://github.com/tetherto) (`wdk-core`, `wdk-wallet-*`) | JavaScript | Apache-2.0 | Good chain modules, but JavaScript (would need a JS runtime inside an iPhone app); already used by the web wallet | **Reference** for derivation paths and behaviour, so web and iPhone match |
| [WalletConnect / Reown `reown-swift`](https://github.com/reown-com/reown-swift) | Swift | **WalletConnect Community License** (not Apache any more) | Free under 500 monthly active users / 2.5M RPC calls; above that a paid commercial licence; must use Reown's network; modifications are assigned to Reown | **Only with your approval** of that licence (see below) |
| [Gem Wallet](https://github.com/gemwalletcom/wallet) | Swift/Kotlin/Rust | **GPL-3.0** | Strong native wallet | **Reference only**; no code copied (GPL would force the app open-source) |
| [CoinSpace](https://github.com/CoinSpace/CoinSpace) | JavaScript (web, Electron, PhoneGap) | MIT | Not native iOS | Reference only |
| [Safe smart account](https://github.com/safe-global/safe-smart-account) | Solidity | LGPL-3.0 | The standard 2-of-3 account on EVM chains | **Chosen for EVM co-signing**: we call Safe contracts already deployed on-chain; no Safe code goes into the app |
| [Squads v4](https://github.com/Squads-Protocol/v4) | Rust (Solana program) | **AGPL-3.0** | Standard Solana multisig | Calling the deployed program only; **legal check needed** before use |
| [NBitcoin](https://github.com/MetacoSA/NBitcoin) | C# | MIT | PSBT parsing and signing, widely used | **Chosen** for the backend's Bitcoin co-signer |
| [Apache Fineract](https://github.com/apache/fineract) | Java | Apache-2.0 | Core banking; not needed for crypto (see `docs/BACKEND-STACK-CHECK.md`) | Not used here |

Every chosen dependency is listed in [Attribution](#attribution), and its notices travel with the app.

## How the protected wallet works on each chain

The same recovery phrase makes the **phone key** (Trust Wallet Core, kept in the Keychain). A separate **recovery key**
is shown once for the customer to write down. Diraco's **policy key** never leaves the server's key store.

| Chain | 2-of-3 mechanism | Diraco signs after the rules pass | Status |
|---|---|---|---|
| Bitcoin | Native P2WSH multisig (`OP_2 … OP_3 OP_CHECKMULTISIG`) | The server reads the PSBT (NBitcoin) and checks that the destination, amount and change match the approved withdrawal | Phase 4, first |
| Ethereum, BNB, Polygon, Base, Arbitrum, Optimism, Avalanche | Safe account, threshold 2, owners = phone, Diraco, recovery | The server decodes the Safe transaction (to, value, ERC-20 transfer data) and signs its EIP-712 hash | Phase 4 |
| TRON | Native account permissions (active permission, threshold 2) | Signs the transaction id after decoding the contract call | Phase 4 |
| Solana | Squads v4 multisig program | As above, after the legal check | After the AGPL check |
| TON, XRP Ledger | XRP: native multisign lists; TON: multisig wallet contract | Later | Expansion |
| **C7** | Not verified yet | – | **Blocked**: see below |

**The customer can always leave:** phone key + recovery key = 2 of 3, without Diraco. The app explains this, and the
recovery screen shows how. A Diraco outage or account closure therefore never locks anyone's coins.

## C7 (CentralDataBase C7)

What the public code shows (`EricksonAtHome/c7-minerd`, MIT):
- X11 proof-of-work;
- a bitcoind-style RPC (`getblockchaininfo`, `generatetoaddress`, default port 13431);
- Base58Check addresses with version byte **28 (0x1C)**, checked on the two example addresses;
- block reward 3.125 C7.

The node itself (`centraldatabased`) is only shipped as a prebuilt Docker image, and its explorer
(blocks.prysel.com) is not reachable from this environment. **Not yet known:**
- the P2SH and WIF version bytes;
- the BIP44 coin type;
- whether it has SegWit;
- the signature hash and transaction format (plain Bitcoin, or Dash-style special transactions);
- the fee rules.

As the brief says, the adapter waits until these are confirmed from the node's source or chain parameters
(`chainparams.cpp`). Guessing would risk coins.

## Bank-like rules, enforced by the server

These are built in the Diraco Pay backend (phase 2 of the backend work). They apply both to the protected wallet's
co-signing and to the sandbox crypto accounts in the banking ledger:

| Rule | How |
|---|---|
| Whitelist | Addresses go PENDING → SECURITY_HOLD (after MFA) → ACTIVE once the **server's** clock passes the waiting time (default 60 min, set per policy). Also SUSPENDED, BLOCKED and REMOVED. Each address is checked for its own network. |
| Timer | Stored as an absolute UTC time on the server. The phone's clock, reinstalling, a new session or a repeated request cannot change it. |
| Questionnaire | Required before the first send to a new address. Answers are stored and scored. Pressure, promised profits, an unknown recipient or "doesn't understand" raise the risk and show a fraud warning. Answers are never treated as proof that a send is safe. |
| Risk score 0–100 | Explainable factors with configurable weights: new address, new device, recent password/email/phone change, failed MFA, unusual amount or frequency, questionnaire flags, scam-list or sanctions hits, an active phone call. 0–24 low, 25–49 extra MFA, 50–74 hold and review, 75–100 blocked and escalated. |
| States | CREATED → QUESTIONNAIRE_PENDING → VERIFICATION_PENDING → SECURITY_HOLD / RISK_REVIEW → APPROVED → SIGNING_PENDING → BROADCAST → CONFIRMED, or REJECTED / CANCELLED. Nothing is co-signed before APPROVED, and a hold is never released automatically if the risk went up in the meantime. |
| Account takeover | Device registration; a hold after a password, email, phone or recovery change; a security lock that stops all outgoing sends until recovery and MFA. A compromised session can't lower the rules: those changes wait for a cooling-off period. |
| Admin | Roles: Security Analyst, Fraud Investigator, Compliance Officer, Security Administrator. Overrides need a reason; high-risk overrides need a second administrator. Everything is in the append-only audit. Admins never see keys, because the server has none of the customer's. |
| Limits | Daily, monthly and per network; idempotency keys; signed provider webhooks. |

## Phone-call scam protection

iOS exposes whether a call is active (`CXCallObserver`, part of CallKit) without a permission prompt and **without
the number or any audio**. The app uses only that yes/no, on the phone. It is never stored or sent, except as one
risk flag ("on a call") when a send is scored. Where the call state is unavailable, there is a manual "I'm on a call"
switch. There is no Android app in this repository, so the Android parts of the brief are not applicable here.

## Account packages and monthly fees

One account platform with **packages**, not separate banks:
- **Basic, Student and Youth:** pay, receive and save.
- **Private:** adds credit card and higher limits.
- **Business:** adds several users with roles, PIN or second-person approval, and invoices.
- **Foundation and Government:** never opened automatically; KYB and authority checks first.

The backend gets pricing plans with capabilities and a server-side monthly billing run:
- the fee is taken from the available balance, never pushing it below zero;
- an idempotency key per account per month, so nobody is charged twice;
- invoices keep the price that applied when they were made;
- retries are limited, and there are no hidden late fees;
- notifications go out 3 days before, on the day, and on success or failure.

The app gets "Account Plan & Fees". Prices are never coded into the app. In the sandbox, a fee is a sandbox ledger
entry; real collection needs the partner bank's debit authorisation.

## Design

The brief asks for both "dark navy and gold" and "follow the existing Arabic Diraco styling". The existing style
wins, as the brief's own rule says: white pages, soft grey panels, navy buttons and the logo colours. Gold is not
introduced.

## Phases

| Phase | Content | State |
|---|---|---|
| 1–2 | This report | Done |
| Backend A | Security rules: whitelist, timer, questionnaire, risk, holds, lock, audit, admin review | Next |
| Backend B | Account packages and monthly billing | After A |
| App 3 | Wallet foundation: Trust Wallet Core, create/import, Keychain with Face ID, WDK-matching paths, known test vectors | After the backend |
| App 4 | Phone-call protection, wallet screens, questionnaire, whitelist, Account Plan & Fees | |
| 4 | Co-signing per chain (Bitcoin first, then Safe on EVM, then TRON) on test networks | |
| 6 | Swaps (0x / 1inch / Jupiter, each only on its chains), NFTs, staking, WalletConnect (after the licence decision) | |
| 7–8 | Testnet runs, threat model, independent review, release | |

## Before mainnet

1. An independent security review of the app's key handling and of the backend co-signer.
2. Legal advice for the UAE (VARA; possibly ADGM): a 2-of-3 wallet where Diraco holds one key may count as a
   regulated activity even though Diraco can't move coins alone.
3. The policy key in a hardware security module or cloud KMS, never in a file or environment variable.
4. Decisions on the WalletConnect Community License and the Squads (AGPL) licence.
5. The C7 chain parameters confirmed.

## Attribution

- Trust Wallet Core: Apache-2.0, © Trust Wallet. Its NOTICE and `LICENSE-3RD-PARTY.txt` go with the app.
- NBitcoin: MIT, © Metaco SA.
- Safe smart account and Squads: called on-chain only, not distributed.
- WDK, CoinSpace and Gem Wallet: read as references; no code copied.
