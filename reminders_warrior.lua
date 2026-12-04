-- reminders_warrior.lua
-- Warrior reminders: ammo and thrown weapons, and Battle Shout in combat.
-- (Forever hides buffs from add-ons in combat: the Battle Shout bar is drawn by
-- the game, see combat_warning.lua.)

local _, ns = ...
local API, L = ns.API, ns.L
local Prepped = ns.Prepped
local format = string.format

-- Any Battle Shout counts, also another warrior's.
local BATTLE_SHOUT = API.SpellFamily("Battle Shout", { 6673, 5242, 6192, 11549, 11550, 11551, 25289 },
    { class = "WARRIOR", aura = true })

local function ShoutName() return C_Spell.GetSpellName(BATTLE_SHOUT.ids[1]) or "Battle Shout" end

ns.CombatWarning.New({
    name = "BattleShout", ruleId = "warrior_battle_shout_combat", class = "WARRIOR", family = BATTLE_SHOUT,
    positionKey = "shoutPosition", defaultPosition = { x = 0, y = 150 },
    texts = function()
        local name = ShoutName()
        return format(L["Missing %s"], name), format(L["%s running out"], name), format(L["%s warning (only in combat)"], name)
    end,
    debugLabel = "Battle Shout warning",
    notReadyText = L["The in-combat warning is off, or you don't know the spell yet."],
})

Prepped:RegisterModule({
    class = "WARRIOR",
    group = "Warrior",
    reminders = {
        {
            id = "warrior_no_ammo", label = L["No Ammo/Thrown Equipped"],
            description = L["Warns when you have a ranged weapon equipped but no ammo in your ammo slot (or no thrown weapon charges)."],
            announce = { L["out of ammo"], L["buy more ammo"] },
            icon = Prepped.AmmoIcon,
            check = function() return Prepped:CheckNoAmmo() end,
        },
        {
            id = "warrior_ammo_critical", label = L["Critical Ammo/Thrown"], defaultThreshold = 20, unit = "count", range = { 0, 500, 10 },
            description = L["Warns at any time when your ammo or thrown weapons drop below this."],
            announce = { L["low on ammo ({count} left)"], L["buy more ammo"] },
            icon = Prepped.AmmoIcon,
            check = function(rule) return Prepped:CheckAmmoBelow(rule, true) end,
        },
        {
            id = "warrior_ammo_low", label = L["Low Ammo/Thrown"], defaultThreshold = 100, unit = "count", range = { 0, 2000, 50 },
            description = L["While resting, warns when your ammo or thrown weapons drop below this."],
            announce = { L["low on ammo ({count} left)"], L["buy more ammo"] },
            supply = true,
            suppressedBy = { "warrior_no_ammo", "warrior_ammo_critical" },
            icon = Prepped.AmmoIcon,
            check = function(rule) return Prepped:CheckAmmoBelow(rule) end,
        },
        {
            -- No check: drawn by the game in combat (combat_warning.lua)
            id = "warrior_battle_shout_combat", label = L["Battle Shout Warning in Combat"], hasLowWarningToggle = true,
            defaultThreshold = 5, range = { 1, 10, 1 },
            description = L["In combat, shows a bar while you have no Battle Shout on you. Move it with /prepped move; /prepped combattest shows it for 20 seconds."],
        },
    },
})
