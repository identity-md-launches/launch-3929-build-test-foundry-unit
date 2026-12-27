// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {ScoreboardHook} from "../src/MasterScoreboardHook.sol";
import {RehearsalHook, RehearsalKey} from "../script/DeploySepolia.s.sol";
import {MockArtRung, MockSoundRung} from "../src/mocks/MockRungs.sol";
import {RegistryHarness} from "./HouseCollections.t.sol";
import {WalletGas} from "./WalletGas.sol";

/// @dev Include the receiver's work in the log comparison, even for transfers with no return value.
contract LoggingWallet is IERC721Receiver {
    event Received(address collection, address operator, address from, uint256 tokenId, bytes data);

    function onERC721Received(address operator, address from, uint256 tokenId, bytes calldata data)
        external
        returns (bytes4)
    {
        require(IERC721(msg.sender).ownerOf(tokenId) == address(this), "delivery incomplete");
        emit Received(msg.sender, operator, from, tokenId, data);
        return IERC721Receiver.onERC721Received.selector;
    }
}

contract ScoreboardWalletGasTest is WalletGas, RehearsalKey {
    MockArtRung private art;
    MockSoundRung private sound;
    ScoreboardHook private hook;
    address private wallet;
    address private player;

    function setUp() public {
        vm.chainId(11_155_111);
        art = new MockArtRung();
        sound = new MockSoundRung();
        hook = new RehearsalHook(vm.addr(REHEARSAL_KEY), address(art), address(sound));
        wallet = address(new LoggingWallet());
        player = makeAddr("player");
    }

    function test_walletGasBothMockMintsDeliverToReceiver() public {
        assertSameAtWalletGas(wallet, address(art), abi.encodeCall(art.mint, ()));
        assertSameAtWalletGas(wallet, address(sound), abi.encodeCall(sound.mint, ()));
    }

    function test_walletGasScoreboardMintAndPersonalBest() public {
        vm.prank(wallet);
        uint256 token = sound.mint();
        bytes32 replay = keccak256("opening run");
        // The relay recovers a signature. Any wallet can send it, and it must record the run at
        // the gas a wallet estimates.
        bytes memory cert = _sign(hook.scoreDigest(wallet, 1, 1, replay));
        assertSameAtWalletGas(player, address(hook), abi.encodeCall(hook.attestScore, (wallet, 1, 1, replay, cert)));
        assertFalse(hook.isScoreAttested(wallet, 1, 1, replay));
        vm.prank(player);
        hook.attestScore(wallet, 1, 1, replay, cert);
        assertTrue(hook.isScoreAttested(wallet, 1, 1, replay));
        assertSameAtWalletGas(
            wallet, address(hook), abi.encodeCall(hook.scoreboardMint, (1, 1, replay, "a", address(sound), token))
        );
        vm.prank(wallet);
        hook.scoreboardMint(1, 1, replay, "a", address(sound), token);
        vm.prank(player);
        uint256 other = art.mint();
        _attest(hook, player, 2, 5, keccak256("other player"));
        assertSameAtWalletGas(
            player,
            address(hook),
            abi.encodeCall(hook.scoreboardMint, (2, 5, keccak256("other player"), "b", address(art), other))
        );
        vm.prank(player);
        hook.scoreboardMint(2, 5, keccak256("other player"), "b", address(art), other);

        // Cross the other player's score and exercise all eight storage words of the pointer.
        vm.prank(wallet);
        token = art.mint();
        _attest(hook, wallet, 6, 9, keccak256("improvement"));
        bytes memory pointer = new bytes(256);
        for (uint256 i; i < pointer.length; ++i) {
            pointer[i] = "x";
        }
        assertSameAtWalletGas(
            wallet,
            address(hook),
            abi.encodeCall(hook.scoreboardMint, (6, 9, keccak256("improvement"), string(pointer), address(art), token))
        );
        assertEq(hook.totalSupply(), 2);
        assertEq(hook.bestScore(wallet), 1);
    }

    function test_walletGasRegisterCollection() public {
        // The inherited registration code makes fixed-gas ERC-165 calls. Use the existing isolated
        // issuer fixture to reach that path without access to the immutable Sepolia authority.
        (address issuer, uint256 key) = makeAddrAndKey("fixture issuer");
        RegistryHarness registry = new RegistryHarness(issuer, address(art), address(sound));
        address extra = address(new MockArtRung());
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, registry.collectionDigest(extra));
        bytes memory cert = abi.encodePacked(r, s, v);
        assertSameAtWalletGas(player, address(registry), abi.encodeCall(registry.registerCollection, (extra, cert)));
        assertFalse(registry.registeredCollection(extra));
        vm.prank(player);
        registry.registerCollection(extra, cert);
        assertTrue(registry.registeredCollection(extra));
    }

    function test_walletGasSafeTransferOverloadsOnReceiptsAndBothRungs() public {
        _attest(hook, player, 4, 8, keccak256("play"));
        vm.startPrank(player);
        uint256 artId = art.mint();
        uint256 soundId = sound.mint();
        uint256 receipt = hook.scoreboardMint(4, 8, keccak256("play"), "p", address(art), artId);
        vm.stopPrank();
        _checkTransfers(art, artId);
        _checkTransfers(sound, soundId);
        _checkTransfers(hook, receipt);
    }

    function _checkTransfers(IERC721 token, uint256 id) private {
        assertSameAtWalletGas(
            player,
            address(token),
            abi.encodeWithSignature("safeTransferFrom(address,address,uint256)", player, wallet, id)
        );
        address operator = makeAddr("approved operator");
        vm.prank(player);
        token.approve(operator, id);
        assertSameAtWalletGas(
            operator,
            address(token),
            abi.encodeWithSignature("safeTransferFrom(address,address,uint256,bytes)", player, wallet, id, hex"cafe")
        );
        assertEq(token.ownerOf(id), player);
        assertEq(token.getApproved(id), operator);
    }
}
