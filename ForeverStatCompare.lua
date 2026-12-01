local ADDON = ...

local enabled = true

local cache = {}
local drawn = {}

-- One registry handles direct item bonuses and primary-stat inputs. Keys are
-- Forever's C_Item.GetItemStats keys (ITEM_MOD_*_SHORT); suffix matching also
-- accepts newly added school/resistance/rating keys without silently losing
-- their direct value.
local STAT_KEYS = {
    STRENGTH = "Strength", AGILITY = "Agility", STAMINA = "Stamina",
    INTELLECT = "Intellect", SPIRIT = "Spirit", HEALTH = "Health", MANA = "Mana",
    ARMOR = "Armor", ATTACK_POWER = "AttackPower", MELEE_ATTACK_POWER = "AttackPower",
    RANGED_ATTACK_POWER = "RangedAttackPower", SPELL_HEALING_DONE = "Healing",
    HEALTH_REGEN = "HP5", HEALTH_REGENERATION = "HP5",
    MANA_REGENERATION = "MP5", MANA_REGEN = "MP5",
    DEFENSE_SKILL_RATING = "Defense", DEFENSE = "Defense",
    CRIT_RATING = "CritRating", CRIT_MELEE_RATING = "MeleeCritRating",
    CRIT_RANGED_RATING = "RangedCritRating", CRIT_SPELL_RATING = "SpellCritRating",
    DODGE_RATING = "DodgeRating", PARRY_RATING = "ParryRating", BLOCK_RATING = "BlockRating",
    HIT_RATING = "HitRating", HIT_MELEE_RATING = "MeleeHitRating",
    HIT_RANGED_RATING = "RangedHitRating", HIT_SPELL_RATING = "SpellHitRating",
    SPELL_HIT_RATING = "SpellHitRating", HASTE_RATING = "HasteRating",
    HASTE_MELEE_RATING = "MeleeHasteRating", HASTE_RANGED_RATING = "RangedHasteRating",
    HASTE_SPELL_RATING = "SpellHasteRating",
    FIRE_RESISTANCE = "FireResistance", RESISTANCE_FIRE = "FireResistance",
    NATURE_RESISTANCE = "NatureResistance", RESISTANCE_NATURE = "NatureResistance",
    FROST_RESISTANCE = "FrostResistance", RESISTANCE_FROST = "FrostResistance",
    SHADOW_RESISTANCE = "ShadowResistance", RESISTANCE_SHADOW = "ShadowResistance",
    ARCANE_RESISTANCE = "ArcaneResistance", RESISTANCE_ARCANE = "ArcaneResistance",
}

local LABELS = {
    Strength = "Strength", Agility = "Agility", Stamina = "Stamina",
    Intellect = "Intellect", Spirit = "Spirit", Health = "Health",
    AttackPower = "Attack power", RangedAttackPower = "Ranged attack power",
    Armor = "Armor", Defense = "Defense", Crit = "Melee crit", RangedCrit = "Ranged crit",
    SpellCrit = "Spell crit", Dodge = "Dodge", Parry = "Parry", Block = "Block",
    Hit = "Melee hit", RangedHit = "Ranged hit", SpellHit = "Spell hit",
    Haste = "Melee haste", RangedHaste = "Ranged haste", SpellHaste = "Spell haste",
    Healing = "Healing", MP5 = "Mana regen",
    HP5 = "Health regen", Mana = "Mana", FireResistance = "Fire resistance",
    NatureResistance = "Nature resistance", FrostResistance = "Frost resistance",
    ShadowResistance = "Shadow resistance", ArcaneResistance = "Arcane resistance",
}

local function StatForItemKey(key)
    local token = type(key) == "string" and key:match("^ITEM_MOD_(.-)_SHORT$")
    if not token then return end
    return STAT_KEYS[token]
end

local function UsableNumber(value)
    return type(value) == "number" and not (issecretvalue and issecretvalue(value))
end

local function ItemLink(tooltip)
    if not tooltip then return end
    local link
    if TooltipUtil and TooltipUtil.GetDisplayedItem then
        local _, displayed = TooltipUtil.GetDisplayedItem(tooltip)
        link = displayed
    end
    -- ShoppingTooltip frames on Forever do not always expose their item
    -- through TooltipUtil; the installed working bag addons use GetItem().
    if not link and tooltip.GetItem then
        local _, fallback = tooltip:GetItem()
        link = fallback
    end
    return link
