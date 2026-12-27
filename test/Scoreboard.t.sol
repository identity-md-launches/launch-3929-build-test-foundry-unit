// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC721Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {MasterScoreboardHook, ScoreboardHook} from "../src/MasterScoreboardHook.sol";
import {RehearsalHook, RehearsalKey} from "../script/DeploySepolia.s.sol";
import {IMasterCounter, MasterCountNFT} from "../src/MasterCountNFT.sol";
import {HouseCollections} from "../src/HouseCollections.sol";
import {MockArtRung, MockSoundRung, MockRung} from "../src/mocks/MockRungs.sol";

/// @dev The hook under test runs the launched code with a key this VM can sign verified runs with.
contract ScoreboardTest is Test, RehearsalKey {
    ScoreboardHook internal hook;
    IMasterCounter internal counter;
    MockArtRung internal art;
    MockSoundRung internal sound;
    address internal alice;
    address internal bob;
    bytes32 internal constant REPLAY = keccak256("replay one");
    bytes32 internal constant OTHER = keccak256("replay two");

    function setUp() public {
        alice = makeAddr("Alice");
        bob = makeAddr("Bob");
        art = new MockArtRung();
        sound = new MockSoundRung();
        hook = new RehearsalHook(vm.addr(REHEARSAL_KEY), address(art), address(sound));
        counter = hook.masterNFT();
    }

    function _source(MockRung rung, address player) internal returns (uint256) {
        vm.prank(player);
        return rung.mint();
    }

    function test_launchIdentityAndEmptyState() public {
        hook = new MasterScoreboardHook(address(art), address(sound));
        counter = hook.masterNFT();
        assertEq(hook.name(), "Master Scoreboard Counter");
        assertEq(hook.symbol(), "MCOUNT");
        assertEq(hook.MAX_SUPPLY(), 100_000);
        assertEq(hook.TOP_SCORER_CAP(), 3000);
        assertEq(hook.MAX_LEVEL(), 6);
        assertEq(hook.MAX_POINTER_BYTES(), 256);
        assertEq(hook.collectionAuthority(), 0x293a101C65A367263141E0F354f1c6fCD190CEf3);
        assertEq(MasterCountNFT(address(counter)).scoreboard(), address(hook));
        assertEq(counter.masterCount(), 0);
        assertEq(hook.totalSupply(), 0);
        assertEq(hook.qualifiedCount(), 0);
        assertEq(hook.liveCutoff(), 0);
        assertFalse(hook.isQualifiedTopScorer(alice));
        assertTrue(hook.registeredCollection(address(art)));
        assertTrue(hook.registeredCollection(address(sound)));
        assertTrue(hook.supportsInterface(0x01ffc9a7));
        assertTrue(hook.supportsInterface(0x80ac58cd));
        assertTrue(hook.supportsInterface(0x5b5e139f));
        assertFalse(hook.supportsInterface(0xffffffff));
    }

    function test_receiptEventAndProvenanceSurviveTransfers() public {
        uint256 id = _source(art, alice);
        _attest(hook, alice, 6, 125, REPLAY);
        vm.expectEmit(true, true, true, true, address(hook));
        emit ScoreboardHook.ScoreboardMinted(1, alice, REPLAY, 6, 125, "ein:run", address(art), id);
        vm.prank(alice);
        assertEq(hook.scoreboardMint(6, 125, REPLAY, "ein:run", address(art), id), 1);
        assertEq(art.ownerOf(id), alice);
        assertEq(hook.ownerOf(1), alice);
        assertEq(hook.balanceOf(alice), 1);
        assertEq(hook.sourceReceipt(address(art), id), 1);
        assertEq(hook.replayReceipt(REPLAY), 1);
        assertEq(counter.masterCount(), 1);

        vm.startPrank(alice);
        hook.safeTransferFrom(alice, bob, 1);
        art.transferFrom(alice, bob, id);
        vm.stopPrank();
        assertEq(hook.ownerOf(1), bob);
        assertEq(hook.balanceOf(alice), 0);
        assertTrue(hook.isQualifiedTopScorer(alice));
        assertFalse(hook.isQualifiedTopScorer(bob));
        assertEq(hook.bestScore(bob), 0);
        assertEq(hook.bestScore(alice), 125);
        assertEq(hook.tokenURI(1), "ein:run");
        ScoreboardHook.Receipt memory receipt = hook.receiptOf(1);
        assertEq(receipt.player, alice);
        assertEq(receipt.level, 6);
        assertEq(receipt.score, 125);
        assertEq(receipt.replayHash, REPLAY);
        assertEq(receipt.pointer, "ein:run");
        assertEq(receipt.sourceCollection, address(art));
        assertEq(receipt.sourceTokenId, id);

        vm.expectRevert(ScoreboardHook.SourceAlreadyRedeemed.selector);
        vm.prank(bob);
        hook.scoreboardMint(1, 200, OTHER, "ein:other", address(art), id);
        assertEq(hook.totalSupply(), 1);
        assertEq(hook.replayReceipt(OTHER), 0);
    }

    function test_crossCollectionIdAllowedButReplayIsGlobal() public {
        uint256 a = _source(art, alice);
        uint256 b = _source(sound, bob);
        assertEq(a, b);
        _attest(hook, alice, 1, 5, REPLAY);
        _attest(hook, bob, 1, 0, OTHER);
        vm.prank(alice);
        hook.scoreboardMint(1, 5, REPLAY, "a", address(art), a);
        vm.startPrank(bob);
        vm.expectRevert(ScoreboardHook.ReplayAlreadyUsed.selector);
        hook.scoreboardMint(6, 99, REPLAY, "b", address(sound), b);
        assertEq(hook.sourceReceipt(address(sound), b), 0);
        assertEq(hook.qualifiedCount(), 1);
        hook.scoreboardMint(1, 0, OTHER, "b", address(sound), b);
        vm.stopPrank();
        assertEq(hook.sourceReceipt(address(art), a), 1);
        assertEq(hook.sourceReceipt(address(sound), b), 2);
        assertEq(counter.masterCount(), 2);
        assertEq(hook.qualifiedCount(), 2);
        assertEq(hook.bestReceiptId(bob), 2);
        assertTrue(hook.isQualifiedTopScorer(bob));
    }

    function test_operatorCannotRedeemButNewOwnerCan() public {
        uint256 id = _source(sound, alice);
        _attest(hook, bob, 3, 10, REPLAY);
        vm.prank(alice);
        sound.approve(bob, id);
        vm.startPrank(bob);
        vm.expectRevert(HouseCollections.NotSourceOwner.selector);
        hook.scoreboardMint(3, 10, REPLAY, "p", address(sound), id);
        assertEq(counter.masterCount(), 0);
        assertEq(hook.replayReceipt(REPLAY), 0);
        sound.transferFrom(alice, bob, id);
        hook.scoreboardMint(3, 10, REPLAY, "p", address(sound), id);
        vm.stopPrank();
        assertEq(hook.ownerOf(1), bob);
    }

    function test_rejectsUnregisteredAndNonexistentTokens() public {
        MockArtRung other = new MockArtRung();
        uint256 id = _source(other, alice);
        _attest(hook, alice, 1, 10, REPLAY);
        vm.startPrank(alice);
        vm.expectRevert(abi.encodeWithSelector(HouseCollections.UnregisteredCollection.selector, address(other)));
        hook.scoreboardMint(1, 10, REPLAY, "p", address(other), id);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, id));
        hook.scoreboardMint(1, 10, REPLAY, "p", address(art), id);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, id));
        hook.receiptOf(id);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, id));
        hook.tokenURI(id);
        vm.stopPrank();
        assertEq(hook.totalSupply(), 0);
        assertEq(hook.replayReceipt(REPLAY), 0);
    }

    function test_rejectsEmptyHashAndInvalidPointerByteLengths() public {
        uint256 id = _source(art, alice);
        _attest(hook, alice, 1, 100, REPLAY);
        vm.startPrank(alice);
        vm.expectRevert(ScoreboardHook.EmptyReplayHash.selector);
        hook.scoreboardMint(1, 100, bytes32(0), "p", address(art), id);
        vm.expectRevert(ScoreboardHook.InvalidPointerLength.selector);
        hook.scoreboardMint(1, 100, REPLAY, "", address(art), id);
        string memory pointer = string.concat(string(new bytes(254)), unicode"ñ");
        vm.expectRevert(ScoreboardHook.InvalidPointerLength.selector);
        hook.scoreboardMint(1, 100, REPLAY, string.concat(pointer, "!"), address(art), id);
        assertEq(hook.totalSupply(), 0);
        hook.scoreboardMint(1, 100, REPLAY, pointer, address(art), id);
        vm.stopPrank();
        assertEq(bytes(hook.tokenURI(1)).length, 256);
    }

    function test_levelOutsideOneThroughSixCannotConsumeSource() public {
        uint256 id = _source(art, alice);
        _attest(hook, alice, 0, 10, REPLAY);
        _attest(hook, alice, 7, 10, REPLAY);
        _attest(hook, alice, 6, 10, REPLAY);
        vm.startPrank(alice);
        vm.expectRevert(ScoreboardHook.InvalidLevel.selector);
        hook.scoreboardMint(0, 10, REPLAY, "p", address(art), id);
        vm.expectRevert(ScoreboardHook.InvalidLevel.selector);
        hook.scoreboardMint(7, 10, REPLAY, "p", address(art), id);
        hook.scoreboardMint(6, 10, REPLAY, "p", address(art), id);
        vm.stopPrank();
        assertEq(hook.sourceReceipt(address(art), id), 1);
        assertEq(hook.replayReceipt(REPLAY), 1);
    }

    function test_noEthAccepted() public {
        uint256 id = _source(art, alice);
        _attest(hook, alice, 1, 1, REPLAY);
        bytes memory data = abi.encodeCall(hook.scoreboardMint, (1, 1, REPLAY, "p", address(art), id));
        vm.deal(alice, 3);
        vm.startPrank(alice);
        (bool minted,) = address(hook).call{value: 1}(data);
        (bool sentToHook,) = address(hook).call{value: 1}("");
        (bool sentToCounter,) = address(counter).call{value: 1}("");
        assertFalse(minted || sentToHook || sentToCounter);
        assertEq(hook.totalSupply(), 0);
        assertEq(alice.balance, 3);
        // The same call without value is accepted, so the value was the only reason.
        (minted,) = address(hook).call(data);
        vm.stopPrank();
        assertTrue(minted);
    }

    function test_counterRejectsDirectCallsIncludingAuthority() public {
        vm.expectRevert(MasterCountNFT.OnlyScoreboard.selector);
        counter.incrementCount();
        vm.prank(hook.collectionAuthority());
        vm.expectRevert(MasterCountNFT.OnlyScoreboard.selector);
        counter.incrementCount();
        assertEq(counter.masterCount(), 0);
        vm.expectRevert(MasterCountNFT.InvalidScoreboard.selector);
        new MasterCountNFT(address(0));
    }

    function test_lastReceiptAndAtomicSupplyExhaustion() public {
        // Advance the actual sequence as its sole caller, without storing 99,999 bulky receipts.
        IMasterCounter sequence = counter;
        vm.startPrank(address(hook));
        for (uint256 i = 1; i < 100_000; ++i) {
            require(sequence.incrementCount() == i, "count skipped");
        }
        vm.stopPrank();
        uint256 a = _source(art, alice);
        uint256 b = _source(art, bob);
        _attest(hook, alice, 1, 1, REPLAY);
        _attest(hook, bob, 6, 2, OTHER);
        vm.prank(alice);
        assertEq(hook.scoreboardMint(1, 1, REPLAY, "p", address(art), a), 100_000);
        assertEq(hook.ownerOf(100_000), alice);
        vm.prank(address(hook));
        vm.expectRevert(MasterCountNFT.SupplyExhausted.selector);
        counter.incrementCount();
        vm.expectRevert(MasterCountNFT.SupplyExhausted.selector);
        vm.prank(bob);
        hook.scoreboardMint(6, 2, OTHER, "q", address(art), b);
        assertEq(hook.totalSupply(), 100_000);
        assertEq(hook.replayReceipt(OTHER), 0);
        assertEq(hook.sourceReceipt(address(art), b), 0);
        assertEq(hook.bestReceiptId(bob), 0);
        assertEq(hook.balanceOf(bob), 0);
        assertFalse(hook.isQualifiedTopScorer(bob));
    }

    function testFuzz_redemptionKeysAreIndependent(bytes32 replay, uint256 score, uint8 rawLevel) public {
        vm.assume(replay != bytes32(0) && replay != OTHER);
        uint8 level = 1 + rawLevel % 6;
        uint256 id = _source(art, alice);
        uint256 second = _source(sound, bob);
        _attest(hook, alice, level, score, replay);
        _attest(hook, bob, 1, 0, OTHER);
        vm.prank(alice);
        hook.scoreboardMint(level, score, replay, "p", address(art), id);
        vm.expectRevert(ScoreboardHook.SourceAlreadyRedeemed.selector);
        vm.prank(alice);
        hook.scoreboardMint(1, 0, OTHER, "different", address(art), id);
        vm.expectRevert(ScoreboardHook.ReplayAlreadyUsed.selector);
        vm.prank(bob);
        hook.scoreboardMint(6, 1, replay, "q", address(sound), second);
        assertEq(hook.totalSupply(), 1);
        assertEq(hook.bestScore(alice), score);
        assertEq(hook.replayReceipt(OTHER), 0);
        assertEq(hook.sourceReceipt(address(sound), second), 0);
        vm.prank(bob);
        assertEq(hook.scoreboardMint(1, 0, OTHER, "q", address(sound), second), 2);
    }

    function testFuzz_levelAndPointerBounds(uint8 level, uint16 size) public {
        size = uint16(bound(size, 0, 512));
        string memory pointer = string(new bytes(size));
        uint256 id = _source(art, alice);
        bool validLevel = level >= 1 && level <= 6;
        bool validPointer = size > 0 && size <= 256;
        _attest(hook, alice, level, 1, REPLAY);
        vm.startPrank(alice);
        if (!validLevel) vm.expectRevert(ScoreboardHook.InvalidLevel.selector);
        else if (!validPointer) vm.expectRevert(ScoreboardHook.InvalidPointerLength.selector);
        hook.scoreboardMint(level, 1, REPLAY, pointer, address(art), id);
        vm.stopPrank();
        assertEq(hook.totalSupply(), validLevel && validPointer ? 1 : 0);
    }

    function testFuzz_sixLevelsUseOneHighestComposite(uint256[6] memory scores) public {
        uint256 highest;
        uint256 firstBest;
        for (uint8 level = 1; level <= 6; ++level) {
            uint256 score = scores[level - 1];
            uint256 id = _source(art, alice);
            _attest(hook, alice, level, score, keccak256(abi.encode(level, score)));
            vm.prank(alice);
            hook.scoreboardMint(level, score, keccak256(abi.encode(level, score)), "run", address(art), id);
            if (level == 1 || score > highest) {
                highest = score;
                firstBest = level;
            }
            assertEq(hook.bestScore(alice), highest);
            assertEq(hook.bestReceiptId(alice), firstBest);
            assertEq(hook.qualifiedCount(), 1);
            assertEq(hook.leaderAt(1), alice);
            assertEq(hook.balanceOf(alice), level);
            assertEq(counter.masterCount(), level);
        }
    }
}
