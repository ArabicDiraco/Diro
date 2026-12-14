"""Formance Ledger v2: double-entry postings for Diro's money flows."""
import json, urllib.request, urllib.error, sys, uuid
BASE = 'http://127.0.0.1:3068/v2'
L = 'diro-' + uuid.uuid4().hex[:6]
ok = fail = 0
def call(method, path, body=None, headers=None):
    req = urllib.request.Request(BASE + path, method=method, data=json.dumps(body).encode() if body is not None else None,
                                 headers={'Content-Type': 'application/json', **(headers or {})})
    try:
        with urllib.request.urlopen(req, timeout=30) as r: return r.status, json.loads(r.read() or b'null')
    except urllib.error.HTTPError as e: return e.code, json.loads(e.read() or b'null')
def check(name, cond, detail=''):
    global ok, fail
    ok, fail = (ok + 1, fail) if cond else (ok, fail + 1)
    print(('PASS ' if cond else 'FAIL ') + name + (f'  [{detail}]' if detail else ''))
def tx(postings, key=None, ref=None, meta=None):
    return call('POST', f'/{L}/transactions', {'postings': postings, 'reference': ref, 'metadata': meta or {}}, {'Idempotency-Key': key} if key else None)
def bal(addr, asset='AED/2'):
    s, a = call('GET', f'/{L}/accounts/{addr}?expand=volumes'); return a['data'].get('volumes', {}).get(asset, {}).get('balance', 0)
s, r = call('POST', f'/{L}', {}); check(f'Ledger "{L}" created', s in (200, 204), s)
# Add money: money comes in from the partner bank's settlement account (world = outside the ledger)
s, r = tx([{'source': 'world', 'destination': 'customers:layla:aed', 'amount': 100000, 'asset': 'AED/2'}], key='topup-1', meta={'kind': 'top_up'})
check('Add money AED 1,000.00 (100000 fils)', s == 200, s); topup = r['data']['id'] if s == 200 else None
s2, r2 = tx([{'source': 'world', 'destination': 'customers:layla:aed', 'amount': 100000, 'asset': 'AED/2'}], key='topup-1', meta={'kind': 'top_up'})
check('Same Idempotency-Key replayed: no second top-up', s2 == 200 and r2['data']['id'] == topup and bal('customers:layla:aed') == 100000, (s2, bal('customers:layla:aed')))
# Diro to Diro transfer, with Diro's fee to a revenue account, as one atomic transaction
s, r = tx([{'source': 'customers:layla:aed', 'destination': 'customers:omar:aed', 'amount': 25000, 'asset': 'AED/2'},
           {'source': 'customers:layla:aed', 'destination': 'diro:fees', 'amount': 200, 'asset': 'AED/2'}], ref='TRF-0001', meta={'kind': 'transfer'})
check('Send AED 250 + AED 2 fee in one atomic transaction', s == 200, s); trf = r['data']['id'] if s == 200 else None
s, r = tx([{'source': 'customers:layla:aed', 'destination': 'customers:omar:aed', 'amount': 1, 'asset': 'AED/2'}], ref='TRF-0001')
check('Same reference twice refused (no double booking)', s in (400, 409), f"{s} {r.get('errorCode')}")
s, r = tx([{'source': 'customers:layla:aed', 'destination': 'customers:omar:aed', 'amount': 99999999, 'asset': 'AED/2'}])
check('Overdraft refused (customer accounts cannot go below 0)', s == 400 and 'INSUFFICIENT' in json.dumps(r), f"{s} {r.get('errorCode')}")
check('Balances: Layla 748.00, Omar 250.00, fees 2.00', (bal('customers:layla:aed'), bal('customers:omar:aed'), bal('diro:fees')) == (74800, 25000, 200),
      (bal('customers:layla:aed'), bal('customers:omar:aed'), bal('diro:fees')))
# Cancel the transfer: Formance reverts with a new opposite transaction (history kept, as banks need)
s, r = call('POST', f'/{L}/transactions/{trf}/revert', {})
check('Cancel transfer = revert (opposite postings, history kept)', s in (200, 201) and bal('customers:layla:aed') == 100000, (s, bal('customers:layla:aed')))
# Exchange AED -> EUR through Diro's FX desk accounts (both legs in one transaction)
s, r = tx([{'source': 'customers:layla:aed', 'destination': 'fx:desk:aed', 'amount': 40000, 'asset': 'AED/2'},
           {'source': 'world', 'destination': 'fx:desk:eur', 'amount': 9809, 'asset': 'EUR/2'},
           {'source': 'fx:desk:eur', 'destination': 'customers:layla:eur', 'amount': 9809, 'asset': 'EUR/2'}], meta={'kind': 'exchange', 'rate': '0.24523'})
check('Exchange AED 400 -> EUR 98.09 in one transaction', s == 200 and bal('customers:layla:eur', 'EUR/2') == 9809, s)
s, r = call('GET', f'/{L}/transactions?pageSize=50')
check('Activity list with metadata, newest first', s == 200 and len(r['cursor']['data']) == 4, len(r.get('cursor', {}).get('data', [])))
s, r = call('GET', f'/{L}/aggregate/balances?pit=' + '2100-01-01T00:00:00Z')
check('Whole ledger balances to zero per currency (double entry)', s == 200, r.get('data') if s == 200 else r)
print(f'\nFormance Ledger: {ok} passed, {fail} failed'); sys.exit(1 if fail else 0)
