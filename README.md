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

## Conventions
- `src/*/Core/` never imports `ExampleGame/`; game code plugs in through provider interfaces and config registration.
- `src/ReplicatedStorage/Core/Shared/MoveSim/` must stay deterministic and non-yielding—use `time()` instead of `os.clock()`.
- Line endings are LF across text, code, and config files (enforced via `.gitattributes` and `stylua.toml`).
- Keep provider and submodule boundaries typed without `:: any` casts (reserve `:: any` for standard Luau idioms like weak-key tables and dynamic `require`).

## Testing
Unit tests run standalone under Lune (`lune run tests/run.luau`) and cover pure logic, fixed-point state helpers, hit resolution, session/cooldown gates, and lifecycle/rewind math without needing Studio. Physics, raycasts, animations, replication, and client prediction/latency are verified in Studio playtests using `HitboxDebug`.

## Tooling
Tool versions are pinned in `rokit.toml` (`stylua`, `selene`, `rojo`, `luau-lsp`, and `lune`); CI also runs `actionlint` and pins the SHA-256 of the downloaded `globalTypes.None.d.luau` typedef snapshot (not vendored in the repo). The commands below match `.github/workflows/ci.yml`:

```sh
# Fetch Roblox global typedefs (verify against GLOBAL_TYPES_SHA256 in .github/workflows/ci.yml)
curl -fsSL -o /tmp/globalTypes.None.d.luau https://luau-lsp.pages.dev/type-definitions/globalTypes.None.d.luau

# Workflow lint, formatting, and static lint
actionlint
stylua --check src tests
selene src tests

# Sourcemap and strict type-check
rojo sourcemap default.project.json -o /tmp/sourcemap.json
luau-lsp analyze \
  --sourcemap=/tmp/sourcemap.json \
  --defs=/tmp/globalTypes.None.d.luau \
  src

# Dependency graph for the Core/ -> ExampleGame/ boundary check (CI enforces no violations)
luau-lsp require-graph \
  --sourcemap=/tmp/sourcemap.json \
  --output-format=json \
  src > /tmp/require-graph.json

# MoveSim determinism check (CI fails if os.clock( appears outside comments under MoveSim/)
# Unit tests and place build
lune run tests/run.luau
rojo build default.project.json -o /tmp/build.rbxl
```
