#!/usr/bin/env bash
# Prints the spec files of the two suites `make test` runs as two groups, one
# per line: spec/unit/**/*_spec.cr, then spec/integration/**/*_spec.cr, each
# sorted. The suites have their own spec_helper.cr with their own hooks, so
# `make test` builds them as two programs; scripts/coverage.sh does the same
# with this list (COVERAGE_GROUPS_COMMAND in coverage.yml) and merges kcov's
# results.
set -euo pipefail

for suite in spec/unit spec/integration; do
  list_of_spec_files=()
  if [ -d "$suite" ]; then
    # Captured first, so a folder find cannot read fails the list instead of
    # shortening it.
    found="$(find "$suite" -name '*_spec.cr')" \
      || { echo "coverage_groups: cannot list every file under $suite/" >&2; exit 74; }
    while IFS= read -r spec_file; do
      if [ -n "$spec_file" ]; then list_of_spec_files+=("$spec_file"); fi
    done < <(LC_ALL=C sort <<<"$found")
  fi
  [ "${#list_of_spec_files[@]}" -gt 0 ] || { echo "coverage_groups: no spec files under $suite/" >&2; exit 66; }
  echo "${list_of_spec_files[*]}"
done
