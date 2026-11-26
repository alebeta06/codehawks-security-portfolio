# [H-03] `deposit` updates the exchange rate with a fee nobody pays, making the accounting insolvent and blocking LP withdrawals

**Target:** `src/protocol/ThunderLoan.sol` — `deposit`
**Severity:** High (Impact: High · Likelihood: High)

## Summary

The `AssetToken` exchange rate tracks how much underlying each `AssetToken` is worth,
and should only increase when real money comes in (flash loan fees). However,
`ThunderLoan::deposit` computes a fee on the deposited amount and calls
`updateExchangeRate` with it, even though the LP is only charged `amount`. The
exchange rate rises as if a fee had been paid that never was. The accounting
promises more underlying than the contract holds, and LPs cannot withdraw their
funds.

## Root cause

```solidity
    function deposit(IERC20 token, uint256 amount) external revertIfZero(amount) revertIfNotAllowedToken(token) {
        AssetToken assetToken = s_tokenToAssetToken[token];
        uint256 exchangeRate = assetToken.getExchangeRate();
        uint256 mintAmount = (amount * assetToken.EXCHANGE_RATE_PRECISION()) / exchangeRate;
        emit Deposit(msg.sender, token, amount);
        assetToken.mint(msg.sender, mintAmount);
@>      uint256 calculatedFee = getCalculatedFee(token, amount);
@>      assetToken.updateExchangeRate(calculatedFee);
        token.safeTransferFrom(msg.sender, address(assetToken), amount);
    }
```

`updateExchangeRate(fee)` distributes `fee` across all `AssetToken` holders:

```
newRate = oldRate × (totalSupply + fee) / totalSupply
```

In a flash loan that fee is actually collected. In `deposit` it is not: only
`amount` comes in. Every deposit increases the theoretical value of the
`AssetTokens` without increasing the underlying.

## Impact

Example with a single LP (0.3% fee, price 1):

- The LP deposits 1,000 and receives 1,000 `AssetTokens`.
- `deposit` credits a phantom fee of 3: the rate goes from 1 to **1.003**.
- Their 1,000 `AssetTokens` are "worth" 1,003, but the `AssetToken` only holds
  **1,000**.
- Redeeming everything tries to send 1,003 and **reverts** due to insufficient
  balance.

Consequences:

- LPs cannot withdraw the full amount of their funds.
- With several LPs, the first ones to withdraw take part of the others' money and the
  last one cannot withdraw theirs. Every `deposit` widens the gap.
- The yield reported by the protocol is fictitious.

It affects the LPs' principal in the protocol's most basic flow (deposit and
withdraw).

## Likelihood

High. It happens on every `deposit`, with no attacker and no special conditions.

## Proof of Concept

The test uses the `ThunderLoanTest` setup: an LP deposits 1,000 tokenA (`hasDeposits`
modifier). It shows that the accounting promises 1,003 while the `AssetToken` holds
1,000, and that redeeming everything reverts due to insufficient balance.

Add inside `ThunderLoanTest` in `test/unit/ThunderLoanTest.t.sol`:

```solidity
    function test_depositInflatesExchangeRateAndBlocksRedeem() public setAllowedToken hasDeposits {
        AssetToken assetToken = thunderLoan.getAssetFromToken(tokenA);

        uint256 lpAssetTokens = assetToken.balanceOf(liquidityProvider);
        uint256 rate = assetToken.getExchangeRate();
        uint256 owed = (lpAssetTokens * rate) / assetToken.EXCHANGE_RATE_PRECISION();
        uint256 held = tokenA.balanceOf(address(assetToken));

        console.log("LP AssetTokens:               ", lpAssetTokens);
        console.log("Exchange rate:                ", rate);
        console.log("Amount redeem will try to send:", owed);
        console.log("Actual underlying in AssetToken:", held);

        assertGt(owed, held); // accounting promises more than it holds

        vm.prank(liquidityProvider);
        vm.expectRevert("ERC20: transfer amount exceeds balance");
        thunderLoan.redeem(tokenA, type(uint256).max);
    }
```

```bash
forge test --mt test_depositInflatesExchangeRateAndBlocksRedeem -vv
```

```
[PASS] test_depositInflatesExchangeRateAndBlocksRedeem()
  LP AssetTokens:                1000000000000000000000
  Exchange rate:                 1003000000000000000
  Amount redeem will try to send: 1003000000000000000000
  Actual underlying in AssetToken: 1000000000000000000000
```

## Recommended Mitigation

Remove the exchange rate update from `deposit`. The rate should only increase when a
real fee comes in, in `flashloan`. (This is exactly the change made in
`ThunderLoanUpgraded`.)

```diff
    function deposit(IERC20 token, uint256 amount) external revertIfZero(amount) revertIfNotAllowedToken(token) {
        AssetToken assetToken = s_tokenToAssetToken[token];
        uint256 exchangeRate = assetToken.getExchangeRate();
        uint256 mintAmount = (amount * assetToken.EXCHANGE_RATE_PRECISION()) / exchangeRate;
        emit Deposit(msg.sender, token, amount);
        assetToken.mint(msg.sender, mintAmount);
-       uint256 calculatedFee = getCalculatedFee(token, amount);
-       assetToken.updateExchangeRate(calculatedFee);
        token.safeTransferFrom(msg.sender, address(assetToken), amount);
    }
```
