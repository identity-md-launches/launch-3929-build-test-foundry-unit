// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";

/// @notice Unrestricted sources for the Sepolia exercise only.
abstract contract MockRung is ERC721 {
    uint256 public totalSupply;

    function mint() external returns (uint256 tokenId) {
        tokenId = ++totalSupply;
        _safeMint(msg.sender, tokenId);
    }
}

contract MockArtRung is MockRung {
    constructor() ERC721("Mock Plane Art", "MART") {}
}

contract MockSoundRung is MockRung {
    constructor() ERC721("Mock Plane Sound", "MSOUND") {}
}
