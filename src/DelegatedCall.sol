// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @title Delegated Call
/// @author Uzair Baig
/// @notice A minimal, correct demonstration of Solidity's `delegatecall`.
/// @dev Two contracts live in this file:
///
///      - {CounterLogic} holds the *code* (the logic).
///      - {DelegatedCaller} holds the *state* and borrows that code with
///        `delegatecall`.
///
///      When `DelegatedCaller` delegatecalls `CounterLogic`, the logic's code
///      runs **in the caller's context**:
///
///      - Storage reads/writes hit `DelegatedCaller`'s storage, never the
///        logic contract's storage. That is why the first storage slots of
///        both contracts MUST have an identical layout (see below).
///      - `msg.sender` and `msg.value` are preserved from the original call
///        to `DelegatedCaller` — they are NOT replaced by the caller's
///        address or by zero.
///      - `address(this)` is `DelegatedCaller`, so any ETH sent with the
///        call stays in `DelegatedCaller`, and events are emitted from it.
///
///      This is exactly how proxy contracts (e.g. UUPS/transparent proxies)
///      work. It is also why delegatecalling *untrusted* code is extremely
///      dangerous: the borrowed code can rewrite any of the caller's storage
///      slots — including `owner` and `logic` below — and can `selfdestruct`
///      or drain the caller. Only ever delegatecall code you fully trust.
///
///      Storage layout shared by both contracts (slots must match):
///
///      | Slot | Variable    | Type    |
///      | ---- | ----------- | ------- |
///      | 0    | number      | uint256 |
///      | 1    | lastCaller  | address |
///      | 2    | lastValue   | uint256 |
///
///      `DelegatedCaller` then adds its own variables after the shared slots
///      (slot 3: `owner`, slot 4: `logic`), which the logic code never
///      touches because it declares no variables beyond slot 2.

/// @notice The logic contract. Its code is meant to be executed through
///         `delegatecall`, so its functions operate on the *caller's*
///         storage when borrowed, and on its own storage only when called
///         directly.
// forge-lint: disable-next-line(locked-ether) -- payable by design: through delegatecall the ETH stays in the caller, which has withdraw()
contract CounterLogic {
    // ---------------------------------------------------------------------
    // Storage layout — MUST match the first slots of DelegatedCaller
    // ---------------------------------------------------------------------

    /// @notice Slot 0. The counter value.
    uint256 public number;

    /// @notice Slot 1. The `msg.sender` recorded by {recordPayment}.
    address public lastCaller;

    /// @notice Slot 2. The `msg.value` recorded by {recordPayment}.
    uint256 public lastValue;

    event NumberChanged(uint256 newNumber);
    event PaymentRecorded(address indexed caller, uint256 value);

    error ZeroAmount();

    /// @notice Increment the counter by one.
    /// @return newNumber The counter value after incrementing.
    function increment() external returns (uint256 newNumber) {
        number += 1;
        emit NumberChanged(number);
        return number;
    }

    /// @notice Increment the counter by a chosen amount.
    /// @dev Reverts with {ZeroAmount} for a zero amount, which the tests use
    ///      to prove that reverts bubble up faithfully through `delegatecall`.
    /// @param amount Amount to add. Must be greater than zero.
    /// @return newNumber The counter value after incrementing.
    function incrementBy(uint256 amount) external returns (uint256 newNumber) {
        if (amount == 0) revert ZeroAmount();
        number += amount;
        emit NumberChanged(number);
        return number;
    }

    /// @notice Set the counter to an exact value.
    /// @param newNumber The value to store.
    /// @return The value that was stored.
    function setNumber(uint256 newNumber) external returns (uint256) {
        number = newNumber;
        emit NumberChanged(number);
        return number;
    }

    /// @notice Record who called and how much ETH they sent.
    /// @dev Through `delegatecall`, `msg.sender`/`msg.value` are the original
    ///      caller's, and the ETH remains in the caller contract — this
    ///      function only writes the two values into storage.
    /// @return caller The recorded `msg.sender`.
    /// @return value The recorded `msg.value`.
    function recordPayment() external payable returns (address caller, uint256 value) {
        lastCaller = msg.sender;
        lastValue = msg.value;
        emit PaymentRecorded(msg.sender, msg.value);
        return (msg.sender, msg.value);
    }
}

