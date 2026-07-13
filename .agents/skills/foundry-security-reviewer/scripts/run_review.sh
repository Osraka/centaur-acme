#!/usr/bin/env bash

set -uo pipefail

OUTPUT="${REVIEW_OUTPUT:-review_output.md}"
CHECKLIST=""
REQUIRED_FAILURE=0

mkdir -p "$(dirname "$OUTPUT")"
: > "$OUTPUT"

add_check() {
  local state="$1"
  local label="$2"
  local detail="${3:-}"

  if [[ -n "$detail" ]]; then
    CHECKLIST+="- [$state] $label - $detail"
  else
    CHECKLIST+="- [$state] $label"
  fi
  CHECKLIST+=$'\n'
}

run_coverage() {
  local label="forge coverage --report summary"
  local tmp
  local rc

  {
    printf '\n### %s\n' "$label"
    printf '\n```text\n$ forge coverage --report summary\n'
  } >> "$OUTPUT"

  tmp="$(mktemp)"
  set +e
  forge coverage --report summary 2>&1 | tee "$tmp" | tee -a "$OUTPUT"
  rc=${PIPESTATUS[0]}
  set -e
  printf '```\n' >> "$OUTPUT"

  printf '\n#### Modules below 80%% coverage\n' >> "$OUTPUT"
  low_coverage="$(awk -F'|' '
    {
      for (i = 1; i <= NF; i++) {
        value = $i
        if (value ~ /%/) {
          gsub(/[^0-9.]/, "", value)
          if (value != "" && value + 0 < 80) print $0
        }
      }
    }
  ' "$tmp")"
  if [[ -n "$low_coverage" ]]; then
    printf '```text\n%s\n```\n' "$low_coverage" >> "$OUTPUT"
  else
    printf 'No modules below 80%% were detected in the summary output.\n' >> "$OUTPUT"
  fi

  if ((rc == 0)); then
    add_check "x" "$label" "passed"
  else
    add_check " " "$label" "failed (exit $rc)"
    REQUIRED_FAILURE=1
  fi
  rm -f "$tmp"
}

run_required() {
  local label="$1"
  shift
  local command_text="$*"
  local tmp
  local rc

  {
    printf '\n### %s\n' "$label"
    printf '\n```text\n$ %s\n' "$command_text"
  } >> "$OUTPUT"

  tmp="$(mktemp)"
  set +e
  "$@" 2>&1 | tee "$tmp" | tee -a "$OUTPUT"
  rc=${PIPESTATUS[0]}
  set -e
  printf '```\n' >> "$OUTPUT"

  if ((rc == 0)); then
    add_check "x" "$label" "passed"
  else
    add_check " " "$label" "failed (exit $rc)"
    REQUIRED_FAILURE=1
  fi
  rm -f "$tmp"
}

run_optional() {
  local label="$1"
  local filter_pattern="$2"
  shift
  shift
  local command_text="$*"
  local tmp
  local rc

  {
    printf '\n### %s\n' "$label"
    printf '\n```text\n$ %s\n' "$command_text"
  } >> "$OUTPUT"

  tmp="$(mktemp)"
  set +e
  "$@" 2>&1 | tee "$tmp" | tee -a "$OUTPUT"
  rc=${PIPESTATUS[0]}
  set -e
  printf '```\n' >> "$OUTPUT"

  printf '\n#### Filtered findings\n' >> "$OUTPUT"
  if ! grep -Eiq "$filter_pattern" "$tmp"; then
    printf 'No matching findings detected in tool output.\n' >> "$OUTPUT"
  else
    printf '```text\n' >> "$OUTPUT"
    grep -Ei "$filter_pattern" "$tmp" >> "$OUTPUT"
    printf '```\n' >> "$OUTPUT"
  fi
  rm -f "$tmp"

  if ((rc == 0)); then
    add_check "x" "$label" "completed"
  else
    add_check " " "$label" "failed (exit $rc)"
    REQUIRED_FAILURE=1
  fi
}

if ! command -v forge >/dev/null 2>&1; then
  add_check " " "Prerequisite: forge CLI" "not found on PATH"
  {
    printf '# Foundry Security Review\n\n'
    printf '## Checklist\n%s\n' "$CHECKLIST"
    printf 'The review stopped before running project commands.\n'
  } > "$OUTPUT"
  printf 'forge CLI not found; see %s\n' "$OUTPUT" >&2
  exit 127
fi

if [[ ! -f foundry.toml ]]; then
  add_check " " "Prerequisite: foundry.toml" "not found in the current directory"
  {
    printf '# Foundry Security Review\n\n'
    printf '## Checklist\n%s\n' "$CHECKLIST"
    printf 'The review stopped before running project commands.\n'
  } > "$OUTPUT"
  printf 'foundry.toml not found; run this script from the project root\n' >&2
  exit 2
fi

run_required "forge build" forge build
run_required "forge test -vv" forge test -vv
run_coverage
run_required "forge snapshot" forge snapshot

if command -v slither >/dev/null 2>&1; then
  run_optional "slither ." '(^|[^[:alpha:]])(HIGH|MEDIUM)([^[:alpha:]]|$)' slither .
else
  add_check " " "slither ." "skipped; slither is not installed"
fi

if command -v aderyn >/dev/null 2>&1; then
  run_optional "aderyn ." 'critical' aderyn .
else
  add_check " " "aderyn ." "skipped; aderyn is not installed"
fi

tmp_output="$(mktemp)"
{
  printf '# Foundry Security Review\n\n'
  printf '## Checklist\n%s\n' "$CHECKLIST"
  printf '## Command Output\n'
  cat "$OUTPUT"
} > "$tmp_output"
mv "$tmp_output" "$OUTPUT"

if ((REQUIRED_FAILURE != 0)); then
  printf 'Review completed with failures; see %s\n' "$OUTPUT" >&2
  exit 1
fi

printf 'Review completed; see %s\n' "$OUTPUT"
