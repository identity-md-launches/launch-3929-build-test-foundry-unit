# Scoreboard review

This is a local implementation review with an independent reference calculation. The separate contributor review of the final source and launch manifest remains a release step. No live contract or deployment transaction was reviewed.

## What the qualification signal means

**Game authenticity is outside the six-argument mint.** An ERC-721 owner can submit level 6, the maximum uint256 score, any fresh nonzero hash and a one-byte pointer. The mint succeeds, as exercised by `test_sourceTokenZeroHasOneRedemption`. The contract has no replay moves, game verifier or authenticated score proof to check. A single such score can remain unbeatable on ties. A badge system requiring independently verified play should resolve that trust requirement before treating this predicate as sufficient. An external replay check alone cannot evict an invalid record.

**Ordering matters.** A second wallet with a valid source can copy a pending replay hash. The first accepted transaction consumes the hash globally and the second reverts. The same ordering rule favors incumbents at the cutoff. The hash is a commitment identifier supplied by the player. It carries no on-chain proof of authorship.

**One wallet can occupy one slot.** It can still mint multiple receipts, and an individual may control many wallets. The two open mocks make it possible to fill the board or exhaust the 100,000 receipts with enough gas. These test sources cannot be disabled. The qualification view makes no claim about unique people.

**Registration is permanent.** A compromised issuer could certify a collection whose `ownerOf` lies. A proxy collection could change behavior after certification. The [ERC-165](https://eips.ethereum.org/EIPS/eip-165) checks test interface support only. The issuer must review collection semantics, custody and change controls before signing. Key loss stops extensions but leaves existing sources usable. Signatures can be relayed by anyone and cannot be cancelled.

## Review of state transitions

| Path | Checks and observations |
| --- | --- |
| Deployment | The hook creates its counter and supplies its own address. The factory has no binding or initialization right. Neither registered predecessor is called in the constructor. |
| Source verification | Membership precedes the ERC-721 interface and owner reads. These run in static context. An unregistered collection, missing token, non-owner or operator fails. A source transfer before redemption changes who can claim. Transfer after redemption leaves the key consumed. |
| Receipt issuance | Both redemption indices, provenance and heap changes precede the counter write. The assigned ID must match the next count. Only the hook can call the counter. Both enforce the shared cap. The counter has no outbound calls. |
| Receiver callback | Safe minting gives the receiver a settled count, receipt and standing. A second mint with fresh keys hits the guard. Rejecting delivery rolls back the count, both keys, the heap, token ownership and logs. A retry can reuse the same inputs. |
| Receipt transfer | Standard approval and transfer affect ownership only. The original submitter and their best receipt remain in the journal. No public burn, source custody, value transfer or withdrawal path exists. ETH forced into an address would be stranded. |
| Collection extension | The signature covers the collection and is scoped to the chain and hook by the domain. Permanent membership prevents repeating an accepted certificate. Tests use an isolated issuer fixture for successful recovery and check the production hook's digest and rejection of other signers. |
| Mint cost | The pointer is bounded by bytes. Ranking stores a single indexed heap entry per qualified player. Even at 3,000 entries a move crosses at most 11 parent/child edges. No mint scans the board or previous submissions. |

### Ranking cross-check

A seated player can only improve, so their entry can only move down the min-heap. New players fill vacancies from the bottom. Once full, only a score greater than the weakest player's can replace the root. The latest receipt is weakest among tied scores. Updating both directions of the slot index on each move lets a displaced player re-enter without leaving a stale slot.

[The invariant test](test/ScoreboardInvariant.t.sol) reserves 2,996 slots through actual mint calls and gives nine changing players four contested slots. Its reference model counts every other player's higher or earlier equal best without using a heap. After each randomized action it compares membership, personal bests, cutoff and the weakest incumbent, then checks the journal against receipt ownership, provenance, both indices and the counter. A separate tied-score test walks all 3,000 slots to check uniqueness.

## Local verification

* Foundry 1.9.0, solc 0.8.26, optimizer 200. Build, formatting, offline tests and seeded unit, fuzz and invariant runs passed. An extended run exercised 10,000 cases per fuzz test. The stateful campaign ran 64 sequences of depth 48, with 3,072 calls and no unexpected reverts.
* The supply test advances the real counter as its authorized caller through 99,999, mints receipt 100,000 through the hook and checks that both paths refuse another increment. It avoids fabricating 99,999 complete receipt records.
* The Sepolia-ID rehearsal ran 3,004 accepted mints and ended with exactly 3,000 leaders. A 256-byte-pointer test on a full board measured 670,160 gas for an incumbent improvement and 702,579 for a challenger in the local test VM. Actual gas depends on the source, receiver, storage and data.
* A local CREATE2 factory rehearsal checked the hook prediction, child address, factory exclusion and deployed runtime opcodes. The compiled runtimes were 10,195 bytes for the hook, 385 for the counter and 3,932 per mock. All were below the launch limits. The scan found no reachable DELEGATECALL, CALLCODE or SELFDESTRUCT, no library link placeholders and no payable entry points.
* Foundry lint flags events following external checks and a write to `_status` after the counter call. The event paths follow read-only checks, including ECDSA recovery, ERC-165 and ownership queries. The status write is the OpenZeppelin guard unlocking after successful completion. The immutable counter cannot call back. [Receiver tests](test/Receiver.t.sol) exercise the untrusted callback and rejection paths. These warnings remain visible. Slither and Mythril were unavailable locally.

The rehearsal uses no production keys, RPC state, actual factory, launch salts or signed manifest. The launch service still needs to check the final bytecode and constructor arguments, simulate the complete launch under its gas ceiling, deploy, verify and report the confirmed addresses.
