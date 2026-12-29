# Delegated Call · delegatecall, Done Correctly

A clean, dependency-free **Foundry + Solidity** demonstration of
`delegatecall` — borrowing another contract's code and running it against
your own contract's storage, the mechanism behind every proxy contract.

> **Saylani Bootcamp — Assignment #15 · Delegated Call**
> Author: [Uzair Baig](https://github.com/uzairbaigdev)

## What is `delegatecall`?

A normal `call` runs the other contract's code in **its** context: its
storage, its balance, and `msg.sender` set to your contract.

`delegatecall` runs the other contract's code in **your** context:

| | `call` | `delegatecall` |
| --- | --- | --- |
| Code that runs | Callee's | Callee's |
| Storage read/written | **Callee's** | **Caller's** |
| `msg.sender` seen by the code | The calling contract | **Original caller (preserved)** |
| `msg.value` seen by the code | Value sent with the call | **Original value (preserved)** |
| `address(this)` | Callee | **Caller** |
| ETH sent with the call | Moves to the callee | **Stays in the caller** |
| Events emitted from | Callee | **Caller** |

That is exactly how upgradeable proxies work: a proxy holds the state and
the funds, and delegatecalls an implementation contract for the logic — so
the logic can be swapped without moving the state.

```text
Alice ──execute(increment())──▶ DelegatedCaller ──delegatecall──▶ CounterLogic code
                                     │                                   │
                                     │   code runs HERE, on the          │
                                     ◀─── caller's storage (slot 0:      │
                                          number), with msg.sender       │
                                          still = Alice                  ┘
```

## The two contracts

Both live in [`src/DelegatedCall.sol`](./src/DelegatedCall.sol).

### `CounterLogic` — the code

| Function | What it does |
| --- | --- |
| `increment()` | `number += 1`, returns the new value |
| `incrementBy(amount)` | `number += amount`; reverts `ZeroAmount` for 0 |
| `setNumber(newNumber)` | Sets `number` to an exact value |
| `recordPayment()` (payable) | Records `msg.sender` and `msg.value` |

### `DelegatedCaller` — the state

| Function | Who can call | What it does |
| --- | --- | --- |
| `execute(data)` (payable) | Anyone | Delegatecalls the logic with ABI-encoded `data`; returns/bubbles return data and reverts **verbatim** |
| `setLogic(newLogic)` | Owner only | Swap the logic contract (zero address reverts) |
| `withdraw()` | Owner only | Withdraw ETH held by the caller to the owner |

`execute` is deliberately public — anyone may run the trusted logic, just
like anyone may call a counter. Only the owner may change *which* logic is
borrowed, because that decision hands the new code full control over this
contract's storage and balance.

### Storage layout (the critical part)

Delegatecalled code writes to storage **slots by position**, so the caller's
first slots must mirror the logic's variables exactly:

| Slot | `CounterLogic` | `DelegatedCaller` |
| --- | --- | --- |
| 0 | `uint256 number` | `uint256 number` |
| 1 | `address lastCaller` | `address lastCaller` |
| 2 | `uint256 lastValue` | `uint256 lastValue` |
| 3 | — | `address owner` (caller-only) |
| 4 | — | `address logic` (caller-only) |

If these layouts ever drift apart, the logic silently corrupts the caller's
state — the classic proxy storage-collision bug.

## Features

- ✅ Identical, documented storage layout in both contracts
- ✅ `msg.sender` and `msg.value` preservation, proven by tests
- ✅ Return data forwarded verbatim (callers `abi.decode` it)
- ✅ Revert data bubbled up verbatim — custom errors included
- ✅ Owner-only `setLogic` with zero-address check; `execute` reverts with
  `NoLogicSet` until logic is wired up
- ✅ State survives a logic swap (the upgradeability story in miniature)
- ✅ Owner ETH withdrawal, custom errors, events, full NatSpec
- ✅ Zero external dependencies; 16 Foundry tests

## Project structure

```text
Delegated-Call/
├── src/
│   └── DelegatedCall.sol           # CounterLogic + DelegatedCaller
├── test/
│   └── DelegatedCall.t.sol         # 16 Foundry tests
├── script/
│   └── DeployDelegatedCall.s.sol   # Deploys logic, then caller wired to it
├── foundry.toml
└── README.md
```

## Security notes

- **Never delegatecall untrusted code.** Borrowed code can rewrite *any*
  storage slot of the caller (including `owner` and `logic` here), drain its
  ETH, or `selfdestruct` it. `setLogic` is owner-only for this reason, and
  the owner must only ever point it at reviewed code.
- **Storage layout is a contract.** Logic and caller layouts must match slot
  for slot; appending new variables is safe, reordering is catastrophic.
- **ETH stays in the caller.** Value sent to payable logic functions through
  `execute` accumulates in `DelegatedCaller` — hence `withdraw()`. (Calling
  `CounterLogic.recordPayment` *directly* with ETH would lock that ETH in
  the logic contract, which has no withdrawal path; it is meant to be
  borrowed, not called.)
- **Reverts are faithful.** `execute` re-throws the logic's exact revert
  data, so custom errors and reasons reach the caller unchanged.

> ⚠️ This is an educational implementation for a bootcamp assignment. It has
> not been audited — do not use it to custody real funds.

## Quick start

### Prerequisites

- [Foundry](https://book.getfoundry.sh/getting-started/installation)

### Build and test

```bash
git clone https://github.com/uzairbaigdev/Delegated-Call.git
cd Delegated-Call
forge build
forge test -vvv
```

Expected result: **16 tests passed, 0 failed.**

The tests prove, among other things: incrementing through `delegatecall`
updates the caller's storage and leaves the logic's untouched (and vice
versa for a direct call), `msg.sender`/`msg.value` are preserved, ETH stays
in the caller, custom-error reverts bubble up, only the owner can swap logic
or withdraw, and state survives a logic swap.

### Deploy locally (Anvil)

```bash
anvil   # in a separate terminal

forge script script/DeployDelegatedCall.s.sol:DeployDelegatedCall \
  --rpc-url http://127.0.0.1:8545 \
  --private-key <ANVIL_PRIVATE_KEY> \
  --broadcast
```

This deploys `CounterLogic` first, then `DelegatedCaller` wired to it, with
the deployer as owner.

### Deploy to Sepolia

```bash
export SEPOLIA_RPC_URL=https://eth-sepolia.g.alchemy.com/v2/YOUR_API_KEY
export PRIVATE_KEY=0xyour_private_key_here

forge script script/DeployDelegatedCall.s.sol:DeployDelegatedCall \
  --rpc-url sepolia \
  --private-key $PRIVATE_KEY \
  --broadcast
```

## Tech stack

- **Solidity** 0.8.26
- **Foundry** (Forge build/test, Anvil, deploy scripts)
- **`delegatecall`** — the EVM opcode behind proxy/upgradeable contracts

## License

[MIT](./LICENSE)
