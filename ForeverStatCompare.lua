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

local function AddRow(rows, label, value, suffix)
    if not UsableNumber(value) or math.abs(value) < 0.000001 then return end
    suffix = suffix or ""
    -- Multiple sources can contribute to one calculated stat.
    for index, row in ipairs(rows) do
        if row.label == label and row.suffix == suffix then
            value = row.value + value
            table.remove(rows, index)
            break
        end
    end
    if math.abs(value) >= 0.005 then
        rows[#rows + 1] = {
            label .. ": " .. Signed(value) .. suffix, value < 0 and 1 or 0.35,
            label = label, value = value, suffix = suffix,
        }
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

-- Only calculated changes belong in this panel. Direct item and enchant
-- bonuses already appear in the native comparison.
local function AddSharedConversions(rows, delta, heartRank)
    local intellect = (delta.Intellect or 0) * (1 + (heartRank or 0) * 0.02)
    if intellect ~= 0 then
        local crit = ConversionDelta(GetSpellCritChanceFromStat, LE_UNIT_STAT_INTELLECT, intellect)
        AddRow(rows, "Spell crit", crit and crit * 100, "%")
        local current, after = EffectivePrimaryDelta(LE_UNIT_STAT_INTELLECT, intellect)
        local mana = current and after and BreakpointDelta(current, after, 20, 15)
        AddRow(rows, "Mana", mana)
    end

    -- The sheet applies the defense bonus above the level cap. A rating
    -- conversion is read from the client at the current rating and after
    -- the replacement, preserving its level-dependent conversion.
    local defense = delta.Defense or 0
    if defense ~= 0 and type(UnitDefenseSkill) == "function" then
        local base, modifier = UnitDefenseSkill("player")
        local level = UnitLevel("player")
        if UsableNumber(base) and UsableNumber(modifier) and UsableNumber(level) then
            local current = base + modifier
            AddRow(rows, "Dodge", (math.max(0, current + defense - level * 5)
                - math.max(0, current - level * 5)) * 0.04, "%")
        end
    end

    local function RatingChange(index, change)
        if not index or not UsableNumber(change) or change == 0 then return end
        local current = SafeDelta(GetCombatRating, index)
        if not current or current + change < 0 then return end
        local before = SafeDelta(GetCombatRatingBonusForCombatRatingValue, index, current)
        local after = SafeDelta(GetCombatRatingBonusForCombatRatingValue, index, current + change)
        if before and after then return after - before end
    end
    local dodge = RatingChange(CR_DODGE, delta.DodgeRating)
    AddRow(rows, "Dodge", dodge, "%")
    local ratings = {
        { "Melee crit", CR_CRIT_MELEE, "CritRating", "MeleeCritRating" },
        { "Ranged crit", CR_CRIT_RANGED, "CritRating", "RangedCritRating" },
        { "Spell crit", CR_CRIT_SPELL, "CritRating", "SpellCritRating" },
        { "Melee hit", CR_HIT_MELEE, "HitRating", "MeleeHitRating" },
        { "Ranged hit", CR_HIT_RANGED, "HitRating", "RangedHitRating" },
        { "Spell hit", CR_HIT_SPELL, "HitRating", "SpellHitRating" },
        { "Melee haste", CR_HASTE_MELEE, "HasteRating", "MeleeHasteRating" },
        { "Ranged haste", CR_HASTE_RANGED, "HasteRating", "RangedHasteRating" },
        { "Spell haste", CR_HASTE_SPELL, "HasteRating", "SpellHasteRating" },
        { "Parry", CR_PARRY, nil, "ParryRating" },
        { "Block", CR_BLOCK, nil, "BlockRating" },
    }
    for _, spec in ipairs(ratings) do
        local change = (spec[3] and delta[spec[3]] or 0) + (delta[spec[4]] or 0)
        local value = RatingChange(spec[2], change)
        if value then
            -- Combine with a conversion already present, such as Intellect
            -- and spell crit rating, so the same stat appears only once.
            local found
            for _, row in ipairs(rows) do
                if row.label == spec[1] then
                    local total = row.value + value
                    row[1] = spec[1] .. ": " .. Signed(total) .. "%"
                    row[2] = total < 0 and 1 or 0.35
                    row.value = total
                    found = true
                    break
                end
            end
            if not found then AddRow(rows, spec[1], value, "%") end
        end
    end
