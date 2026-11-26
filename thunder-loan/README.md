# Thunder Loan — Security Review

**Auditor:** Alejandro Betancourt
**Protocol:** Thunder Loan — CodeHawks AI First Flight #7
**Date:** November 2026
**Commit hash:** `035f6dc903d7ac12c4ccf6d267a09810d3d64ef8`
**Repo:** https://github.com/CodeHawks-Contests/ai-thunder-loan

> Codebase from the Cyfrin security course (2023). Practice exercise.

## Scope

|              |                                                                                      |
| ------------ | ------------------------------------------------------------------------------------ |
| Files        | `src/interfaces/*`, `src/protocol/*`, `src/upgradedProtocol/ThunderLoanUpgraded.sol` |
| nSLOC        | 387                                                                                  |
| Solc         | 0.8.20                                                                               |
| Dependencies | OpenZeppelin contracts + contracts-upgradeable v4.9.3, forge-std                     |
| Roles        | Owner (can upgrade), Liquidity Provider, User (flash loans)                          |

## Severity summary

| Severity      | Count |
| ------------- | ----- |
| High          | 3     |
| Medium        | 2     |
| Low           | 3     |
| Informational | 7     |

## Findings

| ID                                                                                                                                    | Title                                                                                   | Severity | PoC                                                          |
| ------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------- | -------- | ------------------------------------------------------------ |
| [H-01](findings/H-01-storage-collision-upgrade.md)                                                                                    | Removing `s_feePrecision` in the upgrade shifts storage: the fee goes from 0.3% to 100% | High     | [`StorageCollisionPoC.t.sol`](poc/StorageCollisionPoC.t.sol) |
| [H-02](findings/H-02-deposit-instead-of-repay.md)                                                                                     | Repaying a flash loan with `deposit` instead of `repay` allows stealing LP funds        | High     | [`ThunderLoanTest.t.sol`](poc/ThunderLoanTest.t.sol)         |
| [H-03](findings/H-03-deposit-inflates-exchange-rate.md)                                                                               | `deposit` raises the exchange rate with a fee nobody pays: LPs cannot withdraw          | High     | [`ThunderLoanTest.t.sol`](poc/ThunderLoanTest.t.sol)         |
| [M-01](findings/M-01-oracle-manipulation.md)                                                                                          | TSwap spot price used as an oracle can be manipulated to pay lower fees                 | Medium   | [`M01OraclePoC.t.sol`](poc/M01OraclePoC.t.sol)               |
| [M-02](findings/M-02-remove-token-locks-funds.md)                                                                                     | `setAllowedToken(false)` permanently locks LP funds                                     | Medium   | [`ThunderLoanTest.t.sol`](poc/ThunderLoanTest.t.sol)         |
| [L-01](findings/low-and-informational.md#l-01-repay-reverts-on-nested-flash-loans-of-the-same-token)                                  | `repay` reverts on nested flash loans of the same token                                 | Low      | [`LowsPoC.t.sol`](poc/LowsPoC.t.sol)                         |
| [L-02](findings/low-and-informational.md#l-02-the-proxy-is-deployed-uninitialized-so-anyone-can-call-initialize-and-become-the-owner) | The proxy is deployed uninitialized: anyone can become the owner                        | Low      | [`LowsPoC.t.sol`](poc/LowsPoC.t.sol)                         |
| [L-03](findings/low-and-informational.md#l-03-updateflashloanfee-changes-a-critical-parameter-without-emitting-an-event)              | `updateFlashLoanFee` does not emit an event                                             | Low      | —                                                            |
| [I-01…I-07](findings/low-and-informational.md#informational)                                                                          | Ignored return value, interface mismatch, unused code, missing checks                   | Info     | —                                                            |

## CodeHawks result

_Pending: to be filled in after the AI judge reviews the submissions._

## Methodology

1. **Scoping:** read interfaces and contracts from smallest to largest; wrote notes on
   the main flows (`deposit`, `redeem`, `flashloan`, `repay`), roles and invariants.
2. **New concepts:** UUPS proxies and `delegatecall`, position-based storage layout,
   `x·y = k` AMMs, flash loans and the AssetToken exchange rate.
3. **Manual review** driven by open questions (`// q`).
4. **Tools** (Slither and Aderyn) run after understanding the protocol, with triage of
   every result. The repo's `slither.config.json` excluded `upgradedProtocol/`, which is
   in scope, so Slither had to be re-run with overridden filter paths.
5. **A Foundry PoC** for each finding. For M-01 I wrote a minimal `x·y = k` pool,
   because the repo's TSwap mock always returns the same price.

## What I missed

Compared with the course material:

| Finding                                                                                                             | Severity   | Was it in my notes?                                            |
| ------------------------------------------------------------------------------------------------------------------- | ---------- | -------------------------------------------------------------- |
| The fee is computed in WETH units but charged in the token                                                          | High       | **Yes**: it was my first open question and I never resolved it |
| USDC (blocklist, upgradeable) could freeze the protocol                                                             | Medium/Low | Yes: the weird-token table was left pending                    |
| Owner centralization (tokens, fee, upgrades)                                                                        | Medium     | I dismissed it as an "accepted risk"                           |
| Several Informational/Gas items (NatSpec, `s_feePrecision` as `constant`, magic numbers, test coverage, fork tests) | Info/Gas   | No                                                             |

**Lesson:** just like in Puppy Raffle, the High I missed was already written down in my
own notes. An unresolved `// q` is an uninvestigated bug. Before closing an audit, every
open question must end as either "finding" or "dismissed because…".

## Beyond the course material

- **M-02** (`setAllowedToken(false)` locks funds) does not appear in the course notes.
- Investigating why the H-02 attacker walked away with more than expected led to H-03:
  the exchange rate had been inflated by deposits.

## Disclaimer

This review is a time-boxed security assessment of the code at the commit above. It
does not guarantee the absence of further vulnerabilities, and any code changed after
that commit is unreviewed.
