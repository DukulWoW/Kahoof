-- Kahoof Core/Channels.lua: which chat channel an audience is, who is in it, and whether we may send (S8)
-- networking.md (Channel choice, Restrictions). The one place that names a
-- channel string: no other code writes "PARTY" or "GUILD".
--
-- Two audiences (game-engine.md): "group" (party, raid or instance group) and
-- "guild". A group's channel is read again at every send, so a party turned
-- into a raid mid-quiz keeps playing. Never CHANNEL (Forever drops it).
--
--   Channels.ForAudience(audience) -> "INSTANCE_CHAT" | "RAID" | "PARTY" | "GUILD" | nil
--   Channels.GroupKeys()           -> the player keys in your group, you included;
--                                     second value: how many members are not known yet
--   Channels.InGroupOnline(key)    -> true: that player is in your group and online
--   Channels.Locked()              -> true while the game blocks addon messages
--                                     (an encounter, Mythic+, a PvP match)
--   Channels.CanSend()             -> true | false, "trial"
--
-- Bus message (Core/Events.lua): ChatLockdown (locked), when the lockdown
-- starts or ends; Host.OnLockdown / Player.OnLockdown (locked) are called
-- too (S10). ADDON_RESTRICTION_STATE_CHANGED fires for other things too
-- (type 0 came on its own on Forever, likely combat), and Retail's type
-- numbers are not measured yet: so the state is read from
-- InChatMessagingLockdown on every such event, never from its payload.

local _, KHF = ...

local Channels = {}
KHF.Channels = Channels

function Channels.ForAudience(audience)
    if audience == "guild" then
        return IsInGuild() and "GUILD" or nil
    elseif audience == "group" then
        -- an LFG / LFR / battleground group: PARTY and RAID do not reach it
        if LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then return "INSTANCE_CHAT" end
        -- in a raid, RAID only: a PARTY send from a raid is never delivered (W10)
        if IsInRaid() then return "RAID" end
        if IsInGroup() then return "PARTY" end
    end
    return nil
end

-- A member still loading (after a zone change or a join, when GROUP_ROSTER_UPDATE
-- fires) has the name "Unknown": left out and counted, so no caller reads that
-- member as gone (ALL-89, 2026-12-09). Callers skip departures while unknown > 0.
local function AddUnit(out, unit)
    local key = KHF.UnitKey(unit)   -- nil while the name is "Unknown"
    if not key then return 1 end
    out[#out + 1] = key
    return 0
end

function Channels.GroupKeys()
    local out, unknown = {}, 0
    if IsInRaid() then
        for i = 1, GetNumGroupMembers() do
            unknown = unknown + AddUnit(out, "raid" .. i)   -- the raid units include you
        end
    else
        unknown = unknown + AddUnit(out, "player")
        for i = 1, GetNumSubgroupMembers() do
            unknown = unknown + AddUnit(out, "party" .. i)
        end
    end
    return out, unknown
end

-- A host gone quiet but still here and online is locked down (an encounter,
-- a key, a PvP match), not lost (ALL-91)
function Channels.InGroupOnline(key)
    if not key or not IsInGroup() then return false end
    local raid = IsInRaid()
    for i = 1, raid and GetNumGroupMembers() or GetNumSubgroupMembers() do
        local unit = (raid and "raid" or "party") .. i
        if KHF.UnitKey(unit) == key then return UnitIsConnected(unit) and true or false end
    end
    return false
end

-- One value on Forever, (locked, reason) on Retail since 12.0.5
function Channels.Locked()
    local f = C_ChatInfo and C_ChatInfo.InChatMessagingLockdown
    if not f then return false end
    local ok, locked = pcall(f)
    return ok and locked == true
end

-- Trial (and Veteran) accounts cannot send addon messages on either client
function Channels.CanSend()
    if (IsTrialAccount and IsTrialAccount()) or (IsVeteranTrialAccount and IsVeteranTrialAccount()) then
        return false, "trial"
    end
    return true
end

local wasLocked = false
local function OnRestriction()
    local now = Channels.Locked()
    if now ~= wasLocked then
        wasLocked = now
        KHF.SendMessage("ChatLockdown", now)
        -- the engine (S10): the host holds its quiz, the player knows it is deaf
        if KHF.Host then KHF.Host.OnLockdown(now) end
        if KHF.Player then KHF.Player.OnLockdown(now) end
    end
end
-- a /reload inside an encounter starts locked: read it once at login, no message
KHF.RegisterEvent("PLAYER_LOGIN", function() wasLocked = Channels.Locked() end)
pcall(KHF.RegisterEvent, "ADDON_RESTRICTION_STATE_CHANGED", OnRestriction)
