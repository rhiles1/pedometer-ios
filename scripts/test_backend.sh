#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
supabase start
supabase migration up --local
# Tests never target a hosted project. Temporary values are only for this local test runtime.
export PEDOMETER_TEST_ENV="$(mktemp /tmp/pedometer-tests.XXXXXX)"
python3 - <<'PY'
import os,secrets,base64
with open(os.environ['PEDOMETER_TEST_ENV'],'w') as f:
    f.write('MAINTENANCE_SECRET='+secrets.token_hex(32)+'\n')
    f.write('DELETION_TOKEN_KEY='+base64.b64encode(secrets.token_bytes(32)).decode()+'\n')
PY
supabase functions serve --env-file "$PEDOMETER_TEST_ENV" > /tmp/pedometer-test-functions.log 2>&1 &
function_pid=$!
trap 'kill "$function_pid" 2>/dev/null || true; rm -f "$PEDOMETER_TEST_ENV"' EXIT
python3 - <<'PY'
import time,urllib.request,urllib.error
for attempt in range(30):
    try:
        urllib.request.urlopen('http://127.0.0.1:54321/functions/v1/delete-account')
    except urllib.error.HTTPError as e:
        if e.code in (401,405): break
    except urllib.error.URLError: pass
    time.sleep(1)
else: raise SystemExit('Local Edge runtime did not become ready; inspect /tmp/pedometer-test-functions.log')
PY
python3 scripts/test_backend.py
