-- reminders_weapon_enchants.lua
-- Sharpening stones, weightstones and weapon oils, for every class. In Forever
-- they are "Temporary" weapon enchants and sit next to a poison, shaman imbue or
-- warlock stone (those have their own reminders). Both reminders only show while
-- you carry a stone or oil that fits your weapon and helps your class.

local _, ns = ...
local API, L, Action = ns.API, ns.L, ns.Action
local Prepped = ns.Prepped
local format = string.format

local RULE_ID = "general_weapon_enchant" -- also remembers the stone or oil you applied last

-- What an item goes on: SHARP weapons (axes, swords, daggers, polearms), BLUNT
-- ones (maces, staves, fist weapons) or ANY melee weapon. Whom it helps: MELEE
-- (classes that fight in melee) or SPELL (mana users).
local SHARP, BLUNT, ANY = "sharp", "blunt", "any"
local MELEE, SPELL = "melee", "spell"

-- Every stone and oil, in the order a click picks them until you've applied one:
-- the best of each kind first, the ones only meant against undead last.
local ITEMS = {
    { id = 18262, fits = ANY, helps = MELEE },   -- Elemental Sharpening Stone
    { id = 12404, fits = SHARP, helps = MELEE }, -- Dense Sharpening Stone
    { id = 7964, fits = SHARP, helps = MELEE },  -- Solid Sharpening Stone
    { id = 2871, fits = SHARP, helps = MELEE },  -- Heavy Sharpening Stone
    { id = 2863, fits = SHARP, helps = MELEE },  -- Coarse Sharpening Stone
    { id = 2862, fits = SHARP, helps = MELEE },  -- Rough Sharpening Stone
    { id = 12643, fits = BLUNT, helps = MELEE }, -- Dense Weightstone
    { id = 7965, fits = BLUNT, helps = MELEE },  -- Solid Weightstone
    { id = 3241, fits = BLUNT, helps = MELEE },  -- Heavy Weightstone
    { id = 3240, fits = BLUNT, helps = MELEE },  -- Coarse Weightstone
    { id = 3239, fits = BLUNT, helps = MELEE },  -- Rough Weightstone
    { id = 3824, fits = ANY, helps = MELEE },    -- Shadow Oil
    { id = 3829, fits = ANY, helps = MELEE },    -- Frost Oil
    { id = 20749, fits = ANY, helps = SPELL },   -- Brilliant Wizard Oil
    { id = 20750, fits = ANY, helps = SPELL },   -- Wizard Oil
    { id = 20746, fits = ANY, helps = SPELL },   -- Lesser Wizard Oil
    { id = 20744, fits = ANY, helps = SPELL },   -- Minor Wizard Oil
    { id = 20748, fits = ANY, helps = SPELL },   -- Brilliant Mana Oil
    { id = 20747, fits = ANY, helps = SPELL },   -- Lesser Mana Oil
    { id = 20745, fits = ANY, helps = SPELL },   -- Minor Mana Oil
    { id = 23122, fits = ANY, helps = MELEE },   -- Consecrated Sharpening Stone (undead)
    { id = 23123, fits = ANY, helps = SPELL },   -- Blessed Wizard Oil (undead)
}

-- What a weapon takes, by weapon subclass (Enum.ItemWeaponSubclass). Bows, guns,
-- crossbows, wands, thrown weapons and fishing poles take none of them.
local WEAPON_KINDS = {
    [0] = SHARP,  -- one-handed axes
    [1] = SHARP,  -- two-handed axes
    [4] = BLUNT,  -- one-handed maces
    [5] = BLUNT,  -- two-handed maces
    [6] = SHARP,  -- polearms
    [7] = SHARP,  -- one-handed swords
    [8] = SHARP,  -- two-handed swords
    [10] = BLUNT, -- staves
    [13] = BLUNT, -- fist weapons
    [15] = SHARP, -- daggers
}

-- Classes that don't fight in melee: stones (and Shadow or Frost Oil) do nothing for them.
local CASTERS = { MAGE = true, PRIEST = true, WARLOCK = true }

