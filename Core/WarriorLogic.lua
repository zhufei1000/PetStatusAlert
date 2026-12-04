-------------------------------------------------
-- PetStatusAlert Warrior stance support
-- Arms / Fury: warn while Defensive Stance is active
-------------------------------------------------

local _, PSA = ...
PSA = PSA or _G.PetStatusAlert

if PSA.IsForeverClient() then return end

local STATUS_KEY = PSA.WARRIOR_STATUS_KEY
local SPEC_WARRIOR_ARMS = 71
local SPEC_WARRIOR_FURY = 72
local SPELL_DEFENSIVE_STANCE = 386208
-- 战斗姿态（武器）/ 狂暴姿态（狂暴）与防御姿态互斥，施放后即离开防御姿态。
local SPELL_BATTLE_STANCE = 386164
local SPELL_BERSERKER_STANCE = 386196

local PET_STATUS_ORDER = PSA.PET_STATUS_ORDER
local IsAccessible = PSA.IsAccessibleValue
local GetPlayerSpecId = PSA.GetPlayerSpecId
local stanceAuraWanted = true

-------------------------------------------------
-- Localization extension
-------------------------------------------------

local function ExtendLocalization()
    local uiLocales = PSA.UI_LOCALE

    if type(uiLocales) == "table" then
        if uiLocales.enUS then
            uiLocales.enUS.SUBTITLE = "Customize warning text for supported pet states and class states. Leave blank to use the localized default."
            uiLocales.enUS.SUPPORT = "Supported: Hunter, Warlock, Unholy Death Knight, Frost Mage with Summon Water Elemental, Arms Warrior, Fury Warrior"
        end
        if uiLocales.zhCN then
            uiLocales.zhCN.SUBTITLE = "自定义受支持的宠物状态和职业状态提醒文字。留空时自动使用当前语言的默认文字。"
            uiLocales.zhCN.SUPPORT = "支持：猎人、术士、邪恶死亡骑士、点出召唤水元素的冰霜法师、武器战士、狂暴战士"
        end
        if uiLocales.zhTW then
            uiLocales.zhTW.SUBTITLE = "自訂受支援的寵物狀態與職業狀態提醒文字。留空時自動使用目前語言的預設文字。"
            uiLocales.zhTW.SUPPORT = "支援：獵人、術士、邪惡死亡騎士、點出召喚水元素的冰霜法師、武器戰士、狂怒戰士"
        end
        if uiLocales.ruRU then
            uiLocales.ruRU.SUBTITLE = "Настройте предупреждения для поддерживаемых состояний питомца и класса. Пустое поле использует локализованный текст по умолчанию."
            uiLocales.ruRU.SUPPORT = "Поддерживается: Охотник, Чернокнижник, Рыцарь смерти «Нечестивости», Маг «Льда» с элементалем воды, Воин «Оружие», Воин «Неистовство»"
        end
    end
end

local function IsWarrior()
    return PSA.GetPlayerClassFile() == "WARRIOR"
end

local function SupportsWarriorSpec(specId)
    return specId == SPEC_WARRIOR_ARMS or specId == SPEC_WARRIOR_FURY
end

local function SupportsWarriorStanceAlert()
    return IsWarrior() and SupportsWarriorSpec(GetPlayerSpecId())
end

local function ReplaceStatusOrder(values)
    local order = PSA.STATUS_ORDER
    if type(order) ~= "table" then
        return
    end

    for index = #order, 1, -1 do
        order[index] = nil
    end

    for index, statusKey in ipairs(values) do
        order[index] = statusKey
    end
end

local function RefreshStatusOrderForPlayer()
    if not IsWarrior() then
        ReplaceStatusOrder(PET_STATUS_ORDER)
        return
    end

    local specID = GetPlayerSpecId()
    local supports = SupportsWarriorSpec(specID)
    local watch = supports or not specID or specID == 0
    if watch ~= stanceAuraWanted then
        stanceAuraWanted = watch
        if PSA.RefreshWarriorAuraWatch then PSA.RefreshWarriorAuraWatch() end
    end
    if supports then
        ReplaceStatusOrder({ STATUS_KEY })
    else
        -- Protection Warrior is intentionally unsupported for this warning.
        ReplaceStatusOrder({})
    end
end

ExtendLocalization()

-- 注册防御姿态技能图标：图文/纯图标模式下 ShowStatus 会用它显示技能图标。
-- 依赖 AlertFrame 导出的 RegisterStatusIcon（AlertFrame 先于本文件加载）。
if type(PSA.RegisterStatusIcon) == "function" then
    PSA.RegisterStatusIcon("WARRIOR", STATUS_KEY, SPELL_DEFENSIVE_STANCE)
end

local OriginalRefreshLocaleTables = PSA.RefreshLocaleTables
if type(OriginalRefreshLocaleTables) == "function" then
    PSA.RefreshLocaleTables = function(...)
        OriginalRefreshLocaleTables(...)
        RefreshStatusOrderForPlayer()
    end
