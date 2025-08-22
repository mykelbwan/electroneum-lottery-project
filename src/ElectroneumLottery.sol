// SPDX-License-Identifier: MIT
pragma solidity ^0.8.4;
pragma abicoder v2;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IRandomNumberGenerator} from "./interfaces/IRandomNumberGenerator.sol";
import {IElectroneumLottery} from "./interfaces/IElectroneumLottery.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IERC20} from "@openzeppelin/contracts/interfaces/IERC20.sol";

error Lottery__ErrorNotOwnerOrInjector();
error Lottery__ErrorNotOperator();
error Lottery__ErrorContractNotAllowed();
error Lottery__ErrorProxyContractNotAllowed();
error Lottery__ErrorOutSideOfRange();
error Lottery__ErrorNoTicketSpecified();
error Lottery__ErrorTooManyTickets();
error Lottery__ErrorLotteryIsNotOpen();
error Lottery__ErrorLotteryIsOver();
error Lottery__ErrorNotSameLength();
error Lottery__ErrorLengthMustBeGreaterThanZero();
error Lottery__ErrorLotteryNotClaimable();
error Lottery__ErrorBracketOutOfRange();
error Lottery__ErrorTicketIdTooHigh();
error Lottery__ErrorTicketTooLow();
error Lottery__ErrorNotTheOwner();
error Lottery__ErrorNoPrizeForThisBracket();
error Lottery__ErrorLotteryISNotClosed();
error Lottery__ErrorNumbersNotDrawn();
error Lottery__ErrorNotTimeToStartLottery();
error Lottery__ErrorLotteryLengthOutOfRange();
error Lottery__ErrorOutsideOfLimit();
error Lottery__ErrorDiscountDivisorTooLow();
error Lottery__ErrorTreasuryFeeTooHigh();
error Lottery__ErrorRewardsMustEqual10000();
error Lottery__ErrorMaxPriceMustBeGreaterThanMinPrice();
error Lottery__ErrorMustBeGreaterThanZero();
error Lottery__ErrorCannotBeZeroAddress();
error Lottery__ErrorNumberOfTicketsMustBeGreaterThanZero();
error Lottery__ErrorMustBeGreaterThanMIN_DISCOUNT_DIVISOR();

/** @title Electroneum Lottery.
 * @notice It is a contract for a lottery system using
 * randomness provided externally.
 */
