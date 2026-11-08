# [H-01] Removing `s_feePrecision` in `ThunderLoanUpgraded` shifts the storage layout and raises the flash loan fee from 0.3% to 100% after the upgrade

**Target:** `src/upgradedProtocol/ThunderLoanUpgraded.sol` — state variables
**Severity:** High (Impact: High · Likelihood: High)

## Summary

`ThunderLoan` sits behind a UUPS proxy, and the README states that it will be
upgraded to `ThunderLoanUpgraded`. The new implementation removes the state
variable `s_feePrecision` and replaces it with a constant. Since the proxy's
storage is not modified by the upgrade, every variable declared after it shifts
up by one slot: `s_flashLoanFee` ends up reading the value V1 stored for
`s_feePrecision` (`1e18`). After the upgrade, the flash loan fee goes from 0.3%
to 100% of the borrowed value.

## Root cause

Behind a proxy, the implementation's code reads from and writes to the proxy's
storage, and each variable is assigned a slot based on its declaration
**position**, not its name. An upgrade only changes the code, never the storage.

`ThunderLoan.sol` (V1):

```solidity
    mapping(IERC20 => AssetToken) public s_tokenToAssetToken;
@>  uint256 private s_feePrecision;
    uint256 private s_flashLoanFee; // 0.3% ETH fee
    mapping(IERC20 token => bool currentlyFlashLoaning) private s_currentlyFlashLoaning;
```

`ThunderLoanUpgraded.sol` (V2):

```solidity
    mapping(IERC20 => AssetToken) public s_tokenToAssetToken;
@>  uint256 private s_flashLoanFee; // 0.3% ETH fee
@>  uint256 public constant FEE_PRECISION = 1e18;
    mapping(IERC20 token => bool currentlyFlashLoaning) private s_currentlyFlashLoaning;
```

V2 deletes `s_feePrecision` and declares `FEE_PRECISION` as a `constant`.
Constants do not occupy storage (they are compiled into the bytecode), so the
slot previously used by `s_feePrecision` is now taken by `s_flashLoanFee`.
Layout obtained with `forge inspect <Contract> storage`:

| Slot | V1 (`ThunderLoan`)        | Value after `initialize` | V2 (`ThunderLoanUpgraded`)    |
| ---- | ------------------------- | ------------------------ | ----------------------------- |
| 202  | `s_tokenToAssetToken`     | —                        | `s_tokenToAssetToken`         |
| 203  | `s_feePrecision`          | `1e18`                   | **`s_flashLoanFee`**          |
| 204  | `s_flashLoanFee`          | `3e15`                   | **`s_currentlyFlashLoaning`** |
| 205  | `s_currentlyFlashLoaning` | —                        | —                             |

After the upgrade, V2 reads `s_flashLoanFee` from slot 203, which holds `1e18`.

**What about V2's `initialize`?** `ThunderLoanUpgraded::initialize` does set
`s_flashLoanFee = 3e15`, but it fixes nothing: the proxy was already initialized
with V1, and the `initializer` modifier prevents calling it again. That code never
runs after the upgrade.

## Impact

`s_flashLoanFee` uses a precision where `1e18 = 100%`. After the upgrade it equals
`1e18`, so `ThunderLoanUpgraded::getCalculatedFee` returns a fee equal to **100%
of the loan's value (in WETH)**, instead of the intended 0.3% (`3e15`). Example:
a loan worth 50 WETH goes from paying 0.15 to paying 50.

Consequences:

- Flash loans are no longer viable: no rational user will pay 100% of the
  borrowed value. The protocol's core functionality is broken.
- LPs stop earning yield, since it comes exclusively from flash loan fees.
- The failure is silent: the upgrade succeeds without reverting and the protocol
  appears to work.

**On a manual fix:** the owner could call `updateFlashLoanFee(3e15)` after the
upgrade, but this does not lower the severity: (1) nothing in the code or the
upgrade process signals that the fee is corrupted, so the owner must first
discover it; (2) in the meantime the protocol is unusable; and (3) a planned
upgrade that only works if an undocumented emergency fix is applied afterwards is
itself the defect.

## Likelihood

High. The README states that the upgrade to `ThunderLoanUpgraded` is planned and
includes it in scope. The failure occurs deterministically at the moment of the
upgrade, without any action from an attacker.

## Proof of Concept

The test deploys V1 behind a proxy (`BaseTest` setup), reads the fee, upgrades to
`ThunderLoanUpgraded` through the proxy as the owner, and reads the fee again.
The assertions show it goes from `3e15` (0.3%) to `1e18` (100%).

File `test/unit/StorageCollisionPoC.t.sol`:

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.20;

import { BaseTest, ThunderLoan } from "./BaseTest.t.sol";
import { ThunderLoanUpgraded } from "../../src/upgradedProtocol/ThunderLoanUpgraded.sol";

contract StorageCollisionPoC is BaseTest {
    function test_upgradeBreaksFlashLoanFee() public {
        uint256 feeBefore = thunderLoan.getFee();

        ThunderLoanUpgraded upgraded = new ThunderLoanUpgraded();
        thunderLoan.upgradeTo(address(upgraded));

        uint256 feeAfter = thunderLoan.getFee();

        assertEq(feeBefore, 3e15); // 0.3%
        assertEq(feeAfter, 1e18);  // 100%
    }
}
```

Run:

```bash
forge test --mt test_upgradeBreaksFlashLoanFee -vvv
```

```
[PASS] test_upgradeBreaksFlashLoanFee() (gas: 5622164)
Suite result: ok. 1 passed; 0 failed; 0 skipped
```

## Recommended Mitigation

Preserve V1's storage layout: instead of deleting `s_feePrecision`, keep its slot
occupied by an unused variable, so that `s_flashLoanFee` and
`s_currentlyFlashLoaning` keep their slots.

```diff
    mapping(IERC20 => AssetToken) public s_tokenToAssetToken;
-   uint256 private s_flashLoanFee; // 0.3% ETH fee
-   uint256 public constant FEE_PRECISION = 1e18;
+   uint256 private s_blank; // formerly s_feePrecision; kept to avoid shifting storage
+   uint256 private s_flashLoanFee; // 0.3% ETH fee
+   uint256 public constant FEE_PRECISION = 1e18;
    mapping(IERC20 token => bool currentlyFlashLoaning) private s_currentlyFlashLoaning;
```

Additionally, compare the storage layout of both versions before every upgrade
(`forge inspect <Contract> storage`, or OpenZeppelin's upgrades plugin, which
validates it automatically) to detect shifts.