local function Helps(entry)
    if entry.helps == SPELL then return API.UsesMana() end
    return not CASTERS[Prepped:GetPlayerClass()]
end

local function Fits(entry, kind)
    return entry.fits == ANY or entry.fits == kind
end

local function KindOf(inventorySlot)
    local subclass = API.GetEquippedWeaponSubclass(inventorySlot)
    return subclass and WEAPON_KINDS[subclass]
end

-- Which one you applied last: the use spells of the stones and oils you carry,
-- learned from the client once an item's data has loaded, so casting one is
-- remembered (rememberCasts in core.lua).
local USE_SPELLS = { idSet = {} }
local itemByUseSpell, learned = {}, {}

local function LearnUseSpell(itemID)
    if learned[itemID] then return end
    local _, spellID = C_Item.GetItemSpell(itemID)
    if type(spellID) ~= "number" or API.IsSecret(spellID) then return end -- data still loading
    learned[itemID] = true
    USE_SPELLS.idSet[spellID] = true
    itemByUseSpell[spellID] = itemID
end

-- The stone or oil for a weapon of this kind: the one you applied last if you
-- carry it, else the first of ITEMS you carry, counting only what helps your
-- class and what you can use (level). Returns itemID, bag, slot, count, or nil.
local function ChooseItem(kind)
    local remembered = Prepped:GetRememberedSpell(RULE_ID)
    local firstID, firstBag, firstSlot, firstCount
    for _, entry in ipairs(ITEMS) do
        local bag, slot, count = API.FindBagItem(entry.id)
        if bag and Fits(entry, kind) and Helps(entry) and API.CanUseItem(entry.id) then
            LearnUseSpell(entry.id)
            if remembered ~= nil and itemByUseSpell[remembered] == entry.id then return entry.id, bag, slot, count end
            if not firstID then firstID, firstBag, firstSlot, firstCount = entry.id, bag, slot, count end
        end
    end
    return firstID, firstBag, firstSlot, firstCount
end

-- Your weapons, read on each check: the stone or oil for each (itemID, bag,
-- bagSlot, count; itemID is nil without one that fits), whether one is on it
-- (has) and its milliseconds left.
local MAIN, OFF = { slot = API.MAIN_HAND_SLOT }, { slot = API.OFF_HAND_SLOT }

local function ReadHand(hand)
    local subclass = API.GetEquippedWeaponSubclass(hand.slot)
    local kind = subclass and WEAPON_KINDS[subclass]
    hand.isWeapon = subclass ~= nil
    hand.itemID, hand.bag, hand.bagSlot, hand.count, hand.has, hand.msLeft = nil, nil, nil, nil, false, nil
    if kind then hand.itemID, hand.bag, hand.bagSlot, hand.count = ChooseItem(kind) end
    if hand.itemID then hand.has, hand.msLeft = API.GetWeaponTempEnchant(hand.slot) end
end

local function ReadHands()
    ReadHand(MAIN)
    ReadHand(OFF)
    return MAIN, OFF
end

local function Missing(hand)
    return hand.itemID ~= nil and not hand.has
end

-- The weapon whose stone or oil runs out first, of those you can renew.
local function FirstToExpire(main, off)
    local first = (main.itemID and main.msLeft) and main or nil
    if off.itemID and off.msLeft and (not first or off.msLeft < first.msLeft) then first = off end
    return first
end

local function CheckMissing(rule)
    local main, off = ReadHands()
    if Missing(main) then
        local text
        if Missing(off) and off.itemID == main.itemID then
            text = L["Apply %s to your weapons"]
        elseif off.isWeapon then
            text = L["Apply %s to your main hand"]
        else
            text = L["Apply %s to your weapon"]
        end
        return format(text, API.GetItemName(main.itemID)), nil, API.GetItemIcon(main.itemID)
    end
    if Missing(off) then
        return format(L["Apply %s to your off hand"], API.GetItemName(off.itemID)), nil, API.GetItemIcon(off.itemID)
    end
    local hand = FirstToExpire(main, off)
    if hand and Prepped:IsLowEnabled(rule.id) and hand.msLeft / 1000 <= Prepped:GetRuleThreshold(rule.id) then
        return format(L["%s expires in %s"], L["Weapon enchant"], ns.FormatDuration(hand.msLeft / 1000)), nil, API.GetItemIcon(hand.itemID)
    end
    return nil
