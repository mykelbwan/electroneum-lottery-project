// SPDX-License-Identifier: MIT
pragma solidity ^0.8.4;

import {Test} from "forge-std/Test.sol";
import {ElectroneumLottery} from "../src/ElectroneumLottery.sol";
import {DeployElectroneumLottery} from "../script/DeployElectroneumLottery.s.sol";

import {RandomNumberGenerator} from "../src/RandomNumberGenerator.sol";
import {DeployRandomNumberGenerator} from "../script/DeployRandomNumberGenerator.s.sol";

contract TestElectroneumLottery is Test {
    ElectroneumLottery public electroneumLottery;

    function setUp() public {
        //     DeployRandomNumberGenerator rng = new DeployRandomNumberGenerator();
        //     DeployElectroneumLottery deployEtnLottery = new DeployElectroneumLottery(
        //             address(rng)
        //         );
        //     electroneumLottery = deployEtnLottery.run();
    }
}
