"""Test gateway: Diro's banking API (/api/v1/banking/customers/{ref}/...) on Keycloak + Formance Ledger + Kafka,
with Apache Fineract as an optional core for accounts and activity.

A prototype to check fit, not production code. In the real setup this layer is the Diraco Pay backend.
Money: Formance (double entry, integer minor units). Login: Keycloak tokens (RS256, checked against JWKS).
Events: every transfer status change goes to Kafka topic diro.transfers.events.
"""
import json, os, re, subprocess, threading, uuid, datetime, urllib.request, urllib.error, base64
from decimal import Decimal
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from urllib.parse import urlparse, parse_qs
import jwt  # PyJWT

LEDGER_URL = os.environ.get('LEDGER_URL', 'http://127.0.0.1:3068/v2')
LEDGER = os.environ['DIRO_LEDGER']
ISSUER = os.environ.get('KC_ISSUER', 'http://localhost:8080/realms/diraco')
FINERACT = os.environ.get('FINERACT_URL', 'http://localhost:8443/fineract-provider/api/v1')
KAFKA_BIN = os.environ['KAFKA_BIN']
NS = uuid.UUID('6f1c1d5e-6a43-4d55-9a3a-1f0b7d0c2a11')
ASSET = lambda ccy: f'{ccy}/2'
jwks = jwt.PyJWKClient(f'{ISSUER}/protocol/openid-connect/certs')
lock = threading.Lock()
accounts = {}    # account id -> {ref, currency, name, number, address}
transfers = {}   # transfer id -> transfer dict (workflow state; money itself lives in Formance)
by_key = {}
ledger_tx = {}  # transfer id -> Formance transaction id      # (ref, idempotency key) -> transfer id

# Kafka: one long-running producer, fed line by line ("key|json").
producer = subprocess.Popen([f'{KAFKA_BIN}/kafka-console-producer.sh', '--bootstrap-server', 'localhost:9092', '--topic', 'diro.transfers.events',
                             '--reader-property', 'parse.key=true', '--reader-property', 'key.separator=|',
                             '--command-property', 'acks=all', '--command-property', 'enable.idempotence=true'],
                            stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, text=True)

def now(): return datetime.datetime.now(datetime.timezone.utc).isoformat(timespec='milliseconds').replace('+00:00', 'Z')
def money(minor): return str((Decimal(minor) / 100).quantize(Decimal('0.01')))
def minor(text):
    d = Decimal(text)
    if d <= 0 or d != d.quantize(Decimal('0.01')): raise ValueError('amount')
    return int(d * 100)

def ledger(method, path, body=None, headers=None):
    req = urllib.request.Request(f'{LEDGER_URL}/{LEDGER}{path}', method=method, data=json.dumps(body).encode() if body is not None else None,
                                 headers={'Content-Type': 'application/json', **(headers or {})})
    try:
        with urllib.request.urlopen(req, timeout=20) as r: return r.status, json.loads(r.read() or b'null')
    except urllib.error.HTTPError as e: return e.code, json.loads(e.read() or b'null')

def fineract(path):
    req = urllib.request.Request(f'{FINERACT}{path}', headers={'Fineract-Platform-TenantId': 'default',
                                 'Authorization': 'Basic ' + base64.b64encode(os.environ.get('FINERACT_LOGIN', 'mifos:password').encode()).decode()})
    with urllib.request.urlopen(req, timeout=20) as r: return json.loads(r.read())

def balance(address, ccy):
    _, a = ledger('GET', f'/accounts/{address}?expand=volumes')
    return (a or {}).get('data', {}).get('volumes', {}).get(ASSET(ccy), {}).get('balance', 0)

def account_dto(aid, a):
    b = money(balance(a['address'], a['currency']))
    return {'id': aid, 'number': a['number'], 'name': a['name'], 'currency': a['currency'], 'kind': 'current', 'status': 'active',
            'balance': {'available': b, 'ledger': b, 'held': '0.00'}}

