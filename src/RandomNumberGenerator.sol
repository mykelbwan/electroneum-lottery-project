// SPDX-License-Identifier: MIT
pragma solidity ^0.8.4;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IElectroneumLottery} from "./interfaces/IElectroneumLottery.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IRandomNumberGenerator} from "./interfaces/IRandomNumberGenerator.sol";

error RandomNumberGenerator__ErrorOnlyLottery();
error RandomNumberGenerator__ErrorWrongLottery();
error RandomNumberGenerator__ErrorAlreadyFulfilled();
error RandomNumberGenerator__ErrorWaitMoreBlocksForOffchainRNG();
error RandomNumberGenerator__ErrorUnAuthorized();

contract RandomNumberGenerator is IRandomNumberGenerator, Ownable {
    using SafeERC20 for IERC20;

    address private electroneumLottery;
    address private offchainRandomnessAddress;
    uint256 private latestLotteryId;
    uint256 private requestBlock;
    uint256 private fallbackDelay = 2; // blocks to wait before fallback
    uint32 private randomResult;

    event RandomNumberRequested(
        uint256 indexed lotteryId,
        uint256 seed,
        uint256 requestBlock
    );

    event RandomNumberFulfilled(
        uint256 indexed lotteryId,
        uint256 randomness,
        bool offchain // true = fulfilled by Node.js, false = fallback
    );

    event RandomNumberWithdrawETN(address to, uint256 amount);

    constructor() Ownable(msg.sender) {}

    modifier onlyLottery() {
        _onlyLottery();
        _;
    }

    function _onlyLottery() internal view {
        if (msg.sender != electroneumLottery)
            revert RandomNumberGenerator__ErrorOnlyLottery();
    }

    /// @notice Set the authorized lottery contract (can only be done once by admin)
    function setLotteryAddress(address _lottery) external onlyOwner {
        electroneumLottery = _lottery;
    }

    /// @notice Admin can change the fallback delay (in blocks)
    function setFallbackDelay(uint256 _delay) external onlyOwner {
        fallbackDelay = _delay;
    }

    /// @notice Admin can change the address of the offchain app sending the rng
    function setOffhainRandomnessAddress(
        address rngAddress
    ) external onlyOwner {
        if (rngAddress != address(0)) {
            offchainRandomnessAddress = rngAddress;
        }
    }

    /// @notice Returns the latest lottery id linked to a randomness request
    function viewLatestLotteryId() external view override returns (uint256) {
        return latestLotteryId;
    }

    /// @notice Returns the latest random result (0 if not yet resolved)
    function viewRandomResult() external view returns (uint32) {
        return randomResult;
    }

    /**
     * @notice Called by the lottery contract to request randomness
     * @dev Emits an event which the Node.js service listens to.
     *      If Node.js is down, a fallback will later be triggered.
     */
    function getRandomNumber(uint256 seed) external onlyLottery {
        latestLotteryId = IElectroneumLottery(electroneumLottery)
            .viewCurrentLotteryId();
        requestBlock = block.number;
        randomResult = 0; // reset

        emit RandomNumberRequested(latestLotteryId, seed, requestBlock);
    }

    /**
     * @notice Fulfilled by the Node.js off-chain RNG
     * @dev Only the admin wallet running the Node.js service can call this
     */
    function fulfillRandomness(
        uint256 lotteryId,
        uint256 randomness
    ) external onlyOwner {
        if (msg.sender != offchainRandomnessAddress)
            revert RandomNumberGenerator__ErrorUnAuthorized();

        if (lotteryId != latestLotteryId)
            revert RandomNumberGenerator__ErrorWrongLottery();

        if (randomResult != 0)
            revert RandomNumberGenerator__ErrorAlreadyFulfilled();

        randomResult = uint32(1000000 + (randomness % 1000000));
        emit RandomNumberFulfilled(lotteryId, randomness, true);
    }

    /// @notice Always returns a usable random number.
    /// @dev Resolves fallback if off-chain RNG has not fulfilled yet.
    function getOrResolveRandomResult(
        uint256 lotteryId
    ) external onlyLottery returns (uint32) {
        if (lotteryId != latestLotteryId)
            revert RandomNumberGenerator__ErrorWrongLottery();

        // Off-chain RNG already provided
        if (randomResult != 0) {
            return randomResult;
        }

        // Not enough blocks have passed for fallback
        if (block.number <= requestBlock + fallbackDelay) {
            revert RandomNumberGenerator__ErrorWaitMoreBlocksForOffchainRNG();
        }

        // Resolve with fallback
        uint256 fallbackRand = uint256(
            keccak256(
                abi.encodePacked(
                    blockhash(block.number - 1),
                    block.prevrandao,
                    lotteryId
                )
            )
        );
        randomResult = uint32(1000000 + (fallbackRand % 1000000));

        emit RandomNumberFulfilled(lotteryId, fallbackRand, false);
        return randomResult;
    }

    /**
     * @notice Admin can withdraw ERC20 tokens accidentally sent here
     */
    function withdrawTokens(
        address _tokenAddress,
        address to,
        uint256 _tokenAmount
    ) external onlyOwner {
        IERC20(_tokenAddress).safeTransfer(to, _tokenAmount);
    }

    /**
     * @notice Admin can withdraw ETN (native currency) accidentally sent here
     */
    function withdrawETN(address to, uint256 _amount) external onlyOwner {
        (bool ok, ) = payable(to).call{value: _amount}("");
        if (ok) emit RandomNumberWithdrawETN(to, _amount);
    }

    /// @notice Accepts ETN deposits (if someone sends accidentally)
    receive() external payable {}
}
