-- options.lua
-- Prepped's options in Blizzard's Settings UI (Options > AddOns > Prepped):
-- a General page with one sub-page for Appearance and each class.
-- Every control is a proxy setting that reads and writes the active profile.

local _, ns = ...
local L, Prepped = ns.L, ns.Prepped

local Options = {}
ns.Options = Options

local PREFIX = "PREPPED_"
local CLASS_PAGES = {
    { "Druid", "DRUID" }, { "Hunter", "HUNTER" }, { "Mage", "MAGE" }, { "Paladin", "PALADIN" }, { "Priest", "PRIEST" },
    { "Rogue", "ROGUE" }, { "Shaman", "SHAMAN" }, { "Warlock", "WARLOCK" }, { "Warrior", "WARRIOR" },
}

local proxies = {}
local added = {} -- rules that already have a control

local function Proxy(category, key, varType, name, defaultValue, getValue, setValue)
    local setting = Settings.RegisterProxySetting(category, PREFIX .. key, varType, name, defaultValue, getValue, setValue)
    proxies[#proxies + 1] = setting
    return setting
end

-- Re-read every control (after switching profile or resetting).
function Options.Refresh()
    for _, setting in ipairs(proxies) do
        setting:NotifyUpdate()
    end
end

local function Round(value)
    return math.floor(value + 0.5)
end

local UNIT_FORMATS = {
    count = function(value) return string.format("%d", value) end,
    seconds = function(value) return ns.FormatDuration(value) end,
    percent = function(value) return string.format("%d%%", value) end,
    level = function(value) return string.format("%d", value) end,
    minutes = function(value) return string.format(L["%d min"], value) end,
}
local SLIDER_LABELS = { count = L["Warn below"], percent = L["Warn below"], level = L["From level"], minutes = L["Minutes"] }

local function SliderOptions(rule, unit)
    local range = rule.range
    local options = Settings.CreateSliderOptions(range[1], range[2], range[3])
    local formatValue = UNIT_FORMATS[unit] or UNIT_FORMATS.count
    options:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, function(value)
        return formatValue(Round(value))
    end)
    return options
end

------------------------------------------------------------------------
-- Typed values: click a slider's value to type a number instead of dragging.
------------------------------------------------------------------------

-- Reads typed text as a number. Durations take "90", "90s", "2m" or "1m 30s"
-- (a bare number is seconds); everything else takes the first number ("45%").
function Options.ParseInput(text, unit)
    text = tostring(text or ""):lower()
    if unit == "seconds" then
        local total, found = 0, false
        for number, suffix in text:gmatch("(%d+%.?%d*)%s*(%a*)") do
            local factor = 1
            if suffix:sub(1, 1) == "h" then factor = 3600 elseif suffix:sub(1, 1) == "m" then factor = 60 end
            total, found = total + tonumber(number) * factor, true
        end
        return found and total or nil
    end
    local number = text:match("%-?%d+%.?%d*")
    return number and tonumber(number)
end

-- Stores typed text in the input's setting: clamped to the slider's range and
-- snapped to its step, as dragging would. Returns the stored value, or nil.
function Options.ApplyInput(input, text)
    local value = Options.ParseInput(text, input.unit)
    if not value then return nil end
    local minValue, maxValue, step = input.minValue, input.maxValue, input.step
    if step and step > 0 then value = minValue + Round((value - minValue) / step) * step end
    value = math.max(minValue, math.min(maxValue, Round(value)))
    input.setting:SetValue(value)
    return value
end

