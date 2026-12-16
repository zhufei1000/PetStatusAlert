-- Run from the addon source directory: lua tests/compatibility.lua
local passed, failed = 0, 0
local function Test(name, callback)
    local ok, err = pcall(callback)
    if ok then passed = passed + 1; print("PASS " .. name)
    else failed = failed + 1; print("FAIL " .. name .. ": " .. tostring(err)) end
end

local function Session(config)
    config = config or {}
    local session, pending, frames = {}, {}, {}
    local env = setmetatable({}, { __index = _G })
    env._G = env
    local counters = {spec = 0, traits = 0, aura = 0, forms = 0}
    local function SpecQuery()
        counters.spec = counters.spec + 1
        assert(not config.forever, "Forever must not query specializations")
        return 1
    end
    env.GetBuildInfo = function()
        if config.forever then return "1.60.1", "71139", "", 16001 end
        return "12.1.7", "71263", "", 120107
    end
    env.GetLocale = function() return config.locale or "enUS" end
    env.C_SpecializationInfo = {
        GetSpecialization = SpecQuery,
        GetSpecializationInfo = function() SpecQuery(); return config.spec or 253 end,
    }
    env.UnitClass = function() return config.class or "HUNTER", config.class or "HUNTER" end
    env.UnitExists = function() return config.pet == true end
    env.UnitCreatureFamily = function() return config.familyName, config.familyID end
    env.UnitIsDeadOrGhost = function() return config.dead == true end
    env.IsMounted = function() return config.mounted == true end
    env.InCombatLockdown = function() return config.combat == true end
    env.GetNumShapeshiftForms = function()
        assert(not config.formsRestricted, "restricted forms must not be queried")
        counters.forms = counters.forms + 1
        return #(config.formSpells or {})
    end
    env.GetShapeshiftFormInfo = function(index)
        local spellID = config.formSpells[index]
        if config.classicFormSignature then
            return nil, "Form " .. index, spellID == config.activeFormSpell, true, spellID
        end
        return nil, spellID == config.activeFormSpell, true, spellID
    end
    env.C_SpellBook = {IsSpellKnown = function(id) return config.known and config.known[id] or false end}
    local tokenFlag = config.rawToken
    if tokenFlag == nil then tokenFlag = config.token ~= false end
    local activeFlag = config.rawActive
    if activeFlag == nil then activeFlag = config.active end
    env.GetPetActionInfo = function(slot)
        if slot ~= 1 then return end
        if config.actionShape == "classic" then
            -- Classic: name, subtext, texture, isToken, isActive
            return config.mode, nil, "Interface\\Icons\\Ability_Seal", tokenFlag, activeFlag
        end
        -- Retail: name, texture, isToken, isActive, autoCastAllowed, autoCastEnabled, spellID
        return config.mode, "Interface\\Icons\\Ability_Seal", tokenFlag, activeFlag, false, false, 0
    end
    env.PET_MODE_PASSIVE = "Localized Passive"
    env.PET_MODE_DEFENSIVE = "Localized Defensive"
    env.PET_MODE_AGGRESSIVE = "Localized Aggressive"
    env.PET_MODE_ASSIST = "Localized Assist"
    env.issecretvalue = function(value) return config.secret ~= nil and value == config.secret end
    env.C_ClassTalents = {
        GetActiveConfigID = function()
            counters.traits = counters.traits + 1
            return config.traitID and 1
        end,
        GetLastSelectedSavedConfigID = function() end,
    }
    env.C_Traits = {
        GetConfigInfo = function() return {treeIDs = {1}} end,
        GetTreeNodes = function() return {100} end,
        GetNodeInfo = function(_, nodeID)
            local rank = config.traitRank or 1
            return {
                ID = nodeID,
                currentRank = rank,
                entryIDs = {200, 201},
                entryIDsWithCommittedRanks = rank > 0 and {200} or {},
                activeEntry = rank > 0 and {entryID = 200, rank = rank} or nil,
            }
        end,
        GetEntryInfo = function(configID, entryID)
            assert(configID == 1 and entryID ~= nil)
            if entryID == 200 then return {definitionID = config.traitID} end
        end,
        GetDefinitionInfo = function(definitionID)
            assert(definitionID == config.traitID)
            return {spellID = config.traitSpell}
        end,
    }
    env.C_Secrets = {ShouldSpellAuraBeSecret = function() return false end}
    env.C_UnitAuras = {GetPlayerAuraBySpellID = function()
        counters.aura = counters.aura + 1
        return config.stance and {auraInstanceID = config.stanceInstanceID} or nil
    end}
    env.C_Timer = {After = function(_, callback) pending[#pending + 1] = callback end}
    env.CreateFrame = function()
        local frame = {events = {}, scripts = {}}
        function frame:RegisterEvent(event) self.events[event] = true end
        function frame:RegisterUnitEvent(event, unit)
            if config.rejectUnitEvent == event then return false end
            self.events[event] = unit
        end
        function frame:UnregisterEvent(event) self.events[event] = nil end
        function frame:SetScript(key, callback) self.scripts[key] = callback end
        frames[#frames + 1] = frame
        return frame
    end
    local function Load(path) assert(loadfile(path, "t", env))("PetStatusAlert", session) end
    for _, path in ipairs({"Core/Database.lua", "Core/Compat.lua", "Core/Localization.lua"}) do Load(path) end
    session.InitDB()
    session.ShowStatus = function(key)
        session.currentStatusKey = session.IsStatusEnabled(key) and key or nil
    end
    session.HideStatus = function() session.currentStatusKey = nil end
    session.PreviewStatus = session.ShowStatus
    session.RegisterStatusIcon = function() end
    session.addonFrame = env.CreateFrame()
    session.RegisterNativeOptionsCategory = function() end
    session.StopCombatTTSReminder = function() end
    session.RefreshCombatTTSReminder = function() end
    for _, path in ipairs({"Core/PetLogic.lua", "Core/WarriorLogic.lua", "Core/ForeverFormAlerts.lua", "Core/Events.lua"}) do Load(path) end
    function session.FlushEvents()
        local callbacks = pending
        pending = {}
        for _, callback in ipairs(callbacks) do callback() end
        return #callbacks
    end
    function session.Dispatch(event, ...)
        local watched = session.addonFrame.events[event]
        if watched == true or (watched and watched == (...)) then
            session.addonFrame.scripts.OnEvent(session.addonFrame, event, ...)
        end
    end
    function session.Event(event, ...)
        session.Dispatch(event, ...)
        return session.FlushEvents()
    end
    function session.Refresh()
        session.RefreshPetStatusText()
        return session.currentStatusKey
    end
    session.env, session.counters, session.frames = env, counters, frames
    return session
end

Test("Forever skips specialization APIs even when shared APIs exist", function()
    local session = Session({forever = true, known = {[883] = true}})
    assert(session.GetPlayerSpecId() == 0 and session.Refresh() == "NO_PET")
    assert(session.counters.spec == 0)
end)
for _, class in ipairs({"HUNTER", "WARLOCK", "MAGE"}) do
    Test("Forever learned summon enables " .. class .. " without a specialization", function()
        local spell = ({HUNTER = 883, WARLOCK = 688, MAGE = 31687})[class]
        local session = Session({forever = true, class = class, known = {[spell] = true}})
        assert(session.Refresh() == "NO_PET")
        assert(session.counters.spec == 0 and session.counters.traits == 0)
    end)
    Test("Forever does not warn before " .. class .. " learns a summon", function()
        assert(Session({forever = true, class = class}).Refresh() == nil)
    end)
end
for _, spell in ipairs({688, 697, 712, 713, 691, 30146}) do
    Test("Forever Warlock summon " .. spell .. " independently enables alerts", function()
        assert(Session({forever = true, class = "WARLOCK", known = {[spell] = true}}).Refresh() == "NO_PET")
    end)
end
Test("Forever summon eligibility does not leak between classes", function()
    assert(Session({forever = true, class = "HUNTER", known = {[688] = true}}).Refresh() == nil)
    assert(Session({forever = true, class = "WARLOCK", known = {[883] = true}}).Refresh() == nil)
    assert(Session({forever = true, class = "MAGE", known = {[688] = true}}).Refresh() == nil)
end)
Test("pet mode detection skips unrelated actions and empty earlier slots", function()
    local session = Session({forever = true, pet = true, known = {[883] = true}})
    session.env.GetPetActionInfo = function(slot)
        if slot == 1 then return "PET_ACTION_ATTACK", 1, true, true end
        if slot == 8 then return "PET_MODE_DEFENSIVE", 1, true, true end
    end
    assert(session.Refresh() == "DEFENSIVE")
end)
Test("old spell-known APIs remain usable when the namespace API is absent", function()
    local session = Session({forever = true})
    session.env.C_SpellBook = false
    session.env.IsPlayerSpell = function(id) return id == 883 end
    assert(session.Refresh() == "NO_PET")
    session.env.IsPlayerSpell = false
    session.env.IsSpellKnown = function(id) return id == 883 end
    session.ClearPetStatusCaches()
    assert(session.Refresh() == "NO_PET")
end)
for _, mode in ipairs({"ASSIST", "DEFENSIVE", "PASSIVE", "AGGRESSIVE"}) do
    Test("Forever identifies " .. mode .. " independently", function()
        local session = Session({forever = true, pet = true, known = {[883] = true}, mode = "PET_MODE_" .. mode})
        if mode == "AGGRESSIVE" then
            assert(session.Refresh() == nil, "Aggressive should be silent by default")
            session.SetStatusEnabled(mode, true)
        end
        local expected = mode ~= "ASSIST" and mode or nil
        assert(session.Refresh() == expected)
    end)
end
Test("localized pet names work without token flags", function()
    local session = Session({forever = true, pet = true, known = {[688] = true}, class = "WARLOCK",
        mode = "Localized Aggressive", token = false})
    session.env.PetStatusAlertDB.statusEnabled.AGGRESSIVE = true
    assert(session.Refresh() == "AGGRESSIVE")
end)
Test("DefensiveAssist token warns on both clients", function()
    for _, forever in ipairs({true, false}) do
        local session = Session({forever = forever, pet = true, known = {[883] = true}, mode = "PET_MODE_DEFENSIVEASSIST"})
        assert(session.Refresh() == "DEFENSIVE")
    end
end)
Test("unrelated active actions and empty bars are never guessed as Defensive", function()
    for _, mode in ipairs({"PET_ACTION_ATTACK", "", "UNRECOGNIZED_MODE"}) do
        local session = Session({forever = true, pet = true, known = {[883] = true}, mode = mode})
        session.env.PetStatusAlertDB.statusEnabled.UNKNOWN = true
        assert(session.Refresh() == "UNKNOWN")
    end
end)
Test("a single stance button keeps its mode even when the client reports it inactive", function()
    -- Modern clients keep one cycling stance button whose name already is the
    -- current mode; its isActive flag is not the stance signal.
    local session = Session({forever = true, pet = true, known = {[883] = true}, mode = "PET_MODE_PASSIVE", active = false})
    assert(session.Refresh() == "PASSIVE")
end)
Test("a split stance bar with no active button is not guessed", function()
    local session = Session({forever = true, pet = true, known = {[883] = true}})
    session.env.GetPetActionInfo = function(slot)
        if slot == 1 then return "PET_MODE_PASSIVE", "Interface\\Icons\\Ability_Seal", true, false end
        if slot == 2 then return "PET_MODE_DEFENSIVE", "Interface\\Icons\\Ability_Defend", true, false end
    end
    session.env.PetStatusAlertDB.statusEnabled.UNKNOWN = true
    assert(session.Refresh() == "UNKNOWN")
end)
Test("unreadable pet mode values use Unknown", function()
    local secret = {}
    local session = Session({forever = true, pet = true, known = {[883] = true}, mode = secret, secret = secret})
    session.env.PetStatusAlertDB.statusEnabled.UNKNOWN = true
    assert(session.Refresh() == "UNKNOWN")
end)
Test("missing pet action API uses Unknown", function()
    local session = Session({forever = true, pet = true, known = {[883] = true}})
    session.env.GetPetActionInfo = false
    session.env.PetStatusAlertDB.statusEnabled.UNKNOWN = true
    assert(session.Refresh() == "UNKNOWN")
end)
Test("Retail pet action order reads the stance flag, not the autocast flag", function()
    -- autoCastAllowed is always false for a stance button; a positional read that
    -- lands on it used to make every stance inactive and silent.
    local passive = Session({pet = true, mode = "PET_MODE_PASSIVE"})
    assert(passive.Refresh() == "PASSIVE")
    local defensive = Session({pet = true, mode = "PET_MODE_DEFENSIVE"})
    assert(defensive.Refresh() == "DEFENSIVE")
end)
Test("Retail numeric token and active flags mark the selected stance", function()
    -- Retail returns isToken/isActive as 1/0 rather than booleans. A type check
    -- for "boolean" left all three stance buttons unreadable and every stance
    -- alert silent.
    local function Stance(activeSlot)
        local session = Session({pet = true})
        session.env.GetPetActionInfo = function(slot)
            if slot == 8 then
                return "PET_MODE_ASSIST", "Interface\\Icons\\Ability_Hunter_Pet_Assist", 1, activeSlot == 8 and 1 or 0
            end
            if slot == 9 then
                return "PET_MODE_DEFENSIVEASSIST", "Interface\\Icons\\Ability_Defend", 1, activeSlot == 9 and 1 or 0
            end
            if slot == 10 then
                return "PET_MODE_PASSIVE", "Interface\\Icons\\Ability_Seal", 1, activeSlot == 10 and 1 or 0
            end
        end
        return session
    end
    assert(Stance(9).Refresh() == "DEFENSIVE")
    assert(Stance(10).Refresh() == "PASSIVE")
end)
Test("classic subtext pet action order still identifies the stance", function()
    local session = Session({forever = true, pet = true, known = {[883] = true},
        mode = "PET_MODE_PASSIVE", actionShape = "classic"})
    assert(session.Refresh() == "PASSIVE")
end)
Test("classic subtext order accepts numeric flags", function()
    local session = Session({forever = true, pet = true, known = {[883] = true},
        mode = "PET_MODE_DEFENSIVEASSIST", actionShape = "classic", rawToken = 1, rawActive = 1})
    assert(session.Refresh() == "DEFENSIVE")
end)
Test("a multi-button stance bar picks the active stance", function()
    local session = Session({forever = true, pet = true, known = {[883] = true}})
    session.env.GetPetActionInfo = function(slot)
        if slot == 1 then return "PET_MODE_PASSIVE", "Interface\\Icons\\Ability_Seal", true, false end
        if slot == 2 then return "PET_MODE_DEFENSIVE", "Interface\\Icons\\Ability_Defend", true, true end
    end
    assert(session.Refresh() == "DEFENSIVE")
end)
Test("a transient unknown stance is retried instead of cached", function()
    local session = Session({forever = true, pet = true, known = {[883] = true}})
    session.env.PetStatusAlertDB.statusEnabled.UNKNOWN = true
    session.env.GetPetActionInfo = function() end
    assert(session.Refresh() == "UNKNOWN")
    session.env.GetPetActionInfo = function(slot)
        if slot == 1 then return "PET_MODE_PASSIVE", "Interface\\Icons\\Ability_Seal", true, true end
    end
    assert(session.Refresh() == "PASSIVE", "an empty action bar read must not stay cached")
end)
Test("dead pets take priority over normal pet mode", function()
    assert(Session({forever = true, pet = true, dead = true, known = {[883] = true},
        mode = "PET_MODE_DEFENSIVE"}).Refresh() == "PET_DEAD")
end)
Test("mounted players suppress pet alerts", function()
    assert(Session({forever = true, mounted = true, known = {[883] = true}}).Refresh() == nil)
end)

for _, forever in ipairs({false, true}) do
    Test((forever and "Forever" or "Retail") .. " dismount grace delays only missing pets and ends on combat or timeout", function()
        local config = {forever = forever, known = {[883] = true}, mode = "PET_MODE_PASSIVE"}
        local session = Session(config)
        local after, grace = session.env.C_Timer.After, {}
        session.env.C_Timer.After = function(delay, callback)
            if delay == 2 then grace[#grace + 1] = callback else after(delay, callback) end
        end
        local function Mount(mounted)
            config.mounted = mounted
            session.Event("PLAYER_MOUNT_DISPLAY_CHANGED")
        end

        session.Event("PLAYER_ENTERING_WORLD")
        assert(session.currentStatusKey == "NO_PET", "world entry while on foot does not start dismount grace")
        Mount(true)
        Mount(false)
        Mount(false)
        assert(#grace == 1 and not session.currentStatusKey, "duplicate mount events must not extend the grace")
        config.pet, config.dead = true, true
        session.Event("UNIT_PET", "player")
        assert(session.currentStatusKey == "PET_DEAD", "a present dead pet must warn during grace")
        config.dead = false
        session.Event("UNIT_FLAGS", "pet")
        assert(session.currentStatusKey == "PASSIVE", "stance warnings must also remain immediate")

        config.pet = false
        Mount(true)
        Mount(false)
        grace[1]()
        assert(not session.currentStatusKey, "an old timer must not end a new dismount grace")
        grace[2]()
        assert(session.currentStatusKey == "NO_PET", "the timer must notify without another game event")

        Mount(true)
        Mount(false)
        config.combat = true
        session.Dispatch("PLAYER_REGEN_DISABLED")
        assert(session.currentStatusKey == "NO_PET", "combat start checks before queued refreshes")
        config.combat = false
        session.Event("PLAYER_REGEN_ENABLED")
        assert(session.currentStatusKey == "NO_PET", "leaving combat must not restore a canceled grace")
    end)
end
for _, event in ipairs({"SPELLS_CHANGED", "LEARNED_SPELL_IN_SKILL_LINE"}) do
    Test(event .. " refreshes learned-summon eligibility", function()
        local config = {forever = true, known = {}}
        local session = Session(config)
        assert(session.Refresh() == nil)
        config.known[883] = true
        assert(session.Refresh() == nil, "eligibility should remain cached until the event")
        session.Event(event)
        assert(session.currentStatusKey == "NO_PET")
    end)
end
Test("pet UI events refresh mode changes", function()
    local config = {forever = true, pet = true, known = {[883] = true}, mode = "PET_MODE_ASSIST"}
    local session = Session(config)
    assert(session.Refresh() == nil)
    config.mode = "PET_MODE_PASSIVE"
    session.Event("PET_UI_UPDATE")
    assert(session.currentStatusKey == "PASSIVE")
end)
Test("Forever Warriors can opt into any combination of active stance alerts", function()
    local config = {forever = true, class = "WARRIOR", formSpells = {2457, 2458}, activeFormSpell = 2457}
    local session = Session(config)
    local battle, defensive, berserker = table.unpack(session.GetClassAlertStatuses("WARRIOR", true))
    local events = session.addonFrame.events
    session.Event("ADDON_LOADED", "PetStatusAlert")
    assert(#session.STATUS_ORDER == 3 and session.Refresh() == nil)
    assert(not events.UPDATE_SHAPESHIFT_FORM and session.counters.forms == 0)
    assert(not session.IsStatusEnabled(battle) and not session.IsStatusEnabled(defensive)
        and not session.IsStatusEnabled(berserker))

    session.SetStatusEnabled(battle, true, "WARRIOR")
    session.SetStatusEnabled(berserker, true, "WARRIOR")
    assert(session.currentStatusKey == battle and events.UPDATE_SHAPESHIFT_FORM and events.UPDATE_SHAPESHIFT_FORMS)
    assert(not events.UNIT_AURA and events.UNIT_SPELLCAST_SUCCEEDED == "player" and not events.PET_BAR_UPDATE)
    config.activeFormSpell = 2458
    session.Event("UPDATE_SHAPESHIFT_FORM")
    assert(session.currentStatusKey == berserker, "the learned form slot is independent of stance identity")

    config.formSpells, config.activeFormSpell = {2457, 71, 2458}, 71
    session.Event("UPDATE_SHAPESHIFT_FORMS")
    assert(session.currentStatusKey == nil)
    session.SetStatusEnabled(defensive, true, "WARRIOR")
    assert(session.currentStatusKey == defensive)
    config.mounted = true
    session.Event("PLAYER_MOUNT_DISPLAY_CHANGED")
    assert(session.currentStatusKey == nil)
    config.mounted = false
    session.Event("PLAYER_MOUNT_DISPLAY_CHANGED")
    assert(session.currentStatusKey == defensive)

    session.SetStatusEnabled(session.WARRIOR_STATUS_KEY, false, "WARRIOR")
    assert(session.ResetClassSettings("WARRIOR"))
    assert(not events.UPDATE_SHAPESHIFT_FORM and session.currentStatusKey == nil)
    assert(not session.IsStatusEnabled(session.WARRIOR_STATUS_KEY, "WARRIOR"))
    assert(#session.frames == 1 and session.counters.aura == 0 and session.counters.spec == 0)
end)
Test("Forever stance alerts accept the legacy five-value form API", function()
    local config = {forever = true, class = "WARRIOR", formSpells = {2457, 71, 2458},
        activeFormSpell = 2457, classicFormSignature = true}
    local session = Session(config)
    session.Event("ADDON_LOADED", "PetStatusAlert")
    local battle = session.STATUS_ORDER[1]
    session.SetStatusEnabled(battle, true, "WARRIOR")
    assert(session.currentStatusKey == battle)
    config.activeFormSpell = 2458
    session.Event("UPDATE_SHAPESHIFT_FORM")
    assert(not session.currentStatusKey, "an unselected active stance must stay quiet")
end)
Test("Forever does not enable absent pet classes", function()
    assert(Session({forever = true, class = "DEATHKNIGHT", known = {[46584] = true}}).Refresh() == nil)
end)
Test("Forever Paladin has no wrong-aura class alerts", function()
    local session = Session({forever = true, class = "PALADIN"})
    session.Event("ADDON_LOADED", "PetStatusAlert")
    assert(not session.GetClassAlertStatuses("PALADIN", true))
    assert(not session.GetForeverFormAlertStatuses("PALADIN"))
    assert(session.HasEnabledForeverFormAlerts == nil)
    assert(not session.addonFrame.events.UPDATE_SHAPESHIFT_FORM)
end)
Test("Forever Warrior combat alerts remember a stance and update on readable successful casts", function()
    local config = {forever = true, class = "WARRIOR", formSpells = {2457, 71, 2458}, activeFormSpell = 2457}
    local session = Session(config)
    session.Event("ADDON_LOADED", "PetStatusAlert")
    local battle, _, berserker = table.unpack(session.STATUS_ORDER)
    session.SetStatusEnabled(battle, true, "WARRIOR")
    session.SetStatusEnabled(berserker, true, "WARRIOR")
    assert(session.currentStatusKey == battle)
    local reads = session.counters.forms
    config.combat, config.formsRestricted = true, true
    session.Event("PLAYER_REGEN_DISABLED")
    session.Event("UPDATE_SHAPESHIFT_FORM")
    assert(session.currentStatusKey == battle)

    config.secret = 71
    session.Event("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-Secret", 71)
    session.Event("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-Unrelated", 100)
    assert(session.currentStatusKey == battle)
    config.secret = nil
    session.Event("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-Berserker", 2458)
    assert(session.currentStatusKey == berserker)
    session.Event("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-Defensive", 71)
    assert(not session.currentStatusKey and session.counters.forms == reads)

    session.Event("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-Battle", 2457)
    assert(session.currentStatusKey == battle)
    session.SetStatusEnabled(battle, false, "WARRIOR")
    session.SetStatusEnabled(berserker, false, "WARRIOR")
    session.SetStatusEnabled(berserker, true, "WARRIOR")
    assert(not session.currentStatusKey, "a disabled watcher must discard state before reusing it")
    config.combat, config.formsRestricted, config.activeFormSpell = false, false, 2458
    session.Event("PLAYER_REGEN_ENABLED")
    assert(session.currentStatusKey == berserker and session.counters.forms > reads)
end)

Test("Forever exposes both Defensive and Aggressive settings", function()
    local session = Session({forever = true})
    assert(table.concat(session.STATUS_ORDER, ",") == "NO_PET,PET_DEAD,PASSIVE,DEFENSIVE,AGGRESSIVE,UNKNOWN")
    for _, locale in ipairs({"enUS", "zhCN", "zhTW", "ruRU"}) do
        local localized = Session({forever = true, locale = locale})
        assert(localized.STATUS_LABEL.AGGRESSIVE and localized.GetDefaultMessage("AGGRESSIVE") ~= "")
    end
end)
Test("Forever Defensive alert respects its saved switch", function()
    local session = Session({forever = true, pet = true, known = {[883] = true}, mode = "PET_MODE_DEFENSIVE"})
    assert(session.Refresh() == "DEFENSIVE")
    session.SetStatusEnabled("DEFENSIVE", false)
    assert(session.Refresh() == nil)
    session.SetStatusEnabled("DEFENSIVE", true)
    assert(session.Refresh() == "DEFENSIVE")
end)
Test("Retail still excludes Marksmanship and requires Frost for Mage", function()
    assert(Session({spec = 254}).Refresh() == nil)
    assert(Session({spec = 253}).Refresh() == "NO_PET")
    assert(Session({class = "MAGE", spec = 63, known = {[31687] = true}}).Refresh() == nil)
    assert(Session({class = "MAGE", spec = 64, known = {[31687] = true}}).Refresh() == "NO_PET")
end)

Test("Retail wrong summon is opt-in and uses the current spec's multi-selection", function()
    local config = {class = "WARLOCK", spec = 265, pet = true, familyID = 23, mode = "PET_MODE_ASSIST"}
    local session = Session(config)
    local key = session.WRONG_PET_STATUS_KEY
    session.SetWarlockBlockedPet(265, 23, true)
    session.SetWarlockBlockedPet(265, 16, true)
    assert(not session.IsStatusEnabled(key) and not session.Refresh())
    session.SetStatusEnabled(key, true)
    session.Event("UNIT_PET", "player")
    assert(session.currentStatusKey == key)
    config.familyID = 101 -- Voidlord is treated as its base Voidwalker family.
    assert(session.Refresh() == key)
    config.spec = 267
    session.Event("PLAYER_SPECIALIZATION_CHANGED", "player")
    assert(not session.currentStatusKey)
    session.SetWarlockBlockedPet(267, 16, true)
    assert(session.Refresh() == key)
    config.dead = true
    assert(session.Refresh() == "PET_DEAD")
    config.dead = false
    session.SetWarlockBlockedPet(267, 16, false)
    assert(not session.Refresh() and session.GetWarlockBlockedPets(265)[16])
end)

Test("wrong summon ignores restricted family data and leaves normal alerts available", function()
    local config = {class = "WARLOCK", spec = 266, pet = true, familyName = "Imp",
        familyID = 23, secret = 23, mode = "PET_MODE_PASSIVE"}
    local session = Session(config)
    session.SetStatusEnabled(session.WRONG_PET_STATUS_KEY, true)
    session.SetWarlockBlockedPet(266, 23, true)
    assert(session.Refresh() == "PASSIVE")
    config.secret = nil
    assert(session.Refresh() == session.WRONG_PET_STATUS_KEY)
end)

Test("Retail Grimoire defaults and custom talent IDs control suppression", function()
    local config = {class = "WARLOCK", spec = 265, pet = true, familyID = 23, traitID = 124691, mode = "PET_MODE_ASSIST"}
    local session = Session(config)
    local key = session.WRONG_PET_STATUS_KEY
    session.SetStatusEnabled(key, true)
    session.SetWarlockBlockedPet(265, 23, true)
    assert(session.GetClassOption("warlockIgnoreSacrifice") and session.GetWarlockSacrificeID(267) == 125618)
    assert(not session.Refresh())
    session.SetClassOption("warlockIgnoreSacrifice", false)
    session.RefreshClassPetSettings("WARLOCK")
    assert(session.currentStatusKey == key)
    session.SetClassOption("warlockIgnoreSacrifice", true)
    config.traitID = 131313
    session.SetWarlockSacrificeID(265, "131313")
    session.RefreshClassPetSettings("WARLOCK")
    assert(not session.currentStatusKey and session.GetWarlockSacrificeID(265, true) == 124691)
    config.pet = false
    assert(not session.Refresh())
    session.SetWarlockSacrificeID(265, "")
    session.RefreshClassPetSettings("WARLOCK")
    assert(session.currentStatusKey == "NO_PET" and session.GetWarlockSacrificeID(265) == 124691)
end)

Test("saved Succubus and Incubus choices merge into one Sayaad rule", function()
    local config = {class = "WARLOCK", spec = 265, pet = true, familyID = 17, mode = "PET_MODE_ASSIST"}
    local session = Session(config)
    session.env.PetStatusAlertDB.warlockBlockedPets = {
        [265] = {[302] = true, [23] = true},
        [266] = {[17] = true, [302] = false},
        [267] = {[302] = false},
        [0] = {[302] = true},
    }
    session.Event("ADDON_LOADED", "PetStatusAlert")
    local blocked = session.GetWarlockBlockedPets(265)
    assert(blocked[17] and blocked[23] and blocked[302] == nil)
    assert(session.GetWarlockBlockedPets(266)[17])
    assert(not session.GetWarlockBlockedPets(267)[17])
    assert(session.GetWarlockBlockedPets(0)[17])
    session.SetStatusEnabled(session.WRONG_PET_STATUS_KEY, true)
    for _, familyID in ipairs({17, 302, 102}) do
        config.familyID = familyID
        assert(session.Refresh() == session.WRONG_PET_STATUS_KEY)
    end
    session.SetWarlockBlockedPet(265, 17, false)
    assert(not session.Refresh() and session.GetWarlockBlockedPets(265)[23])
    assert(not session.GetWarlockBlockedPets(265)[302])
end)

Test("Forever Warlocks expose one Sayaad option and recognize both localized names", function()
    local config = {forever = true, locale = "zhCN", class = "WARLOCK", pet = true,
        familyName = "夜魔", known = {[713] = true}, mode = "PET_MODE_ASSIST"}
    local session = Session(config)
    session.env.PetStatusAlertDB.language = "enUS"
    session.RefreshLocaleTables()
    local key = session.WRONG_PET_STATUS_KEY
    session.SetStatusEnabled(key, true)
    session.SetWarlockBlockedPet(0, 17, true)
    assert(session.GetWarlockPetLabel(17) == "Sayaad (Succubus or Incubus)")
    assert(table.concat(session.GetWarlockPetFamilies(true), ",") == "23,16,15,17")
    assert(table.concat(session.GetWarlockPetFamilies(false), ",") == "23,16,15,17,29")
    assert(session.Refresh() == key)
    config.familyName = "魅魔"
    assert(session.Refresh() == key)
    assert(session.counters.spec == 0 and session.counters.traits == 0)
end)

Test("Mage summon requirement uses default, custom talent, and opt-out", function()
    local config = {class = "MAGE", spec = 64, traitID = 98765, traitSpell = 131313}
    local session = Session(config)
    assert(session.GetClassOption("mageRequireSummon") and session.GetClassOption("mageSummonID") == 31687)
    assert(not session.Refresh())
    session.SetClassOption("mageSummonID", "131313")
    session.RefreshClassPetSettings("MAGE")
    assert(session.currentStatusKey == "NO_PET")
    session.SetClassOption("mageSummonID", "-5")
    assert(session.GetClassOption("mageSummonID") == 131313)
    session.SetClassOption("mageSummonID", "")
    session.SetClassOption("mageRequireSummon", false)
    session.RefreshClassPetSettings("MAGE")
    assert(session.currentStatusKey == "NO_PET" and session.GetClassOption("mageSummonID") == 31687)
    config.spec = 63
    assert(not session.Refresh())

    local forever = Session({forever = true, class = "MAGE", known = {[131313] = true}})
    assert(not forever.Refresh())
    forever.SetClassOption("mageSummonID", "131313")
    forever.RefreshClassPetSettings("MAGE")
    assert(forever.currentStatusKey == "NO_PET" and forever.counters.traits == 0)
end)
Test("Retail Defensive still warns and Assist stays normal", function()
    assert(Session({pet = true, mode = "PET_MODE_DEFENSIVE"}).Refresh() == "DEFENSIVE")
    assert(Session({pet = true, mode = "PET_MODE_ASSIST"}).Refresh() == nil)
end)
Test("Retail Arms and Fury stance alerts remain enabled, Protection remains excluded", function()
    for _, spec in ipairs({71, 72, 73}) do
        local session = Session({class = "WARRIOR", spec = spec, stance = true})
        if spec == 73 then assert(session.Refresh() == nil)
        else assert(session.Refresh() == "WARRIOR_DEFENSIVE_STANCE") end
    end
end)
Test("Retail supports namespaced specialization APIs when globals are absent", function()
    local session = Session({spec = 252, class = "DEATHKNIGHT"})
    assert(session.Refresh() == "NO_PET")
end)

Test("routine pet events coalesce but a newly summoned pet can settle after the first check", function()
    for _, forever in ipairs({false, true}) do
        local config = {forever = forever, pet = true, known = {[883] = true}, mode = "PET_MODE_PASSIVE"}
        local session = Session(config)
        assert(session.Refresh() == "PASSIVE")
        config.mode = "PET_MODE_ASSIST"
        session.Dispatch("PET_BAR_UPDATE")
        session.Dispatch("PET_UI_UPDATE")
        session.Dispatch("SPELLS_CHANGED")
        session.Dispatch("UNIT_PET", "party1")
        assert(session.FlushEvents() == 1 and not session.currentStatusKey)
        assert(session.FlushEvents() == 0, "routine changes must not schedule a second pass")

        config.pet = false
        local after = session.env.C_Timer.After
        local stages = {}
        session.env.C_Timer.After = function(delay, callback) stages[delay] = callback end
        session.Dispatch("UNIT_PET", "player")
        assert(stages[0.08] and stages[0.35])
        stages[0.08]()
        assert(session.currentStatusKey == "NO_PET")
        config.pet, config.mode = true, "PET_MODE_DEFENSIVE"
        stages[0.35]()
        assert(session.currentStatusKey == "DEFENSIVE")
        session.env.C_Timer.After = after
    end
end)

Test("idle pet batches verify one active Assist slot and wake on stance, death or loss", function()
    for _, forever in ipairs({false, true}) do
        local config = {forever = forever, pet = true, known = {[883] = true}}
        local session = Session(config)
        local reads, passive = 0, false
        session.env.GetPetActionInfo = function(slot)
            reads = reads + 1
            if slot == 8 then return "PET_MODE_PASSIVE", 1, true, passive end
            if slot == 10 then return "PET_MODE_ASSIST", 1, true, not passive end
        end
        assert(session.Refresh() == nil and reads == 10)
        local spec = session.counters.spec
        reads = 0
        for batch = 1, 100 do
            session.Dispatch("PET_UI_UPDATE")
            session.Dispatch("PET_BAR_UPDATE")
            session.Dispatch("UNIT_FLAGS", "pet")
            assert(session.FlushEvents() == 1)
        end
        assert(reads == 100 and session.counters.spec == spec and not session.currentStatusKey)
        assert(session.FlushEvents() == 0, "no polling after the last event")
        passive = true
        session.Event("PET_UI_UPDATE")
        assert(session.currentStatusKey == "PASSIVE")
        passive = false
        session.Event("PET_BAR_UPDATE")
        assert(not session.currentStatusKey)
        config.dead = true
        session.Event("UNIT_FLAGS", "pet")
        assert(session.currentStatusKey == "PET_DEAD")
        config.dead = false
        session.Event("UNIT_FLAGS", "pet")
        assert(not session.currentStatusKey)
        config.pet = false
        session.Event("PET_UI_UPDATE")
        assert(session.currentStatusKey == "NO_PET")
    end
end)

Test("mounted and ineligible pet events stay quiet until a real transition", function()
    local config = {pet = true, active = true, mode = "PET_MODE_ASSIST", mounted = true}
    local session = Session(config)
    session.Event("PLAYER_ENTERING_WORLD")
    assert(session.Event("PET_UI_UPDATE") == 0 and session.Event("UNIT_FLAGS", "pet") == 0)
    config.mounted, config.mode = false, "PET_MODE_PASSIVE"
    session.Event("PLAYER_MOUNT_DISPLAY_CHANGED")
    assert(session.currentStatusKey == "PASSIVE")
    config.spec = 254
    session.Event("PLAYER_SPECIALIZATION_CHANGED", "player")
    assert(not session.currentStatusKey and session.Event("PET_BAR_UPDATE") == 0)
    config.spec = 253
    session.Event("PLAYER_SPECIALIZATION_CHANGED", "player")
    assert(session.currentStatusKey == "PASSIVE")
    config.mode = "PET_MODE_ASSIST"
    session.Event("PET_BAR_UPDATE")
    local before = session.counters.spec
    session.Dispatch("PET_BAR_UPDATE")
    session.Dispatch("SPELLS_CHANGED")
    session.Dispatch("PET_UI_UPDATE")
    assert(session.FlushEvents() == 1 and session.counters.spec > before, "full refresh must win")
end)

Test("pet events use player filtering and retain compatibility when the client rejects unit registration", function()
    local fallback = Session({forever = true, rejectUnitEvent = "UNIT_PET", known = {[883] = true}})
    assert(fallback.addonFrame.events.UNIT_PET == true)
    assert(fallback.Event("UNIT_PET", "party1") == 0)
    assert(fallback.Event("UNIT_PET", "player") == 2 and fallback.currentStatusKey == "NO_PET")

    local unsupported = Session({forever = true, class = "PRIEST"})
    assert(unsupported.Event("ADDON_LOADED", "PetStatusAlert") == 0 and not next(unsupported.addonFrame.events))
    local warrior = Session({class = "WARRIOR", spec = 71, stance = true})
    assert(warrior.addonFrame.events.PLAYER_REGEN_DISABLED and not warrior.addonFrame.events.PET_BAR_UPDATE)
    assert(warrior.Event("UNIT_AURA", "player") == 1 and warrior.currentStatusKey == "WARRIOR_DEFENSIVE_STANCE")
end)

Test("Retail Warrior reads stance only for relevant aura changes and can still track restricted casts", function()
    local config = {class = "WARRIOR", spec = 71, stanceInstanceID = 18}
    local session = Session(config)
    local restricted = false
    session.env.C_Secrets = {ShouldSpellAuraBeSecret = function() return restricted end}
    assert(session.Refresh() == nil)
    local reads = session.counters.aura
    local unrelated = {addedAuras = {{spellId = 123}}, removedAuraInstanceIDs = {99}, updatedAuraInstanceIDs = {18}}
    assert(session.Event("UNIT_AURA", "player", unrelated) == 0 and session.counters.aura == reads)
    config.stance = true
    session.Dispatch("UNIT_AURA", "player", {addedAuras = {{spellId = 386208}}})
    session.Dispatch("UNIT_AURA", "player", {isFullUpdate = true})
    assert(session.FlushEvents() == 1 and session.counters.aura == reads + 1)
    assert(session.currentStatusKey == "WARRIOR_DEFENSIVE_STANCE")
    assert(session.Event("UNIT_AURA", "player", unrelated) == 0 and session.counters.aura == reads + 1)
    config.stance = false
    assert(session.Event("UNIT_AURA", "player", {removedAuraInstanceIDs = {18}}) == 1)
    assert(not session.currentStatusKey and session.counters.aura == reads + 2)

    restricted = true
    assert(session.Event("UNIT_AURA", "player", {isFullUpdate = true}) == 0)
    local castFrame = assert(session.frames[2])
    config.secret = {}
    castFrame.scripts.OnEvent(castFrame, "UNIT_SPELLCAST_SUCCEEDED", "player", "cast", config.secret)
    castFrame.scripts.OnEvent(castFrame, "UNIT_SPELLCAST_SUCCEEDED", config.secret, "cast", 386208)
    assert(session.FlushEvents() == 0 and not session.currentStatusKey)
    castFrame.scripts.OnEvent(castFrame, "UNIT_SPELLCAST_SUCCEEDED", "player", config.secret, 386208)
    assert(session.FlushEvents() == 1 and session.currentStatusKey == "WARRIOR_DEFENSIVE_STANCE")
    assert(session.counters.aura == reads + 2)
    restricted = false
    assert(session.Event("UNIT_AURA", "player", {isFullUpdate = true}) == 1 and not session.currentStatusKey)

    config.spec = 73
    session.Event("PLAYER_SPECIALIZATION_CHANGED", "player")
    assert(not session.addonFrame.events.UNIT_AURA)
    config.spec = 72
    session.Event("PLAYER_SPECIALIZATION_CHANGED", "player")
    assert(session.addonFrame.events.UNIT_AURA == "player")
end)

print(string.format("RESULT: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