end

local BASE_ARMOR_INVENTORY_TYPES = {
    INVTYPE_HEAD = true, INVTYPE_SHOULDER = true, INVTYPE_CHEST = true,
    INVTYPE_ROBE = true, INVTYPE_WRIST = true, INVTYPE_HAND = true,
    INVTYPE_WAIST = true, INVTYPE_LEGS = true, INVTYPE_FEET = true,
    INVTYPE_CLOAK = true,
}

local function Stats(link)
    if type(link) ~= "string" or not C_Item or not C_Item.GetItemStats then return end
    local _, _, _, inventoryType = C_Item.GetItemInfoInstant(link)
    local scalesAsBaseArmor = BASE_ARMOR_INVENTORY_TYPES[inventoryType] == true
    local raw = C_Item.GetItemStats(link)
    if type(raw) ~= "table" then return end
    local out = {}
    for key, value in pairs(raw) do
        local stat = StatForItemKey(key)
        if stat and UsableNumber(value) then
            out[stat] = (out[stat] or 0) + value
        end
    end
    -- Enchants are a separate line on Forever tooltips. Use the printed base
    -- attribute and enchant together so a stat already in GetItemStats is not doubled.
    local baseStats = {}
    local enchantStats = {}
    -- GetItemStats does not always include English Equip: effects such as
    -- Attack Power. Read the item's own tooltip so equipped effects are part
    -- of the replacement delta too.
    if C_TooltipInfo and C_TooltipInfo.GetHyperlink then
        local data = C_TooltipInfo.GetHyperlink(link)
        for _, line in ipairs((data and data.lines) or {}) do
            local text = line.leftText
            if type(text) == "string" and not (issecretvalue and issecretvalue(text)) then
                local lower = text:lower()
                local plain = lower:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
                local amount, attr = plain:match("^%+(%d+)%s+(%a+)%s*$")
                if amount then baseStats[attr] = tonumber(amount) end
                -- Native item armor is printed as "N Armor" (without a +).
                -- Keep it separate from green Enchanted: Armor +N bonuses so
                -- form armor multipliers apply only to the item's base armor.
                local armor = plain:match("^(%d+)%s+armor%s*$")
                if armor then baseStats.armor = tonumber(armor) end
                if plain:match("^enchanted:") then
                    for stat, n in plain:gmatch("(%a+)%s+%+(%d+)") do enchantStats[stat] = tonumber(n) end
                end
                if lower:find("equip:", 1, true) then
                    local value = lower:match("%+(%d+)%s+attack power") or lower:match("attack power by (%d+)")
                    -- GetItemStats includes equip effects when it exposes that
                    -- stat. Parse the tooltip only as a fallback to avoid adding
                    -- the same Equip: bonus twice.
                    if value and not out.AttackPower then out.EquipAttackPower = (out.EquipAttackPower or 0) + tonumber(value) end
                    value = lower:match("%+(%d+)%s+ranged attack power") or lower:match("ranged attack power by (%d+)")
                    if value and not out.RangedAttackPower then out.EquipRangedAttackPower = (out.EquipRangedAttackPower or 0) + tonumber(value) end
                end
            end
        end
    end
    for _, key in ipairs({ "Strength", "Agility", "Stamina", "Intellect", "Spirit" }) do
        local stat = key:lower()
        if enchantStats[stat] then out[key] = (baseStats[stat] or 0) + enchantStats[stat] end
    end
    local itemArmor = baseStats.armor
    if itemArmor == nil then itemArmor = out.Armor or 0 end
    local enchantArmor = enchantStats.armor or 0
    if scalesAsBaseArmor then
        -- Native armor on equipped armor pieces, including cloaks, receives
        -- the Druid form multiplier. Keep enchant armor separate.
        out.Armor = itemArmor
        out.BonusArmor = enchantArmor
    else
        -- Armor on jewelry, trinkets, and other non-armor slots is a
        -- flat bonus. Keep it out of the form-scaled base-armor component.
        out.Armor = 0
        out.BonusArmor = itemArmor + enchantArmor
    end
    return out
end

