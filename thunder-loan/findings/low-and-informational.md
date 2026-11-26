# Low & Informational findings

Each Low below is a **separate CodeHawks submission**. The PoCs for L-01 and L-02 live
in one file, `test/unit/LowsPoC.t.sol` (included at the end of this document).

---

## [L-01] `repay` reverts on nested flash loans of the same token

**Target:** `src/protocol/ThunderLoan.sol` — `flashloan`, `repay`
**Severity:** Low (Impact: Low · Likelihood: Medium)

### Description

`flashloan` sets `s_currentlyFlashLoaning[token] = true` before the callback and
`false` at the end. If a receiver takes a second flash loan of the same token inside
its callback, the inner loan sets the flag to `false` when it finishes, even though
the outer loan is still open. `repay` requires the flag to be `true`, so the outer
loan can no longer be repaid through `repay`:

```solidity
    function flashloan(...) external {
        ...
@>      s_currentlyFlashLoaning[token] = true;
        ...
        receiverAddress.functionCall(/* executeOperation(...) */);
        ...
@>      s_currentlyFlashLoaning[token] = false;
    }

    function repay(IERC20 token, uint256 amount) public {
@>      if (!s_currentlyFlashLoaning[token]) {
            revert ThunderLoan__NotCurrentlyFlashLoaning();
        }
        ...
    }
```

### Impact

No funds are at risk: the whole transaction reverts atomically. However, the
protocol's official repayment function does not work for nested flash loans of the
same token, which breaks integrations that rely on `repay`. The only workaround is
transferring the tokens directly to the `AssetToken`.

### Proof of Concept

`NestedRepayReceiver` takes a 50 tokenA flash loan, takes a second 50 tokenA flash
loan inside the callback, and repays both with `repay`. The inner repayment succeeds;
the outer one reverts with `ThunderLoan__NotCurrentlyFlashLoaning`.

See `test_repayRevertsOnNestedFlashLoans` in `test/unit/LowsPoC.t.sol` (end of
document).

```bash
forge test --mt test_repayRevertsOnNestedFlashLoans -vv
```

### Recommended Mitigation

Track a counter of open flash loans per token instead of a boolean:

```diff
-   mapping(IERC20 token => bool currentlyFlashLoaning) private s_currentlyFlashLoaning;
+   mapping(IERC20 token => uint256 openFlashLoans) private s_openFlashLoans;
    ...
-       s_currentlyFlashLoaning[token] = true;
+       s_openFlashLoans[token] += 1;
    ...
-       s_currentlyFlashLoaning[token] = false;
+       s_openFlashLoans[token] -= 1;
    ...
-       if (!s_currentlyFlashLoaning[token]) {
+       if (s_openFlashLoans[token] == 0) {
```

---

## [L-02] The proxy is deployed uninitialized, so anyone can call `initialize` and become the owner

**Target:** `script/DeployThunderLoan.s.sol`; `src/protocol/ThunderLoan.sol` — `initialize`
**Severity:** Low (Impact: High · Likelihood: Low)

### Description

The deploy script creates the proxy with empty initialization data and never calls
`initialize`:

```solidity
    function run() public {
        vm.startBroadcast();
        ThunderLoan thunderLoan = new ThunderLoan();
@>      new ERC1967Proxy(address(thunderLoan), "");
        vm.stopBroadcast();
    }
```

`initialize` is `external` with no access control other than `initializer`, and
`__Ownable_init()` assigns ownership to `msg.sender`:

```solidity
@>  function initialize(address tswapAddress) external initializer {
@>      __Ownable_init();
        __UUPSUpgradeable_init();
        __Oracle_init(tswapAddress);
        ...
    }
```

Until someone calls it, the proxy's owner is `address(0)`, and the first caller
becomes the owner and chooses the oracle factory. Even if the team calls
`initialize` manually after deployment, it would be a separate transaction that can
be front-run.

### Impact

The attacker becomes the owner and can call `upgradeTo` with any implementation.
Because the new code runs from the proxy address, `AssetToken::transferUnderlyingTo`
(`onlyThunderLoan`) would obey it, allowing full control over any funds deposited
afterwards. Likelihood is low because this happens at deployment time, before any
deposits, and the team could detect it and redeploy.

### Proof of Concept

The test reproduces the script's deployment (proxy with empty data), shows the owner
is `address(0)`, lets an arbitrary address call `initialize` and become the owner,
and then upgrade the proxy.

See `test_anyoneCanInitializeUninitializedProxy` in `test/unit/LowsPoC.t.sol` (end
of document).

```bash
forge test --mt test_anyoneCanInitializeUninitializedProxy -vv
```

### Recommended Mitigation

Initialize the proxy atomically in the same deployment transaction:

```diff
        ThunderLoan thunderLoan = new ThunderLoan();
-       new ERC1967Proxy(address(thunderLoan), "");
+       new ERC1967Proxy(
+           address(thunderLoan),
+           abi.encodeCall(ThunderLoan.initialize, (tswapPoolFactory))
+       );
```

---

## [L-03] `updateFlashLoanFee` changes a critical parameter without emitting an event

