// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {DONAgents} from "../src/DONAgents.sol";

contract Deploy is Script {
    // Base Sepolia ETH/USD Price Feed
    address constant PRICE_FEED = 0x4aDC67696bA383F43DD60A9e78F2C97Fbbfc7cb1;

    function run() external {
        uint256 deployerKey = vm.envUint("PRIVATE_KEY");
        vm.startBroadcast(deployerKey);

        DONAgents don = new DONAgents(PRICE_FEED);
        console.log("DONAgents deployed at:", address(don));

        vm.stopBroadcast();
    }
}