local function Difference(new, old)
    local out = {}
    for key, value in pairs(new or {}) do out[key] = value end
    for key, value in pairs(old or {}) do out[key] = (out[key] or 0) - value end
    return out
end

local function Number(v)
    if math.abs(v - math.floor(v + 0.5)) < 0.01 then return tostring(math.floor(v + 0.5)) end
    return string.format("%.2f", v)
end

local function Signed(v)
    return v > 0 and "+" .. Number(v) or Number(v)
end

local function FindSlot(link)
    for i = 1, 19 do
        local worn = GetInventoryItemLink("player", i)
        if worn and not (issecretvalue and issecretvalue(worn)) and worn == link then return i end
    end
end

local DIRECT_ROWS = {
    { "Healing", "Healing", "" }, { "HP5", "Health regen", " per 5 sec" },
    { "MP5", "Mana regen", " per 5 sec" },
    { "CritRating", "Crit rating", "" }, { "MeleeCritRating", "Melee crit rating", "" },
    { "SpellCritRating", "Spell crit rating", "" },
    { "ParryRating", "Parry rating", "" }, { "BlockRating", "Block rating", "" },
    { "HitRating", "Hit rating", "" }, { "MeleeHitRating", "Melee hit rating", "" },
    { "SpellHitRating", "Spell hit rating", "" }, { "HasteRating", "Haste rating", "" },
    { "MeleeHasteRating", "Melee haste rating", "" }, { "SpellHasteRating", "Spell haste rating", "" },
    { "FireResistance", "Fire resistance", "" }, { "NatureResistance", "Nature resistance", "" },
    { "FrostResistance", "Frost resistance", "" }, { "ShadowResistance", "Shadow resistance", "" },
    { "ArcaneResistance", "Arcane resistance", "" },
}