contract ElectroneumLottery is ReentrancyGuard, IElectroneumLottery, Ownable {
    using SafeERC20 for IERC20;

    address private injectorAddress;
    address private operatorAddress;
    address private treasuryAddress;

    uint256 private currentLotteryId;
    uint256 private currentTicketId;

    uint256 private maxNumberTicketsPerBuyOrClaim = 100;

    uint256 private maxPriceTicketInEtn = 80750 ether;
    uint256 private minPriceTicketInEtn = 500 ether;

    uint256 private pendingInjectionNextLottery;

    uint256 private constant MIN_DISCOUNT_DIVISOR = 300;
    uint256 private constant MIN_LENGTH_LOTTERY = 4 hours - 5 minutes; // 4 hours
    uint256 private constant MAX_LENGTH_LOTTERY = 4 days + 5 minutes; // 4 days
    uint256 private constant MAX_TREASURY_FEE = 3000; // 30%

    IRandomNumberGenerator private randomGenerator;

    enum Status {
        Pending,
        Open,
        Close,
        Claimable
    }

    struct Lottery {
        Status status;
        uint256 startTime;
        uint256 endTime;
        uint256 priceTicketInEtn;
        uint256 discountDivisor;
        uint256[6] rewardsBreakdown; // 0: 1 matching number // 5: 6 matching numbers
        uint256 treasuryFee; // 500: 5% // 200: 2% // 50: 0.5%
        uint256[6] etnPerBracket;
        uint256[6] countWinnersPerBracket;
        uint256 firstTicketId;
        uint256 firstTicketIdNextLottery;
        uint256 amountCollectedInEtn;
        uint32 finalNumber;
    }

    struct Ticket {
        uint32 number;
        address owner;
    }

    // Mapping are cheaper than arrays
    mapping(uint256 => Lottery) private _lotteries;
    mapping(uint256 => Ticket) private _tickets;

    // Bracket calculator is used for verifying claims for ticket prizes
    mapping(uint32 => uint32) private _bracketCalculator;

    // Keeps track of number of ticket per unique combination for each lotteryId
    mapping(uint256 => mapping(uint32 => uint256))
        private _numberTicketsPerLotteryId;

    // Keep track of user ticket ids for a given lotteryId
    mapping(address => mapping(uint256 => uint256[]))
        private _userTicketIdsPerLotteryId;

    modifier notContract() {
        _contract();
        _proxyContract();
        _;
    }

    modifier onlyOperator() {
        _onlyOperator();
        _;
    }

    modifier onlyOwnerOrInjector() {
        _onlyOwnerOrInjector();
        _;
    }

    function _contract() internal view {
        if (_isContract(msg.sender)) revert Lottery__ErrorContractNotAllowed();
    }

    function _proxyContract() internal view {
        if (msg.sender == tx.origin)
            revert Lottery__ErrorProxyContractNotAllowed();
    }

    function _onlyOperator() internal view {
        if (msg.sender != operatorAddress) revert Lottery__ErrorNotOperator();
    }

    function _onlyOwnerOrInjector() internal view {
        if ((msg.sender != owner()) || (msg.sender != injectorAddress))
            revert Lottery__ErrorNotOwnerOrInjector();
    }

    event AdminTokenRecovery(address token, uint256 amount);
    event LotteryClose(
        uint256 indexed lotteryId,
        uint256 firstTicketIdNextLottery
    );
    event LotteryInjection(uint256 indexed lotteryId, uint256 injectedAmount);
    event LotteryOpen(
        uint256 indexed lotteryId,
        uint256 startTime,
        uint256 endTime,
        uint256 priceTicketInEtn,
        uint256 firstTicketId,
        uint256 injectedAmount
    );
    event LotteryNumberDrawn(
        uint256 indexed lotteryId,
        uint256 finalNumber,
        uint256 countWinningTickets
    );
    event NewOperatorAndTreasuryAndInjectorAddresses(
        address operator,
        address treasury,
        address injector
    );
    event NewRandomGenerator(address indexed randomGenerator);
    event TicketsPurchase(
        address indexed buyer,
        uint256 indexed lotteryId,
        uint256 numberTickets
    );
    event TicketsClaim(
        address indexed claimer,
        uint256 amount,
        uint256 indexed lotteryId,
        uint256 numberTickets
    );

    constructor(address _randomGeneratorAddress) Ownable(msg.sender) {
        randomGenerator = IRandomNumberGenerator(_randomGeneratorAddress);

        // Initializes a mapping
        _bracketCalculator[0] = 1;
        _bracketCalculator[1] = 11;
        _bracketCalculator[2] = 111;
        _bracketCalculator[3] = 1111;
        _bracketCalculator[4] = 11111;
        _bracketCalculator[5] = 111111;
    }

    /**
     * @notice Buy tickets for the current lottery
     * @param _lotteryId: lotteryId
     * @param _ticketNumbers: array of ticket numbers between 1,000,000 and 1,999,999
     * @dev Callable by users
     */
    function buyTickets(
        uint256 _lotteryId,
        uint32[] calldata _ticketNumbers
    ) external payable override notContract nonReentrant {
        if (_ticketNumbers.length == 0)
            revert Lottery__ErrorNoTicketSpecified();

        if (_ticketNumbers.length >= maxNumberTicketsPerBuyOrClaim)
            revert Lottery__ErrorTooManyTickets();

        if (_lotteries[_lotteryId].status != Status.Open)
            revert Lottery__ErrorLotteryIsNotOpen();

        if (block.timestamp > _lotteries[_lotteryId].endTime)
            revert Lottery__ErrorLotteryIsOver();

        // Calculate number of ETN to this contract
        uint256 amountEtnToTransfer = _calculateTotalPriceForBulkTickets(
            _lotteries[_lotteryId].discountDivisor,
            _lotteries[_lotteryId].priceTicketInEtn,
            _ticketNumbers.length
        );

        // Transfer native tokens to this contract
        (bool ok, ) = payable(address(this)).call{value: amountEtnToTransfer}(
            ""
        );
        if (ok) {
            // Increment the total amount collected for the lottery round
            _lotteries[_lotteryId].amountCollectedInEtn += amountEtnToTransfer;

            for (uint256 i = 0; i < _ticketNumbers.length; i++) {
                uint32 thisTicketNumber = _ticketNumbers[i];

                if (
                    (thisTicketNumber < 1000000) || (thisTicketNumber > 1999999)
                ) revert Lottery__ErrorOutSideOfRange();

                _numberTicketsPerLotteryId[_lotteryId][
                    1 + (thisTicketNumber % 10)
                ]++;
                _numberTicketsPerLotteryId[_lotteryId][
                    11 + (thisTicketNumber % 100)
                ]++;
                _numberTicketsPerLotteryId[_lotteryId][
                    111 + (thisTicketNumber % 1000)
                ]++;
                _numberTicketsPerLotteryId[_lotteryId][
                    1111 + (thisTicketNumber % 10000)
                ]++;
                _numberTicketsPerLotteryId[_lotteryId][
                    11111 + (thisTicketNumber % 100000)
                ]++;
                _numberTicketsPerLotteryId[_lotteryId][
                    111111 + (thisTicketNumber % 1000000)
                ]++;

                _userTicketIdsPerLotteryId[msg.sender][_lotteryId].push(
                    currentTicketId
                );

                _tickets[currentTicketId] = Ticket({
                    number: thisTicketNumber,
                    owner: msg.sender
                });

                // Increase lottery ticket number
                currentTicketId++;
            }

            emit TicketsPurchase(msg.sender, _lotteryId, _ticketNumbers.length);
        }
    }

    /**
     * @notice Claim a set of winning tickets for a lottery
     * @param _lotteryId: lottery id
     * @param _ticketIds: array of ticket ids
     * @param _brackets: array of brackets for the ticket ids
     * @dev Callable by users only, not contract!
     */
    function claimTickets(
        uint256 _lotteryId,
        uint256[] calldata _ticketIds,
        uint32[] calldata _brackets
    ) external override notContract nonReentrant {
        if (_ticketIds.length != _brackets.length)
            revert Lottery__ErrorNotSameLength();

        if (_ticketIds.length == 0)
            revert Lottery__ErrorLengthMustBeGreaterThanZero();

        if (_ticketIds.length >= maxNumberTicketsPerBuyOrClaim)
            revert Lottery__ErrorTooManyTickets();

        if (_lotteries[_lotteryId].status != Status.Claimable)
            revert Lottery__ErrorLotteryNotClaimable();

        // Initializes the reward In Etn To Transfer
        uint256 rewardInEtnToTransfer;

        for (uint256 i = 0; i < _ticketIds.length; i++) {
            // Must be between 0 and 5
            if (_brackets[i] > 6) revert Lottery__ErrorBracketOutOfRange();

            uint256 thisTicketId = _ticketIds[i];

            if (_lotteries[_lotteryId].firstTicketIdNextLottery < thisTicketId)
                revert Lottery__ErrorTicketIdTooHigh();

            if (_lotteries[_lotteryId].firstTicketId >= thisTicketId)
                revert Lottery__ErrorTicketTooLow();

            if (msg.sender != _tickets[thisTicketId].owner)
                revert Lottery__ErrorNotTheOwner();

            // Update the lottery ticket owner to 0x address
            _tickets[thisTicketId].owner = address(0);

            uint256 rewardForTicketId = _calculateRewardsForTicketId(
                _lotteryId,
                thisTicketId,
                _brackets[i]
            );

            // Check user is claiming the correct bracket
            if (rewardForTicketId == 0)
                revert Lottery__ErrorNoPrizeForThisBracket();

            if (_brackets[i] != 5) {
                require(
                    _calculateRewardsForTicketId(
                        _lotteryId,
                        thisTicketId,
                        _brackets[i] + 1
                    ) == 0,
                    "Bracket must be higher"
                );
            }

            // Increment the reward to transfer
            rewardInEtnToTransfer += rewardForTicketId;
        }

        // Transfer money to msg.sender
        (bool ok, ) = payable(msg.sender).call{value: rewardInEtnToTransfer}(
            ""
        );
        //cakeToken.safeTransfer(msg.sender, rewardInEtnToTransfer);
        if (ok) {
            emit TicketsClaim(
                msg.sender,
                rewardInEtnToTransfer,
                _lotteryId,
                _ticketIds.length
            );
        }
    }

    /**
     * @notice Close lottery
     * @param _lotteryId: lottery id
     * @dev Callable by operator
     */
    function closeLottery(
        uint256 _lotteryId
    ) external override onlyOperator nonReentrant {
        if (_lotteries[_lotteryId].status != Status.Open)
            revert Lottery__ErrorLotteryIsNotOpen();

        if (block.timestamp < _lotteries[_lotteryId].endTime)
            revert Lottery__ErrorLotteryIsOver();

        _lotteries[_lotteryId].firstTicketIdNextLottery = currentTicketId;

        // Request a random number from the generator based on a seed
        randomGenerator.getRandomNumber(
            uint256(keccak256(abi.encodePacked(_lotteryId, currentTicketId)))
        );

        _lotteries[_lotteryId].status = Status.Close;

        emit LotteryClose(_lotteryId, currentTicketId);
    }

    /**
     * @notice Draw the final number, calculate reward in ETN per group, and make lottery claimable
     * @param _lotteryId: lottery id
     * @param _autoInjection: reinjects funds into next lottery (vs. withdrawing all)
     * @dev Callable by operator
     */
    function drawFinalNumberAndMakeLotteryClaimable(
        uint256 _lotteryId,
        bool _autoInjection
    ) external override onlyOperator nonReentrant {
        if (_lotteries[_lotteryId].status != Status.Close)
            revert Lottery__ErrorLotteryISNotClosed();

        if (_lotteryId != randomGenerator.viewLatestLotteryId())
            revert Lottery__ErrorNumbersNotDrawn();

        // Calculate the finalNumber based on the randomResult generated
        uint32 finalNumber = randomGenerator.getOrResolveRandomResult(
            _lotteryId
        );

        // Initialize a number to count addresses in the previous bracket
        uint256 numberAddressesInPreviousBracket;

        // Calculate the amount to share post-treasury fee
        uint256 amountToShareToWinners = (
            ((_lotteries[_lotteryId].amountCollectedInEtn) *
                (10000 - _lotteries[_lotteryId].treasuryFee))
        ) / 10000;

        // Initializes the amount to withdraw to treasury
        uint256 amountToWithdrawToTreasury;

        // Calculate prizes in ETN for each bracket by starting from the highest one
        for (uint32 i = 0; i < 6; i++) {
            uint32 j = 5 - i;
            uint32 transformedWinningNumber = _bracketCalculator[j] +
                (finalNumber % (uint32(10) ** (j + 1)));

            _lotteries[_lotteryId].countWinnersPerBracket[j] =
                _numberTicketsPerLotteryId[_lotteryId][
                    transformedWinningNumber
                ] -
                numberAddressesInPreviousBracket;

            // A. If number of users for this _bracket number is superior to 0
            if (
                (_numberTicketsPerLotteryId[_lotteryId][
                    transformedWinningNumber
                ] - numberAddressesInPreviousBracket) != 0
            ) {
                // B. If rewards at this bracket are > 0, calculate, else, report the numberAddresses from previous bracket
                if (_lotteries[_lotteryId].rewardsBreakdown[j] != 0) {
                    _lotteries[_lotteryId].etnPerBracket[j] =
                        ((_lotteries[_lotteryId].rewardsBreakdown[j] *
                            amountToShareToWinners) /
                            (_numberTicketsPerLotteryId[_lotteryId][
                                transformedWinningNumber
                            ] - numberAddressesInPreviousBracket)) /
                        10000;

                    // Update numberAddressesInPreviousBracket
                    numberAddressesInPreviousBracket = _numberTicketsPerLotteryId[
                        _lotteryId
                    ][transformedWinningNumber];
                }
                // A. No ETN to distribute, they are added to the amount to withdraw to treasury address
            } else {
                _lotteries[_lotteryId].etnPerBracket[j] = 0;

                amountToWithdrawToTreasury +=
                    (_lotteries[_lotteryId].rewardsBreakdown[j] *
                        amountToShareToWinners) /
                    10000;
            }
        }

        // Update internal statuses for lottery
        _lotteries[_lotteryId].finalNumber = finalNumber;
        _lotteries[_lotteryId].status = Status.Claimable;

        if (_autoInjection) {
            pendingInjectionNextLottery = amountToWithdrawToTreasury;
            amountToWithdrawToTreasury = 0;
        }

        amountToWithdrawToTreasury += (_lotteries[_lotteryId]
            .amountCollectedInEtn - amountToShareToWinners);

        // Transfer ETN to treasury address
        (bool ok, ) = payable(treasuryAddress).call{
            value: amountToWithdrawToTreasury
        }("");
        //  cakeToken.safeTransfer(treasuryAddress, amountToWithdrawToTreasury);
        if (ok) {
            emit LotteryNumberDrawn(
                currentLotteryId,
                finalNumber,
                numberAddressesInPreviousBracket
            );
        }
    }

    /**
     * @notice Change the random number generator contract
     * @dev Can only be done when the current lottery is in a claimable state
     *      (i.e., no active lottery round depending on randomness).
     *
     * Steps:
     *  - Verifies the new RNG contract implements the required interface
     *  - Requests a randomness seed to initialize the new RNG
     *  - Updates the stored RNG reference for future rounds
     *
     * Callable only by the contract owner.
     *
     * @param _randomGeneratorAddress The address of the new RNG contract
     */
    function changeRandomGenerator(
        address _randomGeneratorAddress
    ) external onlyOwner {
        // Ensure we are not mid-lottery when swapping RNG

        if (
            (currentLotteryId != 0) ||
            (_lotteries[currentLotteryId].status != Status.Claimable)
        ) revert Lottery__ErrorLotteryNotClaimable();

        // Request a randomness seed from the new RNG contract
        IRandomNumberGenerator(_randomGeneratorAddress).getRandomNumber(
            uint256(
                keccak256(abi.encodePacked(currentLotteryId, currentTicketId))
            )
        );

        // Sanity check: verify contract implements viewRandomResult()
        IRandomNumberGenerator(_randomGeneratorAddress).viewRandomResult();

        // Update the RNG reference
        randomGenerator = IRandomNumberGenerator(_randomGeneratorAddress);

        emit NewRandomGenerator(_randomGeneratorAddress);
    }

    /**
     * @notice Inject funds
     * @param _lotteryId: lottery id
     * @param _amount: amount to inject in ETN token
     * @dev Callable by owner or injector address
     */
    function injectFunds(
        uint256 _lotteryId,
        uint256 _amount
    ) external payable override onlyOwnerOrInjector {
        if (_lotteries[_lotteryId].status != Status.Open)
            revert Lottery__ErrorLotteryIsNotOpen();

        (bool ok, ) = payable(address(this)).call{value: _amount}("");
        if (ok) {
            _lotteries[_lotteryId].amountCollectedInEtn += _amount;

            emit LotteryInjection(_lotteryId, _amount);
        }
    }

    /**
     * @notice Start the lottery
     * @dev Callable by operator
     * @param _endTime: endTime of the lottery
     * @param _priceTicketInEtn: price of a ticket in ETN
     * @param _discountDivisor: the divisor to calculate the discount magnitude for bulks
     * @param _rewardsBreakdown: breakdown of rewards per bracket (must sum to 10,000)
     * @param _treasuryFee: treasury fee (10,000 = 100%, 100 = 1%)
     */
    function startLottery(
        uint256 _endTime,
        uint256 _priceTicketInEtn,
        uint256 _discountDivisor,
        uint256[6] calldata _rewardsBreakdown,
        uint256 _treasuryFee
    ) external override onlyOperator {
        if (
            (currentLotteryId != 0) ||
            (_lotteries[currentLotteryId].status != Status.Claimable)
        ) revert Lottery__ErrorNotTimeToStartLottery();

        if (
            ((_endTime - block.timestamp) < MIN_LENGTH_LOTTERY) &&
            ((_endTime - block.timestamp) > MAX_LENGTH_LOTTERY)
        ) revert Lottery__ErrorLotteryLengthOutOfRange();

        if (
            (_priceTicketInEtn <= minPriceTicketInEtn) &&
            (_priceTicketInEtn >= maxPriceTicketInEtn)
        ) revert Lottery__ErrorOutsideOfLimit();

        if (_discountDivisor <= MIN_DISCOUNT_DIVISOR)
            revert Lottery__ErrorDiscountDivisorTooLow();

        if (_treasuryFee >= MAX_TREASURY_FEE)
            revert Lottery__ErrorTreasuryFeeTooHigh();

        if (
            (_rewardsBreakdown[0] +
                _rewardsBreakdown[1] +
                _rewardsBreakdown[2] +
                _rewardsBreakdown[3] +
                _rewardsBreakdown[4] +
                _rewardsBreakdown[5]) != 10000
        ) revert Lottery__ErrorRewardsMustEqual10000();

        currentLotteryId++;

        _lotteries[currentLotteryId] = Lottery({
            status: Status.Open,
            startTime: block.timestamp,
            endTime: _endTime,
            priceTicketInEtn: _priceTicketInEtn,
            discountDivisor: _discountDivisor,
            rewardsBreakdown: _rewardsBreakdown,
            treasuryFee: _treasuryFee,
            etnPerBracket: [
                uint256(0),
                uint256(0),
                uint256(0),
                uint256(0),
                uint256(0),
                uint256(0)
            ],
            countWinnersPerBracket: [
                uint256(0),
                uint256(0),
                uint256(0),
                uint256(0),
                uint256(0),
                uint256(0)
            ],
            firstTicketId: currentTicketId,
            firstTicketIdNextLottery: currentTicketId,
            amountCollectedInEtn: pendingInjectionNextLottery,
            finalNumber: 0
        });

        emit LotteryOpen(
            currentLotteryId,
            block.timestamp,
            _endTime,
            _priceTicketInEtn,
            currentTicketId,
            pendingInjectionNextLottery
        );

        pendingInjectionNextLottery = 0;
    }

    /**
     * @notice Set Etn price ticket upper/lower limit
     * @dev Only callable by owner
     * @param _minPriceTicketInEtn: minimum price of a ticket in ETN
     * @param _maxPriceTicketInEtn: maximum price of a ticket in ETN
     */
    function setMinAndMaxTicketPriceInEtn(
        uint256 _minPriceTicketInEtn,
        uint256 _maxPriceTicketInEtn
    ) external onlyOwner {
        if (_minPriceTicketInEtn >= _maxPriceTicketInEtn)
            revert Lottery__ErrorMaxPriceMustBeGreaterThanMinPrice();

        minPriceTicketInEtn = _minPriceTicketInEtn;
        maxPriceTicketInEtn = _maxPriceTicketInEtn;
    }

    /**
     * @notice Set max number of tickets
     * @dev Only callable by owner
     */
    function setMaxNumberTicketsPerBuy(
        uint256 _maxNumberTicketsPerBuy
    ) external onlyOwner {
        if (_maxNumberTicketsPerBuy == 0)
            revert Lottery__ErrorMustBeGreaterThanZero();
        maxNumberTicketsPerBuyOrClaim = _maxNumberTicketsPerBuy;
    }

    /**
     * @notice Set operator, treasury, and injector addresses
     * @dev Only callable by owner
     * @param _operatorAddress: address of the operator
     * @param _treasuryAddress: address of the treasury
     * @param _injectorAddress: address of the injector
     */
    function setOperatorAndTreasuryAndInjectorAddresses(
        address _operatorAddress,
        address _treasuryAddress,
        address _injectorAddress
    ) external onlyOwner {
        if (_operatorAddress == address(0))
            revert Lottery__ErrorCannotBeZeroAddress();

        if (_treasuryAddress == address(0))
            revert Lottery__ErrorCannotBeZeroAddress();

        if (_injectorAddress == address(0))
            revert Lottery__ErrorCannotBeZeroAddress();

        operatorAddress = _operatorAddress;
        treasuryAddress = _treasuryAddress;
        injectorAddress = _injectorAddress;

        emit NewOperatorAndTreasuryAndInjectorAddresses(
            _operatorAddress,
            _treasuryAddress,
            _injectorAddress
        );
    }

    /**
     * @notice Calculate price of a set of tickets
     * @param _discountDivisor: divisor for the discount
     * @param _priceTicket price of a ticket (in ETN)
     * @param _numberTickets number of tickets to buy
     */
    function calculateTotalPriceForBulkTickets(
        uint256 _discountDivisor,
        uint256 _priceTicket,
        uint256 _numberTickets
    ) external pure returns (uint256) {
        if (_discountDivisor <= MIN_DISCOUNT_DIVISOR)
            revert Lottery__ErrorMustBeGreaterThanMIN_DISCOUNT_DIVISOR();

        if (_numberTickets == 0)
            revert Lottery__ErrorNumberOfTicketsMustBeGreaterThanZero();
        return
            _calculateTotalPriceForBulkTickets(
                _discountDivisor,
                _priceTicket,
                _numberTickets
            );
    }

    /**
     * @notice View current lottery id
     */
    function viewCurrentLotteryId() external view override returns (uint256) {
        return currentLotteryId;
    }

    /**
     * @notice View lottery information
     * @param _lotteryId: lottery id
     */
    function viewLottery(
        uint256 _lotteryId
    ) external view returns (Lottery memory) {
        return _lotteries[_lotteryId];
    }

    /**
     * @notice View ticker statuses and numbers for an array of ticket ids
     * @param _ticketIds: array of _ticketId
     */
    function viewNumbersAndStatusesForTicketIds(
        uint256[] calldata _ticketIds
    ) external view returns (uint32[] memory, bool[] memory) {
        uint256 length = _ticketIds.length;
        uint32[] memory ticketNumbers = new uint32[](length);
        bool[] memory ticketStatuses = new bool[](length);

        for (uint256 i = 0; i < length; i++) {
            ticketNumbers[i] = _tickets[_ticketIds[i]].number;
            if (_tickets[_ticketIds[i]].owner == address(0)) {
                ticketStatuses[i] = true;
            } else {
                ticketStatuses[i] = false;
            }
        }

        return (ticketNumbers, ticketStatuses);
    }

    /**
     * @notice View rewards for a given ticket, providing a bracket, and lottery id
     * @dev Computations are mostly offchain. This is used to verify a ticket!
     * @param _lotteryId: lottery id
     * @param _ticketId: ticket id
     * @param _bracket: bracket for the ticketId to verify the claim and calculate rewards
     */
    function viewRewardsForTicketId(
        uint256 _lotteryId,
        uint256 _ticketId,
        uint32 _bracket
    ) external view returns (uint256) {
        // Check lottery is in claimable status
        if (_lotteries[_lotteryId].status != Status.Claimable) {
            return 0;
        }

        // Check ticketId is within range
        if (
            (_lotteries[_lotteryId].firstTicketIdNextLottery < _ticketId) &&
            (_lotteries[_lotteryId].firstTicketId >= _ticketId)
        ) {
            return 0;
        }

        return _calculateRewardsForTicketId(_lotteryId, _ticketId, _bracket);
    }

    /**
     * @notice View user ticket ids, numbers, and statuses of user for a given lottery
     * @param _user: user address
     * @param _lotteryId: lottery id
     * @param _cursor: cursor to start where to retrieve the tickets
     * @param _size: the number of tickets to retrieve
     */
    function viewUserInfoForLotteryId(
        address _user,
        uint256 _lotteryId,
        uint256 _cursor,
        uint256 _size
    )
        external
        view
        override
        returns (uint256[] memory, uint32[] memory, bool[] memory, uint256)
    {
        uint256 length = _size;
        uint256 numberTicketsBoughtAtLotteryId = _userTicketIdsPerLotteryId[
            _user
        ][_lotteryId].length;

        if (length > (numberTicketsBoughtAtLotteryId - _cursor)) {
            length = numberTicketsBoughtAtLotteryId - _cursor;
        }

        uint256[] memory lotteryTicketIds = new uint256[](length);
        uint32[] memory ticketNumbers = new uint32[](length);
        bool[] memory ticketStatuses = new bool[](length);

        for (uint256 i = 0; i < length; i++) {
            lotteryTicketIds[i] = _userTicketIdsPerLotteryId[_user][_lotteryId][
                i + _cursor
            ];
            ticketNumbers[i] = _tickets[lotteryTicketIds[i]].number;

            // True = ticket claimed
            if (_tickets[lotteryTicketIds[i]].owner == address(0)) {
                ticketStatuses[i] = true;
            } else {
                // ticket not claimed (includes the ones that cannot be claimed)
                ticketStatuses[i] = false;
            }
        }

        return (
            lotteryTicketIds,
            ticketNumbers,
            ticketStatuses,
            _cursor + length
        );
    }

    /**
     * @notice Calculate rewards for a given ticket
     * @param _lotteryId: lottery id
     * @param _ticketId: ticket id
     * @param _bracket: bracket for the ticketId to verify the claim and calculate rewards
     */
    function _calculateRewardsForTicketId(
        uint256 _lotteryId,
        uint256 _ticketId,
        uint32 _bracket
    ) internal view returns (uint256) {
        // Retrieve the winning number combination
        uint32 winningTicketNumber = _lotteries[_lotteryId].finalNumber;

        // Retrieve the user number combination from the ticketId
        uint32 userNumber = _tickets[_ticketId].number;

        // Apply transformation to verify the claim provided by the user is true
        uint32 transformedWinningNumber = _bracketCalculator[_bracket] +
            (winningTicketNumber % (uint32(10) ** (_bracket + 1)));

        uint32 transformedUserNumber = _bracketCalculator[_bracket] +
            (userNumber % (uint32(10) ** (_bracket + 1)));

        // Confirm that the two transformed numbers are the same, if not throw
        if (transformedWinningNumber == transformedUserNumber) {
            return _lotteries[_lotteryId].etnPerBracket[_bracket];
        } else {
            return 0;
        }
    }

    /**
     * @notice Calculate final price for bulk of tickets
     * @param _discountDivisor: divisor for the discount (the smaller it is, the greater the discount is)
     * @param _priceTicket: price of a ticket
     * @param _numberTickets: number of tickets purchased
     */
    function _calculateTotalPriceForBulkTickets(
        uint256 _discountDivisor,
        uint256 _priceTicket,
        uint256 _numberTickets
    ) internal pure returns (uint256) {
        return
            (_priceTicket *
                _numberTickets *
                (_discountDivisor + 1 - _numberTickets)) / _discountDivisor;
    }

    function transferErc20(
        address _tokenAddress,
        address _to,
        uint256 amount
    ) external onlyOwner {
        IERC20(_tokenAddress).safeTransfer(_to, amount);
    }

    /**
     * @notice Check if an address is a contract
     */
    function _isContract(address _addr) internal view returns (bool) {
        uint256 size;
        assembly {
            size := extcodesize(_addr)
        }
        return size > 0;
    }

    receive() external payable {}
}
