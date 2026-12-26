#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
audit_dir="$repo_root/supabase/REMOTE-SAFETY-AUDIT"
failed_sections=0
total_sections=0
log_dir=${TMPDIR:-/tmp}
audit_log="$log_dir/rise-supabase-readonly-audit-$(date +%Y%m%dT%H%M%S).log"
section_output=$(mktemp "$log_dir/rise-supabase-audit-query.XXXXXX")
trap 'rm -f "$section_output"' EXIT HUP INT TERM
: > "$audit_log"

for query_file in "$audit_dir"/*.sql; do
  total_sections=$((total_sections + 1))
  section_name=$(basename "$query_file")
  printf '\n=== %s ===\n' "$section_name" | tee -a "$audit_log"
  if SUPABASE_TELEMETRY_DISABLED=1 supabase db query --remote --read-only --file "$query_file" >"$section_output" 2>&1; then
    cat "$section_output" | tee -a "$audit_log"
    printf 'SECTION STATUS: COMPLETED (%s)\n' "$section_name" | tee -a "$audit_log"
  else
    command_status=$?
    failed_sections=$((failed_sections + 1))
    cat "$section_output" | tee -a "$audit_log"
    printf 'SECTION STATUS: FAILED (%s, exit %s)\n' "$section_name" "$command_status" | tee -a "$audit_log"
  fi
done

printf '\nAUDIT SUMMARY: %s sections, %s failed, %s completed.\n' \
  "$total_sections" "$failed_sections" "$((total_sections - failed_sections))" | tee -a "$audit_log"
printf 'AUDIT LOG: %s\n' "$audit_log"
test "$failed_sections" -eq 0
