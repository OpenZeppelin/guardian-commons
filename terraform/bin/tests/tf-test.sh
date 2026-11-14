#!/usr/bin/env bash
# Exercises bin/tf's refusals and its happy path with stub aws and terraform
# binaries; no AWS account or network needed.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
tf="$here/../tf"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/bin" "$work/stack/envs/dev"
cat > "$work/bin/aws" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  *get-caller-identity*) echo "${STUB_ACCOUNT:-111122223333}" ;;
  *get-bucket-versioning*) echo "${STUB_VERSIONING:-Enabled}" ;;
esac
STUB
cat > "$work/bin/terraform" <<'STUB'
#!/usr/bin/env bash
echo "terraform $*" >> "$STUB_LOG"
for arg in "$@"; do
  case "$arg" in -out=*) touch "${STUB_CHDIR}/${arg#-out=}" ;; esac
done
STUB
chmod +x "$work/bin/aws" "$work/bin/terraform"
export PATH="$work/bin:$PATH" STUB_LOG="$work/log" STUB_CHDIR="$work/stack"

good_backend() {
  cat > "$work/stack/envs/dev/backend.tfbackend" <<HCL
bucket       = "state-bucket"
key          = "svc-dev/terraform.tfstate"
region       = "us-east-1"
kms_key_id   = "arn:aws:kms:us-east-1:111122223333:key/abc"
encrypt      = true
use_lockfile = true
HCL
}
cat > "$work/stack/envs/dev/terraform.tfvars" <<'HCL'
account_id = "111122223333"
name       = "svc-dev" # the stack
HCL

failures=0
expect_refusal() {
  local label=$1 pattern=$2
  shift 2
  local out status=0
  out=$("$tf" "$@" 2>&1) || status=$?
  if [ "$status" -ne 2 ] || ! printf '%s' "$out" | grep -q "$pattern"; then
    echo "FAIL $label: exit $status: $out"
    failures=$((failures + 1))
  else
    echo "ok   $label"
  fi
}

good_backend
sed -i.bak 's#svc-dev/terraform#other/terraform#' "$work/stack/envs/dev/backend.tfbackend"
expect_refusal "another stack's key" "must be 'svc-dev/terraform.tfstate'" "$work/stack" dev plan

good_backend
sed -i.bak '/use_lockfile/d' "$work/stack/envs/dev/backend.tfbackend"
expect_refusal "no lock" "use_lockfile" "$work/stack" dev plan

good_backend
sed -i.bak '/kms_key_id/d' "$work/stack/envs/dev/backend.tfbackend"
expect_refusal "no KMS key" "kms_key_id" "$work/stack" dev plan

good_backend
STUB_ACCOUNT=999999999999 expect_refusal "wrong account" "account 999999999999" "$work/stack" dev plan
STUB_VERSIONING=None expect_refusal "unversioned bucket" "not versioned" "$work/stack" dev plan
expect_refusal "env with a path" "lowercase" "$work/stack" ../dev plan
expect_refusal "apply without a plan" "no saved plan" "$work/stack" dev apply

: > "$work/log"
"$tf" "$work/stack" dev plan >/dev/null
if grep -q "init -input=false -reconfigure -backend-config=envs/dev/backend.tfbackend" "$work/log" \
  && grep -q "plan -input=false -lock-timeout=5m -var-file=envs/dev/terraform.tfvars -out=envs/dev/dev.tfplan" "$work/log" \
  && [ -f "$work/stack/envs/dev/dev.tfplan" ]; then
  echo "ok   plan inits the env's backend and saves a plan"
else
  echo "FAIL plan: $(cat "$work/log")"; failures=$((failures + 1))
fi

"$tf" "$work/stack" dev apply >/dev/null
if grep -q "apply -input=false -lock-timeout=5m envs/dev/dev.tfplan" "$work/log" && [ ! -f "$work/stack/envs/dev/dev.tfplan" ]; then
  echo "ok   apply applies the saved plan and removes it"
else
  echo "FAIL apply: $(cat "$work/log")"; failures=$((failures + 1))
fi

touch -t 202001010000 "$work/stack/envs/dev/dev.tfplan"
expect_refusal "stale plan" "over an hour old" "$work/stack" dev apply

[ "$failures" -eq 0 ] || { echo "$failures failed"; exit 1; }
echo "all passed"
