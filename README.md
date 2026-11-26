# CodeHawks Security Portfolio

Smart contract security reviews by **Alejandro Betancourt**, written while training as
a competitive auditor on [CodeHawks](https://codehawks.cyfrin.io) First Flights.

Each review includes the full findings write-up, runnable Foundry proofs of concept,
and an honest account of what I missed compared with the official results.

> These are **practice audits** on public codebases from the Cyfrin security course.
> Their vulnerabilities are publicly documented; the goal here is to show method,
> PoCs and learning, not novel discoveries.

## Reviews

| Protocol                      | Platform                     | Focus                                                                 | Findings        | PoCs |
| ----------------------------- | ---------------------------- | --------------------------------------------------------------------- | --------------- | ---- |
| [Puppy Raffle](puppy-raffle/) | CodeHawks First Flight #1    | Reentrancy, weak randomness, integer truncation, DoS                  | 3 H · 2 M · 2 L | ✅   |
| [Thunder Loan](thunder-loan/) | CodeHawks AI First Flight #7 | Flash loans, AMM oracle manipulation, UUPS proxies, storage collision | 3 H · 2 M · 3 L | ✅   |

## Method

1. **Scoping:** commit hash, compiler and dependency versions, roles, tokens, known
   issues.
2. **Recon:** read the code to understand it before hunting, smallest files first;
   write down flows, invariants and open questions (`// q`).
3. **Manual review:** answer every open question until it becomes a finding or is
   dismissed with a reason.
4. **Static analysis** (Slither, Aderyn) after understanding the protocol, with
   triage of every result, including checking the tool configuration itself.
5. **Proof of concept:** every High and Medium ships with a runnable Foundry test.
6. **Post-mortem:** compare with the official findings and document what I missed.

## Tooling

Foundry (forge, cast, chisel) · Slither · Aderyn · `forge inspect` for storage layouts

## Repository layout

```
<protocol>/
├── README.md     # scope, summary, results, what I missed
├── findings/     # one file per High/Medium, plus Low & Informational
└── poc/          # Foundry tests referenced by the findings
```

To run a PoC, clone the protocol's original repo at the commit listed in its README,
copy the file from `poc/` into its `test/` folder, and run `forge test --mt <test_name> -vv`.

## Disclaimer

These reviews are time-boxed security assessments of the code at the commits listed
in each report. They do not guarantee the absence of further vulnerabilities.
