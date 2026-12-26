// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/*
 *  KEEPER Gatehouse Badges — limited-time Week 5 claim (Elysium, chain id 99901)
 *
 *  One tradable ERC-721 collection with FIVE badge tiers:
 *    tier 1  Guard the Bridge (GtB1)      - a Telegram account with a score in THAT game
 *    tier 3  Guard the Bridge 2 (GtB2)    - a score in that game
 *    tier 4  Tower Maze Defense (TMD)     - a score in that game
 *    tier 5  Gate Runner                  - a score in that game
 *            (game scores are checked off-chain by the keeper-scores Worker, which only signs a claim pass
 *             for a game the player really scored in)
 *    tier 2  Founding Holder              - Telegram-verified with a score in any game + the claiming wallet
 *                                           holds >= minKeeperForHolder $KEEPER (checked live on-chain at claim time)
 *
 *  Anti-exploit rules, all enforced on-chain:
 *    - hard claim window: claimStart <= block.timestamp <= claimEnd (nobody, not even the deployer,
 *      can mint after claimEnd; there is no admin mint and no way to change the window)
 *    - 1 badge per wallet per tier, and 1 badge per Telegram account (tgHash) per tier
 *    - EIP-191 claim pass signed by claimSigner, bound to this chain, this contract, the claiming wallet,
 *      the tier, the Telegram hash and a short deadline (low-s + v check, so no malleated copies)
 *    - hard supply cap: at most MAX_PER_TIER (50) badges per tier, on ALL 5 tiers, a compile-time constant (no setter,
 *      no admin, no way to raise it). Tiers sell out independently of each other.
 *    - no payable functions, holds no funds, no owner powers (owner() exists only so marketplaces can
 *      show who deployed the collection)
 *
 *  Self-contained: no imports. Paste into Remix, compile with 0.8.24+, deploy.
 */

interface IERC20Balance {
    function balanceOf(address account) external view returns (uint256);
}

interface IERC721Receiver {
    function onERC721Received(address operator, address from, uint256 tokenId, bytes calldata data) external returns (bytes4);
}

