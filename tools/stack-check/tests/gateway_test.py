"""Diro <-> stack: call the gateway the way Diro/Bank/BankingAPI.swift does, check the replies against BankingDTO."""
import json, urllib.request, urllib.parse, urllib.error, http.cookiejar, re, base64, hashlib, secrets, sys, html, uuid, os, subprocess, time
from decimal import Decimal
KC = 'http://localhost:8080'; R = 'diraco'; GW = 'http://127.0.0.1:8099/api/v1/banking/customers'
FIX = os.environ['FIXTURES']; ok = fail = 0
def check(name, cond, detail=''):
    global ok, fail
    ok, fail = (ok + 1, fail) if cond else (ok, fail + 1)
    print(('PASS ' if cond else 'FAIL ') + name + (f'  [{detail}]' if detail else ''))
class LocalPolicy(http.cookiejar.DefaultCookiePolicy):
    def return_ok_secure(self, c, r): return True
class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k): return None
def req(method, url, body=None, token=None, form=False, opener=None, headers=None):
    h = dict(headers or {}); h['Accept'] = 'application/json'
    if token: h['Authorization'] = 'Bearer ' + token
    data = None
    if body is not None:
        data = urllib.parse.urlencode(body).encode() if form else json.dumps(body).encode()
        h['Content-Type'] = 'application/x-www-form-urlencoded' if form else 'application/json'
    try:
        with (opener or urllib.request.build_opener()).open(urllib.request.Request(url, data=data, method=method, headers=h), timeout=30) as r:
            b = r.read(); return r.status, (json.loads(b) if b[:1] in (b'{', b'[') else b.decode()), r.headers
    except urllib.error.HTTPError as e:
        b = e.read(); return e.code, (json.loads(b) if b[:1] in (b'{', b'[') else b.decode()), e.headers
A = req('POST', f'{KC}/realms/master/protocol/openid-connect/token', {'grant_type': 'password', 'client_id': 'admin-cli', 'username': 'admin', 'password': os.environ.get('KC_ADMIN_PASSWORD', 'admin')}, form=True)[1]['access_token']
ADM = f'{KC}/admin/realms/{R}'
# customer_ref: a user attribute, put into the token by a mapper (so the backend knows whose money it is)
s, up, _ = req('GET', f'{ADM}/users/profile', token=A); up['unmanagedAttributePolicy'] = 'ADMIN_EDIT'; req('PUT', f'{ADM}/users/profile', up, token=A)
cid = req('GET', f'{ADM}/clients?clientId=diro', token=A)[1][0]['id']
req('POST', f'{ADM}/clients/{cid}/protocol-mappers/models', {'name': 'customer_ref', 'protocol': 'openid-connect', 'protocolMapper': 'oidc-usermodel-attribute-mapper',
    'config': {'user.attribute': 'customer_ref', 'claim.name': 'customer_ref', 'jsonType.label': 'String', 'access.token.claim': 'true', 'id.token.claim': 'false', 'userinfo.token.claim': 'false'}}, token=A)
users = {}
for name, ref in (('amira', 'CUST-AMIRA'), ('yusuf', 'CUST-YUSUF')):
    for u in req('GET', f'{ADM}/users?username={name}&exact=true', token=A)[1]: req('DELETE', f"{ADM}/users/{u['id']}", token=A)
    pw = secrets.token_urlsafe(12) + 'A1!'
    req('POST', f'{ADM}/users', {'username': name, 'email': f'{name}@example.test', 'emailVerified': True, 'enabled': True, 'firstName': name.title(), 'lastName': 'Test',
        'attributes': {'customer_ref': [ref]}, 'credentials': [{'type': 'password', 'value': pw, 'temporary': False}]}, token=A)
    users[name] = (ref, pw)
def login(user):
    op = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar(LocalPolicy())), NoRedirect)
    v = secrets.token_urlsafe(48); c = base64.urlsafe_b64encode(hashlib.sha256(v.encode()).digest()).rstrip(b'=').decode()
    q = urllib.parse.urlencode({'client_id': 'diro', 'response_type': 'code', 'scope': 'openid', 'redirect_uri': 'diro://auth/callback', 'code_challenge': c, 'code_challenge_method': 'S256', 'state': 'x'})
    _, page, _ = req('GET', f'{KC}/realms/{R}/protocol/openid-connect/auth?{q}', opener=op)
    _, _, h = req('POST', html.unescape(re.search(r'action="([^"]+)"', page).group(1)), {'username': user, 'password': users[user][1]}, form=True, opener=op)
    code = urllib.parse.parse_qs(urllib.parse.urlparse(h['Location']).query)['code'][0]
    return req('POST', f'{KC}/realms/{R}/protocol/openid-connect/token', {'grant_type': 'authorization_code', 'client_id': 'diro', 'code': code,
               'redirect_uri': 'diro://auth/callback', 'code_verifier': v}, form=True)[1]['access_token']
