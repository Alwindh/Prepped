-- reminders_general.lua
-- Reminders for every class: water, food and bandages, the Hearthstone, the
-- food buff and Camp Benefits while leveling, unspent talent and Legacy points,
-- tracking that's off.

local _, ns = ...
local API, L, Action = ns.API, ns.L, ns.Action
local Prepped = ns.Prepped
local format = string.format

local IsFoodBuff = API.Matcher(API.WELL_FED)
-- Sitting at a camp for a minute combines the buffs of its objects into "Camp Benefits" (1 hour).
local CAMP_BENEFITS = API.SpellFamily("Camp Benefits", { 1229741 }, { aura = true })
local IsCampBuff = API.Matcher(CAMP_BENEFITS)
local IsWellRested = API.Matcher(API.WELL_RESTED)

local WELL_FED_SPELL = 1248406
local CAMP_BENEFITS_SPELL = 1229741
local HEARTHSTONE = 6948
local FIRST_AID_SKILL_LINE = 129
local LEVELING_BUFF_MIN_LEVEL = 10 -- new characters are left alone
local WATER_ICON, FOOD_ICON, BANDAGE_ICON = 159, 4536, 1251 -- items whose icons stand for them
local LEGACY_ICON = "Interface\\Icons\\INV_Misc_Book_09"

-- Tracking spells other than a Hunter's, in the order a click picks them when
-- you haven't used one yet. Druids track humanoids only in Cat Form.
local FIND_HERBS, FIND_MINERALS, FIND_TREASURE = 2383, 2580, 2481
local SENSE_UNDEAD, SENSE_DEMONS, TRACK_HUMANOIDS = 5502, 5500, 5225
local TRACKING_ORDER = { FIND_HERBS, FIND_MINERALS, FIND_TREASURE, SENSE_UNDEAD, SENSE_DEMONS, TRACK_HUMANOIDS }
local TRACKING = API.SpellFamily("Tracking", TRACKING_ORDER)
local CAT_FORM = 1

