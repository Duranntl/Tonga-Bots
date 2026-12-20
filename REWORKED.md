# Tonga-Bots Reworked (Duranntl)

My own branch of [Tonga-Bots](https://github.com/MarneBF/Tonga-Bots) for my TONGA server. It is based on the official `main` at `fc79675` and keeps everything from it. This page lists every change I made on top, so they are easy to find and compare.

- **Branch:** `reworked` (official code: `main`)
- **Commits:** one per topic, each named `Reworked (Duranntl): ...`
- **See every change in code:** compare `fc79675...reworked` on GitHub, or run `git diff fc79675 reworked`.

Files changed: 21 (plus this page). Files untouched: everything else (vehicles, planes, anti-tank, revive, Breakthrough and Rush logic other than what is listed below).

---

## 1. Combat and movement

Commit: `Reworked (Duranntl): combat temperaments, sprint-and-burst pushes, faster reactions, grenades and Rush flank lanes`

**Temperaments** (`Combat.lua`, `Firing.lua`), rolled once per life:

| Temperament | Share | How it fights |
|---|---|---|
| Rusher | ~38% | keeps sprinting between cover and objectives during a fight and fires short bursts on the move |
| Skirmisher | ~37% | short sprint surges, diagonal strafe jukes and quick crouched shots |
| Suppressor | ~25% | holds angles and cover and fires longer pinning bursts while the others advance |

- Each bot has its own reaction multiplier, so reaction delay, settle time and pauses between bursts differ from bot to bot.
- The chance to take cover when a fight starts depends on the temperament: suppressor 78%, skirmisher 52%, rusher 26%.
- Burst length depends on the temperament; suppressors fire 2 rounds more.

**Moving while fighting** (`Combat.lua`, `Bot.lua`):
- Bots keep moving instead of standing still: they strafe toward a persistent flank side (76%) or counter-juke (24%), after checking the side is clear.
- Attackers sprint to the flag or MCOM between bursts, and when the enemy is far, instead of walking.
- After losing sight of an enemy, bots go back to the objective quickly.
- Sprint is held at full throttle.

**Faster reactions** (`Targeting.lua`, `Aiming.lua`, `Weapon.lua`, `Cover.lua`):
- Bots notice enemies faster: `0.06 + distance * 0.005` instead of `0.1 + distance * 0.008`.
- They watch a lost enemy's last spot for less time: 1.4-2.2 s instead of 2.5-4 s.
- The view turns faster while aiming: 6.2 rad/s instead of 4.0.
- The primary weapon is checked again 0.35 s after a gadget instead of 1 s.
- Bots leave cover after 7.5 s instead of 15 s.

**Movement** (`Steering.lua`, `Navigator.lua`, `LocalNav.lua`, `BotManager.lua`):
- Turning:
  - The view turns faster while running: 9.0 rad/s instead of 6.5.
  - Bots keep their speed on corners: full speed up to about 75 degrees off the path.
  - When the way round a teammate is blocked too, a bot steps back along its trail instead of pushing.
- Spacing and footwork:
  - Bots spread over wider lanes on long path segments.
  - Personal space is wider in the open (3.1 m instead of 2.05 m) and narrower on firing lines (2.85 m instead of 3.2 m).
  - Wire is avoided from 3.4 m instead of 2.6 m.
  - Pushing apart from teammates is softer while sprinting, so it doesn't stop the sprint.
  - Bots holding a flag shift sideways a little longer and faster.
- Bots with no objective and no enemy patrol their sector instead of standing still (`Bot.lua`).
- Bots think at 60 Hz instead of 30 (`BotManager.lua`).

**Grenades** (`Grenades.lua`):
- A grenade is decided once per engagement and thrown when there is a clean opening:
  - at enemies in cover, after losing sight of them;
  - at groups of enemies;
  - into a contested objective while storming it.
- Teammates beside or behind the thrower don't block the throw; only those in front do.

**Rush** (`Rush.lua`):
- Attackers approach an MCOM along 1- or 2-stage flank lanes (left, right, rear) instead of in single file. The lanes were improved later, see section 5.
- An attacker keeps walking to its MCOM while fighting enemies further than 22 m, instead of 40 m.
- 85% of attackers are "aggressive" (no new cover while pushing), instead of 50%.
- Attackers sprint all the way to the MCOM, and may sprint while pushing in a fight.
- Steps toward water are checked with `Water.StepIntoWater`, so wadeable crossings are allowed but sheer drops into deep water aren't.
- Defenders' guard spots avoid deep water and the shore.

## 2. Conquest flank routes and patrols (same as my PR #66)

Commit: `Reworked (Duranntl): Conquest multi-route flanks and perimeter patrols on top of main's defence (PR #66)`

- **Flank routes:**
  - Attackers take 1- or 2-stage routes (left, right, or a wide wrap to the side or rear).
  - About 72% flank, or 88% under heavy pressure; 30% of the flankers take the wide wrap.
  - A route point is never walked back to once the bot has passed it, and a stuck flank just drops the route.
- **Spread inside the zone:** each attacker gets its own spot between 20% and 60% of the capture radius.
- **Patrols:** they sit on top of the official defence, which is unchanged (defenders, garrison, squad leader escort and orders). Patrol spots go round the flag's perimeter, and defenders lean toward the threat side.
- **Combat area:** no flag, capture, support or patrol spot outside it.
- **Covered flags:** a flag under a real roof, such as the Aerodrome hangar, never takes the roof above it. It counts as covered when there is a ceiling over the centre and 4 m out on each side.
- **Water exits** prefer dry ground and the goal's direction.

## 3. Supplies, names and building (same as my PR #67)

Commit: `Reworked (Duranntl): reliable pouch throws, generated names, kit cache and BotBuilds limited (PR #67)`

- **Supplies:**
  - The pouch is confirmed in hand before it is thrown, so the gun is never fired by mistake.
  - A routine pouch doesn't interrupt a reload, and the bot goes back to its weapon right after.
- **Names:** generated gamer-style names (an adjective and a noun, with an optional clan tag), 16 characters at most, never repeated.
- **Looks:**
  - The kit list is cached per level.
  - Elite and named characters are skipped.
  - Female parts stay on female characters.
- **`BotBuilds = "limited"`:** bots build only supply and repair stations, bridges and gun emplacements (machine-gun nests, anti-aircraft and anti-tank guns). `"all"` builds as official.

## 4. Settings (`Shared/Config.lua`)

| Setting | Official | Reworked |
|---|---|---|
| `BotWorkBudgetMs` | 300 | 950 |
| `BotBuilds` | (not present) | `"limited"` |

## 5. Rush flank lanes, improved (same as my Rush PR)

Commit: `Reworked (Duranntl): Rush flank lanes with the PR's safety checks (path goal only)`

- **Path only:** the flank point is now only where the bot walks. Before, it replaced the MCOM's spot. The spot, reach, arming and smoke all use the MCOM itself again, so a bot can no longer think it has arrived at a flank point.
- **Checked lane points:**
  - a fallback lane point must snap within 6 m of the probe and 4 m of its height, so it isn't behind a wall or on another floor;
  - it must lie between the bot and the MCOM, with a real sideways offset;
  - the wide wrap point is checked the same way.
- **No flank from under a roof** (a tunnel or bunker).
- **Never walked back:** a route point is done once the bot is nearer the MCOM than the point.
- **Straight in at 18 m** from the MCOM. A route on the bad-goal list, or stuck on 3 times in a row, is dropped.
- **Unchanged:** my other Rush settings (push range 22 m, 85% aggressive, sprinting all the way).

---

### Install

Copy `Client`, `Server`, `Shared`, `plugin.json` and `README.md` into `Plugins\Tonga-Bots` and restart the server. Back up your `data` folder first; it holds the map memory.
