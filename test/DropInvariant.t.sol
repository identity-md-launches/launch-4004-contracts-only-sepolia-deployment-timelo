// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {DropFixture, DropTestBase} from "./DropTestBase.sol";
import {TimeLockMerkleDropH14} from "../src/TimeLockMerkleDropH14.sol";

/// @dev Model a small set of indices spanning two bitmap words and a single sweep recipient.
contract DropHandler is DropFixture {
    TimeLockMerkleDropH14 private immutable vault;
    uint256 public deposited;
    uint256 public paid;
    mapping(uint256 => uint64) public firstClaim;

    constructor(TimeLockMerkleDropH14 target) {
        vault = target;
    }

    function advance(uint16 secondsForward) external {
        vm.warp(block.timestamp + secondsForward);
    }

    function deposit(uint96 amount) external {
        vm.deal(address(this), amount);
        (bool ok,) = address(vault).call{value: amount}("");
        assert(ok);
        deposited += amount;
    }

    function attemptClaim(uint8 key, bool valid) external {
        uint256 index = 254 + uint256(key % 4);
        bool expected = valid && block.timestamp >= START && block.timestamp < END && firstClaim[index] == 0;
        bytes32 leaf = valid ? ROOT : bytes32(0);
        vm.prank(ALICE);
        (bool ok,) = address(vault).call(abi.encodeCall(vault.claim, (index, leaf, new bytes32[](0))));
        assert(ok == expected);
        if (expected) firstClaim[index] = uint64(block.timestamp);
    }

    function attemptSweep(bool authorized) external {
        bool expected = authorized && block.timestamp >= END;
        vm.prank(authorized ? OWNER : ALICE);
        (bool ok,) = address(vault).call(abi.encodeCall(vault.sweepAfterExpiry, (payable(BOB))));
        assert(ok == expected);
        if (expected) paid = deposited;
    }
}

contract DropInvariantTest is DropTestBase {
    DropHandler private handler;

    function setUp() public override {
        super.setUp();
        vm.warp(START - 1 hours);
        vm.deal(BOB, 0);
        handler = new DropHandler(drop);
    }

    function targetContracts() public view returns (address[] memory targets) {
        targets = new address[](1);
        targets[0] = address(handler);
    }

    function invariant_ConservationAndPermanentRecords() public view {
        assert(address(drop).balance + BOB.balance == handler.deposited());
        assert(BOB.balance == handler.paid());
        assert(drop.totalSupply() == 0);
        for (uint256 i = 254; i <= 257; ++i) {
            uint64 first = handler.firstClaim(i);
            if (first == 0) checkRecord(i, address(0), bytes32(0), 0);
            else checkRecord(i, ALICE, ROOT, first);
        }
    }
}