end

-- The stone or oil you'd use that you have the fewest of (dual wielding, the
-- weapons can take different ones).
local function CheckStock(rule)
    local main, off = ReadHands()
    local hand = main.itemID and main or nil
    if off.itemID and (not hand or off.count < hand.count) then hand = off end
    if not hand or hand.count >= Prepped:GetRuleThreshold(rule.id) then return nil end
    return format(L["Buy %s (%d left)"], API.GetItemName(hand.itemID), hand.count), hand.count, API.GetItemIcon(hand.itemID)
end

-- For /prepped debug: "Name id xCount (where it goes)" per stone and oil in your
-- bags, and the one you applied last.
function ns.DescribeWeaponEnchants()
    local mainKind, offKind = KindOf(API.MAIN_HAND_SLOT), KindOf(API.OFF_HAND_SLOT)
    local list = {}
    for _, entry in ipairs(ITEMS) do
        local bag, _, count = API.FindBagItem(entry.id)
        if bag then
            local where
            if not API.CanUseItem(entry.id) then
                where = "can't use it yet"
            elseif not Helps(entry) then
                where = "no use to your class"
            else
                local hands = {}
                if mainKind and Fits(entry, mainKind) then hands[#hands + 1] = "main hand" end
                if offKind and Fits(entry, offKind) then hands[#hands + 1] = "off hand" end
                where = #hands > 0 and table.concat(hands, ", ") or "fits no weapon"
            end
            list[#list + 1] = format("%s %d x%d (%s)", API.GetItemName(entry.id, "?"), entry.id, count, where)
        end
    end
    local spellID, last = Prepped:GetRememberedSpell(RULE_ID), "none"
    if spellID ~= nil then
        local itemID = itemByUseSpell[spellID]
        if itemID then
            last = format("%s %d (spell %s)", API.GetItemName(itemID, "?"), itemID, tostring(spellID))
        else
            last = format("spell %s %s", C_Spell.GetSpellName(spellID) or "?", tostring(spellID))
        end
    end
    return list, last
end

Prepped:RegisterModule({
    group = "General",
    reminders = {
        {
            -- Both weapons when dual wielding. Clicking puts the stone or oil on the
            -- weapon that lacks one (else the one running out first).
            id = RULE_ID, label = L["Missing Weapon Enchant"], hasLowWarningToggle = true, defaultThreshold = 60, range = { 0, 600, 10 },
            description = L["When you're not resting or mounted, reminds you to keep a sharpening stone, weightstone or weapon oil on your weapons (both when dual wielding), if you carry one that fits them. Stones count for classes that fight in melee, oils for mana users; poisons and imbues don't count. Clicking it applies one from your bags: the one you used last, if you still have it."],
            adventuring = true, noTravel = true,
            rememberCasts = USE_SPELLS,
            check = CheckMissing,
            action = function()
                local main, off = ReadHands()
                local hand = (Missing(main) and main) or (Missing(off) and off) or FirstToExpire(main, off)
                if not hand then return nil end
                return Action.UseItem(hand.bag, hand.bagSlot, hand.itemID, hand.slot)
            end,
        },
        {
            id = "general_weapon_enchant_stock", label = L["Low on Weapon Enchants"], defaultThreshold = 5, unit = "count", range = { 0, 40, 1 },
            description = L["While resting, warns when you have fewer than this of the sharpening stone, weightstone or weapon oil you use. Only when you carry one that fits your weapons."],
            supply = true,
            check = CheckStock,
        },
    },
})