-- The tracking spells you know and can turn on right now.
local function TrackingChoices()
    local choices = {}
    for _, spellID in ipairs(TRACKING_ORDER) do
        if API.KnowsSpell(spellID) and (spellID ~= TRACK_HUMANOIDS or GetShapeshiftFormID() == CAT_FORM) then
            choices[#choices + 1] = spellID
        end
    end
    return choices
end

-- The one you used last if you can, else the first you know.
local function ChooseTracking(choices)
    local remembered = Prepped:GetRememberedSpell("general_tracking")
    for _, spellID in ipairs(choices) do
        if spellID == remembered then return spellID end
    end
    return choices[1]
end

-- The tracking spells you know that need turning on, or nil when none does.
-- Forever lets racial Find Treasure be on next to another tracking; the others
-- (Hunter tracking too) replace each other, so any one of them on is enough.
-- Clients that only say whether any tracking is on: any tracking is enough.
local function MissingTracking(rule)
    local choices = TrackingChoices()
    if #choices == 0 then return nil end
    local state, on, onCount = API.GetActiveTracking()
    if state == "single" then
        if on then return nil end
        return choices
    end
    if state ~= "list" then return nil end
    local function IsOn(spellID) return on[spellID] or on[C_Spell.GetSpellName(spellID) or false] end
    local treasureOn = IsOn(FIND_TREASURE)
    local otherOn = onCount > (treasureOn and 1 or 0)
    local missing = {}
    for _, spellID in ipairs(choices) do
        if spellID == FIND_TREASURE then
            if not treasureOn then missing[#missing + 1] = spellID end
        elseif IsOn(spellID) then
            if rule then Prepped:RememberSpell(rule, spellID) end
        elseif not otherOn then
            missing[#missing + 1] = spellID
        end
    end
    if #missing == 0 then return nil end
    return missing
end

-- Water and food: items whose use effect is the "Drink" / "Food" spell (any
-- client language), counted once per change of the bags.
function ns.CountWater() return (API.CountBagItemsWhere("water", API.IsDrinkItem)) end
function ns.CountFood() return (API.CountBagItemsWhere("food", API.IsFoodItem)) end

local function BelowSupplyLevel()
    return UnitLevel("player") < Prepped:GetRuleThreshold("general_water_minlevel")
end

-- Buffs worth keeping up while leveling, from level 10.
local function CheckLevelingBuff(rule, matcher, spellID, fallbackName)
    if not API.IsLeveling() or UnitLevel("player") < LEVELING_BUFF_MIN_LEVEL then return nil end
    return Prepped:CheckTimedBuff(rule, matcher, C_Spell.GetSpellName(spellID) or fallbackName)
end

-- The Cozy Sleeping Bag in your bags: count, bag, slot, itemID.
local function FindSleepingBag()
    return API.CountBagItemsWhere("sleepingBag", API.IsSleepingBagItem)
end

-- The talent window, wherever this client has it.
local function TalentWindowOpener()
    local util = PlayerSpellsUtil
    return (util and (util.ToggleClassTalentOrSpecFrame or util.ToggleClassTalentFrame)) or ToggleTalentFrame
end

Prepped:RegisterModule({
    group = "General",
    reminders = {
        {
            id = "general_water", label = L["Buy Water"], defaultThreshold = 40, unit = "count", range = { 0, 200, 5 },
            description = L["While resting, warns mana users with less water than this. Mages get their own reminder to conjure it."],
            announce = { L["low on water ({count} left)"], L["buy more water"] },
            supply = true,
            icon = function() return API.GetItemIcon(WATER_ICON) end,
            check = function(rule)
                if Prepped:GetPlayerClass() == "MAGE" or not API.UsesMana() or BelowSupplyLevel() then return nil end
                local count = ns.CountWater()
                if count < Prepped:GetRuleThreshold(rule.id) then
                    return format(L["Buy %s (%d left)"], L["water"], count), count
                end
            end,
        },
        {
            id = "general_food_stock", label = L["Buy Food"], defaultThreshold = 20, unit = "count", range = { 0, 200, 5 },
            description = L["While resting, warns when you have less food than this. Mages get their own reminder to conjure it."],
            supply = true,
            icon = function() return API.GetItemIcon(FOOD_ICON) end,
            check = function(rule)
                if Prepped:GetPlayerClass() == "MAGE" or BelowSupplyLevel() then return nil end
                local count = ns.CountFood()
                if count < Prepped:GetRuleThreshold(rule.id) then
                    return format(L["Buy %s (%d left)"], L["food"], count), count
                end
            end,
        },
        {
            id = "general_water_minlevel", label = L["Food and Water From Level"], sliderOnly = true,
            defaultThreshold = 10, unit = "level", range = { 1, 60, 1 },
            description = L["Minimum level for the Buy Water and Buy Food reminders."],
        },
        {
            id = "general_bandages", label = L["Low on Bandages"], defaultThreshold = 10, unit = "count", range = { 0, 60, 5 },
            description = L["While resting, warns when you have fewer bandages than this, once you know First Aid."],
            supply = true,
            icon = function() return API.GetItemIcon(BANDAGE_ICON) end,
            check = function(rule)
                if API.GetSkillRank(FIRST_AID_SKILL_LINE) <= 0 then return nil end
                local count = API.CountBagItemsWhere("bandages", API.IsBandage)
                if count < Prepped:GetRuleThreshold(rule.id) then
                    return format(L["Make %s (%d left)"], L["bandages"], count), count
                end
            end,
        },
        {
            id = "general_hearthstone", label = L["Missing Hearthstone"],
            description = L["Out of combat, warns when your Hearthstone isn't in your bags, for example after leaving it in the bank."],
            outOfCombat = true,
            item = HEARTHSTONE,
            check = function()
                if C_Item.GetItemCount(HEARTHSTONE) > 0 then return nil end
                return format(L["Missing %s"], API.GetItemName(HEARTHSTONE, "Hearthstone"))
            end,
        },
        {
            id = "general_food", label = L["Missing Food Buff"], hasLowWarningToggle = true, defaultThreshold = 60, range = { 0, 600, 10 },
            description = L["While leveling (from level 10), reminds you to keep a food buff (Well Fed) up when you carry food that gives one and you're not resting, in combat or mounted. In Forever, cooked food also gives +5% experience from kills."],
            adventuring = true, outOfCombat = true, noTravel = true,
            icon = function() return API.GetSpellIcon(WELL_FED_SPELL) end,
            -- Only while you carry food that gives the buff: without it there's
            -- nothing you can do about the reminder.
            check = function(rule)
                local text = CheckLevelingBuff(rule, IsFoodBuff, WELL_FED_SPELL, "Well Fed")
                if text and not API.HasBuffFood() then return nil end
                return text
            end,
            action = function()
                local itemID, bag, slot = API.GetBuffFood()
                return itemID and Action.UseItem(bag, slot, itemID) or nil
            end,
        },
        {
            id = "general_camp", label = L["Missing Camp Benefits"], hasLowWarningToggle = true, defaultThreshold = 300, range = { 0, 600, 10 },
            description = L["While leveling (from level 10), reminds you to get Camp Benefits (sit at a camp for a minute) when you're not resting, in combat or mounted. Camp Benefits combines the buffs of the camp's objects and lasts an hour."],
            adventuring = true, outOfCombat = true, noTravel = true,
            icon = function() return API.GetSpellIcon(CAMP_BENEFITS_SPELL) end,
            check = function(rule)
                return CheckLevelingBuff(rule, IsCampBuff, CAMP_BENEFITS_SPELL, "Camp Benefits")
            end,
        },
        {
            id = "general_sleeping_bag", label = L["Use Sleeping Bag"], hasLowWarningToggle = true, defaultThreshold = 300, range = { 0, 600, 10 },
            description = L["While leveling (from level 10), reminds you to rest in your Cozy Sleeping Bag when you carry one, it's ready and you don't have Well-Rested (up to 3% experience), when you're not resting, in combat or mounted. Clicking it uses the bag."],
            adventuring = true, outOfCombat = true, noTravel = true,
            icon = function()
                local _, _, _, itemID = FindSleepingBag()
                return itemID and API.GetItemIcon(itemID) or nil
            end,
            check = function(rule)
                if not API.IsLeveling() or UnitLevel("player") < LEVELING_BUFF_MIN_LEVEL then return nil end
                local count, _, _, itemID = FindSleepingBag()
                if count == 0 or API.IsItemOnCooldown(itemID) then return nil end
                if API.FindPlayerBuff(IsWellRested) == "missing" then
                    return format(L["Use %s"], API.GetItemName(itemID, "Cozy Sleeping Bag"))
                end
                return Prepped:CheckTimedBuff(rule, IsWellRested, nil)
            end,
            action = function()
                local count, bag, slot, itemID = FindSleepingBag()
                return count > 0 and Action.UseItem(bag, slot, itemID) or nil
            end,
        },
        {
            id = "general_talents", label = L["Unspent Talent Points"],
            description = L["Out of combat, reminds you when you have talent points to spend, or talent changes you haven't confirmed (Apply) yet."],
            outOfCombat = true,
            icon = function() return "Interface\\Icons\\ClassIcon_" .. (Prepped:GetPlayerClass() or "Warrior") end,
            check = function()
                local unspent, staged = API.GetTalentPointStatus()
                if not unspent then return nil end
                if staged then return L["Apply your talent changes"] end
                if unspent == 1 then return L["Spend 1 talent point"] end
                if unspent > 1 then return format(L["Spend %d talent points"], unspent) end
            end,
            action = function()
                local open = TalentWindowOpener()
                if not open then return nil end
                return Action.Run(function() pcall(open) end, L["Open your talents"])
            end,
        },
        {
            id = "general_legacy", label = L["Unspent Legacy Points"],
            description = L["Out of combat, reminds you when you have Legacy points left to spend on Legacy perks."],
            outOfCombat = true,
            icon = LEGACY_ICON,
            check = function()
                local unspent = API.GetUnspentLegacyPoints()
                if not unspent or unspent <= 0 then return nil end
                if unspent == 1 then return L["Spend 1 Legacy point"] end
                return format(L["Spend %d Legacy points"], unspent)
            end,
        },
        {
            -- Hunter tracking doesn't count as a reason to remind (it does count as
            -- tracking being on). Find Treasure is reminded on its own (see MissingTracking).
            id = "general_tracking", label = L["Missing Tracking"],
            description = L["Out of combat and not resting, reminds you to turn on tracking when you know a tracking ability (herbs, minerals, undead, demons, or humanoids in Cat Form) and none is on, and Find Treasure when it's off. Hunter tracking doesn't count. Clicking it turns on the one you used last."],
            adventuring = true, outOfCombat = true,
            rememberCasts = TRACKING,
            check = function(rule)
                local choices = MissingTracking(rule)
                if not choices then return nil end
                local spellID = ChooseTracking(choices)
                return format(L["Missing %s"], C_Spell.GetSpellName(spellID) or "?"), nil, API.GetSpellIcon(spellID)
            end,
            action = function(rule)
                local choices = MissingTracking(rule)
                if not choices then return nil end
                return Action.Cast(ChooseTracking(choices))
            end,
        },
    },
})
