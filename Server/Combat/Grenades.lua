-- Grenades and smoke: throws at unseen attackers or enemies that ducked into cover (10-32 m), smoke cover, and AT grenades.
-- The arc comes from the grenade's own game data (launch speed, speed-by-pitch keys, gravity, blast), read once per life.
-- A throw faces the point, pitches for the arc and presses the grenade key; never with a teammate near the point.

local Clock = require('../Clock')
local Log = require('../Log')
local Stats = require('../Stats')
local Aiming = require('Aiming')
local Perception = require('Perception')
local Weapon = require('Weapon')

local Grenades = {}

local GRENADE_SLOT = 6
local LAUNCHER_SLOT = 5      -- the medic's smoke rifle-grenade launcher (U_Launcher_AntiPersonnel_Rifle_Smoke)
local THROW_WINDOW = 1.15
local LAUNCHER_WINDOW = 2.95 -- take it out (retries up to 1.65 s), deploy + sights, fire up to 2.15 s, gun back 0.65 s after fire
local GRAVITY = 9.81

function Grenades.NewState()
    return {
        info = nil,          -- the grenade's data (readInfo), false when unreadable
        launcherInfo = nil,  -- the slot-5 launcher's (smoke launcher only)
        cooldown = 0.0,      -- seconds until the next throw may start (15-25 s after one)
        smokeCooldown = 0.0, -- 30 s after a smoke
        timer = 0.0,         -- > 0: throwing
        launcher = false,    -- this throw is the smoke launcher (slot 5), not the grenade key
        point = nil,         -- where to
        pressed = false,
        inHandAt = nil,      -- elapsed time when the smoke launcher entered hand
        firedAt = nil,       -- elapsed time when fire was pressed on the smoke launcher
        countBefore = -1,    -- the game's grenade count when the throw started
        checkAt = nil,       -- Clock.now to check it left the hand
    }
end

-- The grenade's kind from its asset path: frag, fire, antitank, knife, smoke or other (e.g. a firecracker, never thrown).
-- AT grenades carry a frag's blast too but are only thrown at armour.
local function nameKind(name)
    if name:find("Grenade_AntiPersonal_Frag", 1, true) or name:find("/MK2Frag/", 1, true) or name:find("/Type97Grenade/", 1, true) then
        return "frag"
    end
    if name:find("Grenade_AntiPersonal_Fire", 1, true) then
        return "fire"
    end
    if name:find("Grenade_AntiTank", 1, true) or name:find("Hawkins", 1, true) or name:find("Type99", 1, true) then
        return "antitank"
    end
    if name:find("Throwing_Blade", 1, true) then
        return "knife"
    end
    return name:find("Smoke", 1, true) and "smoke" or "other"
end

-- The grenade's data, or nil and why.
local function readInfo(bot, soldier, slot)
    local weapons = soldier.weaponsComponent
    local list = weapons and weapons.weapons
    local weapon = list and list[slot + 1]
    local container = weapon and weapon.data
    if not container or not container:Is("SoldierWeaponData") then
        return nil, string.format("no slot-%d weapon data", slot)
    end
    local data = SoldierWeaponData(container)
    local firing = data.WeaponFiring
    local primary = firing and firing.PrimaryFire
    local shot = primary and primary.Shot
    if not shot then
        return nil, "no WeaponFiring.PrimaryFire.Shot"
    end
    local name = bot.loadoutNames and bot.loadoutNames[slot] or "?"
    local info = { name = name, forward = 18.0, up = 0.0, keys = {}, gravity = GRAVITY, blastDamage = 0, blastRadius = 0,
        kind = nameKind(name) }
    local speed = shot.InitialSpeed
    if speed and speed.z and speed.z > 1 and speed.z < 100 then
        info.forward, info.up = speed.z, speed.y or 0
    end
    for _, key in ipairs(shot.InitialSpeedScaleByPitch or {}) do
        local scale, pitch = key.InitialSpeedScale, key.Pitch
        if scale and pitch and pitch >= -90 and pitch <= 90 then
            table.insert(info.keys, { pitch = pitch, up = scale.y or 1, forward = scale.z or 1 })
        end
    end
    local projectile = shot.ProjectileData
    if projectile and projectile:Is("GrenadeEntityData") then
        local grenade = GrenadeEntityData(projectile)
        local gravity = math.abs(grenade.Gravity or GRAVITY)
        info.gravity = gravity > 0.1 and gravity < 50 and gravity or GRAVITY
        local explosion = grenade.Explosion
        if explosion and explosion:Is("ExplosionEntityData") then
            local blast = ExplosionEntityData(explosion)
            info.blastDamage = blast.BlastDamage or 0
            info.blastRadius = blast.BlastRadius or 0
        end
    end
    return info, nil
