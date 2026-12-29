// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import { CounterLogic, DelegatedCaller } from "../src/DelegatedCall.sol";

/// @dev Minimal subset of Foundry's cheatcode interface, declared locally so
///      this project has zero external dependencies.
interface Vm {
    function prank(address msgSender) external;
    function deal(address account, uint256 newBalance) external;
    function expectRevert() external;
    function expectRevert(bytes4 revertData) external;
}

/// @title DelegatedCallTest
/// @notice Tests proving how `delegatecall` behaves: the logic's code runs
///         against the caller's storage, `msg.sender`/`msg.value` are
///         preserved, return data and reverts bubble up faithfully, and only
///         the owner can swap the logic.
contract DelegatedCallTest {
    Vm internal constant vm = Vm(0x7109709ECfa91a80626fF3989D68f67F5b1DD12D);

    CounterLogic internal logic;
    DelegatedCaller internal caller;

    address internal alice = address(0xA11CE);
    address internal bob = address(0xB0B);

    function setUp() public {
        logic = new CounterLogic();
        caller = new DelegatedCaller(address(logic));
    }

    // ---------------------------------------------------------------------
    // Helpers
    // ---------------------------------------------------------------------

    function _assertEq(uint256 a, uint256 b, string memory message) internal pure {
        require(a == b, message);
    }

    function _assertEq(address a, address b, string memory message) internal pure {
        require(a == b, message);
    }

    function _assertTrue(bool condition, string memory message) internal pure {
        require(condition, message);
    }

    // ---------------------------------------------------------------------
    // Storage context: code from logic, state in caller
    // ---------------------------------------------------------------------

    function test_Increment_UpdatesCallerStorageNotLogicStorage() public {
        caller.execute(abi.encodeCall(CounterLogic.increment, ()));
        caller.execute(abi.encodeCall(CounterLogic.increment, ()));

        _assertEq(caller.number(), 2, "caller number incremented twice");
        _assertEq(logic.number(), 0, "logic storage untouched");
    }

    function test_SetNumber_ThroughDelegatecall() public {
        bytes memory result = caller.execute(abi.encodeCall(CounterLogic.setNumber, (42)));

        _assertEq(caller.number(), 42, "caller number set");
        _assertEq(logic.number(), 0, "logic storage untouched");
        _assertEq(abi.decode(result, (uint256)), 42, "return data decoded");
    }

    function test_DirectCall_UpdatesLogicStorageNotCallerStorage() public {
        // Contrast with delegatecall: a plain call runs in the logic's own
        // context, so only the logic's storage changes.
        logic.increment();

        _assertEq(logic.number(), 1, "logic number incremented");
        _assertEq(caller.number(), 0, "caller storage untouched");
    }

    function test_ReturnData_DecodedCorrectly() public {
        bytes memory result = caller.execute(abi.encodeCall(CounterLogic.incrementBy, (7)));

        _assertEq(abi.decode(result, (uint256)), 7, "incrementBy return value");
        _assertEq(caller.number(), 7, "caller number matches return value");
    }

    // ---------------------------------------------------------------------
    // msg.sender and msg.value are preserved
    // ---------------------------------------------------------------------

    function test_MsgSender_PreservedThroughDelegatecall() public {
        vm.prank(alice);
        caller.execute(abi.encodeCall(CounterLogic.recordPayment, ()));

        // Not the DelegatedCaller address, and not the logic address: Alice.
        _assertEq(caller.lastCaller(), alice, "original sender recorded");
        _assertEq(logic.lastCaller(), address(0), "logic storage untouched");
    }

    function test_MsgValue_PreservedAndEthStaysInCaller() public {
        vm.deal(alice, 5 ether);
        vm.prank(alice);
        bytes memory result = caller.execute{ value: 1.5 ether }(abi.encodeCall(CounterLogic.recordPayment, ()));

        (address recordedCaller, uint256 recordedValue) = abi.decode(result, (address, uint256));
        _assertEq(recordedCaller, alice, "sender returned");
        _assertEq(recordedValue, 1.5 ether, "value returned");
        _assertEq(caller.lastValue(), 1.5 ether, "value recorded in caller storage");
        // delegatecall does not move ETH: it stays in DelegatedCaller.
        _assertEq(address(caller).balance, 1.5 ether, "ETH held by caller");
        _assertEq(address(logic).balance, 0, "no ETH in logic");
        _assertEq(alice.balance, 3.5 ether, "alice paid");
    }

    // ---------------------------------------------------------------------
    // Reverts bubble up faithfully
    // ---------------------------------------------------------------------

    function test_Revert_BubblesUpFromLogic() public {
        // CounterLogic.incrementBy(0) reverts with its ZeroAmount custom
        // error; execute must surface that exact error, not a generic one.
        vm.expectRevert(CounterLogic.ZeroAmount.selector);
        caller.execute(abi.encodeCall(CounterLogic.incrementBy, (0)));

        _assertEq(caller.number(), 0, "state unchanged after revert");
    }

    function test_UnknownSelector_Reverts() public {
        // The logic has no such function and no fallback, so the
        // delegatecall fails and execute reverts.
        vm.expectRevert();
        caller.execute(abi.encodeWithSignature("doesNotExist()"));
    }

    // ---------------------------------------------------------------------
    // Logic management and access control
    // ---------------------------------------------------------------------

    function test_Constructor_SetsOwnerAndLogic() public view {
        _assertEq(caller.owner(), address(this), "deployer is owner");
        _assertEq(caller.logic(), address(logic), "logic set");
    }

    function test_SetLogic_OwnerCanSwapLogic() public {
        CounterLogic newLogic = new CounterLogic();
        caller.execute(abi.encodeCall(CounterLogic.setNumber, (10)));

        caller.setLogic(address(newLogic));
        _assertEq(caller.logic(), address(newLogic), "logic updated");

        // State survives the swap: the new code operates on the same storage.
        caller.execute(abi.encodeCall(CounterLogic.increment, ()));
        _assertEq(caller.number(), 11, "state preserved across logic swap");
        _assertEq(newLogic.number(), 0, "new logic storage untouched");
    }

    function test_SetLogic_OnlyOwner() public {
        CounterLogic newLogic = new CounterLogic();

        vm.prank(alice);
        vm.expectRevert(DelegatedCaller.NotOwner.selector);
        caller.setLogic(address(newLogic));

        _assertEq(caller.logic(), address(logic), "logic unchanged");
    }

    function test_SetLogic_ZeroAddressReverts() public {
        vm.expectRevert(DelegatedCaller.ZeroAddress.selector);
        caller.setLogic(address(0));
    }

    function test_Execute_NoLogicSetReverts() public {
        DelegatedCaller unwired = new DelegatedCaller(address(0));
        _assertTrue(unwired.logic() == address(0), "no logic wired");

        vm.expectRevert(DelegatedCaller.NoLogicSet.selector);
        unwired.execute(abi.encodeCall(CounterLogic.increment, ()));

        // Wiring the logic up afterwards makes execute work.
        unwired.setLogic(address(logic));
        unwired.execute(abi.encodeCall(CounterLogic.increment, ()));
        _assertEq(unwired.number(), 1, "execute works after setLogic");
    }

    function test_Execute_PublicForAnyone() public {
        // execute is intentionally public: anyone may run the trusted logic.
        vm.prank(bob);
        caller.execute(abi.encodeCall(CounterLogic.increment, ()));
        _assertEq(caller.number(), 1, "bob incremented through caller");
    }

    // ---------------------------------------------------------------------
    // ETH withdrawal
    // ---------------------------------------------------------------------

    function test_Withdraw_OwnerRecoversEth() public {
        vm.deal(alice, 2 ether);
        vm.prank(alice);
        caller.execute{ value: 2 ether }(abi.encodeCall(CounterLogic.recordPayment, ()));
        _assertEq(address(caller).balance, 2 ether, "ETH in caller");

        uint256 ownerBefore = address(this).balance;
        caller.withdraw();

        _assertEq(address(caller).balance, 0, "caller emptied");
        _assertEq(address(this).balance, ownerBefore + 2 ether, "owner received ETH");
    }

    function test_Withdraw_OnlyOwner() public {
        vm.deal(address(caller), 1 ether);

        vm.prank(alice);
        vm.expectRevert(DelegatedCaller.NotOwner.selector);
        caller.withdraw();
    }

    /// @dev Allows the test contract (the owner) to receive withdrawn ETH.
    receive() external payable { }
}
