local _, WBF = ...

WBF.Events = {}

WBF.EventType = {
    ItemLevel = "itemLevel",
    Level = "level",
    BossKill = "bossKill",
    InstanceEnter = "instanceEnter",
    Quest = "quest",
    WorldQuest = "worldQuest",
    WorldEvent = "worldEvent",
    Achievement = "achievement",
    Mount = "mount",
    Pet = "pet",
    PetBattle = "petBattle",
    Appearance = "appearance",
    HousingDecor = "housingDecor",
    HousingAcquire = "housingAcquire",
    HousingXP = "housingXP",
    MythicPlus = "mythicPlus",
    Reputation = "reputation",
    Renown = "renown",
    Delve = "delve",
    Profession = "profession",
    Prey = "prey",
    Resource = "resource",
    RareKill = "rareKill",
    Craft = "craft",
    WeaponSkill = "weaponSkill",
}

WBF.Category = {
    Progress = "progress",
    Instance = "instance",
    Quest = "quest",
    Achievement = "achievement",
    Collection = "collection",
    Reputation = "reputation",
    Profession = "profession",
    Prey = "prey",
    Resource = "resource",
}

local MAX_EVENTS = 8000
local TRIM_TO = 7000

-- Repeats of the same thing close together (twenty "Crafted: Heavy Leather"
-- in a row) read as one line with a count. Gaps longer than this start a new
-- line.
local COLLAPSE_GAP = 15 * 60

local function IsSkillUp(event)
    local meta = type(event.meta) == "table" and event.meta or {}
    return meta.skillUp == true and type(meta.profession) == "string" and type(event.previous) == "number" and type(event.new) == "number"
        and (event.eventType == WBF.EventType.Profession or event.eventType == WBF.EventType.WeaponSkill)
end

local function CollapseKey(event)
    local meta = type(event.meta) == "table" and event.meta or {}
    local who = tostring(event.guid or "")
    local kind = tostring(event.eventType or "")
    if IsSkillUp(event) then
        -- Each rank is its own line ("Staves 92 -> 93"), so key on the skill.
        return who .. "|" .. kind .. "|skill|" .. meta.profession
    end
    if event.eventType == WBF.EventType.Craft then
        -- The label carries the quantity, so key crafts on what was made.
        local made = meta.itemID or meta.itemName or meta.recipeID or meta.recipeName
        if made == nil then
            return nil
        end
        return who .. "|craft|" .. tostring(made) .. "|" .. tostring(meta.craftingQuality or "") .. "|" .. tostring(meta.profession or "")
    end
    local label = meta.eventLabel or event.text
    if type(label) ~= "string" or label == "" then
        return nil
    end
    return who .. "|" .. kind .. "|" .. label .. "|" .. tostring(meta.detail or "")
end

local function CopyTable(source)
    local copy = {}
    for key, value in pairs(source or {}) do
        copy[key] = value
    end
    return copy
end

local function MergedEvent(group)
    local newest = group[1]
    local merged = CopyTable(newest)
    local meta = CopyTable(newest.meta)
    merged.meta = meta
    merged.count = #group
    merged.firstAt = group[#group].at
    merged.merged = group

    local label
    if newest.eventType == WBF.EventType.Craft then
        local quantity = 0
        for index = 1, #group do
            local each = group[index].meta and group[index].meta.quantity
            quantity = quantity + ((type(each) == "number" and each > 0) and each or 1)
        end
        meta.quantity = quantity
        local name = meta.itemName or meta.recipeName or "Item"
        label = "Crafted: " .. name .. " x" .. tostring(quantity)
    elseif IsSkillUp(newest) then
        local oldest = group[#group]
        local progression = WBF.Format and WBF.Format.Progression
        local range = progression and progression(oldest.previous, newest.new) or (oldest.previous .. " -> " .. newest.new)
        merged.previous = oldest.previous
        merged.new = newest.new
        merged.delta = newest.new - oldest.previous
        meta.detail = oldest.previous .. " -> " .. newest.new
        merged.text = meta.profession .. "  " .. range
        return merged
    else
        label = (meta.eventLabel or newest.text or "") .. "  (x" .. tostring(#group) .. ")"
    end
    merged.text = label
    meta.eventLabel = label
    return merged
end

-- Takes a newest-first list of events and returns a new list where runs of
-- the same event close together become a single entry. A merged entry is a
-- copy of the newest one with `count`, `firstAt` and `merged` (the originals)
-- set; its text and meta.eventLabel show the count. Lone events are returned
-- as they are.
function WBF.Events.Collapse(list)
    local out = {}
    local group, groupKey
    local function flush()
        if group then
            out[#out + 1] = #group > 1 and MergedEvent(group) or group[1]
        end
        group, groupKey = nil, nil
    end
    for index = 1, #(list or {}) do
        local event = list[index]
        local key = CollapseKey(event)
        local oldest = group and group[#group]
        if key and key == groupKey and math.abs((oldest.at or 0) - (event.at or 0)) <= COLLAPSE_GAP then
            group[#group + 1] = event
        else
            flush()
            group = { event }
            groupKey = key
        end
    end
    flush()
    return out
end

function WBF.Events.Add(partial)
    if not WBF.Database.IsReady() then
        return nil
    end

    if partial.dedupeKey and WBF.Database.HasDedupe(partial.dedupeKey) then
        return nil
    end

    local character = WBF.Characters.GetCurrent()
    local session = WBF.Sessions.Touch()
    local db = WBF.Database.Get()

    local event = {
        id = WBF.Database.AllocEventId(),
        at = partial.at or WBF.Time.Now(),
        sessionId = partial.sessionId or (session and session.id) or nil,
        guid = partial.guid or (character and character.guid) or nil,
        category = partial.category,
        eventType = partial.eventType,
        previous = partial.previous,
        new = partial.new,
        delta = partial.delta,
        text = partial.text or "",
        meta = partial.meta or {},
        sample = partial.sample,
    }

    db.events[#db.events + 1] = event
    if partial.dedupeKey then
        if partial.dedupeTransient then
            WBF.Database.MarkDedupe(partial.dedupeKey, event.at or WBF.Time.Now())
        else
            WBF.Database.MarkDedupe(partial.dedupeKey)
        end
    end

    if #db.events > MAX_EVENTS then
        local fresh = {}
        local startAt = #db.events - TRIM_TO + 1
        for index = 1, startAt - 1 do
            if WBF.Database.NotePruned and type(db.events[index]) == "table" then
                WBF.Database.NotePruned(db.events[index].at)
            end
            if WBF.Database.FoldDiscardedEvent then
                WBF.Database.FoldDiscardedEvent(db.events[index])
            end
        end
        for index = startAt, #db.events do
            fresh[#fresh + 1] = db.events[index]
        end
        db.events = fresh
    end

    WBF.Debug.Log(event.eventType, event.text)
    if WBF.Aggregator and WBF.Aggregator.MarkDirty then
        WBF.Aggregator.MarkDirty()
    end
    if WBF.UI and WBF.UI.RequestRefresh then
        WBF.UI.RequestRefresh()
    end
    return event
end