end

local function AddHealthConversion(rows, delta, staminaMultiplier)
    local stamina = delta.Stamina or 0
    if stamina == 0 then return end
    local current = StatAmount(LE_UNIT_STAT_STAMINA)
    local perStamina = SafeDelta(UnitHPPerStamina, "player")
    if current and perStamina then
        local health = BreakpointDelta(current, current + stamina * staminaMultiplier, 20, perStamina)
        AddRow(rows, "Health", health)
    end
end
local HEART_OF_THE_WILD_SPELL_ID = 17003

local function HeartOfTheWildRank()
    if not C_ClassTalents or type(C_ClassTalents.GetActiveConfigID) ~= "function"
        or not C_Traits or type(C_Traits.GetConfigInfo) ~= "function"
        or type(C_Traits.GetTreeNodes) ~= "function"
        or type(C_Traits.GetNodeInfo) ~= "function"
        or type(C_Traits.GetEntryInfo) ~= "function"
        or type(C_Traits.GetDefinitionInfo) ~= "function" then
        return 0
    end

    local ok, rank = pcall(function()
        local configID = C_ClassTalents.GetActiveConfigID()
        if not UsableNumber(configID) then return 0 end
        local config = C_Traits.GetConfigInfo(configID)
        if type(config) ~= "table" or type(config.treeIDs) ~= "table" then return 0 end

        for _, treeID in ipairs(config.treeIDs) do
            local nodeIDs = C_Traits.GetTreeNodes(treeID)
            for _, nodeID in ipairs(nodeIDs or {}) do
                local node = C_Traits.GetNodeInfo(configID, nodeID)
                if node and (node.ranksPurchased or 0) > 0 then
                    for _, entryID in ipairs(node.entryIDs or {}) do
                        local entry = C_Traits.GetEntryInfo(configID, entryID)
                        local definition = entry and entry.definitionID
                            and C_Traits.GetDefinitionInfo(entry.definitionID)
                        if definition and definition.spellID == HEART_OF_THE_WILD_SPELL_ID then
                            return node.ranksPurchased
                        end
                    end
                end
            end
        end
        return 0
    end)

    if ok and UsableNumber(rank) then return math.max(0, math.min(5, rank)) end
    return 0
end

local function ActiveFormName(bearName)
    local id = SafeDelta(GetShapeshiftFormID)
    if id == 1 then return "Cat" end
    if id == 5 or id == 8 then return bearName end
    if id == 31 or id == 35 then return "Moonkin" end
    if id == 0 then return "Humanoid" end
end
local function AddDruidFormConversions(rows, delta, form, heartRank, armorMultiplier, activeForm)
    local strength = (delta.Strength or 0) * (form == "Cat" and (1 + heartRank * 0.02) or 1)
    local agility = delta.Agility or 0
    local ap = ConversionDelta(GetAttackPowerForStat, LE_UNIT_STAT_STRENGTH, strength)
    if ap then AddRow(rows, "Attack power", ap + (form == "Cat" and agility or 0)) end
    if not ap and form == "Cat" then AddRow(rows, "Attack power", agility) end

    -- Only the extra armor from the form and Agility is shown. The item's
    -- printed armor is already visible in the native comparison.
    if armorMultiplier then
        AddRow(rows, "Additional armor", (delta.Armor or 0) * (armorMultiplier - 1) + agility * 2)
    end
    local bear = form == "Bear" or form == "Dire Bear"
    AddHealthConversion(rows, delta, bear and (1 + heartRank * 0.04) or 1)

    if form == activeForm and agility ~= 0 then
        local crit = ConversionDelta(GetCritChanceFromStat, LE_UNIT_STAT_AGILITY, agility)
        AddRow(rows, "Melee crit", crit and crit * 100, "%")
    end
end

