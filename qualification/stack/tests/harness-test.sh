#!/usr/bin/env bash
# Tests for the shared stack helpers. No Docker needed.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../lib/common.sh
source "${here}/../lib/common.sh"

fail=0
check() {
  if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: expected '$3', got '$2'"; fail=1; fi
}

alias_host="$(qual_host_alias)"
check "loopback URL is rewritten" "$(qual_url_for_container http://127.0.0.1:8545)" "http://${alias_host}:8545"
check "localhost path URL is rewritten" "$(qual_url_for_container http://localhost:8000/rpc)" "http://${alias_host}:8000/rpc"
check "remote URL is kept" "$(qual_url_for_container https://rpc.example.org/x)" "https://rpc.example.org/x"

export SECRET_ONE='S3cr3t.value/with#chars'
check "secrets are redacted" "$(printf 'key=%s ok\n' "${SECRET_ONE}" | qual_redact SECRET_ONE UNSET_VAR)" "key=<redacted> ok"
check "nothing to redact passes through" "$(echo plain | qual_redact UNSET_VAR)" "plain"

port="$(qual_free_port)"
[[ "${port}" =~ ^[0-9]+$ ]] && check "free port is numeric" ok ok || check "free port is numeric" "${port}" number

order=""
qual_on_exit 'order="${order}a"'
qual_on_exit 'order="${order}b"'
qual_run_cleanups
check "cleanups run in reverse" "${order}" "ba"

check "run id shape" "$(qual_run_id | grep -cE '^[0-9]{8}T[0-9]{6}Z-[0-9]+$')" "1"

exit "${fail}"
