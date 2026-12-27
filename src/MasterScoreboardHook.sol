// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {HouseCollections} from "./HouseCollections.sol";
import {IMasterCounter, MasterCountNFT, RECEIPT_LIMIT} from "./MasterCountNFT.sol";
import {TopScorers} from "./TopScorers.sol";

/// @notice ERC-721 scoreboard receipts and the live GAME_LEADERS qualification view.
/// @dev All behavior lives here. The launched contract below only fixes the direct key, so local
///      tests and the rehearsal can run this same code with a key they are able to sign with.
abstract contract ScoreboardHook is ERC721, ReentrancyGuard, HouseCollections, TopScorers {
    uint256 public constant MAX_SUPPLY = RECEIPT_LIMIT;
    uint8 public constant MAX_LEVEL = 6;
    uint256 public constant MAX_POINTER_BYTES = 256;
    IMasterCounter public immutable masterNFT;

    struct Receipt {
        address player;
        uint8 level;
        uint256 score;
        bytes32 replayHash;
        string pointer;
        address sourceCollection;
        uint256 sourceTokenId;
    }

    mapping(uint256 id => Receipt) private _receipts;
    mapping(bytes32 replayHash => uint256 receiptId) public replayReceipt;
    mapping(address collection => mapping(uint256 sourceId => uint256 receiptId)) public sourceReceipt;

    error InvalidLevel();
    error InvalidPointerLength();
    error EmptyReplayHash();
    error ReplayAlreadyUsed();
    error SourceAlreadyRedeemed();

    event ScoreboardMinted(
        uint256 indexed receiptId,
        address indexed player,
        bytes32 indexed replayHash,
        uint8 level,
        uint256 score,
        string pointer,
        address sourceCollection,
        uint256 sourceTokenId
    );

    constructor(address directKey, address firstCollection, address secondCollection)
        ERC721("Master Scoreboard Counter", "MCOUNT")
        HouseCollections(directKey, firstCollection, secondCollection)
    {
        masterNFT = new MasterCountNFT(address(this));
    }

    /// @notice Redeem one owned source NFT for one receipt. The source stays with its owner.
    /// @dev The caller must be the wallet the direct key attested for this run, with this level and
    ///      score (see attestScore). A copied replay hash or a self-chosen score is refused.
    ///      Ownership and uniqueness are checked here. The direct key reproduces the game from
    ///      its moves off chain before it signs.
    function scoreboardMint(
        uint8 level,
        uint256 score,
        bytes32 replayHash,
        string calldata pointer,
        address sourceCollection,
        uint256 sourceTokenId
    ) external nonReentrant returns (uint256 receiptId) {
        if (level == 0 || level > MAX_LEVEL) revert InvalidLevel();
        if (bytes(pointer).length == 0 || bytes(pointer).length > MAX_POINTER_BYTES) revert InvalidPointerLength();
        if (replayHash == bytes32(0)) revert EmptyReplayHash();
        if (replayReceipt[replayHash] != 0) revert ReplayAlreadyUsed();
        if (sourceReceipt[sourceCollection][sourceTokenId] != 0) revert SourceAlreadyRedeemed();
        _requireAttested(level, score, replayHash);
        _verifySource(sourceCollection, sourceTokenId);

        receiptId = masterNFT.masterCount() + 1;
        if (receiptId > MAX_SUPPLY) revert MasterCountNFT.SupplyExhausted();
        replayReceipt[replayHash] = receiptId;
        sourceReceipt[sourceCollection][sourceTokenId] = receiptId;
        _receipts[receiptId] = Receipt(msg.sender, level, score, replayHash, pointer, sourceCollection, sourceTokenId);
        _recordScore(msg.sender, score, receiptId);
        emit ScoreboardMinted(receiptId, msg.sender, replayHash, level, score, pointer, sourceCollection, sourceTokenId);
        // Only this hook can advance the sequence. Settle it before any receiver callback.
        uint256 assignedId = masterNFT.incrementCount();
        assert(assignedId == receiptId);
        _safeMint(msg.sender, receiptId);
    }

    function totalSupply() public view returns (uint256) {
        return masterNFT.masterCount();
    }

    function receiptOf(uint256 receiptId) external view returns (Receipt memory) {
        _requireOwned(receiptId);
        return _receipts[receiptId];
    }

    function tokenURI(uint256 receiptId) public view override returns (string memory) {
        _requireOwned(receiptId);
        return _receipts[receiptId].pointer;
    }
}

/// @notice The launched scoreboard. Its direct key is fixed in the bytecode.
contract MasterScoreboardHook is ScoreboardHook {
    constructor(address firstCollection, address secondCollection)
        ScoreboardHook(0x293a101C65A367263141E0F354f1c6fCD190CEf3, firstCollection, secondCollection)
    {}
}
