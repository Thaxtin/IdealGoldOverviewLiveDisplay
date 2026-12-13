-- Ideal Gold Overview, Live Display — IdealGoldOverviewLiveDisplay.lua
-- A featherweight LibDataBroker data source whose only job is showing
-- DAILY gold — today's net — on Titan Panel (or any LDB display).
-- No window, no minimap button, no settings.
--
-- SOURCE OF TRUTH (spec, HQ fix 2): the date-keyed daily bucket is the
-- ONLY number ever displayed. On PLAYER_MONEY the delta goes into
-- daily[date("%Y-%m-%d")]; today / yesterday / week / month all read
-- back out of those buckets. The day-start snapshot (dayStart) only
-- seeds the day — it is a baseline, never a second display number, and
-- when the two could disagree the BUCKET wins, everywhere.
--
-- Characters are keyed by UnitGUID("player") — never by realm string
-- (the Nov 20 Forever hotfix split realm-keyed histories in the field).
-- Day one counts from first sight: a mid-day install cannot know that
-- morning, and that day's net honestly starts at first sight.

local ADDON_NAME, IGOLD = ...

IGOLD.NAME = "Ideal Gold Overview, Live Display"
IGOLD.VERSION = "0.1.0" -- must match the .toc Version; display reads the .toc

local DB_NAME = "IdealGoldOverviewLiveDisplayDB"

-- The version shown anywhere comes from the .toc (single source of
-- truth) via GetAddOnMetadata; the in-code constant is only a fallback.
local function DisplayVersion()
    if type(GetAddOnMetadata) == "function" then
        local v = GetAddOnMetadata(ADDON_NAME, "Version")
        if v and v ~= "" then return v end
    end
    return IGOLD.VERSION
end
IGOLD.DisplayVersion = DisplayVersion

function IGOLD.Print(msg)
    local frame = DEFAULT_CHAT_FRAME
    if frame and frame.AddMessage then
        frame:AddMessage("|cffffd100" .. IGOLD.NAME .. ":|r " .. tostring(msg))
    end
end