end

if type(PSA.RefreshLocaleTables) == "function" then
    PSA.RefreshLocaleTables()
else
    RefreshStatusOrderForPlayer()
end

-- The redesigned Display page uses pet statuses as generic preview samples.
-- On Warrior, transparently redirect those samples to the Warrior stance alert
-- so the preview and status line never show unrelated pet text.
local OriginalGetDisplayMessage = PSA.GetDisplayMessage
if type(OriginalGetDisplayMessage) == "function" then
    PSA.GetDisplayMessage = function(statusKey, classFile)
        if not classFile and IsWarrior() then
            statusKey = STATUS_KEY
        end
        return OriginalGetDisplayMessage(statusKey, classFile)
    end
end

local OriginalPreviewStatus = PSA.PreviewStatus
if type(OriginalPreviewStatus) == "function" then
    PSA.PreviewStatus = function(statusKey, classFile)
        if not classFile and IsWarrior() then
            statusKey = STATUS_KEY
        end
        return OriginalPreviewStatus(statusKey, classFile)
    end
end

-------------------------------------------------
-- Defensive Stance aura detection
-------------------------------------------------

local function IsReadableTable(value)
    return IsAccessible(value) and type(value) == "table" and (not canaccesstable or canaccesstable(value))
end

------------------------------------------------
-- Combat-safe stance tracking
-- When aura reads are restricted, only accessible player stance casts update the cache.
------------------------------------------------

-- 姿态是会话状态，不写入 SavedVariables：重登后沿用上一次会话的旧值
-- 在光环保密时会造成误报。登录/刷新时以可读光环或施法事件重新同步。
local defensiveStanceActive = nil
local stanceAuraKnown, stanceInstanceID

local function SetDefensiveStanceActive(active)
    defensiveStanceActive = active and true or false
end

local function CanReadDefensiveStanceAura()
    return not C_Secrets.ShouldSpellAuraBeSecret(SPELL_DEFENSIVE_STANCE)
end

local function SyncDefensiveStanceFromAura()
    stanceAuraKnown, stanceInstanceID = false, nil
    if not CanReadDefensiveStanceAura() then return end

    local aura = C_UnitAuras.GetPlayerAuraBySpellID(SPELL_DEFENSIVE_STANCE)
    if not IsAccessible(aura) then return end
    if aura then
        if not IsReadableTable(aura) then return end
        local instanceID = aura.auraInstanceID
        if IsAccessible(instanceID) and type(instanceID) == "number" then
            stanceInstanceID = instanceID
        end
    end

    stanceAuraKnown = true
    SetDefensiveStanceActive(aura ~= nil)
    return true
end

local function HandleStanceCast(castSpellID)
    -- 光环可读时以查询结果为准，受限制时则以施法为准。
    if SyncDefensiveStanceFromAura() then return end

    -- 防御姿态是进入姿态，不是在“未知/已开启”之间切换。初始 nil 时也必须
    -- 置为 true，否则新用户第一次在战斗中切防御姿态不会收到提醒。
    if castSpellID == SPELL_DEFENSIVE_STANCE then
        SetDefensiveStanceActive(true)
    else
        SetDefensiveStanceActive(false)
    end
end

local function IsDefensiveStanceActive()
    SyncDefensiveStanceFromAura()
    return defensiveStanceActive == true
end

local function RefreshWarriorStatusText()
    if type(PSA.InitDB) == "function" then
        PSA.InitDB()
    end

    if not SupportsWarriorStanceAlert() then
        if type(PSA.HideStatus) == "function" then
            PSA.HideStatus()
        end
        return
    end

    if type(PSA.IsPlayerMountedOrInVehicle) == "function" then
        local okMounted, mounted = pcall(PSA.IsPlayerMountedOrInVehicle)
        if not okMounted or mounted then
            if type(PSA.HideStatus) == "function" then
                PSA.HideStatus()
            end
            return
        end
    end

    if IsDefensiveStanceActive() then
        if type(PSA.ShowStatus) == "function" then
            PSA.ShowStatus(STATUS_KEY)
        end
    elseif type(PSA.HideStatus) == "function" then
        PSA.HideStatus()
    end
end

-------------------------------------------------
-- Integrate with the existing refresh pipeline
-------------------------------------------------

local OriginalRefreshPetStatusText = PSA.RefreshPetStatusText
if type(OriginalRefreshPetStatusText) == "function" then
    PSA.RefreshPetStatusText = function(...)
        if IsWarrior() then
            return RefreshWarriorStatusText()
        end
        return OriginalRefreshPetStatusText(...)
    end
end

