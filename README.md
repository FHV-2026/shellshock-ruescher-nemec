# OnChainArtillery

Turn-based two-player artillery game deployed on Ethereum (Sepolia Testnet), where terrain generation, projectile trajectories, blast damage, and ETH prize payouts are resolved deterministically on-chain.

---

## Info

- **Network:** Ethereum Sepolia Testnet (`Chain ID: 11155111`)
- **Contract Address:** `0xAa98a3bBC72b42Ac88240955eCB4f497188D3F4d`
- **Contract ABI:** [abi.json](blockchain/ignition/deployments/chain-11155111/artifacts/ArtilleryModule%23OnChainArtillery.json)
- **Video**: [Youtube](https://youtu.be/2dAzpRMusSA)

## Files

- `blockchain/contracts/ArtilleryMath.sol`
  Contains the complicated physics math for the projectile arc.
- `blockchain/contracts/OnChainArtillery.sol`
  Smart Contract, exposes the methods and handles all of the logic.
- `blockchain/ignition/modules/Artillery.ts`
  Hardhat ignition module
- `frontend/`
  VueJS application

---

## What It Does & How to Interact With It

### Game Flow

1. **Connect Wallet:** Open the web interface and connect a MetaMask wallet switched to the **Sepolia** network (or local Ganache chain ID `1337` for local testing).
2. **Create, Cancel, or Join a Match:**
   - **Player 1** calls `createGame()` by depositing the entry stake (`JOIN_FEE = 0.001 ETH`), initializing a deterministic 32-column terrain map and spawning both tanks. If no opponent has joined yet, Player 1 can call `cancelGame(gameId)` for a full `100%` refund.
   - **Player 2** selects an open lobby and calls `joinGame(gameId)` with a matching `0.001 ETH` stake, locking the combined `prizePool` in escrow and rolling initial wind.
3. **Take Turns (`fire`):**
   - On their turn, the active player chooses an **angle** (`0°–180°`, snapped to `5°` increments), **power** (`1–100`), and **weapon tier**—Standard (`0.0002 ETH`), Heavy Mortar (`0.0005 ETH`), or Bunker Buster (`0.0004 ETH`)—and submits a `fire(gameId, angle, power, weapon)` transaction.
   - Off-chain clients can also query `previewShot(gameId, angle, power, weapon)` via a zero-gas `eth_call` to verify impact coordinates against live on-chain state.
   - The smart contract simulates up to 60 discrete projectile steps (`dt = 0.2s`), applies wind and gravity, deforms the terrain crater, deducts both opponent and self-splash hit points if within blast radius, rolls the next turn's wind, and emits a `ShotFired` event.
   - The Vue 3 frontend listens for `ShotFired` and reads `getGame(gameId)` via `ethers` v6 to animate the projectile, explosion particles, floating damage popups, and updated terrain.
4. **Victory, Timeout & Fee Withdrawal:**
   - When a player's HP reaches `0`, `_payoutWinner` automatically transfers `95%` of the `prizePool` to the winner, accrues a `5%` protocol fee (`HOUSE_FEE_BPS = 500`), and emits `GameEnded`.
   - If an opponent stops responding beyond `TURN_TIMEOUT_BLOCKS` (`25` blocks), the waiting player can call `claimTimeoutWin(gameId)` to claim victory and the prize pool.
   - The contract `owner` can withdraw accumulated protocol fees at any time via `withdrawFees()`.

---

## Design Decisions

- **Deterministic Fixed-Point Integer Physics & Bit-Packed Trigonometry (`ArtilleryMath.sol`):**
  - Floating-point arithmetic does not exist in the EVM. All trajectory integration (`1e4` fixed-point scaling, pre-scaled velocity steps, and single-hash terrain generation) runs in pure integer math.
  - Trigonometric lookups (`0°–90°` in `5°` steps) are bit-packed into a single `uint256` constant (`SIN_TABLE`, 14 bits per entry), replacing multi-branch conditional chains with a single bit-shift.
- **Single-Slot Bit-Packed Terrain (`uint256`) & Storage Slot Packing:**
  - Rather than storing a 2D pixel grid or a multi-slot array in storage, the entire 32-column heightmap is packed into a single `uint256` storage slot (`8` bits per column at `2-unit` height resolution, covering heights `0–510`).
  - Crater deformation and projectile collision checks execute completely in-register with zero memory array allocations, writing back to storage in a single `SSTORE` per hit (`getGame()` unpacks it into `uint16[32]` via `GameView` for frontend compatibility).
  - All scalar match metadata (`player1`, `status`, coordinates, HP, wind, `uint16 turnCount`, and `uint32 lastMoveBlock`) is packed into Slot 0 alongside the bit-packed terrain slot, cutting gas costs by ~29% on `createGame` (`~126.8k` gas) and ~14–21% on `fire` (`~60k–68k` gas).
- **On-Chain Authoritative State & Event-Driven Replay:**
  - The frontend mirrors `ArtilleryMath` locally for instant trajectory aiming previews, but never determines authoritative hits—it submits player inputs on-chain and reconstructs shot animations and self-splash damage from `ShotFired` events and `getGame(gameId)`.
- **Explicit Gas Limit Padding & Custom Errors:**
  - Custom Solidity errors (`InvalidGameState`, `IncorrectPayment`, `NotYourTurn`, `InvalidShotParameters`, `TimeoutNotReached`, `TransferFailed`) keep bytecode lean and decode cleanly in the UI, while `createGame` and `fireShot` applies a `130%` buffer over `eth_estimateGas`.

---

## Use of AI Tools

- **Smart Contract Physics & Implementation:** Starting from a manually defined empty contract interface (`OnChainArtillery` function signatures, events, and game state structure), AI tools were used to implement the contract logic—specifically designing the gas-efficient fixed-point integer physics, lookup-based trigonometry, and compact terrain deformation in `ArtilleryMath.sol` so projectile simulation remains viable on-chain.
- **Optmiziation** Due to the required floating point arithmetic for such a game, AI has been used to optimize the math using bit operation magic, which reduced gas costs by around 30%.
- **Frontend Application:** The entire Vue 3 + TypeScript + HTML5 Canvas frontend was generated with AI assistance based on the game concept, retro artillery aesthetic, and predefined project dependencies (`ethers` v6, Vite, Vue 3).

---

## Quickstart

This application can easily deployed by using the predefined `mise` tasks.

1. Fill in the `blockchain/.env` file with your information

```env
# blockchain/.env
SEPOLIA_RPC_URL=https://sepolia.infura.io/v3/your_project_id
SEPOLIA_PRIVATE_KEY=0x...
```

2. `mise run compile`
3. `mise run deploy-sepolia`

### Frontend

The frontend is ready to deploy aswell, you just need to fill in your data into `.env`.

Please take note that this setup is for rootless podman + traefik NOT docker.

```env
VITE_CONTRACT_ADDRESS=0x...
VITE_RPC_URL=https://sepolia.infura.io/v3/your_project_id
VITE_CHAIN_ID=11155111
```

1. `chmod u+x ./deploy.sh`
2. `./deploy.sh`

By default the nginx server exposes the `/rpc` path which it currently forwards to a tailscale ip address, this is preserved for local testing. To disable remove the `location /rpc { ... }` block from `frontend/nginx.conf`
