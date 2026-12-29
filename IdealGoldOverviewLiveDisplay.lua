-- Ideal Gold Overview, Live Display — IdealGoldOverviewLiveDisplay.lua
-- A featherweight addon whose only job is showing DAILY gold — today's
-- net — in WoW Forever. The CORE is the addon: it owns all the money
-- tracking and a small standalone bar that shows the current
-- character's gold anywhere on screen. The Titan Panel piece lives in
-- IdealGoldOverviewLiveDisplay_Titan.lua and only ever reads what the
-- core already knows — one source of truth, no second set of stats.
--
-- SOURCE OF TRUTH (spec, HQ fix 2): the date-keyed daily bucket is the
-- ONLY source for every NET ever displayed. On PLAYER_MONEY the delta
-- goes into daily[date("%Y-%m-%d")]; today / yesterday / week / month
-- (and the session locals) all read back out of that funnel. The bar
-- itself shows the character's total balance — a reading, not a net —
-- coloured by today's bucket: green up, red down, plain at zero. The
-- day-start snapshot (dayStart) only seeds the day — it is a baseline,
-- never a second competing net, and when the two could disagree the
-- BUCKET wins, everywhere.
--
-- Characters are keyed by UnitGUID("player") — never by realm string
-- (the Nov 20 Forever hotfix split realm-keyed histories in the field).
-- Day one counts from first sight: a mid-day install cannot know that
-- morning, and that day's net honestly starts at first sight.

local ADDON_NAME, IGOLD = ...

IGOLD.NAME = "Ideal Gold Overview, Live Display"
IGOLD.VERSION = "1.1.4" -- must match the .toc Version; display reads the .toc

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

local function ShiftDown()
    return type(IsShiftKeyDown) == "function" and IsShiftKeyDown()
end
IGOLD.ShiftDown = ShiftDown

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

