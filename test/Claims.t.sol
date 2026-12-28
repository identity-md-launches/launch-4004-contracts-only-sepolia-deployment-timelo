// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {MerkleProof} from "@openzeppelin/contracts/utils/cryptography/MerkleProof.sol";
import {DropTestBase} from "./DropTestBase.sol";
import {TimeLockMerkleDropH14} from "../src/TimeLockMerkleDropH14.sol";

contract ClaimsTest is DropTestBase {
    event DropClaimed(
        uint8 indexed dropHour, uint256 indexed index, address indexed claimant, bytes32 leaf, uint64 claimedAt
    );

    function testLaunchValues() public view {
        assert(drop.owner() == OWNER && drop.owner() != address(this));
        assert(drop.DROP_HOUR() == 14 && drop.MERKLE_ROOT() == ROOT);
        assert(drop.UNLOCK_AT() == START && drop.EXPIRES_AT() == END && END - START == 1 days);
        assert(keccak256(bytes(drop.symbol())) == keccak256("TLMD14"));
        assert(drop.totalSupply() == 0);
        checkRecord(0, address(0), bytes32(0), 0);
    }

    function testFuzz_ConstructorHasNoTimeGate(uint256 timestamp) public {
        vm.warp(timestamp);
        TimeLockMerkleDropH14 fresh = new TimeLockMerkleDropH14{salt: bytes32(timestamp)}();
        assert(fresh.owner() == OWNER);
        assert(fresh.isWindowOpen() == (timestamp >= START && timestamp < END));
    }

    function testDeploymentAtUnlockAndAfterExpiry() public {
        vm.warp(START);
        assert((new TimeLockMerkleDropH14()).isWindowOpen());
        vm.warp(END);
        assert(!(new TimeLockMerkleDropH14()).isWindowOpen());
        vm.warp(END + 1);
        assert(!(new TimeLockMerkleDropH14()).isWindowOpen());
    }

    function testOneSecondEarlyEvenWithValidProof() public {
        vm.warp(START - 1);
        assert(!drop.isWindowOpen());
        assert(drop.verifyLeaf(ROOT, new bytes32[](0)));
        vm.expectRevert(TimeLockMerkleDropH14.NotYetUnlocked.selector);
        drop.claim(14, ROOT, new bytes32[](0));
        vm.expectRevert(TimeLockMerkleDropH14.NotYetUnlocked.selector);
        drop.claim(14, bytes32(0), new bytes32[](0));
        checkRecord(14, address(0), bytes32(0), 0);
    }

    function testFirstAndLastSecondAcrossBitmapWords() public {
        claimAndCheck(255, ALICE, START);
        checkRecord(254, address(0), bytes32(0), 0);
        checkRecord(256, address(0), bytes32(0), 0);
        claimAndCheck(256, BOB, END - 1);
        checkRecord(255, ALICE, ROOT, START);
        checkRecord(257, address(0), bytes32(0), 0);
        assert(drop.totalSupply() == 0);
    }

    function testExpiryPrecedesDuplicateAndInvalidProof() public {
        claimAndCheck(0, ALICE, START);
        vm.warp(END);
        assert(!drop.isWindowOpen());
        assert(drop.verifyLeaf(ROOT, new bytes32[](0)));
        vm.expectRevert(TimeLockMerkleDropH14.DropExpired.selector);
        drop.claim(1, ROOT, new bytes32[](0));
        vm.expectRevert(TimeLockMerkleDropH14.DropExpired.selector);
        drop.claim(0, bytes32(0), new bytes32[](0));
        checkRecord(1, address(0), bytes32(0), 0);
        checkRecord(0, ALICE, ROOT, START);
    }

    function testDuplicatePrecedesInvalidProofAndCannotOverwriteRecord() public {
        claimAndCheck(14, ALICE, START);
        vm.warp(START + 1);
        vm.expectRevert(TimeLockMerkleDropH14.AlreadyClaimed.selector);
        vm.prank(BOB);
        drop.claim(14, ROOT, new bytes32[](0));
        vm.expectRevert(TimeLockMerkleDropH14.AlreadyClaimed.selector);
        vm.prank(ALICE);
        drop.claim(14, bytes32(0), new bytes32[](0));
        checkRecord(14, ALICE, ROOT, START);
    }

    function testInvalidProofDoesNotConsumeIndex() public {
        vm.warp(START);
        bytes32[] memory proof = new bytes32[](2);
        proof[0] = keccak256("left");
        proof[1] = keccak256("right");
        assert(!drop.verifyLeaf(ROOT, proof));
        vm.expectRevert(TimeLockMerkleDropH14.InvalidProof.selector);
        drop.claim(0, ROOT, proof);
        assert(!drop.verifyLeaf(bytes32(0), new bytes32[](0)));
        vm.expectRevert(TimeLockMerkleDropH14.InvalidProof.selector);
        drop.claim(0, bytes32(0), new bytes32[](0));
        checkRecord(0, address(0), bytes32(0), 0);
        claimAndCheck(0, ALICE, START + 1);
    }

    // Only after the owner's OpenRecords statement: a zero-sibling path is accepted and neither
    // the caller nor the index is bound. A fresh deployment rejects this (LeafBinding.t.sol).
    function testOpenRecordsModeDoesNotBindCallerOrIndex() public {
        assert(drop.leafScheme() == TimeLockMerkleDropH14.LeafScheme.OpenRecords);
        claimAndCheck(0, ALICE, START);
        claimAndCheck(type(uint256).max, BOB, START + 1);
        checkRecord(0, ALICE, ROOT, START);
    }

    function testFuzz_ClaimSetsOnlyItsBit(uint256 index, uint32 offset) public {
        uint64 when = START + offset % 1 days;
        claimAndCheck(index, ALICE, when);
        checkRecord(index ^ 1, address(0), bytes32(0), 0);
        checkRecord(index ^ 256, address(0), bytes32(0), 0);
        claimAndCheck(index ^ 1, BOB, when);
        checkRecord(index, ALICE, ROOT, when);
        vm.expectRevert(TimeLockMerkleDropH14.AlreadyClaimed.selector);
        drop.claim(index, ROOT, new bytes32[](0));
    }

    function testFuzz_ProofMatchesSortedPairHashes(bytes32 leaf, bytes32 siblingA, bytes32 siblingB) public {
        bytes32[] memory proof = new bytes32[](2);
        proof[0] = siblingA;
        proof[1] = siblingB;
        bytes32 computed = pair(pair(leaf, siblingA), siblingB);
        // Positive control for a two-sibling path under its own, independently calculated root.
        assert(MerkleProof.verify(proof, computed, leaf));
        assert(drop.verifyLeaf(leaf, proof) == (computed == ROOT));
        vm.warp(START);
        if (computed != ROOT) vm.expectRevert(TimeLockMerkleDropH14.InvalidProof.selector);
        drop.claim(1, leaf, proof);
        assert(drop.isClaimed(1) == (computed == ROOT));
    }

    function pair(bytes32 a, bytes32 b) private pure returns (bytes32) {
        return a < b ? keccak256(abi.encode(a, b)) : keccak256(abi.encode(b, a));
    }

    function claimAndCheck(uint256 index, address who, uint64 when) private {
        vm.warp(when);
        assert(drop.isWindowOpen() && !drop.isClaimed(index));
        vm.expectEmit(true, true, true, true, address(drop));
        emit DropClaimed(14, index, who, ROOT, when);
        vm.prank(who);
        drop.claim(index, ROOT, new bytes32[](0));
        checkRecord(index, who, ROOT, when);
    }
}