local function AddRow(rows, label, value, suffix)
    if UsableNumber(value) and math.abs(value) >= 0.005 then
        rows[#rows + 1] = { label .. ": " .. Signed(value) .. (suffix or ""), value < 0 and 1 or 0.35 }
    end
end

local function SafeDelta(fn, ...)
    if type(fn) ~= "function" then return end
    local ok, value = pcall(fn, ...)
    if ok and UsableNumber(value) then return value end
end

local function StatAmount(index)
    if not index then return end
    local _, effective = UnitStat("player", index)
    if UsableNumber(effective) then return effective end
end

local function ConversionDelta(fn, index, delta)
    if not index or not UsableNumber(delta) or delta == 0 then return 0 end
    local current = StatAmount(index)
    if not current then return end
    local before = SafeDelta(fn, index, current)
    local after = SafeDelta(fn, index, current + delta)
    if before and after then return after - before end
end

local function EffectivePrimaryDelta(index, delta)
    local current = StatAmount(index)
    if current then return current, current + delta end
end

local function BreakpointDelta(current, after, breakpoint, rate)
    if not (UsableNumber(current) and UsableNumber(after) and UsableNumber(rate)) then return end
    local function total(v)
        return math.min(v, breakpoint) + math.max(v - breakpoint, 0) * rate
    end
    return total(after) - total(current)
end

local function TruncateTowardZero(value)
    if value < 0 then return math.ceil(value) end
    return math.floor(value)
end

local function AddPrimaryConversions(rows, delta, form, classFile)
    local ap = (delta.AttackPower or 0) + (delta.EquipAttackPower or 0)
    local rangedAP = (delta.RangedAttackPower or 0) + (delta.EquipRangedAttackPower or 0)
    local strDelta, agiDelta = delta.Strength or 0, delta.Agility or 0

    if strDelta ~= 0 then
        local amount = ConversionDelta(GetAttackPowerForStat, LE_UNIT_STAT_STRENGTH, strDelta)
        if amount then ap = ap + amount end
    end
    if agiDelta ~= 0 then
        local melee = ConversionDelta(GetAttackPowerForStat, LE_UNIT_STAT_AGILITY, agiDelta)
        local ranged = ConversionDelta(GetRangedAttackPowerForStat, LE_UNIT_STAT_AGILITY, agiDelta)
        if classFile == "DRUID" then
            if form == "Cat" then ap = ap + agiDelta end
            if ranged then rangedAP = rangedAP + ranged end
        else
            if melee then ap = ap + melee end
            if ranged then rangedAP = rangedAP + ranged end
        end
    end
    AddRow(rows, "Attack power", ap)
    if classFile ~= "DRUID" and (classFile == "WARRIOR" or classFile == "HUNTER" or classFile == "ROGUE") then
        AddRow(rows, "Ranged attack power", rangedAP)
    end

    if agiDelta ~= 0 then
        local crit = ConversionDelta(GetCritChanceFromStat, LE_UNIT_STAT_AGILITY, agiDelta)
        -- Forever's observed unshifted Druid sheet delta at level 32 is
        -- +0.19% for +18 Agility. The shifted forms use the live Forever
        -- stat-conversion API above; retain this measured Humanoid-specific
        -- sheet ratio rather than reusing the shifted-form result.
        if classFile == "DRUID" and form == "Humanoid" then
            crit = agiDelta * (0.19 / 18) / 100
        end
        AddRow(rows, "Melee crit", crit and crit * 100, "%")
        if classFile ~= "DRUID" and (classFile == "WARRIOR" or classFile == "HUNTER" or classFile == "ROGUE") then
            AddRow(rows, "Ranged crit", crit and crit * 100, "%")
        end
    end

    local intDelta = delta.Intellect or 0
    if intDelta ~= 0 then
        local spellCrit = ConversionDelta(GetSpellCritChanceFromStat, LE_UNIT_STAT_INTELLECT, intDelta)
        AddRow(rows, "Spell crit", spellCrit and spellCrit * 100, "%")
    end

    -- Forever's verified defense contribution is 0.04 percentage points per
    -- Defense point. Dodge rating is 12 rating per 1% at every level. The
    -- server-side Agility-to-Dodge marginal is not exposed by the client, so
    -- don't infer or print that component.
    local dodge = (delta.Defense or 0) * 0.04 + (delta.DodgeRating or 0) / 12
    AddRow(rows, "Dodge", dodge, "%")

    local stamDelta, health = delta.Stamina or 0, delta.Health or 0
    if stamDelta ~= 0 then
        local current, after = EffectivePrimaryDelta(LE_UNIT_STAT_STAMINA, stamDelta)
        local perStamina = SafeDelta(UnitHPPerStamina, "player")
        local derived = current and after and perStamina and BreakpointDelta(current, after, 20, perStamina)
        if derived then health = health + derived end
    end
    -- Endurance increases a Tauren's total health by 5%, including the health
    -- gained or lost from an item. Preserve the client's Stamina breakpoint,
    -- then apply the racial modifier and truncate toward zero.
    local _, race = UnitRace("player")
    if race == "Tauren" then health = TruncateTowardZero(health * 1.05) end
    AddRow(rows, "Health", health)

    local mana = delta.Mana or 0
    if intDelta ~= 0 then
        local current, after = EffectivePrimaryDelta(LE_UNIT_STAT_INTELLECT, intDelta)
        local derived = current and after and BreakpointDelta(current, after, 20, 15)
        if derived then mana = mana + derived end
    end
    AddRow(rows, "Mana", mana)
end

-- User-supplied WoW Forever level-60 Spirit estimates, shown as resource
-- equivalents only. Paladin and Warrior use the lower end of the supplied ranges.
local SPIRIT_MP5_PER_POINT = {
    DRUID = 0.50, HUNTER = 0.50, PALADIN = 0.50, SHAMAN = 0.50,
    PRIEST = 0.625, MAGE = 0.625, WARLOCK = 0.625,
}
local SPIRIT_HP5_PER_POINT = { DRUID = 0.225, WARRIOR = 1.90, ROGUE = 1.25 }

local function AddSpiritRegeneration(rows, spiritDelta, classFile)
    if not UsableNumber(spiritDelta) or spiritDelta == 0 then return end
    local mp5 = SPIRIT_MP5_PER_POINT[classFile]
    local hp5 = SPIRIT_HP5_PER_POINT[classFile]
    if mp5 then AddRow(rows, "MP5", spiritDelta * mp5) end
    if hp5 then AddRow(rows, "HP5", spiritDelta * hp5) end
end

local function KnowsMoonkinForm()
    if C_SpellBook and type(C_SpellBook.IsSpellKnown) == "function"
        and Enum and Enum.SpellBookSpellBank then
        local ok, known = pcall(C_SpellBook.IsSpellKnown, 24858, Enum.SpellBookSpellBank.Player)
        if ok and type(known) == "boolean" then return known end
    end
    if type(IsSpellKnown) == "function" then
        local ok, known = pcall(IsSpellKnown, 24858)
        if ok and type(known) == "boolean" then return known end
    end
    return false
end

local function KnowsSpell(spellID)
    if C_SpellBook and type(C_SpellBook.IsSpellKnown) == "function"
        and Enum and Enum.SpellBookSpellBank then
        local ok, known = pcall(C_SpellBook.IsSpellKnown, spellID, Enum.SpellBookSpellBank.Player)
        if ok and type(known) == "boolean" then return known end
    end
    if type(IsSpellKnown) == "function" then
        local ok, known = pcall(IsSpellKnown, spellID)
        if ok and type(known) == "boolean" then return known end
    end
    return false
end

local function SpellLevelLearned(spellID, fallback)
    if C_Spell and type(C_Spell.GetSpellLevelLearned) == "function" then
        local ok, level = pcall(C_Spell.GetSpellLevelLearned, spellID)
        if ok and UsableNumber(level) and level > 0 then return level end
    end
    return fallback
end

local function LearnedBearForm()
    local level = UnitLevel("player")
    if not UsableNumber(level) then return end

    -- Read Forever's learned level and check the actual spellbook so an
    -- untrained character is never treated as having the higher form.
    local direBearLevel = SpellLevelLearned(9634, 40)
    local bearLevel = SpellLevelLearned(5487, 10)
    if level >= direBearLevel and KnowsSpell(9634) then return "Dire Bear", 9634 end
    if level >= bearLevel and KnowsSpell(5487) then return "Bear", 5487 end
end

local function ArmorMultiplierFromSpell(spellID)
    if not C_Spell or type(C_Spell.GetSpellDescription) ~= "function" then return end
    local ok, description = pcall(C_Spell.GetSpellDescription, spellID)
    if not ok or type(description) ~= "string" or description == "" then return end

    -- Forever's Bear Form spell text states the percentage increase to armor
    -- contributed by items. Convert that client-provided increase to its total
    -- multiplier; don't assume the character has learned a particular form.
    local percent = description:match("(%d+)%s*%%")
    percent = percent and tonumber(percent)
    if percent then return 1 + percent / 100 end
end

local function BuildRows(newLink, oldLink)
    local incoming, equipped = Stats(newLink), Stats(oldLink)
    if not incoming or not equipped then return end
    local delta, rows = Difference(incoming, equipped), {}
    for _, spec in ipairs(DIRECT_ROWS) do AddRow(rows, spec[2], delta[spec[1]], spec[3]) end

    local _, classFile = UnitClass("player")
    if classFile == "DRUID" then
        -- Show the complete effective armor delta by form, rather than a
        -- separate raw armor row plus an Agility-only row.
        local baseArmorDelta = delta.Armor or 0
        local bonusArmorDelta = delta.BonusArmor or 0
        local agilityArmorDelta = (delta.Agility or 0) * 2
        local bearName, bearSpellID = LearnedBearForm()
        local bearMultiplier = bearSpellID and ArmorMultiplierFromSpell(bearSpellID)
        local forms = { { name = "Cat", armorMultiplier = 1 } }
        if bearName then
            forms[#forms + 1] = {
                name = bearName,
                armorMultiplier = bearMultiplier,
            }
        end
        local hasMoonkinForm = KnowsMoonkinForm()
        forms[#forms + 1] = {
            name = hasMoonkinForm and "Moonkin" or "Humanoid",
            armorMultiplier = hasMoonkinForm and 4.6 or 1,
        }
        for _, form in ipairs(forms) do
            local formRows = {}
            AddSpiritRegeneration(formRows, delta.Spirit, classFile)
            AddPrimaryConversions(formRows, delta, form.name, classFile)
            if form.armorMultiplier then
                AddRow(formRows, "Effective armor",
                    baseArmorDelta * form.armorMultiplier + bonusArmorDelta + agilityArmorDelta)
            end
            if #formRows > 0 then
                rows[#rows + 1] = { form.name, heading = true }
                for _, row in ipairs(formRows) do rows[#rows + 1] = row end
            end
        end
    else
        AddSpiritRegeneration(rows, delta.Spirit, classFile)
        local armor = (delta.Armor or 0) + (delta.BonusArmor or 0)
        AddRow(rows, "Armor", armor)
        AddPrimaryConversions(rows, delta, "Player", classFile)
    end
    return rows
end
local function OwnerOf(frame)
    if frame == ShoppingTooltip1 or frame == ShoppingTooltip2 then return GameTooltip end
    if frame == ItemRefShoppingTooltip1 or frame == ItemRefShoppingTooltip2 then return ItemRefTooltip end
end

local footers = {}
local pendingFooterPositions = {}
local pendingFooterHides = {}
local footerPositioner = CreateFrame("Frame", nil, UIParent)
footerPositioner:SetSize(1, 1)
footerPositioner:Show()

local function GetFooter(frame)
    if footers[frame] then return footers[frame] end
    local footer = CreateFrame("Frame", nil, UIParent)
    footer:SetClampedToScreen(true)
    footer:SetFrameStrata(frame:GetFrameStrata())
    footer:SetFrameLevel(frame:GetFrameLevel() + 2)

    local skin = CreateFrame("Frame", nil, footer, "NineSlicePanelTemplate")
    skin:SetAllPoints()
    skin:SetFrameLevel(footer:GetFrameLevel())
    NineSliceUtil.DisableSharpening(skin)
    NineSliceUtil.ApplyLayout(skin, NineSliceUtil.GetLayout("TooltipDefaultLayout"))
    for _, name in ipairs({ "TopEdge", "BottomEdge", "LeftEdge", "RightEdge",
        "TopLeftCorner", "TopRightCorner", "BottomLeftCorner", "BottomRightCorner" }) do
        local piece = skin[name]
        if piece then
            piece:SetDesaturated(true)
            piece:SetVertexColor(0.14, 0.14, 0.14)
        end
    end
    local center = frame.NineSlice and frame.NineSlice.Center
    if center then
        skin:SetCenterColor(center:GetVertexColor())
        skin.Center:SetAlpha(center:GetAlpha())
        skin:SetAlpha(frame.NineSlice:GetAlpha())
    else
        skin:SetCenterColor(TOOLTIP_DEFAULT_BACKGROUND_COLOR:GetRGB())
    end

    local label = footer:CreateFontString(nil, "OVERLAY", "GameTooltipText")
    label:SetPoint("TOPLEFT", 10, -7)
    label:SetPoint("TOPRIGHT", -10, -7)
    label:SetJustifyH("LEFT")
    footer.label = label
    footers[frame] = footer
    return footer
end

local function AnchorFooter(frame, footer)
    local header = frame.CompareHeader or frame
    footer:SetWidth(frame:GetWidth())
    footer:SetHeight(footer.label:GetStringHeight() + 14)
    footer:ClearAllPoints()

    local frameBottom, screenBottom = frame:GetBottom(), UIParent:GetBottom()
    local frameScale = frame:GetEffectiveScale()
    local screenScale = UIParent:GetEffectiveScale()
    local footerHeight = footer:GetHeight() * footer:GetEffectiveScale()
    local roomBelow = frameBottom and screenBottom
        and (frameBottom * frameScale - screenBottom * screenScale)

    if roomBelow and roomBelow < footerHeight then
        local screenTop = UIParent:GetTop()
        local headerTop = header:GetTop()
        local roomAbove = screenTop and headerTop
            and (screenTop * screenScale - headerTop * header:GetEffectiveScale()) or 0
        local shiftDown = math.max(0, footerHeight - roomAbove)

        if shiftDown > 0 then
            local group
            if frame == ShoppingTooltip1 or frame == ShoppingTooltip2 then
                group = { ShoppingTooltip1, ShoppingTooltip2 }
            else
                group = { ItemRefShoppingTooltip1, ItemRefShoppingTooltip2 }
            end

            local screenLeft = UIParent:GetLeft()
            local positions = {}
            local lowestBottom = math.huge
            for _, comparison in ipairs(group) do
                if comparison and comparison:IsShown() then
                    local left, bottom = comparison:GetLeft(), comparison:GetBottom()
                    if left and bottom then
                        local scale = comparison:GetEffectiveScale()
                        positions[#positions + 1] = {
                            frame = comparison,
                            left = left * scale,
                            bottom = bottom * scale,
                        }
                        lowestBottom = math.min(lowestBottom, bottom * scale)
                    end
                end
            end

            local availableDown = screenBottom and lowestBottom < math.huge
                and math.max(0, lowestBottom - screenBottom * screenScale) or 0
            shiftDown = math.min(shiftDown, availableDown)
            if screenLeft and screenBottom and shiftDown > 0 then
                for _, position in ipairs(positions) do
                    position.frame:ClearAllPoints()
                    position.frame:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT",
                        (position.left - screenLeft * screenScale) / screenScale,
                        (position.bottom - screenBottom * screenScale - shiftDown) / screenScale)
                end
            end
        end

        footer:SetPoint("BOTTOMLEFT", header, "TOPLEFT", 0, 0)
    else
        footer:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", 0, 0)
    end
end

local function RunQueuedFooterPositions(self)
    self:SetScript("OnUpdate", nil)
    local queued = pendingFooterPositions
    pendingFooterPositions = {}
    for frame, footer in pairs(queued) do
        if frame:IsShown() and not frame:IsForbidden() and drawn[frame] == footer.positionKey then
            AnchorFooter(frame, footer)
            if not footer:IsShown() then footer:Show() end
            local header = frame.CompareHeader or frame
            local bottom, headerTop = frame:GetBottom(), header:GetTop()
            footer.positionBottom = bottom and bottom * frame:GetEffectiveScale()
            footer.positionHeaderTop = headerTop and headerTop * header:GetEffectiveScale()
        end
    end
end

local function QueueFooterPosition(frame, footer)
    footer.positionKey = drawn[frame]
    pendingFooterPositions[frame] = footer
    footerPositioner:SetScript("OnUpdate", RunQueuedFooterPositions)
end

local function HideFooter(frame)
    drawn[frame] = nil
    cache[frame] = nil
    if footers[frame] then
        footers[frame]:Hide()
        footers[frame].comparisonKey = nil
            footers[frame].positionKey = nil
            footers[frame].positionBottom = nil
            footers[frame].positionHeaderTop = nil
        footers[frame].auctionHouseContext = nil
        footers[frame].candidateLink = nil
    end
end

local function IsAuctionHouseComparison(frame)
    if OwnerOf(frame) ~= GameTooltip or not GameTooltip.GetOwner then return false end
    local owner = GameTooltip:GetOwner()
    while owner do
        if type(owner.GetAuctionHouseFrame) == "function" then
            local ok, auctionHouse = pcall(owner.GetAuctionHouseFrame, owner)
            if ok and auctionHouse then return true end
        end
        if type(owner.GetParent) ~= "function" then break end
        local ok, parent = pcall(owner.GetParent, owner)
        if not ok then break end
        owner = parent
    end
    return false
end

local function QueueFooterHide(frame)
    local ticket = {}
    pendingFooterHides[frame] = ticket
    C_Timer.After(0.2, function()
        if pendingFooterHides[frame] ~= ticket then return end
        pendingFooterHides[frame] = nil
        if frame:IsShown() then return end

        -- The Auction House may temporarily hide/rebuild a comparison tooltip
        -- while the same row remains hovered. Keep its detached panel if the
        -- owner is still showing that exact item; a changed item or a real
        -- mouse-leave will fail this check and clear the panel.
        local footer = footers[frame]
        local owner = OwnerOf(frame)
        if footer and footer.auctionHouseContext and owner and owner:IsShown() and footer.candidateLink then
            local currentLink = ItemLink(owner)
            if not (issecretvalue and issecretvalue(currentLink)) and currentLink == footer.candidateLink then
                return
            end
        end
        HideFooter(frame)
    end)
end

local function ShowComparisonStats(frame)
    local owner = OwnerOf(frame)
    if not enabled or not owner or frame:IsForbidden() then return end
    local auctionHouseContext = IsAuctionHouseComparison(frame)
    pendingFooterHides[frame] = nil
    if footers[frame] then footers[frame].auctionHouseContext = auctionHouseContext end
    local candidate, equipped = ItemLink(owner), ItemLink(frame)
    if issecretvalue and (issecretvalue(candidate) or issecretvalue(equipped)) then return end
    if not candidate or not equipped or candidate == equipped then return end

    local comparisonKey = candidate .. "\001" .. equipped
    local entry = cache[frame]
    if not entry or entry.key ~= comparisonKey then
        local rows = BuildRows(candidate, equipped)
        if not rows then return end
        entry = { key = comparisonKey, rows = rows }
        cache[frame] = entry
    end
    if #entry.rows == 0 then
        cache[frame] = nil
        return
    end
    pendingFooterHides[frame] = nil
    drawn[frame] = comparisonKey

    local lines = { "|cff3399ffSecondary Stat Changes|r" }
    local _, classFile = UnitClass("player")
    local classColor = RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]
    local classHex = "ffffffff"
    if classColor then
        classHex = string.format("ff%02x%02x%02x",
            math.floor(classColor.r * 255 + 0.5),
            math.floor(classColor.g * 255 + 0.5),
            math.floor(classColor.b * 255 + 0.5))
    end
    for _, row in ipairs(entry.rows) do
        if row.heading then
            lines[#lines + 1] = " "
            lines[#lines + 1] = "|c" .. classHex .. row[1] .. "|r"
            lines[#lines + 1] = "|cff3399ff--------------------|r"
        else
            local color = row.note and "|cffaaaaaa" or row[2] == 1 and "|cffff5959" or "|cff59ff80"
            lines[#lines + 1] = color .. row[1] .. "|r"
        end
    end
    local footer = GetFooter(frame)
    footer:SetWidth(frame:GetWidth())
    footer.auctionHouseContext = auctionHouseContext
    footer.candidateLink = candidate
    if footer.comparisonKey ~= comparisonKey then
        footer.label:SetText(table.concat(lines, "\n"))
        footer.comparisonKey = comparisonKey
    end
end

-- Forever's tooltip line post-call runs after the native item text is built.
-- Keep our custom stats separate from the native comparison. Move the panel
-- above the Equipped header only when it would otherwise run off the bottom.
TooltipDataProcessor.AddTooltipPreCall(TooltipDataProcessor.AllTypes, function(frame)
    -- Keep the existing panel visible during native tooltip refreshes. The
    -- matching post-call either repositions it or hides it for non-item data.
    drawn[frame] = nil
end)

TooltipDataProcessor.AddLinePostCall(Enum.TooltipDataLineType.ItemName, function(frame)
    if not enabled or not OwnerOf(frame) or frame:IsForbidden() then return end
    ShowComparisonStats(frame)
end)

TooltipDataProcessor.AddTooltipPostCall(TooltipDataProcessor.AllTypes, function(frame)
    local footer = footers[frame]
    if footer and OwnerOf(frame) and not frame:IsForbidden() then
        if drawn[frame] then
            local header = frame.CompareHeader or frame
            local frameBottom = frame:GetBottom()
            local headerTop = header:GetTop()
            local frameScale = frame:GetEffectiveScale()
            local headerScale = header:GetEffectiveScale()
            local moved = not frameBottom or not headerTop
                or not footer.positionBottom or not footer.positionHeaderTop
                or math.abs(frameBottom * frameScale - footer.positionBottom) > 2
                or math.abs(headerTop * headerScale - footer.positionHeaderTop) > 2
            if not footer:IsShown() or footer.positionKey ~= drawn[frame] or moved then
                QueueFooterPosition(frame, footer)
            end
        else
            if IsAuctionHouseComparison(frame) or (footer and footer.auctionHouseContext) then
                QueueFooterHide(frame)
            else
                HideFooter(frame)
            end
        end
    end
end)

for _, frame in ipairs({ ShoppingTooltip1, ShoppingTooltip2,
    ItemRefShoppingTooltip1, ItemRefShoppingTooltip2 }) do
    if frame then
        frame:HookScript("OnHide", function(self)
            local footer = footers[self]
            if IsAuctionHouseComparison(self) or (footer and footer.auctionHouseContext) then
                QueueFooterHide(self)
            else
                HideFooter(self)
            end
        end)
    end
end
SLASH_FOREVERSTATCOMPARE1 = "/fsc"
SlashCmdList.FOREVERSTATCOMPARE = function(msg)
    local command = (msg or ""):lower():match("^%s*(%S*)")
    if command == "on" then enabled = true
    elseif command == "off" then enabled = false
    else enabled = not enabled end
    print("Forever Stat Compare: " .. (enabled and "on" or "off"))
end
