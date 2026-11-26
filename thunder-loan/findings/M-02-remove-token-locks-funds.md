# [M-02] Removing a token with `setAllowedToken(token, false)` permanently locks its LPs' funds

**Target:** `src/protocol/ThunderLoan.sol` — `setAllowedToken`, `redeem`
**Severity:** Medium (Impact: High · Likelihood: Low)

## Summary

`ThunderLoan::setAllowedToken(token, false)` deletes the `s_tokenToAssetToken`
mapping entry, but the `AssetToken` contract still exists and still holds the LPs'
underlying. `redeem` uses the `revertIfNotAllowedToken` modifier, which reads that
same mapping, so from that point on no LP can withdraw. Re-allowing the token does
not fix it: it deploys a new, empty `AssetToken`, and the old one is orphaned. The
funds are locked forever.

## Root cause

```solidity
    function setAllowedToken(IERC20 token, bool allowed) external onlyOwner returns (AssetToken) {
        if (allowed) {
            ...
@>          AssetToken assetToken = new AssetToken(address(this), token, name, symbol);
            s_tokenToAssetToken[token] = assetToken;
            ...
        } else {
            AssetToken assetToken = s_tokenToAssetToken[token];
@>          delete s_tokenToAssetToken[token];
            emit AllowedTokenSet(token, assetToken, allowed);
            return assetToken;
        }
    }

    modifier revertIfNotAllowedToken(IERC20 token) {
@>      if (!isAllowedToken(token)) {
            revert ThunderLoan__NotAllowedToken(token);
        }
        _;
    }

    function isAllowedToken(IERC20 token) public view returns (bool) {
@>      return address(s_tokenToAssetToken[token]) != address(0);
    }
```

1. After the `delete`, `isAllowedToken` returns `false` and `redeem` reverts.
2. The underlying can only leave the `AssetToken` through `transferUnderlyingTo`,
   which is `onlyThunderLoan`. `ThunderLoan` only calls it from `redeem` (reverts)
   and from `flashloan` (which looks up the `AssetToken` in the same, now empty,
   mapping).
3. `setAllowedToken(token, true)` always deploys a new `AssetToken`; there is no way
   to re-link the old one.

`setAllowedToken(false)` does not check whether the `AssetToken` still holds funds.

## Impact

All principal deposited by LPs for that token is permanently locked. Neither the LPs,
nor the owner, nor re-allowing the token can recover it.

## Likelihood

Low. It requires the owner, a trusted role, to remove the token. However, this is a
legitimate administrative action (deprecating a token, reacting to an issue with it)
that can be done in good faith, and nothing in the code warns about existing deposits
or prevents it. The consequence is not a recoverable loss but a permanent lock.

## Proof of Concept

The test uses the `ThunderLoanTest` setup (an LP deposits 1,000 tokenA). The owner
removes the token, the LP's `redeem` reverts with `ThunderLoan__NotAllowedToken`, and
re-allowing the token creates a new, empty `AssetToken` while the old one still holds
the 1,000.

Add inside `ThunderLoanTest` in `test/unit/ThunderLoanTest.t.sol`:

```solidity
    function test_removingAllowedTokenLocksLpFunds() public setAllowedToken hasDeposits {
        AssetToken oldAssetToken = thunderLoan.getAssetFromToken(tokenA);

        // 1. The owner removes tokenA while LPs still have funds deposited
        vm.prank(thunderLoan.owner());
        thunderLoan.setAllowedToken(tokenA, false);

        // 2. The LP can no longer redeem: the modifier reverts
        vm.prank(liquidityProvider);
        vm.expectRevert(abi.encodeWithSelector(ThunderLoan.ThunderLoan__NotAllowedToken.selector, address(tokenA)));
        thunderLoan.redeem(tokenA, type(uint256).max);

        // 3. Re-allowing the token deploys a NEW, empty AssetToken; the old one is orphaned
        vm.prank(thunderLoan.owner());
        AssetToken newAssetToken = thunderLoan.setAllowedToken(tokenA, true);

        console.log("Funds in old AssetToken:", tokenA.balanceOf(address(oldAssetToken)));
        console.log("Funds in new AssetToken:", tokenA.balanceOf(address(newAssetToken)));

        assertTrue(address(newAssetToken) != address(oldAssetToken));
        assertEq(tokenA.balanceOf(address(oldAssetToken)), DEPOSIT_AMOUNT); // locked
        assertEq(tokenA.balanceOf(address(newAssetToken)), 0);             // empty
        assertEq(newAssetToken.balanceOf(liquidityProvider), 0);           // LP has no claim on it
    }
```

```bash
forge test --mt test_removingAllowedTokenLocksLpFunds -vv
```

```
[PASS] test_removingAllowedTokenLocksLpFunds()
  Funds in old AssetToken: 1000000000000000000000
  Funds in new AssetToken: 0
```

## Recommended Mitigation

Prevent removing a token while its `AssetToken` still holds funds:

```diff
        } else {
            AssetToken assetToken = s_tokenToAssetToken[token];
+           if (token.balanceOf(address(assetToken)) != 0) {
+               revert ThunderLoan__AssetTokenStillHasFunds();
+           }
            delete s_tokenToAssetToken[token];
            emit AllowedTokenSet(token, assetToken, allowed);
            return assetToken;
        }
```

Alternatively, separate "allowed for deposits" from "allowed for withdrawals": apply
`revertIfNotAllowedToken` only to `deposit` and `flashloan`, and let `redeem` locate
the `AssetToken` even after the token is no longer allowed.
