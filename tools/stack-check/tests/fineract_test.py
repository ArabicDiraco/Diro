"""Fineract: the money operations Diro's screens need (accounts, deposit, withdrawal, transfer, activity)."""
import json, base64, os, urllib.request, urllib.error, sys
BASE = 'http://localhost:8443/fineract-provider/api/v1'
AUTH = 'Basic ' + base64.b64encode(os.environ.get('FINERACT_LOGIN', 'mifos:password').encode()).decode()  # Fineract's demo login, local only
ok = fail = 0
def call(method, path, body=None):
    req = urllib.request.Request(BASE + path, method=method, data=json.dumps(body).encode() if body is not None else None,
                                 headers={'Authorization': AUTH, 'Fineract-Platform-TenantId': 'default', 'Content-Type': 'application/json'})
    try:
        with urllib.request.urlopen(req, timeout=60) as r: return r.status, json.loads(r.read() or b'null')
    except urllib.error.HTTPError as e: return e.code, json.loads(e.read() or b'null')
def check(name, cond, detail=''):
    global ok, fail
    ok, fail = (ok + 1, fail) if cond else (ok, fail + 1)
    print(('PASS ' if cond else 'FAIL ') + name + (f'  [{detail}]' if detail else ''))
D = {'dateFormat': 'dd MMMM yyyy', 'locale': 'en'}
today = '14 December 2026'
s, r = call('PUT', '/currencies', {'currencies': ['AED', 'EUR', 'USD', 'GBP']}); check('AED, EUR, USD, GBP enabled', s == 200, s)
s, p = call('POST', '/savingsproducts', {'locale': 'en', 'name': 'Diro current account AED ' + str(__import__('time').time())[-5:], 'shortName': str(__import__('random').randint(100,999)), 'currencyCode': 'AED', 'digitsAfterDecimal': 2,
    'inMultiplesOf': 0, 'nominalAnnualInterestRate': 0, 'interestCompoundingPeriodType': 1, 'interestPostingPeriodType': 4,
    'interestCalculationType': 1, 'interestCalculationDaysInYearType': 365, 'accountingRule': 1})
check('Savings product "current account" in AED', s == 200, p if s != 200 else p['resourceId']); product = p.get('resourceId')
def client(first, last):
    s, c = call('POST', '/clients', {**D, 'officeId': 1, 'legalFormId': 1, 'firstname': first, 'lastname': last, 'active': True, 'activationDate': today})
    check(f'Customer {first} {last}', s == 200, c if s != 200 else c['clientId']); return c.get('clientId')
def account(cid):
    s, a = call('POST', '/savingsaccounts', {**D, 'clientId': cid, 'productId': product, 'submittedOnDate': today}); aid = a.get('savingsId')
    s1, _ = call('POST', f'/savingsaccounts/{aid}?command=approve', {**D, 'approvedOnDate': today})
    s2, _ = call('POST', f'/savingsaccounts/{aid}?command=activate', {**D, 'activatedOnDate': today})
    check(f'Account opened, approved, active (id {aid})', s == 200 and s1 == 200 and s2 == 200, (s, s1, s2)); return aid
alice, bob = client('Layla', 'Mansoori'), client('Omar', 'Al Mansoori')
a1, a2 = account(alice), account(bob)
s, r = call('POST', f'/savingsaccounts/{a1}/transactions?command=deposit', {**D, 'transactionDate': today, 'transactionAmount': 1000, 'paymentTypeId': 1})
check('Add money: deposit AED 1,000', s == 200, r if s != 200 else '')
s, r = call('POST', f'/savingsaccounts/{a1}/transactions?command=withdrawal', {**D, 'transactionDate': today, 'transactionAmount': 100, 'paymentTypeId': 1})
check('Withdraw: AED 100', s == 200, r if s != 200 else '')
s, r = call('POST', '/accounttransfers', {**D, 'fromOfficeId': 1, 'fromClientId': alice, 'fromAccountType': 2, 'fromAccountId': a1,
    'toOfficeId': 1, 'toClientId': bob, 'toAccountType': 2, 'toAccountId': a2, 'transferDate': today, 'transferAmount': 250, 'transferDescription': 'Dinner'})
check('Send money: Diro to Diro AED 250', s == 200, r if s != 200 else r.get('resourceId'))
s, r = call('POST', f'/savingsaccounts/{a1}/transactions?command=withdrawal', {**D, 'transactionDate': today, 'transactionAmount': 99999, 'paymentTypeId': 1})
check('Overdraft refused (not enough money)', s in (400, 403), f"{s} {(r or {}).get('errors', [{}])[0].get('userMessageGlobalisationCode', '')}")
s, acc = call('GET', f'/savingsaccounts/{a1}?associations=transactions')
bal = acc.get('summary', {}).get('availableBalance')
check('Balance is 1000 - 100 - 250 = 650', s == 200 and abs(float(bal) - 650) < 0.001, bal)
tx = acc.get('transactions', [])
check('Activity: 3 postings with running balance', len(tx) == 3 and all('runningBalance' in t for t in tx),
      [(t['transactionType']['value'], t['amount'], t.get('runningBalance')) for t in tx])
check('Account number for Diro (accountNo)', bool(acc.get('accountNo')), acc.get('accountNo'))
json.dump({'alice': alice, 'bob': bob, 'a1': a1, 'a2': a2, 'product': product}, open(os.environ.get('FINERACT_IDS', 'fineract_ids.json'), 'w'))
print(f'\nFineract: {ok} passed, {fail} failed'); sys.exit(1 if fail else 0)
