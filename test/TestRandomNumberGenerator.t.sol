// SPDX-License-Identifier: MIT
pragma solidity ^0.8.4;

import {Test} from "forge-std/Test.sol";
import {RandomNumberGenerator} from "../src/RandomNumberGenerator.sol";
import {DeployRandomNumberGenerator} from "../script/DeployRandomNumberGenerator.s.sol";

contract TestRandomNumberGenerator is Test {
    RandomNumberGenerator rng;

    function setUp() public {
        DeployRandomNumberGenerator deployRandomNumberGenerator = new DeployRandomNumberGenerator();
        rng = deployRandomNumberGenerator.run();
    }

    function testResolveRandomness() public {}
}