/// @notice The caller contract. Holds the state, the ETH, and the pointer to
///         the logic contract whose code it borrows via `delegatecall`.
/// @dev `execute` is public — anyone may run the (trusted) logic against this
///      contract's state, just like anyone may call a counter. Only the owner
///      may change *which* logic contract is borrowed ({setLogic}) or withdraw
///      ETH ({withdraw}), because swapping in new logic means handing that
///      code full control over this contract's storage and balance.
contract DelegatedCaller {
    // ---------------------------------------------------------------------
    // Storage layout — slots 0-2 MUST match CounterLogic exactly
    // ---------------------------------------------------------------------

    /// @notice Slot 0. Mirrors `CounterLogic.number`.
    uint256 public number;

    /// @notice Slot 1. Mirrors `CounterLogic.lastCaller`.
    address public lastCaller;

    /// @notice Slot 2. Mirrors `CounterLogic.lastValue`.
    uint256 public lastValue;

    // ---------------------------------------------------------------------
    // Caller-only state (slots the logic code never touches)
    // ---------------------------------------------------------------------

    /// @notice Slot 3. Account allowed to set the logic and withdraw ETH.
    address public owner;

    /// @notice Slot 4. The logic contract borrowed by {execute}.
    address public logic;

    event LogicUpdated(address indexed previousLogic, address indexed newLogic);
    event Executed(address indexed caller, address indexed logic, bytes4 selector);
    event Withdrawn(address indexed to, uint256 amount);

    error NotOwner();
    error ZeroAddress();
    error NoLogicSet();
    error WithdrawFailed();

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    /// @param logic_ Initial logic contract. May be `address(0)` to deploy
    ///        first and wire the logic up later with {setLogic}; {execute}
    ///        reverts until a logic contract is set.
    constructor(address logic_) {
        owner = msg.sender;
        if (logic_ != address(0)) {
            logic = logic_;
            emit LogicUpdated(address(0), logic_);
        }
    }

    /// @notice Point this contract at a new logic contract. Owner only.
    /// @dev This is the most sensitive operation in the contract: the new
    ///      logic will run with full access to this contract's storage and
    ///      balance. Only ever set logic you have reviewed and trust, and
    ///      only logic whose storage layout matches slots 0-2 above.
    /// @param newLogic Address of the new logic contract. Cannot be zero.
    function setLogic(address newLogic) external onlyOwner {
        if (newLogic == address(0)) revert ZeroAddress();
        emit LogicUpdated(logic, newLogic);
        logic = newLogic;
    }

    /// @notice Execute logic-contract code against this contract's state.
    /// @dev Forwards `data` verbatim to the logic contract with
    ///      `delegatecall`, returns its return data verbatim, and bubbles up
    ///      its revert data verbatim — so callers see exactly what the logic
    ///      returned or why it reverted, including custom errors.
    /// @param data ABI-encoded call to a logic function, e.g.
    ///        `abi.encodeCall(CounterLogic.increment, ())`.
    /// @return returnData The logic function's raw return data, ready to be
    ///         `abi.decode`d by the caller.
    function execute(bytes calldata data) external payable returns (bytes memory returnData) {
        address currentLogic = logic;
        if (currentLogic == address(0)) revert NoLogicSet();

        // forge-lint: disable-next-line(controlled-delegatecall) -- the whole point of this contract; logic is owner-set and must be trusted
        (bool success, bytes memory result) = currentLogic.delegatecall(data);
        if (!success) {
            // Bubble the logic's revert data up unchanged.
            assembly {
                revert(add(result, 0x20), mload(result))
            }
        }

        // forge-lint: disable-next-line(reentrancy-events) -- log ordering only; no state depends on it
        emit Executed(msg.sender, currentLogic, _selectorOf(data));
        return result;
    }

    /// @notice Withdraw all ETH held by this contract to the owner.
    /// @dev ETH sent to payable logic functions through {execute} stays here
    ///      (delegatecall does not move value), so the owner needs a way out.
    function withdraw() external onlyOwner {
        uint256 amount = address(this).balance;
        (bool success,) = owner.call{ value: amount }("");
        if (!success) revert WithdrawFailed();
        // forge-lint: disable-next-line(reentrancy-events) -- balance already sent; log ordering only
        emit Withdrawn(owner, amount);
    }

    /// @dev Extracts the 4-byte function selector from calldata, or zero if
    ///      the calldata is shorter than a selector.
    function _selectorOf(bytes calldata data) internal pure returns (bytes4 selector) {
        if (data.length < 4) return bytes4(0);
        assembly {
            selector := calldataload(data.offset)
        }
    }
}
