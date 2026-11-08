// SPDX-License-Identifier: MIT
pragma solidity 0.8.20;

import {BaseTest, ThunderLoan} from "./BaseTest.t.sol";
import {
    ThunderLoanUpgraded
} from "../../src/upgradedProtocol/ThunderLoanUpgraded.sol";

contract StorageCollisionPoC is BaseTest {
    function test_upgradeBreaksFlashLoanFee() public {
        // 1. Leer la fee ANTES del upgrade
        uint256 feeBefore = thunderLoan.getFee();

        // 2. Desplegar la nueva implementación
        ThunderLoanUpgraded upgraded = new ThunderLoanUpgraded();

        // 3. Hacer el upgrade a través del proxy
        thunderLoan.upgradeTo(address(upgraded));

        // 4. Leer la fee DESPUÉS del upgrade
        uint256 feeAfter = thunderLoan.getFee();

        // 5. Asserts que demuestran el impacto
        assertEq(feeBefore, 3e15);
        assertEq(feeAfter, 1e18);
    }
}
