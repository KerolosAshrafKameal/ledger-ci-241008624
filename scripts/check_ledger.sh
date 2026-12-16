#!/usr/bin/env bash

# 5-Phase CI Quality Gate for Payment Ledger
# Verifies project structure, script syntax/permissions, secrets, CSV schema, and functional output.

failures=0

# Phase 1: Check required directories and files
check_structure() {
  echo "=== Phase 1: Structure Check ==="
  local required_dirs=("batches" "scripts" "tests/sample_batches")
  local dir

  for dir in "${required_dirs[@]}"; do
    if [[ -d "$dir" ]]; then
      echo "[PASS] Directory exists: $dir"
    else
      echo "[FAIL] Missing directory: $dir" >&2
      failures=$((failures + 1))
    fi
  done

  if [[ -f "tests/expected_output.txt" ]]; then
    echo "[PASS] File exists: tests/expected_output.txt"
  else
    echo "[FAIL] Missing file: tests/expected_output.txt" >&2
    failures=$((failures + 1))
  fi
}

# Phase 2: Check script shebang, execute permission, and bash syntax
check_scripts() {
  echo "=== Phase 2: Script Hygiene & Syntax Check ==="
  shopt -s nullglob
  local scripts=(scripts/*.sh)
  shopt -u nullglob

  if (( ${#scripts[@]} == 0 )); then
    echo "[FAIL] No .sh scripts found in scripts/" >&2
    failures=$((failures + 1))
    return
  fi

  local script
  local first_line
  for script in "${scripts[@]}"; do
    first_line=$(head -n 1 "$script")
    if [[ "$first_line" == "#!/usr/bin/env bash" || "$first_line" == "#!/bin/bash" ]]; then
      echo "[PASS] Valid shebang in $script"
    else
      echo "[FAIL] Invalid or missing bash shebang in $script" >&2
      failures=$((failures + 1))
    fi

    if [[ -x "$script" ]]; then
      echo "[PASS] Executable permission set on $script"
    else
      echo "[FAIL] Missing execute permission on $script" >&2
      failures=$((failures + 1))
    fi

    if bash -n "$script"; then
      echo "[PASS] Syntax OK for $script"
    else
      echo "[FAIL] Syntax error in $script" >&2
      failures=$((failures + 1))
    fi
  done
}

# Phase 3: Scan batches/ and scripts/ for hardcoded secrets
check_secrets() {
  echo "=== Phase 3: Secret Scan ==="
  local matches
  local grep_status

  matches=$(grep -rnE --exclude="check_ledger.sh" "(CARD_NUMBER=|CVV=|SECRET_KEY=)" batches/ scripts/ 2>&1)
  grep_status=$?

  if (( grep_status == 0 )); then
    echo "[FAIL] Potential secret detected:" >&2
    echo "$matches" >&2
    failures=$((failures + 1))
  elif (( grep_status == 1 )); then
    echo "[PASS] No hardcoded secrets found in batches/ or scripts/."
  else
    echo "[FAIL] Secret scan error: $matches" >&2
    failures=$((failures + 1))
  fi
}

# Phase 4: Validate all CSV files in batches/
check_batches() {
  echo "=== Phase 4: CSV Schema Validation ==="
  shopt -s nullglob
  local csv_files=(batches/*.csv)
  shopt -u nullglob

  if (( ${#csv_files[@]} == 0 )); then
    echo "[FAIL] No CSV files found in batches/" >&2
    failures=$((failures + 1))
    return
  fi

  local csv_file
  local row_num
  local file_valid
  local tx_id category status amount extra

  for csv_file in "${csv_files[@]}"; do
    if [[ ! -s "$csv_file" ]]; then
      echo "[FAIL] CSV file is empty: $csv_file" >&2
      failures=$((failures + 1))
      continue
    fi

    row_num=0
    file_valid=1

    while IFS=, read -r tx_id category status amount extra || [[ -n "$tx_id" ]]; do
      row_num=$((row_num + 1))

      if [[ -z "$tx_id" || -z "$category" || -n "$extra" ]]; then
        echo "[FAIL] $csv_file line $row_num: Expected exactly 4 non-empty columns." >&2
        failures=$((failures + 1))
        file_valid=0
        continue
      fi

      if [[ ! "$status" =~ ^(APPROVED|DECLINED|FLAGGED)$ ]]; then
        echo "[FAIL] $csv_file line $row_num: Invalid status '$status'." >&2
        failures=$((failures + 1))
        file_valid=0
      fi

      if [[ ! "$amount" =~ ^[0-9]+$ ]] || (( amount <= 0 )); then
        echo "[FAIL] $csv_file line $row_num: Amount '$amount' must be a positive integer." >&2
        failures=$((failures + 1))
        file_valid=0
      fi
    done < "$csv_file"

    if (( file_valid == 1 )); then
      echo "[PASS] Valid CSV schema: $csv_file ($row_num rows)"
    fi
  done
}

# Phase 5: Compare generated report on sample_batches against expected_output.txt
check_functional_test() {
  echo "=== Phase 5: Functional Test (diff -u) ==="
  if diff -u <(./scripts/generate_ledger.sh tests/sample_batches) tests/expected_output.txt; then
    echo "[PASS] Functional test matched tests/expected_output.txt."
  else
    echo "[FAIL] Functional test output differed from tests/expected_output.txt." >&2
    failures=$((failures + 1))
  fi
}

# Run all 5 phases
check_structure
check_scripts
check_secrets
check_batches
check_functional_test

echo ""
if (( failures == 0 )); then
  echo "RESULT: ALL CHECKS PASSED!"
  exit 0
else
  echo "RESULT: $failures CHECK(S) FAILED!" >&2
  exit 1
fi
