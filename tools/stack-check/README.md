# Stack check

The scripts behind [`docs/BACKEND-STACK-CHECK.md`](../../docs/BACKEND-STACK-CHECK.md). They are for a local test
machine only (plain http, demo passwords, localhost), are not part of the app, and move no real money.

## Install

Put these downloads into one folder and set `STACK` to it:
- **Fineract** 1.16.1: `apache-fineract-bin-1.16.1.tar.gz` from downloads.apache.org, unpacked.
- **Kafka** 4.4.0: `kafka_2.13-4.4.0.tgz` from downloads.apache.org, unpacked.
- **Keycloak** 26.8.2: `keycloak-quarkus-dist-26.8.2.zip` (Maven Central, `org.keycloak:keycloak-quarkus-dist`),
  unpacked as `keycloak-26.8.2`.
- **Formance Ledger** 2.4.19: `git clone --branch v2.4.19 https://github.com/formancehq/ledger`, then
  `go build -o $STACK/bin/ledger .`

Check each download against its published checksum.

You also need:
- Java 25 (Fineract 1.16 needs it; Keycloak and Kafka run on it too).
- PostgreSQL 16 on port 5433 (`PGPORT`), with the databases `fineract_tenants`, `fineract_default`, `keycloak`
  and `ledger`.
- Python 3 with PyJWT and cryptography (`pip install pyjwt cryptography`).

## Run

```sh
STACK=/path/to/stack tools/stack-check/start-local.sh   # wait about 2 minutes for Fineract
STACK=/path/to/stack tools/stack-check/run-all.sh
```

`run-all.sh` runs the five checks in this order:

| Script | Checks | Port |
|---|---|---|
| `tests/fineract_test.py` | Fineract | 8443 |
| `tests/formance_test.py` | Formance Ledger | 3068 |
| `tests/keycloak_test.py` | Keycloak | 8080 |
| `tests/kafka_test.sh` | Kafka | 9092 |
| `tests/gateway_test.py` | Diro's API through `gateway/gateway.py` | 8099 |

The Keycloak check deletes and recreates the realm `diraco`.

The gateway check saves the gateway's replies. `gateway/make_swift_test.py` then writes them into
`Packages/DiracoKit/Tests/DiroBankingTests/StackReplyTests.swift`, which decodes them with Diro's own
`BankingDTO.decoder` in `swift test`.

You can change the local passwords with `KC_ADMIN_PASSWORD`, `FINERACT_LOGIN` (user:password) and `PGPASSWORD`.
