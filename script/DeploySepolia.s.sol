// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {CommonBase} from "forge-std/Base.sol";
import {Script} from "forge-std/Script.sol";
import {HouseCollections} from "../src/HouseCollections.sol";
import {MasterScoreboardHook, ScoreboardHook} from "../src/MasterScoreboardHook.sol";
import {MockArtRung, MockSoundRung, MockRung} from "../src/mocks/MockRungs.sol";

/// @notice The launched hook's code under a key the local VM can sign with. Never part of a launch.
contract RehearsalHook is ScoreboardHook {
    constructor(address key, address first, address second) ScoreboardHook(key, first, second) {}
}

/// @dev Plays the direct key's part in local runs. The key exists only in the Foundry VM.
abstract contract RehearsalKey is CommonBase {
    uint256 internal constant REHEARSAL_KEY = uint256(keccak256("local rehearsal direct key"));

    function _sign(bytes32 digest) internal pure returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(REHEARSAL_KEY, digest);
        return abi.encodePacked(r, s, v);
    }

    function _attest(ScoreboardHook hook, address player, uint8 level, uint256 score, bytes32 replayHash) internal {
        hook.attestScore(player, level, score, replayHash, _sign(hook.scoreDigest(player, level, score, replayHash)));
    }
}

/// @notice Rehearses the launch service's deployment order without keys or broadcasting.
contract DeploySepolia is Script, RehearsalKey {
    error WrongChain();

    uint256 public constant SEPOLIA = 11_155_111;

    function run() public returns (MockArtRung art, MockSoundRung sound, MasterScoreboardHook hook) {
        if (block.chainid != SEPOLIA) revert WrongChain();
        art = new MockArtRung();
        sound = new MockSoundRung();
        hook = new MasterScoreboardHook(address(art), address(sound));
    }

    /// @dev Simulation only. The players and the signing key below exist solely in the local
    ///      Foundry VM. The launched hook accepts runs signed by the direct key alone, so the
    ///      exercise runs the same code in a RehearsalHook that names the local key instead.
    function rehearse() external returns (uint256 mints, uint256 leaders, uint256 cutoff) {
        if (block.chainid != SEPOLIA) revert WrongChain();
        MockArtRung art = new MockArtRung();
        MockSoundRung sound = new MockSoundRung();
        ScoreboardHook hook = new RehearsalHook(vm.addr(REHEARSAL_KEY), address(art), address(sound));
        uint256 cap = hook.TOP_SCORER_CAP();
        // Spam with self-chosen scores is refused before it can take a seat or a receipt.
        for (uint256 i = 1; i <= 8; ++i) {
            bytes32 unverified = keccak256(abi.encode("unverified", i));
            require(_refused(hook, art, _player(cap + 10 + i), type(uint256).max, unverified), "unverified run");
        }
        require(hook.totalSupply() == 0 && hook.qualifiedCount() == 0, "spam recorded");
        for (uint256 i = 1; i <= cap + 1; ++i) {
            MockRung rung = i % 2 == 0 ? MockRung(art) : MockRung(sound);
            _play(hook, rung, _player(i), i, i);
        }

        require(!hook.isQualifiedTopScorer(_player(1)), "weakest not displaced");
        require(hook.isQualifiedTopScorer(_player(cap + 1)), "entrant missing");
        require(hook.liveCutoff() == 2, "wrong initial cutoff");
        _play(hook, art, _player(cap + 2), 2, cap + 2);
        require(!hook.isQualifiedTopScorer(_player(cap + 2)), "late tie qualified");
        _play(hook, sound, _player(2), cap + 2, cap + 3);
        require(hook.liveCutoff() == 3, "personal best took a second slot");
        _play(hook, art, _player(1), cap + 3, cap + 4);
        require(hook.isQualifiedTopScorer(_player(1)) && !hook.isQualifiedTopScorer(_player(3)), "re-entry");
        // A verified run belongs to the wallet it names. Another wallet cannot mint it first.
        bytes32 pending = keccak256(abi.encode(_player(4), cap + 5));
        _attest(hook, _player(4), 6, cap + 9, pending);
        require(_refused(hook, sound, _player(cap + 3), cap + 9, pending), "copied run");
        require(hook.replayReceipt(pending) == 0 && !hook.isQualifiedTopScorer(_player(cap + 3)), "copy recorded");

        mints = hook.masterNFT().masterCount();
        leaders = hook.qualifiedCount();
        cutoff = hook.liveCutoff();
        require(mints == cap + 4 && leaders == cap && cutoff == 4, "inconsistent board");
        require(hook.balanceOf(_player(2)) == 2, "missing receipt");
    }

    function _player(uint256 index) private pure returns (address) {
        return address(bytes20(keccak256(abi.encode("simulated player", index))));
    }

    function _play(ScoreboardHook hook, MockRung rung, address player, uint256 score, uint256 serial) private {
        uint8 level = uint8(1 + serial % 6);
        bytes32 replayHash = keccak256(abi.encode(player, serial));
        _attest(hook, player, level, score, replayHash);
        vm.startPrank(player);
        uint256 tokenId = rung.mint();
        uint256 receipt = hook.scoreboardMint(level, score, replayHash, "ein:simulation", address(rung), tokenId);
        vm.stopPrank();
        require(receipt == serial && hook.ownerOf(receipt) == player, "bad receipt or count");
    }

    function _refused(ScoreboardHook hook, MockRung rung, address player, uint256 score, bytes32 replayHash)
        private
        returns (bool refused)
    {
        vm.startPrank(player);
        uint256 tokenId = rung.mint();
        try hook.scoreboardMint(6, score, replayHash, "ein:simulation", address(rung), tokenId) {}
        catch (bytes memory reason) {
            refused = bytes4(reason) == HouseCollections.ScoreNotAttested.selector;
        }
        vm.stopPrank();
    }
}
