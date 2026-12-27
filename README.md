# Game-Board Master Scoreboard

Solidity implementation of [the scoreboard mint hook, section 3](https://pds.ein.place/drop/launch-20261223/game-board-scoring-hook-spec.md) for Sepolia. The hook issues transferable [ERC-721](https://eips.ethereum.org/EIPS/eip-721) receipts and supplies live eligibility to a separate `GAME_LEADERS` consumer. This project contains the contracts, local rehearsal and tests. The scoring engine and badge contracts are separate deliverables.

**Verification boundary.** The contract verifies the current source owner, house membership, input bounds and one-time use. A hash alone cannot establish that the submitted score came from a valid game. An owner can supply an arbitrary score, even the maximum uint256. Treat this Sepolia leaderboard as a test of the mint and qualification rules. See [review and operational risks](REVIEW.md) before relying on it for badges.

## Launch settings

| Setting | Value |
| --- | --- |
| Network | Sepolia, chain ID `11155111` |
| Receipt name and symbol | Master Scoreboard Counter · `MCOUNT` |
| Supply | Starts at 0, maximum 100,000, sequential IDs 1 through 100,000 |
| Mint cost | 0 ETH plus network gas. All application entry points reject ETH. |
| Direct key for new house collections | `0x293a101C65A367263141E0F354f1c6fCD190CEf3` |
| Play levels | 1 through 6 inclusive |
| Pointer | 1 through 256 bytes inclusive |
| Qualification capacity | 3,000 distinct wallets, matching the public GAME_LEADERS cohort |

There is no owner account, upgrade path, pause, removal, score override, manual mint, treasury, withdrawal, ERC-20, pool or Safe. The direct key can attest additional house collections only. This is a permanent trust decision for each new source. Neither the factory nor the deployment wallet acquires a role.

## Deployment order

The launch service deploys three named applications in order, sending zero ETH. Constructor arguments reference earlier addresses.

| Order | Solidity contract | Constructor arguments |
| --- | --- | --- |
| 1 | [MockArtRung](src/mocks/MockRungs.sol) | None |
| 2 | [MockSoundRung](src/mocks/MockRungs.sol) | None |
| 3 | [MasterScoreboardHook](src/MasterScoreboardHook.sol) | `$contract:MockArtRung`, `$contract:MockSoundRung` |

The hook constructor creates the single [MasterCountNFT](src/MasterCountNFT.sol) counter with the hook's own address as its immutable caller. Read the child address from `hook.masterNFT()`. A second, independently deployed counter would have no connection to the hook. This arrangement works without a circular constructor reference or an initialization transaction. The ERC-721 ledger lives at the hook address.

Both initial collection addresses must be distinct and nonzero. The hook checks their ERC-721 interfaces at redemption so constructors work on an empty chain. The mocks allow unrestricted test mints. They intentionally remain registered for the lifetime of this Sepolia instance. Keep them out of deployments meant for real gameplay.

## Mint and query

1. On either mock, call `mint()` from the playing wallet. Use its returned token ID or the ID in the mint's `Transfer` event. A source may instead be obtained by transfer before redemption.
2. From the current owner, call `scoreboardMint(uint8 level, uint256 score, bytes32 replayHash, string pointer, address sourceCollection, uint256 sourceTokenId)` on the hook, with zero value. An approved operator alone cannot score. The hash should be the nonzero Keccak-256 digest of the game's canonical replay. A smart wallet must accept safe ERC-721 delivery.
3. Read the returned receipt ID or index `ScoreboardMinted`. The source stays with its holder. A global replay hash and a collection/token-ID pair can each be used once. ID 0 is valid for a source, and separate collections can reuse the same numeric ID.
4. Inspect `receiptOf(id)` for the six submission fields and original player. `tokenURI(id)` returns the pointer verbatim. `replayReceipt(hash)` and `sourceReceipt(collection, id)` return the corresponding receipt ID or 0. `totalSupply()` reads `masterNFT().masterCount()`. A reverted mint consumes neither key and rolls back both contracts.

The submitted `score` is the game's final composite for one run. All six levels share the same scale. The contract applies no additional weighting, summation or multiplier. It accepts zero and keeps the first receipt for an equal personal best. Transferring a source or receipt leaves the score attached to the original submitting wallet.

### Live qualification

- `bestScore(wallet)` and `bestReceiptId(wallet)` include players below the cut. A best receipt ID of zero means the wallet has never scored.
- `isQualifiedTopScorer(wallet)` is the badge consumer's eligibility query. A wallet can occupy one slot. While space remains, every first score qualifies. At capacity, a challenger must strictly beat `liveCutoff()`. For equal scores, the earlier receipt achieving the score wins.
- An improved incumbent keeps one slot. A displaced player can return by posting a sufficiently high new best. Lower scores and losing ties still mint receipts. `liveCutoff()` is zero until full and can also be zero on a full board. Check `qualifiedCount()` for vacancies.
- `leaderAt(slot)` enumerates slots 1 through `qualifiedCount()` in heap order. Slot 1 contains the weakest seated player. Use `PersonalBest` and `QualificationChanged` to update an index. Read the live predicate again when a badge is claimed. The consumer must enforce its own supply and one-claim rules.

## After launch

The launch service handles the manifest, independent review, transaction simulation, signing, deployment and address handoff. This worker's script runs locally. No live transaction or explorer verification is asserted here.

* The launch operator should publish the confirmed addresses, verify the sources including the counter child, and check the two `registeredCollection` entries, `collectionAuthority()`, the counter's `scoreboard()`, supply cap and cohort cap. No setter or ownership transfer is required.
* To extend the house, the direct key holder should review the exact Sepolia ERC-721, including its issuance, upgrade controls and `ownerOf` semantics. Sign the EIP-712 type `HouseCollection(address collection)` for that address. The domain has name `Master Scoreboard Counter`, version `1`, chain ID `11155111` and verifying contract equal to the confirmed hook. Compare the digest with `collectionDigest(collection)` and inspect `eip712Domain()`.
* Any relayer can call `registerCollection(address collection, bytes certificate)` with the 65-byte signature in r, s, v order (v of 27 or 28). Each approved address can be added once. Check `CollectionRegistered`. Certificates have no expiry or cancellation. The signed address stays trusted even if that collection later changes its behavior.
* Game operators should preserve the canonical replay, check its hash, recompute its result off chain, flag discrepancies and treat pointers as untrusted data. Off-chain checks cannot change the immutable on-chain standings.

## Build and rehearse

Run at repository root with Foundry and solc 0.8.26 installed. The optimizer uses 200 runs, Cancun and no metadata hash. Libraries are ordinary source files, including the imported subset of [OpenZeppelin Contracts 5.4.0](lib/openzeppelin-contracts/LICENSE) and [forge-std 1.9.7](lib/forge-std/LICENSE-MIT) ([alternate license](lib/forge-std/LICENSE-APACHE)). No dependency installation, keys or network are needed.

```sh
forge build
FOUNDRY_FUZZ_SEED=0xfb38438fb5a942fb872b729eb8f6b9d1f19fb21302abae2c4e199cf9b1b4d967 forge test
forge fmt --check
forge script script/DeploySepolia.s.sol:DeploySepolia --chain 11155111 --sig "rehearse()"
```

[DeploySepolia](script/DeploySepolia.s.sol) checks the chain ID. Its `run()` constructs the empty bundle. The local-only `rehearse()` also plays 3,004 runs from 3,002 simulated wallets across both rungs. Expect 3,004 mints, 3,000 leaders and a cutoff of 4. The test gas limit in [foundry.toml](foundry.toml) accommodates thousands of separate actions inside a single local test, including the 100,000-step counter boundary. The launch contains only contract creation. None of the simulated players or scores ships with it.
