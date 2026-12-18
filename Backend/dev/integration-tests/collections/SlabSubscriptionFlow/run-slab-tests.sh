#!/usr/bin/env bash
# Slab subscription integration tests.
#   ./run-slab-tests.sh              all scenarios + plan validation
#   ./run-slab-tests.sh D2 S3        selected scenarios
#   ./run-slab-tests.sh validation   plan validation only
# Fleet scenarios (F*) need the fleet env from DbDependent/HelsinkiOnboarding: FLEET_ENV=<exported env json>.
set -uo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
REPORTS_DIR="${REPORTS_DIR:-$DIR/../../reports/slab-$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$REPORTS_DIR"

resolve_env_file() {
  local src="$1" out="$REPORTS_DIR/.resolved-$(basename "$1")"
  perl -pe 's/\$\{([A-Z_][A-Z0-9_]*)(?::([^}]*))?\}/defined $ENV{$1} && $ENV{$1} ne "" ? $ENV{$1} : (defined $2 ? $2 : "")/ge' "$src" > "$out"
  echo "$out"
}

run() {
  local name="$1" collection="$2" env="$3"; shift 3
  echo "=== $name ($collection, $(basename "$env"))"
  newman run "$DIR/$collection" -e "$env" "$@" --timeout-request 60000 --reporters cli,json \
    --reporter-json-export "$REPORTS_DIR/$name.json" && echo "PASS $name" || { echo "FAIL $name"; FAILED+=("$name"); }
}

FAILED=()
SELECTED=("$@")
want() { [ ${#SELECTED[@]} -eq 0 ] || printf '%s\n' "${SELECTED[@]}" | grep -qx "$1"; }

if want validation; then
  run validation 01-PlanValidation.json "$(resolve_env_file "$DIR/Local/Local_BF_Helsinki.postman_environment.json")"
fi

while read -r row; do
  id=$(jq -r .id <<<"$row")
  want "$id" || continue
  collection=$(jq -r .collection <<<"$row")
  env="$DIR/Local/$(jq -r .env <<<"$row").postman_environment.json"
  if [ "$collection" = "03-FleetSlabScenario.json" ]; then
    if [ -z "${FLEET_ENV:-}" ]; then echo "SKIP $id (set FLEET_ENV)"; continue; fi
    env="$FLEET_ENV"
  fi
  plan_b=$(jq -c '.plan_b // empty' <<<"$row")
  run "$id" "$collection" "$(resolve_env_file "$env")" \
    --env-var "plan_a=$(jq -c .plan_a <<<"$row")" \
    --env-var "rides_a=$(jq -r .rides_a <<<"$row")" \
    --env-var "plan_b=$plan_b" \
    --env-var "rides_b=$(jq -r .rides_b <<<"$row")" \
    --env-var "expected_fee=$(jq -r .expected_fee <<<"$row")" \
    ${FLEET_OWNER_ID:+--env-var "fleet_owner_id=$FLEET_OWNER_ID"}
done < <(jq -c '.[]' "$DIR/scenarios.json")

echo "Reports: $REPORTS_DIR"
if [ ${#FAILED[@]} -gt 0 ]; then echo "Failed: ${FAILED[*]}"; exit 1; fi
