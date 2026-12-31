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
IGOLD.VERSION = "1.1.5-T" -- must match the .toc Version; display reads the .toc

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

-- Coin icons (Thaxtin 2026-12-30, all-or-nothing consistency):
-- wherever money shows — bar, Titan feed, tooltip, panel — the
-- numbers start white (or the net's green/red) and gold/silver/
-- copper coin icons replace the coloured g/s/c letters.
-- Copied: PrettyTooltip Panel/Layout.lua:99 COIN escape
-- "|TInterface\\MoneyFrame\\UI-%sIcon:0:0:2:0|t" (0:0 = font
-- height), its formatMoney parts shape; peers ElvUI/Naowh use
-- C_CurrencyInfo.GetCoinTextureString for the same textures.
-- Own parts keep sign/full-zero/net colours GetCoinTextureString
-- cannot carry. FormatMoney stays plain for chat, checks, and
-- Show Colored Text off.
local COIN_ICON = {
    g = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t",
    s = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t",
    c = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t",
}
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
        parts[#parts + 1] = "|c" .. base .. n .. "|r" ..
            COIN_ICON[letter]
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
-- positive, red when negative, white at zero; coin icons follow.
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

-- Bar display ticks (v1.1.5-T menu fix, SOP section 28; copied
-- construction: IMOB Bar.lua AddBarDisplayEntries / RefreshBarText
-- barShowIcon/barShowLabel/barShowColored stores): the standalone
-- bar's own Plugin display block. Absent key = shown, so existing
-- SavedVariables need no migration. Label text is the addon
-- short name IGOLD (family standard, Thaxtin 2026-12-30),
-- mirroring Titan; Show Label Text governs that label and
-- Show Colored Text on = coin icons, off = plain g/s/c letters.
function IGOLD.BarDisplayShown(key)
    local ui = IGOLD.db and IGOLD.db.ui
    if type(ui) == "table" then return ui[key] ~= false end
    return true
end

function IGOLD.ToggleBarDisplay(key)
    local ui = IGOLD.UI()
    if not ui then return end
    ui[key] = not IGOLD.BarDisplayShown(key)
    IGOLD.RefreshAnchor()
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
    if not IGOLD.BarDisplayShown("barShowColored") then
        text = (balance == 0) and "0g 0s 0c"
            or IGOLD.FormatMoney(balance)
    elseif balance == 0 then
        text = ColouredMoney(0, "ffffffff", true)
    else
        text = IGOLD.FormatMoneyColoured(balance)
    end
    if IGOLD.BarDisplayShown("barShowLabel") then
        local label = IGOLD.VERSION:find("-T", 1, true)
            and "IGOLD |cffff2020T|r" or "IGOLD"
        text = label .. " " .. text
    end
    local ui = IGOLD.db and IGOLD.db.ui
    if type(ui) == "table" and not ui.moved then
        text = text .. "  Left click and hold to move"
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
    -- SOP section 29: tooltips stay hovered, ClearLines first
    -- (Titan re-hover must not append a second copy).
    if tooltip.ClearLines then tooltip:ClearLines() end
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
    tooltip:AddLine("|cffffd200Today counts from first sight each day.|r")
    if showControls then
        tooltip:AddLine("|cffb3b3b3Left click: toggle panel|r")
        tooltip:AddLine("|cffb3b3b3Left click and hold: drag|r")
        tooltip:AddLine("|cffb3b3b3Right click: Options|r")
        tooltip:AddLine("|cffb3b3b3Drag left end: move strip|r")
        tooltip:AddLine("|cffb3b3b3Drag a bar away: break loose|r")
    end
end

-- /igold reset (v0.3.4): the bar goes back to the centre of the
-- screen. The saved position and the moved flag are cleared — the
-- first-run hint returns with them, honestly — and the hidden
-- state is NOT touched: a hidden bar stays hidden, it just lives
-- at the centre now.
function IGOLD.ResetAnchor()
    if IGOLD.InCombat and IGOLD.InCombat() then return end
    local ui = IGOLD.UI()
    if IGOLD.DetachSnapBar then IGOLD.DetachSnapBar() end
    if ui then
        ui.point = nil
        ui.moved = nil
        ui.snap = { loose = true, arranged = true }
    end
    if IGOLD.anchor then
        IGOLD.anchor:ClearAllPoints()
        IGOLD.anchor:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    end
    IGOLD.RefreshAnchor()
    IGOLD.Print("the gold bar is back in the centre of the screen.")
end

-- ---------------------------------------------------------------------------
-- The standalone bar (the anchor) — v0.3.0. A small frame showing the
-- current character's gold beside a coin icon (S69), sized to
-- exactly fit coin + text. Locked by
-- default: plain clicks never move it; plain left-click drag moves it.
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
    -- Show Icon (IMOB RefreshBarText shape): hiding the coin
    -- re-anchors the text to the bar's left pad and the bar
    -- shrinks by icon + gap, so the strip seam stays flush.
    local showIcon = IGOLD.BarDisplayShown("barShowIcon")
    if bar.icon then
        if showIcon then bar.icon:Show() else bar.icon:Hide() end
    end
    if bar.text.ClearAllPoints then bar.text:ClearAllPoints() end
    if showIcon and bar.icon then
        bar.text:SetPoint("LEFT", bar.icon, "RIGHT", ANCHOR_ICON_GAP, 0)
    else
        bar.text:SetPoint("LEFT", bar, "LEFT", ANCHOR_PAD / 2, 0)
    end
    if bar.text.SetTextColor then
        if IGOLD.BarDisplayShown("barShowColored") then
            bar.text:SetTextColor(0.92, 0.90, 0.84)
        else
            bar.text:SetTextColor(1, 1, 1)
        end
    end
    local width = (bar.text.GetStringWidth and bar.text:GetStringWidth()) or 0
    local iconRoom = showIcon and (ANCHOR_ICON_SIZE + ANCHOR_ICON_GAP) or 0
    bar:SetSize(width + ANCHOR_PAD + iconRoom, ANCHOR_HEIGHT)
    if IGOLD.BarShown() then bar:Show() else bar:Hide() end
    if IGOLD.SnapLayout then IGOLD.SnapLayout() end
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
    local titan = IGOLD.TitanPresent and IGOLD.TitanPresent()
    if IGOLD.BarShown() and not titan then
        -- No Titan: BarShown auto-shows over a saved hide
        -- (S78), so a plain hidden flip alone reads as a
        -- dead Show bar / Hide menu item — the bar stays
        -- up and the tick stays ticked. An explicit hide
        -- here wins for the session on the first click.
        ui.hidden = true
        IGOLD.barOverride = true
    elseif IGOLD.BarShown() and ui.hidden then
        IGOLD.barOverride = true
    else
        ui.hidden = not ui.hidden
        IGOLD.barOverride = nil
    end
    IGOLD.RefreshAnchor()
    -- Keep the Settings "Show bar" tick in sync when the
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

-- Menu Hide (v1.1.5-T, IMOB AddBarDisplayEntries Hide): unticks
-- Show bar. Idempotent, unlike a plain toggle: this menu also
-- opens from the coin and broker button while the bar is already
-- hidden, and Hide there must never bring the bar back.
function IGOLD.HideAnchor()
    if IGOLD.BarShown() then IGOLD.ToggleAnchor() end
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
-- One options menu, three anchors (S72): coin, bar, broker.
-- SOP default tick lines (Thaxtin 2026-12-30): Blizzard
-- UIDropDownMenu stock tick lines, NOT IGROW boxed/gold-dot
-- dress (IGROW exception only). Copied: IMOB
-- IdealMonsterObservationBank.lua ToggleMenu/WatchMenu/
-- DressMenuBackdrop/HideHoverTooltips (itself IDATA
-- Broker.lua), adapted names only. IGROW behaviour: menu
-- stays while mouse over menu/anchor, no timeout, closes
-- mouse gone -- watcher stops Blizzard counting each tick.
-- Tooltip hides under menu: opening suppresses hover
-- tooltips until menu closes / next OnEnter.
local tooltipSuppressed = false
local function HideHoverTooltips()
    tooltipSuppressed = true
    for _, name in ipairs({ "TitanPanelTooltip", "GameTooltip" }) do
        local tip = _G[name]
        if tip and type(tip.Hide) == "function" then pcall(tip.Hide, tip) end
    end
end
IGOLD.HideHoverTooltips = HideHoverTooltips
-- Hover tooltip that stays (Thaxtin live 2026-12-30: bar
-- tooltip timed out while hovered). Copied: IMOB
-- IdealMonsterObservationBank.lua HoverTooltip 3449-3520
-- (IDATA Core.lua D.HoverTooltip same shape). Root: a
-- plain OnEnter SetOwner/Show is faded/hidden by the
-- client's own GameTooltip timer; nothing re-showed it.
-- The watcher re-shows while the frame is hovered and
-- the tooltip is ours, restores alpha, re-seats when
-- owner was cleared, and leaves only on real mouse-off.
local function HoverTooltip(frame, anchor, build)
    local hovered, acc = false, 0
    local watcher = CreateFrame("Frame")
    watcher:Hide()
    local function owner()
        if not GameTooltip or not GameTooltip.GetOwner then
            return nil
        end
        local ok, o = pcall(GameTooltip.GetOwner, GameTooltip)
        return ok and o or nil
    end
    local function show()
        if not GameTooltip then return end
        GameTooltip:SetOwner(frame, anchor)
        if type(GameTooltip.ClearLines) == "function" then
            GameTooltip:ClearLines()
        end
        build(GameTooltip)
        if GameTooltip.SetAlpha then
            GameTooltip:SetAlpha(1)
        end
        GameTooltip:Show()
    end
    local function leave()
        hovered = false
        watcher:Hide()
        if GameTooltip and owner() == frame then
            GameTooltip:Hide()
        end
    end
    watcher:SetScript("OnUpdate", function(_, elapsed)
        if not hovered then watcher:Hide() return end
        acc = acc + (elapsed or 0)
        if acc < 0.2 then return end
        acc = 0
        if tooltipSuppressed then return end
        if frame.IsMouseOver then
            local ok, over = pcall(frame.IsMouseOver, frame)
            if ok and over == false
                and not (issecretvalue and issecretvalue(over)) then
                leave()
                return
            end
        end
        local o = owner()
        if o == frame then
            local shown = GameTooltip.IsShown
                and GameTooltip:IsShown()
            local alpha = GameTooltip.GetAlpha
                and GameTooltip:GetAlpha() or 1
            if not shown or (type(alpha) == "number"
                    and alpha < 0.99) then
                if GameTooltip.SetAlpha then
                    GameTooltip:SetAlpha(1)
                end
                GameTooltip:Show()
            end
        elseif o == nil then
            show()
        end
    end)
    frame:SetScript("OnEnter", function()
        hovered = true
        tooltipSuppressed = false
        acc = 0
        show()
        watcher:Show()
    end)
    frame:SetScript("OnLeave", leave)
    return watcher
end
IGOLD.HoverTooltip = HoverTooltip
function IGOLD.TooltipSuppressed() return tooltipSuppressed end
function IGOLD.ClearTooltipSuppression() tooltipSuppressed = false end
local dropdown, menuWatcher, menuAnchor
local DressMenuBackdrop
local function HideMenu()
    if type(_G.CloseDropDownMenus) == "function" then
        pcall(_G.CloseDropDownMenus)
    elseif type(_G.HideDropDownMenu) == "function" then
        pcall(_G.HideDropDownMenu, 1)
    end
    tooltipSuppressed = false
end
IGOLD.HideFamilyMenu = HideMenu
local function MouseOver(frame)
    if not frame or type(frame.IsMouseOver) ~= "function" then return nil end
    local ok, over = pcall(frame.IsMouseOver, frame)
    if ok and type(over) == "boolean" then return over end
    return nil
end
local function StopMenuCounting(list)
    if type(_G.UIDropDownMenu_StopCounting) == "function" then
        pcall(_G.UIDropDownMenu_StopCounting, list)
    end
    list.isCounting = nil
    list.showTimer = nil
end
local function WatchMenu(anchor)
    menuAnchor = anchor
    if not menuWatcher then
        menuWatcher = CreateFrame("Frame")
        IGOLD._menuWatcher = menuWatcher
        local acc = 0
        menuWatcher:SetScript("OnUpdate", function(self, elapsed)
            acc = acc + (elapsed or 0)
            if acc < 0.1 then return end
            acc = 0
            local anyShown, anyOver = false, false
            for level = 1, 3 do
                local list = _G["DropDownList" .. level]
                if list and list.IsShown and list:IsShown() then
                    anyShown = true
                    StopMenuCounting(list)
                    if MouseOver(list) ~= false then anyOver = true end
                    if list.SetAlpha then list:SetAlpha(1) end
                end
            end
            if not anyShown then
                self:Hide()
                tooltipSuppressed = false
                return
            end
            DressMenuBackdrop()
            if not anyOver and MouseOver(menuAnchor) == false then
                self:Hide()
                HideMenu()
            end
        end)
    end
    menuWatcher:Show()
end
DressMenuBackdrop = function()
    for level = 1, 3 do
        local list = _G["DropDownList" .. level]
        local bg = list and list.MenuBackdrop
        if bg and bg.SetBackdropColor then
            if not list._igoldBackdropOrig then
                list._igoldBackdropOrig = { bg:GetBackdropColor() }
                list:HookScript("OnHide", function(self)
                    local o = self._igoldBackdropOrig
                    if o and bg.SetBackdropColor then
                        bg:SetBackdropColor(o[1], o[2], o[3], o[4])
                    end
                end)
            end
            bg:SetBackdropColor(0.04, 0.04, 0.04, 0.97)
        end
    end
end
local function ShowFamilyMenu(entries, anchor)
    -- Name kept for callers; renderer is stock dropdown.
    HideHoverTooltips()
    IGOLD._menuEntries = entries
    local ddInitialize = _G.UIDropDownMenu_Initialize
    local ddCreateInfo = _G.UIDropDownMenu_CreateInfo
    local ddAddButton = _G.UIDropDownMenu_AddButton
    local ddToggle = _G.ToggleDropDownMenu
    if not (ddInitialize and ddCreateInfo and ddAddButton and ddToggle) then
        tooltipSuppressed = false
        return false
    end
    if not dropdown then
        dropdown = CreateFrame("Frame",
            "IdealGoldOverviewLiveDisplayMenu", UIParent,
            "UIDropDownMenuTemplate")
        coinMenu = dropdown
        IGOLD.coinMenu = dropdown
    end
    ddInitialize(dropdown, function(_, level)
        if level ~= 1 then return end
        for _, entry in ipairs(entries) do
            local info = ddCreateInfo()
            info.text = entry.text
            info.checked = entry.checked
            info.isTitle = entry.isTitle or nil
            info.disabled = entry.isSeparator or entry.disabled or nil
            info.notCheckable = entry.notCheckable or nil
            info.isNotRadio = true
            info.keepShownOnClick =
                (entry.keepShownOnClick or not entry.notCheckable) or nil
            local e = entry
            info.func = function() if e.func then e.func() end end
            ddAddButton(info, level)
        end
    end, "MENU")
    ddToggle(1, nil, dropdown, anchor, 0, 0)
    if _G.DropDownList1 then StopMenuCounting(_G.DropDownList1) end
    DressMenuBackdrop()
    WatchMenu(anchor)
    return true
end
IGOLD.ShowFamilyMenu = ShowFamilyMenu

function IGOLD.ToggleOptionsMenu(btn)
    if not btn then return end
    -- Title, what-show ticks, core ticks, Plugin display
    -- block (SOP section 28; IMOB/IGROW order). Entries
    -- built fresh at open so checked reads live stores.
    local MENU_CREAM = "|cffebe6d6"
    local entries = {}
    local function add(info) entries[#entries + 1] = info end
    add({ text = IGOLD.NAME, isTitle = true, notCheckable = true })
    local function tick(label, checked, func)
        add({ text = MENU_CREAM .. label .. "|r",
            checked = checked, func = func })
    end
    local function refreshSettings()
        if IGOLD.panel and IGOLD.panel.refreshSettings then
            IGOLD.panel.refreshSettings()
        end
    end
    for _, row in ipairs(IGOLD.TOOLTIP_ROWS) do
        local key = row.key
        tick("Tooltip: " .. row.label, IGOLD.TooltipRowShown(key),
            function()
                IGOLD.ToggleTooltipRow(key)
                refreshSettings()
            end)
    end
    tick("Show bar", IGOLD.BarShown(),
        function() IGOLD.ToggleAnchor() end)
    tick("Snap to other Ideal bars", IGOLD.SnapEnabled(),
        function() IGOLD.ToggleSnap() end)
    tick("Lock bar", IGOLD.BarLocked(),
        function() IGOLD.ToggleBarLock() end)
    add({ text = "", disabled = true, notCheckable = true,
        isSeparator = true })
    tick("Show Icon", IGOLD.BarDisplayShown("barShowIcon"),
        function() IGOLD.ToggleBarDisplay("barShowIcon") end)
    tick("Show Label Text", IGOLD.BarDisplayShown("barShowLabel"),
        function() IGOLD.ToggleBarDisplay("barShowLabel") end)
    tick("Show Colored Text", IGOLD.BarDisplayShown("barShowColored"),
        function() IGOLD.ToggleBarDisplay("barShowColored") end)
    add({ text = MENU_CREAM .. "Hide|r", notCheckable = true,
        func = function() IGOLD.HideAnchor() end })
    IGOLD._menuEntries = entries
    ShowFamilyMenu(entries, btn)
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
    if IGOLD.VERSION:find("-T", 1, true) then
        local badge = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        badge:SetPoint("TOPRIGHT", btn, "TOPRIGHT", 2, 2)
        badge:SetText("|cffff2020T|r")
        btn.testBadge = badge
    end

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
    IGOLD.HoverTooltip(btn, "ANCHOR_LEFT", function(tooltip)
        IGOLD.BuildTooltip(tooltip, false)
        tooltip:AddLine("|cffb3b3b3Left click: toggle panel|r")
        tooltip:AddLine("|cffb3b3b3Left click and hold: drag|r")
        tooltip:AddLine("|cffb3b3b3Right click: Options|r")
    end)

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
    if bar.ClearAllPoints then bar:ClearAllPoints() end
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

-- ---------------------------------------------------------------------------
-- Bar snap strip (v1.1.5-T, SOP section 28, Thaxtin 2026-12-30):
-- standalone Ideal bars snap end to end into one strip.
-- Copied: CURRENT IDATA redesign verbatim in mechanism --
-- Logic.lua constants/hysteresis 2630-2656, BarSnapSide
-- approach gate 2741, BarStripChains 2823,
-- BarStripCanonicalize 2864, BarStripVisible/Detach/
-- Insert/AppendEnd 2962-3012, BarDragDecision
-- any-piece drag decision 3052 (plain-drag break,
-- Thaxtin simpler 2026-12-30: no Alt modifier),
-- BarStripDropSeat 3113,
-- BarSeatGate 3153; Bar.lua Registry dedupe 57, EntrySnapOn 108,
-- Nodes canonicalize/snap-off detach 142,
-- PlaceFlushLeftOf 272, DependsOn/PinIfCycle 285,
-- ApplyBarLayering 334, LayoutStrip two-pass 364,
-- DragStart/Update/Stop 644-841 (any-piece plain
-- drag), SeatOwn(gate) 859,
-- watcher knownIds/peer-drag defer 934-986,
-- ApplyBarSnap 995; ELECTED OWNER + Lock bar (Option B):
-- Logic.lua BarStripOwnerId/BarIsStripOwner 3066-3095,
-- Bar.lua owner-only LayoutStrip 411, RequestLayout 475,
-- DragStart lock gate 646, entry seat/layout callbacks
-- 988, manager watcher 1034-1112, Lock bar menu model
-- Logic.lua 2566, Settings Panel.lua 724, one write
-- path Core.lua SetBarLocked 343. Adapted only: IGOLD
-- names, saved state in ui.snap/ui.snapEnabled/
-- ui.barScale/ui.barLocked, snap-off neighbours never
-- seated onto. First bar to register is elected owner
-- and sole layout writer; others only request layout
-- (owner entry.layout); takeover is registry order.
-- Chain links live ONLY in frame.stripAnchor/stripSide;
-- never link fields on shared entries.
-- ---------------------------------------------------------------------------
local BAR_SNAP_EDGE = 24
local BAR_SNAP_ALIGN = 48
local BAR_BREAK_DIST = 40
local BAR_REJOIN_DIST = 24
local BAR_BASE_LEVEL = 10
local BAR_DRAG_RAISE = 100
local function ClampBarScale(v)
    if type(v) ~= "number" or v ~= v then return 1 end
    if v < 0.6 then return 0.6 end
    if v > 1.6 then return 1.6 end
    return v
end
-- Side of `other` a dropped bar rect snapped against,
-- LEFT/RIGHT only (end to end), flush seam. Rects are
-- { left, right, bottom, top } (frame GetRect order).
-- Copied scoring: SnapSide above, sides restricted.
local function BarSnapSide(rect, other, edge, align)
  edge = edge or BAR_SNAP_EDGE
  align = align or BAR_SNAP_ALIGN
  if type(rect) ~= "table" or type(other) ~= "table" then
    return nil
  end
  for i = 1, 4 do
    if type(rect[i]) ~= "number"
      or type(other[i]) ~= "number" then
      return nil
    end
  end
  local crossV = math.min(math.abs(rect[3] - other[3]),
    math.abs(rect[4] - other[4]))
  if crossV > align then return nil end
  -- Approach side gates the candidate: a piece coming
  -- from the left can only seat LEFT, from the right
  -- only RIGHT. Ungated, a piece overlapping a narrow
  -- bar from the left scores its right edge against
  -- the bar's right edge and seats INSIDE the strip
  -- instead of on its left end -- left snap read hard
  -- live while right snap worked (Thaxtin 2026-12-30).
  local centre = (rect[1] + rect[2]) / 2
  local otherCentre = (other[1] + other[2]) / 2
  local candidates = {}
  if centre >= otherCentre then
    candidates[#candidates + 1] = { side = "RIGHT",
      edge = math.abs(rect[1] - other[2]) }
  end
  if centre <= otherCentre then
    candidates[#candidates + 1] = { side = "LEFT",
      edge = math.abs(rect[2] - other[1]) }
  end
  local best, bestScore = nil, nil
  for _, c in ipairs(candidates) do
    if c.edge <= edge then
      local score = c.edge + crossV
      if bestScore == nil or score < bestScore then
        best, bestScore = c.side, score
      end
    end
  end
  return best
end
-- Nearest bar snap among registry others ({ id =, rect = });
-- returns id, side, score or nil. Copied: D.BestSnap
-- nearest-scored shape, LEFT/RIGHT only.
local function BestBarSnap(rect, others)
  local bestId, bestSide, bestScore = nil, nil, nil
  for _, other in ipairs(others or {}) do
    local side = BarSnapSide(rect, other.rect)
    if side then
      local o = other.rect
      local crossV = math.min(math.abs(rect[3] - o[3]),
        math.abs(rect[4] - o[4]))
      local edge = side == "RIGHT"
        and math.abs(rect[1] - o[2])
        or math.abs(rect[2] - o[1])
      local score = edge + crossV
      if bestScore == nil or score < bestScore then
        bestId, bestSide, bestScore = other.id, side, score
      end
    end
  end
  return bestId, bestSide, bestScore
end

-- Strip chain model (pure): nodes is an array of
-- { id =, shown =, prev = id|nil, next = id|nil } in
-- registry order. A strip is one chain; a loose bar is a
-- chain of one. Hidden pieces keep their slot in the
-- chain: the visible list closes the gap, and reshowing
-- slots the piece back where it was.
local function BarNode(nodes, id)
  for _, n in ipairs(nodes or {}) do
    if n.id == id then return n end
  end
  return nil
end
-- All chains, each an ordered id list (hidden included).
-- Registry order breaks ties; cycles and dangling links
-- can never loop or drop a bar.
local function BarStripChains(nodes)
  nodes = type(nodes) == "table" and nodes or {}
  local seen, chains = {}, {}
  local function walk(start)
    local chain, node = {}, start
    while node and not seen[node.id] do
      seen[node.id] = true
      chain[#chain + 1] = node.id
      node = node.next and BarNode(nodes, node.next) or nil
    end
    if #chain > 0 then chains[#chains + 1] = chain end
  end
  for _, n in ipairs(nodes) do
    if not n.prev or not BarNode(nodes, n.prev) then
      walk(n)
    end
  end
  for _, n in ipairs(nodes) do
    if not seen[n.id] then walk(n) end
  end
  return chains
end
-- Heal conflicting chain claims into one consistent
-- chain per connected strip. Peer bars seat themselves
-- by writing only their own stripAnchor (IDLE
-- AnchorToStrip shape): two pieces can claim the same
-- prev, a LEFT claim can contradict a prev claim, or
-- claims can cycle. Derived naively, the extra piece
-- orphans into its own chain -- LayoutStrip never
-- anchors it, ChainOf calls it loose/head, and the
-- strip falls apart on drag (Thaxtin live 2026-12-30,
-- despite the head handle). A conflicted component is
-- re-ordered by physical left (node.left, registry
-- order breaking ties) -- the strip the player sees --
-- and relinked prev/next consistently. A consistent
-- chain is never touched, so a normal drag/rearrange
-- cannot be re-ordered under the cursor.
-- Copied: none -- new, peer-checked IDLE AnchorToStrip
-- (own-anchor-only writes), ITIME Surfaces.lua and
-- IMOB/IOPEN Bar.lua Nodes derivation (same conflict
-- hole in every copy).
local function BarStripCanonicalize(nodes)
  nodes = type(nodes) == "table" and nodes or {}
  local byId = {}
  for i, n in ipairs(nodes) do
    n.index = n.index or i
    byId[n.id] = n
  end
  -- Undirected adjacency from every claim, plus the
  -- conflict census: duplicate prev/next claimants or
  -- a prev/next pair that does not answer each other.
  local adj, conflict = {}, {}
  local function link(a, b)
    if not byId[a] or not byId[b] or a == b then
      return
    end
    adj[a] = adj[a] or {}
    adj[b] = adj[b] or {}
    adj[a][b] = true
    adj[b][a] = true
  end
  local prevClaims, nextClaims = {}, {}
  for _, n in ipairs(nodes) do
    if n.prev and byId[n.prev] then
      link(n.id, n.prev)
      prevClaims[n.prev] = (prevClaims[n.prev] or 0) + 1
      if byId[n.prev].next ~= n.id then
        conflict[n.id] = true
        conflict[n.prev] = true
      end
    end
    if n.next and byId[n.next] then
      link(n.id, n.next)
      nextClaims[n.next] = (nextClaims[n.next] or 0) + 1
      if byId[n.next].prev ~= n.id then
        conflict[n.id] = true
        conflict[n.next] = true
      end
    end
  end
  for id, c in pairs(prevClaims) do
    if c > 1 then conflict[id] = true end
  end
  for id, c in pairs(nextClaims) do
    if c > 1 then conflict[id] = true end
  end
  local seen = {}
  for _, start in ipairs(nodes) do
    if not seen[start.id] and adj[start.id] then
      local comp, stack = {}, { start.id }
      seen[start.id] = true
      local bad = false
      while #stack > 0 do
        local id = table.remove(stack)
        comp[#comp + 1] = byId[id]
        if conflict[id] then bad = true end
        for nb in pairs(adj[id] or {}) do
          if not seen[nb] then
            seen[nb] = true
            stack[#stack + 1] = nb
          end
        end
      end
      -- A claim cycle answers itself pairwise, so no
      -- conflict above fires; it shows as at least as
      -- many undirected edges as pieces.
      local edges = 0
      for _, n in ipairs(comp) do
        for _ in pairs(adj[n.id] or {}) do
          edges = edges + 1
        end
      end
      if edges / 2 >= #comp then bad = true end
      if bad and #comp > 1 then
        table.sort(comp, function(a, b)
          local la = type(a.left) == "number"
            and a.left or nil
          local lb = type(b.left) == "number"
            and b.left or nil
          if la and lb and la ~= lb then
            return la < lb
          end
          if la and not lb then return true end
          if lb and not la then return false end
          return (a.index or 0) < (b.index or 0)
        end)
        for i, n in ipairs(comp) do
          n.prev = comp[i - 1] and comp[i - 1].id
            or nil
          n.next = comp[i + 1] and comp[i + 1].id
            or nil
        end
      end
    end
  end
  return nodes
end
-- Visible ids of one chain, in order: hiding a middle
-- piece closes the gap in this list.
local function BarStripVisible(nodes, chain)
  local out = {}
  for _, id in ipairs(chain or {}) do
    local n = BarNode(nodes, id)
    if n and n.shown ~= false then out[#out + 1] = id end
  end
  return out
end
-- Detach a piece: its neighbours link to each other (gap
-- closes), the piece stands loose. Returns true if the
-- piece was in a chain.
local function BarStripDetach(nodes, id)
  local node = BarNode(nodes, id)
  if not node then return false end
  local was = node.prev ~= nil or node.next ~= nil
  local prev = node.prev and BarNode(nodes, node.prev)
  local nxt = node.next and BarNode(nodes, node.next)
  if prev then prev.next = node.next end
  if nxt then nxt.prev = node.prev end
  node.prev, node.next = nil, nil
  return was
end
-- Insert a piece beside a target: side "RIGHT" seats it
-- on the target's right, "LEFT" on its left, relinking
-- the chain (rearrange / snap-on / slot-back all land
-- here). The piece's old neighbours close their gap.
local function BarStripInsert(nodes, id, targetId, side)
  if id == targetId then return false end
  local node = BarNode(nodes, id)
  local target = BarNode(nodes, targetId)
  if not node or not target then return false end
  if side ~= "LEFT" and side ~= "RIGHT" then return false end
  BarStripDetach(nodes, id)
  if side == "RIGHT" then
    local nxt = target.next and BarNode(nodes, target.next)
    node.prev, node.next = targetId, target.next
    target.next = id
    if nxt then nxt.prev = id end
  else
    local prev = target.prev and BarNode(nodes, target.prev)
    node.next, node.prev = targetId, target.prev
    target.prev = id
    if prev then prev.next = id end
  end
  return true
end
-- Insert a whole chain beside a target, order kept
-- (combo attach on head drop). Copied: IDATA
-- Logic.lua BarStripInsertChain 3049.
local function BarStripInsertChain(nodes, chain, targetId,
    side)
  if type(chain) ~= "table" or #chain == 0 then
    return false
  end
  if side ~= "LEFT" and side ~= "RIGHT" then
    return false
  end
  local target = BarNode(nodes, targetId)
  if not target then return false end
  local head = BarNode(nodes, chain[1])
  local tail = BarNode(nodes, chain[#chain])
  if not head or not tail then return false end
  for _, id in ipairs(chain) do
    if id == targetId or not BarNode(nodes, id) then
      return false
    end
  end
  if head.prev ~= nil or tail.next ~= nil then
    return false
  end
  if side == "LEFT" then
    local prev = target.prev
      and BarNode(nodes, target.prev)
    head.prev = target.prev
    if prev then prev.next = chain[1] end
    tail.next = targetId
    target.prev = chain[#chain]
  else
    local nxt = target.next
      and BarNode(nodes, target.next)
    tail.next = target.next
    if nxt then nxt.prev = chain[#chain] end
    head.prev = targetId
    target.next = chain[1]
  end
  return true
end
-- Pre-snap: a new bar seats on the end of the strip --
-- right of the last piece of the longest chain standing
-- (registry order alone when every bar is loose). A bar
-- alone in the registry stays loose at its default spot.
local function BarStripAppendEnd(nodes, id)
  local node = BarNode(nodes, id)
  if not node or #(nodes or {}) < 2 then return false end
  local best = nil
  for _, chain in ipairs(BarStripChains(nodes)) do
    local hasSelf = false
    for _, cid in ipairs(chain) do
      if cid == id then hasSelf = true end
    end
    if not hasSelf
      and (not best or #chain > #best) then
      best = chain
    end
  end
  if not best then return false end
  return BarStripInsert(nodes, id, best[#best], "RIGHT")
end
-- Drag state machine (no modifier, Thaxtin simpler
-- 2026-12-30): plain drag on the head (left end)
-- moves the strip as one any distance; plain drag on
-- a follower under the break distance moves the
-- strip, past it breaks the piece loose to rearrange
-- (dragged back under the rejoin distance it rejoins
-- its slot -- hysteresis break 40 / rejoin 24); the
-- drop seats it in the slot chosen, or loose. Loose
-- bar moves alone. Tooltip names the head handle.
-- Copied: IDATA Logic.lua BarDragDecision 3122
-- (Bazooka bar-vs-plugin drag split, no Alt).
local function BarDragDecision(distance, broke, inStrip,
    isHead)
  if not inStrip then return "loose" end
  if isHead then return "strip" end
  if type(distance) ~= "number" or distance ~= distance then
    return broke and "break" or "strip"
  end
  if broke then
    return distance <= BAR_REJOIN_DIST
      and "rejoin" or "break"
  end
  if distance <= BAR_BREAK_DIST then
    return "strip"
  end
  return "break"
end
-- Drop seat by nearest slot edge (Bazooka Plugin
-- getDropPlace shape, research igrow-full-peer-sweep
-- Bazooka.lua:1665: nearest of each piece's left/right
-- edge-centres to the drop centre decides the slot).
-- Edge-distance scoring alone (BestBarSnap) misses a
-- wide piece dropped overlapping narrow pieces -- both
-- its edges land past the catch -- so rearrange drops
-- read finicky. Gate stays ours: vertical alignment
-- within BAR_SNAP_ALIGN and the rect overlapping or
-- within BAR_SNAP_EDGE horizontally, so a far drop
-- never teleports into the strip.
local function BarStripDropSeat(rect, others)
  if type(rect) ~= "table" then return nil end
  for i = 1, 4 do
    if type(rect[i]) ~= "number" then return nil end
  end
  local cx = (rect[1] + rect[2]) / 2
  local cy = (rect[3] + rect[4]) / 2
  local bestId, bestSide, bestDist = nil, nil, nil
  for _, other in ipairs(others or {}) do
    local o = other.rect
    if type(o) == "table" and type(o[1]) == "number" then
      local crossV = math.min(math.abs(rect[3] - o[3]),
        math.abs(rect[4] - o[4]))
      local nearX = rect[1] <= o[2] + BAR_SNAP_EDGE
        and rect[2] >= o[1] - BAR_SNAP_EDGE
      if crossV <= BAR_SNAP_ALIGN and nearX then
        local midY = (o[3] + o[4]) / 2
        local ld = (cx - o[1]) ^ 2 + (cy - midY) ^ 2
        local rd = (cx - o[2]) ^ 2 + (cy - midY) ^ 2
        local side, dist = "LEFT", ld
        if rd < ld then side, dist = "RIGHT", rd end
        if bestDist == nil or dist < bestDist then
          bestId, bestSide, bestDist =
            other.id, side, dist
        end
      end
    end
  end
  return bestId, bestSide
end
-- Watcher seat gate: seat ourselves only when the
-- neighbour we remember has newly registered (load
-- order), on first run, or when forced (Snap tick on,
-- init, reset). A deliberate detach -- ours or a
-- peer's -- leaves the neighbour standing and known;
-- reseating then is the strip reforming under the
-- player's hand, and every desk copy doing it is the
-- mechanism war that tore the strip live. Titan/
-- Bazooka never reseat: one host owns the bar and a
-- detached plugin stays detached until dropped back.
local function BarSeatGate(wantPrev, wantNext, known,
    present, force)
  if force then return true end
  known = type(known) == "table" and known or {}
  present = type(present) == "table" and present or {}
  if wantPrev or wantNext then
    local w = wantPrev or wantNext
    return present[w] == true and not known[w]
  end
  for id in pairs(present) do
    if not known[id] then return true end
  end
  return false
end

IGOLD.BarDragDecision = BarDragDecision
IGOLD.BarStripDropSeat = BarStripDropSeat
IGOLD.BarSeatGate = BarSeatGate
IGOLD.BarStripCanonicalize = BarStripCanonicalize
IGOLD.BarStripChains = BarStripChains

local barFrame, barEntry = nil, nil
local SaveOwn
local drag = nil
local pendingLayout = false
local ownPrev, ownNext = nil, nil
local function InCombat()
    return type(InCombatLockdown) == "function"
        and InCombatLockdown() and true or false
end
IGOLD.InCombat = InCombat
function IGOLD.SnapEnabled()
    local ui = IGOLD.UI()
    return not (ui and ui.snapEnabled == false)
end
-- Lock bar tick (SOP section 28 Option B, copied IDATA
-- Core.lua SetBarLocked 343): default off; locked bar
-- cannot be dragged or broken loose, clicks/menus work.
-- One write path for Settings and every right-click menu.
function IGOLD.BarLocked()
    local ui = IGOLD.UI()
    return ui ~= nil and ui.barLocked == true
end
function IGOLD.SetBarLocked(on)
    local ui = IGOLD.UI()
    if not ui then return end
    ui.barLocked = on and true or false
    if IGOLD.panel and IGOLD.panel.refreshSettings then
        IGOLD.panel.refreshSettings()
    end
end
function IGOLD.ToggleBarLock()
    IGOLD.SetBarLocked(not IGOLD.BarLocked())
end
-- Elected owner (copied IDATA Logic.lua 3066-3095):
-- first entry in registry order is owner and sole
-- layout writer; takeover when it leaves. Pure.
local function BarStripOwnerId(entries)
  if type(entries) ~= "table" then return nil end
  local first = entries[1]
  if type(first) ~= "table" then return nil end
  if type(first.id) ~= "string" or first.id == "" then
    return nil
  end
  return first.id
end
local function BarIsStripOwner(entries, id)
  return id ~= nil and BarStripOwnerId(entries) == id
end
IGOLD.BarStripOwnerId = BarStripOwnerId
IGOLD.BarIsStripOwner = BarIsStripOwner
-- One registry list under both names, whichever peer made it.
local function Registry()
    local reg = _G.IdealBarStrip or _G.IdealBarRegistry
    if type(reg) ~= "table" then reg = {} end
    if type(reg.bars) == "table" and reg.bars ~= reg then
        reg = reg.bars
    end
    _G.IdealBarStrip = reg
    _G.IdealBarRegistry = reg
    for i = #reg, 1, -1 do
        local e = reg[i]
        if type(e) ~= "table" or not e.frame then
            table.remove(reg, i)
        elseif type(e.id) ~= "string" or e.id == "" then
            local nm = e.name or e.key
                or (e.frame.GetName and e.frame:GetName())
            e.id = (type(nm) == "string" and nm ~= "" and nm)
                or ("BAR" .. i)
        end
    end
    -- One entry per id, newest wins (IDATA Bar.lua:86).
    local seenId = {}
    for i = #reg, 1, -1 do
        if seenId[reg[i].id] then
            table.remove(reg, i)
        else
            seenId[reg[i].id] = true
        end
    end
    return reg
end
IGOLD.BarRegistry = Registry
local function EntryById(reg, id)
    for _, e in ipairs(reg) do
        if e.id == id then return e end
    end
    return nil
end
local function EntryShown(e)
    if type(e.shown) == "function" then
        local ok, v = pcall(e.shown, e)
        if ok then return v ~= false end
    elseif type(e.shown) == "boolean" then
        return e.shown
    end
    return e.frame and e.frame:IsShown() and true or false
end
local function EntrySnapOn(e)
    if e.snap == false then return false end
    if type(e.snap) == "function" then
        local ok, v = pcall(e.snap, e)
        if ok then return v ~= false end
    end
    return true
end
local function AnchorId(reg, e)
    local f = e.frame
    local a = f and f.stripAnchor
    if type(a) ~= "table" or a == e or a == f then return nil end
    if a.id and a.id ~= e.id and EntryById(reg, a.id) then
        return a.id
    end
    for _, o in ipairs(reg) do
        if o.frame == a and o.id ~= e.id then return o.id end
    end
    return nil
end
local function Nodes(reg)
  local nodes, byId = {}, {}
  for i, e in ipairs(reg) do
    local n = { id = e.id, shown = EntryShown(e),
      index = i }
    -- Physical left, for healing conflicted claims
    -- into the order the player actually sees.
    if e.frame and e.frame.GetLeft then
      local ok, l = pcall(e.frame.GetLeft, e.frame)
      if ok and type(l) == "number" then
        local k = 1
        if e.frame.GetEffectiveScale and UIParent
            and UIParent.GetEffectiveScale then
          local okS, es = pcall(
            e.frame.GetEffectiveScale, e.frame)
          local us = UIParent:GetEffectiveScale()
          if okS and type(es) == "number"
              and type(us) == "number" and us > 0 then
            k = es / us
          end
        end
        n.left = l * k
      end
    end
    nodes[#nodes + 1] = n
    byId[e.id] = n
  end
  for _, e in ipairs(reg) do
    local aid = AnchorId(reg, e)
    if aid and byId[aid] then
      if e.frame.stripSide == "LEFT" then
        byId[e.id].next = aid
        if byId[aid].prev == nil then
          byId[aid].prev = e.id
        end
      else
        byId[e.id].prev = aid
        if byId[aid].next == nil then
          byId[aid].next = e.id
        end
      end
    end
  end
  -- Heal duplicate/contradicting/cycling claims into
  -- one chain in on-screen order; a consistent chain
  -- passes through untouched.
  BarStripCanonicalize(nodes)
  -- Snap off = never grabs or is grabbed (SOP section
  -- 28): a snap-off piece still claiming (or claimed
  -- by) a slot leaves the chain model here, its
  -- neighbours linking across it, so no layout or
  -- strip drag can carry it. ApplyNodes then writes
  -- its stripAnchor away for real.
  for _, e in ipairs(reg) do
    if not EntrySnapOn(e) and byId[e.id] then
      BarStripDetach(nodes, e.id)
    end
  end
  return nodes
end
local function ApplyNodes(reg, nodes)
    for _, n in ipairs(nodes) do
        local e = EntryById(reg, n.id)
        if e then
            e.prev, e.next = nil, nil
            if e.frame then
                local prev = n.prev and EntryById(reg, n.prev)
                e.frame.stripAnchor = prev or nil
                e.frame.stripSide = prev and "RIGHT" or nil
            end
            if n.id == "IGOLD" then ownPrev, ownNext = n.prev, n.next end
        end
    end
end
local function RefreshOwnLinks(reg)
    for _, n in ipairs(Nodes(reg)) do
        if n.id == "IGOLD" then ownPrev, ownNext = n.prev, n.next end
    end
    return ownPrev, ownNext
end
local function ChainOf(reg, id)
    local nodes = Nodes(reg)
    for _, chain in ipairs(BarStripChains(nodes)) do
        for _, cid in ipairs(chain) do
            if cid == id then return chain, nodes end
        end
    end
    return { id }, nodes
end
local function SaveEntry(e)
    if type(e.save) == "function" then pcall(e.save, e) end
end
local function SaveChain(reg, chain)
    for _, id in ipairs(chain or {}) do
        local e = EntryById(reg, id)
        if e then SaveEntry(e) end
    end
end
-- Atomic arrangement save (copied IDATA Bar.lua SaveAll
-- 258, stale-claim fix 2026-12-30): arrangement lives as
-- per-addon saved neighbour claims; saving only the
-- dragged piece left neighbours claiming it, and forced
-- seat at init resurrected the old chain on reload.
-- Deliberate player actions only (drop, Snap tick):
-- at init a pending peer's claim must not be cleared
-- before its neighbour registers.
local function SaveAll(reg)
    for _, e in ipairs(reg or {}) do SaveEntry(e) end
    -- Own entry may carry no save callback peer-side;
    -- ours does, but never rely on registry shape.
    if barEntry and EntryById(reg, "IGOLD") == nil then
        SaveEntry(barEntry)
    end
end
local function FrameLeftTop(f)
    local l, t = f:GetLeft(), f:GetTop()
    if not l or not t then return nil end
    local k = (f.GetEffectiveScale and f:GetEffectiveScale() or 1)
        / (UIParent.GetEffectiveScale
            and UIParent:GetEffectiveScale() or 1)
    return l * k, t * k
end
local function PlaceAt(f, left, top)
    local scale = f:GetScale() or 1
    if scale <= 0 then scale = 1 end
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT",
        left / scale, top / scale)
end
-- Seat our bar flush against a target's left edge,
-- tops aligned. A RIGHT seat gets this free from
-- LayoutStrip anchoring; a LEFT-of-head seat makes
-- our bar the head, and the head keeps its spot -- so
-- without this the dropped gap (up to the 24 catch)
-- and vertical offset (up to the 48 align) stayed in
-- the strip for good. Left snap read hard/broken
-- live while right snap seated flush (2026-12-30).
local function PlaceFlushLeftOf(targetEntry, tl, tt)
  if not barFrame or not targetEntry
      or not targetEntry.frame then
    return
  end
  if not tl then
    tl, tt = FrameLeftTop(targetEntry.frame)
  end
  if not tl then return end
  local k = barFrame:GetEffectiveScale()
    / UIParent:GetEffectiveScale()
  PlaceAt(barFrame, tl - barFrame:GetWidth() * k, tt)
end
-- Would anchoring to `frame` cycle? Walk actual
-- GetPoint relatives (peer may anchor opposite our
-- registry chain: IGROW dependent on IDATA while chain
-- IGROW->IDATA, Bar.lua:208 live). Copied: ITIME
-- Surfaces.lua ChainsToUs cycle-walk shape.
local function DependsOn(frame, target)
  -- Every anchor point, not just point 1: a cycle
  -- through a second point errors SetPoint exactly
  -- the same and aborts the layout mid-chain.
  local seen, stack = {}, { frame }
  while #stack > 0 do
    local cur = table.remove(stack)
    if cur == target then return true end
    if cur and cur ~= UIParent and not seen[cur] then
      seen[cur] = true
      local n = 1
      if cur.GetNumPoints then
        local ok, v = pcall(cur.GetNumPoints, cur)
        if ok and type(v) == "number" and v > 0 then
          n = v
        end
      end
      for i = 1, n do
        local _, rel = cur:GetPoint(i)
        if rel then stack[#stack + 1] = rel end
      end
    end
  end
  return false
end
local function PinIfCycle(anchorFrame, frame)
  if anchorFrame and frame
      and DependsOn(anchorFrame, frame) then
    local l, t = FrameLeftTop(anchorFrame)
    if l then
      PlaceAt(anchorFrame, l, t)
      return true
    end
  end
  return false
end
-- Layering (SOP section 28): HIGH strata on every bar
-- in the registry, frame level by strip order -- head
-- lowest (BAR_BASE_LEVEL), each follower +1, hidden
-- pieces keep their order slot. The dragged bar raises
-- above the whole strip while dragging; layout during
-- the drag re-applies the raise, drop restores order.
-- A peer bar mid-drag (frame.dragging, the IDLE/IMOB
-- shape) keeps its raise through our layout too.
-- Copied: IMOB Bar.lua ApplyBarLayering (family copy
-- of this construction, layering aligned first there).
local function ApplyBarLayering(reg, nodes)
  reg = reg or Registry()
  nodes = nodes or Nodes(reg)
  for _, chain in ipairs(BarStripChains(nodes)) do
    for i, id in ipairs(chain) do
      local e = EntryById(reg, id)
      if e and e.frame then
        if e.frame.SetFrameStrata then
          pcall(e.frame.SetFrameStrata, e.frame, "HIGH")
        end
        if e.frame.SetFrameLevel then
          local level = BAR_BASE_LEVEL + i - 1
          if (drag and barFrame and e.frame == barFrame)
              or e.frame.dragging then
            level = BAR_BASE_LEVEL + BAR_DRAG_RAISE
          end
          pcall(e.frame.SetFrameLevel, e.frame, level)
        end
      end
    end
  end
end
IGOLD.ApplyBarLayering = ApplyBarLayering

-- Lay every chain out flush: head keeps its spot, each
-- visible follower anchors LEFT to the previous visible
-- bar's RIGHT (flush seam, no gap). Hidden pieces keep
-- their chain slot; the visible list closes the gap.
-- A hidden head's spot is inherited by the first visible
-- piece so the strip does not jump. Combat defers.
-- OWNER ONLY: non-owner copies delegate, never write
-- (IDATA Bar.lua 411).
local function LayoutStrip()
  local reg = Registry()
  if not BarIsStripOwner(reg, "IGOLD") then
    -- Not the elected owner: never write layout here.
    local ownerId = BarStripOwnerId(reg)
    local owner = ownerId and EntryById(reg, ownerId)
    if owner and type(owner.layout) == "function" then
      pcall(owner.layout)
    end
    return
  end
  local nodes = Nodes(reg)
  ApplyBarLayering(reg, nodes)
  if InCombat() then pendingLayout = true return end
  pendingLayout = false
  -- Write the healed chain back before laying out, so
  -- every peer reads the same stripAnchor links this
  -- layout anchors by (a conflicted claim left in a
  -- peer frame re-orphans its piece on the next read).
  ApplyNodes(reg, nodes)
  -- Two passes at most: pinning a cycle breaks the
  -- pinned frame's own anchor to its prev, and that
  -- prev was already laid out this pass -- without a
  -- second pass the pinned piece stays torn off the
  -- strip (its stripAnchor never changed, so the
  -- watcher signature never re-runs layout).
  for _ = 1, 2 do
    local pinned = false
    for _, chain in ipairs(BarStripChains(nodes)) do
      -- Head ride-along fix (pair simulation 2026-12-30):
      -- a chain head whose frame is still anchored to a
      -- bar outside its chain (the former head it used
      -- to follow) rides that bar wherever it drags, so
      -- detaching the head never separated the pair
      -- and DropSeat reseated it flush on drop. A head
      -- keeps its physical spot: pin it to UIParent at
      -- the spot it stands before followers anchor.
      local headEntry = EntryById(reg, chain[1])
      if headEntry and headEntry.frame
          and headEntry.frame.GetPoint then
        local _, relTo = headEntry.frame:GetPoint(1)
        if relTo and relTo ~= UIParent
            and relTo ~= headEntry.frame then
          local hl, ht = FrameLeftTop(headEntry.frame)
          if hl then PlaceAt(headEntry.frame, hl, ht) end
        end
      end
      local visible = BarStripVisible(nodes, chain)
      local prevVisible = nil
      for _, id in ipairs(visible) do
        local e = EntryById(reg, id)
        if e and e.frame then
          if prevVisible and prevVisible.frame ~= e.frame then
            if PinIfCycle(prevVisible.frame, e.frame) then
              pinned = true
            end
            e.frame:ClearAllPoints()
            e.frame:SetPoint("LEFT", prevVisible.frame,
              "RIGHT", 0, 0)
          elseif id ~= chain[1] then
            local head = EntryById(reg, chain[1])
            if head and head.frame and head.frame ~= e.frame then
              if PinIfCycle(head.frame, e.frame) then
                pinned = true
              end
              e.frame:ClearAllPoints()
              e.frame:SetPoint("LEFT", head.frame, "LEFT", 0, 0)
            end
          end
          prevVisible = e
        end
      end
    end
    if not pinned then break end
  end
end
-- Sole layout writer enforcement (Option B, copied
-- IDATA Bar.lua 471-499): non-owner delegates to the
-- elected owner's entry.layout, writes nothing itself;
-- legacy owner without layout lays out from its watcher.
local function OwnerEntry(reg)
  reg = reg or Registry()
  local id = BarStripOwnerId(reg)
  return id and EntryById(reg, id) or nil
end
local function IsOwner(reg)
  return BarIsStripOwner(reg or Registry(), "IGOLD")
end
local function RequestLayout()
  local reg = Registry()
  if IsOwner(reg) then
    LayoutStrip()
    return
  end
  local owner = OwnerEntry(reg)
  if owner and type(owner.layout) == "function" then
    pcall(owner.layout)
  end
  -- Legacy owner: its watcher owns layout; defer.
end
IGOLD.SnapLayout = RequestLayout
IGOLD.LayoutBarStrip = RequestLayout
IGOLD.BarStripOwner = function()
  local owner = OwnerEntry()
  return owner and owner.id or nil
end
local function ApplyStripScale(entry, scale)
    scale = ClampBarScale(scale)
    local reg = Registry()
    local chain = ChainOf(reg, entry.id)
    for _, id in ipairs(chain) do
        local e = EntryById(reg, id)
        if e and e.frame then
            if type(e.setScale) == "function" then
                pcall(e.setScale, e, scale)
            else
                e.frame:SetScale(scale)
            end
            if e.id == "IGOLD" then
                local ui = IGOLD.UI()
                if ui then ui.barScale = scale end
            end
        end
    end
    if not InCombat() then RequestLayout() end
    return scale
end
local function SnapState()
    local ui = IGOLD.UI()
    if not ui then return nil end
    if type(ui.snap) ~= "table" then ui.snap = {} end
    local s = ui.snap
    if type(s.prev) ~= "string" or s.prev == "IGOLD" then s.prev = nil end
    if type(s.next) ~= "string" or s.next == "IGOLD" then s.next = nil end
    if type(s.slotPrev) ~= "string" or s.slotPrev == "IGOLD" then
        s.slotPrev = nil
    end
    if type(s.slotNext) ~= "string" or s.slotNext == "IGOLD" then
        s.slotNext = nil
    end
    if s.prev and s.prev == s.next then s.next = nil end
    if s.slotPrev and s.slotPrev == s.slotNext then
        s.slotNext = nil
    end
    return s
end
SaveOwn = function()
    if not barEntry then return end
    RefreshOwnLinks(Registry())
    local ui, s = IGOLD.UI(), SnapState()
    if not ui or not s then return end
    s.prev, s.next = ownPrev, ownNext
    s.loose = ownPrev == nil and ownNext == nil
    if ownPrev or ownNext then
        s.slotPrev, s.slotNext = ownPrev, ownNext
    elseif IGOLD.SnapEnabled() then
        s.slotPrev, s.slotNext = nil, nil
    end
    s.arranged = true
    ui.barScale = ClampBarScale(barFrame:GetScale())
    -- Physical point saves for a follower too (copied
    -- IMOB Bar.lua SaveOwn current, Thaxtin live
    -- 2026-12-30): arrangement alone reseats only while
    -- the neighbour stands; peer off/late on reload
    -- dropped the bar at its stale pre-strip point.
    -- Guard: only once truly standing there -- loose/
    -- head, or follower anchored to prev by layout. A
    -- follower not yet laid out keeps its old point.
    local point, relTo, relPoint, x, y
    if barFrame.GetPoint then
        point, relTo, relPoint, x, y = barFrame:GetPoint(1)
    end
    if (s.loose or ownPrev == nil
        or (relTo ~= nil and relTo ~= UIParent))
        and barFrame.GetPoint then
        -- Copied: IDATA Logic.lua BarSavedPoint 3187 +
        -- Bar.lua SaveOwn 525: a peer-anchored piece
        -- saves its physical spot as TOPLEFT against
        -- UIParent BOTTOMLEFT, never the stale point.
        local left, top = FrameLeftTop(barFrame)
        local p, rp, px, py
        if relTo == UIParent and type(point) == "string"
            and type(relPoint) == "string"
            and type(x) == "number" and x == x
            and type(y) == "number" and y == y then
            p, rp, px, py = point, relPoint, x, y
        elseif type(left) == "number" and left == left
            and type(top) == "number" and top == top then
            local scale = barFrame:GetScale()
            if type(scale) ~= "number" or scale <= 0 then
                scale = 1
            end
            p, rp, px, py = "TOPLEFT", "BOTTOMLEFT",
                left / scale, top / scale
        end
        if p then
            ui.point = { point = p, relPoint = rp, x = px, y = py }
            ui.moved = true
        end
    end
end
local function CursorUI()
    local cx, cy = GetCursorPosition()
    local sc = 1
    if UIParent.GetEffectiveScale then
        sc = UIParent:GetEffectiveScale() or 1
    end
    return cx / sc, cy / sc
end
local function FrameRect(f)
    if not f or not f.GetRect then return nil end
    local l, b, w, h = f:GetRect()
    if not l then return nil end
    local k = (f.GetEffectiveScale and f:GetEffectiveScale() or 1)
        / (UIParent.GetEffectiveScale
            and UIParent:GetEffectiveScale() or 1)
    return { l * k, (l + w) * k, b * k, (b + h) * k }
end
IGOLD.BarRect = FrameRect
-- Drag: plain left drag, no modifier (Thaxtin simpler
-- 2026-12-30), clicks preserved by the drag-moved
-- guard (IDLE shape). Head (left end) grab carries
-- the strip whole any distance; follower grab under
-- the break distance moves the strip, past it breaks
-- the piece loose, strip springs back gap closed,
-- dragged back under rejoin it rejoins its slot. On
-- drop a loose/broken piece snaps flush into the
-- slot chosen (rearrange) or stays loose; a head
-- drop flush against another strip attaches the
-- whole combo.
-- Copied: IDATA Bar.lua DragStart/Update/Stop
-- 644-900 current (head/follower, combo attach).
local function DragStart(self)
  if InCombat() then return end
  -- Lock bar tick (SOP section 28 Option B, IDATA
  -- Bar.lua 646): locked bar cannot be dragged or
  -- broken loose. Clicks and menus
  -- still work (dragMoved never sets); a plain drag
  -- on another piece still carries the whole strip,
  -- lock is per-piece against its own drag/break
  -- only.
  if IGOLD.BarLocked() then return end
  local reg = Registry()
  RefreshOwnLinks(reg)
  local chain = ChainOf(reg, "IGOLD")
  local cx, cy = CursorUI()
  local left, top = FrameLeftTop(self)
  local head = EntryById(reg, chain[1])
  local headLeft, headTop = nil, nil
  if head and head.frame then
    headLeft, headTop = FrameLeftTop(head.frame)
  end
  local nextEntry = ownNext and EntryById(reg, ownNext)
  local nextLeft, nextTop = nil, nil
  if nextEntry and nextEntry.frame then
    nextLeft, nextTop = FrameLeftTop(nextEntry.frame)
  end
  drag = {
    cx = cx, cy = cy, left = left, top = top,
    headLeft = headLeft, headTop = headTop,
    nextLeft = nextLeft, nextTop = nextTop,
    chain = chain, inStrip = #chain > 1
      and IGOLD.SnapEnabled(),
    -- Head grab carries the strip whole; follower
    -- grab breaks loose past the break distance.
    isHead = chain[1] == "IGOLD",
    prev = ownPrev, next = ownNext,
    broke = false, moved = false,
  }
  self.dragging = true
  -- Dragged bar raises above the strip (SOP section
  -- 28): owner layout applies layering (frame.dragging
  -- raise), requested, never written here if not owner.
  RequestLayout()
end
local function DragUpdate(self)
  if not drag or not self.dragging then return end
  if InCombat() then return end
  local cx, cy = CursorUI()
  local dx, dy = cx - drag.cx, cy - drag.cy
  local dist = math.sqrt(dx * dx + dy * dy)
  if dist > 2 then drag.moved = true end
  local decision = BarDragDecision(dist, drag.broke,
    drag.inStrip, drag.isHead)
  local reg = Registry()
  if decision == "strip" then
    local head = EntryById(reg, drag.chain[1])
    if head and head.frame and drag.headLeft then
      PlaceAt(head.frame, drag.headLeft + dx,
        drag.headTop + dy)
      RequestLayout()
    end
  elseif decision == "break" and not drag.broke then
    drag.broke = true
    -- Remaining strip springs back to its pre-drag seat:
    -- restore the head to where the drag started (the
    -- strip had followed the cursor under the break
    -- distance), detach, gap closes in LayoutStrip.
    local nodes = Nodes(reg)
    BarStripDetach(nodes, "IGOLD")
    ApplyNodes(reg, nodes)
    local head = EntryById(reg, drag.chain[1])
    if head and head.frame and drag.headLeft
        and drag.chain[1] ~= "IGOLD" then
      PlaceAt(head.frame, drag.headLeft, drag.headTop)
    elseif drag.chain[1] == "IGOLD" and drag.next
        and drag.nextLeft then
      -- Breaking the HEAD loose: the remaining strip's
      -- new head is still frame-anchored to us and
      -- would ride along, reseating flush on drop
      -- (pair simulation 2026-12-30). Pin it at its
      -- pre-drag seat before we move away.
      local rest = EntryById(reg, drag.next)
      if rest and rest.frame then
        PlaceAt(rest.frame, drag.nextLeft, drag.nextTop)
      end
    end
    RequestLayout()
    PlaceAt(self, drag.left + dx, drag.top + dy)
  elseif decision == "rejoin" then
    drag.broke = false
    local nodes = Nodes(reg)
    if drag.prev then
      BarStripInsert(nodes, "IGOLD", drag.prev, "RIGHT")
    elseif drag.next then
      BarStripInsert(nodes, "IGOLD", drag.next, "LEFT")
    end
    ApplyNodes(reg, nodes)
    local head = EntryById(reg, drag.chain[1])
    if head and head.frame and drag.headLeft then
      PlaceAt(head.frame, drag.headLeft + dx,
        drag.headTop + dy)
    end
    RequestLayout()
  else -- loose / broken piece follows the cursor
    PlaceAt(self, drag.left + dx, drag.top + dy)
  end
end
local function DragStop(self)
  if not drag then return end
  local wasDrag, broke = drag, drag.broke
  drag = nil
  self.dragging = false
  self.dragMoved = wasDrag.moved
  local reg = Registry()
  if InCombat() then
    -- Combat started mid-drag: arrangement/move locked,
    -- restore the seat and chain as they were.
    local nodes = Nodes(reg)
    BarStripDetach(nodes, "IGOLD")
    if wasDrag.prev then
      BarStripInsert(nodes, "IGOLD", wasDrag.prev, "RIGHT")
    elseif wasDrag.next then
      BarStripInsert(nodes, "IGOLD", wasDrag.next, "LEFT")
    end
    ApplyNodes(reg, nodes)
    local head = EntryById(reg, wasDrag.chain[1])
    if head and head.frame and wasDrag.headLeft
      and wasDrag.chain[1] ~= "IGOLD" then
      PlaceAt(head.frame, wasDrag.headLeft, wasDrag.headTop)
    elseif wasDrag.left then
      PlaceAt(self, wasDrag.left, wasDrag.top)
    end
    pendingLayout = true
    RequestLayout() -- raise ends with the drag
    return
  end
  if wasDrag.inStrip and not broke then
    -- Combo attach (IDATA Bar.lua DragStop current):
    -- head drop flush against another strip attaches
    -- the whole chain, order kept. Seat reads combo
    -- ends: tail against a target's left, head
    -- against a target's right. Follower nudge under
    -- break never merges.
    if wasDrag.isHead and IGOLD.SnapEnabled() then
      local chain, nodes0 = ChainOf(reg, "IGOLD")
      local inChain = {}
      for _, id in ipairs(chain) do inChain[id] = true end
      local others = {}
      for _, e in ipairs(reg) do
        if not inChain[e.id] and EntryShown(e)
          and e.frame and EntrySnapOn(e) then
          local r = FrameRect(e.frame)
          if r then
            others[#others + 1] = { id = e.id, rect = r }
          end
        end
      end
      local visible = BarStripVisible(nodes0, chain)
      local headE = visible[1]
        and EntryById(reg, visible[1])
      local tailE = visible[#visible]
        and EntryById(reg, visible[#visible])
      local targetId, side = nil, nil
      if tailE and tailE.frame then
        local id, sd = BarStripDropSeat(
          FrameRect(tailE.frame), others)
        if id and sd == "LEFT" then
          targetId, side = id, sd
        end
      end
      if not targetId and headE and headE.frame then
        local id, sd = BarStripDropSeat(
          FrameRect(headE.frame), others)
        if id and sd == "RIGHT" then
          targetId, side = id, sd
        end
      end
      if targetId then
        local targetEntry = EntryById(reg, targetId)
        local targetLeft, targetTop = nil, nil
        if targetEntry and targetEntry.frame then
          targetLeft, targetTop =
            FrameLeftTop(targetEntry.frame)
        end
        local tChain = ChainOf(reg, targetId)
        local tHead = EntryById(reg, tChain[1])
        local targetScale = tHead and tHead.frame
          and tHead.frame:GetScale() or nil
        local nodes = Nodes(reg)
        if BarStripInsertChain(nodes, chain,
            targetId, side) then
          ApplyNodes(reg, nodes)
          if targetScale then
            ApplyStripScale(barEntry, targetScale)
          end
          if side == "LEFT" and targetLeft then
            local width = 0
            for _, id in ipairs(visible) do
              local e = EntryById(reg, id)
              if e and e.frame then
                width = width + e.frame:GetWidth()
                  * e.frame:GetEffectiveScale()
                  / UIParent:GetEffectiveScale()
              end
            end
            local chainHead = EntryById(reg, chain[1])
            if chainHead and chainHead.frame then
              PlaceAt(chainHead.frame,
                targetLeft - width, targetTop)
            end
          end
          RequestLayout()
          SaveAll(reg)
          return
        end
      end
    end
    -- Strip moved as one: every piece saves its part.
    RequestLayout()
    SaveAll(reg)
    return
  end
  -- Loose or broken piece dropped: snap flush to the
  -- nearest strip side in catch range, else stay loose.
  local rect = FrameRect(self)
  local others = {}
  for _, e in ipairs(reg) do
    if e.id ~= "IGOLD" and EntryShown(e) and e.frame
      and EntrySnapOn(e) then
      local r = FrameRect(e.frame)
      if r then others[#others + 1] = { id = e.id, rect = r } end
    end
  end
  local targetId, side = nil, nil
  if rect and IGOLD.SnapEnabled() then
    targetId, side = BarStripDropSeat(rect, others)
  end
  local nodes = Nodes(reg)
  local targetEntry = targetId
    and EntryById(reg, targetId) or nil
  -- Joining a strip adopts its scale (whole strip one
  -- scale): read the target's scale BEFORE inserting,
  -- because a LEFT seat makes our bar the head and
  -- head-scale-as-truth would then push our scale
  -- onto the strip instead of adopting theirs.
  local targetScale = targetEntry and targetEntry.frame
    and targetEntry.frame:GetScale() or nil
  -- Same pre-read for the flush seat (IDATA Bar.lua
  -- DragStop current): ApplyStripScale lays out and
  -- moves the target; flushing against its moved edge
  -- puts us back where we dropped, gap intact.
  local targetLeft, targetTop = nil, nil
  if targetEntry and targetEntry.frame then
    targetLeft, targetTop =
      FrameLeftTop(targetEntry.frame)
  end
  if targetId and BarStripInsert(nodes, "IGOLD",
      targetId, side) then
    ApplyNodes(reg, nodes)
    local chain = ChainOf(reg, "IGOLD")
    if targetScale then
      ApplyStripScale(barEntry, targetScale)
    end
    if side == "LEFT" then
      PlaceFlushLeftOf(targetEntry,
        targetLeft, targetTop)
    end
    RequestLayout()
  else
    BarStripDetach(nodes, "IGOLD")
    ApplyNodes(reg, nodes)
    RequestLayout()
  end
  -- Atomic: neighbours' saved claims update with ours,
  -- or reload resurrects the pre-drop chain.
  SaveAll(reg)
end

-- First placement: saved spot, else default top centre

-- Seat ourselves from saved arrangement, or pre-snap onto
-- the strip end on first run. `gate` is true (forced:
-- init, Snap tick on) or the watcher's known-id set:
-- watcher seats only when remembered neighbour newly
-- registers (IDATA Bar.lua SeatOwn 735 / BarSeatGate).
local function SeatOwn(gate)
    RefreshOwnLinks(Registry())
    if ownPrev or ownNext then return true end
    if not IGOLD.SnapEnabled() then return true end
    local s = SnapState()
    if not s then return true end
    local reg = Registry()
    local nodes = Nodes(reg)
    local wantPrev = s.prev or s.slotPrev
    local wantNext = s.next or s.slotNext
    if gate ~= true then
        local present = {}
        for _, e in ipairs(reg) do present[e.id] = true end
        if not BarSeatGate(wantPrev, wantNext,
            type(gate) == "table" and gate or {}, present,
            false) then
            if (wantPrev and present[wantPrev])
                or (wantNext and present[wantNext])
                or not (wantPrev or wantNext) then
                return true
            end
            return false
        end
    end
    if (s.arranged and not s.loose) or wantPrev or wantNext then
        if wantPrev and EntryById(reg, wantPrev)
            and EntrySnapOn(EntryById(reg, wantPrev)) then
            -- Follower restore adopts head scale (IDATA
            -- SeatOwn current), never pushes saved scale.
            local chain0 = ChainOf(reg, wantPrev)
            local head0 = EntryById(reg, chain0[1])
            local headScale = head0 and head0.frame
                and head0.frame:GetScale() or nil
            BarStripInsert(nodes, "IGOLD", wantPrev, "RIGHT")
            -- Splice the OTHER side too (copied ITIME
            -- Surfaces.lua SeatOwn root compare
            -- 2026-12-30): both neighbours usually stand
            -- at seat time; inserting only beside prev
            -- orphaned wantNext at its stale spot and
            -- SaveOwn erased the saved next claim -- the
            -- strip tore on every reload and the watcher
            -- gate never reseated it.
            if wantNext and EntryById(reg, wantNext)
                and EntrySnapOn(EntryById(reg, wantNext)) then
                local selfNode = BarNode(nodes, "IGOLD")
                local nextNode = BarNode(nodes, wantNext)
                if selfNode and nextNode
                    and selfNode.next == nil
                    and nextNode.prev == nil then
                    selfNode.next = wantNext
                    nextNode.prev = "IGOLD"
                end
            end
            ApplyNodes(reg, nodes)
            if headScale then
                ApplyStripScale(barEntry, headScale)
            end
            RequestLayout()
            SaveChain(reg, ChainOf(reg, "IGOLD"))
            return true
        elseif wantNext and EntryById(reg, wantNext)
            and EntrySnapOn(EntryById(reg, wantNext)) then
            local nextEntry = EntryById(reg, wantNext)
            local nextScale = nextEntry.frame
                and nextEntry.frame:GetScale() or nil
            BarStripInsert(nodes, "IGOLD", wantNext, "LEFT")
            -- Symmetric splice (ITIME Surfaces.lua): link
            -- a standing wantPrev chain tail-side to us
            -- when both ends free, or SaveOwn erases the
            -- saved prev claim.
            if wantPrev and EntryById(reg, wantPrev)
                and EntrySnapOn(EntryById(reg, wantPrev)) then
                local selfNode = BarNode(nodes, "IGOLD")
                local prevNode = BarNode(nodes, wantPrev)
                if selfNode and prevNode
                    and selfNode.prev == nil
                    and prevNode.next == nil then
                    selfNode.prev = wantPrev
                    prevNode.next = "IGOLD"
                end
            end
            ApplyNodes(reg, nodes)
            local ui = IGOLD.UI()
            if s.loose or not (ui and ui.point) then
                PlaceFlushLeftOf(nextEntry)
            end
            if nextScale then
                -- Restored head adopts the standing strip's
                -- scale, loose or arranged (Thaxtin live
                -- 2026-12-30: IGOLD far-left head smaller
                -- than the strip -- its stale saved scale
                -- survived because adoption was loose-only,
                -- and peers standing at scale 1 never
                -- shrank to meet it). Physical spot kept:
                -- the saved point is in old-scale units, so
                -- re-place at the same left/top after.
                local keepL, keepT = FrameLeftTop(barFrame)
                ApplyStripScale(barEntry, nextScale)
                if keepL and not s.loose and ui and ui.point then
                    PlaceAt(barFrame, keepL, keepT)
                end
            end
            RequestLayout()
            SaveChain(reg, ChainOf(reg, "IGOLD"))
            return true
        elseif wantPrev or wantNext then
            return false
        end
    elseif not s.arranged then
        -- Pre-snap onto the end; never onto a snap-off bar.
        local eligible = {}
        for _, n in ipairs(nodes) do
            local e = EntryById(reg, n.id)
            if n.id == "IGOLD" or EntrySnapOn(e) then
                eligible[#eligible + 1] = n
            end
        end
        if BarStripAppendEnd(eligible, "IGOLD") then
            for _, n in ipairs(eligible) do
                local full = BarNode(nodes, n.id)
                if full then full.prev, full.next = n.prev, n.next end
            end
            ApplyNodes(reg, nodes)
            local chain = ChainOf(reg, "IGOLD")
            local head = EntryById(reg, chain[1])
            if head and head.frame then
                ApplyStripScale(barEntry, head.frame:GetScale())
            end
            RequestLayout()
            SaveChain(reg, chain)
            SaveOwn()
            return true
        end
        return false
    end
    return true
end
function IGOLD.ApplyBarSnap()
    if not barEntry then return end
    if InCombat() then pendingLayout = true return end
    local s = SnapState()
    local reg = Registry()
    if not IGOLD.SnapEnabled() then
        RefreshOwnLinks(reg)
        if (ownPrev or ownNext) and s then
            s.slotPrev, s.slotNext = ownPrev, ownNext
        end
        local nodes = Nodes(reg)
        BarStripDetach(nodes, "IGOLD")
        ApplyNodes(reg, nodes)
        RequestLayout()
        SaveAll(reg)
    else
        if not SeatOwn(true) then
            local nodes = Nodes(reg)
            local eligible = {}
            for _, n in ipairs(nodes) do
                local e = EntryById(reg, n.id)
                if n.id == "IGOLD" or EntrySnapOn(e) then
                    eligible[#eligible + 1] = n
                end
            end
            if BarStripAppendEnd(eligible, "IGOLD") then
                for _, n in ipairs(eligible) do
                    local full = BarNode(nodes, n.id)
                    if full then
                        full.prev, full.next = n.prev, n.next
                    end
                end
                ApplyNodes(reg, nodes)
                local chain = ChainOf(reg, "IGOLD")
                local head = EntryById(reg, chain[1])
                if head and head.frame then
                    ApplyStripScale(barEntry, head.frame:GetScale())
                end
                RequestLayout()
            end
        end
        SaveAll(reg)
    end
end
function IGOLD.ToggleSnap()
    if InCombat() then return end
    local ui = IGOLD.UI()
    if not ui then return end
    ui.snapEnabled = not IGOLD.SnapEnabled()
    IGOLD.ApplyBarSnap()
    if IGOLD.panel and IGOLD.panel.refreshSettings then
        IGOLD.panel.refreshSettings()
    end
end
function IGOLD.SetBarScale(scale)
    scale = ClampBarScale(scale)
    local ui = IGOLD.UI()
    if ui then ui.barScale = scale end
    if barEntry and InCombat() then
        pendingLayout = true
    elseif barEntry then
        ApplyStripScale(barEntry, scale)
        SaveChain(Registry(), ChainOf(Registry(), "IGOLD"))
        SaveOwn()
    elseif barFrame then
        barFrame:SetScale(scale)
    end
end
function IGOLD.DetachSnapBar()
    if not barEntry then return end
    local reg = Registry()
    local nodes = Nodes(reg)
    BarStripDetach(nodes, "IGOLD")
    ApplyNodes(reg, nodes)
    local s = SnapState()
    if s then
        s.prev, s.next, s.slotPrev, s.slotNext = nil, nil, nil, nil
        s.loose, s.arranged = true, true
    end
    RequestLayout()
end
local function InitSnapBar(bar)
    barFrame = bar
    local reg = Registry()
    for i = #reg, 1, -1 do
        if reg[i].id == "IGOLD" then table.remove(reg, i) end
    end
    ownPrev, ownNext = nil, nil
    bar.stripAnchor, bar.stripSide = nil, nil
    -- Registry entry (IDATA Bar.lua 988): callbacks let
    -- the elected owner seat us and call our layout;
    -- shown/snap/save/setScale persist our own state.
    barEntry = {
        id = "IGOLD", frame = bar,
        shown = function() return IGOLD.BarShown() end,
        snap = function() return IGOLD.SnapEnabled() end,
        save = function() SaveOwn() end,
        setScale = function(_, scale)
            bar:SetScale(ClampBarScale(scale))
            local u = IGOLD.UI()
            if u then u.barScale = ClampBarScale(scale) end
        end,
        -- Option B callbacks: the elected owner seats
        -- pending pieces and is called for every layout.
        seat = function(gate) return SeatOwn(gate) end,
        layout = function() LayoutStrip() end,
    }
    IGOLD.snapEntry = barEntry
    reg[#reg + 1] = barEntry
    local ui = IGOLD.UI()
    bar:SetScale(ClampBarScale(ui and ui.barScale))
    if not IGOLD.SnapEnabled() then
        local nodes = Nodes(reg)
        BarStripDetach(nodes, "IGOLD")
        ApplyNodes(reg, nodes)
    end
    SeatOwn(true)
    -- Head/loose only (IDATA InitBar current): a
    -- follower pushing its saved scale overwrote every
    -- peer's saved scale before head-wins settle. A head
    -- of a standing chain adopts the chain's scale
    -- instead of pushing its stale saved one (far-left
    -- smaller bar, Thaxtin live 2026-12-30); saved scale
    -- applies only standing alone.
    if ownPrev == nil then
        local chain = ChainOf(reg, "IGOLD")
        local nextEntry = chain[2] and EntryById(reg, chain[2])
        if nextEntry and nextEntry.frame then
            local keepL, keepT = FrameLeftTop(bar)
            ApplyStripScale(barEntry,
                nextEntry.frame:GetScale())
            if keepL then PlaceAt(bar, keepL, keepT) end
        else
            ApplyStripScale(barEntry, ui and ui.barScale)
        end
    end
    RequestLayout()
    if not rawget(bar, "_snapWatcher") then
        bar._snapWatcher = true
        local ev = CreateFrame("Frame")
        ev:RegisterEvent("PLAYER_REGEN_ENABLED")
        ev:SetScript("OnEvent", function()
            if pendingLayout then
                pendingLayout = false
                IGOLD.ApplyBarSnap()
                RequestLayout()
            end
        end)
        -- Manager watcher (Option B, copied IDATA
        -- Bar.lua 1034-1112): runs on the dedicated
        -- event frame, never the bar frame -- a hidden
        -- bar's OnUpdate stops, and a hidden owner
        -- still owns. Only the elected owner manages:
        -- on a registry signature change it seats
        -- pending pieces (each entry's seat callback,
        -- gate = ids known before the change), settles
        -- scale drift head-wins per chain, and lays
        -- out once. Non-owners only track signature/
        -- owner so takeover is instant. Never mid-drag.
        local acc, lastSig, knownIds = 0, nil, {}
        local lastOwner = BarStripOwnerId(Registry())
        local function ManageStrip(r, gate)
            for _, e in ipairs(r) do
                if type(e.seat) == "function" then
                    pcall(e.seat, gate)
                elseif e.id == "IGOLD" then
                    SeatOwn(gate)
                end
                -- Legacy entry without seat: seats itself
                -- from its own watcher (transition only).
            end
            -- One scale strip-wide: head scale wins drift.
            local nodes = Nodes(r)
            for _, chain in ipairs(BarStripChains(nodes)) do
                if #chain > 1 then
                    local head = EntryById(r, chain[1])
                    if head and head.frame then
                        local hs = head.frame:GetScale()
                        for _, id in ipairs(chain) do
                            local e = EntryById(r, id)
                            if e and e.frame and math.abs(
                                    e.frame:GetScale() - hs) > 0.001 then
                                ApplyStripScale(head, hs)
                                break
                            end
                        end
                    end
                end
            end
            LayoutStrip()
        end
        bar:SetScript("OnUpdate", function(self)
            if self.dragging then DragUpdate(self) end
        end)
        IGOLD._snapWatcherFrame = ev
        ev:SetScript("OnUpdate", function(_, elapsed)
            if bar.dragging then return end
            acc = acc + (elapsed or 0)
            if acc < 0.25 then return end
            acc = 0
            local r = Registry()
            for _, e in ipairs(r) do
                if e.frame and e.frame.dragging then return end
            end
            local parts = {}
            for _, e in ipairs(r) do
                parts[#parts + 1] = tostring(e.id)
                    .. (EntryShown(e) and ":1" or ":0")
                    .. ":" .. tostring(e.frame
                        and type(e.frame.stripAnchor) == "table"
                        and e.frame.stripAnchor.id or nil)
                    .. ":" .. tostring(e.frame
                        and e.frame.stripSide or nil)
                    .. ":" .. (EntrySnapOn(e) and "1" or "0")
                    .. ":" .. string.format("%.3f",
                        e.frame and e.frame:GetScale() or 1)
            end
            local sig = table.concat(parts, "|")
            local owner = BarStripOwnerId(r)
            if sig ~= lastSig or owner ~= lastOwner then
                -- First tick included (reload race, live
                -- 2026-12-30): every bar inits inside the
                -- 0.25s watcher window, so a peer that
                -- registered after us is already standing
                -- at our first tick. Skipping that tick
                -- marked it known and the pending saved
                -- claim never seated -- strip position
                -- lost. Gate is the empty known set then,
                -- so BarSeatGate seats pending claims;
                -- a deliberate detach before first tick
                -- already cleared its claim in SaveOwn.
                local gate = knownIds
                lastSig, lastOwner = sig, owner
                if not InCombat() and owner == "IGOLD" then
                    ManageStrip(r, gate)
                elseif not InCombat() then
                    -- Non-owner: seat only our own pending
                    -- saved claim; layout stays owner's
                    -- write, pre-snap stays owner's call.
                    local st = SnapState()
                    if st and (st.prev or st.next
                            or st.slotPrev or st.slotNext) then
                        SeatOwn(gate)
                    end
                end
                knownIds = {}
                for _, e in ipairs(r) do
                    knownIds[e.id] = true
                end
            end
        end)
    end
    return barEntry
end
IGOLD.InitSnapBar = InitSnapBar
IGOLD._snapDragStart, IGOLD._snapDragStop = DragStart, DragStop

function IGOLD.CreateAnchor()
    if IGOLD.anchor then return IGOLD.anchor end
    local bar = CreateFrame("Button", "IdealGoldOverviewLiveDisplayBar", UIParent, "BackdropTemplate")
    bar:SetSize(90, ANCHOR_HEIGHT)
    bar:SetFrameStrata("HIGH")
    bar:SetFrameLevel(10)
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

    -- Plain drag (SOP section 28, IDATA Bar.lua shape):
    -- under break distance strip moves as one, past it
    -- breaks loose, back under rejoins. Combat locked.
    bar:RegisterForDrag("LeftButton")
    bar:SetScript("OnDragStart", IGOLD._snapDragStart)
    bar:SetScript("OnDragStop", function(self)
        IGOLD._snapDragStop(self)
        IGOLD.RefreshAnchor()
    end)
    bar:SetScript("OnClick", function(self, button)
        if button == "RightButton" then
            IGOLD.ToggleOptionsMenu(self)
            return
        end
        if button ~= "LeftButton" then return end
        if rawget(self, "dragMoved") then
            self.dragMoved = false
            return
        end
        IGOLD.TogglePanel()
    end)
    IGOLD.HoverTooltip(bar, "ANCHOR_CURSOR", function(tooltip)
        IGOLD.BuildTooltip(tooltip, true)
    end)

    -- Scale before point (IMOB InitBar order): saved
    -- point offsets are in frame-scale units.
    local ui = IGOLD.UI()
    if ui and type(ui.barScale) == "number" and ui.barScale > 0 then
        bar:SetScale(ClampBarScale(ui.barScale))
    end
    IGOLD.ApplySavedPoint(bar)
    IGOLD.anchor = bar
    IGOLD.RefreshAnchor()
    InitSnapBar(bar)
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
    { "1.1.5", "The gold bar now snaps end to end with other Ideal bars into one strip. Drag the left end to move the strip; drag a bar away to break it loose or rearrange it, then drop to seat it. Hiding a piece closes the gap. Turn it off with Snap to other Ideal bars in Settings or the right-click menu, and Lock bar there stops the bar being dragged. Money now shows gold, silver and copper coin icons everywhere instead of coloured letters." },
    { "1.1.4", "The character you are logged into now sits at the top of the character list." },
    { "1.1.3", "Character names in the tooltip now wear their class colours. Other-faction characters stay hidden unless you tick Show other faction in Settings, where you can also remove a character you no longer have." },
    { "1.1.2", "About page addresses now sit in gold copy boxes, and the minimap coin sits cleaner in its ring." },
    { "1.1.1", "The Titan Panel right-click menu now wears the same solid dark background as every other IGOLD menu." },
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
    local barTick = MakeTick(2, -31, "Show bar")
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

    -- Snap to other Ideal bars (v1.1.5, SOP section 28): on by
    -- default; off, the bar never grabs and is never grabbed.
    -- Same store as the right-click menu tick.
    local snapTick = MakeTick(2, -85, "Snap to other Ideal bars")
    snapTick:SetScript("OnClick", function()
        IGOLD.ToggleSnap()
        panel.refreshSettings()
    end)
    panel.snapTick = snapTick

    -- Lock bar (SOP section 28 Option B, IDATA
    -- Panel.lua 724): locked bar cannot be dragged or
    -- broken loose; panel face of the mirror-menu
    -- tick, one write path SetBarLocked. Default off.
    local lockTick = MakeTick(268, -85, "Lock bar")
    lockTick:SetScript("OnClick", function()
        IGOLD.ToggleBarLock()
        panel.refreshSettings()
    end)
    panel.lockTick = lockTick
    panel.tooltipHeading = SettingsHeading(-121, "Tooltip")
    local tooltipNote = settings:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    tooltipNote:SetPoint("TOPLEFT", settings, "TOPLEFT", 2, -141)
    tooltipNote:SetText("Ticked lines show in the tooltip.")
    tooltipNote:SetTextColor(0.92, 0.90, 0.84)
    panel.tooltipNote = tooltipNote

    -- One tick per tooltip row, in tooltip order, down the left
    -- column then the right. All default on (absent key = shown).
    local tooltipTicks = {}
    for i, row in ipairs(IGOLD.TOOLTIP_ROWS) do
        local col = (i > 5) and 268 or 2
        local rowIndex = (i > 5) and (i - 6) or (i - 1)
        local tick = MakeTick(col, -163 - rowIndex * 27, row.label)
        tick.rowKey = row.key
        tick:SetScript("OnClick", function()
            IGOLD.ToggleTooltipRow(row.key)
            panel.refreshSettings()
        end)
        tooltipTicks[row.key] = tick
    end
    panel.tooltipTicks = tooltipTicks
    panel.charactersHeading = SettingsHeading(-299, "Characters")
    local selectedKey, selectedName
    local pickBtn = CreateFrame("Button", nil, settings, "BackdropTemplate")
    HouseBackdrop(pickBtn, 0.23, 0.06, 0.05, HOUSE_EDGE)
    HouseHighlight(pickBtn); HousePushed(pickBtn)
    pickBtn:SetSize(220, 24)
    pickBtn:SetPoint("TOPLEFT", settings, "TOPLEFT", 2, -319)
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
        snapTick.mark:SetShown(IGOLD.SnapEnabled())
        lockTick.mark:SetShown(IGOLD.BarLocked())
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
    if IGOLD.VERSION:find("-T", 1, true) and DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage("|cffffd200TEST BUILD RUNNING: IGOLD " .. IGOLD.VERSION .. "|r")
    end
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