end

-- The data of the grenade (slot 6) or the smoke launcher (slot 5), read once per life.
local function infoOf(bot, soldier, slot)
    local state = bot.grenades
    local field = slot == LAUNCHER_SLOT and "launcherInfo" or "info"
    if state[field] == nil then
        local info, why = readInfo(bot, soldier, slot or GRENADE_SLOT)
        state[field] = info or false
        if info then
            Log.Limited("grenade data", string.format("%s slot %d %s: %s, %.1f m/s forward %.1f up, %d speed-by-pitch key(s), gravity %.2f, blast %.0f in %.1f m",
                bot.name, slot or GRENADE_SLOT, info.name:match("[^/]+$") or info.name, info.kind, info.forward, info.up, #info.keys,
                info.gravity, info.blastDamage, info.blastRadius))
        else
            Log.Limited("grenade data", string.format("%s: slot %d data not read (%s)", bot.name, slot or GRENADE_SLOT, tostring(why)))
        end
    end
    return state[field] or nil
end

-- The launch scale at `pitchDeg` (up, forward), the engine's interpolation between the keys around it.
local function speedScale(info, pitchDeg)
    local below, above = nil, nil
    for _, key in ipairs(info.keys) do
        if pitchDeg < key.pitch then
            if not above or key.pitch < above.pitch then
                above = key
            end
        elseif not below or key.pitch > below.pitch then
            below = key
        end
    end
    if not below and not above then
        return 1, 1
    end
    if not below or not above then
        local key = below or above
        return key.up, key.forward
    end
    local t = (pitchDeg - below.pitch) / (above.pitch - below.pitch)
    return below.up + (above.up - below.up) * t, below.forward + (above.forward - below.forward) * t
end

