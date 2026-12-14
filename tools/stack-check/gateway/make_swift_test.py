import json, sys
names = ['overview', 'accounts', 'open-account', 'activity', 'transfer', 'transfer-cancelled', 'transfers', 'fineract-accounts', 'fineract-activity']
data = {n: json.dumps(json.load(open(f'{sys.argv[1]}/{n}.json')), separators=(',', ':')) for n in names}
assert not any('"#' in v for v in data.values())
tpl = open(sys.argv[2]).read()
for n, v in data.items(): tpl = tpl.replace('{{' + n + '}}', v)
assert '{{' not in tpl
open(sys.argv[3], 'w').write(tpl)
