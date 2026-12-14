#!/bin/bash
# Runs every check; the gateway check also writes the replies Diro's Swift test decodes.
set -u; HERE=$(cd "$(dirname "$0")" && pwd); STACK=${STACK:?set STACK}; export KAFKA_HOME=${KAFKA_HOME:-$STACK/kafka_2.13-4.4.0}
export FINERACT_IDS=$STACK/fineract_ids.json KAFKA_BIN=$KAFKA_HOME/bin FIXTURES=$STACK/fixtures; mkdir -p $FIXTURES; rc=0
python3 -I $HERE/tests/fineract_test.py || rc=1
python3 -I $HERE/tests/formance_test.py || rc=1
python3 -I $HERE/tests/keycloak_test.py || rc=1
$HERE/tests/kafka_test.sh 2>&1 | grep -v 'Picked up' || rc=1
L=diro-gw-$(date +%s); curl -s -XPOST http://127.0.0.1:3068/v2/$L -d '{}' -o /dev/null
DIRO_LEDGER=$L python3 -I $HERE/gateway/gateway.py > $STACK/logs/gateway.log 2>&1 & GW=$!; sleep 4
python3 -I $HERE/tests/gateway_test.py || rc=1
kill $GW
python3 -I $HERE/gateway/make_swift_test.py $FIXTURES $HERE/gateway/StackReplyTests.swift.tpl $HERE/../../Packages/DiracoKit/Tests/DiroBankingTests/StackReplyTests.swift
exit $rc
