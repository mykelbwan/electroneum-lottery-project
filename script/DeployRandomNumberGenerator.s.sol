// SPDX-License-Identifier: MIT
pragma solidity ^0.8.4;

import {Script} from "forge-std/Script.sol";
import {RandomNumberGenerator} from "../src/RandomNumberGenerator.sol";

contract DeployRandomNumberGenerator is Script {
    function run() public returns (RandomNumberGenerator) {
        vm.startBroadcast();
        RandomNumberGenerator randomNumberGenerator = new RandomNumberGenerator();
        vm.stopBroadcast();
        return randomNumberGenerator;
    }
}
