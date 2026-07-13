#!/usr/bin/env bash

set -u
set -o pipefail

REPORT="${DEBUG_REPORT:-debug_report.md}"
TX_HASH="${1:-}"
CHAIN="${2:-mainnet}"
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/evm-tx-debug.XXXXXX")"
RAW_REPORT="$TMP_DIR/raw.md"
TX_OUTPUT="$TMP_DIR/tx.txt"
RECEIPT_OUTPUT="$TMP_DIR/receipt.txt"
RUN_OUTPUT="$TMP_DIR/run.txt"
LOG_OUTPUT="$TMP_DIR/logs.txt"
DECODE_OUTPUT="$TMP_DIR/decode.txt"

cleanup() {
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

write_error_report() {
    local message="$1"
    {
        printf '## EVM Transaction Debug Report\n\n'
        printf '**Hash:** `%s`\n\n' "${TX_HASH:-not provided}"
        printf '**Status:** UNKNOWN\n\n'
        printf '### Error\n\n%s\n' "$message"
    } > "$REPORT"
}

if ! command -v cast >/dev/null 2>&1; then
    write_error_report 'The `cast` CLI was not found on PATH. Install Foundry and rerun this skill.'
    printf '%s\n' 'Error: cast is required but was not found on PATH.' >&2
    exit 127
fi

if [[ -z "$TX_HASH" ]]; then
    write_error_report 'A transaction hash is required as the first argument.'
    printf 'Usage: %s 0x<64-hex-characters> [chain]\n' "$0" >&2
    exit 2
fi

if [[ ! "$TX_HASH" =~ ^0x[0-9a-fA-F]{64}$ ]]; then
    write_error_report 'The transaction hash must be 0x followed by exactly 64 hexadecimal characters.'
    printf '%s\n' 'Error: invalid transaction hash.' >&2
    exit 2
fi

: > "$RAW_REPORT"
if [[ -z "${ETH_RPC_URL:-}" ]]; then
    printf '%s\n' 'Warning: ETH_RPC_URL is not set; cast may use its own defaults or fail.' >&2
    printf '%s\n\n' '> Warning: `ETH_RPC_URL` is not set; RPC-dependent commands may fail.' >> "$RAW_REPORT"
else
    printf '%s\n\n' '> RPC endpoint: `ETH_RPC_URL` is set.' >> "$RAW_REPORT"
fi

run_step() {
    local title="$1"
    local output_file="$2"
    shift 2
    local rc

    {
        printf '### %s\n\n' "$title"
        printf 'Command: '
        printf '%q ' "$@"
        printf '\n\n'
    } >> "$RAW_REPORT"

    "$@" > "$output_file" 2>&1
    rc=$?
    cat "$output_file" >> "$RAW_REPORT"
    printf '\nCommand exit status: %d\n\n' "$rc" >> "$RAW_REPORT"
    return "$rc"
}

field_value() {
    local field="$1"
    local file="$2"
    awk -v field="$field" '$1 == field { $1 = ""; sub(/^[[:space:]]+/, ""); print; exit }' "$file"
}

to_decimal() {
    local value="${1:-}"
    [[ -z "$value" ]] && return 0
    if [[ "$value" =~ ^0[xX][0-9a-fA-F]+$ ]]; then
        cast to-dec "$value" 2>/dev/null || true
    elif [[ "$value" =~ ^[0-9]+$ ]]; then
        printf '%s\n' "$value"
    fi
}

run_step 'Transaction details: cast tx' "$TX_OUTPUT" cast tx "$TX_HASH" || true
run_step 'Receipt: cast receipt' "$RECEIPT_OUTPUT" cast receipt "$TX_HASH" || true

RECEIPT_STATUS="$(field_value status "$RECEIPT_OUTPUT")"
RECEIPT_STATUS_LOWER="$(printf '%s' "$RECEIPT_STATUS" | tr '[:upper:]' '[:lower:]')"
REVERT_STATUS=0
if [[ "$RECEIPT_STATUS_LOWER" == '0' || "$RECEIPT_STATUS_LOWER" == '0x0' ]]; then
    REVERT_STATUS=1
    run_step 'Revert diagnostics: cast run' "$RUN_OUTPUT" cast run "$TX_HASH" || true
fi

run_step 'Event logs: cast receipt logs' "$LOG_OUTPUT" cast receipt "$TX_HASH" logs || true

TRANSFER_DETECTED=0
if grep -Eqi 'transfer|ddf252ad' "$LOG_OUTPUT"; then
    TRANSFER_DETECTED=1
    TRANSFER_DATA="$(grep -Eo '0x[0-9a-fA-F]{64,}' "$LOG_OUTPUT" | tail -n 1 || true)"
    if [[ -n "$TRANSFER_DATA" ]]; then
        run_step 'Transfer decode: cast decode-event' "$DECODE_OUTPUT" \
            cast decode-event --sig 'Transfer(address indexed from,address indexed to,uint256 value)' "$TRANSFER_DATA" || true
    else
        printf '### Transfer decode: cast decode-event\n\nNo raw transfer data was available for decoding.\n\n' >> "$RAW_REPORT"
    fi
fi

GAS_USED="$(field_value gasUsed "$RECEIPT_OUTPUT")"
GAS_LIMIT="$(field_value gas "$TX_OUTPUT")"
GAS_PRICE="$(field_value effectiveGasPrice "$RECEIPT_OUTPUT")"
if [[ -z "$GAS_PRICE" ]]; then
    GAS_PRICE="$(field_value gasPrice "$TX_OUTPUT")"
fi
BLOCK_NUMBER="$(field_value blockNumber "$RECEIPT_OUTPUT")"
GAS_USED_DEC="$(to_decimal "$GAS_USED")"
GAS_LIMIT_DEC="$(to_decimal "$GAS_LIMIT")"
GAS_PRICE_DEC="$(to_decimal "$GAS_PRICE")"

GAS_SUMMARY='unavailable'
COST_SUMMARY='unavailable'
if [[ "$GAS_USED_DEC" =~ ^[0-9]+$ && "$GAS_LIMIT_DEC" =~ ^[0-9]+$ && "$GAS_LIMIT_DEC" != 0 ]]; then
    GAS_PERCENT="$(awk -v used="$GAS_USED_DEC" -v limit="$GAS_LIMIT_DEC" 'BEGIN { printf "%.1f", used * 100 / limit }')"
    GAS_SUMMARY="$GAS_USED_DEC / $GAS_LIMIT_DEC used ($GAS_PERCENT%)"
elif [[ "$GAS_USED_DEC" =~ ^[0-9]+$ ]]; then
    GAS_SUMMARY="$GAS_USED_DEC used; limit unavailable"
fi
if [[ "$GAS_USED_DEC" =~ ^[0-9]+$ && "$GAS_PRICE_DEC" =~ ^[0-9]+$ ]]; then
    COST_SUMMARY="$(awk -v used="$GAS_USED_DEC" -v price="$GAS_PRICE_DEC" 'BEGIN { printf "%.8f ETH", used * price / 1000000000000000000 }')"
fi

STATUS_SUMMARY='UNKNOWN'
REVERT_SUMMARY='Not available.'
if [[ "$REVERT_STATUS" -eq 1 ]]; then
    STATUS_SUMMARY='REVERTED'
    REVERT_SUMMARY='See the captured `cast run` output below.'
elif [[ "$RECEIPT_STATUS_LOWER" == '1' || "$RECEIPT_STATUS_LOWER" == '0x1' ]]; then
    STATUS_SUMMARY='SUCCESS'
    REVERT_SUMMARY='None.'
fi

CHAIN_LOWER="$(printf '%s' "$CHAIN" | tr '[:upper:]' '[:lower:]')"
case "$CHAIN_LOWER" in
    mainnet|ethereum)
        EXPLORER_URL="https://etherscan.io/tx/$TX_HASH"
        BLOCKSCOUT_URL="https://eth.blockscout.com/tx/$TX_HASH"
        ;;
    sepolia)
        EXPLORER_URL="https://sepolia.etherscan.io/tx/$TX_HASH"
        BLOCKSCOUT_URL="https://eth-sepolia.blockscout.com/tx/$TX_HASH"
        ;;
    base)
        EXPLORER_URL="https://basescan.org/tx/$TX_HASH"
        BLOCKSCOUT_URL="https://base.blockscout.com/tx/$TX_HASH"
        ;;
    arbitrum|arbitrum-one)
        EXPLORER_URL="https://arbiscan.io/tx/$TX_HASH"
        BLOCKSCOUT_URL="https://arbitrum.blockscout.com/tx/$TX_HASH"
        ;;
    optimism)
        EXPLORER_URL="https://optimistic.etherscan.io/tx/$TX_HASH"
        BLOCKSCOUT_URL="https://optimism.blockscout.com/tx/$TX_HASH"
        ;;
    polygon)
        EXPLORER_URL="https://polygonscan.com/tx/$TX_HASH"
        BLOCKSCOUT_URL="https://polygon.blockscout.com/tx/$TX_HASH"
        ;;
    bsc|bnb)
        EXPLORER_URL="https://bscscan.com/tx/$TX_HASH"
        BLOCKSCOUT_URL="https://bnb.blockscout.com/tx/$TX_HASH"
        ;;
    *)
        EXPLORER_URL="https://etherscan.io/tx/$TX_HASH"
        BLOCKSCOUT_URL="https://blockscout.com/"
        ;;
