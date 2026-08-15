// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/**
 * @title  ArbVault
 * @notice ETH yield vault — keeper borrows capital for cross-chain arb, repays principal + profit.
 * @custom:url https://multipools.trade
 */
contract ArbVault {

    string public constant name   = "MultiPools Arb Vault";
    string public constant symbol = "mpARB";

    address public owner;
    address public feeRecipient;

    uint256 public constant WITHDRAW_FEE_BPS     = 10;
    uint256 public constant MAX_BORROW_BPS        = 8000;
    uint256 public constant MAX_SINGLE_BORROW_BPS = 5000;
    uint256 public constant LOCK_PERIOD           = 3 days;

    mapping(address => uint256) public balanceOf;
    mapping(address => uint256) public depositedEth;
    mapping(address => uint256) public depositTimestamp;

    uint256 public totalSupply;
    uint256 public totalAssets;
    uint256 public outstandingLoan;
    uint256 public totalProfitEarned;
    uint256 public totalBorrowed;
    uint256 public totalFeeCollected;
    uint256 public totalDeposited;

    event Deposit     (address indexed user, uint256 ethIn,   uint256 shares,  uint256 sharePriceWei);
    event Withdraw    (address indexed user, uint256 shares,  uint256 ethOut,  uint256 fee, bool profitOnly);
    event Borrowed    (uint256 amount,       uint256 outstanding);
    event Repaid      (uint256 principal,    uint256 profit,  uint256 sharePriceWei);
    event OwnerChanged(address newOwner);

    constructor(address feeRecipient_) {
        owner        = msg.sender;
        feeRecipient = feeRecipient_;
    }

    modifier onlyOwner() {
        require(msg.sender == owner, "ArbVault: not owner");
        _;
    }

    function deposit() external payable {
        require(msg.value > 0, "ArbVault: zero ETH");
        uint256 shares;
        if (totalSupply == 0 || totalAssets == 0) {
            shares = msg.value;
        } else {
            shares = msg.value * totalSupply / totalAssets;
        }
        require(shares > 0, "ArbVault: zero shares");
        balanceOf[msg.sender]      += shares;
        depositedEth[msg.sender]   += msg.value;
        depositTimestamp[msg.sender] = block.timestamp;
        totalSupply                += shares;
        totalAssets                += msg.value;
        totalDeposited             += msg.value;
        emit Deposit(msg.sender, msg.value, shares, sharePrice());
    }

    function borrow(uint256 amount) external onlyOwner {
        require(amount > 0, "ArbVault: zero amount");
        require(amount <= totalAssets * MAX_SINGLE_BORROW_BPS / 10_000, "ArbVault: exceeds single borrow limit");
        require(outstandingLoan + amount <= totalAssets * MAX_BORROW_BPS / 10_000, "ArbVault: exceeds total borrow limit");
        require(address(this).balance >= amount, "ArbVault: insufficient balance");
        outstandingLoan += amount;
        totalBorrowed   += amount;
        payable(owner).transfer(amount);
        emit Borrowed(amount, outstandingLoan);
    }

    function repay(uint256 principal) external payable onlyOwner {
        require(principal <= outstandingLoan, "ArbVault: excess principal");
        uint256 profit = msg.value > principal ? msg.value - principal : 0;
        outstandingLoan   -= principal;
        totalAssets       += profit;
        totalProfitEarned += profit;
        emit Repaid(principal, profit, sharePrice());
    }

    function sharePrice() public view returns (uint256) {
        if (totalSupply == 0) return 1e18;
        return totalAssets * 1e18 / totalSupply;
    }

    function withdrawProfit() external {
        require(
            block.timestamp >= depositTimestamp[msg.sender] + LOCK_PERIOD,
            "ArbVault: 3-day lock active"
        );
        uint256 shares    = balanceOf[msg.sender];
        require(shares > 0, "ArbVault: no shares");
        uint256 ethValue  = shares * totalAssets / totalSupply;
        uint256 cost      = depositedEth[msg.sender];
        uint256 profit    = ethValue > cost ? ethValue - cost : 0;
        require(profit > 0, "ArbVault: no profit");

        uint256 fee    = profit * WITHDRAW_FEE_BPS / 10_000;
        uint256 ethOut = profit - fee;

        totalAssets       -= profit;
        totalFeeCollected += fee;
        depositedEth[msg.sender] = ethValue - profit;

        require(address(this).balance >= profit, "ArbVault: funds deployed in arb, try later");
        if (fee > 0) payable(feeRecipient).transfer(fee);
        payable(msg.sender).transfer(ethOut);
        emit Withdraw(msg.sender, 0, ethOut, fee, true);
    }

    function withdraw(uint256 sharesToBurn) external {
        require(
            block.timestamp >= depositTimestamp[msg.sender] + LOCK_PERIOD,
            "ArbVault: 3-day lock active"
        );
        require(sharesToBurn > 0,                        "ArbVault: zero shares");
        require(balanceOf[msg.sender] >= sharesToBurn,   "ArbVault: insufficient shares");
        require(totalSupply > 0,                         "ArbVault: no supply");

        uint256 ethAmount = sharesToBurn * totalAssets / totalSupply;
        uint256 fee       = ethAmount * WITHDRAW_FEE_BPS / 10_000;
        uint256 ethOut    = ethAmount - fee;

        require(address(this).balance >= ethAmount, "ArbVault: funds deployed in arb, try later");

        uint256 costReduction = depositedEth[msg.sender] * sharesToBurn / balanceOf[msg.sender];
        balanceOf[msg.sender]    -= sharesToBurn;
        depositedEth[msg.sender] -= costReduction;
        totalSupply              -= sharesToBurn;
        totalAssets              -= ethAmount;
        totalFeeCollected        += fee;

        if (fee > 0) payable(feeRecipient).transfer(fee);
        payable(msg.sender).transfer(ethOut);
        emit Withdraw(msg.sender, sharesToBurn, ethOut, fee, false);
    }

    function setOwner(address newOwner) external onlyOwner {
        require(newOwner != address(0), "ArbVault: zero addr");
        owner = newOwner;
        emit OwnerChanged(newOwner);
    }

    function setFeeRecipient(address recipient) external onlyOwner {
        require(recipient != address(0), "ArbVault: zero addr");
        feeRecipient = recipient;
    }

    receive()  external payable { revert("Use deposit()"); }
    fallback() external payable { revert("Use deposit()"); }
}
