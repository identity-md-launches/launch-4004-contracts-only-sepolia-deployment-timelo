// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {TimeLockMerkleDropH14} from "../../src/TimeLockMerkleDropH14.sol";
import {WalletGas} from "./WalletGas.sol";

/// @dev A treasury whose receive hook does real work: about 130,000 gas of cold storage writes.
contract BusyTreasury {
    uint256[6] private entries;

    event Received(address indexed from, uint256 amount);

    receive() external payable {
        for (uint256 i; i < entries.length; ++i) {
            entries[i] = msg.value;
        }
        emit Received(msg.sender, msg.value);
    }

    function complete(uint256 amount) external view returns (bool) {
        for (uint256 i; i < entries.length; ++i) {
            if (entries[i] != amount) return false;
        }
        return true;
    }
}

/// @dev Control for the helper: the defect it exists to find.
contract QuietPayer {
    event Sent();

    function pay() external {
        (bool ok,) = address(this).call{gas: 50_000}(abi.encodeCall(this.work, ()));
        if (ok) emit Sent();
    }

    function work() external view {
        require(gasleft() > 40_000);
    }
}

/// @notice Every transaction the contract takes does the same at the gas a wallet estimates.
///         The sweep is the one that makes an external call and inspects its result.
contract DropGasLimitsTest is WalletGas {
    address private constant SANTA = address(0x5A17A);
    address payable private constant FRESH = payable(address(0xF4E54));
    uint256 private constant INDEX = 14;

    TimeLockMerkleDropH14 private drop;
    address private owner;
    uint256 private start;
    uint256 private end;

    function setUp() public {
        drop = new TimeLockMerkleDropH14();
        (owner, start, end) = (drop.owner(), drop.UNLOCK_AT(), drop.EXPIRES_AT());
    }

    function testHelperCatchesACallThatSkipsItsWork() public {
        QuietPayer quiet = new QuietPayer();
        assertTrue(!sameAtWalletGas(SANTA, address(quiet), abi.encodeCall(quiet.pay, ())), "control not caught");
    }

    function testDeposit() public {
        vm.deal(SANTA, 1 ether);
        assertSameAtWalletGas(SANTA, address(drop), 1 ether, "");
    }

    function testSetSchemeAndClaim() public {
        // A two-leaf tree over (INDEX, SANTA) in the first scheme, etched over the root constant.
        bytes32 leaf = keccak256(bytes.concat(keccak256(abi.encode(INDEX, SANTA))));
        bytes32[] memory proof = new bytes32[](1);
        proof[0] = keccak256("sibling");
        swapRoot(leaf < proof[0] ? keccak256(abi.encode(leaf, proof[0])) : keccak256(abi.encode(proof[0], leaf)));

        TimeLockMerkleDropH14.LeafScheme scheme = TimeLockMerkleDropH14.LeafScheme.StandardIndexAccount;
        bytes memory configure = abi.encodeCall(drop.setLeafScheme, (scheme, INDEX, SANTA, proof));
        assertSameAtWalletGas(owner, address(drop), configure);
        vm.prank(owner);
        drop.setLeafScheme(scheme, INDEX, SANTA, proof);

        vm.warp(start);
        assertSameAtWalletGas(SANTA, address(drop), abi.encodeCall(drop.claim, (INDEX, leaf, proof)));
    }

    function testSweepToAccountTreasuryAndWithNothingToSend() public {
        address payable treasury = payable(address(new BusyTreasury()));
        vm.warp(end);
        assertSameAtWalletGas(owner, address(drop), abi.encodeCall(drop.sweepAfterExpiry, (FRESH)));
        vm.deal(address(drop), 1 ether);
        assertSameAtWalletGas(owner, address(drop), abi.encodeCall(drop.sweepAfterExpiry, (FRESH)));
        assertSameAtWalletGas(owner, address(drop), abi.encodeCall(drop.sweepAfterExpiry, (treasury)));
    }

    /// At any gas limit the sweep pays everything and the recipient's work is complete, or it
    /// reverts and nothing moved.
    /// forge-config: default.fuzz.runs = 1000
    function testFuzz_SweepIsAllOrNothingAtAnyGas(uint256 limit, uint96 amount) public {
        limit = 1 + limit % 300_000;
        BusyTreasury treasury = new BusyTreasury();
        uint256 balance = uint256(amount) + 1;
        vm.deal(address(drop), balance);
        vm.warp(end);
        vm.prank(owner);
        (bool ok,) = address(drop).call{gas: limit}(abi.encodeCall(drop.sweepAfterExpiry, (payable(treasury))));
        require(address(drop).balance == (ok ? 0 : balance), "vault balance");
        require(address(treasury).balance == (ok ? balance : 0), "treasury balance");
        require(treasury.complete(ok ? balance : 0), "treasury work");
        if (limit < 100_000) require(!ok, "too little gas for the treasury");
        if (limit > 250_000) require(ok, "enough gas for the treasury");
    }

    function swapRoot(bytes32 root) private {
        bytes memory code = address(drop).code;
        bytes32 old = drop.MERKLE_ROOT();
        for (uint256 i; i + 32 <= code.length; ++i) {
            assembly ("memory-safe") {
                let at := add(add(code, 32), i)
                if eq(mload(at), old) { mstore(at, root) }
            }
        }
        vm.etch(address(drop), code);
        require(drop.MERKLE_ROOT() == root, "root not replaced");
    }
}
