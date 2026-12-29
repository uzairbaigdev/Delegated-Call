// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import { CounterLogic, DelegatedCaller } from "../src/DelegatedCall.sol";

/// @dev Minimal subset of Foundry's cheatcode interface, declared locally so
///      this project has zero external dependencies.
interface Vm {
    function startBroadcast() external;
    function stopBroadcast() external;
}

/// @title DeployDelegatedCall
/// @notice Deploys CounterLogic, then DelegatedCaller wired to that logic.
/// @dev Usage (local Anvil):
///        anvil
///        forge script script/DeployDelegatedCall.s.sol:DeployDelegatedCall \
///          --rpc-url http://127.0.0.1:8545 \
///          --private-key <ANVIL_PRIVATE_KEY> --broadcast
///
///      Usage (Sepolia): set SEPOLIA_RPC_URL and PRIVATE_KEY in .env, then
///        forge script script/DeployDelegatedCall.s.sol:DeployDelegatedCall \
///          --rpc-url sepolia --private-key $PRIVATE_KEY --broadcast
contract DeployDelegatedCall {
    Vm internal constant vm = Vm(0x7109709ECfa91a80626fF3989D68f67F5b1DD12D);

    function run() external returns (CounterLogic logic, DelegatedCaller caller) {
        vm.startBroadcast();
        logic = new CounterLogic();
        caller = new DelegatedCaller(address(logic));
        vm.stopBroadcast();
    }
}