contract KeeperGatehouseBadges {
    // ---------------------------------------------------------------- ERC-721 events
    event Transfer(address indexed from, address indexed to, uint256 indexed tokenId);
    event Approval(address indexed owner, address indexed approved, uint256 indexed tokenId);
    event ApprovalForAll(address indexed owner, address indexed operator, bool approved);
    event BadgeClaimed(address indexed wallet, uint8 indexed tier, uint256 indexed tokenId, bytes32 tgHash);

    // ---------------------------------------------------------------- errors
    error ClaimNotOpen();
    error ClaimClosed();
    error BadTier();
    error PassExpired();
    error BadSignature();
    error WalletAlreadyClaimed();
    error TelegramAlreadyClaimed();
    error NotEnoughKeeper();
    error ZeroAddress();
    error NotOwnerNorApproved();
    error WrongFrom();
    error NonexistentToken();
    error UnsafeRecipient();
    error BadConfig();
    error SoldOut();

    // ---------------------------------------------------------------- constants
    uint8 public constant TIER_GTB1 = 1;            // Guard the Bridge
    uint8 public constant TIER_FOUNDING_HOLDER = 2; // 1M KEEPER holder
    uint8 public constant TIER_GTB2 = 3;            // Guard the Bridge 2
    uint8 public constant TIER_TMD = 4;             // Tower Maze Defense
    uint8 public constant TIER_GATE_RUNNER = 5;     // Gate Runner
    uint8 public constant TIER_COUNT = 5;
    /// @notice Hard cap per tier. A constant: it cannot be changed or raised by anyone, ever.
    uint256 public constant MAX_PER_TIER = 50;
    uint256 private constant HALF_N = 0x7FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF5D576E7357A4501DDFE92F46681B20A0;

    // ---------------------------------------------------------------- immutable config (set once at deploy)
    string public name;
    string public symbol;
    address public immutable keeperToken;
    address public immutable claimSigner;
    uint256 public immutable claimStart;
    uint256 public immutable claimEnd;
    uint256 public immutable minKeeperForHolder;
    address public immutable owner; // informational only, no special powers
    /// @notice metadata folder; tokenURI = baseURI + gtb1 | founding-holder | gtb2 | tmd | gate-runner + ".json"
    string public baseURI;

    // ---------------------------------------------------------------- state
    uint256 public totalSupply;
    mapping(uint8 => uint256) public mintedPerTier;
    mapping(uint256 => uint8) public tierOf;
    mapping(uint8 => mapping(address => bool)) public claimedByWallet;
    mapping(uint8 => mapping(bytes32 => bool)) public claimedByTgHash;

    mapping(uint256 => address) private _owners;
    mapping(address => uint256) private _balances;
    mapping(uint256 => address) private _tokenApprovals;
    mapping(address => mapping(address => bool)) private _operatorApprovals;

    constructor(
        address keeperToken_,
        address claimSigner_,
        uint256 claimStart_,
        uint256 claimEnd_,
        uint256 minKeeperForHolder_,
        string memory baseURI_
    ) {
        if (keeperToken_ == address(0) || claimSigner_ == address(0)) revert ZeroAddress();
        if (claimEnd_ <= claimStart_ || minKeeperForHolder_ == 0) revert BadConfig();
        name = "KEEPER Gatehouse Badges";
        symbol = "KGATE";
        keeperToken = keeperToken_;
        claimSigner = claimSigner_;
        claimStart = claimStart_;
        claimEnd = claimEnd_;
        minKeeperForHolder = minKeeperForHolder_;
        baseURI = baseURI_;
        owner = msg.sender;
    }

    // ---------------------------------------------------------------- claim
    /// @notice Claim one badge. tier 1 = GtB1, 2 = Founding Holder, 3 = GtB2, 4 = Tower Maze Defense, 5 = Gate Runner.
    /// @param tgHash   keccak256("keeper-tg-v1:" + telegramUserId), from the claim pass
    /// @param deadline unix time after which the pass is no longer valid
    /// @param signature 65-byte r|s|v EIP-191 signature from claimSigner
    function claim(uint8 tier, bytes32 tgHash, uint256 deadline, bytes calldata signature) external returns (uint256 tokenId) {
        if (block.timestamp < claimStart) revert ClaimNotOpen();
        if (block.timestamp > claimEnd) revert ClaimClosed();
        if (tier == 0 || tier > TIER_COUNT) revert BadTier();
        if (mintedPerTier[tier] >= MAX_PER_TIER) revert SoldOut();
        if (block.timestamp > deadline) revert PassExpired();
        if (claimedByWallet[tier][msg.sender]) revert WalletAlreadyClaimed();
        if (claimedByTgHash[tier][tgHash]) revert TelegramAlreadyClaimed();
        if (_recover(claimDigest(msg.sender, tier, tgHash, deadline), signature) != claimSigner) revert BadSignature();
        if (tier == TIER_FOUNDING_HOLDER && IERC20Balance(keeperToken).balanceOf(msg.sender) < minKeeperForHolder) revert NotEnoughKeeper();

        // effects before the mint
        claimedByWallet[tier][msg.sender] = true;
        claimedByTgHash[tier][tgHash] = true;
        unchecked {
            tokenId = ++totalSupply; // token ids start at 1
            mintedPerTier[tier] += 1;
        }
        tierOf[tokenId] = tier;
        _balances[msg.sender] += 1;
        _owners[tokenId] = msg.sender;
        emit Transfer(address(0), msg.sender, tokenId);
        emit BadgeClaimed(msg.sender, tier, tokenId, tgHash);
    }

    /// @notice The raw (pre-EIP-191) hash the claim signer signs.
    function claimMessageHash(address wallet, uint8 tier, bytes32 tgHash, uint256 deadline) public view returns (bytes32) {
        return keccak256(abi.encodePacked("KEEPER_BADGE_V1", block.chainid, address(this), wallet, tier, tgHash, deadline));
    }

    /// @notice EIP-191 personal_sign digest of claimMessageHash (what ecrecover checks).
    function claimDigest(address wallet, uint8 tier, bytes32 tgHash, uint256 deadline) public view returns (bytes32) {
        return keccak256(abi.encodePacked("\x19Ethereum Signed Message:\n32", claimMessageHash(wallet, tier, tgHash, deadline)));
    }

    /// @notice Badges still available in a tier (50 minus minted). Reverts BadTier for tiers other than 1 to 5.
    function remaining(uint8 tier) external view returns (uint256) {
        if (tier == 0 || tier > TIER_COUNT) revert BadTier();
        return MAX_PER_TIER - mintedPerTier[tier];
    }

    function claimOpen() external view returns (bool) {
        return block.timestamp >= claimStart && block.timestamp <= claimEnd;
    }

    function _recover(bytes32 digest, bytes calldata sig) private pure returns (address signer) {
        if (sig.length != 65) revert BadSignature();
        bytes32 r;
        bytes32 s;
        uint8 v;
        assembly {
            r := calldataload(sig.offset)
            s := calldataload(add(sig.offset, 32))
            v := byte(0, calldataload(add(sig.offset, 64)))
        }
        if (uint256(s) > HALF_N) revert BadSignature();
        if (v != 27 && v != 28) revert BadSignature();
        signer = ecrecover(digest, v, r, s);
        if (signer == address(0)) revert BadSignature();
    }

    // ---------------------------------------------------------------- metadata
    function tokenURI(uint256 tokenId) external view returns (string memory) {
        uint8 t = tierOf[tokenId];
        if (t == 0) revert NonexistentToken();
        string memory slug = t == TIER_GTB1 ? "gtb1" : t == TIER_FOUNDING_HOLDER ? "founding-holder" : t == TIER_GTB2 ? "gtb2" : t == TIER_TMD ? "tmd" : "gate-runner";
        return string.concat(baseURI, slug, ".json");
    }

    // ---------------------------------------------------------------- ERC-165
    function supportsInterface(bytes4 interfaceId) external pure returns (bool) {
        return interfaceId == 0x01ffc9a7 // ERC-165
            || interfaceId == 0x80ac58cd // ERC-721
            || interfaceId == 0x5b5e139f; // ERC-721 Metadata
    }

    // ---------------------------------------------------------------- ERC-721
    function balanceOf(address account) external view returns (uint256) {
        if (account == address(0)) revert ZeroAddress();
        return _balances[account];
    }

    function ownerOf(uint256 tokenId) public view returns (address o) {
        o = _owners[tokenId];
        if (o == address(0)) revert NonexistentToken();
    }

    function approve(address to, uint256 tokenId) external {
        address o = ownerOf(tokenId);
        if (msg.sender != o && !_operatorApprovals[o][msg.sender]) revert NotOwnerNorApproved();
        _tokenApprovals[tokenId] = to;
        emit Approval(o, to, tokenId);
    }

    function getApproved(uint256 tokenId) external view returns (address) {
        ownerOf(tokenId);
        return _tokenApprovals[tokenId];
    }

    function setApprovalForAll(address operator, bool approved) external {
        if (operator == address(0)) revert ZeroAddress();
        _operatorApprovals[msg.sender][operator] = approved;
        emit ApprovalForAll(msg.sender, operator, approved);
    }

    function isApprovedForAll(address account, address operator) external view returns (bool) {
        return _operatorApprovals[account][operator];
    }

    function transferFrom(address from, address to, uint256 tokenId) public {
        address o = ownerOf(tokenId);
        if (o != from) revert WrongFrom();
        if (to == address(0)) revert ZeroAddress();
        if (msg.sender != o && _tokenApprovals[tokenId] != msg.sender && !_operatorApprovals[o][msg.sender]) revert NotOwnerNorApproved();
        delete _tokenApprovals[tokenId];
        unchecked {
            _balances[from] -= 1;
            _balances[to] += 1;
        }
        _owners[tokenId] = to;
        emit Transfer(from, to, tokenId);
    }

    function safeTransferFrom(address from, address to, uint256 tokenId) external {
        safeTransferFrom(from, to, tokenId, "");
    }

    function safeTransferFrom(address from, address to, uint256 tokenId, bytes memory data) public {
        transferFrom(from, to, tokenId);
        if (to.code.length > 0) {
            try IERC721Receiver(to).onERC721Received(msg.sender, from, tokenId, data) returns (bytes4 ret) {
                if (ret != IERC721Receiver.onERC721Received.selector) revert UnsafeRecipient();
            } catch {
                revert UnsafeRecipient();
            }
        }
    }
}
