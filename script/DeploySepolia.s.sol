// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Script} from "forge-std/Script.sol";
import {MasterScoreboardHook} from "../src/MasterScoreboardHook.sol";
import {MockArtRung, MockSoundRung, MockRung} from "../src/mocks/MockRungs.sol";

/// @notice Rehearses the launch service's deployment order without keys or broadcasting.
contract DeploySepolia is Script {
    error WrongChain();

    uint256 public constant SEPOLIA = 11_155_111;

    function run() public returns (MockArtRung art, MockSoundRung sound, MasterScoreboardHook hook) {
        if (block.chainid != SEPOLIA) revert WrongChain();
        art = new MockArtRung();
        sound = new MockSoundRung();
        hook = new MasterScoreboardHook(address(art), address(sound));
    }

    /// @dev Simulation only. The players below exist solely in the local Foundry VM.
    function rehearse() external returns (uint256 mints, uint256 leaders, uint256 cutoff) {
        (MockArtRung art, MockSoundRung sound, MasterScoreboardHook hook) = run();
        uint256 cap = hook.TOP_SCORER_CAP();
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

        mints = hook.masterNFT().masterCount();
        leaders = hook.qualifiedCount();
        cutoff = hook.liveCutoff();
        require(mints == cap + 4 && leaders == cap && cutoff == 4, "inconsistent board");
        require(hook.balanceOf(_player(2)) == 2, "missing receipt");
    }

    function _player(uint256 index) private pure returns (address) {
        return address(bytes20(keccak256(abi.encode("simulated player", index))));
    }

    function _play(MasterScoreboardHook hook, MockRung rung, address player, uint256 score, uint256 serial) private {
        vm.startPrank(player);
        uint256 tokenId = rung.mint();
        uint256 receipt = hook.scoreboardMint(
            uint8(1 + serial % 6),
            score,
            keccak256(abi.encode(player, serial)),
            "ein:simulation",
            address(rung),
            tokenId
        );
        vm.stopPrank();
        require(receipt == serial && hook.ownerOf(receipt) == player, "bad receipt or count");
    }
}