-- The lowest pitch whose arc reaches `distance` at `height` above the hand (45 degrees when out of reach).
local function throwPitch(info, distance, height)
    if distance < 0.5 then
        return 0.785
    end
    info = info or { forward = 18.0, up = 0.0, keys = {} } -- (unread: 18 m/s fallback)
    for pitch = -0.6, 1.3, 0.005 do
        local scaleUp, scaleForward = speedScale(info, math.deg(pitch))
        local forward, up = info.forward * scaleForward, info.up * scaleUp
        local c, s = math.cos(pitch), math.sin(pitch)
        local vh, vv = forward * c - up * s, forward * s + up * c
        if vh > 0.1 then
            local t = distance / vh
            if vv * t - 0.5 * GRAVITY * t * t >= height then -- (9.81, not the data's gravity)
                return pitch
            end
        end
    end
    return 0.785
end

local TEAM_CLEAR = 5.5
local IMPACT_SELF_CLEAR = 6.5 -- (an impact grenade: no teammate ahead within this distance)
local SELF_CLEAR = 4.0        -- (any other: no teammate ahead in the throw cone)
local THROW_CLEAR = 5.0       -- metres of the throw's line that must be clear

-- Launch pitch for a 55 m/s round under real gravity, the low solution (0.6 rad out of reach).
local function rocketPitch(distance, height)
    local v2 = 55.0 * 55.0
    local disc = v2 * v2 - GRAVITY * (GRAVITY * distance * distance + 2.0 * height * v2)
    if disc < 0 then
        return 0.6
    end
    return math.atan2(v2 - math.sqrt(disc), GRAVITY * distance)
end

-- Starts an attack throw at `point` (a world position on the ground) when the bot has a frag or fire grenade left, the
-- cooldown is over, it isn't reviving and no teammate is within 7 m of the point. True when it started.
local function tryAttack(bot, soldier, point, reason, alive)
    local state = bot.grenades
    if state.timer > 0 or state.cooldown > 0 or (bot.revive and bot.revive.started) then
        return false
    end
    local info = infoOf(bot, soldier)
    if not info or (info.kind ~= "frag" and info.kind ~= "fire") then
        return false
    end
    local count = Weapon.SlotRounds(soldier, GRENADE_SLOT)
    if count <= 0 then
        return false
    end
    local team, myId = bot.player.teamId, bot.player.id
    local feet = soldier.worldTransform.trans
    -- An impact grenade goes off on the first thing it touches, so it needs a clear line to within 3 m of the point
    -- and no teammate within IMPACT_SELF_CLEAR of the thrower.
    local impact = info.name:find("Impact", 1, true) ~= nil
    local eye = feet + vector.create(0, 1.6, 0)
    local target = point + vector.create(0, 0.5, 0)
    local length = vector.magnitude(target - eye)
    local fraction = Perception.SightFraction(eye, target)
    if impact and fraction <= 1 and fraction * length < length - 3 then
        Stats.Add("grenadeImpactPathHolds")
        return false
    end
    -- Any grenade: a clear start, or it bounces back among the thrower's squad.
    if fraction <= 1 and fraction * length < math.min(THROW_CLEAR, length * 0.8) then
        Stats.Add("grenadePathHolds")
        return false
    end
    local selfClear = impact and IMPACT_SELF_CLEAR or SELF_CLEAR
    local tx, tz = point.x - feet.x, point.z - feet.z
    local tLen = math.max(math.sqrt(tx * tx + tz * tz), 1e-3)
    local ux, uz = tx / tLen, tz / tLen
    local function holds(entry)
        local p = entry.position
        if (p.x - point.x) ^ 2 + (p.z - point.z) ^ 2 < TEAM_CLEAR * TEAM_CLEAR then
            return true
        end
        local dx, dz = p.x - feet.x, p.z - feet.z
        local dSq = dx * dx + dz * dz
        if dSq < selfClear * selfClear then
            local d = math.sqrt(dSq)
            -- Only block if the nearby teammate is in front of the thrower (not behind/beside)
            if d < 1.5 or (dx * ux + dz * uz) / d > 0.15 then
                return true
            end
        end
        return false
    end
    for _, entry in ipairs(alive) do
        if entry.team == team and entry.id ~= myId and not entry.inVehicle and holds(entry) then
            Stats.Add("grenadeTeamHolds")
            return false
        end
    end
    -- (Downed teammates too - not in the alive list.)
    for _, entry in ipairs(Perception.Downed()) do
        if entry.team == team and holds(entry) then
            Stats.Add("grenadeTeamHolds")
            return false
        end
    end
    state.timer, state.point, state.pressed = THROW_WINDOW, point, false
    state.launcher, state.smoke = false, false
    state.countBefore = count
    state.checkAt = Clock.now + 2.5
    state.cooldown = 11 + math.random() * 9
    Stats.Add("grenadeThrowsStarted")
    Stats.Add("grenadeThrows_" .. info.kind)
    Log.Limited("grenade throw", string.format("%s throws %s (%s) - %s, %.0f m away, %d left", bot.name,
        info.name:match("[^/]+$") or info.name, info.kind, reason,
        math.sqrt((point.x - feet.x) ^ 2 + (point.z - feet.z) ^ 2), count))
    return true
end

-- The bot carries an AT grenade and may throw it now.
function Grenades.CanAntiTank(bot, soldier)
    local state = bot.grenades
    if state.timer > 0 or state.cooldown > 0 then
        return false
    end
    local info = infoOf(bot, soldier, GRENADE_SLOT)
    return info ~= nil and info.kind == "antitank" and Weapon.SlotRounds(soldier, GRENADE_SLOT) > 0
end

-- An AT grenade thrown at armour at `point` (AntiTank picks it). True when it started.
function Grenades.TryAntiTank(bot, soldier, point, reason)
    if not Grenades.CanAntiTank(bot, soldier) then
        return false
    end
    local state = bot.grenades
    local info = infoOf(bot, soldier, GRENADE_SLOT)
    state.timer, state.point, state.pressed = THROW_WINDOW, point, false
    state.launcher, state.smoke = false, false
    state.countBefore = Weapon.SlotRounds(soldier, GRENADE_SLOT)
    state.checkAt = Clock.now + 2.5
    state.cooldown = 11 + math.random() * 9
    Stats.Add("grenadeThrowsStarted")
    Stats.Add("grenadeThrows_antitank")
    Log.Limited("grenade throw", string.format("%s throws %s (antitank) - %s, %d left", bot.name,
        info.name:match("[^/]+$") or info.name, reason, state.countBefore))
    return true
end

-- Each tick: timers, the throw in progress (aim the arc, press, hold still) and its outcome by the game's own count.
-- me: Combat's { feet, eyeHeight, fwdX, fwdZ }.
function Grenades.Update(bot, soldier, me, deltaTime)
    local state = bot.grenades
    state.cooldown -= deltaTime
    state.smokeCooldown -= deltaTime
    if state.checkAt and Clock.now >= state.checkAt then
        state.checkAt = nil
        local slot = state.launcher and LAUNCHER_SLOT or GRENADE_SLOT
        local after = Weapon.SlotRounds(soldier, slot)
        local left = state.countBefore > 0 and after >= 0 and after < state.countBefore
        local prefix = state.smoke and "smoke" or "grenade"
        Stats.Add(prefix .. (left and "ThrowsLeftHand" or state.pressed and "ThrowsPressedNotThrown" or "ThrowsNeverPressed"))
        Log.Limited("grenade outcome", string.format("%s %s: %s (slot %d count %d -> %d)", bot.name,
            state.launcher and "smoke launcher" or state.smoke and "smoke throw" or "throw",
            left and "it left" or state.pressed and "pressed, but the count didn't drop" or "never pressed (not facing in time)",
            slot, state.countBefore, after))
    end
    if state.timer <= 0 then
        return false
    end
    state.timer -= deltaTime
    local info = infoOf(bot, soldier, state.launcher and LAUNCHER_SLOT or GRENADE_SLOT)
    local feet = me.feet
    local tx, tz = state.point.x - feet.x, state.point.z - feet.z
    local th = math.max(math.sqrt(tx * tx + tz * tz), 0.5)
    local facing = (me.fwdX * tx + me.fwdZ * tz) / th
    local cross = (me.fwdX * tz - me.fwdZ * tx) / th
    local steer = bot.steer
    local step = Aiming.TURN_RATE * 1.5 * deltaTime
    local height = state.point.y - (feet.y + 1.6) -- (standing eye height)
    local pitch = Aiming.PITCH_SIGN * (state.launcher and rocketPitch(th, height) or throwPitch(info, th, height))
    steer.viewYaw = Aiming.Wrap(steer.viewYaw + math.clamp(math.atan2(cross, facing), -step, step))
    steer.viewPitch += math.clamp(pitch - steer.viewPitch, -step, step)
    local action = bot.action
    if state.launcher then
        -- The smoke launcher: out with the slot-5 key (retried if not drawn yet), sights up, fire only once deployed, gun back.
        local elapsed = LAUNCHER_WINDOW - state.timer
        local weapons = soldier.weaponsComponent
        local inHand = weapons ~= nil and weapons.currentWeaponSlot == LAUNCHER_SLOT
        if inHand then
            state.inHandAt = state.inHandAt or elapsed
        elseif not state.firedAt then
            state.inHandAt = nil
        end
        if not inHand and not state.firedAt and elapsed < 1.65 then
            action.gadget2 = math.fmod(elapsed, 0.5) < 0.15
        end
        local launcherWeapon = inHand and (weapons.currentWeapon or (weapons.weapons and weapons.weapons[LAUNCHER_SLOT + 1]))
        local weaponState = launcherWeapon and launcherWeapon.weaponState
        local ready = inHand and state.inHandAt ~= nil and (elapsed - state.inHandAt) >= 0.45
            and (weaponState == nil or weaponState > Weapon.STATE_ALT_DEPLOY)
        action.zoom = inHand and elapsed > 0.6 and elapsed < 2.15 and (not state.firedAt or elapsed < state.firedAt + 0.15)
        if ready and not state.firedAt and elapsed > 1.1 and elapsed < 2.15 and facing > 0.97 then
            state.firedAt = elapsed
        end
        local fire = inHand and state.firedAt ~= nil and elapsed < state.firedAt + 0.15
        action.fire = fire
        state.pressed = state.pressed or fire
        local backSlot = (bot.combat and bot.combat.onSidearm) and 2 or 1
        local backAt = state.firedAt and (state.firedAt + 0.65) or 2.50
        action.selectWeapon = (elapsed >= backAt and elapsed < backAt + 0.15) and backSlot or action.selectWeapon
        if elapsed >= backAt + 0.15 then
            state.timer = 0
        end
        return true
    end
    -- Press once aligned with the target point, leaving 0.25 s at the end for the animation to release.
    local press = state.timer > 0.25 and facing > 0.88
    action.throwGrenade = press
    state.pressed = state.pressed or press
    return true
end

-- What the bot can smoke with now: grenade (a smoke grenade, throw cooldown over, not reviving), launcher (the rifle
-- smoke launcher in slot 5 with a round). Returns the two booleans.
local function smokeSources(bot, soldier)
    local state = bot.grenades
    local grenadeName = bot.loadoutNames and bot.loadoutNames[GRENADE_SLOT] or ""
    local grenade = grenadeName:find("Smoke", 1, true) ~= nil and Weapon.SlotRounds(soldier, GRENADE_SLOT) > 0
        and state.cooldown <= 0 and state.timer <= 0 and not (bot.revive and bot.revive.started)
    local launcherName = bot.loadoutNames and bot.loadoutNames[LAUNCHER_SLOT] or ""
    local launcher = launcherName:find("Rifle_Smoke", 1, true) ~= nil and Weapon.SlotRounds(soldier, LAUNCHER_SLOT) ~= 0
    return grenade, launcher
end

-- Starts a smoke at point from source ("grenade" / "launcher"): the throw or the launcher shot runs in Grenades.Update.
-- A smoke grenade is a throw (the 15-25 s throw cooldown); the launcher is a gear action.
local function startSmoke(bot, soldier, point, source)
    local state = bot.grenades
    local launcher = source == "launcher"
    state.timer = launcher and LAUNCHER_WINDOW or THROW_WINDOW
    state.launcher, state.smoke, state.point, state.pressed, state.inHandAt, state.firedAt = launcher, true, point, false, nil, nil
    state.countBefore = Weapon.SlotRounds(soldier, launcher and LAUNCHER_SLOT or GRENADE_SLOT)
    state.checkAt = Clock.now + (launcher and 3.2 or 2.5)
    if not launcher then
        state.cooldown = 11 + math.random() * 9
    end
    Stats.Add(launcher and "smokeLaunches" or "smokeThrows")
end

-- Rush: a defender going in on its armed objective smokes the objective itself, blocking the guards' sight.
-- The caller limits it to one per objective every 15 s. True when one started.
function Grenades.SmokeAt(bot, soldier, point, why)
    if bot.grenades.timer > 0 then
        return false
    end
    -- (The grenade ignores the smoke cooldown; the launcher needs it over, and restarts it.)
    local grenade, launcher = smokeSources(bot, soldier)
    local source = grenade and "grenade" or (launcher and bot.grenades.smokeCooldown <= 0) and "launcher" or nil
    if not source then
        return false
    end
    if source == "launcher" then
        bot.grenades.smokeCooldown = 30
    end
    startSmoke(bot, soldier, point, source)
    Log.Limited("smoke use", string.format("%s %s - %s", bot.name, source == "launcher" and "firing its smoke launcher" or "throwing smoke", why))
    return true
end

-- Smoke cover: an enemy seen lately and pinned down (suppression over 0.7) or reviving within 20 m - smoke half way
-- toward the enemy (8 m at most). 30 s between smokes. True when one started.
function Grenades.TrySmoke(bot, soldier, combat, me)
    local state = bot.grenades
    if state.timer > 0 or state.smokeCooldown > 0 or not combat.lastSeen or combat.lastSeenTimer <= 0 then
        return false
    end
    local revive = bot.revive
    local reviving = revive ~= nil and (revive.position.x - me.feet.x) ^ 2 + (revive.position.z - me.feet.z) ^ 2 < 400
    if combat.suppression <= 0.7 and not reviving then
        return false
    end
    -- The smoke grenade first (a throw: its cooldown and the revive rule apply), else the launcher; 30 s either way.
    local grenade, launcherReady = smokeSources(bot, soldier)
    local source = grenade and "grenade" or launcherReady and "launcher" or nil
    if not source then
        return false
    end
    local launcher = source == "launcher"
    state.smokeCooldown = 30
    local anchor = reviving and revive.position or me.feet
    local dx, dz = combat.lastSeen.x - anchor.x, combat.lastSeen.z - anchor.z
    local d = math.max(math.sqrt(dx * dx + dz * dz), 1.0)
    local out = math.min(8.0, d * 0.5) / d
    local point = vector.create(anchor.x + dx * out, me.feet.y, anchor.z + dz * out)
    startSmoke(bot, soldier, point, source)
    Log.Limited("smoke use", string.format("%s %s - %s (suppression %.2f), %.0f m out toward the enemy", bot.name,
        launcher and "firing its smoke launcher" or "throwing smoke", reviving and "covering a revive" or "pinned down",
        combat.suppression, math.min(8.0, d * 0.5)))
    return true
end

-- Attack trigger with no enemy in sight: hit in the last second by an unseen attacker 10-32 m away, 1.5 chances a second
-- (thrown toward it, ~2 m off).
function Grenades.Consider(bot, soldier, combat, me, alive, deltaTime)
    if combat.attackerTimer > 4.0 and combat.attackerId then
        local attacker = Perception.Find(alive, combat.attackerId)
        if attacker and not attacker.inVehicle then
            local p = attacker.position
            local d = math.sqrt((p.x - me.feet.x) ^ 2 + (p.z - me.feet.z) ^ 2)
            if d > 10 and d < 32 and math.random() < 1.5 * deltaTime then
                local point = vector.create(p.x + Aiming.Normal(2.0), p.y, p.z + Aiming.Normal(2.0))
                if tryAttack(bot, soldier, point, "unseen attacker in cover", alive) then
                    return true
                end
            end
        end
    end
    return false
end

-- During the last-seen watch: a randomized grenade at the watched spot 8-34 m away to flush out enemies in cover.
function Grenades.Flush(bot, soldier, combat, me, alive, deltaTime)
    local p = combat.lastSeen
    local d = math.sqrt((p.x - me.feet.x) ^ 2 + (p.z - me.feet.z) ^ 2)
    return d > 8.5 and d < 34.0 and combat.lastSeenTimer > 0.25 and combat.lastSeenTimer < 2.6
        and math.random() < 1.25 * deltaTime
        and tryAttack(bot, soldier, p, "enemy in cover, at its last known position", alive)
end

-- Randomized offensive grenade during active combat/assaults (aleatorio y no siempre):
-- Each engagement rolls once whether this bot decides to use a grenade, then throws when a clean opening appears.
function Grenades.TryAttackEnemy(bot, soldier, combat, me, target, aim, alive, deltaTime)
    local state = bot.grenades
    if state.timer > 0 or state.cooldown > 0 or (bot.revive and bot.revive.started) then
        return false
    end
    if combat.reactionTimer > 0 or combat.burstShotsLeft > 0 or (bot.action and bot.action.reload) then
        return false
    end
    local d = aim.distance
    if d < 9.5 or d > 34.0 then
        return false
    end
    local health = Perception.HealthFraction(soldier.health, soldier.maxHealth)
    if health < 0.35 then
        return false
    end
    -- Roll once per target engagement so throws feel organic and unpredictable (never every time).
    if combat.grenadeEngageId ~= target.id then
        combat.grenadeEngageId = target.id
        local temp = combat.temperament or "skirmisher"
        local baseProb = temp == "rusher" and 0.42 or temp == "skirmisher" and 0.34 or 0.24
        if combat.aimHead or Perception.IsProne(target.pose) or target.pose == 1 then
            baseProb += 0.22 -- enemy behind cover / crouched / prone: much higher incentive to lob a grenade
        end
        -- Count enemies clustered within 6 m of the target
        local cluster = 0
        local tp = target.position
        for _, other in ipairs(alive) do
            if other.team ~= me.team and other.id ~= target.id and not other.inVehicle then
                local dx, dz = other.position.x - tp.x, other.position.z - tp.z
                if dx * dx + dz * dz < 36.0 then
                    cluster += 1
                end
            end
        end
        if cluster >= 1 then
            baseProb = math.min(0.75, baseProb + 0.18 * cluster)
        end
        combat.grenadeWillThrow = math.random() < baseProb
        combat.grenadeDelay = 0.35 + math.random() * 1.4
    end
    if not combat.grenadeWillThrow then
        return false
    end
    combat.grenadeDelay = (combat.grenadeDelay or 0) - deltaTime
    if combat.grenadeDelay > 0 then
        return false
    end
    local tp = target.position
    local leadT = math.clamp(d / 24.0, 0.25, 0.85)
    local point = vector.create(
        tp.x + (combat.targetVelX or 0) * leadT + Aiming.Normal(1.1),
        tp.y,
        tp.z + (combat.targetVelZ or 0) * leadT + Aiming.Normal(1.1)
    )
    combat.grenadeWillThrow = false -- consume this engagement's roll whether path holds or succeeds
    return tryAttack(bot, soldier, point, combat.aimHead and "assaulting enemy in cover" or "offensive assault grenade", alive)
end

-- Randomized grenade lobbed into a contested or enemy-occupied objective while storming in (11-32 m out).
function Grenades.TryObjectiveAssault(bot, soldier, combat, me, objectivePos, alive, deltaTime)
    local state = bot.grenades
    if state.timer > 0 or state.cooldown > 0 or not objectivePos or (bot.revive and bot.revive.started) then
        return false
    end
    local dx, dz = objectivePos.x - me.feet.x, objectivePos.z - me.feet.z
    local d = math.sqrt(dx * dx + dz * dz)
    if d < 11.0 or d > 32.0 then
        return false
    end
    if math.random() >= 0.24 * deltaTime then
        return false
    end
    local spotted = Perception.NearestSpotted(me.team, objectivePos, 8.0, 14.0)
    if not spotted then
        return false
    end
    local point = vector.create(spotted.x + Aiming.Normal(1.3), spotted.y, spotted.z + Aiming.Normal(1.3))
    return tryAttack(bot, soldier, point, "assaulting contested objective", alive)
end

return Grenades