-- Move every equal, nonzero calculation to the top of the custom panel.
-- Missing values are never treated as zero or as a reading for another form.
local function GroupFormRows(forms, shared)
    local labels, seen, byForm = {}, {}, {}
    for index, form in ipairs(forms) do
        byForm[index] = {}
        for _, row in ipairs(form.rows) do
            byForm[index][row.label] = row
            if not seen[row.label] then
                labels[#labels + 1] = row.label
                seen[row.label] = true
            end
        end
    end
    local common = {}
    for _, label in ipairs(labels) do
        local first = byForm[1][label]
        local equal = first ~= nil
        for index = 2, #forms do
            local other = byForm[index][label]
            if not first or not other or other.suffix ~= first.suffix
                or math.abs(other.value - first.value) > 0.000001 then
                equal = false
                break
            end
        end
        if equal and #forms > 1 then
            shared[#shared + 1] = first
            common[label] = true
        end
    end
    for _, form in ipairs(forms) do
        local remaining = {}
        for _, row in ipairs(form.rows) do
            if not common[row.label] then remaining[#remaining + 1] = row end
        end
        if #remaining > 0 then
            shared[#shared + 1] = { form.name, heading = true }
            for _, row in ipairs(remaining) do shared[#shared + 1] = row end
        end
    end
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
    if not ok or type(description) ~= "string"
        or (issecretvalue and issecretvalue(description)) then return end
    -- Match the armor clause specifically. Other percentages can occur in
    -- the same description. If the localized text cannot be read, omit it.
    local percent = description:lower():match("armor contribution from items by (%d+)%s*%%")
    percent = percent and tonumber(percent)
    if percent then return 1 + percent / 100 end
end
local function BuildRows(newLink, oldLink)
    local incoming, equipped = Stats(newLink), Stats(oldLink)
    if not incoming or not equipped then return end
    local delta, rows = Difference(incoming, equipped), {}
    local _, classFile = UnitClass("player")
    local heartRank = classFile == "DRUID" and HeartOfTheWildRank() or 0
    AddSharedConversions(rows, delta, heartRank)
    if classFile == "DRUID" then
        local bearName, bearSpellID = LearnedBearForm()
        local forms = { { name = "Cat", armorMultiplier = 1 } }
        if bearName then
            forms[#forms + 1] = { name = bearName, armorMultiplier = ArmorMultiplierFromSpell(bearSpellID) }
        end
        if KnowsMoonkinForm() then
            forms[#forms + 1] = { name = "Moonkin", armorMultiplier = 4.6 }
        end
        forms[#forms + 1] = { name = "Humanoid", armorMultiplier = 1 }
        local activeForm = ActiveFormName(bearName)
        for _, form in ipairs(forms) do
            form.rows = {}
            AddDruidFormConversions(form.rows, delta, form.name, heartRank, form.armorMultiplier, activeForm)
        end
        GroupFormRows(forms, rows)
    else
        local strength, agility = delta.Strength or 0, delta.Agility or 0
        local strAP = ConversionDelta(GetAttackPowerForStat, LE_UNIT_STAT_STRENGTH, strength)
        local agiAP = ConversionDelta(GetAttackPowerForStat, LE_UNIT_STAT_AGILITY, agility)
        if strAP and agiAP then AddRow(rows, "Attack power", strAP + agiAP) end
        if classFile == "WARRIOR" or classFile == "HUNTER" or classFile == "ROGUE" then
            AddRow(rows, "Ranged attack power", ConversionDelta(GetRangedAttackPowerForStat, LE_UNIT_STAT_AGILITY, agility))
        end
        local crit = ConversionDelta(GetCritChanceFromStat, LE_UNIT_STAT_AGILITY, agility)
        AddRow(rows, "Melee crit", crit and crit * 100, "%")
        if classFile == "WARRIOR" or classFile == "HUNTER" or classFile == "ROGUE" then
            AddRow(rows, "Ranged crit", crit and crit * 100, "%")
        end
        AddRow(rows, "Additional armor", agility * 2)
        AddHealthConversion(rows, delta, 1)
    end
    return rows
end
local function OwnerOf(frame)
    if frame == ShoppingTooltip1 or frame == ShoppingTooltip2 then return GameTooltip end
    if frame == ItemRefShoppingTooltip1 or frame == ItemRefShoppingTooltip2 then return ItemRefTooltip end
end

local footers = {}
local pendingPositions = {}
local pendingHides = {}
local positioner = CreateFrame("Frame", nil, UIParent)
positioner:SetSize(1, 1)

local function GetFooter(frame)
    if footers[frame] then return footers[frame] end
    local footer = CreateFrame("Frame", nil, UIParent)
    footer:SetClampedToScreen(true)
    footer:SetFrameStrata(frame:GetFrameStrata())
    footer:SetFrameLevel(frame:GetFrameLevel() + 2)
    footer:Hide()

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
        if skin.Center then skin.Center:SetAlpha(center:GetAlpha()) end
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
    local width = frame:GetWidth()
    if not width or width <= 0 then return false end
    footer:SetWidth(width)
    footer:SetHeight(footer.label:GetStringHeight() + 14)
    local bottom, top = frame:GetBottom(), header:GetTop()
    local screenBottom, screenTop = UIParent:GetBottom(), UIParent:GetTop()
    local scale, screenScale = frame:GetEffectiveScale(), UIParent:GetEffectiveScale()
    local height = footer:GetHeight() * footer:GetEffectiveScale()
    if not bottom or not top or not screenBottom or not screenTop then return false end

    local below = bottom * scale - screenBottom * screenScale
    local above = screenTop * screenScale - top * header:GetEffectiveScale()
    footer:ClearAllPoints()
    if below >= height then
        footer:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", 0, 0)
    elseif above >= height then
        footer:SetPoint("BOTTOMLEFT", header, "TOPLEFT", 0, 0)
    else
        -- Only position our own panel. Moving a native shopping tooltip
        -- triggers its layout again and can make the equipped panel flash.
        local left, right = frame:GetLeft(), frame:GetRight()
        local screenLeft, screenRight = UIParent:GetLeft(), UIParent:GetRight()
        local physicalWidth = width * footer:GetEffectiveScale()
        if right and screenRight and screenRight * screenScale - right * scale >= physicalWidth then
            footer:SetPoint("TOPLEFT", frame, "TOPRIGHT", 0, 0)
        elseif left and screenLeft and left * scale - screenLeft * screenScale >= physicalWidth then
            footer:SetPoint("TOPRIGHT", frame, "TOPLEFT", 0, 0)
        elseif left and screenLeft then
            footer:SetPoint("TOPLEFT", UIParent, "TOPLEFT",
                (left * scale - screenLeft * screenScale) / footer:GetEffectiveScale(), 0)
        else
            return false
        end
    end
    return true
end

local function HideFooter(frame)
    drawn[frame] = nil
    pendingPositions[frame] = nil
    pendingHides[frame] = nil
    local footer = footers[frame]
    if footer then
        footer:Hide()
        footer.comparisonKey = nil
        footer.equippedLink = nil
    end
end

local function QueueFooterHide(frame)
    local ticket = {}
    pendingHides[frame] = ticket
    C_Timer.After(0.12, function()
        if pendingHides[frame] ~= ticket then return end
        pendingHides[frame] = nil
        local owner = OwnerOf(frame)
        if frame:IsShown() and owner and owner:IsShown() and drawn[frame] then
            local candidate, equipped = ItemLink(owner), ItemLink(frame)
            if type(candidate) == "string" and type(equipped) == "string"
                and not (issecretvalue and (issecretvalue(candidate) or issecretvalue(equipped)))
                and candidate .. "\001" .. equipped == drawn[frame] then
                return
            end
        end
        HideFooter(frame)
    end)
end
local function RunPositions(self)
    self:SetScript("OnUpdate", nil)
    local queued = pendingPositions
    pendingPositions = {}
    for frame, key in pairs(queued) do
        local footer = footers[frame]
        if footer and frame:IsShown() and not frame:IsForbidden() and drawn[frame] == key then
            if AnchorFooter(frame, footer) and not footer:IsShown() then footer:Show() end
        end
    end
end

local function QueuePosition(frame, key)
    pendingPositions[frame] = key
    positioner:SetScript("OnUpdate", RunPositions)
end

local function ShowComparisonStats(frame, data)
    local owner = OwnerOf(frame)
    if not enabled or not owner or frame:IsForbidden() then return end
    local candidate = ItemLink(owner)
    local equipped
    if data then
        if data.guid and C_Item and C_Item.GetItemLinkByGUID then
            local ok, link = pcall(C_Item.GetItemLinkByGUID, data.guid)
            if ok then equipped = link end
        elseif data.hyperlink then
            equipped = data.hyperlink
        end
    end
    equipped = equipped or (footers[frame] and footers[frame].equippedLink) or ItemLink(frame)
    if type(candidate) ~= "string" or type(equipped) ~= "string"
        or (issecretvalue and (issecretvalue(candidate) or issecretvalue(equipped))) then
        drawn[frame] = nil
        QueueFooterHide(frame)
        return
    end
    if candidate == equipped then
        drawn[frame] = nil
        QueueFooterHide(frame)
        return
    end

    local key = candidate .. "\001" .. equipped
    local entry = cache[frame]
    if not entry or entry.key ~= key then
        local ok, rows = pcall(BuildRows, candidate, equipped)
        if not ok or not rows then
            drawn[frame] = nil
            QueueFooterHide(frame)
            return
        end
        entry = { key = key, rows = rows }
        cache[frame] = entry
    end
    if #entry.rows == 0 then
        drawn[frame] = nil
        QueueFooterHide(frame)
        return
    end

    pendingHides[frame] = nil
    drawn[frame] = key
    local footer = GetFooter(frame)
    footer.equippedLink = equipped
    if footer.comparisonKey ~= key then
        local lines = { "|cff3399ffSecondary Stat Changes|r" }
        local _, classFile = UnitClass("player")
        local color = RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]
        local classHex = "ffffffff"
        if color then
            classHex = string.format("ff%02x%02x%02x",
                math.floor(color.r * 255 + 0.5),
                math.floor(color.g * 255 + 0.5),
                math.floor(color.b * 255 + 0.5))
        end
        for _, row in ipairs(entry.rows) do
            if row.heading then
                lines[#lines + 1] = " "
                lines[#lines + 1] = "|c" .. classHex .. row[1] .. "|r"
                lines[#lines + 1] = "|cff3399ff--------------------|r"
            else
                lines[#lines + 1] = (row[2] == 1 and "|cffff5959" or "|cff59ff80") .. row[1] .. "|r"
            end
        end
        footer.label:SetText(table.concat(lines, "\n"))
        footer.comparisonKey = key
    end
    QueuePosition(frame, key)
end

-- The post-call receives a fully processed item. Native comparison frames
-- retain their own anchors and visibility throughout the draw.
TooltipDataProcessor.AddTooltipPostCall(TooltipDataProcessor.AllTypes, function(frame, data)
    if not OwnerOf(frame) or frame:IsForbidden() then return end
    if data and data.type == Enum.TooltipDataType.Item and enabled then
        ShowComparisonStats(frame, data)
    elseif footers[frame] then
        drawn[frame] = nil
        QueueFooterHide(frame)
    end
end)

local comparisonFrames = { ShoppingTooltip1, ShoppingTooltip2, ItemRefShoppingTooltip1, ItemRefShoppingTooltip2 }
for _, frame in pairs(comparisonFrames) do
    if frame then frame:HookScript("OnHide", QueueFooterHide) end
end

-- Item links alone do not capture changes to the character's stats or talents.
local events = CreateFrame("Frame")
for _, event in ipairs({ "PLAYER_EQUIPMENT_CHANGED", "PLAYER_LEVEL_UP", "PLAYER_TALENT_UPDATE",
    "PLAYER_SPECIALIZATION_CHANGED", "UPDATE_SHAPESHIFT_FORM", "UNIT_STATS", "UNIT_AURA" }) do
    events:RegisterEvent(event)
end
events:SetScript("OnEvent", function(_, event, unit)
    if (event == "UNIT_STATS" or event == "UNIT_AURA" or event == "PLAYER_SPECIALIZATION_CHANGED")
        and unit and unit ~= "player" then return end
    cache = {}
    for frame, footer in pairs(footers) do
        footer.comparisonKey = nil
        if enabled and frame:IsShown() and not frame:IsForbidden() then ShowComparisonStats(frame) end
    end
end)

SLASH_FOREVERSTATCOMPARE1 = "/fsc"
SlashCmdList.FOREVERSTATCOMPARE = function(msg)
    local command = (msg or ""):lower():match("^%s*(%S*)")
    if command == "on" then enabled = true
    elseif command == "off" then enabled = false
    else enabled = not enabled end
    if not enabled then
        for frame in pairs(footers) do HideFooter(frame) end
    end
    print("Forever Stat Compare: " .. (enabled and "on" or "off"))
end