esac

TENDERLY_LINE='- Tenderly: unavailable (TENDERLY_API_KEY is not set).'
if [[ -n "${TENDERLY_API_KEY:-}" ]]; then
    TENDERLY_LINE="- Tenderly: https://dashboard.tenderly.co/tx/$CHAIN_LOWER/$TX_HASH"
fi

{
    printf '## EVM Transaction Debug Report\n\n'
    printf '**Hash:** `%s`\n' "$TX_HASH"
    printf '**Chain:** `%s`\n' "$CHAIN"
    printf '**Status:** %s\n' "$STATUS_SUMMARY"
    printf '**Revert Reason:** %s\n' "$REVERT_SUMMARY"
    printf '**Gas:** %s\n' "$GAS_SUMMARY"
    printf '**Gas Price:** %s\n' "${GAS_PRICE:-unavailable}"
    printf '**Block:** %s\n' "${BLOCK_NUMBER:-unavailable}"
    printf '**Cost:** %s\n\n' "$COST_SUMMARY"

    printf '### Token Transfers\n\n'
    if [[ "$TRANSFER_DETECTED" -eq 1 ]]; then
        if [[ -s "$DECODE_OUTPUT" ]]; then
            cat "$DECODE_OUTPUT"
        else
            printf 'A Transfer signature was detected, but no decoded payload was available.\n'
        fi
    else
        printf 'No standard ERC-20/ERC-721 Transfer signature was detected in the captured logs.\n'
    fi
    printf '\n### Events\n\n'
    printf 'See the captured `cast receipt <hash> logs` output in the evidence section below.\n\n'

    printf '### Links\n\n'
    printf -- '- Explorer: %s\n' "$EXPLORER_URL"
    printf -- '- Blockscout: %s\n' "$BLOCKSCOUT_URL"
    printf '%s\n\n' "$TENDERLY_LINE"
    printf '### Command Evidence\n\n'
    cat "$RAW_REPORT"
} > "$REPORT"

printf 'Wrote transaction debug report to %s\n' "$REPORT"