def activity_for(ref, only=None):
    out = []
    for aid, a in accounts.items():
        if a['ref'] != ref or (only and aid != only): continue
        _, r = ledger('GET', '/transactions?pageSize=100&expand=volumes', {'$match': {'account': a['address']}})
        for tx in r['cursor']['data']:
            for i, p in enumerate(tx['postings']):
                if a['address'] not in (p['source'], p['destination']) or p['asset'] != ASSET(a['currency']): continue
                sign = -1 if p['source'] == a['address'] else 1
                md = tx.get('metadata', {})
                out.append({'postingId': str(uuid.uuid5(NS, f"{LEDGER}/{tx['id']}/{i}")), 'transactionId': str(uuid.uuid5(NS, f"{LEDGER}/{tx['id']}")),
                            'transactionReference': tx.get('reference') or f"TX-{tx['id']:08d}", 'kind': md.get('kind', 'posting'),
                            'description': md.get('description', md.get('kind', '')), 'amount': money(sign * p['amount']), 'currency': a['currency'],
                            'balanceAfter': money(tx['postCommitVolumes'][a['address']][p['asset']]['balance']), 'accountId': aid,
                            'postedAtUtc': tx['timestamp'], 'transferId': md.get('transferId') or None, 'cardId': None})
    return sorted(out, key=lambda x: x['postedAtUtc'], reverse=True)

def event(t, to, reason=None):
    frm = t['status']; t['status'] = to; t['statusReason'] = reason
    t['history'].append({'fromStatus': frm, 'toStatus': to, 'reason': reason, 'atUtc': now()})
    t['canCancel'] = to in ('created', 'screening', 'awaitingApproval')  # same as Diro's TransferStatus.canCancel
    if to in ('completed', 'cancelled', 'failed'): t['completedAtUtc'] = now()
    producer.stdin.write(t['fromAccountId'] + '|' + json.dumps({'transferId': t['id'], 'status': to, 'amount': t['amount'], 'currency': t['currency'], 'atUtc': now()}) + '\n')
    producer.stdin.flush()

