-- Ideal Gold Overview, Live Display — IdealGoldOverviewLiveDisplay.lua
-- A featherweight LibDataBroker data source whose only job is showing
-- DAILY gold — today's net — on Titan Panel (or any LDB display).
-- No window, no minimap button, no settings.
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
IGOLD.VERSION = "0.2.5" -- must match the .toc Version; display reads the .toc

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

-- A per-hour rate coloured like a net, with the "/hr" inside the colour.
function IGOLD.ColourPerHour(copper)
    copper = tonumber(copper) or 0
    if copper > 0 then
        return "|cff33ff33+" .. IGOLD.FormatMoney(copper) .. "/hr|r"
    elseif copper < 0 then
        return "|cffff3333" .. IGOLD.FormatMoney(copper) .. "/hr|r"
    end
    return IGOLD.FormatMoney(0) .. "/hr"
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
local LOG_CAP = 50

function IGOLD.LogAnomaly(kind, message)
    pcall(function()
        if not IGOLD.db then return end
        if type(IGOLD.db.log) ~= "table" then IGOLD.db.log = {} end
        local log = IGOLD.db.log
        log[#log + 1] = {
            v = DisplayVersion(),
            d = IGOLD.TodayKey(),
            k = tostring(kind),
            m = tostring(message),
        }
        while #log > LOG_CAP do table.remove(log, 1) end
    end)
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
-- existing DB keeps every character record it already holds.
-- ---------------------------------------------------------------------------
local DEFAULTS = { characters = {}, log = {} }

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
    CheckDateKey()
    IGOLD.PruneDaily()
    return IGOLD.db
end

