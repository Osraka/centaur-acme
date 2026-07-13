---
name: foundry-security-reviewer
description: Run a repeatable Foundry smart-contract security review.
---

# Foundry Security Reviewer

Use this skill to run a repeatable, evidence-based review of a Solidity
project using Foundry and any locally available static-analysis tools. Keep
the review read-only apart from the gas snapshot that `forge snapshot` may
write. Run project commands only in a trusted or isolated checkout.

## When to Use

Use this skill when the user asks for a Solidity project review, a smart
contract audit, or a Foundry security review.

## Prerequisites

- The `forge` CLI must be installed and available on `PATH`.
- The project root must contain `foundry.toml`.
- `slither` is optional and is used when available.
- `aderyn` is optional and is used when available.
- Run `scripts/run_review.sh` from the Foundry project root, or set
  `REVIEW_OUTPUT` to choose an output path.

## Procedure

Run the following steps in order. Record the command, exit status, and useful
output for each step:

1. Run `forge build` and report compiler errors and warnings.
2. Run `forge test -vv` and list every failing test with its failure output.
3. Run `forge coverage --report summary` and flag modules below 80% coverage.
4. Run `forge snapshot` to record the gas baseline.
5. If `slither` is installed, run `slither .` and include HIGH and MEDIUM
   findings in the review.
6. If `aderyn` is installed, run `aderyn .` and include critical findings in
   the review.
7. Produce `review_output.md` as a Markdown checklist that can be pasted into
   a pull-request review comment. Mark required steps as passed or failed and
   optional scanners as skipped when they are not installed.

The bundled `scripts/run_review.sh` executes this procedure, continues after
individual command failures so later evidence is still collected, and exits
non-zero when a required command fails.

## Pitfalls

- `forge coverage` can be slow on large projects; use `--match-contract` to
  narrow the review when appropriate.
- Slither can report false positives; validate each finding against the
  contract's intended behavior before escalating it.
- Gas snapshots may not be deterministic across compiler, dependency, and
  execution environments.
- A failed build can make later Foundry results incomplete; keep the build
  failure visible in the final checklist instead of treating later commands as
  proof that the project is healthy.
