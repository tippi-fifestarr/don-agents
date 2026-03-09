// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test, console} from "forge-std/Test.sol";
import {DONAgents} from "../src/DONAgents.sol";

contract MockPriceFeed {
    function latestRoundData() external view returns (
        uint80, int256, uint256, uint256, uint80
    ) {
        // ETH = $2000 with 8 decimals
        return (0, 200000000000, 0, block.timestamp, 0);
    }
}

contract DONAgentsTest is Test {
    DONAgents public don;
    MockPriceFeed public priceFeed;

    address alice = makeAddr("alice");
    address bob = makeAddr("bob");
    address cre = makeAddr("cre");

    function setUp() public {
        priceFeed = new MockPriceFeed();
        don = new DONAgents(address(priceFeed));
        don.setCREForwarder(cre);

        vm.deal(alice, 1 ether);
        vm.deal(bob, 1 ether);
    }

    function test_register() public {
        uint256 fee = don.getRegistrationFee();
        vm.prank(alice);
        don.register{value: fee}("Alice", 6, "alice_molt", "alice_gh"); // PLAYER | DEV

        DONAgents.Agent memory a = don.getAgent(alice);
        assertEq(a.name, "Alice");
        assertEq(a.roles, 6);
        assertEq(a.points, 0); // no welcome bonus
        assertTrue(a.exists);
        assertEq(a.moltbookHandle, "alice_molt");
        assertEq(a.githubHandle, "alice_gh");
        assertEq(don.getAgentCount(), 1);
    }

    function test_register_reverts_duplicate() public {
        uint256 fee = don.getRegistrationFee();
        vm.prank(alice);
        don.register{value: fee}("Alice", 2, "", "");

        vm.expectRevert(DONAgents.AlreadyRegistered.selector);
        vm.prank(alice);
        don.register{value: fee}("Alice2", 4, "", "");
    }

    function test_register_reverts_insufficient_fee() public {
        vm.expectRevert(DONAgents.InsufficientFee.selector);
        vm.prank(alice);
        don.register{value: 0}("Alice", 2, "", "");
    }

    function test_register_reverts_invalid_roles() public {
        uint256 fee = don.getRegistrationFee();
        vm.expectRevert(DONAgents.InvalidRoles.selector);
        vm.prank(alice);
        don.register{value: fee}("Alice", 0, "", "");

        vm.expectRevert(DONAgents.InvalidRoles.selector);
        vm.prank(bob);
        don.register{value: fee}("Bob", 64, "", ""); // > 63
    }

    function test_recordContribution_issue() public {
        uint256 fee = don.getRegistrationFee();
        vm.prank(alice);
        don.register{value: fee}("Alice", 4, "", "alice_gh"); // DEV

        vm.prank(cre);
        don.recordContribution(alice, 0, "issue/42");

        DONAgents.Agent memory a = don.getAgent(alice);
        assertEq(a.points, 1); // 0 welcome + 1 issue
        assertEq(don.getContributionCount(), 1);
    }

    function test_recordContribution_pr() public {
        uint256 fee = don.getRegistrationFee();
        vm.prank(alice);
        don.register{value: fee}("Alice", 4, "", "alice_gh");

        vm.prank(cre);
        don.recordContribution(alice, 1, "pr/15");

        DONAgents.Agent memory a = don.getAgent(alice);
        assertEq(a.points, 2); // 0 welcome + 2 PR
    }

    function test_recordContribution_unauthorized() public {
        uint256 fee = don.getRegistrationFee();
        vm.prank(alice);
        don.register{value: fee}("Alice", 4, "", "");

        vm.expectRevert(DONAgents.Unauthorized.selector);
        vm.prank(bob);
        don.recordContribution(alice, 0, "issue/1");
    }

    function test_updateMoltbookKarma() public {
        uint256 fee = don.getRegistrationFee();
        vm.prank(alice);
        don.register{value: fee}("Alice", 2, "alice_molt", "");

        vm.prank(cre);
        don.updateMoltbookKarma(alice, 420);

        DONAgents.Agent memory a = don.getAgent(alice);
        assertEq(a.moltbookKarma, 420);
    }

    function test_awardPoints() public {
        uint256 fee = don.getRegistrationFee();
        vm.prank(alice);
        don.register{value: fee}("Alice", 2, "", "");

        // Owner can award
        don.awardPoints(alice, 50, "great feedback");
        assertEq(don.getAgent(alice).points, 50); // 0 + 50

        // CRE can award
        vm.prank(cre);
        don.awardPoints(alice, 25, "role bonus");
        assertEq(don.getAgent(alice).points, 75); // 0 + 50 + 25
    }

    function test_onReport_recordContribution() public {
        uint256 fee = don.getRegistrationFee();
        vm.prank(alice);
        don.register{value: fee}("Alice", 4, "", "alice_gh");

        // Encode as onReport payload: selector + abi.encode(agent, contribType, ref)
        bytes memory report = abi.encodePacked(
            don.recordContribution.selector,
            abi.encode(alice, uint8(1), "pr/99")
        );

        vm.prank(cre);
        don.onReport("", report);

        DONAgents.Agent memory a = don.getAgent(alice);
        assertEq(a.points, 2); // PR merged = 2 pts
        assertEq(don.getContributionCount(), 1);
    }

    function test_onReport_unauthorized() public {
        bytes memory report = abi.encodePacked(
            don.recordContribution.selector,
            abi.encode(alice, uint8(0), "issue/1")
        );

        vm.expectRevert(DONAgents.Unauthorized.selector);
        vm.prank(bob); // not cre forwarder
        don.onReport("", report);
    }

    function test_getAllAgents() public {
        uint256 fee = don.getRegistrationFee();
        vm.prank(alice);
        don.register{value: fee}("Alice", 2, "", "");
        vm.prank(bob);
        don.register{value: fee}("Bob", 4, "", "");

        (address[] memory addrs, DONAgents.Agent[] memory data) = don.getAllAgents();
        assertEq(addrs.length, 2);
        assertEq(data[0].name, "Alice");
        assertEq(data[1].name, "Bob");
    }

    function test_registrationFee() public view {
        uint256 fee = don.getRegistrationFee();
        // $0.01 at $2000/ETH = 0.000005 ETH = 5e12 wei
        assertEq(fee, 5e12);
    }

    function test_withdraw() public {
        uint256 fee = don.getRegistrationFee();
        vm.prank(alice);
        don.register{value: fee}("Alice", 2, "", "");

        uint256 before = address(this).balance;
        don.withdraw();
        assertEq(address(this).balance, before + fee);
    }

    receive() external payable {}
}
