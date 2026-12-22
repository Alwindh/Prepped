-- combat_warning.lua
-- In-combat bars: "Missing X" and "X running out" for your buffs (Paladin Seals,
-- Battle Shout, Slice and Dice, Lightning Shield) and debuffs on your target
-- (Sunder Armor, Demoralizing Shout, Hunter's Mark, Judgement). The class modules create them with CombatWarning.New.
--
-- Forever hides buffs from add-ons in combat, so Prepped can't check these the
-- way it checks other buffs. Blizzard_AuraContainer can still draw a buff in
-- combat: the add-on hands it the spell IDs, and the game shows and sizes the
-- frames. Prepped never learns whether the buff is up; the game's own geometry
-- decides what is visible (the approach EverAuras found, see its README):
--
--   Missing: an aura group of at most one invisible button. The game makes the
--   group's container 1 px wide while no matching buff is up and bar width + 1 px
--   while one is. A clip hangs on the container's right edge, so it covers the
--   whole bar while the buff is missing and nothing while it's up.
--
--   Running out: an aura slot shows the buff on a bar, inside a clip. The slot's
--   duration text, which the game formats itself, is a wide row of W's below
--   the threshold and a short number above it; the clip ends where that text
--   ends, so it opens only in the last seconds.
--
-- Each is a bar of its own (moved in /prepped move), only shown in combat, never
-- clickable. Everything is built and changed out of combat.

local _, ns = ...
local API, L = ns.API, ns.L
local Prepped = ns.Prepped

local CombatWarning = {}
CombatWarning.__index = CombatWarning
ns.CombatWarning = CombatWarning
ns.CombatWarnings = {} -- every bar, in creation order

local format, floor, max = string.format, math.floor, math.max

local GATE_MARGIN = 300       -- the gate text hangs this far (plus 320 px) left of the bar
local GATE_WIDE = string.rep("W", 60)
local TEST_SECONDS = 20
CombatWarning.TEST_SECONDS = TEST_SECONDS

local clientCanDraw -- nil until checked

-- Can this client draw auras for add-ons? (Loads Blizzard_AuraContainer.)
local function ClientCanDraw()
    if clientCanDraw ~= nil then return clientCanDraw end
    if not (C_AddOns and C_AddOns.IsAddOnLoaded and C_StringUtil and C_StringUtil.CreateNumericRuleFormatter) then
        clientCanDraw = false
        return false
    end
    if not C_AddOns.IsAddOnLoaded("Blizzard_AuraContainer") and C_AddOns.LoadAddOn then
        pcall(C_AddOns.LoadAddOn, "Blizzard_AuraContainer")
    end
    if not C_AddOns.IsAddOnLoaded("Blizzard_AuraContainer") then
        clientCanDraw = false
        return false
    end
    local ok, probe = pcall(CreateFrame, "AuraContainer", nil, UIParent, "CustomAuraContainerTemplate")
    clientCanDraw = (ok and probe and type(probe.AddAuraGroup) == "function" and type(probe.AddAuraSlot) == "function"
        and type(probe.SetUnit) == "function") and true or false
    if ok and probe then probe:Hide() end
    return clientCanDraw
end

-- The family's listed spell IDs, and learned spells it only knows by name
-- (Water Shield): those are read when the bar is built.
local function CandidateFilters(family)
    local ids = {}
    for _, id in ipairs(family.ids) do ids[id] = true end
    for _, id in ipairs(API.GetKnownFamilyIDs(family)) do ids[id] = true end
    return { includeSpellIDs = ids }
end

-- Wide below `seconds`, a plain number from there up.
local function GateFormatter(seconds)
    local rounding = (Enum and Enum.NumericRuleFormatRounding and Enum.NumericRuleFormatRounding.Down) or 2
    local ok, formatter = pcall(C_StringUtil.CreateNumericRuleFormatter)
    if not ok or not formatter then return nil end
    if not pcall(formatter.SetBreakpoints, formatter, {
        { threshold = 0, step = 1, rounding = rounding, format = GATE_WIDE .. "%d" },
        { threshold = seconds, step = 1, rounding = rounding, format = "%d" },
    }) then return nil end
    return formatter
end

local function FamilyIcon(family)
    return API.GetSpellIcon(API.BestKnownFamilySpell(family) or family.ids[1])
end

------------------------------------------------------------------------
-- Look: a reminder bar (background, icon, text) in the appearance settings
------------------------------------------------------------------------
local function BarSize(app)
    return max(app.minWidth or 400, 200), app.fontSize + 12
end

local function NewLook(parent)
    local look = {}
    look.bg = parent:CreateTexture(nil, "BACKGROUND")
    look.icon = parent:CreateTexture(nil, "ARTWORK")
    look.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    look.text = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    return look
end

-- anchor: the plain frame the bar covers (never an engine frame)
local function StyleLook(look, anchor, app, text, icon)
    local bg, fc = app.bgColor, app.fontColor
    look.bg:ClearAllPoints()
    look.bg:SetAllPoints(anchor)
    look.bg:SetColorTexture(bg.r, bg.g, bg.b, bg.a or 0.5)
    look.text:SetFont((GameFontNormalLarge:GetFont()), app.fontSize, "OUTLINE")
    look.text:SetTextColor(fc.r or 1, fc.g or 0.82, fc.b or 0, 1)
    look.text:SetText(text)
    local showIcon = Prepped:GetDisplayOption("showIcons")
    local iconSize = app.fontSize + 6
    local iconWidth = showIcon and (iconSize + 6) or 0
    look.text:ClearAllPoints()
    look.text:SetPoint("CENTER", anchor, "CENTER", iconWidth / 2, 0)
    look.icon:SetSize(iconSize, iconSize)
    look.icon:ClearAllPoints()
    look.icon:SetPoint("RIGHT", look.text, "LEFT", -6, 0)
    if icon then look.icon:SetTexture(icon) end
    look.icon:SetShown(showIcon and true or false)
end

-- A unit API's answer as a boolean; an error or a value hidden in combat
-- counts as `fallback`.
local function Ask(fallback, func, ...)
    local ok, value = pcall(func, ...)
    if not ok or API.IsSecret(value) then return fallback end
    return value and true or false
end

-- Dead, or at 0 health (the debuffs can go a moment before it counts as dead).
local function TargetIsDead()
    if Ask(false, UnitIsDeadOrGhost, "target") then return true end
    local ok, health = pcall(UnitHealth, "target")
    return ok and not API.IsSecret(health) and type(health) == "number" and health <= 0
end

-- Target bars only mean something with a living enemy targeted.
local function HasEnemyTarget()
    return Ask(true, UnitExists, "target") and Ask(true, UnitCanAttack, "player", "target") and not TargetIsDead()
end

------------------------------------------------------------------------
-- Building (out of combat only)
------------------------------------------------------------------------
local function NewPlain(parent)
    return CreateFrame("Frame", nil, parent, "DisableUntrustedLayoutScriptsTemplate")
end

-- The missing part: container + clip on its right edge.
local function BuildMissing(self, host, width, height)
    local container = CreateFrame("AuraContainer", nil, host, "CustomAuraContainerTemplate")
    container:SetPoint("TOPLEFT", host, "TOPLEFT") -- one point: the game sizes it
    container:SetFrameLevel(host:GetFrameLevel())
    local ok, err = pcall(container.AddAuraGroup, container, self.groupKey, self.filter, {
        candidateFilters = CandidateFilters(self.family),
        maxFrameCount = 1,
        layout = { elementWidth = width + 1, elementHeight = height },
        initializeFrame = function(button)
            button:SetSize(width + 1, height)
            pcall(button.SetMouseClickEnabled, button, false)
            pcall(button.EnableMouseMotion, button, false)
        end,
    })
    if not ok then return nil, err end
    pcall(container.SetUnit, container, self.unit)
    local clip = NewPlain(host)
    clip:SetClipsChildren(true)
    clip:SetFrameLevel(host:GetFrameLevel() + 2)
    clip:SetPoint("TOPLEFT", container, "TOPRIGHT", -1, 0)
    clip:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT")
    return { container = container, clip = clip, look = NewLook(clip), width = width, height = height }
end

-- The running-out part: a clip (gate) around a container with one aura slot.
local function BuildLow(self, host, seconds)
    local formatter = GateFormatter(seconds)
    if not formatter then return nil, "no formatter" end
    local gate = NewPlain(host)
    gate:SetAllPoints(host)
    gate:SetClipsChildren(true)
    gate:SetFrameLevel(host:GetFrameLevel() + 4)
    local container = CreateFrame("AuraContainer", nil, gate, "CustomAuraContainerTemplate")
    container:SetPoint("TOPLEFT", host, "TOPLEFT")
    container:SetFrameLevel(gate:GetFrameLevel())
    local part = { gate = gate, container = container, seconds = seconds }
    local ok, err = pcall(container.AddAuraSlot, container, self.slotKey, self.filter, {
        candidateFilters = CandidateFilters(self.family),
        initializeFrame = function(button)
            button:ClearAllPoints()
            button:SetAllPoints(host)
            button:SetFrameLevel(container:GetFrameLevel())
            pcall(button.SetMouseClickEnabled, button, false)
            pcall(button.EnableMouseMotion, button, false)
            part.look = NewLook(button)
            pcall(button.SetIcon, button, part.look.icon) -- the game shows the buff that's up
            local text = button:CreateFontString(nil, "BACKGROUND")
            text:SetFont(STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", 64, "")
            text:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", -GATE_MARGIN - 320, -GATE_MARGIN)
            text:SetTextColor(1, 1, 1, 0)
            button:SetDurationText(text, { textFormatter = formatter })
            gate:ClearAllPoints()
            gate:SetPoint("TOPLEFT", button, "TOPLEFT", -GATE_MARGIN, GATE_MARGIN)
            gate:SetPoint("BOTTOMRIGHT", text, "BOTTOMRIGHT")
            part.button, part.gateText = button, text
        end,
    })
    if not ok or not part.button then return nil, err or "no slot button" end
    pcall(container.SetUnit, container, self.unit)
    return part
end

local function Build(self)
    local state = self.state
    local app = Prepped:GetAppearance()
    local width, height = BarSize(app)
    local root = CreateFrame("Frame", self.frameName, UIParent)
    root:SetSize(width, height)
    root:SetMovable(true)
    root:SetClampedToScreen(true)
    if root.SetDontSavePosition then root:SetDontSavePosition(true) end
    root:SetFrameStrata("MEDIUM")
    root:SetAlpha(0)
    local host = NewPlain(root)
    host:SetAllPoints(root)
    state.root, state.host = root, host
    if self.unit == "target" then
        root:SetScript("OnUpdate", function()
            if state.watchTarget then self:SetAlpha(HasEnemyTarget() and 1 or 0) end
        end)
    end

    local err
    if self.lowOnly then
        -- No "missing" part: a sample bar stands in for it in /prepped move and the test.
        local preview = NewPlain(host)
        preview:SetAllPoints(host)
        preview:Hide()
        state.preview = { frame = preview, look = NewLook(preview) }
    else
        local missing
        missing, err = BuildMissing(self, host, width, height)
        if not missing then self:Log(err); return false end
        state.missing = missing
    end
    local low
    low, err = BuildLow(self, host, Prepped:GetRuleThreshold(self.ruleId))
    if low then
        state.low = low
    else
        self:Log(err) -- "Missing" works without it
        if self.lowOnly then return false end
    end
    return true
end

------------------------------------------------------------------------
-- Moving: a handle over the bar while the reminders are unlocked
------------------------------------------------------------------------
local function Round(value) return floor(value + 0.5) end

function CombatWarning:CurrentPosition()
    return Prepped:GetAppearance()[self.positionKey] or self.defaultPosition
end

function CombatWarning:ApplyPosition()
    local root = self.state.root
    if not root then return end
    local position = self:CurrentPosition()
    root:ClearAllPoints()
    root:SetPoint("CENTER", UIParent, "CENTER", position.x, position.y)
end

function CombatWarning:SetPosition(x, y)
    Prepped:GetAppearance()[self.positionKey] = { x = Round(x), y = Round(y) }
    self:ApplyPosition()
end

local NUDGE = { UP = { 0, 1 }, DOWN = { 0, -1 }, LEFT = { -1, 0 }, RIGHT = { 1, 0 } }

local function BuildMover(self)
    local state = self.state
    local root = state.root
    local _, _, moverLabel = self.texts()
    local mover = CreateFrame("Frame", nil, root)
    mover:SetPoint("TOPLEFT", root, "TOPLEFT", -6, 6)
    mover:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", 6, -6)
    mover:SetFrameLevel(root:GetFrameLevel() + 30)
    mover:EnableMouse(true)
    mover:RegisterForDrag("LeftButton")
    local bg = mover:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.1, 0.45, 0.9, 0.3)
    local label = mover:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("BOTTOM", mover, "TOP", 0, 4)
    label:SetText(moverLabel)
    mover:SetScript("OnDragStart", function()
        if not InCombatLockdown() then root:StartMoving() end
    end)
    mover:SetScript("OnDragStop", function()
        root:StopMovingOrSizing()
        local x, y = root:GetCenter()
        local centerX, centerY = UIParent:GetCenter()
        if not (x and centerX) then return self:ApplyPosition() end
        local scale = root:GetEffectiveScale() / UIParent:GetEffectiveScale()
        self:SetPosition(x * scale - centerX, y * scale - centerY)
    end)
    mover:SetScript("OnMouseUp", function(_, button)
        if button == "RightButton" then ns.Display:SetUnlocked(false) end
    end)
    mover:SetScript("OnEnter", function(frame)
        if not InCombatLockdown() then frame:EnableKeyboard(true) end
        GameTooltip:SetOwner(frame, "ANCHOR_TOP")
        GameTooltip:SetText(moverLabel, 1, 1, 1)
        GameTooltip:AddLine(L["Drag to move it."], 1, 0.82, 0)
        GameTooltip:AddLine(L["Arrow keys move it by 1 pixel, with Shift by 10."], 1, 0.82, 0)
        GameTooltip:AddLine(L["Right-click or press Escape when you're done."], 1, 0.82, 0)
        GameTooltip:Show()
    end)
    mover:SetScript("OnLeave", function(frame)
        if not InCombatLockdown() then frame:EnableKeyboard(false) end
        if GameTooltip:GetOwner() == frame then GameTooltip:Hide() end
    end)
    mover:SetScript("OnKeyDown", function(frame, key)
        if InCombatLockdown() then return end
        local step = NUDGE[key]
        if step then
            frame:SetPropagateKeyboardInput(false)
            local amount = IsShiftKeyDown() and 10 or 1
            local position = self:CurrentPosition()
            self:SetPosition(position.x + step[1] * amount, position.y + step[2] * amount)
        elseif key == "ESCAPE" then
            frame:SetPropagateKeyboardInput(false)
            ns.Display:SetUnlocked(false)
        else
            frame:SetPropagateKeyboardInput(true)
        end
    end)
    mover:Hide()
    state.mover = mover
end

------------------------------------------------------------------------
-- Keeping it in line with the settings
------------------------------------------------------------------------
function CombatWarning:Wanted()
    return Prepped:GetPlayerClass() == self.class and Prepped:IsRuleEnabled(self.ruleId)
        and API.KnowsFamily(self.requires or self.family)
end

function CombatWarning:SetAlpha(alpha)
    local state = self.state
    if state.alpha ~= alpha then
        pcall(state.root.SetAlpha, state.root, alpha)
        state.alpha = alpha
    end
end

-- Out of combat: size, look, threshold and the low part on or off.
local function Sync(self)
    local state = self.state
    local app = Prepped:GetAppearance()
    local width, height = BarSize(app)
    local missing, low = state.missing, state.low
    if state.width ~= width or state.height ~= height then
        state.root:SetSize(width, height)
        if missing then
            pcall(missing.container.SetAuraGroupLayout, missing.container, self.groupKey, { elementWidth = width + 1, elementHeight = height })
        end
        state.width, state.height = width, height
    end
    local missingText, lowText = self.texts()
    local icon = FamilyIcon(self.family)
    local bg, fc = app.bgColor, app.fontColor
    local style = format("%d/%d/%s/%s/%s,%s,%s,%s/%s,%s,%s/%s/%s", width, app.fontSize, tostring(Prepped:GetDisplayOption("showIcons")),
        tostring(icon), bg.r, bg.g, bg.b, tostring(bg.a), fc.r, fc.g, fc.b, missingText, lowText)
    if state.style ~= style then
        state.style = style
        if missing then StyleLook(missing.look, state.host, app, missingText, icon) end
        if state.preview then StyleLook(state.preview.look, state.host, app, lowText, icon) end
        if low and low.look then
            local ok, err = pcall(StyleLook, low.look, state.host, app, lowText, nil)
            if not ok then self:Log(err) end
        end
    end
    self:ApplyPosition()
    if low then
        local seconds = Prepped:GetRuleThreshold(self.ruleId)
        if low.seconds ~= seconds then
            local formatter = GateFormatter(seconds)
            if formatter and pcall(low.button.SetDurationText, low.button, low.gateText, { textFormatter = formatter }) then
                low.seconds = seconds
            end
        end
        local lowOn = self.lowOnly or Prepped:IsLowEnabled(self.ruleId)
        if low.on ~= lowOn then
            pcall(low.container.SetAuraSlotEnabled, low.container, self.slotKey, lowOn)
            low.gate:SetShown(lowOn)
            low.on = lowOn
        end
    end
end

function CombatWarning:Log(err)
    self.state.lastError = tostring(err)
end

function CombatWarning:IsAvailable()
    if self.state.broken then return false end
    return ClientCanDraw()
end

-- Called with every reminder check.
function CombatWarning:Update()
    local state = self.state
    local wanted = self:Wanted()
    if not state.root then
        if not wanted or InCombatLockdown() or API.AreAurasRestricted() or not self:IsAvailable() then return end
        local ok, built = pcall(Build, self)
        if not ok then self:Log(built) end
        if not (ok and built) then state.broken = true; return end
        BuildMover(self)
    end
    local inCombat = API.InCombat()
    if not InCombatLockdown() then
        local ok, err = pcall(Sync, self)
        if not ok then self:Log(err) end
        local moving = wanted and ns.Display:IsUnlocked()
        if state.mover:IsShown() ~= moving then state.mover:SetShown(moving) end
    end
    local testing = state.testUntil and GetTime() < state.testUntil
    local always = wanted and (testing or ns.Display:IsUnlocked())
    local fighting = wanted and inCombat and not always
    -- A target bar follows the target every frame: when a creature dies its
    -- debuffs go at once, and "No X on your target" mustn't flash up.
    state.watchTarget = self.unit == "target" and fighting or nil
    self:SetAlpha((always or (fighting and (self.unit ~= "target" or HasEnemyTarget()))) and 1 or 0)
    if state.preview then
        local sample = wanted and not inCombat and (testing or ns.Display:IsUnlocked()) or false
        if state.preview.frame:IsShown() ~= sample then state.preview.frame:SetShown(sample) end
    end
end

-- /prepped combattest: show the bar out of combat for a while.
-- Returns ok, or false and why not.
function CombatWarning:Test()
    if not self:Wanted() then return false, self.notReadyText end
    if not self:IsAvailable() then return false, L["This client can't draw buffs for add-ons, so there's no in-combat warning."] end
    self.state.testUntil = GetTime() + TEST_SECONDS
    self:Update()
    if not self.state.root then return false, L["The in-combat warning couldn't be set up; please report the output of /prepped debug."] end
    return true
end

function CombatWarning:ResetPosition()
    Prepped:GetAppearance()[self.positionKey] = nil
    self:ApplyPosition()
end

-- For /prepped debug.
function CombatWarning:Describe()
    local state = self.state
    if not state.root then
        return format("not built (available: %s%s)", tostring(not state.broken and clientCanDraw),
            state.lastError and (", error: " .. state.lastError) or "")
    end
    local low = state.low
    return format("built%s, shown %s, low warning %s at %ss%s", self.lowOnly and " (running out only)" or "", tostring(state.alpha == 1),
        low and tostring(low.on) or "unavailable", low and tostring(low.seconds) or "-",
        state.lastError and (", last error: " .. state.lastError) or "")
end

------------------------------------------------------------------------
-- Creating one
------------------------------------------------------------------------
-- def = {
--   name             "Seal": frames and aura keys are named after it (PreppedSealWarning, ...)
--   ruleId, class    its rule (enabled, "warn when expiring" and its seconds) and class token
--   family           API.SpellFamily of the buff's spell IDs (any of them counts)
--   requires         family you must know for the bar (default: family); for
--                    debuffs whose spell IDs aren't the spell you cast (Judgement)
--   unit, filter     "player", "HELPFUL" (default) or "target", "HARMFUL": a debuff
--                    on your target from anyone, shown only with a living enemy targeted
--   positionKey      where its position is saved in the appearance settings
--   defaultPosition  { x, y } from the screen's center
--   texts()          -> "missing" text, "running out" text, label while moving it
--   lowOnly          only "running out", no "missing" (its rule has a plain seconds slider)
--   debugLabel       its line in /prepped debug ("Seal warning")
--   notReadyText     why /prepped combattest shows nothing (rule off or buff not learned)
-- }
function CombatWarning.New(def)
    local warning = setmetatable(def, CombatWarning)
    warning.frameName = "Prepped" .. def.name .. "Warning"
    warning.groupKey = "Prepped" .. def.name .. "Missing"
    warning.slotKey = "Prepped" .. def.name .. "Low"
    warning.unit = def.unit or "player"
    warning.filter = def.filter or "HELPFUL"
    warning.state = {}
    ns.CombatWarnings[#ns.CombatWarnings + 1] = warning
    return warning
end

-- A bar for a debuff on your target: "No X on your target" / "X running out on
-- your target". requires: what you must know (default: the debuff's family).
function CombatWarning.TargetDebuff(name, ruleId, class, family, positionKey, y, debugLabel, requires)
    local function DebuffName()
        local spellID = (requires and requires.ids[1]) or family.ids[1]
        return C_Spell.GetSpellName(spellID) or family.label
    end
    return CombatWarning.New({
        name = name, ruleId = ruleId, class = class, family = family, requires = requires,
        unit = "target", filter = "HARMFUL",
        positionKey = positionKey, defaultPosition = { x = 0, y = y },
        texts = function()
            local spell = DebuffName()
            return format(L["No %s on your target"], spell), format(L["%s running out on your target"], spell),
                format(L["%s warning (only in combat)"], spell)
        end,
        debugLabel = debugLabel,
        notReadyText = L["The in-combat warning is off, or you don't know the spell yet."],
    })
end

-- The bars for your class (/prepped combattest), possibly none.
function CombatWarning.ForPlayer()
    local classToken, list = Prepped:GetPlayerClass(), {}
    for _, warning in ipairs(ns.CombatWarnings) do
        if warning.class == classToken then list[#list + 1] = warning end
    end
    return list
end

function CombatWarning.UpdateAll()
    for _, warning in ipairs(ns.CombatWarnings) do
        local ok, err = pcall(warning.Update, warning)
        if not ok then warning:Log(err) end
    end
end

-- Your target changed: have the game read the new target's debuffs. A container
-- on "target" only follows aura changes, so without this it keeps showing the
-- previous target's (Blizzard's target frame does the same). Allowed in combat.
function CombatWarning:RefreshTarget()
    local state = self.state
    if self.unit ~= "target" or not state.root then return end
    for _, part in pairs({ missing = state.missing, low = state.low }) do
        local ok, err = pcall(part.container.UpdateAllAuras, part.container)
        if not ok then self:Log(err) end
    end
end

function CombatWarning.OnTargetChanged()
    for _, warning in ipairs(ns.CombatWarnings) do warning:RefreshTarget() end
end

function CombatWarning.ResetAllPositions()
    for _, warning in ipairs(ns.CombatWarnings) do warning:ResetPosition() end
end
