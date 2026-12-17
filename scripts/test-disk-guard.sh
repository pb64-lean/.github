#!/usr/bin/env bash
# Run each workflow's actual Disk guard step with GNU df and controlled output.
set -euo pipefail

cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -r -- "$tmp"' EXIT
export GITHUB_WORKSPACE="$tmp/workspace with spaces"
mkdir "$GITHUB_WORKSPACE"

cat > "$tmp/df" <<'MOCK'
#!/usr/bin/env bash
[[ $LC_ALL == C && $# == 3 && $1 == -B1 && $2 == --output=avail && $3 == "$GITHUB_WORKSPACE" ]] || exit 2
printf '%s' "$DF_OUTPUT"
exit "$DF_STATUS"
MOCK
chmod +x "$tmp/df"

check_df() {
  local expected=$1 name=$2 status=0 output
  output=$(PATH="$tmp:$PATH" DF_OUTPUT="$3" DF_STATUS="${4:-0}" bash -eo pipefail -c "$guard") || status=$?
  if ((status != expected)); then
    printf 'FAIL %s %s (expected exit %s, got %s)\n%s\n' "$workflow" "$name" "$expected" "$status" "$output" >&2
    exit 1
  fi
  printf 'PASS %s %s\n' "$workflow" "$name"
}

for workflow in bazel-ci integration; do
  guard=$(sed -n '/- name: Disk guard$/,/^      - /s/^          //p' ".github/workflows/$workflow.yml")
  status=0
  output=$(bash -eo pipefail -c "$guard") || status=$?
  # This test must also work on machines with less than 20 GiB free.
  if [[ $output != 'free disk: '* || ($status != 0 && $output != *'::error::less than 20 GiB'*) ]]; then
    printf 'FAIL %s real df\n%s\n' "$workflow" "$output" >&2
    exit 1
  fi
  printf 'PASS %s real df (%s)\n' "$workflow" "$output"

  check_df 0 'exactly 20 GiB' $'      Avail\n21474836480\n'
  check_df 0 'above 20 GiB' $'Avail\n 21474836481\n'
  check_df 1 'below 20 GiB' $'Avail\n21474836479\n'
  check_df 1 'zero' $'Avail\n    0\n'
  check_df 0 'leading zeros' $'Avail\n00021474836480\n'
  check_df 1 'padded small count' $'Avail\n00000000000000000000001\n'
  check_df 0 'above signed limit' $'Avail\n9223372036854775808\n'
  check_df 0 'above unsigned limit' $'Avail\n18446744073709551616\n'
  check_df 0 'huge count' $'Avail\n99999999999999999999999999999999999999999999999999999999999999\n'
  check_df 1 'huge malformed count' $'Avail\n18446744073709551616000000000000x\n'
  check_df 1 'shifted row' $'Filesystem 1-blocks Used Available Capacity Mounted on\n/dev/large volume 50000000000 49999999999 1 100% /\n'
  check_df 1 'truncated row' $'Avail\n/dev/root 50000000000 1 49999999999\n'
  check_df 1 'overflowing row' $'Avail\n/dev/root 50000000000 1 18446744095184388096 1% /\n'
  check_df 1 'wrong header' $'Used\n21474836480\n'
  check_df 1 'negative count' $'Avail\n-21474836480\n'
  check_df 1 'extra column' $'Avail\n21474836480 1\n'
  check_df 1 'extra row' $'Avail\n21474836480\n1\n'
  check_df 1 'extra blank row' $'Avail\n21474836480\n\n'
  check_df 1 'missing trailing newline' $'Avail\n21474836480'
  check_df 1 'missing count' $'Avail\n'
  check_df 1 'empty output' ''
  check_df 1 'df failure despite valid output' $'Avail\n21474836480\n' 1
done
