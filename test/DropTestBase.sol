// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {TimeLockMerkleDropH14} from "../src/TimeLockMerkleDropH14.sol";

interface Vm {
    function warp(uint256 timestamp) external;
    function prank(address sender) external;
    function deal(address account, uint256 balance) external;
    function etch(address target, bytes calldata code) external;
    function expectRevert(bytes4 selector) external;
    function expectEmit(bool topic1, bool topic2, bool topic3, bool data, address emitter) external;
}

abstract contract DropFixture {
    Vm internal constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));
    uint64 internal constant START = 1798700400;
    uint64 internal constant END = 1798786800;
    bytes32 internal constant ROOT = 0xc33d7716fe8907bcd451116fbddf5f1b3ace1e1a9eae2b2ef54a9d4940eba865;
    address internal constant OWNER = 0x293a101C65A367263141E0F354f1c6fCD190CEf3;
    address internal constant ALICE = address(0xA11CE);
    address internal constant BOB = address(0xB0B);
}

abstract contract DropTestBase is DropFixture {
    TimeLockMerkleDropH14 internal drop;

    function setUp() public virtual {
        drop = new TimeLockMerkleDropH14();
        // No organizer leaf of the fixed root is available here, so these suites use the owner's
        // OpenRecords statement. LeafBinding.t.sol covers the closed default and the bound schemes.
        vm.prank(OWNER);
        drop.setLeafScheme(TimeLockMerkleDropH14.LeafScheme.OpenRecords, 0, address(0), new bytes32[](0));
    }

    function checkRecord(uint256 index, address who, bytes32 hash, uint64 when) internal view {
        (address claimant, bytes32 leaf, uint64 claimedAt) = drop.claimRecord(index);
        assert(claimant == who && leaf == hash && claimedAt == when);
        assert(drop.isClaimed(index) == (when != 0));
    }
}