**Target:** `src/protocol/ThunderLoan.sol` — `updateFlashLoanFee`
**Severity:** Low (Impact: Low · Likelihood: High)

### Description

```solidity
    function updateFlashLoanFee(uint256 newFee) external onlyOwner {
        if (newFee > s_feePrecision) {
            revert ThunderLoan__BadNewFee();
        }
@>      s_flashLoanFee = newFee;
    }
```

The fee applies to every flash loan, but its changes are not observable off-chain.
Users, LPs and indexers cannot track fee changes without reading storage.

### Recommended Mitigation

```diff
+   event FlashLoanFeeUpdated(uint256 newFee);
    ...
        s_flashLoanFee = newFee;
+       emit FlashLoanFeeUpdated(newFee);
```

---

## Informational

- **[I-01] The `bool` returned by `executeOperation` is ignored.** `flashloan` calls
  the receiver with `functionCall` and never checks the return value (flagged by
  Slither/Aderyn; the detector is silenced in the code). Repayment is enforced by the
  balance check, so there is no fund risk, but the interface promises a return value
  with no effect, unlike Aave, where returning `false` reverts.
- **[I-02] `IThunderLoan` is not implemented by `ThunderLoan`, and the `repay`
  signatures differ:** `repay(address, uint256)` in the interface vs
  `repay(IERC20, uint256)` in the contract.
- **[I-03] Unused import:** `IFlashLoanReceiver.sol` imports `IThunderLoan` without
  using it (it is only consumed by a test mock through this file).
- **[I-04] Unused error:** `ThunderLoan__ExhangeRateCanOnlyIncrease` is never used
  (and contains a typo: "Exhange").
- **[I-05] Missing zero-address check** in `OracleUpgradeable::__Oracle_init_unchained`
  when setting `s_poolFactory`.
- **[I-06] Public functions not used internally could be `external`:** `repay`,
  `getAssetFromToken`, `isCurrentlyFlashLoaning`.
- **[I-07] `slither-disable` comments use non-existent detector names**
  (`reentrancy-vulnerabilities-2/3`), so they silence nothing: Slither still reports
  `reentrancy-balance` on those lines.

---

## PoC file: `test/unit/LowsPoC.t.sol`

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.20;

import { Test, console } from "forge-std/Test.sol";
import { BaseTest, ThunderLoan } from "./BaseTest.t.sol";
import { ERC1967Proxy } from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { ThunderLoanUpgraded } from "../../src/upgradedProtocol/ThunderLoanUpgraded.sol";

contract LowsPoC is BaseTest {
    address liquidityProvider = makeAddr("liquidityProvider");

    function _allowAndDeposit() internal {
        thunderLoan.setAllowedToken(tokenA, true);
        tokenA.mint(liquidityProvider, 1000e18);
        vm.startPrank(liquidityProvider);
        tokenA.approve(address(thunderLoan), 1000e18);
        thunderLoan.deposit(tokenA, 1000e18);
        vm.stopPrank();
    }

    // L-01
    function test_repayRevertsOnNestedFlashLoans() public {
        _allowAndDeposit();
        NestedRepayReceiver receiver = new NestedRepayReceiver(address(thunderLoan));
        tokenA.mint(address(receiver), 10e18); // enough for both fees

        vm.expectRevert(ThunderLoan.ThunderLoan__NotCurrentlyFlashLoaning.selector);
        thunderLoan.flashloan(address(receiver), tokenA, 50e18, "");
    }

    // L-02
    function test_anyoneCanInitializeUninitializedProxy() public {
        // Same deployment as script/DeployThunderLoan.s.sol: proxy created with empty data
        ThunderLoan implementation = new ThunderLoan();
        ERC1967Proxy proxy = new ERC1967Proxy(address(implementation), "");
        ThunderLoan freshThunderLoan = ThunderLoan(address(proxy));

        assertEq(freshThunderLoan.owner(), address(0)); // nobody owns it yet

        address attacker = makeAddr("attacker");
        vm.prank(attacker);
        freshThunderLoan.initialize(attacker); // attacker also picks the oracle factory

        assertEq(freshThunderLoan.owner(), attacker);

        // As owner, the attacker can upgrade to any implementation
        ThunderLoanUpgraded anyImplementation = new ThunderLoanUpgraded();
        vm.prank(attacker);
        freshThunderLoan.upgradeTo(address(anyImplementation));
    }
}

contract NestedRepayReceiver {
    ThunderLoan thunderLoan;
    bool nested;

    constructor(address _thunderLoan) {
        thunderLoan = ThunderLoan(_thunderLoan);
    }

    function executeOperation(address token, uint256 amount, uint256 fee, address, bytes calldata)
        external
        returns (bool)
    {
        if (!nested) {
            nested = true;
            // Inner flash loan of the same token
            thunderLoan.flashloan(address(this), IERC20(token), amount, "");
        }
        // Repay via the official function: works for the inner loan,
        // reverts for the outer one because the inner loan reset the flag
        IERC20(token).approve(address(thunderLoan), amount + fee);
        thunderLoan.repay(IERC20(token), amount + fee);
        return true;
    }
}
```
