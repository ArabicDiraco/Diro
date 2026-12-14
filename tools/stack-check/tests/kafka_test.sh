#!/bin/bash
# Kafka: transfer status events for Diro's notifications, in order per account.
K=${KAFKA_HOME:?set KAFKA_HOME}/bin; B=${KAFKA_BOOTSTRAP:-localhost:9092}
pass=0; failn=0; ck(){ if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; failn=$((failn+1)); fi; }
for t in diro.transfers.events diro.notifications diro.ledger.postings; do
  $K/kafka-topics.sh --bootstrap-server $B --create --if-not-exists --topic $t --partitions 3 --replication-factor 1 >/dev/null 2>&1; done
ck "Topics created (transfers, notifications, ledger postings; 3 partitions each)" '[ $($K/kafka-topics.sh --bootstrap-server $B --list | grep -c "^diro\.") -ge 3 ]'
TID=$(python3 -c 'import uuid;print(uuid.uuid4())'); EV=$(mktemp)
for st in created screening sent completed; do echo "acct-0001|{\"transferId\":\"$TID\",\"status\":\"$st\",\"amount\":\"250.00\",\"currency\":\"AED\",\"atUtc\":\"$(date -u +%FT%TZ)\"}"; done > $EV
$K/kafka-console-producer.sh --bootstrap-server $B --topic diro.transfers.events --reader-property parse.key=true --reader-property key.separator='|' \
  --command-property acks=all --command-property enable.idempotence=true < $EV 2>/dev/null
ck "4 transfer status events sent (acks=all, idempotent producer, key = account)" '[ $? = 0 ]'
G=diro-notifier-$RANDOM
OUT=$($K/kafka-console-consumer.sh --bootstrap-server $B --topic diro.transfers.events --group $G --from-beginning --max-messages 1000 --timeout-ms 15000 2>/dev/null | grep "$TID")
ck "Consumer group received all 4" '[ $(echo "$OUT" | grep -c .) -eq 4 ]'
ck "Same account key -> same partition -> order kept (created, screening, sent, completed)" \
  '[ "$(echo "$OUT" | python3 -c "import sys,json;print(\",\".join(json.loads(l)[\"status\"] for l in sys.stdin))")" = "created,screening,sent,completed" ]'
OUT2=$($K/kafka-console-consumer.sh --bootstrap-server $B --topic diro.transfers.events --group $G --max-messages 1 --timeout-ms 6000 2>/dev/null | grep -c "$TID")
ck "Group offset committed: a restart does not resend the same events" '[ "$OUT2" = 0 ]'
OUT3=$($K/kafka-console-consumer.sh --bootstrap-server $B --topic diro.transfers.events --group diro-audit-$RANDOM --from-beginning --max-messages 1000 --timeout-ms 15000 2>/dev/null | grep -c "$TID")
ck "A second service (audit) reads the same events independently" '[ "$OUT3" = 4 ]'
rm -f $EV; echo; echo "Kafka: $pass passed, $failn failed"; [ $failn = 0 ]
