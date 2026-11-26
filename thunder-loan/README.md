# Thunder Loan — Practice Audit (CodeHawks AI First Flight #7)

> Codebase from the Cyfrin security course (2023). Practice exercise.
> **Auditor:** Alejandro Betancourt · **Date:** November 2026

|                 |                                                                                                  |
| --------------- | ------------------------------------------------------------------------------------------------ |
| Scope           | `src/interfaces/*`, `src/protocol/*`, `src/upgradedProtocol/ThunderLoanUpgraded.sol` (387 nSLOC) |
| Audited commit  | `035f6dc` (repo `CodeHawks-Contests/ai-thunder-loan`)                                            |
| Compiler / deps | Solc 0.8.20 · OpenZeppelin contracts + upgradeable v4.9.3                                        |
| Tools           | Foundry, Slither, Aderyn, `forge inspect storage`                                                |

## Summary

| Severity      | Count |
| ------------- | ----- |
| High          | 3     |
| Medium        | 2     |
| Low           | 3     |
| Informational | 7     |

| ID   | Title                                                                                   | Severity | PoC |
| ---- | --------------------------------------------------------------------------------------- | -------- | --- |
| H-01 | Removing `s_feePrecision` in the upgrade shifts storage: the fee goes from 0.3% to 100% | High     | ✅  |
| H-02 | Repaying a flash loan with `deposit` instead of `repay` allows stealing LP funds        | High     | ✅  |
| H-03 | `deposit` raises the exchange rate with a fee nobody pays: LPs cannot withdraw          | High     | ✅  |
| M-01 | TSwap spot price used as an oracle can be manipulated to pay lower fees                 | Medium   | ✅  |
| M-02 | `setAllowedToken(false)` permanently locks LP funds                                     | Medium   | ✅  |
| L-01 | `repay` reverts on nested flash loans of the same token                                 | Low      | ✅  |
| L-02 | The proxy is deployed uninitialized: anyone can become the owner                        | Low      | ✅  |
| L-03 | `updateFlashLoanFee` does not emit an event                                             | Low      | —   |

Details for each finding in `findings/`. PoCs in `poc/`.

## Methodology

1. **Scoping:** read interfaces and contracts from smallest to largest; wrote notes on
   the main flows (`deposit`, `redeem`, `flashloan`, `repay`), roles and invariants.
2. **New concepts:** UUPS proxies and `delegatecall`, position-based storage layout,
   `x·y = k` AMMs, flash loans and the AssetToken exchange rate.
3. **Manual review** driven by open questions (`// q`).
4. **Tools** (Slither and Aderyn) run after understanding the protocol, with triage of
   every result. Note: the repo's `slither.config.json` excluded `upgradedProtocol/`,
   which is in scope.
5. **A Foundry PoC** for each finding. For M-01 I wrote my own `x·y = k` pool, because
   the repo's mock always returns the same price.

## What I missed

Compared with the course material:

| Finding                                                                                                             | Severity   | Was it in my notes?                                            |
| ------------------------------------------------------------------------------------------------------------------- | ---------- | -------------------------------------------------------------- |
| The fee is computed in WETH units but charged in the token                                                          | High       | **Yes**: it was my first open question and I never resolved it |
| USDC (blocklist, upgradeable) could freeze the protocol                                                             | Medium/Low | Yes: the weird-token table was left pending                    |
| Owner centralization (tokens, fee, upgrades)                                                                        | Medium     | I dismissed it as an "accepted risk"                           |
| Several Informational/Gas items (NatSpec, `s_feePrecision` as `constant`, magic numbers, test coverage, fork tests) | Info/Gas   | No                                                             |

**Lesson:** just like in Puppy Raffle, the High I missed was already written down in
my own notes. An unresolved `// q` is an uninvestigated bug. Before closing an audit,
every open question must end as either "finding" or "dismissed because…".

## Beyond the course material

- **M-02** (`setAllowedToken(false)` locks funds) does not appear in the course notes.
- Investigating why the H-02 attacker walked away with more than expected led to H-03:
  the exchange rate had been inflated by deposits.
