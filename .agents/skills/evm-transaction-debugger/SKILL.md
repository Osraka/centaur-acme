---
name: evm-transaction-debugger
description: Debug EVM transactions with read-only Foundry RPC tools.
---

# EVM Transaction Debugger

Use this skill to produce a reproducible, read-only report for an EVM
transaction. Never sign, submit, or replay a transaction against a live
network as a state-changing operation. Do not request or store private keys.

## When to Use

Use this skill when a user provides an EVM transaction hash and asks why it
reverted, what was transferred, which events were emitted, or how much gas it
used.

## Prerequisites

- The `cast` CLI must be installed and available on `PATH` as part of Foundry.
- Set `ETH_RPC_URL` to a read-capable RPC endpoint for the target chain.
- `ETHERSCAN_API_KEY` is optional and is not required for the local report.
- `TENDERLY_API_KEY` is optional and enables a Tenderly reference link.
- The transaction hash must be a 32-byte hexadecimal hash beginning with `0x`.

## How to Run

Run the bundled script from the overlay root with the transaction hash and an
optional chain label. The chain defaults to Ethereum mainnet. The script writes
`debug_report.md` in the current directory; set `DEBUG_REPORT` to use another
path.

```bash
scripts/debug_tx.sh 0x<64-hex-characters> [chain]
```

The script only reads transaction data. Confirm that `ETH_RPC_URL` points to
the intended network before running it.

## Procedure

The script follows this order and records command output and exit status:

1. Validate the transaction hash, `cast`, and the RPC environment.
2. Run `cast tx <hash>` for sender, recipient, value, gas limit, and gas price.
3. Run `cast receipt <hash>` for status, gas used, and block information.
4. If the receipt status is zero, run `cast run <hash>` to capture revert
   diagnostics without submitting a transaction.
5. Run `cast receipt <hash> logs` for the transaction-scoped event log output.
6. When a standard ERC-20/ERC-721 `Transfer` signature is present, attempt
   `cast decode-event` and record the result without hiding decode failures.
7. Report gas used versus the transaction limit, gas price, and estimated ETH
   cost when the RPC returns numeric values.
8. Add an Etherscan or chain-specific explorer link, a Blockscout fallback, and
   a Tenderly reference link when `TENDERLY_API_KEY` is set.
9. Write the findings as a Markdown report, including failed commands and
   unavailable data rather than presenting them as successful checks.

## Quick Reference

```bash
export ETH_RPC_URL=https://<read-only-rpc-endpoint>
scripts/debug_tx.sh 0x<tx-hash> mainnet
cat debug_report.md
```

The script accepts common labels such as `mainnet`, `sepolia`, `base`,
`arbitrum`, `optimism`, `polygon`, and `bsc`. The label selects links and does
not replace the RPC endpoint.

## Output Format

The report contains a concise summary followed by raw command evidence:

```markdown
## EVM Transaction Debug Report
**Hash:** 0x...
**Status:** REVERTED / SUCCESS / UNKNOWN
**Revert Reason:** ...
**Gas:** 85000 / 200000 used (42.5%)
**Cost:** 0.0021 ETH

### Token Transfers
- Transfer decoding output, or an explicit unavailable note.

### Events
- Raw event/log evidence from the RPC.

### Links
- Explorer: ...
- Blockscout: ...
- Tenderly: ...
```

## Pitfalls

- `cast run` may require an archive-capable RPC endpoint, especially for older
  transactions.
- Proxy contract revert data may identify the implementation contract rather
  than the proxy address.
- Private transactions or pruned RPC data may not expose logs or receipts.
- A wrong chain label or `ETH_RPC_URL` can produce a valid-looking answer for
  the wrong network; verify both before relying on the report.
- `cast receipt <hash> logs` and event decoding depend on the RPC and available
  ABI data. A missing decode is evidence of limited metadata, not proof that no
  event was emitted.
- `cast logs` is a block/topic filter command, not a transaction-hash lookup.
  Do not pass a transaction hash to it as if it were transaction-scoped.
- Gas cost is reported from the receipt fields when available. Rollup fees can
  include additional L1 data costs that are not represented by execution gas.
