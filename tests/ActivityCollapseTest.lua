-- Repeated activity (crafts and the like) collapses into one counted line.
--   lua tests/ActivityCollapseTest.lua

local script = arg and arg[0] or "tests/ActivityCollapseTest.lua"
local root = script:match("^(.*)[/\\][Tt]ests[/\\]") or "."

local WBF = {}
local chunk = assert(loadfile(root .. "/Core/Events.lua"))
chunk("WarbandFYI", WBF)

local failures = 0
local function check(name, condition, detail)
    if condition then
        print("PASS  " .. name)
        return
    end
    failures = failures + 1
    print("FAIL  " .. name .. (detail and ("  " .. detail) or ""))
end

local function craft(at, name, quantity, guid)
    return {
        at = at, guid = guid or "A", eventType = "craft",
        text = "Crafted: " .. name .. (quantity > 1 and (" x" .. quantity) or ""),
        meta = { itemID = name, itemName = name, quantity = quantity, profession = "Leatherworking", detail = "Leatherworking" },
    }
end

-- Newest first, as the views sort them.
local list = {}
for index = 1, 20 do
    list[#list + 1] = craft(10000 - index * 30, "Heavy Leather", 1)
end
local out = WBF.Events.Collapse(list)
check("twenty crafts become one line", #out == 1, tostring(#out))
check("craft label sums quantity", out[1].text == "Crafted: Heavy Leather x20", out[1].text)
check("meta label matches", out[1].meta.eventLabel == out[1].text)
check("count and range kept", out[1].count == 20 and out[1].at == list[1].at and out[1].firstAt == list[20].at)
check("originals untouched", list[1].text == "Crafted: Heavy Leather" and list[1].meta.eventLabel == nil)

out = WBF.Events.Collapse({ craft(1000, "Rugged Leather", 2), craft(990, "Rugged Leather", 2) })
check("multi-output crafts sum", out[1].text == "Crafted: Rugged Leather x4", out[1].text)

out = WBF.Events.Collapse({ craft(5000, "Heavy Leather", 1), craft(1000, "Heavy Leather", 1) })
check("long gap starts a new line", #out == 2)

out = WBF.Events.Collapse({ craft(1000, "Heavy Leather", 1), craft(990, "Heavy Leather", 1, "B") })
check("other characters stay separate", #out == 2)

out = WBF.Events.Collapse({
    craft(1000, "Heavy Leather", 1), craft(990, "Thick Armor Kit", 1), craft(980, "Heavy Leather", 1),
})
check("only adjacent repeats merge", #out == 3)

local function quest(at, text, eventType)
    return { at = at, guid = "A", eventType = eventType or "quest", text = text, meta = {} }
end
out = WBF.Events.Collapse({ quest(1000, "Looted: Linen Cloth", "resource"), quest(990, "Looted: Linen Cloth", "resource"), quest(980, "Quest completed: X") })
check("other repeats merge with a count", #out == 2 and out[1].text == "Looted: Linen Cloth  (x2)", out[1] and out[1].text)
check("lone event returned as-is", out[2].count == nil and out[2].text == "Quest completed: X")

local function skill(at, name, previous, new)
    return { at = at, guid = "A", eventType = "weaponSkill", text = name .. "  " .. previous .. " -> " .. new,
        previous = previous, new = new, delta = new - previous,
        meta = { profession = name, skillUp = true, eventLabel = name .. " increased", detail = previous .. " -> " .. new } }
end
out = WBF.Events.Collapse({ skill(1000, "Staves", 94, 95), skill(990, "Staves", 93, 94), skill(980, "Staves", 92, 93) })
check("skill-ups merge into one range", #out == 1 and out[1].previous == 92 and out[1].new == 95 and out[1].count == 3, out[1] and out[1].text)
check("skill-up range text", out[1].text == "Staves  92 -> 95" and out[1].meta.detail == "92 -> 95", out[1].text)

if failures > 0 then
    os.exit(1)
end
