# Gunfell ShowCase — CS-inspired AK FPS

Clean-room Roblox portfolio demo: movement + server-authoritative AK gunplay (spray, hitgroups, inaccuracy). No Valve IP. Toolbox models/SFX/VFX credited below (fill in creators).

## Features

- **Movement** — wishdir accelerate/friction, counter-strafe, walk (Shift) / run / crouch (Ctrl), limited air control
- **Server AK** — RPM, mag/reserve, reload lock, hitscan, hitgroups, deterministic spray + recovery, move inaccuracy (server-derived speed/ground/crouch)
- **Client feel** — first-person camera, character-mounted AK (Humanoid anims; Mag/Bolt Motor6Ds), camera punch + bloom, code-only tracers, muzzle flash / bullet marks, ammo HUD, centered crosshair

## Run

```bash
rojo serve
```

Connect from Roblox Studio with the Rojo plugin (`default.project.json`).

### Rojo map

| DataModel | Source |
| --- | --- |
| `ReplicatedStorage.Shared` | `src/Shared` |
| `ServerScriptService.Server` | `src/Server` |
| `StarterPlayer.StarterPlayerScripts.Client` | `src/Client` |
| `ReplicatedStorage.Remotes` | remotes in `default.project.json` |

### Studio-only assets (not synced from disk)

Keep these under `ReplicatedStorage` in Studio:

| Path | Notes |
| --- | --- |
| `ReplicatedStorage.AK` | AK model (Toolbox) |
| `ReplicatedStorage.SFX.Fire` / `Hit` / `Reload` / `Walk` / `head shot` | Sounds (head shot = headshot feedback) |
| `ReplicatedStorage.VFX.MuzzleFlash` / `BulletImpact` | Particles / marks |
| Tracers | **Code-only** — no `VFX.Tracer` asset required |

Optional: a Workspace reference rig (e.g. `AK ANIMATION`) for Motor6D authoring — keep if you use it; unrelated to combat authority.

### Studio hygiene (important)

- **Do not** delete Rojo-synced `Client` / `Server` / `Shared` modules for “cleanup.”
- **Do not** delete `MovementController` — it owns client movement feel.
- **Do** remove duplicate *manual* LocalScripts under StarterPlayer / StarterCharacterScripts if you pasted gun/movement scripts outside Rojo (they would double-run).
- Leave `AK` / `SFX` / `VFX` assets in place.

## Config

Showcase-tuned numbers live in `src/Shared/GunConfig.luau`. **Ask before changing** combat/movement finals (Pattern table, PatternScale, RPM, BaseDamage, hitgroup mults, movement speeds).

## What to show in a clip

1. Counter-strafe / walk vs run footstep feel  
2. Full-auto wall spray (pattern + recovery) standing vs crouch  
3. Run / jump inaccuracy vs stand still  
4. Hitscan hitgroups on a Dummy  
5. Tracers + muzzle flash + impact marks  

## Credits

- Clean-room systems code — this project  
- Toolbox AK / SFX / VFX — _[add creator names]_  

## License / IP

Clean-room CS-inspired feel only. Not affiliated with Valve. Do not ship Valve trademarks or ripped CS assets.