-- ---------------------------------------------------------------------------
-- Money formatting: the game's coin conventions — a copper amount broken
-- into gold / silver / copper, zero denominations omitted (except that
-- zero itself reads "0c"). Negatives carry the sign on the front.
-- ---------------------------------------------------------------------------
function IGOLD.FormatMoney(copper)
    copper = tonumber(copper) or 0
    local sign = ""
    if copper < 0 then
        sign = "-"
        copper = -copper
    end
    copper = math.floor(copper)
    local gold = math.floor(copper / 10000)
    local silver = math.floor((copper % 10000) / 100)
    local cop = copper % 100
    local parts = {}
    if gold > 0 then parts[#parts + 1] = gold .. "g" end
    if silver > 0 then parts[#parts + 1] = silver .. "s" end
    if cop > 0 or #parts == 0 then parts[#parts + 1] = cop .. "c" end
    return sign .. table.concat(parts, " ")
end

-- A net value coloured for the bar and the tooltip: green and signed
-- when positive, red when negative (FormatMoney already carries "-"),
-- plain when zero.
function IGOLD.ColourNet(copper)
    copper = tonumber(copper) or 0
    if copper > 0 then
        return "|cff33ff33+" .. IGOLD.FormatMoney(copper) .. "|r"
    elseif copper < 0 then
        return "|cffff3333" .. IGOLD.FormatMoney(copper) .. "|r"
    end
    return IGOLD.FormatMoney(0)
end

-- ---------------------------------------------------------------------------
-- Date keys. ISO strings, local time; they compare chronologically, so
-- yesterday / week / month are plain lookups and sums — midnight needs
-- no timer and no rollover code.
-- ---------------------------------------------------------------------------
function IGOLD.DateKey(when)
    return date("%Y-%m-%d", when or time())
end

function IGOLD.TodayKey()
    return IGOLD.DateKey()
end

function IGOLD.YesterdayKey()
    return IGOLD.DateKey(time() - 86400)
end

-- ---------------------------------------------------------------------------
-- SavedVariables. Defaults are deep-merged, never overwritten: an
-- existing DB keeps every character record it already holds.
-- ---------------------------------------------------------------------------
local DEFAULTS = { characters = {} }

local function DeepMerge(dst, src)
    for k, v in pairs(src) do
        if type(v) == "table" then
            if type(dst[k]) ~= "table" then dst[k] = {} end
            DeepMerge(dst[k], v)
        elseif dst[k] == nil then
            dst[k] = v
        end
    end
end

function IGOLD.InitDB()
    if type(_G[DB_NAME]) ~= "table" then _G[DB_NAME] = {} end
    DeepMerge(_G[DB_NAME], DEFAULTS)
    IGOLD.db = _G[DB_NAME]
    return IGOLD.db
end

-- Character key: the GUID the game can't rename. UnitName is the
-- fallback if a GUID is ever nil. NEVER the realm string.
function IGOLD.GetCharKey()
    if type(UnitGUID) == "function" then
        local guid = UnitGUID("player")
        if guid and guid ~= "" then return guid end
    end
    if type(UnitName) == "function" then
        local name = UnitName("player")
        if name and name ~= "" then return name end
    end
    return "unknown"
end

function IGOLD.GetRecord(create)
    if not IGOLD.db then IGOLD.InitDB() end
    local key = IGOLD.GetCharKey()
    local record = IGOLD.db.characters[key]
    if not record then
        if not create then return nil, key end
        record = {
            name = (type(UnitName) == "function" and UnitName("player")) or key,
            lastBalance = (type(GetMoney) == "function" and GetMoney()) or 0,
            dayStart = {},
            daily = {},
        }
        IGOLD.db.characters[key] = record
    end
    -- Fill any missing fields on records written by an older build.
    if type(record.dayStart) ~= "table" then record.dayStart = {} end
    if type(record.daily) ~= "table" then record.daily = {} end
    if record.name == nil and type(UnitName) == "function" then
        record.name = UnitName("player")
    end
    return record, key
end

-- The day-start snapshot: first sight of a date records the balance as
-- that date's baseline. It seeds the day only — see the header note.
function IGOLD.EnsureDayStart(record, balance)
    local key = IGOLD.TodayKey()
    if record.dayStart[key] == nil then
        record.dayStart[key] = balance
    end
    return record.dayStart[key]
end

-- ---------------------------------------------------------------------------
-- Bucket reads — the one source of truth for every displayed number.
-- ---------------------------------------------------------------------------
function IGOLD.TodayNet(record)
    if not record then return 0 end
    return record.daily[IGOLD.TodayKey()] or 0
end

function IGOLD.YesterdayNet(record)
    if not record then return 0 end
    return record.daily[IGOLD.YesterdayKey()] or 0
end

-- Rolling last 7 day-keys, today included.
function IGOLD.WeekNet(record)
    if not record then return 0 end
    local now = time()
    local total = 0
    for i = 0, 6 do
        total = total + (record.daily[IGOLD.DateKey(now - i * 86400)] or 0)
    end
    return total
end

-- Calendar month: every bucket whose key carries this month's prefix.
function IGOLD.MonthNet(record)
    if not record then return 0 end
    local prefix = date("%Y-%m", time())
    local total = 0
    for key, net in pairs(record.daily) do
        if type(key) == "string" and key:sub(1, 7) == prefix then
            total = total + (tonumber(net) or 0)
        end
    end
    return total
end

-- ---------------------------------------------------------------------------
-- The money funnel. lastGold is re-seeded at login, so a /reload or a
-- relog can never fabricate a delta; a zero delta writes nothing.
-- ---------------------------------------------------------------------------
IGOLD.lastGold = nil

function IGOLD.OnMoneyChanged()
    local record = IGOLD.GetRecord(true)
    if not record then return end
    local balance = GetMoney()
    if IGOLD.lastGold == nil then
        -- Never seeded (should not happen after login): seed, don't count.
        IGOLD.lastGold = balance
        record.lastBalance = balance
        return
    end
    local delta = balance - IGOLD.lastGold
    IGOLD.lastGold = balance
    record.lastBalance = balance
    if delta ~= 0 then
        IGOLD.EnsureDayStart(record, balance - delta)
        local key = IGOLD.TodayKey()
        record.daily[key] = (record.daily[key] or 0) + delta
    end
    IGOLD.UpdateText()
end

-- ---------------------------------------------------------------------------
-- The LDB feed: a data source (not a launcher). Its text IS the product.
-- ---------------------------------------------------------------------------
function IGOLD.UpdateText()
    if IGOLD.dataObject then
        local record = IGOLD.GetRecord(false)
        IGOLD.dataObject.text = IGOLD.ColourNet(IGOLD.TodayNet(record))
    end
end

function IGOLD.BuildTooltip(tooltip)
    if not tooltip or not tooltip.AddLine then return end
    local record = IGOLD.GetRecord(false)
    tooltip:AddLine(IGOLD.NAME .. " " .. DisplayVersion())
    tooltip:AddDoubleLine("Today", IGOLD.ColourNet(IGOLD.TodayNet(record)), 1, 1, 1, 1, 1, 1)
    tooltip:AddDoubleLine("Yesterday", IGOLD.ColourNet(IGOLD.YesterdayNet(record)), 1, 1, 1, 1, 1, 1)
    tooltip:AddDoubleLine("This week", IGOLD.ColourNet(IGOLD.WeekNet(record)), 1, 1, 1, 1, 1, 1)
    tooltip:AddDoubleLine("This month", IGOLD.ColourNet(IGOLD.MonthNet(record)), 1, 1, 1, 1, 1, 1)
    tooltip:AddLine(" ")
    tooltip:AddLine("Characters (balances are last known):")
    -- Every character the addon has seen, in name order. Other
    -- characters' figures are last-known from their last login — only
    -- the current character's numbers are live.
    local rows = {}
    if IGOLD.db then
        for _, rec in pairs(IGOLD.db.characters) do rows[#rows + 1] = rec end
    end
    table.sort(rows, function(a, b) return tostring(a.name) < tostring(b.name) end)
    local todayKey = IGOLD.TodayKey()
    for _, rec in ipairs(rows) do
        local right = IGOLD.FormatMoney(rec.lastBalance or 0)
        local net = rec.daily and rec.daily[todayKey]
        if net ~= nil then
            right = right .. "  (today: " .. IGOLD.ColourNet(net) .. ")"
        end
        tooltip:AddDoubleLine(tostring(rec.name or "Unknown"), right, 1, 1, 1, 1, 1, 1)
    end
    tooltip:AddLine("Today counts from first sight each day.", 0.7, 0.7, 0.7)
end

local function RegisterFeed()
    if not LibStub then return end -- LibStub is a callable table, not a function
    local ok, LDB = pcall(LibStub, "LibDataBroker-1.1", true)
    if not ok or not LDB or not LDB.NewDataObject then return end
    local existing = LDB:GetDataObjectByName(IGOLD.NAME)
    if existing then
        IGOLD.dataObject = existing
        return
    end
    IGOLD.dataObject = LDB:NewDataObject(IGOLD.NAME, {
        type = "data source",
        text = IGOLD.ColourNet(0),
        label = IGOLD.NAME,
        icon = "Interface\\Icons\\INV_Misc_Coin_02",
        OnTooltipShow = function(tooltip) IGOLD.BuildTooltip(tooltip) end,
    })
end

function IGOLD.OnLogin()
    local record = IGOLD.GetRecord(true)
    local balance = GetMoney()
    -- Re-seed: whatever the balance is now is the baseline, never a delta.
    IGOLD.lastGold = balance
    if record then
        record.lastBalance = balance
        IGOLD.EnsureDayStart(record, balance)
    end
    RegisterFeed()
    IGOLD.UpdateText()
end

-- ---------------------------------------------------------------------------
-- Slash command: help/about only. There is nothing to configure.
-- ---------------------------------------------------------------------------
SLASH_IGOLD1 = "/igold"
if type(SlashCmdList) == "table" then
    SlashCmdList["IGOLD"] = function()
        local record = IGOLD.GetRecord(false)
        IGOLD.Print(IGOLD.NAME .. " " .. DisplayVersion() ..
            " — today's net: " .. IGOLD.FormatMoney(IGOLD.TodayNet(record)) ..
            ". Enable it on Titan Panel; there is nothing to set up.")
    end
end

-- ---------------------------------------------------------------------------
-- Events: one frame, three events, nothing else.
-- ---------------------------------------------------------------------------
local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_MONEY")
frame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and arg1 == ADDON_NAME then
        IGOLD.InitDB()
    elseif event == "PLAYER_LOGIN" then
        IGOLD.OnLogin()
    elseif event == "PLAYER_MONEY" then
        IGOLD.OnMoneyChanged()
    end
end)
IGOLD.frame = frame
