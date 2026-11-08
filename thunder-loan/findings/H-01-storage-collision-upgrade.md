# [H-01] Eliminar `s_feePrecision` en `ThunderLoanUpgraded` desplaza el storage y dispara la fee de los flash loans del 0.3% al 100% tras el upgrade

**Target:** `src/upgradedProtocol/ThunderLoanUpgraded.sol` — variables de estado
**Severity:** High (Impact: High · Likelihood: High)

## Summary

`ThunderLoan` vive detrás de un proxy UUPS y el README indica que se va a hacer
upgrade a `ThunderLoanUpgraded`. La nueva implementación elimina la variable de
estado `s_feePrecision` y la sustituye por una constante. Como el storage del proxy
no cambia con el upgrade, todas las variables declaradas después se desplazan un
slot: `s_flashLoanFee` pasa a leer el valor que V1 guardó para `s_feePrecision`
(`1e18`). Tras el upgrade, la fee de los flash loans pasa del 0.3% al 100% del
valor prestado.

## Root cause

En un proxy, el código de la implementación lee y escribe en el storage del proxy,
y cada variable se asigna a un slot según su **posición** de declaración, no según
su nombre. Un upgrade solo cambia el código, nunca el storage.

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

V2 borra `s_feePrecision` y declara `FEE_PRECISION` como `constant`. Las constantes
no ocupan storage (se compilan dentro del bytecode), así que el slot que ocupaba
`s_feePrecision` lo pasa a ocupar `s_flashLoanFee`. Layout obtenido con
`forge inspect <Contrato> storage`:

| Slot | V1 (`ThunderLoan`)        | Valor tras `initialize` | V2 (`ThunderLoanUpgraded`)    |
| ---- | ------------------------- | ----------------------- | ----------------------------- |
| 202  | `s_tokenToAssetToken`     | —                       | `s_tokenToAssetToken`         |
| 203  | `s_feePrecision`          | `1e18`                  | **`s_flashLoanFee`**          |
| 204  | `s_flashLoanFee`          | `3e15`                  | **`s_currentlyFlashLoaning`** |
| 205  | `s_currentlyFlashLoaning` | —                       | —                             |

Tras el upgrade, V2 lee `s_flashLoanFee` del slot 203, que contiene `1e18`.

**¿Y el `initialize` de V2?** `ThunderLoanUpgraded::initialize` sí asigna
`s_flashLoanFee = 3e15`, pero no corrige nada: el proxy ya fue inicializado con V1
y el modifier `initializer` impide volver a llamarlo. Ese código nunca se ejecuta
después del upgrade.

## Impact

`s_flashLoanFee` usa una precisión de `1e18 = 100%`. Tras el upgrade vale `1e18`,
así que `ThunderLoanUpgraded::getCalculatedFee` devuelve una fee igual al **100%
del valor (en WETH) del préstamo**, frente al 0.3% previsto (`3e15`). Ejemplo: un
préstamo valorado en 50 WETH pasa de pagar 0.15 a pagar 50.

Consecuencias:

- Los flash loans dejan de ser viables: ningún usuario racional paga el 100% del
  valor prestado. Se rompe la funcionalidad principal del protocolo.
- Los LP dejan de obtener rendimiento, porque este sale únicamente de las fees de
  los flash loans.
- El fallo es silencioso: el upgrade se completa sin revertir y el protocolo parece
  funcionar.

**Sobre la corrección manual:** el owner podría llamar a
`updateFlashLoanFee(3e15)` tras el upgrade, pero eso no reduce la severidad: (1)
nada en el código ni en el proceso de upgrade avisa de que la fee está corrupta,
así que el owner tiene que descubrirlo primero; (2) mientras tanto el protocolo
queda inutilizable; y (3) que el upgrade previsto solo funcione si se aplica una
corrección de emergencia no documentada es en sí el defecto.

## Likelihood

High. El README declara que el upgrade a `ThunderLoanUpgraded` está planeado y lo
incluye en el scope. El fallo se produce de forma determinista en el momento del
upgrade, sin ninguna acción de un atacante.

## Proof of Concept

El test despliega V1 detrás de un proxy (setup de `BaseTest`), lee la fee, hace el
upgrade a `ThunderLoanUpgraded` a través del proxy como owner y vuelve a leer la
fee. Los asserts muestran que pasa de `3e15` (0.3%) a `1e18` (100%).

Archivo `test/unit/StorageCollisionPoC.t.sol`:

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

Ejecución:

```bash
forge test --mt test_upgradeBreaksFlashLoanFee -vvv
```

```
[PASS] test_upgradeBreaksFlashLoanFee() (gas: 5622164)
Suite result: ok. 1 passed; 0 failed; 0 skipped
```

## Recommended Mitigation

Mantener el layout de storage de V1: en lugar de borrar `s_feePrecision`, dejar
su slot ocupado por una variable que ya no se use, de modo que `s_flashLoanFee` y
`s_currentlyFlashLoaning` conserven sus slots.

```diff
    mapping(IERC20 => AssetToken) public s_tokenToAssetToken;
-   uint256 private s_flashLoanFee; // 0.3% ETH fee
-   uint256 public constant FEE_PRECISION = 1e18;
+   uint256 private s_blank; // antes s_feePrecision; se conserva para no desplazar el storage
+   uint256 private s_flashLoanFee; // 0.3% ETH fee
+   uint256 public constant FEE_PRECISION = 1e18;
    mapping(IERC20 token => bool currentlyFlashLoaning) private s_currentlyFlashLoaning;
```

Además, comparar el layout de las dos versiones antes de cada upgrade
(`forge inspect <Contrato> storage`, o el plugin de upgrades de OpenZeppelin, que
lo valida automáticamente) para detectar desplazamientos.
