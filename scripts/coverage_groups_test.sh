#!/usr/bin/env bash
# Tests scripts/coverage_groups.sh at its edges in scratch folders: either
# suite missing or empty, files that are not specs, one spec file per suite,
# and nested spec files sorted within their suite. The coverage job runs it
# before each measurement.
#
#   scripts/coverage_groups_test.sh
set -euo pipefail

groups_script="$(cd "$(dirname "$0")" && pwd)/coverage_groups.sh"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
passed=0 failed=0

# Makes a fresh folder holding the given files and prints its path.
folder_with() {
  local folder
  folder="$(mktemp -d "$scratch/case.XXXXXX")"
  for file in "$@"; do
    mkdir -p "$folder/$(dirname "$file")"
    : > "$folder/$file"
  done
  echo "$folder"
}

# expect NAME STATUS EXPECTED_OUTPUT FILE...: runs the script among FILE...
# and compares its exit status and its whole output (stdout and stderr).
expect() {
  local name="$1" wanted_status="$2" wanted_output="$3"
  shift 3
  local folder status=0 output
  folder="$(folder_with "$@")"
  output="$(cd "$folder" && "$groups_script" 2>&1)" || status=$?
  if [ "$status" = "$wanted_status" ] && [ "$output" = "$wanted_output" ]; then
    passed=$((passed + 1))
  else
    failed=$((failed + 1))
    printf 'coverage_groups_test failed: %s: exit %s, wanted %s\n--- output\n%s\n--- wanted\n%s\n' \
      "$name" "$status" "$wanted_status" "$output" "$wanted_output" >&2
  fi
}

expect "no spec folder fails" 66 "coverage_groups: no spec files under spec/unit/"
expect "an empty unit suite fails" 66 "coverage_groups: no spec files under spec/unit/" \
  spec/unit/.keep spec/integration/a_spec.cr
expect "unit specs without integration specs fail" 66 \
  "$(printf '%s\n' spec/unit/a_spec.cr "coverage_groups: no spec files under spec/integration/")" \
  spec/unit/a_spec.cr
expect "files that are not specs count as none" 66 \
  "$(printf '%s\n' spec/unit/a_spec.cr "coverage_groups: no spec files under spec/integration/")" \
  spec/unit/a_spec.cr spec/integration/spec_helper.cr spec/integration/fixture.cr
expect "one spec file per suite makes two groups of one" 0 \
  "$(printf '%s\n' spec/unit/a_spec.cr spec/integration/b_spec.cr)" \
  spec/integration/b_spec.cr spec/unit/a_spec.cr
expect "nested spec files are sorted within their suite; other folders are left out" 0 \
  "$(printf '%s\n' "spec/unit/a/c_spec.cr spec/unit/a_spec.cr spec/unit/b_spec.cr" "spec/integration/x_spec.cr spec/integration/y_spec.cr")" \
  spec/unit/b_spec.cr spec/unit/a_spec.cr spec/unit/a/c_spec.cr spec/unit/spec_helper.cr \
  spec/integration/y_spec.cr spec/integration/x_spec.cr spec/support/cli.cr spec/other/z_spec.cr

echo "coverage_groups_test: $passed passed, $failed failed"
[ "$failed" -eq 0 ]
