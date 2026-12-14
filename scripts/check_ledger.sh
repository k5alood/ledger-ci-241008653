#!/usr/bin/env bash
# check_ledger.sh - 5-phase CI Quality Gate for the payment ledger.
# Exit code 0 = all checks passed, 1 = at least one check failed.

# Always run from the repository root, wherever the script is called from
cd "$(dirname "$0")/.." || exit 1

failures=0

pass() { echo "[PASS] $1"; }
fail() { echo "[FAIL] $1" >&2; failures=$(( failures + 1 )); }

# Phase 1 - required folders and files exist
check_structure() {
    echo "== Phase 1: Structure =="
    local dir
    for dir in batches scripts tests/sample_batches; do
        if [[ -d "$dir" ]]; then pass "directory '$dir' exists"
        else fail "directory '$dir' is missing"; fi
    done
    if [[ -f tests/expected_output.txt ]]; then pass "tests/expected_output.txt exists"
    else fail "tests/expected_output.txt is missing"; fi
}

# Phase 2 - every script has a shebang, is executable and has valid syntax
check_scripts() {
    echo "== Phase 2: Script Hygiene & Syntax =="
    local script first_line
    for script in scripts/*.sh; do
        [[ -e "$script" ]] || { fail "no scripts found in scripts/"; return; }
        first_line=$(head -n 1 "$script")
        if [[ "$first_line" == "#!/usr/bin/env bash" || "$first_line" == "#!/bin/bash" ]]; then
            pass "$script has a valid shebang"
        else
            fail "$script has an invalid shebang: '$first_line'"
        fi
        if [[ -x "$script" ]]; then pass "$script is executable"
        else fail "$script is not executable"; fi
        if bash -n "$script" 2>/dev/null; then pass "$script has no syntax errors"
        else fail "$script has syntax errors"; fi
    done
}

# Phase 3 - no leaked secrets in data or scripts
check_secrets() {
    echo "== Phase 3: Secret Scan =="
    local hits
    hits=$(grep -rnE --exclude="check_ledger.sh" 'CARD_NUMBER=|CVV=|SECRET_KEY=' batches/ scripts/)
    if [[ -n "$hits" ]]; then
        fail "secrets found:"
        echo "$hits" >&2
    else
        pass "no secrets found"
    fi
}

# Phase 4 - every CSV row follows TX_ID,CATEGORY,STATUS,AMOUNT
check_batches() {
    echo "== Phase 4: CSV Schema Validation =="
    local file tx_id category status amount extra line_no bad
    for file in batches/*.csv; do
        [[ -e "$file" ]] || { fail "no CSV files found in batches/"; return; }
        if [[ ! -s "$file" ]]; then
            fail "$file is empty"
            continue
        fi
        line_no=0
        bad=0
        while IFS=, read -r tx_id category status amount extra || [[ -n "$tx_id" ]]; do
            line_no=$(( line_no + 1 ))
            amount="${amount%$'\r'}"
            if [[ -z "$tx_id" || -z "$category" || -n "$extra" ]]; then
                fail "$file line $line_no: expected exactly 4 columns"
                bad=1
            fi
            if [[ ! "$status" =~ ^(APPROVED|DECLINED|FLAGGED)$ ]]; then
                fail "$file line $line_no: invalid status '$status'"
                bad=1
            fi
            if [[ ! "$amount" =~ ^[0-9]+$ ]]; then
                fail "$file line $line_no: invalid amount '$amount'"
                bad=1
            fi
        done < "$file"
        (( bad == 0 )) && pass "$file is valid ($line_no rows)"
    done
}

# Phase 5 - generator output must match the expected report exactly
check_functional_test() {
    echo "== Phase 5: Functional Test =="
    if diff -u <(./scripts/generate_ledger.sh tests/sample_batches) tests/expected_output.txt; then
        pass "report matches tests/expected_output.txt"
    else
        fail "report does not match tests/expected_output.txt (see diff above)"
    fi
}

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