class Api(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def send(self, status, body=None):
        data = b'' if body is None else json.dumps(body).encode()
        self.send_response(status); self.send_header('Content-Type', 'application/json'); self.send_header('Content-Length', str(len(data))); self.end_headers()
        self.wfile.write(data)
    def fail(self, status, code, message): self.send(status, {'error': {'code': code, 'message': message}})

    def route(self, method):
        u = urlparse(self.path); q = {k: v[0] for k, v in parse_qs(u.query).items()}
        m = re.fullmatch(r'/api/v1/banking/customers/([A-Za-z0-9_-]+)/(.+)', u.path)
        if u.path == '/test/seed' and method == 'POST': return self.seed()
        if not m: return self.fail(404, 'not_found', 'No such endpoint.')
        ref, path = m.groups()
        auth = self.headers.get('Authorization', '')
        try:
            claims = jwt.decode(auth.removeprefix('Bearer '), jwks.get_signing_key_from_jwt(auth.removeprefix('Bearer ')).key,
                                algorithms=['RS256'], issuer=ISSUER, options={'verify_aud': False})
        except Exception:
            return self.fail(401, 'unauthorized', 'Sign in again.')
        if claims.get('azp') != 'diro' or claims.get('customer_ref') != ref:
            return self.fail(403, 'forbidden', 'This is not your customer reference.')
        body = json.loads(self.rfile.read(int(self.headers.get('Content-Length') or 0)) or b'{}') if method in ('POST', 'PATCH') else {}
        core = q.get('core', 'formance')
        with lock:
            if core == 'fineract' and method == 'GET' and path in ('accounts', 'activity', 'overview'): return self.fineract_view(ref, path)
            if path == 'accounts' and method == 'GET':
                return self.send(200, [account_dto(i, a) for i, a in accounts.items() if a['ref'] == ref])
            if path == 'accounts' and method == 'POST': return self.open_account(ref, body)
            if path == 'activity':
                items = activity_for(ref, (q.get('accountId') or '').lower() or None); page, size = int(q.get('page', 1)), int(q.get('pageSize', 50))
                return self.send(200, {'items': items[(page - 1) * size: page * size], 'total': len(items), 'page': page, 'pageSize': size})
            if path == 'overview':
                return self.send(200, {'accounts': [account_dto(i, a) for i, a in accounts.items() if a['ref'] == ref],
                                       'recent': activity_for(ref)[:10], 'pendingApprovals': 0, 'unreadNotifications': 0})
            if path == 'transfers' and method == 'GET':
                mine = [t for t in transfers.values() if accounts[t['fromAccountId']]['ref'] == ref]
                return self.send(200, {'items': sorted(mine, key=lambda t: t['createdAtUtc'], reverse=True), 'total': len(mine), 'page': 1, 'pageSize': 50})
            if path == 'transfers' and method == 'POST': return self.transfer(ref, body)
            m2 = re.fullmatch(r'transfers/([0-9a-fA-F-]{36})(/cancel)?', path)
            if m2:
                t = transfers.get(m2.group(1).lower())
                if not t or accounts[t['fromAccountId']]['ref'] != ref: return self.fail(404, 'not_found', 'Transfer not found.')
                if not m2.group(2): return self.send(200, t)
                if not t['canCancel']: return self.fail(409, 'cannot_cancel', 'This transfer has already gone to the payment network.')
                s, _ = ledger('POST', f"/transactions/{ledger_tx[t['id']]}/revert", {})
                if s not in (200, 201): return self.fail(502, 'ledger', 'Could not cancel.')
                event(t, 'cancelled', 'Cancelled by you'); return self.send(200, t)
            for unsupported in ('cards', 'quotes', 'beneficiaries', 'notifications'):
                if path.startswith(unsupported): return self.fail(501, 'not_in_stack', f'{unsupported}: none of Fineract, Formance, Keycloak or Kafka provides this.')
            return self.fail(404, 'not_found', 'No such endpoint.')

    def open_account(self, ref, body):
        ccy = str(body.get('currency', '')).upper()
        if ccy not in ('AED', 'USD', 'EUR', 'GBP'): return self.fail(400, 'currency', 'This currency is not offered.')
        if any(a['ref'] == ref and a['currency'] == ccy for a in accounts.values()): return self.fail(409, 'exists', f'You already have a {ccy} account.')
        aid = str(uuid.uuid4()); number = f'{len(accounts) + 1:012d}'
        accounts[aid] = {'ref': ref, 'currency': ccy, 'name': body.get('name') or f'{ccy} account', 'number': number, 'address': f'customers:{ref}:{ccy.lower()}'}
        ledger('POST', f'/accounts/customers:{ref}:{ccy.lower()}/metadata', {'accountId': aid, 'number': number, 'customer': ref})
        return self.send(201, account_dto(aid, accounts[aid]))

    def transfer(self, ref, body):
        key = self.headers.get('Idempotency-Key') or body.get('idempotencyKey')
        if not key: return self.fail(400, 'idempotency_key', 'Idempotency-Key is required.')
        if (ref, key) in by_key: return self.send(200, transfers[by_key[(ref, key)]])  # a retry gets the first transfer back
        src = accounts.get(body.get('fromAccountId', '').lower())
        if not src or src['ref'] != ref: return self.fail(404, 'not_found', 'Account not found.')
        try: amt = minor(body.get('amount', ''))
        except Exception: return self.fail(400, 'amount', 'Amount must be a positive decimal string with 2 decimals.')
        dest = next((i for i, a in accounts.items() if a['number'] == body.get('toAccountNumber')), None)
        if body.get('type') == 'external' or not dest:
            return self.fail(501, 'not_in_stack', 'Payments to other banks need a payment rail (UAEFTS, Aani, SWIFT) and sanctions screening: not in this stack.')
        if accounts[dest]['currency'] != src['currency']: return self.fail(501, 'not_in_stack', 'FX quotes and rates are not in this stack.')
        tid = str(uuid.uuid4()); reference = 'TRF-' + tid[:8].upper()
        t = {'id': tid, 'reference': reference, 'type': 'internal', 'fromAccountId': body['fromAccountId'].lower(), 'toAccountNumber': accounts[dest]['number'],
             'beneficiaryName': None, 'amount': money(amt), 'currency': src['currency'], 'creditAmount': money(amt), 'creditCurrency': src['currency'],
             'fxRate': None, 'fee': '0.00', 'description': body.get('description'), 'status': 'created', 'statusReason': None, 'rail': 'book',
             'providerReference': None, 'canCancel': True, 'createdAtUtc': now(), 'completedAtUtc': None, 'history': []}
        s, r = ledger('POST', '/transactions', {'reference': reference, 'postings': [{'source': src['address'], 'destination': f'transit:{tid[:8]}', 'amount': amt, 'asset': ASSET(src['currency'])}],
                                                'metadata': {'kind': 'transfer', 'transferId': tid, 'description': body.get('description') or 'Transfer'}}, {'Idempotency-Key': f'{ref}/{key}'})
        if s != 200:
            code = (r or {}).get('errorCode', '')
            return self.fail(422 if code == 'INSUFFICIENT_FUND' else 502, 'insufficient_funds' if code == 'INSUFFICIENT_FUND' else 'ledger',
                             'Not enough money in this account.' if code == 'INSUFFICIENT_FUND' else 'The ledger refused this.')
        ledger_tx[tid] = r['data']['id']; transfers[tid] = t; by_key[(ref, key)] = tid
        event(t, 'screening')  # Diro's steps for rail book: created, screening, completed. The money waits in transit:{id}: gone from the sender, not yet with the receiver
        if not body.get('holdForTest'): self.settle(t, dest)  # book transfers settle at once
        return self.send(201, t)

    def settle(self, t, dest):
        amt = minor(t['amount'])
        ledger('POST', '/transactions', {'reference': t['reference'] + '-S', 'postings': [{'source': f"transit:{t['id'][:8]}", 'destination': accounts[dest]['address'],
               'amount': amt, 'asset': ASSET(t['currency'])}], 'metadata': {'kind': 'transfer', 'transferId': t['id'], 'description': t['description'] or 'Transfer'}})
        event(t, 'processing')  # Diro does not allow screening -> completed (StatusHistory), so processing comes first
        event(t, 'completed')

    def fineract_view(self, ref, path):
        ids = json.load(open(os.environ['FINERACT_IDS']))
        out_acc, out_act = [], []
        for name, sid in (('a1', ids['a1']),):
            sa = fineract(f'/savingsaccounts/{sid}?associations=transactions')
            aid = str(uuid.uuid5(NS, f'fineract/savings/{sid}'))
            b = str(Decimal(str(sa['summary']['availableBalance'])).quantize(Decimal('0.01')))
            out_acc.append({'id': aid, 'number': sa['accountNo'], 'name': sa['savingsProductName'], 'currency': sa['currency']['code'], 'kind': 'savings',
                            'status': 'active' if sa['status']['active'] else sa['status']['value'].lower(),
                            'balance': {'available': b, 'ledger': str(Decimal(str(sa['summary']['accountBalance'])).quantize(Decimal('0.01'))), 'held': '0.00'}})
            for tx in sa.get('transactions', []):
                y, mo, d = tx['date']; out_sign = -1 if tx['transactionType'].get('withdrawal') or tx['transactionType'].get('transferOut', False) or tx['transactionType']['value'].lower().startswith('withdraw') else 1
                if 'transfer' in tx['transactionType']['value'].lower() and tx.get('transfer') and tx['transfer'].get('fromAccount', {}).get('id') == sid: out_sign = -1
                out_act.append({'postingId': str(uuid.uuid5(NS, f"fineract/tx/{tx['id']}")), 'transactionId': str(uuid.uuid5(NS, f"fineract/tx/{tx['id']}")),
                                'transactionReference': f"FIN-{tx['id']:08d}", 'kind': tx['transactionType']['value'].lower().replace(' ', '_'),
                                'description': tx['transactionType']['value'], 'amount': str((out_sign * Decimal(str(tx['amount']))).quantize(Decimal('0.01'))),
                                'currency': tx['currency']['code'], 'balanceAfter': str(Decimal(str(tx['runningBalance'])).quantize(Decimal('0.01'))),
                                'accountId': aid, 'postedAtUtc': f'{y:04d}-{mo:02d}-{d:02d}T00:00:00Z', 'transferId': None, 'cardId': None})
        if path == 'accounts': return self.send(200, out_acc)
        if path == 'activity': return self.send(200, {'items': out_act, 'total': len(out_act), 'page': 1, 'pageSize': 50})
        return self.send(200, {'accounts': out_acc, 'recent': out_act[:10], 'pendingApprovals': 0, 'unreadNotifications': 0})

    def seed(self):  # test only: money arrives from outside (like a salary)
        b = json.loads(self.rfile.read(int(self.headers.get('Content-Length') or 0)))
        a = accounts[b['accountId']]
        s, _ = ledger('POST', '/transactions', {'postings': [{'source': 'world', 'destination': a['address'], 'amount': minor(b['amount']), 'asset': ASSET(a['currency'])}],
                                                'metadata': {'kind': 'incoming', 'description': b.get('description', 'Salary')}})
        return self.send(201 if s == 200 else 502, {})

    def do_GET(self): self.route('GET')
    def do_POST(self): self.route('POST')
    def do_PATCH(self): self.route('PATCH')
    def do_DELETE(self): self.route('DELETE')

if __name__ == '__main__':
    print('gateway on :8099', flush=True)
    ThreadingHTTPServer(('127.0.0.1', 8099), Api).serve_forever()
