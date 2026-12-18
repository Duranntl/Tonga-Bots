-- Multiplayer-style gamer bot names, an idea taken from another Battlefield bot mod's roster.
-- Plain ASCII (BFV scoreboard font), strictly <= 16 characters, with clan tags and unique tracking.

local BotNames = {}

-- Clan tags seen in the scoreboard (3-4 letters so tag + name fits cleanly within 16 chars)
local CLAN_TAGS = {
    "[APO]", "[RHO]", "[ZETA]", "[BETA]", "[ALPHA]", "[APEX]", "[VEX]", "[KRA]", "[NOVA]", "[IRON]"
}

-- Direct standalone gamer tags & handles in that style + matching Battlelog-style handles
local STANDALONE_HANDLES = {
    "SlemZLtN", "Evertzzon", "Golonka", "candymoNster", "RueDkatrine", "HerrRandig",
    "SICKnezz", "TraunMull", "RalfEvertsson", "Mandariny25", "Durannnt", "SnakeSnake",
    "FoxyTitan", "ItchyCow", "Der Wildcat", "Chaos Flipper", "Sugar Pet", "Worthy Seal",
    "Alpha Beaver", "Ivory Titan", "Slimy Fever", "Cute Pony", "El Sheep", "El Eagle",
    "Moron Richy", "King Stoned", "Unique Hound", "Solid Harmony", "Color Prince",
    "Pointless Lamb", "Jockey Dreaded", "Tapir Stony", "Hawk Blue", "Ibis Lone",
    "Dingo Skilled", "Beaver Solid", "Gold Mustang", "Richy Tapir", "Gutsy Doggy",
    "Drunken Koala", "Bitter Walrus", "Lucky Chipmunk", "Skinny Doe", "Sleepy King",
    "Kitten Intense", "KrazedViper", "NoxShadow", "Valkyrie99", "KrypTonian", "ZeroCool_X",
    "FrostBite77", "Maverick_ZA", "RaptorClaw", "Stryker_NL", "BansheeQueen", "GrimReaperX",
    "TacticalPotato", "SaltyPretzel", "WaffleStomp", "TurboSloth", "AngryBadger", "SilentFox"
}

-- Adjectives & prefixes used to compose authentic two-word gamer handles
local ADJECTIVES = {
    "Lucky", "Skinny", "Drunken", "Bitter", "Moron", "Willy", "Richy", "Lone",
    "King", "Intense", "Pointless", "Gutsy", "Gold", "Sleepy", "Chaos", "Sugar",
    "Worthy", "Solid", "Foxy", "Mellow", "Skilled", "Small", "Rare", "Cute",
    "Hidden", "Unique", "Color", "Helpless", "Screaming", "Slimy", "Ivory",
    "Freaky", "Alpha", "Dreaded", "Polar", "Pure", "Stony", "Strong", "Fast",
    "Rusty", "Silent", "Toxic", "Mad", "Crazy", "Lazy", "Swift", "Grumpy", "Wild"
}

-- Animals, nouns & suffixes used to compose authentic two-word gamer handles
local NOUNS = {
    "Chipmunk", "Doe", "Koala", "Walrus", "Richy", "Hurricane", "Alligator", "Ibis",
    "Mandrill", "Panda", "Stoned", "Kitten", "Mutant", "Hawk", "ItchyCow", "Eagle",
    "Antelope", "Doggy", "Mustang", "Lion", "Tapir", "Wildcat", "Flipper", "Pet",
    "Seal", "Beaver", "Titan", "Viper", "Dingo", "King", "Panther", "Pony",
    "Sheep", "Puma", "Hound", "Harmony", "Prince", "Baboon", "Snake", "Fever",
    "Lamb", "Jockey", "Cat", "Bear", "Iris", "Badger", "Falcon", "Wolf", "Shark"
}

local usedNames = {}

local function pick(list)
    return list[math.random(#list)]
end

-- Fits a candidate name + optional clan tag strictly within BFV's 16-character scoreboard limit.
local function fitScoreboard(rawName, wantTag)
    if wantTag then
        local tag = pick(CLAN_TAGS)
        local full = tag .. rawName
        if #full <= 16 then
            return full
        end
        -- Try a shorter 3-letter tag if a 4-letter tag pushed it to 17 chars
        local shortTags = { "[DICE]", "[RHO]", "[VEX]", "[KRA]" }
        local shortFull = pick(shortTags) .. rawName
        if #shortFull <= 16 then
            return shortFull
        end
    end
    if #rawName <= 16 then
        return rawName
    end
    return rawName:sub(1, 16)
end

local function buildCandidate()
    local roll = math.random(100)
    local wantTag = math.random(100) <= 68 -- ~68% carry a clan tag like [TAU], [RHO], [ZETA], [BETA]

    if roll <= 35 then
        -- 35%: Direct signature gamer handle (e.g. "[TAU]Lucky Chipmunk", "SlemZLtN", "candymoNster")
        local handle = pick(STANDALONE_HANDLES)
        -- Handles with mixed-case/numbers like SlemZLtN or Evertzzon look best without tags most of the time
        if handle:match("[%d]") or handle:match("[a-z][A-Z]") then
            wantTag = math.random(100) <= 20
        end
        return fitScoreboard(handle, wantTag)
    elseif roll <= 75 then
        -- 40%: Two-word spaced gamer tag (e.g. "[RHO]Bitter Antelope", "[ZETA]Sleepy King", "[TAU]Sugar Alligator")
        local adj = pick(ADJECTIVES)
        local noun = pick(NOUNS)
        local combo = adj .. " " .. noun
        -- If too long with spaces, join in CamelCase (e.g. "FoxyTitan", "DrunkenMandrill")
        if #combo > 13 and wantTag then
            combo = adj .. noun
        end
        return fitScoreboard(combo, wantTag)
    else
        -- 25%: CamelCase or inverted pair (e.g. "[BETA]FoxyTitan", "[TAU]Tapir Stony", "[RHO]Hawk Blue")
        local adj = pick(ADJECTIVES)
        local noun = pick(NOUNS)
        local combo = (math.random(0, 1) == 1) and (adj .. noun) or (noun .. " " .. adj)
        return fitScoreboard(combo, wantTag)
    end
end

-- Generates a unique gamer-style bot name (<= 16 plain ASCII chars).
function BotNames.Generate()
    for _ = 1, 25 do
        local candidate = buildCandidate()
        if not usedNames[candidate] then
            usedNames[candidate] = true
            return candidate
        end
    end
    -- Fallback if almost all combinations were somehow exhausted
    local fallback = buildCandidate()
    return fallback
end

-- Optional reset helper if called on map reload
function BotNames.Reset()
    usedNames = {}
end

return BotNames
