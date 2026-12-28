// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @dev The cheatcodes WalletGas.sol uses, with forge-std's signatures.
interface GasVm {
    struct Log {
        bytes32[] topics;
        bytes data;
        address emitter;
    }

    function warp(uint256 timestamp) external;
    function deal(address account, uint256 balance) external;
    function prank(address sender) external;
    function etch(address target, bytes calldata code) external;
    function recordLogs() external;
    function getRecordedLogs() external returns (Log[] memory);
    function snapshotState() external returns (uint256);
    function revertToState(uint256 id) external returns (bool);
    function revertToStateAndDelete(uint256 id) external returns (bool);
}

/// @dev This project carries no forge-std and its lib/ and remappings are not the tests' to change.
///      This is the part of forge-std's Test that WalletGas.sol needs.
abstract contract Test {
    GasVm internal constant vm = GasVm(address(uint160(uint256(keccak256("hevm cheat code")))));

    function assertTrue(bool condition, string memory reason) internal pure {
        require(condition, reason);
    }

    function assertEq(bytes memory a, bytes memory b, string memory reason) internal pure {
        require(keccak256(a) == keccak256(b), reason);
    }

    function assertEq(bytes32 a, bytes32 b, string memory reason) internal pure {
        require(a == b, reason);
    }
}