local function InputBox(frame)
    local steppers = frame.SliderWithSteppers
    local label = steppers and steppers.RightText
    if not (label and steppers.Slider) then return nil end
    if frame.preppedInput then return frame.preppedInput end

    local box = CreateFrame("EditBox", nil, steppers)
    box:SetSize(60, 20)
    box:SetPoint("LEFT", label, "LEFT", -2, 0)
    box:SetAutoFocus(false)
    box:SetFontObject("GameFontHighlightSmall")
    box:SetMaxLetters(10)
    box.background = box:CreateTexture(nil, "BACKGROUND")
    box.background:SetAllPoints()
    box.background:SetColorTexture(0, 0, 0, 0.8)
    box.background:Hide()

    local function Finish(self, apply)
        if apply and self.input then Options.ApplyInput(self.input, self:GetText()) end
        self.applyOnBlur = false
        self:ClearFocus()
    end
    box:SetScript("OnEditFocusGained", function(self)
        if not (self.input and steppers.Slider:IsEnabled()) then self:ClearFocus(); return end
        self.applyOnBlur = true
        label:Hide()
        self.background:Show()
        self:SetText(tostring(Round(self.input.setting:GetValue())))
        self:HighlightText()
    end)
    box:SetScript("OnEditFocusLost", function(self)
        if self.applyOnBlur and self.input then Options.ApplyInput(self.input, self:GetText()) end
        self.applyOnBlur = false
        self:SetText("")
        self.background:Hide()
        label:Show()
    end)
    box:SetScript("OnEnterPressed", function(self) Finish(self, true) end)
    box:SetScript("OnEscapePressed", function(self) Finish(self, false) end)
    box:SetScript("OnEnter", function(self)
        if not steppers.Slider:IsEnabled() then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(L["Click to type a value."], 1, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    box:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- Settings frames are pooled: hide the box when another control reuses this frame.
    hooksecurefunc(frame, "Init", function() box.input = nil; box:ClearFocus(); box:Hide() end)
    frame.preppedInput = box
    return box
end

-- Lets players type a slider's value; `initializer` is the slider's row.
local function AddValueInput(initializer, setting, minValue, maxValue, step, unit)
    local input = { setting = setting, minValue = minValue, maxValue = maxValue, step = step, unit = unit }
    initializer.preppedInput = input
    local initFrame = initializer.InitFrame
    initializer.InitFrame = function(self, frame, ...)
        if initFrame then initFrame(self, frame, ...) end
        local box = InputBox(frame)
        if box then
            box.input = input
            box:Show()
        end
    end
end

local function RuleInput(initializer, setting, rule, unit)
    local range = rule.range
    AddValueInput(initializer, setting, range[1], range[2], range[3], unit)
    return initializer
end

local function OnRuleChanged()
    Prepped:CheckReminders()
end

local function ThresholdSetting(category, rule, key, name)
    local id, default = rule.id, rule.defaultThreshold
    return Proxy(category, id .. key, Settings.VarType.Number, name, default,
        function() return Prepped:GetRuleThreshold(id, default) end,
        function(value)
            Prepped:SetRuleThreshold(id, Round(value))
            OnRuleChanged()
        end)
end

-- One rule = a checkbox, a checkbox with a threshold slider, a plain slider, or
-- a checkbox with an indented "warn when expiring" row for buffs.
local function AddRule(category, layout, rule)
    if not rule or added[rule.id] then return end
    added[rule.id] = true
    local id = rule.id

    if rule.sliderOnly then
        local setting = ThresholdSetting(category, rule, "", rule.label)
        RuleInput(Settings.CreateSlider(category, setting, SliderOptions(rule, rule.unit), rule.description),
            setting, rule, rule.unit)
        return
    end

    local enabled = Proxy(category, id, Settings.VarType.Boolean, rule.label, rule.defaultEnabled ~= false,
        function() return Prepped:GetRuleSetting(id) end,
        function(value)
            Prepped:SetRuleEnabled(id, value)
            OnRuleChanged()
        end)

    if rule.hasLowWarningToggle then
        local enabledInitializer = Settings.CreateCheckbox(category, enabled, rule.description)
        local warn = Proxy(category, id .. "_LOW", Settings.VarType.Boolean, L["Warn when expiring"], true,
            function() return Prepped:IsLowEnabled(id) end,
            function(value)
                Prepped:SetLowEnabled(id, value)
                OnRuleChanged()
            end)
        local seconds = ThresholdSetting(category, rule, "_SECONDS", L["Time left"])
        local warnInitializer = CreateSettingsCheckboxSliderInitializer(
            warn, L["Warn when expiring"], L["Also warn shortly before the buff runs out."],
            seconds, SliderOptions(rule, "seconds"), L["Time left"], L["Warn when this much time is left."])
        RuleInput(warnInitializer, seconds, rule, "seconds")
        warnInitializer:SetParentInitializer(enabledInitializer, function() return enabled:GetValue() end)
        layout:AddInitializer(warnInitializer)
    elseif rule.defaultThreshold then
        local sliderLabel = rule.sliderLabel or SLIDER_LABELS[rule.unit] or rule.label
        local threshold = ThresholdSetting(category, rule, "_THRESHOLD", sliderLabel)
        layout:AddInitializer(RuleInput(CreateSettingsCheckboxSliderInitializer(
            enabled, rule.label, rule.description,
            threshold, SliderOptions(rule, rule.unit), sliderLabel, rule.description), threshold, rule, rule.unit))
    else
        Settings.CreateCheckbox(category, enabled, rule.description)
    end
end

local function AddRules(category, layout, ruleIds)
    for _, ruleId in ipairs(ruleIds) do
        AddRule(category, layout, Prepped:GetRule(ruleId))
    end
end

local function AddRulesForGroup(category, layout, group)
    for _, rule in ipairs(Prepped.AllRules) do
        if rule.group == group then
            AddRule(category, layout, rule)
        end
    end
end

local function Header(layout, text)
    layout:AddInitializer(CreateSettingsListSectionHeaderInitializer(text))
end

------------------------------------------------------------------------
-- Dialogs
------------------------------------------------------------------------
StaticPopupDialogs["PREPPED_CONFIRM_ACCOUNT_WIDE"] = {
    text = L["Use account-wide settings? This character's own Prepped settings will be cleared."],
    button1 = YES,
    button2 = NO,
    OnAccept = function()
        Prepped:ClearCharacterSettings()
        Prepped:SetAccountWide(true)
        Options.Refresh()
        Prepped:CheckReminders()
    end,
    OnCancel = function()
        Options.Refresh() -- puts the checkbox back
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
}

StaticPopupDialogs["PREPPED_RESET_ALL_SETTINGS"] = {
    text = L["Reset ALL Prepped settings? This clears account-wide settings, character profiles, snoozes and appearance."],
    button1 = RESET,
    button2 = CANCEL,
    OnAccept = function()
        Prepped:ResetAllSettings()
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    showAlert = true,
}

------------------------------------------------------------------------
-- Pages
------------------------------------------------------------------------
local function BuildGeneralPage(category, layout)
    Header(layout, L["General"])
    AddRule(category, layout, Prepped:GetRule("general_master"))

    local accountWide = Proxy(category, "ACCOUNT_WIDE", Settings.VarType.Boolean, L["Use Account-wide Settings"], true,
        function() return Prepped:IsAccountWide() end,
        function(value)
            if value then
                StaticPopup_Show("PREPPED_CONFIRM_ACCOUNT_WIDE")
            else
                Prepped:SetAccountWide(false)
                Options.Refresh()
                Prepped:CheckReminders()
            end
        end)
    Settings.CreateCheckbox(category, accountWide, Prepped:GetRule("general_account_wide").description)
    added.general_account_wide = true

    AddRules(category, layout, { "general_welcome", "general_sound" })

    Header(layout, L["Supplies"])
    AddRules(category, layout, { "general_water", "general_food_stock", "general_water_minlevel", "general_bandages",
        "general_repair", "general_repair_item", "general_gear_breaking", "general_bag_space", "general_hearthstone" })

    Header(layout, L["Weapon Enchants"])
    AddRules(category, layout, { "general_weapon_enchant" })

    Header(layout, L["Groups and Vendors"])
    AddRules(category, layout, { "general_group_check", "general_ready_check", "general_vendor_check",
        "general_group_announce", "general_group_announce_raids" })

    Header(layout, L["Leveling"])
    AddRules(category, layout, { "general_food", "general_camp", "general_sleeping_bag", "general_talents", "general_legacy" })

    Header(layout, L["Tracking"])
    AddRules(category, layout, { "general_tracking" })

    -- Anything on the General page not placed above
    AddRulesForGroup(category, layout, "General")

    layout:AddInitializer(CreateSettingsButtonInitializer(L["Reset All Settings"], RESET,
        function() StaticPopup_Show("PREPPED_RESET_ALL_SETTINGS") end,
        L["Reset every Prepped setting, profile, snooze and appearance option to its default."], true))
end

local function ColorToHex(color)
    return CreateColor(color.r, color.g, color.b, 1):GenerateHexColor()
end

local function ColorSetting(category, key, name, colorKey, defaultHex)
    return Proxy(category, key, Settings.VarType.String, name, defaultHex,
        function() return ColorToHex(Prepped:GetAppearance()[colorKey]) end,
        function(value)
            local color = Prepped:GetAppearance()[colorKey]
            color.r, color.g, color.b = CreateColorFromHexString(value):GetRGB()
            Prepped:ApplyAppearance(true)
        end)
end

local function AppearanceSlider(category, key, name, appKey, default, minValue, maxValue, step, format, tooltip)
    local setting = Proxy(category, key, Settings.VarType.Number, name, default,
        function() return Prepped:GetAppearance()[appKey] or default end,
        function(value)
            Prepped:GetAppearance()[appKey] = Round(value)
            Prepped:ApplyAppearance(true)
        end)
    local options = Settings.CreateSliderOptions(minValue, maxValue, step)
    options:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, function(value)
        return string.format(format, Round(value))
    end)
    AddValueInput(Settings.CreateSlider(category, setting, options, tooltip), setting, minValue, maxValue, step)
end

local function DisplayCheckbox(category, key, optionKey, name, default, tooltip)
    local setting = Proxy(category, key, Settings.VarType.Boolean, name, default,
        function() return Prepped:GetDisplayOption(optionKey) end,
        function(value) Prepped:SetDisplayOption(optionKey, value) end)
    Settings.CreateCheckbox(category, setting, tooltip)
end

local function BuildAppearancePage(category, layout)
    Header(layout, L["Position"])
    layout:AddInitializer(CreateSettingsButtonInitializer(L["Move Reminders"], L["Move"],
        function() Prepped:SetMoving(true) end,
        L["Shows sample reminders you can drag anywhere. Right-click them or press Escape when you're done. Edit Mode moves them too."], true))
    layout:AddInitializer(CreateSettingsButtonInitializer(L["Reset Position"], RESET,
        function() ns.Display:ResetPosition() end, L["Put the reminders back in their default place."], true))
    DisplayCheckbox(category, "GROW_UP", "growUp", L["Grow Upwards"], false,
        L["New reminders are added above the first one instead of below it."])

    Header(layout, L["Reminders"])
    DisplayCheckbox(category, "SHOW_ICONS", "showIcons", L["Show Icons"], true,
        L["Show the spell or item a reminder is about next to its text."])
    DisplayCheckbox(category, "CLICKABLE", "clickable", L["Clickable Reminders"], true,
        L["Out of combat, left-click a reminder to fix it (cast the buff, apply the poison, ...) and right-click it to snooze or turn it off. While a reminder shows, its text and icon catch your clicks instead of the world behind them."])

    Header(layout, L["Look"])
    AppearanceSlider(category, "FONT_SIZE", L["Font Size"], "fontSize", 18, 10, 40, 1, "%d", L["Size of the reminder text."])
    AppearanceSlider(category, "MIN_WIDTH", L["Minimum Width"], "minWidth", 400, 100, 1200, 10, "%d",
        L["Reminder bars are at least this wide and grow to fit longer text."])
    Settings.CreateColorSwatch(category, ColorSetting(category, "FONT_COLOR", L["Text Color"], "fontColor", "ffffd100"),
        L["Color of the reminder text."])
    Settings.CreateColorSwatch(category, ColorSetting(category, "BG_COLOR", L["Background Color"], "bgColor", "ff000000"),
        L["Color of the reminder bars."])

    local opacity = Proxy(category, "BG_OPACITY", Settings.VarType.Number, L["Background Opacity"], 50,
        function() return Round((Prepped:GetAppearance().bgColor.a or 0.5) * 100) end,
        function(value)
            Prepped:GetAppearance().bgColor.a = Round(value) / 100
            Prepped:ApplyAppearance(true)
        end)
    local options = Settings.CreateSliderOptions(0, 100, 5)
    options:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, function(value)
        return string.format("%d%%", Round(value))
    end)
    AddValueInput(Settings.CreateSlider(category, opacity, options, L["How see-through the reminder bars are."]),
        opacity, 0, 100, 5)
end

-- Called once SavedVariables are loaded (ADDON_LOADED).
function Options.Create()
    if Options.category then return Options.category end

    local category, layout = Settings.RegisterVerticalLayoutCategory("Prepped")
    BuildGeneralPage(category, layout)

    local appearance, appearanceLayout = Settings.RegisterVerticalLayoutSubcategory(category, L["Appearance"])
    BuildAppearancePage(appearance, appearanceLayout)

    Options.pages = { Appearance = appearance }
    local classNames = LOCALIZED_CLASS_NAMES_MALE or {}
    for _, page in ipairs(CLASS_PAGES) do
        local group, classToken = page[1], page[2]
        local subcategory, pageLayout = Settings.RegisterVerticalLayoutSubcategory(category, classNames[classToken] or group)
        AddRulesForGroup(subcategory, pageLayout, group)
        Options.pages[group] = subcategory
    end

    Settings.RegisterAddOnCategory(category)
    Options.category = category
    return category
end

-- Opens Prepped's options, on a rule group's page if given ("Mage", ...).
function Options.Open(group)
    if not Options.category then return false end
    local page = (group and Options.pages and Options.pages[group]) or Options.category
    Settings.OpenToCategory(page:GetID())
    return true
end
