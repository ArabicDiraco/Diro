#!/bin/bash
# Starts the four products on this machine for the check (local test only: plain http, demo passwords, localhost).
# Needs: Java 25 (Fineract 1.16), Java 21+ (Keycloak, Kafka), PostgreSQL 16 on $PGPORT with databases
# fineract_tenants, fineract_default, keycloak, ledger. Unpack the downloads into $STACK (see README.md).
set -e
STACK=${STACK:?set STACK to the folder with the unpacked downloads}; PGPORT=${PGPORT:-5433}; PGPW=${PGPASSWORD:-postgres}
JAVA25=${JAVA25:-/usr/lib/jvm/java-25-openjdk-amd64/bin/java}; mkdir -p $STACK/logs; cd $STACK
setsid nohup env FINERACT_HIKARI_DRIVER_SOURCE_CLASS_NAME=org.postgresql.Driver FINERACT_HIKARI_JDBC_URL=jdbc:postgresql://localhost:$PGPORT/fineract_tenants \
  FINERACT_HIKARI_USERNAME=postgres FINERACT_HIKARI_PASSWORD=$PGPW FINERACT_DEFAULT_TENANTDB_HOSTNAME=localhost FINERACT_DEFAULT_TENANTDB_PORT=$PGPORT \
  FINERACT_DEFAULT_TENANTDB_UID=postgres FINERACT_DEFAULT_TENANTDB_PWD=$PGPW FINERACT_DEFAULT_TENANTDB_NAME=fineract_default FINERACT_DEFAULT_TENANTDB_CONN_PARAMS= \
  FINERACT_SERVER_SSL_ENABLED=false FINERACT_SERVER_PORT=8443 FINERACT_DEFAULT_TENANTDB_TIMEZONE=Asia/Dubai \
  $JAVA25 -Xmx2g -jar apache-fineract-bin-1.16.1/fineract-provider-1.16.1.jar > logs/fineract.log 2>&1 < /dev/null &
(cd keycloak-26.8.2 && setsid nohup env KC_BOOTSTRAP_ADMIN_USERNAME=admin KC_BOOTSTRAP_ADMIN_PASSWORD=${KC_ADMIN_PASSWORD:-admin} bin/kc.sh start-dev --http-port 8080 \
  --db postgres --db-url jdbc:postgresql://localhost:$PGPORT/keycloak --db-username postgres --db-password $PGPW > $STACK/logs/keycloak.log 2>&1 < /dev/null &)
setsid nohup bin/ledger serve --postgres-uri "postgres://postgres:$PGPW@localhost:$PGPORT/ledger?sslmode=disable" --bind 127.0.0.1:3068 --auto-upgrade > logs/ledger.log 2>&1 < /dev/null &
if [ ! -f kafka-data/meta.properties ]; then
  kafka_2.13-4.4.0/bin/kafka-storage.sh format --standalone -t "$(kafka_2.13-4.4.0/bin/kafka-storage.sh random-uuid)" -c kafka_2.13-4.4.0/config/server.properties \
    --override log.dirs=$STACK/kafka-data > logs/kafka-format.log 2>&1; fi
setsid nohup kafka_2.13-4.4.0/bin/kafka-server-start.sh kafka_2.13-4.4.0/config/server.properties --override log.dirs=$STACK/kafka-data > logs/kafka.log 2>&1 < /dev/null &
echo "Starting. Fineract takes about 2 minutes (logs in $STACK/logs)."