-- Denomination colours (S71, Thaxtin 2026-12-24): wherever money
-- shows — bar, Titan feed, tooltip — the numbers start white (or
-- the net's green/red) and the letters carry their metal: g gold,
-- s silver, c copper. FormatMoney stays plain for chat and checks.
local DENOM_COLOUR = { g = "ffffd200", s = "ffc7c7cf", c = "ffe0a060" }
local function ColouredMoney(copper, base, full)
    copper = tonumber(copper) or 0
    local sign = ""
    if copper < 0 then sign = "-"; copper = -copper end
    copper = math.floor(copper)
    local gold = math.floor(copper / 10000)
    local silver = math.floor((copper % 10000) / 100)
    local cop = copper % 100
    local parts = {}
    local function part(n, letter)
        parts[#parts + 1] = "|c" .. base .. n .. "|r|c" ..
            DENOM_COLOUR[letter] .. letter .. "|r"
    end
    if gold > 0 or full then part(gold, "g") end
    if silver > 0 or full then part(silver, "s") end
    if cop > 0 or #parts == 0 or full then part(cop, "c") end
    local out = table.concat(parts, " ")
    if sign ~= "" then out = "|c" .. base .. sign .. "|r" .. out end
    return out
end
function IGOLD.FormatMoneyColoured(copper)
    return ColouredMoney(copper, "ffffffff")
end

-- A net value coloured for the tooltip: green sign and numbers when
-- positive, red when negative, white at zero; letters keep metal.
function IGOLD.ColourNet(copper)
    copper = tonumber(copper) or 0
    if copper > 0 then
        return "|cff33ff33+|r" .. ColouredMoney(copper, "ff33ff33")
    elseif copper < 0 then
        return ColouredMoney(copper, "ffff3333")
    end
    return ColouredMoney(0, "ffffffff")
end

-- A per-hour rate coloured like a net, "/hr" in the net colour.
function IGOLD.ColourPerHour(copper)
    copper = tonumber(copper) or 0
    if copper > 0 then
        return "|cff33ff33+|r" .. ColouredMoney(copper, "ff33ff33") ..
            "|cff33ff33/hr|r"
    elseif copper < 0 then
        return ColouredMoney(copper, "ffff3333") .. "|cffff3333/hr|r"
    end
    return ColouredMoney(0, "ffffffff") .. "|cffffffff/hr|r"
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
-- Anomaly log (v0.2.4 — family rule: non-shipping builds log by
-- default). Quiet diagnostic notes in our own SavedVariables: guard
-- hits, unreadable values, readings that surprise. Anomalies only —
-- a normal day writes NOTHING. Never prints, never errors. The cap
-- is part of the rule: 50 entries, the oldest fall off.
-- ---------------------------------------------------------------------------
-- SHIPPING BUILD (v1.0.0): the anomaly log is stripped, per the
-- family rule — test builds log, shipping builds do not. The call
-- sites stay (they are woven through the guards) and land on this
-- no-op; nothing is recorded and no log table is ever created.
function IGOLD.LogAnomaly(kind, message)
end

-- Secret-value guard (family rule: on this client any value the game
-- API hands an addon is secret until proven plain, and the check
-- comes before comparing, storing, or indexing it). A secret value
-- logs one "secret" note and reads back as nil, so the caller takes
-- exactly the path it already takes when the value is unavailable.
function IGOLD.PlainValue(value, what)
    if type(issecretvalue) == "function" and issecretvalue(value) then
        IGOLD.LogAnomaly("secret", tostring(what) .. " arrived secret")
        return nil
    end
    return value
end

-- The date moving backwards — a clock change, a timezone shift the
-- wrong way. The buckets are honest ISO keys, so nothing breaks and
-- behaviour is unchanged; but it is surprising, so it is noted, once
-- per session. The last seen key lives in the DB so the comparison
-- survives a /reload.
IGOLD.clockLogged = false

local function CheckDateKey()
    if not IGOLD.db then return end
    local today = IGOLD.TodayKey()
    local last = IGOLD.db.lastDateKey
    if type(last) == "string" and today < last then
        if not IGOLD.clockLogged then
            IGOLD.clockLogged = true
            IGOLD.LogAnomaly("clock",
                "today " .. today .. " is before last seen " .. last)
        end
    else
        IGOLD.db.lastDateKey = today
    end
end

-- ---------------------------------------------------------------------------
-- Retention prune (v0.2.5): the daily buckets are the one store that
-- grows on its own — two small numbers a day per character, forever,
-- if nothing trims them. At login, once per session, buckets older
-- than the retention window are deleted, for every character.
-- GoldLedger prunes at 365 days; IGOLD keeps 730 — the ~2-year cap
-- the spec contemplated — so a long history stays on record while
-- the file stays bounded. ONLY daily buckets are pruned: day-start
-- snapshots, balances, session state and the anomaly log are never
-- touched, and a removal leaves exactly one "prune" note in the log
-- (no removals, no note). The whole pass is defensive: a key that
-- does not parse as a real date is left alone, and nothing in here
-- may error the login path.
-- ---------------------------------------------------------------------------
local RETENTION_DAYS = 730

-- A date key as a day number (days-from-civil): pure arithmetic on
-- the parsed key, so the age comparison is exact across year
-- boundaries, leap years and DST — no clock reads, no string tricks.
-- Returns nil for anything that is not a well-formed, real YYYY-MM-DD
-- date.
local DAYS_IN_MONTH = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }

local function DayNumber(key)
    if type(key) ~= "string" then return nil end
    local ys, ms, ds = key:match("^(%d%d%d%d)-(%d%d)-(%d%d)$")
    if not ys then return nil end
    local y, m, d = tonumber(ys), tonumber(ms), tonumber(ds)
    if m < 1 or m > 12 or d < 1 then return nil end
    local dim = DAYS_IN_MONTH[m]
    if m == 2 and y % 4 == 0 and (y % 100 ~= 0 or y % 400 == 0) then dim = 29 end
    if d > dim then return nil end
    if m <= 2 then y = y - 1 end
    local era = math.floor(y / 400)
    local yoe = y - era * 400
    local doy = math.floor((153 * ((m + 9) % 12) + 2) / 5) + d - 1
    local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
    return era * 146097 + doe
end

IGOLD.pruned = false

function IGOLD.PruneDaily()
    if IGOLD.pruned then return end
    IGOLD.pruned = true
    if not IGOLD.db or type(IGOLD.db.characters) ~= "table" then return end
    local today = DayNumber(IGOLD.TodayKey())
    if not today then return end
    local removed = 0
    local ok = pcall(function()
        for _, record in pairs(IGOLD.db.characters) do
            if type(record) == "table" and type(record.daily) == "table" then
                local stale = {}
                for key in pairs(record.daily) do
                    local day = DayNumber(key)
                    -- Older than the window: strictly more than
                    -- RETENTION_DAYS before today. A bucket exactly
                    -- RETENTION_DAYS old is still inside it.
                    if day and (today - day) > RETENTION_DAYS then
                        stale[#stale + 1] = key
                    end
                end
                for _, key in ipairs(stale) do
                    record.daily[key] = nil
                    removed = removed + 1
                end
            end
        end
    end)
    if ok and removed > 0 then
        IGOLD.LogAnomaly("prune",
            ("pruned %d daily bucket(s) older than %d days")
                :format(removed, RETENTION_DAYS))
    end
end

-- ---------------------------------------------------------------------------
-- SavedVariables. Defaults are deep-merged, never overwritten: an
-- existing DB keeps every character record it already holds. The `ui`
-- table is account-wide UI preference (anchor position / hidden /
-- moved) — NOT per character; character records are untouched by it.
-- ---------------------------------------------------------------------------
local DEFAULTS = { characters = {}, ui = {} }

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
    IGOLD.db.log = nil -- shed any pre-publish test log (shipping builds carry none)
    CheckDateKey()
    IGOLD.PruneDaily()
    return IGOLD.db
end

-- The account-wide UI prefs table (anchor state), or nil pre-DB.
function IGOLD.UI()
    if not IGOLD.db then return nil end
    if type(IGOLD.db.ui) ~= "table" then IGOLD.db.ui = {} end
    return IGOLD.db.ui
end

-- On Forever, UnitName returns the surname as its SECOND value; a
-- single-value read silently drops it (family check, 2026-12-19).
-- Every name read goes through this helper so the stored and shown
-- name is the full name.
function IGOLD.FullName()
    if type(UnitName) ~= "function" then return nil end
    local name, surname = UnitName("player")
    name = IGOLD.PlainValue(name, "UnitName")
    if type(name) ~= "string" or name == "" then return nil end
    surname = IGOLD.PlainValue(surname, "UnitName surname")
    if type(surname) == "string" and surname ~= "" then
        name = name .. " " .. surname
    end
    return name
end

-- Character key: the GUID the game can't rename. The full name is
-- the fallback if a GUID is ever nil. NEVER the realm string.
function IGOLD.GetCharKey()
    if type(UnitGUID) == "function" then
        local guid = IGOLD.PlainValue(UnitGUID("player"), "UnitGUID")
        if guid and guid ~= "" then return guid end
    end
    local name = IGOLD.FullName()
    if name then return name end
    return "unknown"
end

function IGOLD.GetRecord(create)
    if not IGOLD.db then IGOLD.InitDB() end
    local key = IGOLD.GetCharKey()
    local record = IGOLD.db.characters[key]
    if not record then
        if not create then return nil, key end
        record = {
            name = IGOLD.FullName() or key,
            lastBalance = (type(GetMoney) == "function" and IGOLD.PlainValue(GetMoney(), "GetMoney")) or 0,
            dayStart = {},
            daily = {},
        }
        IGOLD.db.characters[key] = record
    end
    -- Fill any missing fields on records written by an older build.
    if type(record.dayStart) ~= "table" then record.dayStart = {} end
    if type(record.daily) ~= "table" then record.daily = {} end
    if record.name == nil then
        record.name = IGOLD.FullName()
    end
    -- Class + faction stamped on sight (v1.1.4, Thaxtin
    -- 2026-12-29): class colours in the character list, and
    -- other-faction characters hidden unless ticked on.
    if type(UnitClassBase) == "function" then
        local classToken = IGOLD.PlainValue(UnitClassBase("player"), "UnitClassBase")
        if classToken then record.class = classToken end
    end
    if type(UnitFactionGroup) == "function" then
        local faction = IGOLD.PlainValue(UnitFactionGroup("player"), "UnitFactionGroup")
        if faction then record.faction = faction end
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

-- Session state (spec S1): memory locals only — no storage, no extra
-- events. The start stamp is GetTime() captured at login; the net
-- accumulates inside the same PLAYER_MONEY funnel as the bucket, from
-- the same delta. A /reload resets both, honestly, like any session.
IGOLD.sessionNet = 0
IGOLD.sessionStart = nil

function IGOLD.SessionNet()
    return IGOLD.sessionNet or 0
end

function IGOLD.SessionElapsed()
    if not IGOLD.sessionStart or type(GetTime) ~= "function" then return 0 end
    local elapsed = GetTime() - IGOLD.sessionStart
    if elapsed < 0 then return 0 end
    return elapsed
end

-- Session net per hour (spec S2): nil until a full minute has elapsed,
-- so the first seconds never produce an absurd rate.
function IGOLD.PerHourNet()
    local elapsed = IGOLD.SessionElapsed()
    if elapsed < 60 then return nil end
    return math.floor(IGOLD.SessionNet() * 3600 / elapsed)
end

function IGOLD.OnMoneyChanged()
    CheckDateKey()
    local record = IGOLD.GetRecord(true)
    if not record then return end
    local balance = IGOLD.PlainValue(GetMoney(), "GetMoney")
    if balance == nil then
        -- Secret (unreadable) money: skip this refresh quietly and
        -- keep the last known state — no delta, no text change.
        return
    end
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
        IGOLD.sessionNet = IGOLD.SessionNet() + delta
    end
    IGOLD.UpdateText()
end

-- ---------------------------------------------------------------------------
-- Display text. ONE source for every surface: the Titan feed's text,
-- the standalone bar's text and both tooltips all read through here.
-- ---------------------------------------------------------------------------
local function CurrentBalance(record)
    if record and record.lastBalance ~= nil then
        return record.lastBalance
    elseif type(GetMoney) == "function" then
        return IGOLD.PlainValue(GetMoney(), "GetMoney") or 0
    end
    return 0
end

-- The bar text: the current character's TOTAL gold — the balance
-- itself — white numbers, metal letters (S71). The day's direction
-- lives in the tooltip nets, not on the bar.
function IGOLD.BarText()
    local record = nil
    if IGOLD.db then record = IGOLD.GetRecord(false) end
    return IGOLD.FormatMoneyColoured(CurrentBalance(record))
end

-- The standalone bar's text: the same reading as the feed, with two
-- anchor-only differences. A balance of exactly zero renders in full
-- ("0g 0s 0c") so the bar always has a real size to see and grab —
-- a brand-new character included. And until the player has moved the
-- bar once, the first-run hint rides on the bar itself.
function IGOLD.AnchorText()
    local record = nil
    if IGOLD.db then record = IGOLD.GetRecord(false) end
    local balance = CurrentBalance(record)
    local text
    if balance == 0 then
        text = ColouredMoney(0, "ffffffff", true)
    else
        text = IGOLD.FormatMoneyColoured(balance)
    end
    local ui = IGOLD.db and IGOLD.db.ui
    if type(ui) == "table" and not ui.moved then
        text = text .. "  Shift left click to move"
    end
    return text
end

-- ONE function owns the display text everywhere it is set: the feed
-- object (when the Titan piece has registered one) and the anchor
-- bar. Safe to call before either exists and before the DB exists.
function IGOLD.UpdateText()
    if IGOLD.dataObject then
        IGOLD.dataObject.text = IGOLD.BarText()
    end
    IGOLD.RefreshAnchor()
end

-- The tooltip rows the Settings tab can show or hide (v1.1.0,
-- Thaxtin's direction 2026-12-22), in tooltip order. The tick
-- labels match the tooltip's own row names; the character block
-- is ONE tick for the whole list. Every row defaults ON: the
-- store is ui.tooltipRows[key] = false for a hidden row, and an
-- absent key — or no table at all — means shown, so existing
-- SavedVariables need no migration.
IGOLD.TOOLTIP_ROWS = {
    { key = "today",        label = "Today" },
    { key = "startingGold", label = "Starting gold" },
    { key = "yesterday",    label = "Yesterday" },
    { key = "week",         label = "This week" },
    { key = "month",        label = "This month" },
    { key = "session",      label = "Session" },
    { key = "perHour",      label = "Per hour" },
    { key = "characters",   label = "Characters" },
    { key = "total",        label = "Total" },
}

function IGOLD.TooltipRowShown(key)
    local ui = IGOLD.db and IGOLD.db.ui
    if type(ui) == "table" and type(ui.tooltipRows) == "table" then
        return ui.tooltipRows[key] ~= false
    end
    return true
end

function IGOLD.ToggleTooltipRow(key)
    local ui = IGOLD.UI()
    if not ui then return end
    if type(ui.tooltipRows) ~= "table" then ui.tooltipRows = {} end
    if IGOLD.TooltipRowShown(key) then
        ui.tooltipRows[key] = false
    else
        -- Back to the default: clear the key rather than store
        -- a true, so an all-defaults player saves nothing extra.
        ui.tooltipRows[key] = nil
    end
end

-- The shared tooltip. Header is the mirror-rule form: short name +
-- version read from the .toc. showControls adds the bar's own two
-- control lines at the bottom — those belong to the standalone bar
-- ONLY; the button tooltips carry their own click lines instead
-- (the coin's in the core, Titan's in the Titan piece). The header
-- and the click lines are never tickable; the gold rows between
-- them follow the Settings ticks (v1.1.0), and a hidden row takes
-- its separator with it — no orphan blank lines, no dangling
-- headers. The first-sight footer note always shows: it explains
-- what "Today" means wherever the rows around it stand.
function IGOLD.ShowOtherFaction()
    local ui = IGOLD.db and IGOLD.db.ui
    return type(ui) == "table" and ui.showOtherFaction == true
end
function IGOLD.ToggleOtherFaction()
    local ui = IGOLD.UI(); if not ui then return end
    if ui.showOtherFaction then ui.showOtherFaction = nil else ui.showOtherFaction = true end
end
function IGOLD.RemoveCharacter(key)
    if not IGOLD.db or not key then return false end
    if key == IGOLD.GetCharKey() then return false end
    if IGOLD.db.characters[key] == nil then return false end
    IGOLD.db.characters[key] = nil
    return true
end
local function ClassColouredName(rec)
    local name = tostring(rec.name or "Unknown")
    local colors = _G.RAID_CLASS_COLORS
    local c = rec.class and type(colors) == "table" and colors[rec.class]
    if c and c.colorStr then return "|c" .. c.colorStr .. name .. "|r" end
    if c and c.r then
        return string.format("|cff%02x%02x%02x%s|r",
            math.floor(c.r * 255 + 0.5), math.floor(c.g * 255 + 0.5),
            math.floor(c.b * 255 + 0.5), name)
    end
    return "|cffebe6d6" .. name .. "|r"
end
function IGOLD.BuildTooltip(tooltip, showControls)
    if not tooltip or not tooltip.AddLine then return end
    local record = IGOLD.GetRecord(false)
    local shown = IGOLD.TooltipRowShown
    tooltip:AddLine("|cffffd200IGOLD " .. DisplayVersion() .. "|r")
    local upperShown = 0
    if shown("today") then
        upperShown = upperShown + 1
        tooltip:AddDoubleLine("|cffebe6d6Today|r", IGOLD.ColourNet(IGOLD.TodayNet(record)), 1, 1, 1, 1, 1, 1)
    end
    if shown("startingGold") then
        upperShown = upperShown + 1
        local dayStart = 0
        if record and record.dayStart then
            dayStart = record.dayStart[IGOLD.TodayKey()] or 0
        end
        tooltip:AddDoubleLine("|cffebe6d6Starting gold|r", IGOLD.FormatMoneyColoured(dayStart), 1, 1, 1, 1, 1, 1)
    end
    if shown("yesterday") then
        upperShown = upperShown + 1
        tooltip:AddDoubleLine("|cffebe6d6Yesterday|r", IGOLD.ColourNet(IGOLD.YesterdayNet(record)), 1, 1, 1, 1, 1, 1)
    end
    if shown("week") then
        upperShown = upperShown + 1
        tooltip:AddDoubleLine("|cffebe6d6This week|r", IGOLD.ColourNet(IGOLD.WeekNet(record)), 1, 1, 1, 1, 1, 1)
    end
    if shown("month") then
        upperShown = upperShown + 1
        tooltip:AddDoubleLine("|cffebe6d6This month|r", IGOLD.ColourNet(IGOLD.MonthNet(record)), 1, 1, 1, 1, 1, 1)
    end
    if shown("session") then
        upperShown = upperShown + 1
        tooltip:AddDoubleLine("|cffebe6d6Session|r", IGOLD.ColourNet(IGOLD.SessionNet()), 1, 1, 1, 1, 1, 1)
    end
    if shown("perHour") then
        local perHour = IGOLD.PerHourNet()
        if perHour ~= nil then
            upperShown = upperShown + 1
            tooltip:AddDoubleLine("|cffebe6d6Per hour|r", IGOLD.ColourPerHour(perHour), 1, 1, 1, 1, 1, 1)
        end
    end
    local charactersShown = shown("characters")
    local totalShown = shown("total")
    if charactersShown or totalShown then
        -- The blank separator belongs to the character section:
        -- it only prints when there is an upper block to
        -- separate from.
        if upperShown > 0 then tooltip:AddLine(" ") end
        -- Every character the addon has seen, in name order. Other
        -- characters' figures are last-known from their last login — only
        -- the current character's numbers are live.
        local rows = {}
        if IGOLD.db then
            local myFaction = record and record.faction
            for _, rec in pairs(IGOLD.db.characters) do
                if IGOLD.ShowOtherFaction() or not myFaction
                    or not rec.faction or rec.faction == myFaction then
                    rows[#rows + 1] = rec
                end
            end
        end
        table.sort(rows, function(a, b)
            if a == record then return true end
            if b == record then return false end
            return tostring(a.name) < tostring(b.name)
        end)
        if charactersShown then
            tooltip:AddLine("|cffffd200Characters (balances are last known):|r")
            local todayKey = IGOLD.TodayKey()
            for _, rec in ipairs(rows) do
                local right = IGOLD.FormatMoneyColoured(rec.lastBalance or 0)
                local net = rec.daily and rec.daily[todayKey]
                if net ~= nil then
                    right = right .. "  (today: " .. IGOLD.ColourNet(net) .. ")"
                end
                tooltip:AddDoubleLine(ClassColouredName(rec), right, 1, 1, 1, 1, 1, 1)
            end
        end
        if totalShown then
            -- Every character the addon has seen, current one included (S3).
            local total = 0
            for _, rec in ipairs(rows) do total = total + (rec.lastBalance or 0) end
            tooltip:AddDoubleLine("|cffebe6d6Total — all characters (last known)|r", IGOLD.FormatMoneyColoured(total), 1, 1, 1, 1, 1, 1)
        end
    end
    tooltip:AddLine("|cffb3b3b3Today counts from first sight each day.|r")
    if showControls then
        tooltip:AddLine("|cffb3b3b3Left click: toggle panel|r")
        tooltip:AddLine("|cffb3b3b3Shift left click and hold: drag|r")
        tooltip:AddLine("|cffb3b3b3Right click: Options|r")
    end
end

-- /igold reset (v0.3.4): the bar goes back to the centre of the
-- screen. The saved position and the moved flag are cleared — the
-- first-run hint returns with them, honestly — and the hidden
-- state is NOT touched: a hidden bar stays hidden, it just lives
-- at the centre now.
function IGOLD.ResetAnchor()
    local ui = IGOLD.UI()
    if ui then
        ui.point = nil
        ui.moved = nil
    end
    if IGOLD.anchor then
        IGOLD.anchor:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    end
    IGOLD.RefreshAnchor()
    IGOLD.Print("the gold bar is back in the centre of the screen.")
end

-- ---------------------------------------------------------------------------
-- The standalone bar (the anchor) — v0.3.0. A small frame showing the
-- current character's gold beside a coin icon (S69), sized to
-- exactly fit coin + text. Locked by
-- default: plain clicks never move it; SHIFT-left-click drags it.
-- /igold hides or unhides it — since v0.3.7 the bar carries no hide
-- control of its own: a hidden bar takes no clicks, so its own toggle
-- could only ever hide, never bring it back; the toggle lives on
-- surfaces that stay visible (the slash command, the Settings
-- tick, and the Show gold bar tick in both buttons' right-click
-- menus). Plain left-click toggles the What's New / Settings /
-- About panel. Position, hidden state and the
-- moved flag live in the DB's account-wide `ui` table. NO auto-hide,
-- ever: the bar appears on first install in the centre of the screen
-- with the move hint written on it, and only the player hides it.
-- ---------------------------------------------------------------------------
local ANCHOR_HEIGHT = 24 -- matches IDLE's bar (S70, Thaxtin 2026-12-24)
local ANCHOR_PAD = 18 -- total horizontal padding around icon + text
local ANCHOR_ICON_SIZE = 18 -- coin beside the text (v1.1.0, S69)
local ANCHOR_ICON_GAP = 4 -- between the coin and the text

function IGOLD.RefreshAnchor()
    local bar = IGOLD.anchor
    if not bar then return end
    local text = IGOLD.AnchorText()
    bar.text:SetText(text)
    local width = (bar.text.GetStringWidth and bar.text:GetStringWidth()) or 0
    bar:SetSize(width + ANCHOR_PAD + ANCHOR_ICON_SIZE + ANCHOR_ICON_GAP,
        ANCHOR_HEIGHT)
    if IGOLD.BarShown() then bar:Show() else bar:Hide() end
end

-- S78 (Thaxtin, 2026-12-24): bar hidden + no Titan detected =
-- bar auto-shows, so nobody is stranded without a surface. The
-- saved choice stays untouched; Titan back, old state returns.
-- An explicit toggle during a Titan-absent run wins for that
-- session only (barOverride, never saved).
function IGOLD.BarShown()
    local ui = IGOLD.UI()
    if not (ui and ui.hidden) then return true end
    if IGOLD.barOverride then return false end
    local titan = IGOLD.TitanPresent and IGOLD.TitanPresent()
    return not titan
end

function IGOLD.ToggleAnchor()
    local ui = IGOLD.UI()
    if not ui then return end
    if IGOLD.BarShown() and ui.hidden then
        IGOLD.barOverride = true
    else
        ui.hidden = not ui.hidden
        IGOLD.barOverride = nil
    end
    IGOLD.RefreshAnchor()
    -- Keep the Settings "Show gold bar" tick in sync when the
    -- toggle came from a click or the slash command (v1.1.0).
    if IGOLD.panel and IGOLD.panel.refreshSettings then
        IGOLD.panel.refreshSettings()
    end
end

-- The toggle with its spoken state (v0.3.12): /igold and the
-- minimap button share it, so both tell the player what happened.
function IGOLD.ToggleAnchorNoted()
    IGOLD.ToggleAnchor()
    local ui = IGOLD.UI()
    if ui and ui.hidden then
        IGOLD.Print("the gold bar is hidden — /igold brings it back.")
    elseif ui then
        IGOLD.Print("the gold bar is shown.")
    end
end

-- ---------------------------------------------------------------------------
-- The minimap button (v0.3.12; simplified v1.0.1 on Thaxtin's
-- live ruling; right-click menu v1.1.0, settled with Thaxtin
-- 2026-12-22): a gold coin on the minimap ring — the game's own
-- coin texture Forever peers ship (GuildBankToons, BagBrother).
-- Three plain gestures, the same map as the Titan button's:
-- left click toggles the panel, left click AND HOLD drags the
-- button around the ring (its angle saved account-wide in the
-- ui table), right click opens the options menu — the family
-- standard (SOP §17): the frequent ticks beside no open entry
-- (left click already opens the panel), and NO minimap hide
-- entry ever (v1.0.0's menu hid the coin behind an entry whose
-- only signpost sat on the vanished button's own tooltip;
-- Thaxtin called it over-complicated and it was). The button's
-- own hide option is the tick in the panel's Settings tab; it
-- starts shown. The button is an unhide path that survives the
-- bar being hidden and Titan being absent — the independence
-- principle, on the minimap.
-- ---------------------------------------------------------------------------
-- The coin's options menu (v1.1.0), on IDLE's shipped
-- UIDropDownMenu construction (IRS adopted the same): a lazily
-- built UIDropDownMenuTemplate frame, entries added inside
-- UIDropDownMenu_Initialize — which the client re-runs on every
-- open, so the ticks always read their stores fresh — opened
-- with ToggleDropDownMenu anchored to the coin. The three ticks
-- are the frequent ones Thaxtin settled: Show gold bar (right
-- click still basically means the gold bar, on a tick now),
-- Characters and Total (the alt block). Same stores as the
-- Settings ticks, live sync both ways through the same toggle
-- functions. The dropdown globals are read through _G under
-- guard, the IRS shape: absent library, silent no-op.
local coinMenu
-- One options menu, three anchors (S72, Thaxtin 2026-12-24): the
-- coin, and now the gold bar itself — right click on the bar was
-- a dead click while every other family surface opened options.
function IGOLD.ToggleOptionsMenu(btn)
    if not btn then return end
    local ddCreateInfo = _G.UIDropDownMenu_CreateInfo
    local ddAddButton = _G.UIDropDownMenu_AddButton
    local ddInitialize = _G.UIDropDownMenu_Initialize
    local ddToggle = _G.ToggleDropDownMenu
    if not (ddCreateInfo and ddAddButton and ddInitialize
        and ddToggle) then
        return
    end
    if GameTooltip and GameTooltip.Hide then GameTooltip:Hide() end
    if not coinMenu then
        coinMenu = CreateFrame("Frame",
            "IdealGoldOverviewLiveDisplayMinimapMenu", UIParent,
            "UIDropDownMenuTemplate")
        IGOLD.coinMenu = coinMenu
        ddInitialize(coinMenu, function()
            local ui = IGOLD.UI()
            local info = ddCreateInfo()
            info.text = "Show gold bar"
            info.checked = IGOLD.BarShown()
            info.func = function() IGOLD.ToggleAnchor() end
            ddAddButton(info)
            info = ddCreateInfo()
            info.text = "Characters"
            info.checked = IGOLD.TooltipRowShown("characters")
            info.func = function()
                IGOLD.ToggleTooltipRow("characters")
                if IGOLD.panel and IGOLD.panel.refreshSettings then
                    IGOLD.panel.refreshSettings()
                end
            end
            ddAddButton(info)
            info = ddCreateInfo()
            info.text = "Total"
            info.checked = IGOLD.TooltipRowShown("total")
            info.func = function()
                IGOLD.ToggleTooltipRow("total")
                if IGOLD.panel and IGOLD.panel.refreshSettings then
                    IGOLD.panel.refreshSettings()
                end
            end
            ddAddButton(info)
        end)
    end
    ddToggle(1, nil, coinMenu, btn, 0, 0)
end
function IGOLD.ToggleCoinMenu()
    IGOLD.ToggleOptionsMenu(IGOLD.minimapButton)
end
function IGOLD.CreateMinimapButton()
    if IGOLD.minimapButton then return end
    if type(Minimap) ~= "table" and type(Minimap) ~= "userdata" then return end
    local btn = CreateFrame("Button", "IdealGoldOverviewLiveDisplayMinimapButton", Minimap)
    btn:SetSize(32, 32)
    btn:SetFrameStrata("MEDIUM")
    btn:SetFrameLevel(8)
    btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    btn:RegisterForDrag("LeftButton")

    local icon = btn:CreateTexture(nil, "ARTWORK")
    icon:SetSize(20, 20)
    icon:SetPoint("CENTER", 0, 0)
    icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    local border = btn:CreateTexture(nil, "OVERLAY")
    border:SetSize(54, 54)
    border:SetPoint("TOPLEFT", 0, 0)
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

    btn:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    local function PlaceButton()
        local ui = IGOLD.UI()
        local angle = ui and ui.minimapAngle
        if type(angle) ~= "number" then angle = 140 end
        -- Forever's minimap is wider than the classic one IDLE's
        -- fixed radius was tuned for: derive the radius live so
        -- the button's centre sits ON the ring at any minimap size.
        local radius = (Minimap:GetWidth() or 0) / 2
        if radius <= 0 then radius = 80 end
        local rad = math.rad(angle)
        btn:SetPoint("CENTER", Minimap, "CENTER",
            math.cos(rad) * radius, math.sin(rad) * radius)
    end

    btn:SetScript("OnDragStart", function(self) self.dragging = true end)
    btn:SetScript("OnDragStop", function(self) self.dragging = false end)
    btn:SetScript("OnUpdate", function(self)
        if not self.dragging then return end
        local mx, my = Minimap:GetCenter()
        if not mx then return end
        local cx, cy = GetCursorPosition()
        local scale = Minimap:GetEffectiveScale() or 1
        local ui = IGOLD.UI()
        if ui then
            ui.minimapAngle = math.deg((math.atan2 or math.atan)(cy / scale - my, cx / scale - mx))
        end
        PlaceButton()
    end)
    btn:SetScript("OnClick", function(_, button)
        if button == "LeftButton" then
            IGOLD.TogglePanel()
        elseif button == "RightButton" then
            IGOLD.ToggleCoinMenu()
        end
    end)
    btn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        IGOLD.BuildTooltip(GameTooltip, false)
        GameTooltip:AddLine("|cffb3b3b3Left click: toggle panel|r")
        GameTooltip:AddLine("|cffb3b3b3Left click and hold: drag|r")
        GameTooltip:AddLine("|cffb3b3b3Right click: Options|r")
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    IGOLD.minimapButton = btn
    PlaceButton()
    local ui = IGOLD.UI()
    if ui and ui.minimapHidden then btn:Hide() end
end

-- The minimap button's own hide option: the Settings tick
-- (v1.1.0; /igold button only opens the panel, where it lives).
function IGOLD.ToggleMinimapButton()
    local ui = IGOLD.UI()
    if not ui then return end
    ui.minimapHidden = not ui.minimapHidden
    if IGOLD.minimapButton then
        if ui.minimapHidden then IGOLD.minimapButton:Hide()
        else IGOLD.minimapButton:Show() end
    end
    if IGOLD.panel and IGOLD.panel.refreshSettings then
        IGOLD.panel.refreshSettings()
    end
    if ui.minimapHidden then
        IGOLD.Print("the minimap button is hidden.")
    else
        IGOLD.Print("the minimap button is shown.")
    end
end

-- Validated restore (v0.3.4): the saved bar position is data from a
-- previous session — it is checked before it is trusted, and applied
-- inside a pcall. Any failure (the saved value is not a table, the
-- point names are not strings, the offsets are not numbers, or the
-- apply itself errors) falls back to centred, clears the saved point
-- and the moved flag, and leaves one "uipoint" note in the anomaly
-- log. No saved point at all is the ordinary first-install path and
-- logs nothing.
function IGOLD.ApplySavedPoint(bar)
    local ui = IGOLD.UI()
    local saved = ui and ui.point
    if saved == nil then
        -- First install: centre of the screen, where it can't be missed.
        bar:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
        return
    end
    local relPoint = (type(saved) == "table") and (saved.relPoint or saved.point) or nil
    local valid = type(saved) == "table"
        and type(saved.point) == "string"
        and type(relPoint) == "string"
        and type(saved.x) == "number"
        and type(saved.y) == "number"
    local applied = false
    if valid then
        applied = pcall(function()
            bar:SetPoint(saved.point, UIParent, relPoint, saved.x, saved.y)
        end)
    end
    if not applied then
        if ui then
            ui.point = nil
            ui.moved = nil
        end
        IGOLD.LogAnomaly("uipoint",
            "saved bar position failed validation; bar re-centred")
        bar:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    end
end

function IGOLD.CreateAnchor()
    if IGOLD.anchor then return IGOLD.anchor end
    local bar = CreateFrame("Button", "IdealGoldOverviewLiveDisplayBar", UIParent, "BackdropTemplate")
    bar:SetSize(90, ANCHOR_HEIGHT)
    bar:SetMovable(true)
    bar:SetClampedToScreen(true)
    bar:EnableMouse(true)
    bar:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    -- Family bar face (S70, Thaxtin 2026-12-24): the house kit
    -- crimson (0.23, 0.06, 0.05) with the hairline gold edge,
    -- matching IDLE's standalone bar exactly, so stacked family
    -- bars read as siblings. Inlined because HouseBackdrop is
    -- defined with the panel, below this function.
    bar:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    if bar.SetBackdropColor then bar:SetBackdropColor(0.23, 0.06, 0.05, 1) end
    if bar.SetBackdropBorderColor then
        bar:SetBackdropBorderColor(0.85, 0.65, 0.25, 1)
    end
    -- The coin (v1.1.0, S69, Thaxtin's idea 2026-12-22): the same
    -- icon as the minimap coin and the Titan button, left of the
    -- gold, so the bar reads as IGOLD at a glance instead of a
    -- bare number. Decoration on the bar frame itself — clicks,
    -- drag and tooltip are the frame's, unchanged.
    local icon = bar:CreateTexture(nil, "OVERLAY")
    icon:SetSize(ANCHOR_ICON_SIZE, ANCHOR_ICON_SIZE)
    icon:SetPoint("LEFT", bar, "LEFT", ANCHOR_PAD / 2, 0)
    icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
    bar.icon = icon
    local fs = bar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    fs:SetPoint("LEFT", icon, "RIGHT", ANCHOR_ICON_GAP, 0)
    bar.text = fs

    bar:SetScript("OnMouseDown", function(self, button)
        if button == "LeftButton" and ShiftDown() then
            self:StartMoving()
            IGOLD._anchorMoving = true
        end
    end)
    bar:SetScript("OnMouseUp", function(self)
        if not IGOLD._anchorMoving then return end
        IGOLD._anchorMoving = false
        self:StopMovingOrSizing()
        local ui = IGOLD.UI()
        if ui then
            local point, _, relPoint, x, y = self:GetPoint()
            if point then
                ui.point = { point = point, relPoint = relPoint, x = x, y = y }
            end
            ui.moved = true
        end
        -- The click that ends a drag must not also open the panel.
        IGOLD._anchorDragged = true
        IGOLD.RefreshAnchor()
    end)
    bar:SetScript("OnClick", function(self, button)
        if button == "RightButton" then
            if not ShiftDown() then IGOLD.ToggleOptionsMenu(self) end
            return
        end
        if button ~= "LeftButton" then return end
        if IGOLD._anchorDragged then
            IGOLD._anchorDragged = nil
            return
        end
        if ShiftDown() then return end
        IGOLD.TogglePanel()
    end)
    bar:SetScript("OnEnter", function(self)
        local tooltip = GameTooltip
        if not tooltip or not tooltip.SetOwner then return end
        tooltip:SetOwner(self, "ANCHOR_TOP")
        IGOLD.BuildTooltip(tooltip, true)
        tooltip:Show()
    end)
    bar:SetScript("OnLeave", function()
        local tooltip = GameTooltip
        if tooltip and tooltip.Hide then tooltip:Hide() end
    end)

    IGOLD.ApplySavedPoint(bar)
    IGOLD.anchor = bar
    IGOLD.RefreshAnchor()
    return bar
end

-- ---------------------------------------------------------------------------
-- What's New / Settings / About panel — the family SOP shape
-- (IDLE / IRS): a What's New page (entries newest first, gold
-- version prefixes, the same words as the changelog), a Settings
-- page (v1.1.0: tooltip-line ticks, all on by default, plus the
-- gold bar, minimap button and login reminder ticks), and an
-- About page built from the family master as separate spaced
-- blocks inside a scroll frame with a visible scrollbar, swapped
-- by three house-kit tab buttons. Built lazily on first click —
-- never at login — and every open lands on What's New.
-- ---------------------------------------------------------------------------
-- What's New entries (post-publish form, SOP §11): the shipped
-- page is the Published line alone; future versions' entries
-- land above the Published line, which anchors the bottom, and
-- the page caps at the last five versions. The pre-publish
-- build history lives in git, never on this page.
IGOLD.WHATS_NEW = {
    { "1.1.4", "The character you are logged into now sits at the top of the character list." },
    { "1.1.3", "Character names in the tooltip now wear their class colours. Other-faction characters stay hidden unless you tick Show other faction in Settings, where you can also remove a character you no longer have." },
    { "1.1.2", "About page addresses now sit in gold copy boxes, and the minimap coin sits cleaner in its ring." },
    { "1.1.1", "The Titan Panel right-click menu now wears the same solid dark background as every other IGOLD menu." },
    { "1.1.0", "New Settings tab: choose which lines the tooltip shows, with ticks for the minimap button and the gold bar. Right click on the gold bar or either button now opens options. The gold bar now carries a little coin beside your gold, and wears the family crimson and gold at the family bar size. Money now reads white with gold, silver and copper letters, on the bar, the Titan button and the tooltip." },
}
IGOLD.PUBLISHED_LINE = "Published December 19, 2026"

function IGOLD.WhatsNewText()
    local parts = {}
    for _, e in ipairs(IGOLD.WHATS_NEW) do
        parts[#parts + 1] = "|cffffd200" .. e[1] .. "|r  " .. e[2]
    end
    parts[#parts + 1] = IGOLD.PUBLISHED_LINE
    return table.concat(parts, "\n\n")
end

-- The title fit (v0.3.11): TITLE_MAX_W is the panel's 470 less
-- the house X's ~34 on the right, mirrored on the left so the
-- centred title clears it. FitTitle steps Cinzel down from the
-- SOP's 20pt, re-measuring the real string each step, and floors
-- at 14. It measures the string the client actually renders —
-- never an estimate.
IGOLD.TITLE_FONT = "Interface\\AddOns\\IdealGoldOverviewLiveDisplay\\CinzelBold.ttf"
IGOLD.TITLE_MAX_W = 492
function IGOLD.FitTitle(fs)
    local size = 20
    while size > 14 and (fs:GetStringWidth() or 0) > IGOLD.TITLE_MAX_W do
        size = size - 1
        if not fs:SetFont(IGOLD.TITLE_FONT, size, "") then break end
    end
    return size
end

-- The About page as BLOCKS (SOP §9, settled shape 2026-12-21):
-- nothing on the page describes the addon itself — heading,
-- the settled one-liner directly under it (2026-12-22 rule),
-- author, the open line, the merged pointer with this addon's
-- CurseForge address copyable under it, licence, the family
-- section (PUBLISHED-ONLY, canonical lines verbatim from SOP
-- §9, names in landmark gold) with the author page address
-- copyable under its heading, and the What's New pointer at
-- the foot. Copyable blocks render as EditBoxes (click
-- highlights for copy; the client cannot open browser links)
-- in the fact-line pale gold. No data-verified line — IGOLD's
-- numbers are the player's own.
function IGOLD.AboutBlocks()
    return {
        { key = "heading", font = "GameFontNormalLarge",
          text = "|cffffd200" .. IGOLD.NAME .. " " .. DisplayVersion() .. "|r" },
        { key = "oneLiner",
          text = "Goblin-grade accounting." },
        { key = "author",
          text = "Thaxtin, author of the Ideal addons" },
        { key = "open",
          text = "Open with /igold button, the minimap coin button, or the Titan Panel button." },
        { key = "pointer",
          text = "For full instructions, questions, or to report a problem, see this addon's page on CurseForge:" },
        { key = "cfAddress", copyable = true,
          text = "https://www.curseforge.com/wow/addons/ideal-gold-overview-live-display" },
        { key = "license",
          text = "MIT License — Copyright (c) 2026 Thaxtin" },
        { key = "familyHeading",
          text = "|cffffd200Other Ideal addons:|r" },
        { key = "authorAddress", copyable = true,
          text = "https://www.curseforge.com/members/IdealThaxtin" },
        { key = "irs",
          text = "|cffffd200Ideal Reminder System (IRS)|r — Buff, weapon-enchant and item reminders for WoW Forever. Auto class presets, party Soulstone tracking, and click-to-add custom reminders — no IDs to type." },
        { key = "idle",
          text = "|cffffd200Ideal Dungeon Level Explorer (IDLE)|r — dungeon timing at a glance: the level you can pick up ALL of a dungeon's quests, and the level you can realistically complete them all. Opens from its minimap button (the Dungeon Finder eye)." },
        { key = "imob",
          text = "|cffffd200Ideal Monster Observation Bank (IMOB)|r — Quietly learns the truth about WoW Forever mobs — what they cast, what they drop, and whether they run — from real fights, and banks it for your tooltips." },
        { key = "itch",
          text = "|cffffd200Ideal Talent Comparison Helper (ITCH)|r — Shows you, in plain English, exactly what a talent or Legacy build does — every effect, with real numbers — and compares two builds side by side so you can see what you would gain and what you would lose." },
        { key = "iopen",
          text = "|cffffd200Ideal One-Click Purveyor, Evaluator & Net (IOPEN)|r — Shows whether the profession items in your bags are worth more disenchanted or sold — labelled prices on every bag tooltip, and one click to process them." },
        { key = "idata",
          text = "|cffffd200Ideal Detailed Analysis & Threat Analyzer (IDATA)|r — Damage, threat and loot-roll meters, with threat on every nameplate." },
        { key = "iecho",
          text = "|cffffd200Ideal Echoed Chat History, On Return (IECHO)|r — Restores your chat history in the chat window after a reload or relog — in colour, with a gold divider marking where restored lines end and live chat begins." },
        { key = "whatsNewPointer",
          text = "What changed in each build: see the What's New tab." },
    }
end

-- The house furniture kit (v0.3.9, IDLE's shipped shape): a
-- hairline gold edge (HOUSE_EDGE) and drawn button faces —
-- backdrop + colour textures only, no new files. Until this
-- build the panel's tabs and Close were bare Button frames with
-- no face drawn at all.
local HOUSE_EDGE = { 0.85, 0.65, 0.25 }
local function HouseBackdrop(frame, bgR, bgG, bgB, edge)
    frame:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    frame:SetBackdropColor(bgR, bgG, bgB, 1)
    frame:SetBackdropBorderColor(edge[1], edge[2], edge[3], 1)
end

local function HouseHighlight(frame)
    local hi = frame:CreateTexture()
    hi:SetAllPoints(frame)
    hi:SetColorTexture(1, 0.85, 0.4, 0.16)
    frame:SetHighlightTexture(hi)
end
local function HousePushed(frame)
    local pu = frame:CreateTexture()
    pu:SetAllPoints(frame)
    pu:SetColorTexture(0, 0, 0, 0.28)
    frame:SetPushedTexture(pu)
end

function IGOLD.CreatePanel()
    if IGOLD.panel then return IGOLD.panel end
    local panel = CreateFrame("Frame", "IdealGoldOverviewLiveDisplayPanel", UIParent, "BackdropTemplate")
    panel:SetSize(560, 450)
    panel:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    panel:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 12,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    if panel.SetBackdropColor then panel:SetBackdropColor(0.05, 0.05, 0.06, 0.95) end
    panel:EnableMouse(true)
    -- Movable, IDLE's exact set (v0.3.9): until this build the
    -- panel could not be dragged at all — the mirror that brought
    -- the pages over in v0.3.0 never brought the frame mechanics.
    panel:SetMovable(true)
    panel:RegisterForDrag("LeftButton")
    panel:SetScript("OnDragStart", panel.StartMoving)
    panel:SetScript("OnDragStop", panel.StopMovingOrSizing)
    panel:SetClampedToScreen(true)
    if type(UISpecialFrames) == "table" then
        tinsert(UISpecialFrames, "IdealGoldOverviewLiveDisplayPanel")
    end

    -- The family surface (v0.3.4, adopted from IDLE/IRS's shipped
    -- panel): the Ideal mark ghosted behind the text, the drawn
    -- banner plate behind the title, and the title in Cinzel. The
    -- art files (IdealMark.tga, IdealBanner.tga, CinzelBold.ttf)
    -- are byte-for-byte the siblings' files; being new files, they
    -- need one full game restart before the client will show them.
    -- (Watermark settlement, HQ 2026-12-19: panel watermarks are
    -- the mark — the coloured seal's opaque crimson field cannot
    -- ghost; the seal stays the Titan / AddOns-list icon.)
    local watermark = panel:CreateTexture(nil, "ARTWORK")
    watermark:SetDrawLayer("ARTWORK", 7)
    watermark:SetSize(300, 300)
    watermark:SetPoint("CENTER", panel, "CENTER", 0, -20)
    watermark:SetTexture("Interface\\AddOns\\IdealGoldOverviewLiveDisplay\\IdealMark")
    watermark:SetVertexColor(1, 0.82, 0.35)
    watermark:SetAlpha(0.14)
    panel.watermark = watermark

    -- The plate in three texcoord slices — fixed caps, stretching
    -- centre — at IDLE's exact geometry. No centre diamonds: at
    -- this plate height they land on the title text.
    local bannerPath = "Interface\\AddOns\\IdealGoldOverviewLiveDisplay\\IdealBanner"
    local function BannerSlice(l, r)
        local t = panel:CreateTexture(nil, "ARTWORK")
        t:SetTexture(bannerPath)
        t:SetTexCoord(l, r, 0, 1)
        t:SetHeight(52)
        return t
    end
    local bLeft = BannerSlice(0, 0.125)
    bLeft:SetPoint("TOPLEFT", panel, "TOPLEFT", 20, -8)
    bLeft:SetWidth(104)
    local bRight = BannerSlice(0.875, 1)
    bRight:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -20, -8)
    bRight:SetWidth(104)
    local bCenter = BannerSlice(0.125, 0.875)
    bCenter:SetPoint("TOPLEFT", bLeft, "TOPRIGHT", 0, 0)
    bCenter:SetPoint("TOPRIGHT", bRight, "TOPLEFT", 0, 0)
    panel.bannerSlices = { left = bLeft, center = bCenter, right = bRight }

    local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    -- The title wears Cinzel, the seal's lettering, over the plate.
    -- Defensive, the siblings' pattern: if the font file ever fails
    -- to load, SetFont returns false and the title falls back to
    -- the stock large font instead of going blank.
    panel.titleCinzel = title:SetFont(IGOLD.TITLE_FONT, 20, "")
    if not panel.titleCinzel then
        title:SetFontObject("GameFontNormalLarge")
    end
    title:SetPoint("TOP", panel, "TOP", 0, -17)
    -- SOP §5: full name + " v" + the .toc version, in the family's
    -- metallic gold (0.83, 0.69, 0.22) — the font object's own
    -- yellow is never a text colour by accident.
    title:SetText(IGOLD.NAME .. " v" .. DisplayVersion())
    title:SetTextColor(0.83, 0.69, 0.22)
    -- Fit (Thaxtin's live catch, 2026-12-19): IGOLD's full name is
    -- the family's longest — at 20pt the string runs the panel's
    -- whole width and the version's tail lands under the house X.
    -- FitTitle steps the size down until the title's own measured
    -- width clears the X with a matching margin on the left. The
    -- form — full name + version, Cinzel — does not change; only
    -- the size moves, and only when it must. (The fallback font is
    -- narrower and needs no fitting.)
    if panel.titleCinzel then
        IGOLD.FitTitle(title)
    end
    panel.title = title

    -- The subtitle (SOP §5): the slot is always filled — one short
    -- line, the addon's one-sentence identity, under the title.
    -- IGOLD's line is its own description's lead: "Your gold, day
    -- by day" (no "WoW Forever" prefix — that is a given for
    -- anyone running the addon).
    local subtitle = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    subtitle:SetPoint("TOP", title, "BOTTOM", 0, -2)
    subtitle:SetText("Saved day by day, per character")
    subtitle:SetTextColor(1, 0.87, 0.60)
    panel.subtitle = subtitle

    local function makePage()
        local page = CreateFrame("Frame", nil, panel)
        page:SetPoint("TOPLEFT", panel, "TOPLEFT", 18, -96)
        page:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -18, 40)
        page:Hide()
        return page
    end
    local whatsNew = makePage()
    local NEWS_W = 506
    local newsScroll = CreateFrame("ScrollFrame", nil, whatsNew)
    newsScroll:SetPoint("TOPLEFT", whatsNew, "TOPLEFT", 2, -2)
    newsScroll:SetPoint("BOTTOMRIGHT", whatsNew, "BOTTOMRIGHT", -16, 2)
    newsScroll:EnableMouse(true)
    newsScroll:EnableMouseWheel(true)
    local newsChild = CreateFrame("Frame", nil, newsScroll)
    newsChild:SetSize(NEWS_W, 1)
    newsScroll:SetScrollChild(newsChild)
    local newsText = newsChild:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    newsText:SetWidth(NEWS_W)
    newsText:SetJustifyH("LEFT")
    newsText:SetTextColor(0.92, 0.90, 0.84)
    newsText:SetPoint("TOPLEFT", newsChild, "TOPLEFT", 0, -6)
    newsText:SetText(IGOLD.WhatsNewText())
    newsChild:SetHeight((newsText:GetStringHeight() or 0) + 12)
    whatsNew.text = newsText
    whatsNew.scroll = newsScroll
    whatsNew.scrollChild = newsChild
    local newsBar = CreateFrame("Slider", nil, whatsNew)
    newsBar:SetOrientation("VERTICAL")
    newsBar:SetWidth(10)
    newsBar:SetPoint("TOPRIGHT", whatsNew, "TOPRIGHT", -2, -2)
    newsBar:SetPoint("BOTTOMRIGHT", whatsNew, "BOTTOMRIGHT", -2, 2)
    newsBar:SetMinMaxValues(0, 0)
    newsBar:SetValueStep(1)
    newsBar:SetValue(0)
    local newsThumb = newsBar:CreateTexture(nil, "OVERLAY")
    newsThumb:SetTexture("Interface\\Buttons\\WHITE8X8")
    newsThumb:SetVertexColor(0.55, 0.48, 0.3)
    newsThumb:SetSize(10, 36)
    newsBar:SetThumbTexture(newsThumb)
    newsBar:EnableMouseWheel(true)
    whatsNew.bar = newsBar
    local newsSyncing = false
    local function syncNewsBar()
        newsSyncing = true
        newsBar:SetValue(newsScroll:GetVerticalScroll() or 0)
        newsSyncing = false
    end
    local function stepNews(delta)
        local range = NewsRange()
        local new = (newsScroll:GetVerticalScroll() or 0) - (delta or 0) * 24
        if new < 0 then new = 0 end
        if new > range then new = range end
        newsScroll:SetVerticalScroll(new)
        syncNewsBar()
    end
    newsScroll:SetScript("OnMouseWheel", function(_, delta)
        stepNews(delta)
        UpdateNewsBar()
    end)
    newsBar:SetScript("OnMouseWheel", function(_, delta) stepNews(delta) end)
    newsBar:SetScript("OnValueChanged", function(_, value)
        if newsSyncing then return end
        newsScroll:SetVerticalScroll(value)
    end)
    -- The range is COMPUTED from the two heights this code owns
    -- (v0.3.14): the client's GetVerticalScrollRange read empty
    -- at every moment that mattered live — first open, tab
    -- switch, the frame after — and only turned real once the
    -- page had actually scrolled, which is why the bar kept
    -- arriving late. The child's height is set by hand above;
    -- the frame's height is anchor geometry. Neither needs the
    -- client's scroll bookkeeping.
    local function NewsRange()
        local childH = newsChild and newsChild:GetHeight() or 0
        local frameH = newsScroll and newsScroll:GetHeight() or 0
        local r = childH - frameH
        if r < 0 then r = 0 end
        return r
    end
    local function UpdateNewsBar()
        local range = NewsRange()
        newsBar:SetMinMaxValues(0, range)
        local v = newsScroll:GetVerticalScroll() or 0
        if v > range then
            newsScroll:SetVerticalScroll(range)
            v = range
        end
        newsSyncing = true
        newsBar:SetValue(v)
        newsSyncing = false
        newsBar:SetShown(range > 0)
    end
    whatsNew.updateBar = UpdateNewsBar
    -- Deferred refresh (v1.0.4): a scroll range read in the same
    -- instant its page is shown can come back empty in the
    -- client, leaving the bar hidden until some later refresh
    -- happens to land. Arming schedules one refresh for the
    -- scroll frame's next OnUpdate — a frame later, when the
    -- geometry is real — and stepping the wheel refreshes too,
    -- so the bar can never stay wrongly hidden while scrolling.
    local newsBarPending = false
    whatsNew.armBarRefresh = function() newsBarPending = true end
    newsScroll:SetScript("OnUpdate", function()
        if newsBarPending then
            newsBarPending = false
            UpdateNewsBar()
        end
    end)
    local function ResetNewsScroll()
        newsScroll:SetVerticalScroll(0)
        newsSyncing = true
        newsBar:SetValue(0)
        newsSyncing = false
    end
    whatsNew.resetScroll = ResetNewsScroll
    UpdateNewsBar()
    panel.whatsNew = whatsNew

    -- The About page (v0.3.10, SOP §§8–9): the master's content as
    -- separate wrapped blocks inside a scroll child — each block
    -- offset by the previous block's measured height plus a real
    -- gap (IRS's spacing pattern), never packed line to line —
    -- with a VISIBLE scrollbar in IRS's pattern (a thin Slider,
    -- muted-gold thumb) that hides itself when the content fits
    -- whole; the wheel wiring stays as well. The bar takes its own
    -- column inside the page's width, so the scroll frame's right
    -- inset grows by the bar's 10 plus a 4 gap and the text
    -- measure narrows from 430 to 416. The scroll resets to its
    -- top on every panel open and every About tab select (SOP
    -- §9): the first thing a player sees is the addon's own name,
    -- never the family list partway down.
    local about = makePage()
    local ABOUT_W = 506
    local scroll = CreateFrame("ScrollFrame", nil, about)
    scroll:SetPoint("TOPLEFT", about, "TOPLEFT", 2, -2)
    scroll:SetPoint("BOTTOMRIGHT", about, "BOTTOMRIGHT", -16, 2)
    scroll:EnableMouse(true)
    scroll:EnableMouseWheel(true)
    local scrollChild = CreateFrame("Frame", nil, scroll)
    scrollChild:SetSize(ABOUT_W, 1)
    scroll:SetScrollChild(scrollChild)

    local blocks = {}
    local blockY = 6
    for _, spec in ipairs(IGOLD.AboutBlocks()) do
        local fs, h
        if spec.copyable then
            -- A copyable address (SOP §9): an EditBox wearing the
            -- fact-line pale gold; a click focuses and highlights
            -- the whole address for copying.
            fs = CreateFrame("EditBox", nil, scrollChild, "BackdropTemplate")
            fs:SetSize(ABOUT_W, 18)
            fs:SetFontObject("GameFontNormal")
            fs:SetTextColor(1, 0.87, 0.60)
            fs:SetAutoFocus(false)
            if fs.SetBackdrop then
                fs:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8",
                    edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
                fs:SetBackdropColor(0.05, 0.04, 0.03, 1)
                fs:SetBackdropBorderColor(0.85, 0.65, 0.25, 1)
            end
            fs:SetText(spec.text)
            local lockedText = spec.text
            fs:SetScript("OnTextChanged", function(self)
                if self:GetText() ~= lockedText then
                    self:SetText(lockedText)
                    self:HighlightText()
                end
            end)
            fs:SetCursorPosition(0)
            fs:SetScript("OnEditFocusGained", function(self)
                self:HighlightText()
            end)
            fs:SetScript("OnMouseUp", function(self)
                self:HighlightText()
            end)
            fs:SetScript("OnEditFocusLost", function(self)
                self:HighlightText(0, 0)
            end)
            fs:SetScript("OnEscapePressed", function(self)
                self:ClearFocus()
            end)
            h = 18
        else
            fs = scrollChild:CreateFontString(nil, "OVERLAY",
                spec.font or "GameFontNormal")
            fs:SetWidth(ABOUT_W)
            fs:SetJustifyH("LEFT")
            fs:SetTextColor(0.92, 0.90, 0.84)
            fs:SetText(spec.text)
            h = fs:GetStringHeight() or 0
        end
        fs:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -blockY)
        blocks[#blocks + 1] =
            { key = spec.key, fs = fs, top = blockY, height = h }
        blockY = blockY + h + 10
    end
    scrollChild:SetHeight(math.max(blockY - 10 + 6, 1))
    about.blocks = blocks
    about.scroll = scroll
    about.scrollChild = scrollChild

    -- The visible scrollbar (IRS's MakeScrollList pattern): a
    -- vertical Slider wearing a WHITE8X8 thumb in muted gold
    -- (0.55, 0.48, 0.3), sized 10×36.
    local bar = CreateFrame("Slider", nil, about)
    bar:SetOrientation("VERTICAL")
    bar:SetWidth(10)
    bar:SetPoint("TOPRIGHT", about, "TOPRIGHT", -2, -2)
    bar:SetPoint("BOTTOMRIGHT", about, "BOTTOMRIGHT", -2, 2)
    bar:SetMinMaxValues(0, 0)
    bar:SetValueStep(1)
    bar:SetValue(0)
    local thumb = bar:CreateTexture(nil, "OVERLAY")
    thumb:SetTexture("Interface\\Buttons\\WHITE8X8")
    thumb:SetVertexColor(0.55, 0.48, 0.3)
    thumb:SetSize(10, 36)
    bar:SetThumbTexture(thumb)
    bar:EnableMouseWheel(true)
    about.bar = bar
    local UpdateAboutBar -- forward: the wheel handler below calls it
    -- The range is COMPUTED from the two heights this code owns
    -- (v0.3.14) — see the What's New note: the client's
    -- GetVerticalScrollRange read empty at every moment that
    -- mattered live and only turned real after a first scroll.
    local function AboutRange()
        local childH = scrollChild and scrollChild:GetHeight() or 0
        local frameH = scroll and scroll:GetHeight() or 0
        local r = childH - frameH
        if r < 0 then r = 0 end
        return r
    end

    local barSyncing = false
    local function syncBarToScroll()
        barSyncing = true
        bar:SetValue(scroll:GetVerticalScroll() or 0)
        barSyncing = false
    end
    local function stepAbout(delta)
        local range = AboutRange()
        local new = (scroll:GetVerticalScroll() or 0) - (delta or 0) * 24
        if new < 0 then new = 0 end
        if new > range then new = range end
        scroll:SetVerticalScroll(new)
        syncBarToScroll()
    end
    scroll:SetScript("OnMouseWheel", function(_, delta)
        stepAbout(delta)
        UpdateAboutBar()
    end)
    bar:SetScript("OnMouseWheel", function(_, delta) stepAbout(delta) end)
    bar:SetScript("OnValueChanged", function(_, value)
        if barSyncing then return end
        scroll:SetVerticalScroll(value)
    end)
    -- The bar's range and visibility follow the scroll range: it
    -- hides itself when the content fits whole (SOP §8).
    UpdateAboutBar = function()
        local range = AboutRange()
        bar:SetMinMaxValues(0, range)
        local v = scroll:GetVerticalScroll() or 0
        if v > range then
            scroll:SetVerticalScroll(range)
            v = range
        end
        barSyncing = true
        bar:SetValue(v)
        barSyncing = false
        bar:SetShown(range > 0)
    end
    about.updateBar = UpdateAboutBar
    -- Deferred refresh (v1.0.4): see the What's New note — one
    -- refresh a frame after the page is shown, plus a refresh on
    -- every wheel step, so the bar appears on first open and can
    -- never stay hidden while the page scrolls.
    local aboutBarPending = false
    about.armBarRefresh = function() aboutBarPending = true end
    scroll:SetScript("OnUpdate", function()
        if aboutBarPending then
            aboutBarPending = false
            UpdateAboutBar()
        end
    end)
    local function ResetAboutScroll()
        scroll:SetVerticalScroll(0)
        barSyncing = true
        bar:SetValue(0)
        barSyncing = false
    end
    about.resetScroll = ResetAboutScroll
    UpdateAboutBar()
    panel.about = about

    -- The Settings page (v1.1.0, Thaxtin's direction 2026-12-22):
    -- ticks for every line the tooltip shows (all on by default),
    -- and the minimap button tick moved here from the tab row,
    -- joined by the gold bar and login reminder ticks. The page
    -- is plain house-kit ticks on the panel surface — no scroll:
    -- the whole list fits the 450 floor.
    local settings = makePage()
    panel.settings = settings

    -- Size the panel to its What's New text (v0.3.4, as settled
    -- 2026-12-19): at a fixed 320 the What's New body outgrew the
    -- page and drew over the footer — a FontString draws past its
    -- frame when the text is taller. What's New must fit whole, so
    -- it alone sets the height, between the plate at the top and
    -- the footer band at the bottom. The pages are anchored
    -- TOPLEFT + BOTTOMRIGHT and the footer is bottom-anchored, so
    -- they ride the new height on their own. The About page no
    -- longer sizes the panel at all — it scrolls (above), whole
    -- at any panel height. (v0.3.10: the bottom band keeps its 40
    -- now that the labelled Close is gone — the SOP names no
    -- page-bottom offset for this shape, and the band clears the
    -- footer exactly as it did.)
    local PANEL_TOP_OFFSET, PANEL_BOTTOM_OFFSET = 96, 40
    local newsHeight = (whatsNew.text.GetStringHeight and whatsNew.text:GetStringHeight()) or 0
    local panelHeight = PANEL_TOP_OFFSET + newsHeight
        + PANEL_BOTTOM_OFFSET + 8
    if panelHeight < 450 then panelHeight = 450 end
    if panelHeight > 560 then panelHeight = 560 end
    panel:SetSize(560, panelHeight)

    -- The footer (SOP §12): the credit plus one "Also:" per other
    -- PUBLISHED addon — name and slash command only, no
    -- descriptions — in the signature dim gold.
    local foot = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    foot:SetPoint("BOTTOM", panel, "BOTTOM", 0, 12)
    foot:SetText("An Ideal addon by Thaxtin — Ideal Gold Overview, Live Display (/igold)")
    foot:SetTextColor(0.62, 0.53, 0.36)
    panel.footer = foot

    -- Tabs in the house kit (v0.3.10, SOP §§7–8): BackdropTemplate
    -- + HouseBackdrop in the kit face (0.23, 0.06, 0.05),
    -- GameFontNormal labels, highlight and pushed textures, 104×24
    -- on a 110 pitch from TOPLEFT (16, -68). Selection is marked
    -- by the PAIR: the gold underline (shown only on the active
    -- tab) AND the label contrast — ShowView sets both.
    local function TabButton(text, x)
        local b = CreateFrame("Button", nil, panel, "BackdropTemplate")
        b:SetSize(104, 24)
        b:SetPoint("TOPLEFT", panel, "TOPLEFT", x, -68)
        HouseBackdrop(b, 0.23, 0.06, 0.05, HOUSE_EDGE)
        HouseHighlight(b)
        HousePushed(b)
        local label = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        label:SetAllPoints(b)
        label:SetText(text)
        label:SetTextColor(1, 0.87, 0.60)
        b:SetFontString(label)
        b.label = label
        local u = b:CreateTexture(nil, "ARTWORK")
        u:SetSize(100, 2)
        u:SetPoint("BOTTOM", b, "BOTTOM", 0, 2)
        u:SetColorTexture(1, 0.82, 0.35, 1)
        u:Hide()
        b.underline = u
        return b
    end
    local whatsNewTab = TabButton("What's New", 16)
    local settingsTab = TabButton("Settings", 126)
    local aboutTab = TabButton("About", 236)

    -- The Settings ticks (v1.1.0): the house tick construction the
    -- minimap tick wore on the tab row — 22×22 kit face, check
    -- mark, small cream label — now a small factory for the whole
    -- page. Ticked always means "shown / on".
    local function MakeTick(x, y, labelText)
        local tick = CreateFrame("Button", nil, settings, "BackdropTemplate")
        HouseBackdrop(tick, 0.23, 0.06, 0.05, HOUSE_EDGE)
        HouseHighlight(tick)
        HousePushed(tick)
        tick:SetSize(22, 22)
        tick:SetPoint("TOPLEFT", settings, "TOPLEFT", x, y)
        local mark = tick:CreateTexture(nil, "OVERLAY")
        mark:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
        mark:SetAllPoints(tick)
        tick.mark = mark
        local label = tick:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        label:SetPoint("LEFT", tick, "RIGHT", 5, 0)
        label:SetText(labelText)
        label:SetTextColor(0.92, 0.90, 0.84)
        tick.label = label
        return tick
    end
    local function SettingsHeading(y, text)
        local h = settings:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        h:SetPoint("TOPLEFT", settings, "TOPLEFT", 2, y)
        h:SetText(text)
        h:SetTextColor(1, 0.82, 0.20)
        return h
    end

    -- Settled order (Thaxtin, 2026-12-22): the three general
    -- ticks first, then the Tooltip section.
    -- The minimap button's hide option (Thaxtin's direction,
    -- 2026-12-19; moved into Settings 2026-12-22): ticked means
    -- the coin shows. It replaces the menu entry that stranded
    -- him (a click hid the coin with its only signpost on the
    -- coin's own tooltip). The panel always opens, so the tick
    -- is always reachable.
    local minimapTick = MakeTick(2, -4, "Minimap button")
    minimapTick:SetScript("OnClick", function()
        IGOLD.ToggleMinimapButton()
    end)
    panel.minimapTick = minimapTick

    -- Show gold bar (settled 2026-12-22, ON by default — we
    -- can't assume anybody runs Titan): the same ui.hidden
    -- store the right-click menus and /igold toggle, so every
    -- path stays in sync — flipping the tick shows or hides
    -- the bar at once, and a menu or slash toggle updates the
    -- tick through ToggleAnchor's refresh.
    local barTick = MakeTick(2, -31, "Show gold bar")
    barTick:SetScript("OnClick", function()
        IGOLD.ToggleAnchor()
    end)
    panel.barTick = barTick

    local factionTick = MakeTick(2, -58, "Show other faction")
    factionTick:SetScript("OnClick", function()
        IGOLD.ToggleOtherFaction()
        panel.refreshSettings()
    end)
    panel.factionTick = factionTick
    panel.tooltipHeading = SettingsHeading(-94, "Tooltip")
    local tooltipNote = settings:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    tooltipNote:SetPoint("TOPLEFT", settings, "TOPLEFT", 2, -114)
    tooltipNote:SetText("Ticked lines show in the tooltip.")
    tooltipNote:SetTextColor(0.92, 0.90, 0.84)
    panel.tooltipNote = tooltipNote

    -- One tick per tooltip row, in tooltip order, down the left
    -- column then the right. All default on (absent key = shown).
    local tooltipTicks = {}
    for i, row in ipairs(IGOLD.TOOLTIP_ROWS) do
        local col = (i > 5) and 268 or 2
        local rowIndex = (i > 5) and (i - 6) or (i - 1)
        local tick = MakeTick(col, -136 - rowIndex * 27, row.label)
        tick.rowKey = row.key
        tick:SetScript("OnClick", function()
            IGOLD.ToggleTooltipRow(row.key)
            panel.refreshSettings()
        end)
        tooltipTicks[row.key] = tick
    end
    panel.tooltipTicks = tooltipTicks
    panel.charactersHeading = SettingsHeading(-272, "Characters")
    local selectedKey, selectedName
    local pickBtn = CreateFrame("Button", nil, settings, "BackdropTemplate")
    HouseBackdrop(pickBtn, 0.23, 0.06, 0.05, HOUSE_EDGE)
    HouseHighlight(pickBtn); HousePushed(pickBtn)
    pickBtn:SetSize(220, 24)
    pickBtn:SetPoint("TOPLEFT", settings, "TOPLEFT", 2, -292)
    local pickLabel = pickBtn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    pickLabel:SetPoint("LEFT", pickBtn, "LEFT", 8, 0)
    pickLabel:SetText("Pick a character")
    pickLabel:SetTextColor(0.92, 0.90, 0.84)
    panel.pickLabel = pickLabel
    local removeBtn = CreateFrame("Button", nil, settings, "BackdropTemplate")
    HouseBackdrop(removeBtn, 0.23, 0.06, 0.05, HOUSE_EDGE)
    HouseHighlight(removeBtn); HousePushed(removeBtn)
    removeBtn:SetSize(90, 24)
    removeBtn:SetPoint("LEFT", pickBtn, "RIGHT", 8, 0)
    local removeLabel = removeBtn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    removeLabel:SetAllPoints(removeBtn)
    removeLabel:SetText("Remove")
    removeLabel:SetTextColor(1, 0.87, 0.60)
    panel.removeBtn = removeBtn
    pickBtn:SetScript("OnClick", function()
        local ddCreateInfo = _G.UIDropDownMenu_CreateInfo
        local ddAddButton = _G.UIDropDownMenu_AddButton
        local ddInitialize = _G.UIDropDownMenu_Initialize
        local ddToggle = _G.ToggleDropDownMenu
        if not (ddCreateInfo and ddAddButton and ddInitialize and ddToggle) then return end
        if not panel.charMenu then
            panel.charMenu = CreateFrame("Frame", "IdealGoldOverviewLiveDisplayCharMenu", UIParent, "UIDropDownMenuTemplate")
            ddInitialize(panel.charMenu, function()
                local list = {}
                if IGOLD.db then
                    for key, rec in pairs(IGOLD.db.characters) do
                        if key ~= IGOLD.GetCharKey() then
                            list[#list + 1] = { key = key, name = tostring(rec.name or key) }
                        end
                    end
                end
                table.sort(list, function(a, b) return a.name < b.name end)
                for _, item in ipairs(list) do
                    local info = ddCreateInfo()
                    info.text = item.name
                    info.notCheckable = true
                    info.func = function()
                        selectedKey, selectedName = item.key, item.name
                        pickLabel:SetText(item.name)
                    end
                    ddAddButton(info)
                end
            end)
        end
        ddToggle(1, nil, panel.charMenu, pickBtn, 0, 0)
    end)
    removeBtn:SetScript("OnClick", function()
        if selectedKey and IGOLD.RemoveCharacter(selectedKey) then
            IGOLD.Print("removed " .. tostring(selectedName) .. " from the character list.")
            selectedKey, selectedName = nil, nil
            pickLabel:SetText("Pick a character")
        end
    end)

    -- Every tick mark reads its store fresh, so the page can
    -- never show a stale state however the change was made.
    local function RefreshSettings()
        local ui = IGOLD.UI()
        for _, row in ipairs(IGOLD.TOOLTIP_ROWS) do
            tooltipTicks[row.key].mark:SetShown(IGOLD.TooltipRowShown(row.key))
        end
        barTick.mark:SetShown(IGOLD.BarShown())
        factionTick.mark:SetShown(IGOLD.ShowOtherFaction())
        minimapTick.mark:SetShown(not (ui and ui.minimapHidden))
    end
    panel.refreshSettings = RefreshSettings
    RefreshSettings()

    panel.whatsNewTab = whatsNewTab
    panel.settingsTab = settingsTab
    panel.aboutTab = aboutTab

    local function ShowView(which)
        local pages = { news = whatsNew, settings = settings, about = about }
        local tabs = { news = whatsNewTab, settings = settingsTab, about = aboutTab }
        for name, page in pairs(pages) do
            if name == which then page:Show() else page:Hide() end
        end
        for name, tab in pairs(tabs) do
            local active = (name == which)
            tab.label:SetTextColor(active and 1 or 0.70, active and 0.87 or 0.64, active and 0.60 or 0.55)
            tab.underline:SetShown(active)
        end
        if which == "about" then ResetAboutScroll() end
        if which == "news" and whatsNew.resetScroll then whatsNew.resetScroll() end
        if which == "settings" then RefreshSettings() end
        -- The incoming page's scrollbar refreshes HERE, on the
        -- switch: a hidden page's scroll range reads empty in the
        -- client, so a bar sized while its page was hidden never
        -- appears (Thaxtin's live catch on the About, 2026-12-19).
        if which == "news" then
            if whatsNew.updateBar then whatsNew.updateBar() end
            if whatsNew.armBarRefresh then whatsNew.armBarRefresh() end
        elseif which == "about" then
            if about.updateBar then about.updateBar() end
            if about.armBarRefresh then about.armBarRefresh() end
        end
        panel.view = which
    end
    panel.ShowView = ShowView
    whatsNewTab:SetScript("OnClick", function() ShowView("news") end)
    settingsTab:SetScript("OnClick", function() ShowView("settings") end)
    aboutTab:SetScript("OnClick", function() ShowView("about") end)

    -- The house X (v0.3.10, SOP §6): the panel's ONLY close — a
    -- 24×24 house-kit button in the top-right corner. The labelled
    -- bottom Close is gone entirely; Esc still closes the panel
    -- via UISpecialFrames.
    local closeX = CreateFrame("Button", nil, panel, "BackdropTemplate")
    closeX:SetSize(24, 24)
    closeX:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -6, -6)
    HouseBackdrop(closeX, 0.23, 0.06, 0.05, HOUSE_EDGE)
    HouseHighlight(closeX)
    HousePushed(closeX)
    local xLabel = closeX:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    xLabel:SetAllPoints(closeX)
    xLabel:SetText("X")
    xLabel:SetTextColor(1, 0.87, 0.60)
    closeX:SetFontString(xLabel)
    closeX:SetScript("OnClick", function() panel:Hide() end)
    panel.closeX = closeX

    ShowView("news")
    panel:Hide()
    IGOLD.panel = panel
    return panel
end

-- Every open lands on What's New (the family default), with the
-- About scroll reset to its top (SOP §9) so the page always opens
-- at its own name, whenever it is next visited.
-- The panel toggle (v0.3.14, Thaxtin's direction, family
-- consistency): every surface that opens the panel — the bar,
-- the coin, the Titan button, /igold button — also closes it.
-- IGOLD's buttons run the same click map as the rest of the
-- family; an open-only click was the odd one out.
function IGOLD.TogglePanel()
    if IGOLD.panel and IGOLD.panel:IsShown() then
        IGOLD.panel:Hide()
    else
        IGOLD.ShowPanel()
    end
end

function IGOLD.ShowPanel()
    local panel = IGOLD.CreatePanel()
    panel.ShowView("news")
    if panel.about and panel.about.resetScroll then
        panel.about.resetScroll()
    end
    if panel.whatsNew and panel.whatsNew.resetScroll then
        panel.whatsNew.resetScroll()
    end
    if panel.whatsNew and panel.whatsNew.updateBar then
        panel.whatsNew.updateBar()
    end
    if panel.about and panel.about.updateBar then
        panel.about.updateBar()
    end
    if panel.refreshSettings then panel.refreshSettings() end
    if panel.whatsNew and panel.whatsNew.armBarRefresh then
        panel.whatsNew.armBarRefresh()
    end
    if panel.about and panel.about.armBarRefresh then
        panel.about.armBarRefresh()
    end
    panel:Show()
end

function IGOLD.OnLogin()
    local record = IGOLD.GetRecord(true)
    local balance = IGOLD.PlainValue(GetMoney(), "GetMoney")
    -- Re-seed: whatever the balance is now is the baseline, never a delta.
    -- A secret balance leaves lastGold unseeded (nil); the first plain
    -- money event then seeds it, exactly like the never-seeded path in
    -- the funnel — and the record keeps its last known balance.
    IGOLD.lastGold = balance
    -- Session clock starts here (S1); the net starts clean each login.
    IGOLD.sessionNet = 0
    IGOLD.sessionStart = (type(GetTime) == "function" and GetTime()) or nil
    if record and balance ~= nil then
        record.lastBalance = balance
        IGOLD.EnsureDayStart(record, balance)
    end
    IGOLD.CreateAnchor()
    IGOLD.CreateMinimapButton()
    -- The Titan piece registers the feed when Titan Panel is present;
    -- with no Titan it registers nothing and the bar stands alone.
    if IGOLD.RegisterTitanFeed then IGOLD.RegisterTitanFeed() end
    IGOLD.UpdateText()
    -- Nothing prints at login (Thaxtin, 2026-12-24: login
    -- reminder removed, not necessary).
end

-- ---------------------------------------------------------------------------
-- Slash command: /igold on its own hides or unhides the standalone
-- bar — the toggle that works from every state, hidden included, and
-- since v0.3.7 the bar's only toggle besides the Titan button's;
-- /igold reset re-centres the bar; /igold button opens the panel
-- (Settings lives there); /igold help prints the about line.
-- ---------------------------------------------------------------------------
SLASH_IGOLD1 = "/igold"
if type(SlashCmdList) == "table" then
    SlashCmdList["IGOLD"] = function(msg)
        local arg = (type(msg) == "string" and msg:lower():match("^%s*(.-)%s*$")) or ""
        if arg == "help" then
            local record = IGOLD.GetRecord(false)
            IGOLD.Print(DisplayVersion() ..
                " — today's net: " .. IGOLD.FormatMoney(IGOLD.TodayNet(record)) ..
                ". /igold hides or unhides the gold bar; settings are in the panel.")
            IGOLD.Print("/igold reset puts the gold bar back in the centre of the screen.")
            IGOLD.Print("/igold button opens the panel — the Settings tab is there.")
        elseif arg == "reset" then
            IGOLD.ResetAnchor()
        elseif arg == "button" then
            -- Not a toggle (v1.0.2): hiding and unhiding happen
            -- at the Settings tick only (the family rule). The
            -- command opens the panel, where Settings is.
            IGOLD.TogglePanel()
        else
            IGOLD.ToggleAnchorNoted()
        end
    end
end

-- ---------------------------------------------------------------------------
-- Events: one frame, four events, nothing else. PLAYER_ENTERING_WORLD
-- is the S5 re-assert: it re-sets the bar text through the same single
-- UpdateText, after Titan has subscribed to the feed, so a /reload can
-- never leave the bar stranded on a stale reading. It is also where
-- the Titan piece gets its entering-world hook (the plugin-list name
-- fix) when that piece is loaded.
-- ---------------------------------------------------------------------------
local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("PLAYER_MONEY")
frame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and arg1 == ADDON_NAME then
        IGOLD.InitDB()
    elseif event == "PLAYER_LOGIN" then
        IGOLD.OnLogin()
    elseif event == "PLAYER_ENTERING_WORLD" then
        IGOLD.UpdateText()
        if IGOLD.TitanEnteringWorld then IGOLD.TitanEnteringWorld() end
    elseif event == "PLAYER_MONEY" then
        IGOLD.OnMoneyChanged()
    end
end)
IGOLD.frame = frame
