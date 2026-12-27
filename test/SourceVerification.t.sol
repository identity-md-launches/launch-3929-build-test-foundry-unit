// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC721Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {HouseCollections} from "../src/HouseCollections.sol";
import {MasterScoreboardHook} from "../src/MasterScoreboardHook.sol";
import {MockArtRung} from "../src/mocks/MockRungs.sol";

/// @dev Simulate a registered collection changing its interface or going offline after first use.
contract ChangingRung is ERC721 {
    enum Mode {
        Normal,
        AllInterfaces,
        MissingERC721,
        InterfaceOffline,
        OwnerOffline
    }

    error Offline();

    Mode private mode;

    constructor() ERC721("Changing Rung", "RUNG") {}

    function issue(address player, uint256 id) external {
        _mint(player, id);
    }

    function setMode(Mode next) external {
        mode = next;
    }

    function supportsInterface(bytes4 id) public view override returns (bool) {
        if (mode == Mode.AllInterfaces) return true;
        if (mode == Mode.MissingERC721 && id == type(IERC721).interfaceId) return false;
        if (mode == Mode.InterfaceOffline) revert Offline();
        return super.supportsInterface(id);
    }

    function ownerOf(uint256 id) public view override returns (address) {
        if (mode == Mode.OwnerOffline) revert Offline();
        return super.ownerOf(id);
    }
}

contract SourceVerificationTest is Test {
    MasterScoreboardHook private hook;
    ChangingRung private rung;
    address private player;

    function setUp() public {
        vm.chainId(11_155_111);
        player = makeAddr("player");
        rung = new ChangingRung();
        hook = new MasterScoreboardHook(address(rung), address(new MockArtRung()));
    }

    function test_predictedHookCannotBeItsOwnSource() public {
        address predicted = vm.computeCreateAddress(address(this), vm.getNonce(address(this)));
        vm.expectRevert(abi.encodeWithSelector(HouseCollections.InvalidCollection.selector, predicted));
        new MasterScoreboardHook(predicted, address(rung));
    }

    function test_rechecksInterfaceAndOwnershipWithoutConsumingKeysOnOutage() public {
        rung.issue(player, 0);
        rung.issue(player, type(uint256).max);
        vm.prank(player);
        hook.scoreboardMint(1, 5, keccak256("before"), "a", address(rung), 0);

        bytes32 replay = keccak256("after");
        bytes memory invalid = abi.encodeWithSelector(HouseCollections.InvalidCollection.selector, address(rung));
        _expectUnavailable(ChangingRung.Mode.AllInterfaces, invalid, replay);
        _expectUnavailable(ChangingRung.Mode.MissingERC721, invalid, replay);
        _expectUnavailable(ChangingRung.Mode.InterfaceOffline, invalid, replay);
        _expectUnavailable(
            ChangingRung.Mode.OwnerOffline, abi.encodeWithSelector(ChangingRung.Offline.selector), replay
        );

        rung.setMode(ChangingRung.Mode.Normal);
        vm.prank(player);
        uint256 receipt = hook.scoreboardMint(6, 9, replay, "b", address(rung), type(uint256).max);
        assertEq(receipt, 2);
        assertEq(hook.receiptOf(receipt).sourceTokenId, type(uint256).max);
        assertEq(hook.sourceReceipt(address(rung), type(uint256).max), receipt);
        assertEq(hook.sourceReceipt(address(rung), 0), 1);
        assertEq(hook.bestReceiptId(player), receipt);
        assertEq(hook.qualifiedCount(), 1);
    }

    function _expectUnavailable(ChangingRung.Mode mode, bytes memory reason, bytes32 replay) private {
        rung.setMode(mode);
        vm.prank(player);
        vm.expectRevert(reason);
        hook.scoreboardMint(6, 9, replay, "b", address(rung), type(uint256).max);
        assertEq(hook.masterNFT().masterCount(), 1);
        assertEq(hook.bestScore(player), 5);
        assertEq(hook.replayReceipt(replay), 0);
        assertEq(hook.sourceReceipt(address(rung), type(uint256).max), 0);
        assertTrue(hook.registeredCollection(address(rung)));
    }

    function test_collectionAuthorityHasNoRedemptionOrTransferPrivilege() public {
        address authority = hook.collectionAuthority();
        bytes32 replay = keccak256("owned by player");
        rung.issue(player, 1);
        vm.prank(authority);
        vm.expectRevert(HouseCollections.NotSourceOwner.selector);
        hook.scoreboardMint(1, 8, replay, "a", address(rung), 1);
        vm.prank(player);
        uint256 id = hook.scoreboardMint(1, 8, replay, "a", address(rung), 1);
        vm.prank(authority);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InsufficientApproval.selector, authority, id));
        hook.transferFrom(player, authority, id);
        assertEq(hook.ownerOf(id), player);
        assertFalse(hook.isQualifiedTopScorer(authority));
    }

    /// forge-config: default.fuzz.runs = 512
    function testFuzz_fullWidthSourceAndPointerRoundTrip(
        uint256 tokenId,
        uint256 score,
        uint8 rawLevel,
        uint16 length,
        bytes32 chunk
    ) public {
        uint8 level = uint8(bound(rawLevel, 1, 6));
        bytes memory pointer = new bytes(bound(length, 1, 256));
        for (uint256 i; i < pointer.length; ++i) {
            pointer[i] = chunk[i % 32];
        }
        bytes32 replay = keccak256(abi.encode(tokenId, level, score, pointer));
        rung.issue(player, tokenId);
        vm.prank(player);
        uint256 id = hook.scoreboardMint(level, score, replay, string(pointer), address(rung), tokenId);
        MasterScoreboardHook.Receipt memory record = hook.receiptOf(id);
        assertEq(record.player, player);
        assertEq(record.level, level);
        assertEq(record.score, score);
        assertEq(record.replayHash, replay);
        assertEq(bytes(record.pointer), pointer);
        assertEq(bytes(hook.tokenURI(id)), pointer);
        assertEq(record.sourceCollection, address(rung));
        assertEq(record.sourceTokenId, tokenId);
        assertEq(hook.sourceReceipt(address(rung), tokenId), id);
        assertEq(hook.replayReceipt(replay), id);
        assertEq(rung.ownerOf(tokenId), player);
        assertEq(hook.ownerOf(id), player);
    }
}