-- PetLogic.QueueRefresh closes over its original pet-only refresh function.
-- Replace the public queue for Warriors so Events.lua captures the Warrior-aware path.
local OriginalQueueRefresh = PSA.QueueRefresh
local warriorQueuedRefreshTimers = {}
local warriorQueuedRefreshCallbacks = {}

PSA.QueueRefresh = function(delaySeconds)
    if not IsWarrior() then
        if type(OriginalQueueRefresh) == "function" then
            return OriginalQueueRefresh(delaySeconds)
        end
        return
    end

    delaySeconds = tonumber(delaySeconds) or 0.05
    if delaySeconds < 0 then
        delaySeconds = 0
    end

    local key = math.floor(delaySeconds * 100 + 0.5)
    if warriorQueuedRefreshTimers[key] then
        return
    end
    warriorQueuedRefreshTimers[key] = true

    if C_Timer and type(C_Timer.After) == "function" then
        local callback = warriorQueuedRefreshCallbacks[key]
        if not callback then
            callback = function()
                warriorQueuedRefreshTimers[key] = nil
                RefreshWarriorStatusText()
            end
            warriorQueuedRefreshCallbacks[key] = callback
        end
        C_Timer.After(delaySeconds, callback)
    else
        warriorQueuedRefreshTimers[key] = nil
        RefreshWarriorStatusText()
    end
end

local OriginalClearPetStatusCaches = PSA.ClearPetStatusCaches
PSA.ClearPetStatusCaches = function(...)
    if type(OriginalClearPetStatusCaches) == "function" then
        OriginalClearPetStatusCaches(...)
    end
    RefreshStatusOrderForPlayer()
end

-------------------------------------------------
-- Warrior-only events
-------------------------------------------------

if IsWarrior() then
    local warriorEventFrame = CreateFrame("Frame")

    local function AuraUpdateAffectsStance(update)
        if not stanceAuraKnown or not IsReadableTable(update) then return true end
        local full = update.isFullUpdate
        if not IsAccessible(full) or full then return true end
        local added = update.addedAuras
        if not IsAccessible(added) then return true end
        if added then
            if not IsReadableTable(added) then return true end
            for _, aura in ipairs(added) do
                if not IsReadableTable(aura) then return true end
                local id = aura.spellId
                if not IsAccessible(id) or id == SPELL_DEFENSIVE_STANCE then return true end
            end
        end
        if defensiveStanceActive then
            local removed = update.removedAuraInstanceIDs
            if not IsAccessible(removed) then return true end
            if removed then
                if not IsReadableTable(removed) then return true end
                for _, id in ipairs(removed) do
                    if not stanceInstanceID or not IsAccessible(id) or id == stanceInstanceID then return true end
                end
            end
        end
        return false
    end

    function PSA.WantsWarriorAuraWatch()
        return stanceAuraWanted
    end

    function PSA.HandleWarriorAuraChanged(update)
        -- QueueRefresh keys its timer buckets by delay * 100, so 0.02 is slot 2.
        if not stanceAuraWanted or warriorQueuedRefreshTimers[2]
            or not AuraUpdateAffectsStance(update) then return end
        -- Cast events maintain stance while Blizzard restricts aura reads.
        if CanReadDefensiveStanceAura() then PSA.QueueRefresh(0.02) end
    end

    local ok, registered = pcall(warriorEventFrame.RegisterUnitEvent, warriorEventFrame, "UNIT_SPELLCAST_SUCCEEDED", "player")
    if not ok or registered == false then
        pcall(warriorEventFrame.RegisterEvent, warriorEventFrame, "UNIT_SPELLCAST_SUCCEEDED")
    end
    for _, event in ipairs({"PLAYER_SPECIALIZATION_CHANGED", "PLAYER_ENTERING_WORLD", "ADDON_RESTRICTION_STATE_CHANGED"}) do
        pcall(warriorEventFrame.RegisterEvent, warriorEventFrame, event)
    end

    warriorEventFrame:SetScript("OnEvent", function(_, event, unit, _, spellID)
        if event == "UNIT_SPELLCAST_SUCCEEDED" then
            if not IsAccessible(unit) or unit ~= "player" or not IsAccessible(spellID) then return end
            if spellID == SPELL_DEFENSIVE_STANCE
                or spellID == SPELL_BATTLE_STANCE
                or spellID == SPELL_BERSERKER_STANCE then
                HandleStanceCast(spellID)
                PSA.QueueRefresh(0.02)
            end
            return
        end

        if event == "ADDON_RESTRICTION_STATE_CHANGED" then
            PSA.QueueRefresh(0.05)
            return
        end

        if event == "PLAYER_SPECIALIZATION_CHANGED" and unit and unit ~= "player" then
            return
        end

        RefreshStatusOrderForPlayer()
        PSA.QueueRefresh(0.08)

        if type(PSA.RefreshOptionsFrameLocale) == "function" then
            PSA.RefreshOptionsFrameLocale()
        end
    end)
end
