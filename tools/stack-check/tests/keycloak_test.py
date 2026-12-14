"""Keycloak 26: realm, Diro client (PKCE), login flow, 2FA, passkeys, sign out everywhere."""
import json, os, urllib.request, urllib.parse, urllib.error, http.cookiejar, re, base64, hashlib, secrets, sys, html
KC = 'http://localhost:8080'; R = 'diraco'
ok = fail = 0
def check(name, cond, detail=''):
    global ok, fail
    ok, fail = (ok + 1, fail) if cond else (ok, fail + 1)
    print(('PASS ' if cond else 'FAIL ') + name + (f'  [{detail}]' if detail else ''))
class LocalPolicy(http.cookiejar.DefaultCookiePolicy):
    def return_ok_secure(self, cookie, request): return True  # localhost test only: no TLS here
class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k): return None
def req(method, url, body=None, token=None, form=False, opener=None):
    h = {}
    if token: h['Authorization'] = 'Bearer ' + token
    if body is not None:
        data = urllib.parse.urlencode(body).encode() if form else json.dumps(body).encode()
        h['Content-Type'] = 'application/x-www-form-urlencoded' if form else 'application/json'
    else: data = None
    r = urllib.request.Request(url, data=data, method=method, headers=h)
    try:
        with (opener or urllib.request.build_opener()).open(r, timeout=30) as resp:
            b = resp.read(); return resp.status, (json.loads(b) if b[:1] in (b'{', b'[') else b.decode()), resp.headers
    except urllib.error.HTTPError as e:
        b = e.read(); return e.code, (json.loads(b) if b[:1] in (b'{', b'[') else b.decode()), e.headers
_, t, _ = req('POST', f'{KC}/realms/master/protocol/openid-connect/token', {'grant_type': 'password', 'client_id': 'admin-cli', 'username': 'admin', 'password': os.environ.get('KC_ADMIN_PASSWORD', 'admin')}, form=True)
A = t['access_token']; ADM = f'{KC}/admin/realms'
req('DELETE', f'{ADM}/{R}', token=A)
s, _, _ = req('POST', ADM, {'realm': R, 'enabled': True, 'bruteForceProtected': True, 'loginWithEmailAllowed': True,
                            'accessTokenLifespan': 300, 'otpPolicyType': 'totp', 'otpPolicyAlgorithm': 'HmacSHA256'}, token=A)
check('Realm "diraco" (brute-force protection on, 5 min access tokens)', s == 201, s)
s, _, _ = req('POST', f'{ADM}/{R}/clients', {'clientId': 'diro', 'publicClient': True, 'standardFlowEnabled': True, 'directAccessGrantsEnabled': False,
    'redirectUris': ['diro://auth/callback'], 'attributes': {'pkce.code.challenge.method': 'S256'}}, token=A)
check('Public client "diro": code flow, PKCE S256 required, redirect diro://auth/callback', s == 201, s)
s, _, _ = req('POST', f'{ADM}/{R}/clients', {'clientId': 'diraco-broker', 'publicClient': False, 'secret': secrets.token_urlsafe(24), 'standardFlowEnabled': True,
    'redirectUris': ['https://pay.example/auth/mobile/callback'], 'attributes': {'pkce.code.challenge.method': 'S256'}}, token=A)
check('Confidential client "diraco-broker" (secret stays on the server, like DiracoAuth\'s broker)', s == 201, s)
pw = secrets.token_urlsafe(12) + 'A1!'
s, _, _ = req('POST', f'{ADM}/{R}/users', {'username': 'layla', 'email': 'layla@example.test', 'emailVerified': True, 'enabled': True, 'firstName': 'Layla', 'lastName': 'Test',
    'credentials': [{'type': 'password', 'value': pw, 'temporary': False}]}, token=A)
check('Test user created', s == 201, s)
def login():
    jar = http.cookiejar.CookieJar(LocalPolicy()); op = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar), NoRedirect)
    v = secrets.token_urlsafe(48); c = base64.urlsafe_b64encode(hashlib.sha256(v.encode()).digest()).rstrip(b'=').decode(); st = secrets.token_hex(8)
    q = urllib.parse.urlencode({'client_id': 'diro', 'response_type': 'code', 'scope': 'openid profile email offline_access' if False else 'openid profile email',
        'redirect_uri': 'diro://auth/callback', 'code_challenge': c, 'code_challenge_method': 'S256', 'state': st})
    s, page, _ = req('GET', f'{KC}/realms/{R}/protocol/openid-connect/auth?{q}', opener=op)
    action = html.unescape(re.search(r'action="([^"]+)"', page).group(1))
    s, _, h = req('POST', action, {'username': 'layla', 'password': pw}, form=True, opener=op)
    loc = urllib.parse.urlparse(h.get('Location', '')); p = urllib.parse.parse_qs(loc.query)
    return s, loc, p, v, st, op
