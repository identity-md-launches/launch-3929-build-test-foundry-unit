// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Vm} from "forge-std/Vm.sol";
import {IERC721Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {MasterCountNFT} from "../src/MasterCountNFT.sol";
import {ScoreboardHook} from "../src/MasterScoreboardHook.sol";
import {RehearsalHook, RehearsalKey} from "../script/DeploySepolia.s.sol";
import {TopScorers} from "../src/TopScorers.sol";
import {MockArtRung, MockSoundRung} from "../src/mocks/MockRungs.sol";
import {WalletGas} from "./WalletGas.sol";

contract QualificationBoundaryTest is WalletGas, RehearsalKey, IERC721Receiver {
    MockArtRung private art;
    MockSoundRung private sound;
    ScoreboardHook private hook;
    address private early;
    address private late;
    bool private refuse;

    function setUp() public {
        vm.chainId(11_155_111);
        art = new MockArtRung();
        sound = new MockSoundRung();
        hook = new RehearsalHook(vm.addr(REHEARSAL_KEY), address(art), address(sound));
        early = makeAddr("early zero");
        late = makeAddr("late zero");
        this.fillBoard();
    }

    /// @dev Batch the fixture in a single call to avoid thousands of top-level transactions.
    function fillBoard() external {
        // A zero cutoff can mean either vacancies or a full board with a zero in last place.
        for (uint256 i; i < 2998; ++i) {
            _play(address(bytes20(keccak256(abi.encode("incumbent", i)))), 10);
        }
        _play(early, 0);
        assertEq(hook.qualifiedCount(), 2999);
        assertEq(hook.liveCutoff(), 0);
        _play(late, 0);
        assertEq(hook.qualifiedCount(), 3000);
        assertEq(hook.liveCutoff(), 0);
        assertEq(hook.leaderAt(1), late);
    }

    function _play(address player, uint256 score) private returns (uint256 receipt) {
        uint256 id = art.totalSupply() + 1;
        bytes32 replay = keccak256(abi.encode(player, id));
        _attest(hook, player, 1, score, replay);
        vm.startPrank(player);
        assertEq(art.mint(), id);
        receipt = hook.scoreboardMint(1, score, replay, "a", address(art), id);
        vm.stopPrank();
    }

    function test_tiesUseFirstReceiptAchievingBestEvenAfterImprovement() public {
        vm.recordLogs();
        assertEq(_play(early, 0), 3001);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter != address(hook)) continue;
            assertNotEq(logs[i].topics[0], TopScorers.PersonalBest.selector);
            assertNotEq(logs[i].topics[0], TopScorers.QualificationChanged.selector);
        }
        assertEq(hook.bestReceiptId(early), 2999);
        assertEq(hook.leaderAt(1), late);

        address challenger = makeAddr("challenger");
        assertEq(_play(challenger, 0), 3002);
        assertEq(hook.bestReceiptId(challenger), 3002);
        assertFalse(hook.isQualifiedTopScorer(challenger));
        assertEq(hook.leaderAt(1), late);

        _play(challenger, 1);
        assertFalse(hook.isQualifiedTopScorer(late));
        assertTrue(hook.isQualifiedTopScorer(challenger));
        assertEq(hook.leaderAt(1), early);
        assertEq(hook.liveCutoff(), 0);

        // Early played first, but challenger reached 1 first. Early now loses the next eviction.
        _play(early, 1);
        assertEq(hook.liveCutoff(), 1);
        assertEq(hook.leaderAt(1), early);
        _play(late, 1);
        assertEq(hook.bestReceiptId(late), 3005);
        assertFalse(hook.isQualifiedTopScorer(late));
        _play(late, 2);
        assertTrue(hook.isQualifiedTopScorer(late));
        assertFalse(hook.isQualifiedTopScorer(early));
        assertEq(hook.leaderAt(1), challenger);
        assertEq(hook.qualifiedCount(), 3000);
        assertEq(hook.masterNFT().masterCount(), 3006);
    }

    function testFuzz_cutoffMatchesSortedPersonalBests(uint256[10] memory scores) public {
        // The last five entries are challengers. Each plays twice, including a second chance
        // after displacement. An unused entry has no effect on a nonnegative cutoff.
        uint256[] memory best = new uint256[](3005);
        for (uint256 i; i < 2998; ++i) {
            best[i] = 10;
        }
        for (uint256 i; i < scores.length; ++i) {
            uint256 index = 3000 + i % 5;
            address player = address(bytes20(keccak256(abi.encode("challenger", index))));
            // Mix full-width scores with frequent ties around the incumbent score of 10.
            uint256 score = i % 4 == 3 ? scores[i] : bound(scores[i], 0, 12);
            _play(player, score);
            if (score > best[index]) best[index] = score;
            uint256[] memory sorted = vm.sort(best);
            // The weakest of 3,000 winners is sixth from the bottom of this list.
            assertEq(hook.liveCutoff(), sorted[5]);
            assertEq(hook.qualifiedCount(), 3000);
            assertEq(hook.bestScore(player), best[index]);
        }
    }

    function onERC721Received(address, address, uint256, bytes calldata) external view returns (bytes4) {
        if (refuse) return bytes4(0);
        return IERC721Receiver.onERC721Received.selector;
    }

    function test_rejectedDeliveryRestoresDisplacedLeaderAndRetryPublishesOneChange() public {
        uint256 original = _play(address(this), 0);
        assertFalse(hook.isQualifiedTopScorer(address(this)));
        uint256 token = sound.mint();
        bytes32 replay = keccak256("new best");
        _attest(hook, address(this), 6, 20, replay);
        refuse = true;
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InvalidReceiver.selector, address(this)));
        hook.scoreboardMint(6, 20, replay, "s", address(sound), token);
        assertEq(hook.masterNFT().masterCount(), original);
        assertEq(hook.balanceOf(address(this)), 1);
        assertEq(hook.replayReceipt(replay), 0);
        assertEq(hook.sourceReceipt(address(sound), token), 0);
        assertEq(hook.bestReceiptId(address(this)), original);
        assertEq(hook.bestScore(address(this)), 0);
        assertFalse(hook.isQualifiedTopScorer(address(this)));
        assertTrue(hook.isQualifiedTopScorer(late));
        assertEq(hook.leaderAt(1), late);
        assertEq(hook.qualifiedCount(), 3000);

        refuse = false;
        assertSameAtWalletGas(
            address(this),
            address(hook),
            abi.encodeCall(hook.scoreboardMint, (6, 20, replay, "s", address(sound), token))
        );
        uint256 next = original + 1;
        address counter = address(hook.masterNFT());
        vm.expectEmit(address(hook));
        emit TopScorers.PersonalBest(address(this), next, 20);
        vm.expectEmit(address(hook));
        emit TopScorers.QualificationChanged(late, false);
        vm.expectEmit(address(hook));
        emit TopScorers.QualificationChanged(address(this), true);
        vm.expectEmit(address(hook));
        emit ScoreboardHook.ScoreboardMinted(next, address(this), replay, 6, 20, "s", address(sound), token);
        vm.expectEmit(counter);
        emit MasterCountNFT.CountIncremented(next);
        vm.expectEmit(address(hook));
        emit IERC721.Transfer(address(0), address(this), next);
        assertEq(hook.scoreboardMint(6, 20, replay, "s", address(sound), token), next);
        assertEq(hook.masterNFT().masterCount(), next);
        assertEq(hook.bestReceiptId(address(this)), next);
        assertTrue(hook.isQualifiedTopScorer(address(this)));
        assertFalse(hook.isQualifiedTopScorer(late));
        assertEq(hook.leaderAt(1), early);
        assertEq(hook.qualifiedCount(), 3000);
    }
}
