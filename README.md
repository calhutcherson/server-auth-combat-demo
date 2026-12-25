# Server-Authoritative Combat Demo (Roblox / Luau)

> **Demo Clip:** https://youtu.be/3VG2Iyhtoos
>
> **Simulated latency:** `0.06 s` (60 ms one-way, ~120 ms effective round-trip) via Studio's `Network.IncomingReplicationLag`. Roblox's `Player:GetNetworkPing()` does not include `IncomingReplicationLag`, which is why the on-screen Performance Stats bar reports ~1–5 ms during the demo.

A standalone Roblox/Luau showcase featuring a deterministic 60 Hz Server Authority movement simulation (`Enum.AuthorityMode.Server`), lag-compensated hit validation, priority-ordered combat hooks, and two minimal graybox character kits wired up with hitbox/dummy debug tooling.

## Architecture

### `src/*/Core/` — Reusable Engine Primitives
- **`MoveSim` & `Surroundings`** — Shared client/server 60 Hz fixed-step movement simulation with prediction, rollback/replay, and server rewind. Splits replicated state across `MoveRules`, `MoveEffects`, and `MoveGates` to stay within Roblox's per-instance attribute limit, and quantizes persistent floats (velocity, fuel, stamina) to avoid drift and mispredicts.
- **`CharacterBody`** — Server-owned physical state and modifier stack (`WalkSpeed`, `JumpPower`, `HipHeight`, `Rooted`, `SpeedScale`). Works on both players and NPC test dummies.
- **`Rewind`** — Records `HumanoidRootPart` CFrames every simulation step for lag-compensated hit/touch validation (`Seen`, `CouldTouch`).
- **`HitResolver` & `CombatBuffs`** — Priority-ordered damage, healing, and stun pipeline (`Attacker → Counter → Immunity → Shield → Redirect → Reduction → Default`) with coroutine-isolated hooks so yielding or erroring hooks cannot stall combat.
- **`KitSessions` & `Tracker`** — Per-player ability slot/cooldown/lock manager with deterministic bulk cleanup (`Instance`, `RBXScriptConnection`, threads, callbacks).
- **`Lifecycle` & `Health`** — Provider/hook inversion interfaces keeping `Core/` decoupled from game-specific state.

### `src/*/ExampleGame/` — Minimal Showcase Layer
- **`Kits/HunterKit/`** — Melee/control kit demonstrating `Statuses` (`Shackled`, `Silenced`, `Rooted`), `Zones`, and `AuraReveal`.
- **`Kits/SupportKit/`** — Ranged support kit demonstrating fixed-step swept `Projectiles`, `TimedEffects`, and healing `Zones`.
- **`Debug/`** — `HitboxDebug` (server + client visualization), `TestDummies`, and `AdminServer` (enabled in Studio; add IDs to `AdminConfig.AdminUserIds` for live servers).

## Boot Sequence
1. `RoundState` registers lifecycle hooks via `Lifecycle.Use(...)`.
2. `SurvivorHealth` registers the health provider via `Health.Use(...)`.
3. `GameSetup` registers moves/animation slots, calls `MoveSim.AddSurroundings(MapSurroundings)`, and locks registration with `MoveSim.Lock()`.
4. Server/client entry scripts wire remotes, combat, kits, and debug tools.

## Tooling
```powershell
# Generate sourcemap & build
rojo sourcemap default.project.json --output sourcemap.json
rojo build default.project.json -o build/demo.rbxl

# Format, lint, and type-check
stylua --check src
selene src
luau-lsp analyze --sourcemap=sourcemap.json --platform=roblox src
```