-- Character key: the GUID the game can't rename. UnitName is the
-- fallback if a GUID is ever nil. NEVER the realm string.
function IGOLD.GetCharKey()
    if type(UnitGUID) == "function" then
        local guid = IGOLD.PlainValue(UnitGUID("player"), "UnitGUID")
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
            lastBalance = (type(GetMoney) == "function" and IGOLD.PlainValue(GetMoney(), "GetMoney")) or 0,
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
-- The LDB feed: a data source (not a launcher). Its text IS the product.
-- ---------------------------------------------------------------------------
-- The bar text (build two, Thaxtin's call): the current character's
-- TOTAL gold — the balance itself — coloured by today's bucket: green
-- on a plus day, red on a minus day, plain at zero. The bucket stays
-- the only source for the colour's NET; the balance is a reading.
function IGOLD.BarText()
    local record = nil
    if IGOLD.db then record = IGOLD.GetRecord(false) end
    local balance
    if record and record.lastBalance ~= nil then
        balance = record.lastBalance
    elseif type(GetMoney) == "function" then
        balance = IGOLD.PlainValue(GetMoney(), "GetMoney") or 0
    else
        balance = 0
    end
    local net = IGOLD.TodayNet(record)
    if net > 0 then
        return "|cff33ff33" .. IGOLD.FormatMoney(balance) .. "|r"
    elseif net < 0 then
        return "|cffff3333" .. IGOLD.FormatMoney(balance) .. "|r"
    end
    return IGOLD.FormatMoney(balance)
end

-- ONE function owns the bar text everywhere it is set. Safe to call
-- before the feed is registered and before the DB exists.
function IGOLD.UpdateText()
    if IGOLD.dataObject then
        IGOLD.dataObject.text = IGOLD.BarText()
    end
end

function IGOLD.BuildTooltip(tooltip)
    if not tooltip or not tooltip.AddLine then return end
    local record = IGOLD.GetRecord(false)
    tooltip:AddLine(IGOLD.NAME .. " " .. DisplayVersion())
    tooltip:AddDoubleLine("Today", IGOLD.ColourNet(IGOLD.TodayNet(record)), 1, 1, 1, 1, 1, 1)
    local dayStart = 0
    if record and record.dayStart then
        dayStart = record.dayStart[IGOLD.TodayKey()] or 0
    end
    tooltip:AddDoubleLine("Starting gold", IGOLD.FormatMoney(dayStart), 1, 1, 1, 1, 1, 1)
    tooltip:AddDoubleLine("Yesterday", IGOLD.ColourNet(IGOLD.YesterdayNet(record)), 1, 1, 1, 1, 1, 1)
    tooltip:AddDoubleLine("This week", IGOLD.ColourNet(IGOLD.WeekNet(record)), 1, 1, 1, 1, 1, 1)
    tooltip:AddDoubleLine("This month", IGOLD.ColourNet(IGOLD.MonthNet(record)), 1, 1, 1, 1, 1, 1)
    tooltip:AddDoubleLine("Session", IGOLD.ColourNet(IGOLD.SessionNet()), 1, 1, 1, 1, 1, 1)
    local perHour = IGOLD.PerHourNet()
    if perHour ~= nil then
        tooltip:AddDoubleLine("Per hour", IGOLD.ColourPerHour(perHour), 1, 1, 1, 1, 1, 1)
    end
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
    -- Every character the addon has seen, current one included (S3).
    local total = 0
    for _, rec in ipairs(rows) do total = total + (rec.lastBalance or 0) end
    tooltip:AddDoubleLine("Total — all characters (last known)", IGOLD.FormatMoney(total), 1, 1, 1, 1, 1, 1)
    tooltip:AddLine("Today counts from first sight each day.", 0.7, 0.7, 0.7)
end

-- Right-click: Titan Panel leaves LDB plugins to control their own
-- menus (TitanMenu.lua's own header says so, and TitanLDB.lua builds
-- the registry for an LDB object with NO menu function — so the old
-- TitanPanelRightClickMenu_Toggle path, which resolves to a
-- per-plugin global Prepare function, has nothing to resolve to for
-- an LDB object and the toggle is dead, as proven live on v0.2.0).
-- Titan's current scheme is Titan_Menu: AddContextMenu(frame, gen)
-- builds the root menu and appends the standard control vars itself
-- (the label/icon toggles, right-side, Hide — TitanMenu.lua), so the
-- generator adds NOTHING of IGOLD's own; this feed has no menu items
-- of its own. Fallback: the legacy toggle, guarded, for older Titan
-- builds. Guarded throughout: a silent no-op on any other LDB
-- display, when Titan is absent, and for every other button.
--
-- Before the menu opens, the hover tooltip is hidden (live fix,
-- v0.2.3): on v0.2.2 the menu opened BEHIND the still-visible hover
-- tooltip and was finicky to bring to the front. Titan 9.3.7 shows
-- LDB hovers in its own TitanPanelTooltip frame, not GameTooltip,
-- and Titan's own plugin click handler hides that frame on click
-- (TitanTemplate.lua ends Titan_G.plugins.OnClick with
-- TitanPanelTooltip:Hide()) — the first hide below mirrors Titan's
-- native behaviour. The second hide covers non-Titan LDB displays,
-- which show our OnTooltipShow in the plain GameTooltip. Both hides
-- are guarded: silent no-ops wherever the frame doesn't exist.
local function EmptyMenuGenerator() end

function IGOLD.OnFeedClick(frame, button)
    if button ~= "RightButton" then return end
    local titanTooltip = TitanPanelTooltip
    if titanTooltip and type(titanTooltip.Hide) == "function" then
        titanTooltip:Hide()
    end
    local gameTooltip = GameTooltip
    if gameTooltip and type(gameTooltip.Hide) == "function" then
        gameTooltip:Hide()
    end
    local titanMenu = Titan_Menu
    if type(titanMenu) == "table" and type(titanMenu.AddContextMenu) == "function" then
        titanMenu.AddContextMenu(frame, EmptyMenuGenerator)
        return
    end
    local toggle = TitanPanelRightClickMenu_Toggle
    if type(toggle) == "function" then toggle(frame) end
end

local function RegisterFeed()
    if not LibStub then -- LibStub is a callable table, not a function
        IGOLD.LogAnomaly("ldb", "LibStub unavailable; feed not registered")
        return
    end
    local ok, LDB = pcall(LibStub, "LibDataBroker-1.1", true)
    if not ok or not LDB or not LDB.NewDataObject then
        IGOLD.LogAnomaly("ldb", "LibDataBroker-1.1 unavailable; feed not registered")
        return
    end
    local existing = LDB:GetDataObjectByName(IGOLD.NAME)
    if existing then
        IGOLD.dataObject = existing
        return
    end
    -- The object is BORN with the real bar text (S5): the record and
    -- balance are initialised before this runs at login, so there is
    -- no placeholder for Titan's create-then-subscribe ordering to
    -- strand on the bar after a /reload.
    IGOLD.dataObject = LDB:NewDataObject(IGOLD.NAME, {
        type = "data source",
        -- TitanLDB looks up this plugin's .toc metadata (X-Category,
        -- Version, Notes) under obj.tocname or the object name; the
        -- object name is the full display name, not the folder name,
        -- so without tocname every lookup misses (TitanLDB.lua).
        tocname = "IdealGoldOverviewLiveDisplay",
        text = IGOLD.BarText(),
        label = "IGOLD",
        icon = "Interface\\Icons\\INV_Misc_Coin_02",
        OnTooltipShow = function(tooltip) IGOLD.BuildTooltip(tooltip) end,
        OnClick = function(frame, button) IGOLD.OnFeedClick(frame, button) end,
    })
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
        IGOLD.Print(DisplayVersion() ..
            " — today's net: " .. IGOLD.FormatMoney(IGOLD.TodayNet(record)) ..
            ". Enable it on Titan Panel; there is nothing to set up.")
    end
end

-- ---------------------------------------------------------------------------
-- Events: one frame, four events, nothing else. PLAYER_ENTERING_WORLD
-- is the S5 re-assert: it re-sets the bar text through the same single
-- UpdateText, after Titan has subscribed to the feed, so a /reload can
-- never leave the bar stranded on a stale reading.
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
    elseif event == "PLAYER_MONEY" then
        IGOLD.OnMoneyChanged()
    end
end)
IGOLD.frame = frame
