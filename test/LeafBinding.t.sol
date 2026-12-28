// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {DropFixture} from "./DropTestBase.sol";
import {TimeLockMerkleDropH14} from "../src/TimeLockMerkleDropH14.sol";

/// @dev The organizer's leaves for the fixed root are not available, so a bound claim cannot
///      succeed against it. Each bound scheme is exercised on a deployed instance whose runtime
///      differs only in the 32-byte root constant, replaced by the root of a four-leaf tree.
contract LeafBindingTest is DropFixture {
    event DropClaimed(
        uint8 indexed dropHour, uint256 indexed index, address indexed claimant, bytes32 leaf, uint64 claimedAt
    );
    event LeafSchemeSet(TimeLockMerkleDropH14.LeafScheme scheme);

    address internal constant CAROL = address(0xCA7);
    address internal constant DAVE = address(0xD06);
    address internal constant MALLORY = address(0xBAD);

    struct Tree {
        TimeLockMerkleDropH14 drop;
        TimeLockMerkleDropH14.LeafScheme scheme;
        bytes32[4] leaves;
        bytes32 n01;
        bytes32 n23;
        bytes32 root;
    }

    mapping(uint256 scheme => Tree) private trees;

    function setUp() public {
        for (uint256 s = 1; s <= 4; ++s) {
            Tree storage t = trees[s];
            t.scheme = TimeLockMerkleDropH14.LeafScheme(s);
            t.drop = new TimeLockMerkleDropH14();
            for (uint256 i; i < 4; ++i) {
                t.leaves[i] = refLeaf(t.scheme, memberIndex(i), member(i));
            }
            t.n01 = pair(t.leaves[0], t.leaves[1]);
            t.n23 = pair(t.leaves[2], t.leaves[3]);
            t.root = pair(t.n01, t.n23);
            swapRoot(t.drop, t.root);
        }
    }

    // ---------------------------------------------------------------- closed default

    function testFreshDeploymentRejectsThePublicRootAtEveryIndex() public {
        TimeLockMerkleDropH14 fresh = new TimeLockMerkleDropH14();
        assert(fresh.leafScheme() == TimeLockMerkleDropH14.LeafScheme.Unset);
        assert(fresh.verifyLeaf(ROOT, new bytes32[](0)));

        vm.warp(START - 1);
        vm.expectRevert(TimeLockMerkleDropH14.NotYetUnlocked.selector);
        vm.prank(MALLORY);
        fresh.claim(0, ROOT, new bytes32[](0));

        uint64[2] memory times = [START, END - 1];
        for (uint256 k; k < 2; ++k) {
            vm.warp(times[k]);
            for (uint256 index; index < 24; ++index) {
                vm.expectRevert(TimeLockMerkleDropH14.LeafSchemeNotSet.selector);
                vm.prank(MALLORY);
                fresh.claim(index, ROOT, new bytes32[](0));
                assert(!fresh.isClaimed(index));
            }
            vm.expectRevert(TimeLockMerkleDropH14.LeafSchemeNotSet.selector);
            vm.prank(OWNER);
            fresh.claim(type(uint256).max, ROOT, new bytes32[](0));
        }

        vm.warp(END);
        vm.expectRevert(TimeLockMerkleDropH14.DropExpired.selector);
        vm.prank(MALLORY);
        fresh.claim(0, ROOT, new bytes32[](0));
        (address claimant, bytes32 leaf, uint64 claimedAt) = fresh.claimRecord(0);
        assert(claimant == address(0) && leaf == bytes32(0) && claimedAt == 0);
    }

    function testFuzz_UnsetSchemeAcceptsNoClaim(uint256 index, bytes32 leaf, address caller, uint32 offset) public {
        // The real-root instance and an instance whose tree is known are both closed.
        TimeLockMerkleDropH14 fresh = new TimeLockMerkleDropH14();
        Tree storage t = trees[1];
        vm.warp(START + offset % 1 days);
        vm.expectRevert(TimeLockMerkleDropH14.LeafSchemeNotSet.selector);
        vm.prank(caller);
        fresh.claim(index, leaf, new bytes32[](0));
        vm.expectRevert(TimeLockMerkleDropH14.LeafSchemeNotSet.selector);
        vm.prank(member(0));
        t.drop.claim(memberIndex(0), t.leaves[0], proofOf(t, 0));
    }

    // ---------------------------------------------------------------- the setting

    function testFuzz_OnlyOwnerSetsScheme(address caller, uint8 seed) public {
        if (caller == OWNER) return;
        Tree storage t = pick(seed);
        bytes32[] memory proof = proofOf(t, 0);
        vm.expectRevert(TimeLockMerkleDropH14.NotOwner.selector);
        vm.prank(caller);
        t.drop.setLeafScheme(t.scheme, memberIndex(0), member(0), proof);
        vm.expectRevert(TimeLockMerkleDropH14.NotOwner.selector);
        vm.prank(caller);
        t.drop.setLeafScheme(TimeLockMerkleDropH14.LeafScheme.OpenRecords, 0, address(0), new bytes32[](0));
        assert(t.drop.leafScheme() == TimeLockMerkleDropH14.LeafScheme.Unset);
    }

    function testSchemeNeedsAMatchingWitnessAndIsWrittenOnce() public {
        for (uint256 s = 1; s <= 4; ++s) {
            Tree storage t = trees[s];
            bytes32[] memory proof = proofOf(t, 2);

            vm.expectRevert(TimeLockMerkleDropH14.InvalidLeafScheme.selector);
            vm.prank(OWNER);
            t.drop.setLeafScheme(TimeLockMerkleDropH14.LeafScheme.Unset, memberIndex(2), member(2), proof);

            // Every other bound scheme derives a leaf this tree does not contain.
            for (uint256 other = 1; other <= 4; ++other) {
                if (other == s) continue;
                vm.expectRevert(TimeLockMerkleDropH14.InvalidProof.selector);
                vm.prank(OWNER);
                t.drop.setLeafScheme(TimeLockMerkleDropH14.LeafScheme(other), memberIndex(2), member(2), proof);
            }
            // The right scheme with an entry that is not in the tree, or with another entry's proof.
            vm.expectRevert(TimeLockMerkleDropH14.InvalidProof.selector);
            vm.prank(OWNER);
            t.drop.setLeafScheme(t.scheme, memberIndex(2), MALLORY, proof);
            vm.expectRevert(TimeLockMerkleDropH14.InvalidProof.selector);
            vm.prank(OWNER);
            t.drop.setLeafScheme(t.scheme, memberIndex(2), member(2), proofOf(t, 1));
            vm.expectRevert(TimeLockMerkleDropH14.InvalidProof.selector);
            vm.prank(OWNER);
            t.drop.setLeafScheme(t.scheme, memberIndex(2), member(2), new bytes32[](0));
            assert(t.drop.leafScheme() == TimeLockMerkleDropH14.LeafScheme.Unset);

            vm.expectEmit(true, true, true, true, address(t.drop));
            emit LeafSchemeSet(t.scheme);
            vm.prank(OWNER);
            t.drop.setLeafScheme(t.scheme, memberIndex(2), member(2), proof);
            assert(t.drop.leafScheme() == t.scheme);

            for (uint256 again = 1; again <= 5; ++again) {
                vm.expectRevert(TimeLockMerkleDropH14.LeafSchemeAlreadySet.selector);
                vm.prank(OWNER);
                t.drop.setLeafScheme(TimeLockMerkleDropH14.LeafScheme(again), memberIndex(2), member(2), proof);
            }
            assert(t.drop.leafScheme() == t.scheme);
        }
    }

    function testRealRootAcceptsNoGuessedBoundSchemeAndRejectsUnknownValues() public {
        TimeLockMerkleDropH14 fresh = new TimeLockMerkleDropH14();
        for (uint256 s = 1; s <= 4; ++s) {
            vm.expectRevert(TimeLockMerkleDropH14.InvalidProof.selector);
            vm.prank(OWNER);
            fresh.setLeafScheme(TimeLockMerkleDropH14.LeafScheme(s), 0, ALICE, new bytes32[](0));
        }
        // 6 is outside the enum: the ABI decoder refuses it.
        vm.prank(OWNER);
        (bool ok,) = address(fresh)
            .call(
                abi.encodeWithSelector(fresh.setLeafScheme.selector, uint8(6), uint256(0), address(0), new bytes32[](0))
            );
        assert(!ok && fresh.leafScheme() == TimeLockMerkleDropH14.LeafScheme.Unset);
    }

    function testFuzz_SchemeCanBeSetAtAnyTimeWithoutMovingTheWindow(uint64 when, uint8 seed) public {
        Tree storage t = pick(seed);
        vm.warp(when);
        configure(t);
        assert(t.drop.isWindowOpen() == (when >= START && when < END));
        assert(t.drop.UNLOCK_AT() == START && t.drop.EXPIRES_AT() == END);
        bytes32[] memory proof = proofOf(t, 0);
        if (when < START) vm.expectRevert(TimeLockMerkleDropH14.NotYetUnlocked.selector);
        else if (when >= END) vm.expectRevert(TimeLockMerkleDropH14.DropExpired.selector);
        vm.prank(member(0));
        t.drop.claim(memberIndex(0), t.leaves[0], proof);
        assert(t.drop.isClaimed(memberIndex(0)) == (when >= START && when < END));
    }

    function testOpenRecordsIsAnExplicitOwnerStatement() public {
        TimeLockMerkleDropH14 fresh = new TimeLockMerkleDropH14();
        vm.warp(START);
        vm.expectRevert(TimeLockMerkleDropH14.LeafSchemeNotSet.selector);
        vm.prank(MALLORY);
        fresh.claim(0, ROOT, new bytes32[](0));

        vm.expectEmit(true, true, true, true, address(fresh));
        emit LeafSchemeSet(TimeLockMerkleDropH14.LeafScheme.OpenRecords);
        vm.prank(OWNER);
        fresh.setLeafScheme(TimeLockMerkleDropH14.LeafScheme.OpenRecords, 7, MALLORY, new bytes32[](3));

        // Still a Merkle check, but any node passes for any caller: this mode is not an allowlist.
        vm.expectRevert(TimeLockMerkleDropH14.InvalidProof.selector);
        vm.prank(MALLORY);
        fresh.claim(0, keccak256("not a node"), new bytes32[](0));
        vm.prank(MALLORY);
        fresh.claim(0, ROOT, new bytes32[](0));
        assert(fresh.isClaimed(0));
    }

    // ---------------------------------------------------------------- bound claims

    function testFuzz_BoundClaimsAtBothEndsOfTheWindow(uint8 seed) public {
        Tree storage t = pick(seed);
        configure(t);

        vm.warp(START - 1);
        vm.expectRevert(TimeLockMerkleDropH14.NotYetUnlocked.selector);
        vm.prank(member(0));
        t.drop.claim(memberIndex(0), t.leaves[0], proofOf(t, 0));
        assert(!t.drop.isClaimed(memberIndex(0)));

        claimAs(t, 0, START);
        claimAs(t, 1, START);

        vm.warp(START + 1);
        vm.expectRevert(TimeLockMerkleDropH14.AlreadyClaimed.selector);
        vm.prank(member(0));
        t.drop.claim(memberIndex(0), t.leaves[0], proofOf(t, 0));

        claimAs(t, 2, END - 1);
        checkRecord(t, 0, START);
        checkRecord(t, 1, START);

        vm.warp(END);
        vm.expectRevert(TimeLockMerkleDropH14.DropExpired.selector);
        vm.prank(member(3));
        t.drop.claim(memberIndex(3), t.leaves[3], proofOf(t, 3));
        assert(!t.drop.isClaimed(memberIndex(3)));
        checkRecord(t, 2, END - 1);
    }

    /// The reviewers' sequence: a copied pending claim, then the same pair at other indices.
    function testFuzz_CopiedProofCannotBeFrontRunOrReplayed(uint8 seed, address thief, uint256 elsewhere) public {
        Tree storage t = pick(seed);
        configure(t);
        vm.warp(START);
        bytes32[] memory proof = proofOf(t, 0);

        if (thief != member(0)) {
            vm.expectRevert(TimeLockMerkleDropH14.InvalidProof.selector);
            vm.prank(thief);
            t.drop.claim(memberIndex(0), t.leaves[0], proof);
        }
        if (elsewhere != memberIndex(0)) {
            vm.expectRevert(TimeLockMerkleDropH14.InvalidProof.selector);
            vm.prank(thief);
            t.drop.claim(elsewhere, t.leaves[0], proof);
            // The entitled account cannot multiply its own leaf either.
            vm.expectRevert(TimeLockMerkleDropH14.InvalidProof.selector);
            vm.prank(member(0));
            t.drop.claim(elsewhere, t.leaves[0], proof);
            assert(!t.drop.isClaimed(elsewhere));
        }

        // Nothing was consumed: every member still records at the index issued to it.
        for (uint256 i; i < 4; ++i) {
            claimAs(t, i, START);
        }
    }

    function testFuzz_RootInteriorNodesAndSiblingsAreNotLeaves(uint8 seed, uint256 index, address caller) public {
        Tree storage t = pick(seed);
        configure(t);
        vm.warp(START);

        bytes32[] memory none = new bytes32[](0);
        bytes32[] memory upper = new bytes32[](1);
        upper[0] = t.n23;
        // Each of these is a node of the tree, so the plain Merkle check passes.
        assert(t.drop.verifyLeaf(t.root, none) && t.drop.verifyLeaf(t.n01, upper));

        vm.expectRevert(TimeLockMerkleDropH14.InvalidProof.selector);
        vm.prank(caller);
        t.drop.claim(index, t.root, none);

        vm.expectRevert(TimeLockMerkleDropH14.InvalidProof.selector);
        vm.prank(caller);
        t.drop.claim(index, t.n01, upper);

        upper[0] = t.n01;
        vm.expectRevert(TimeLockMerkleDropH14.InvalidProof.selector);
        vm.prank(caller);
        t.drop.claim(index, t.n23, upper);

        // Bob's leaf is the sibling published in Alice's proof.
        if (caller != member(1) || index != memberIndex(1)) {
            vm.expectRevert(TimeLockMerkleDropH14.InvalidProof.selector);
            vm.prank(caller);
            t.drop.claim(index, t.leaves[1], proofOf(t, 1));
        }
        assert(!t.drop.isClaimed(index));
    }

    function testFuzz_OnlyTheEntitledPairIsRecorded(uint8 seed, uint256 index, address caller, uint8 which) public {
        Tree storage t = pick(seed);
        configure(t);
        vm.warp(START);
        uint256 i = which % 4;
        // Bias half of the runs onto real entries so both outcomes are exercised.
        if (which >= 128) (index, caller) = (memberIndex(i), member(i));
        else if (which >= 96) index = memberIndex(i);
        else if (which >= 64) caller = member(i);

        bool entitled;
        for (uint256 m; m < 4; ++m) {
            if (index == memberIndex(m) && caller == member(m)) entitled = true;
        }
        // The caller presents its own derived leaf with every proof of the tree.
        bytes32 own = t.drop.leafFor(t.scheme, index, caller);
        uint256 recorded;
        for (uint256 p; p < 4; ++p) {
            vm.prank(caller);
            (bool ok,) = address(t.drop).call(abi.encodeCall(t.drop.claim, (index, own, proofOf(t, p))));
            if (ok) ++recorded;
        }
        assert(recorded == (entitled ? 1 : 0));
        assert(t.drop.isClaimed(index) == entitled);
        (address claimant,,) = t.drop.claimRecord(index);
        assert(claimant == (entitled ? caller : address(0)));
    }

    // ---------------------------------------------------------------- encodings

    function testFuzz_LeafForMatchesTheDocumentedEncodings(uint256 index, address account) public view {
        TimeLockMerkleDropH14 d = trees[1].drop;
        bytes32[4] memory leaves;
        for (uint256 s = 1; s <= 4; ++s) {
            leaves[s - 1] = d.leafFor(TimeLockMerkleDropH14.LeafScheme(s), index, account);
            assert(leaves[s - 1] == refLeaf(TimeLockMerkleDropH14.LeafScheme(s), index, account));
        }
        // A 32-byte and a 52-byte preimage never give the same leaf. The two word orders give
        // the same preimage only when the index is numerically the account.
        assert(leaves[0] != leaves[2] && leaves[0] != leaves[3]);
        assert(leaves[1] != leaves[2] && leaves[1] != leaves[3]);
        assert((leaves[0] == leaves[1]) == (index == uint160(account)));
    }

    function testLeafForKnownVectorsAndUnboundSchemes() public {
        TimeLockMerkleDropH14 d = trees[1].drop;
        // Preimages written out byte by byte for (index 1, account 0x...0B0B).
        bytes memory word =
            hex"00000000000000000000000000000000000000000000000000000000000000010000000000000000000000000000000000000000000000000000000000000b0b";
        bytes memory packed =
            hex"00000000000000000000000000000000000000000000000000000000000000010000000000000000000000000000000000000b0b";
        assert(word.length == 64 && packed.length == 52);
        assert(
            d.leafFor(TimeLockMerkleDropH14.LeafScheme.StandardIndexAccount, 1, BOB)
                == keccak256(abi.encodePacked(keccak256(word)))
        );
        assert(d.leafFor(TimeLockMerkleDropH14.LeafScheme.PackedIndexAccount, 1, BOB) == keccak256(packed));

        vm.expectRevert(TimeLockMerkleDropH14.InvalidLeafScheme.selector);
        d.leafFor(TimeLockMerkleDropH14.LeafScheme.Unset, 1, BOB);
        vm.expectRevert(TimeLockMerkleDropH14.InvalidLeafScheme.selector);
        d.leafFor(TimeLockMerkleDropH14.LeafScheme.OpenRecords, 1, BOB);
    }

    // ---------------------------------------------------------------- helpers

    function pick(uint8 seed) private view returns (Tree storage) {
        return trees[1 + seed % 4];
    }

    /// @dev Indices on both sides of a bitmap word boundary and at the top of the range.
    function memberIndex(uint256 i) private pure returns (uint256) {
        return [uint256(14), 255, 256, type(uint256).max][i];
    }

    function member(uint256 i) private pure returns (address) {
        return [ALICE, BOB, CAROL, DAVE][i];
    }

    function proofOf(Tree storage t, uint256 i) private view returns (bytes32[] memory proof) {
        proof = new bytes32[](2);
        proof[0] = t.leaves[i ^ 1];
        proof[1] = i < 2 ? t.n23 : t.n01;
    }

    function configure(Tree storage t) private {
        vm.prank(OWNER);
        t.drop.setLeafScheme(t.scheme, memberIndex(3), member(3), proofOf(t, 3));
    }

    function claimAs(Tree storage t, uint256 i, uint64 when) private {
        vm.warp(when);
        vm.expectEmit(true, true, true, true, address(t.drop));
        emit DropClaimed(14, memberIndex(i), member(i), t.leaves[i], when);
        vm.prank(member(i));
        t.drop.claim(memberIndex(i), t.leaves[i], proofOf(t, i));
        checkRecord(t, i, when);
    }

    function checkRecord(Tree storage t, uint256 i, uint64 when) private view {
        (address claimant, bytes32 leaf, uint64 claimedAt) = t.drop.claimRecord(memberIndex(i));
        assert(claimant == member(i) && leaf == t.leaves[i] && claimedAt == when);
        assert(t.drop.isClaimed(memberIndex(i)));
    }

    /// @dev Written independently of the contract: explicit 32-byte words and 20-byte addresses.
    function refLeaf(TimeLockMerkleDropH14.LeafScheme scheme, uint256 index, address account)
        private
        pure
        returns (bytes32)
    {
        bytes32 word = bytes32(uint256(uint160(account)));
        if (scheme == TimeLockMerkleDropH14.LeafScheme.StandardIndexAccount) {
            return keccak256(abi.encodePacked(keccak256(bytes.concat(bytes32(index), word))));
        }
        if (scheme == TimeLockMerkleDropH14.LeafScheme.StandardAccountIndex) {
            return keccak256(abi.encodePacked(keccak256(bytes.concat(word, bytes32(index)))));
        }
        if (scheme == TimeLockMerkleDropH14.LeafScheme.PackedIndexAccount) {
            return keccak256(bytes.concat(bytes32(index), bytes20(account)));
        }
        return keccak256(bytes.concat(bytes20(account), bytes32(index)));
    }

    function pair(bytes32 a, bytes32 b) private pure returns (bytes32) {
        return a < b ? keccak256(abi.encode(a, b)) : keccak256(abi.encode(b, a));
    }

    /// @dev Replace every occurrence of the fixed root in the deployed runtime; storage is kept.
    function swapRoot(TimeLockMerkleDropH14 target, bytes32 newRoot) private {
        bytes memory code = address(target).code;
        uint256 hits;
        for (uint256 i; i + 32 <= code.length; ++i) {
            bytes32 word;
            assembly ("memory-safe") {
                word := mload(add(add(code, 32), i))
            }
            if (word == ROOT) {
                assembly ("memory-safe") {
                    mstore(add(add(code, 32), i), newRoot)
                }
                ++hits;
                i += 31;
            }
        }
        assert(hits != 0);
        vm.etch(address(target), code);
        assert(target.MERKLE_ROOT() == newRoot && target.owner() == OWNER);
    }
}