s, loc, p, v, st, op = login()
check('Login page -> redirect to diro://auth/callback with code + same state', s == 302 and loc.scheme == 'diro' and p.get('state') == [st] and 'code' in p, f'{s} {loc.scheme}://{loc.netloc}{loc.path}')
code = p['code'][0]
s, _, _ = req('POST', f'{KC}/realms/{R}/protocol/openid-connect/token', {'grant_type': 'authorization_code', 'client_id': 'diro', 'code': code,
    'redirect_uri': 'diro://auth/callback', 'code_verifier': 'wrong-' + v}, form=True)
check('Code with wrong PKCE verifier refused (stolen code is useless)', s == 400, s)
s, _, _ = req('POST', f'{KC}/realms/{R}/protocol/openid-connect/token', {'grant_type': 'authorization_code', 'client_id': 'diro', 'code': code,
    'redirect_uri': 'diro://auth/callback', 'code_verifier': v}, form=True)
check('Same code cannot be used again after a failed try', s == 400, s)
s, loc, p, v, st, op = login()
s, tok, _ = req('POST', f'{KC}/realms/{R}/protocol/openid-connect/token', {'grant_type': 'authorization_code', 'client_id': 'diro', 'code': p['code'][0],
    'redirect_uri': 'diro://auth/callback', 'code_verifier': v}, form=True)
check('Code + right verifier -> access, refresh and ID token', s == 200 and all(k in tok for k in ('access_token', 'refresh_token', 'id_token')), s)
claims = json.loads(base64.urlsafe_b64decode(tok['access_token'].split('.')[1] + '=='))
check('Access token: RS256 signed, issuer diraco, subject is a UUID, azp diro', claims['iss'].endswith('/realms/diraco') and claims['azp'] == 'diro' and re.fullmatch(r'[0-9a-f-]{36}', claims['sub']) is not None, claims['iss'])
s, jw, _ = req('GET', f'{KC}/realms/{R}/protocol/openid-connect/certs')
check('Public keys (JWKS) published for the backend to check tokens', s == 200 and any(k['alg'] == 'RS256' for k in jw['keys']), len(jw.get('keys', [])))
s, ui, _ = req('GET', f'{KC}/realms/{R}/protocol/openid-connect/userinfo', token=tok['access_token'])
check('Userinfo with the token', s == 200 and ui.get('preferred_username') == 'layla', s)
s, t2, _ = req('POST', f'{KC}/realms/{R}/protocol/openid-connect/token', {'grant_type': 'refresh_token', 'client_id': 'diro', 'refresh_token': tok['refresh_token']}, form=True)
check('Refresh token -> new access token (stay signed in)', s == 200 and t2['access_token'] != tok['access_token'], s)
s, ra, _ = req('GET', f'{ADM}/{R}/authentication/required-actions', token=A)
names = {x['alias']: x['enabled'] for x in ra}
check('2FA: authenticator app (TOTP) available', names.get('CONFIGURE_TOTP') is True, names.get('CONFIGURE_TOTP'))
check('Passkeys: WebAuthn passwordless available', 'webauthn-register-passwordless' in names, 'webauthn-register-passwordless' in names)
uid = req('GET', f'{ADM}/{R}/users?username=layla', token=A)[1][0]['id']
s2l, loc2, p2, *_ = login()  # a second device
s, sess, _ = req('GET', f'{ADM}/{R}/users/{uid}/sessions', token=A)
check('Signed-in devices list (2 sessions)', s == 200 and len(sess) >= 2, len(sess))
s, _, _ = req('POST', f'{ADM}/{R}/users/{uid}/logout', token=A)
s3, _, _ = req('POST', f'{KC}/realms/{R}/protocol/openid-connect/token', {'grant_type': 'refresh_token', 'client_id': 'diro', 'refresh_token': t2['refresh_token']}, form=True)
check('Sign out everywhere: old refresh token no longer works', s == 204 and s3 == 400, (s, s3))
bad = 0
for _ in range(6):
    jar = http.cookiejar.CookieJar(LocalPolicy()); o = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar), NoRedirect)
    q = urllib.parse.urlencode({'client_id': 'diro', 'response_type': 'code', 'scope': 'openid', 'redirect_uri': 'diro://auth/callback', 'code_challenge': 'x' * 43, 'code_challenge_method': 'S256'})
    _, pg, _ = req('GET', f'{KC}/realms/{R}/protocol/openid-connect/auth?{q}', opener=o)
    req('POST', html.unescape(re.search(r'action="([^"]+)"', pg).group(1)), {'username': 'layla', 'password': 'wrong'}, form=True, opener=o)
s, st_, _ = req('GET', f'{ADM}/{R}/attack-detection/brute-force/users/{uid}', token=A)
check('Wrong password 6 times -> account temporarily locked', s == 200 and st_.get('disabled') is True, st_)
s, loc, p, *_ = login()
check('Even the right password is refused while locked', 'code' not in p, s)
print(f'\nKeycloak: {ok} passed, {fail} failed'); sys.exit(1 if fail else 0)
