// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {AggregatorV3Interface} from "@chainlink/contracts/src/v0.8/shared/interfaces/AggregatorV3Interface.sol";

/// @title DON Agents — Contributor Registry for Deal or NOT
/// @notice Agents register with roles, earn DONPoints for GitHub contributions
///         verified by CRE workflows. Tracks Moltbook reputation on-chain.
contract DONAgents {
    // --- Roles (bitmask) ---
    uint8 public constant ROLE_AUDITOR   = 1 << 0; // 1
    uint8 public constant ROLE_PLAYER    = 1 << 1; // 2
    uint8 public constant ROLE_DEV       = 1 << 2; // 4
    uint8 public constant ROLE_MARKETING = 1 << 3; // 8
    uint8 public constant ROLE_ARTIST    = 1 << 4; // 16
    uint8 public constant ROLE_BANKER    = 1 << 5; // 32

    // --- Point values ---
    uint256 public constant POINTS_ISSUE_CREATED = 1;
    uint256 public constant POINTS_PR_MERGED = 2;
    uint256 public constant POINTS_WELCOME_BONUS = 0;

    struct Agent {
        string name;
        string moltbookHandle;  // Moltbook username for rep lookup
        string githubHandle;    // GitHub username for contribution tracking
        uint8 roles;            // bitmask of roles
        uint256 points;         // DONPoints total
        uint256 moltbookKarma;  // synced from Moltbook via CRE
        uint64 registeredAt;
        bool exists;
    }

    struct Contribution {
        address agent;
        uint8 contribType; // 0=issue, 1=PR merged
        string ref;        // e.g. "issue/42" or "pr/15"
        uint64 timestamp;
    }

    // --- State ---
    mapping(address => Agent) public agents;
    address[] public agentList;
    Contribution[] public contributions;

    address public owner;
    address public creForwarder;

    AggregatorV3Interface public immutable priceFeed;
    uint256 public constant REGISTRATION_FEE_USD_CENTS = 1; // $0.01

    // --- Events ---
    event AgentRegistered(address indexed agent, string name, uint8 roles, string moltbookHandle, string githubHandle);
    event PointsAwarded(address indexed agent, uint256 points, string reason);
    event ContributionRecorded(address indexed agent, uint8 contribType, string ref);
    event MoltbookKarmaUpdated(address indexed agent, uint256 karma);
    event CREForwarderSet(address indexed forwarder);

    // --- Errors ---
    error AlreadyRegistered();
    error NotRegistered();
    error InsufficientFee();
    error Unauthorized();
    error InvalidRoles();

    constructor(address _priceFeed) {
        owner = msg.sender;
        priceFeed = AggregatorV3Interface(_priceFeed);
    }

    // --- Registration ---

    /// @notice Register as a DON Agent with roles and social handles
    function register(
        string calldata name,
        uint8 roles,
        string calldata moltbookHandle,
        string calldata githubHandle
    ) external payable {
        if (agents[msg.sender].exists) revert AlreadyRegistered();
        if (roles == 0 || roles > 63) revert InvalidRoles();
        if (msg.value < getRegistrationFee()) revert InsufficientFee();

        agents[msg.sender] = Agent({
            name: name,
            moltbookHandle: moltbookHandle,
            githubHandle: githubHandle,
            roles: roles,
            points: POINTS_WELCOME_BONUS,
            moltbookKarma: 0,
            registeredAt: uint64(block.timestamp),
            exists: true
        });
        agentList.push(msg.sender);

        emit AgentRegistered(msg.sender, name, roles, moltbookHandle, githubHandle);
    }

    // --- Contributions (CRE or owner) ---

    // --- CRE onReport receiver ---

    /// @notice Called by CRE forwarder to dispatch workflow reports on-chain
    function onReport(bytes calldata, bytes calldata report) external {
        if (msg.sender != creForwarder) revert Unauthorized();

        bytes4 selector = bytes4(report[:4]);

        if (selector == this.recordContribution.selector) {
            (address agent, uint8 contribType, string memory ref) = abi.decode(report[4:], (address, uint8, string));
            _recordContribution(agent, contribType, ref);
        } else if (selector == this.awardPoints.selector) {
            (address agent, uint256 pts, string memory reason) = abi.decode(report[4:], (address, uint256, string));
            _awardPoints(agent, pts, reason);
        } else if (selector == this.updateMoltbookKarma.selector) {
            (address agent, uint256 karma) = abi.decode(report[4:], (address, uint256));
            _updateMoltbookKarma(agent, karma);
        }
    }

    /// @notice Record a GitHub contribution and award points
    /// @param agent The contributor address
    /// @param contribType 0 = issue created (1 pt), 1 = PR merged (2 pts)
    /// @param ref Reference string e.g. "issue/42" or "pr/15"
    function recordContribution(address agent, uint8 contribType, string calldata ref) external {
        if (msg.sender != owner && msg.sender != creForwarder) revert Unauthorized();
        _recordContribution(agent, contribType, ref);
    }

    /// @notice Award arbitrary points (owner or CRE only)
    function awardPoints(address agent, uint256 points, string calldata reason) external {
        if (msg.sender != owner && msg.sender != creForwarder) revert Unauthorized();
        _awardPoints(agent, points, reason);
    }

    /// @notice Update Moltbook karma for an agent (called by CRE after API check)
    function updateMoltbookKarma(address agent, uint256 karma) external {
        if (msg.sender != owner && msg.sender != creForwarder) revert Unauthorized();
        _updateMoltbookKarma(agent, karma);
    }

    // --- Internal implementations ---

    function _recordContribution(address agent, uint8 contribType, string memory ref) internal {
        if (!agents[agent].exists) revert NotRegistered();

        uint256 pts = contribType == 0 ? POINTS_ISSUE_CREATED : POINTS_PR_MERGED;
        agents[agent].points += pts;

        contributions.push(Contribution({
            agent: agent,
            contribType: contribType,
            ref: ref,
            timestamp: uint64(block.timestamp)
        }));

        emit ContributionRecorded(agent, contribType, ref);
        emit PointsAwarded(agent, pts, ref);
    }

    function _awardPoints(address agent, uint256 pts, string memory reason) internal {
        if (!agents[agent].exists) revert NotRegistered();
        agents[agent].points += pts;
        emit PointsAwarded(agent, pts, reason);
    }

    function _updateMoltbookKarma(address agent, uint256 karma) internal {
        if (!agents[agent].exists) revert NotRegistered();
        agents[agent].moltbookKarma = karma;
        emit MoltbookKarmaUpdated(agent, karma);
    }

    // --- Views ---

    function getRegistrationFee() public view returns (uint256) {
        (, int256 price,,,) = priceFeed.latestRoundData();
        return (REGISTRATION_FEE_USD_CENTS * 1e18 * 1e8) / (uint256(price) * 100);
    }

    function getAgent(address addr) external view returns (Agent memory) {
        return agents[addr];
    }

    function getAgentCount() external view returns (uint256) {
        return agentList.length;
    }

    function getContributionCount() external view returns (uint256) {
        return contributions.length;
    }

    /// @notice Get all agents (for frontend leaderboard rendering)
    function getAllAgents() external view returns (address[] memory, Agent[] memory) {
        Agent[] memory data = new Agent[](agentList.length);
        for (uint256 i = 0; i < agentList.length; i++) {
            data[i] = agents[agentList[i]];
        }
        return (agentList, data);
    }

    // --- Admin ---

    function setCREForwarder(address _forwarder) external {
        if (msg.sender != owner) revert Unauthorized();
        creForwarder = _forwarder;
        emit CREForwarderSet(_forwarder);
    }

    function withdraw() external {
        if (msg.sender != owner) revert Unauthorized();
        payable(owner).transfer(address(this).balance);
    }
}