TA, TY = login('amira'), login('yusuf'); RA, RY = users['amira'][0], users['yusuf'][0]
check('Both users signed in with PKCE; token carries customer_ref', json.loads(base64.urlsafe_b64decode(TA.split('.')[1] + '=='))['customer_ref'] == RA)
def api(method, ref, path, token, body=None, key=None, save=None):
    s, b, _ = req(method, f'{GW}/{ref}/{path}', body, token=token, headers={'Idempotency-Key': key} if key else None)
    if save: json.dump(b, open(f'{FIX}/{save}.json', 'w'), indent=2)
    return s, b
# --- shape checks that mirror BankingDTO (UUID, decimal strings, dates Diro's parseDate accepts)
UUID = re.compile(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$')
DEC = re.compile(r'^-?\d+(\.\d+)?$'); DATE = re.compile(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?(Z|[+-]\d\d:\d\d)?$')
SPEC = {'Account': {'id': 'uuid', 'number': 'str', 'name': 'str', 'currency': 'str', 'kind': 'str?', 'status': 'str', 'balance': 'Balance'},
        'Balance': {'available': 'dec', 'ledger': 'dec?', 'held': 'dec?'},
        'Activity': {'postingId': 'uuid', 'transactionId': 'uuid', 'transactionReference': 'str', 'kind': 'str', 'description': 'str', 'amount': 'dec', 'currency': 'str',
                     'balanceAfter': 'dec?', 'accountId': 'uuid', 'postedAtUtc': 'date', 'transferId': 'uuid?', 'cardId': 'uuid?'},
        'TransferEvent': {'fromStatus': 'str', 'toStatus': 'str', 'reason': 'str?', 'atUtc': 'date'},
        'Transfer': {'id': 'uuid', 'reference': 'str', 'type': 'str', 'fromAccountId': 'uuid', 'toAccountNumber': 'str?', 'beneficiaryName': 'str?', 'amount': 'dec',
                     'currency': 'str', 'creditAmount': 'dec?', 'creditCurrency': 'str?', 'fxRate': 'dec?', 'fee': 'dec', 'description': 'str?', 'status': 'str',
                     'statusReason': 'str?', 'rail': 'str?', 'providerReference': 'str?', 'canCancel': 'bool?', 'createdAtUtc': 'date', 'completedAtUtc': 'date?', 'history': '[TransferEvent]?'}}
def shape(obj, t, path=''):
    errs = []
    for k, kind in SPEC[t].items():
        opt = kind.endswith('?'); kind = kind.rstrip('?'); v = obj.get(k)
        if v is None:
            if not opt: errs.append(f'{path}{k} missing')
            continue
        good = {'uuid': lambda: isinstance(v, str) and UUID.match(v), 'str': lambda: isinstance(v, str), 'dec': lambda: isinstance(v, str) and DEC.match(v),
                'date': lambda: isinstance(v, str) and DATE.match(v), 'bool': lambda: isinstance(v, bool)}.get(kind)
        if good: errs += [] if good() else [f'{path}{k}={v!r} is not {kind}']
        elif kind.startswith('['): errs += [e for x in v for e in shape(x, kind[1:-1], f'{path}{k}[].')]
        else: errs += shape(v, kind, f'{path}{k}.')
    return errs
def page_ok(p, t): return isinstance(p.get('items'), list) and not [e for x in p['items'] for e in shape(x, t)]
# --- the calls, as Diro makes them
s, b = api('GET', RA, 'overview', None); check('No token -> 401 (Diro shows "signed out")', s == 401, s)
s, b = api('GET', RA, 'overview', 'eyJ' + TA[3:-4] + 'AAAA'); check('Forged/changed token -> 401', s == 401, s)
s, b = api('GET', RY, 'accounts', TA); check("Amira's token on Yusuf's customer ref -> 403", s == 403 and b['error']['message'], s)
s, aed = api('POST', RA, 'accounts', TA, {'currency': 'AED', 'name': 'Main'}, save='open-account'); check('openAccount AED (Formance account + metadata)', s == 201 and not shape(aed, 'Account'), shape(aed, 'Account') or s)
s, eur = api('POST', RA, 'accounts', TA, {'currency': 'EUR', 'name': 'Travel'}); check('openAccount EUR', s == 201)
s, b = api('POST', RA, 'accounts', TA, {'currency': 'AED', 'name': 'Again'}); check('Second AED account refused with an error message Diro shows', s == 409 and b['error']['message'], b)
s, yaed = api('POST', RY, 'accounts', TY, {'currency': 'AED', 'name': 'Main'})
req('POST', 'http://127.0.0.1:8099/test/seed', {'accountId': aed['id'], 'amount': '5000.00', 'description': 'Salary'})
s, ov = api('GET', RA, 'overview', TA, save='overview')
check('overview: accounts + recent, shapes match BankingDTO.Overview', s == 200 and not [e for a in ov['accounts'] for e in shape(a, 'Account')] and page_ok({'items': ov['recent']}, 'Activity'), s)
check('Balance after salary: AED 5000.00 as decimal string', next(a for a in ov['accounts'] if a['currency'] == 'AED')['balance']['available'] == '5000.00')
key = str(uuid.uuid4()).upper()   # Diro sends uuidString (upper case)
body = {'type': 'internal', 'fromAccountId': aed['id'].upper(), 'toAccountNumber': yaed['number'], 'amount': '1250.50', 'description': 'Rent share', 'idempotencyKey': key}
s, t1 = api('POST', RA, 'transfers', TA, body, key=key, save='transfer')
check('Transfer AED 1,250.50 to Yusuf (Formance posting, Kafka events)', s == 201 and t1['status'] == 'completed' and not shape(t1, 'Transfer'), shape(t1, 'Transfer') or (s, t1))
s, t2 = api('POST', RA, 'transfers', TA, body, key=key)
check('Retry with the same Idempotency-Key returns the first transfer', s == 200 and t2['id'] == t1['id'])
s, acc = api('GET', RA, 'accounts', TA, save='accounts'); s2, yacc = api('GET', RY, 'accounts', TY)
check('Paid once only: Amira 3749.50, Yusuf 1250.50', acc[0]['balance']['available'] == '3749.50' and yacc[0]['balance']['available'] == '1250.50', (acc[0]['balance'], yacc[0]['balance']))
k2 = str(uuid.uuid4()).upper()
s, b = api('POST', RA, 'transfers', TA, dict(body, amount='999999.00', idempotencyKey=k2), key=k2)
check('Too much -> refused with {"error":{"message"}} (Diro shows it)', s == 422 and b['error']['message'] == 'Not enough money in this account.', (s, b))
k3 = str(uuid.uuid4()).upper()
s, t3 = api('POST', RA, 'transfers', TA, dict(body, amount='100.00', idempotencyKey=k3, holdForTest=True), key=k3)
s, c = api('POST', RA, f"transfers/{t3['id'].upper()}/cancel", TA, {}, save='transfer-cancelled')
check('cancelTransfer: Formance revert, status cancelled, money back', s == 200 and c['status'] == 'cancelled' and c['canCancel'] is False and api('GET', RA, 'accounts', TA)[1][0]['balance']['available'] == '3749.50', (s, c.get('status')))
s, b = api('POST', RA, f"transfers/{t1['id']}/cancel", TA, {}); check('Completed transfer cannot be cancelled (409 + message)', s == 409 and b['error']['message'], s)
s, one = api('GET', RA, f"transfers/{t3['id'].upper()}", TA)
check('transfer(id): history created -> screening -> cancelled', [h['toStatus'] for h in one['history']] == ['screening', 'cancelled'] and not shape(one, 'Transfer'))
s, tl = api('GET', RA, 'transfers?page=1', TA, save='transfers'); check('transfers page shape (BankingDTO.Page<Transfer>)', s == 200 and page_ok(tl, 'Transfer') and tl['total'] == 2, tl.get('total'))
s, ac = api('GET', RA, f"activity?page=1&pageSize=50&accountId={aed['id'].upper()}", TA, save='activity')
amts = [x['amount'] for x in ac['items']]
check('activity: signed amounts + balanceAfter, newest first', page_ok(ac, 'Activity') and amts == ['100.00', '-100.00', '-1250.50', '5000.00'] and ac['items'][-1]['balanceAfter'] == '5000.00', amts)
check('activity linked to transfer (transferId)', ac['items'][2]['transferId'] == t1['id'])
s, ya = api('GET', RY, 'activity?page=1&pageSize=50', TY); check("Yusuf sees +1250.50 and not Amira's postings", [x['amount'] for x in ya['items']] == ['1250.50'], [x['amount'] for x in ya['items']])
s, fa = api('GET', RA, 'accounts?core=fineract', TA, save='fineract-accounts'); s2, fac = api('GET', RA, 'activity?core=fineract', TA, save='fineract-activity')
check('Fineract as core: savings account maps to BankingDTO.Account', s == 200 and not shape(fa[0], 'Account') and fa[0]['balance']['available'] == '650.00', fa[0]['balance'] if s == 200 else s)
check('Fineract activity maps to BankingDTO.Activity (runningBalance -> balanceAfter)', s2 == 200 and page_ok(fac, 'Activity'), [x['amount'] for x in fac['items']])
for p in ('cards', 'beneficiaries', 'notifications'):
    s, b = api('GET', RA, p, TA); check(f'{p}: not provided by these four (501)', s == 501, s)
s, b = api('POST', RA, 'quotes', TA, {'sellCurrency': 'AED', 'buyCurrency': 'EUR', 'sellAmount': '100.00'}); check('quotes (FX rates): not provided (501)', s == 501)
kb = os.environ['KAFKA_BIN']
out = subprocess.run([f'{kb}/kafka-console-consumer.sh', '--bootstrap-server', 'localhost:9092', '--topic', 'diro.transfers.events', '--group', 'gw-test-' + secrets.token_hex(3),
                      '--from-beginning', '--timeout-ms', '15000'], capture_output=True, text=True).stdout
ev = [json.loads(l)['status'] for l in out.splitlines() if t3['id'] in l]
check('Kafka got the status events of the transfer (screening, cancelled)', ev == ['screening', 'cancelled'], ev)
print(f'\nDiro <-> stack gateway: {ok} passed, {fail} failed'); sys.exit(1 if fail else 0)
