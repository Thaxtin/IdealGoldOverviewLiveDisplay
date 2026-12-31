-- Ideal Gold Overview, Live Display — Titan Panel piece.
-- IdealGoldOverviewLiveDisplay_Titan.lua
--
-- The Titan integration, split out of the core in v0.3.0 and cleaned
-- up: this file reads NO game stat of its own. It never calls
-- GetMoney, never listens for money events, never keeps a number.
-- Everything it shows — the feed's text, the tooltip rows, the click
-- behaviour — is pulled from the CORE's functions (IGOLD.BarText,
-- IGOLD.BuildTooltip, IGOLD.ShowPanel, IGOLD.ToggleAnchor), so there
-- is exactly one source of truth and the two surfaces can never
-- disagree.
--
-- STRUCTURE NOTE (delivery evidence, v0.3.0): Thaxtin's shape is
-- "the Titan piece loads only when Titan Panel is present." The true
-- load-on-demand shape (a companion folder with its own .toc) cannot
-- ship: the pull watcher delivers this repo with its standard :pull
-- shape, which requires a .toc at the repo root and copies the whole
-- root into AddOns\IdealGoldOverviewLiveDisplay as ONE folder — a
-- two-folder root has no root .toc and would be skipped entirely.
-- So the piece lives in its own file inside the one addon folder and
-- SELF-GUARDS completely: when Titan Panel is absent it registers
-- nothing, creates nothing, and no code path in it ever runs.

local _, IGOLD = ...

-- Titan Panel present? Titan_G is Titan's own registry global; the
-- load check is the belt-and-braces second witness. IGOLD declares
-- OptionalDeps: Titan, so when Titan is installed it has fully
-- loaded before this file ever runs.
local function TitanPresent()
    if type(Titan_G) == "table" then return true end
    if type(IsAddOnLoaded) == "function" and IsAddOnLoaded("Titan") then
        return true
    end
    return false
end
IGOLD.TitanPresent = TitanPresent

-- Click dispatch for the Titan button (v1.1.0, settled with
-- Thaxtin 2026-12-22 — the right-click revisit resolved):
--   plain left-click   toggles the panel (core's).
--   plain right-click  the options menu (below): IGOLD's three
--                      frequent ticks inside Titan's standard
--                      plugin menu.
--   SHIFT-right-click  nothing — removed in v1.1.0; it toggled
--                      the bar, and the menu's Show gold bar tick
--                      does that job now, so the extra gesture
--                      had no reason to stay.
--   anything else      nothing.
--
-- The right-click menu: Titan Panel leaves LDB plugins to control
-- their own menus (TitanMenu.lua's own header says so, and
-- TitanLDB.lua builds the registry for an LDB object with NO menu
-- function — so the old TitanPanelRightClickMenu_Toggle path, which
-- resolves to a per-plugin global Prepare function, has nothing to
-- resolve to for an LDB object and the toggle is dead, as proven
-- live on v0.2.0). Titan's current scheme is Titan_Menu:
-- AddContextMenu(frame, gen) builds the root menu (title, divider),
-- calls gen(frame, root, params), then appends the standard
-- control vars itself (the label/icon toggles, right-side, Hide —
-- TitanMenu.lua GenControlVars). Until v1.1.0 the generator added
-- nothing of IGOLD's own; now it adds the three frequent ticks
-- (Show gold bar, Characters, Total) as root:CreateCheckbox
-- entries — the same Blizzard_Menu construction Titan's own
-- GenCheckbox uses (label, isSelected, setSelected) — writing the
-- same stores the Settings ticks write, through the core's toggle
-- functions, so menu, panel and tooltip can never disagree. The
-- coin's menu carries the same three ticks (mirror standard,
-- SOP §17); the minimap hide is in neither menu. Fallback: the
-- legacy toggle, guarded, for older Titan builds. Guarded
-- throughout: a silent no-op when Titan is absent, and for every
-- other button.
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
-- The generator Titan_Menu.AddContextMenu calls with
-- (plugin_frame, root, params): IGOLD's three frequent ticks,
-- then Titan appends its standard block below them.
-- S79 (Thaxtin via HQ, 2026-12-24): Titan menu solid black like
-- every family menu. The LDB feed stays for other broker bars;
-- on Titan, registry.menuTextFunction routes right click through
-- Titan's old UIDropDownMenu helper kit (the IDLE/IMOB route),
-- whose background is the solid dark our own menus wear. The
-- Blizzard_Menu context route (smoke) is no longer used on Titan.
local function PrepareTitanMenu()
    if type(TitanPanelRightClickMenu_AddTitle) == "function" then
        pcall(TitanPanelRightClickMenu_AddTitle, IGOLD.NAME)
    end
    if type(TitanPanelRightClickMenu_AddButton) == "function" then
        local ticks = {}
        -- What-show ticks: every tooltip row, same
        -- words/order as Settings, same stores (peer
        -- shape: IMOB TitanPrepareMenu behaviour ticks).
        for _, row in ipairs(IGOLD.TOOLTIP_ROWS) do
            local key = row.key
            ticks[#ticks + 1] = { "Tooltip: " .. row.label,
              function() return IGOLD.TooltipRowShown(key) end,
              function() IGOLD.ToggleTooltipRow(key)
                  if IGOLD.panel and IGOLD.panel.refreshSettings then
                      IGOLD.panel.refreshSettings() end end }
        end
        ticks[#ticks + 1] = { "Show bar",
              function() return IGOLD.BarShown() end,
              function() IGOLD.ToggleAnchor() end }
        ticks[#ticks + 1] = { "Snap to other Ideal bars",
              function() return IGOLD.SnapEnabled() end,
              function() IGOLD.ToggleSnap() end }
        ticks[#ticks + 1] = { "Lock bar",
              function() return IGOLD.BarLocked() end,
              function() IGOLD.ToggleBarLock() end }
        for _, tick in ipairs(ticks) do
            local info = {}
            -- Cream embedded, same words/order as the bar menu
            -- (copied: IMOB Titan.lua TitanPrepareMenu ticks).
            info.text = "|cffebe6d6" .. tick[1] .. "|r"
            info.checked = tick[2]()
            info.keepShownOnClick = true
            info.func = tick[3]
            pcall(TitanPanelRightClickMenu_AddButton, info)
        end
    end
    -- Plugin display block (SOP section 28; copied: IMOB
    -- Titan.lua TitanPrepareMenu): AddControlVars builds
    -- separator, Show Icon, Show Label Text, Show Colored
    -- Text, Display on Right Side, spacer, Hide from the
    -- registry controlVariables (TitanEnteringWorld turns
    -- ShowColoredText on — TitanLDB defaults it off for LDB
    -- objects). Fallback mirrors IMOB's older-Titan route,
    -- widened with the individual toggle helpers so the
    -- block survives without AddControlVars.
    if type(TitanPanelRightClickMenu_AddControlVars) == "function" then
        pcall(TitanPanelRightClickMenu_AddControlVars, IGOLD.NAME)
    else
        if type(TitanPanelRightClickMenu_AddSeparator) == "function" then
            pcall(TitanPanelRightClickMenu_AddSeparator)
        end
        if type(TitanPanelRightClickMenu_AddToggleIcon) == "function" then
            pcall(TitanPanelRightClickMenu_AddToggleIcon, IGOLD.NAME)
        end
        if type(TitanPanelRightClickMenu_AddToggleLabelText) == "function" then
            pcall(TitanPanelRightClickMenu_AddToggleLabelText, IGOLD.NAME)
        end
        if type(TitanPanelRightClickMenu_AddToggleColoredText) == "function" then
            pcall(TitanPanelRightClickMenu_AddToggleColoredText, IGOLD.NAME)
        end
        if type(TitanPanelRightClickMenu_AddToggleRightSide) == "function" then
            pcall(TitanPanelRightClickMenu_AddToggleRightSide, IGOLD.NAME)
        end
        if type(TitanPanelRightClickMenu_AddCommand) == "function" then
            pcall(TitanPanelRightClickMenu_AddCommand, HIDE or "Hide",
                IGOLD.NAME, "TitanPanelRightClickMenu_Hide")
        elseif type(TitanPanelRightClickMenu_AddHide) == "function" then
            pcall(TitanPanelRightClickMenu_AddHide, IGOLD.NAME)
        end
    end
end
IGOLD.PrepareTitanMenu = PrepareTitanMenu

local function MenuGenerator(_, root)
    if not root or type(root.CreateCheckbox) ~= "function" then return end
    -- Titan-hosted menu keeps Titan's background (scheme defined
    -- HQ 2026-12-24): host frame, flagged gap, never traded for
    -- broker compatibility; our own menus stay solid dark.
    -- IGROW base order, same as PrepareTitanMenu and the own
    -- menu: what-show ticks first, then Show bar, Snap, Lock.
    for _, row in ipairs(IGOLD.TOOLTIP_ROWS) do
        local key = row.key
        root:CreateCheckbox("Tooltip: " .. row.label,
            function() return IGOLD.TooltipRowShown(key) end,
            function()
                IGOLD.ToggleTooltipRow(key)
                if IGOLD.panel and IGOLD.panel.refreshSettings then
                    IGOLD.panel.refreshSettings()
                end
            end)
    end
    root:CreateCheckbox("Show bar",
        function()
            local ui = IGOLD.UI()
            return IGOLD.BarShown()
        end,
        function() IGOLD.ToggleAnchor() end)
    root:CreateCheckbox("Snap to other Ideal bars",
        function() return IGOLD.SnapEnabled() end,
        function() IGOLD.ToggleSnap() end)
    root:CreateCheckbox("Lock bar",
        function() return IGOLD.BarLocked() end,
        function() IGOLD.ToggleBarLock() end)
end
IGOLD.TitanMenuGenerator = MenuGenerator

function IGOLD.TitanOnClick(frame, button)
    if button == "RightButton" and IGOLD.ShiftDown() then
        -- Removed in v1.1.0: shift-right-click does nothing.
        return
    end
    if button == "LeftButton" then
        if IGOLD.ShiftDown() then return end
        IGOLD.TogglePanel()
        return
    end
    if button ~= "RightButton" then return end
    if IGOLD.HideHoverTooltips then IGOLD.HideHoverTooltips() end
    local toggle = TitanPanelRightClickMenu_Toggle
    if TitanPresent() and type(toggle) == "function" then
        toggle(frame)
        return
    end
    -- Other broker bars (S75): no Titan menu route, so the same
    -- solid-dark options menu the bar and coin open, anchored to
    -- the broker button itself.
    if IGOLD.ToggleOptionsMenu then IGOLD.ToggleOptionsMenu(frame) end
end

-- The "Ideal" category (v0.3.2, the family pilot; v0.3.3 fix): Titan's
-- plugin menu files a plugin under a heading only when its category
-- matches an entry in TITAN_PANEL_BUTTONS_PLUGIN_CATEGORY, with the
-- heading text read from the same index of the menu-categories list
-- (Titan.lua's menu build pairs the two lists by index). The catch —
-- the v0.3.2 fault, proven live: that display list is NOT a global.
-- It lives as a field of Titan's AceLocale locale table, and Titan's
-- own TitanGlobal.lua documents adding a category by table.insert
-- into the category global AND into that locale field, reached via
-- LibStub("AceLocale-3.0"):GetLocale(TITAN_ID, true). v0.3.2 read a
-- bare global that does not exist on the real client, got nil, and
-- its coupled guard aborted before EITHER insert — so "Ideal" never
-- became a heading and the plugin, filed under a category with no
-- heading, appeared nowhere in the menu. The registry category
-- itself resolves in TitanLDB as (the .toc X-Category, mapped) OR
-- the LDB object's category field OR "General" — so the .toc
-- carries no X-Category and the object below is born with
-- category = "Ideal"; these inserts give that category a heading
-- to file under. The two inserts are INDEPENDENTLY guarded: either
-- route missing skips only its own insert, silently. The
-- not-already-present check IS the one-time rule — another Ideal
-- addon may have inserted it first, and a /reload must never
-- duplicate it. No saved state.
local function EnsureIdealCategory()
    -- (a) The internal category list: a plain Titan global.
    local cats = TITAN_PANEL_BUTTONS_PLUGIN_CATEGORY
    if type(cats) == "table" then
        local present = false
        for _, c in ipairs(cats) do
            if c == "Ideal" then present = true break end
        end
        if not present then table.insert(cats, "Ideal") end
    end
    -- (b) The display list: a field of Titan's AceLocale locale
    -- table, reached by Titan's documented route. LibStub on this
    -- client is a callable table, so the lookup goes through pcall
    -- exactly as the LibDataBroker lookup below does; silent (true)
    -- so a missing AceLocale yields nil, not an error.
    if LibStub then
        local ok, AceLocale = pcall(LibStub, "AceLocale-3.0", true)
        if ok and AceLocale and type(AceLocale.GetLocale) == "function" then
            local okLocale, locale = pcall(AceLocale.GetLocale, AceLocale,
                _G.TITAN_ID or "Titan", true)
            if okLocale and type(locale) == "table" then
                local menu = locale["TITAN_PANEL_MENU_CATEGORIES"]
                if type(menu) == "table" then
                    local present = false
                    for _, c in ipairs(menu) do
                        if c == "Ideal" then present = true break end
                    end
                    if not present then table.insert(menu, "Ideal") end
                end
            end
        end
    end
end

-- The Titan tooltip: the core's shared rows, plus this button's
-- click lines. The lines live HERE, not in the core's
-- BuildTooltip: they document this button's controls, and the
-- bar's tooltip carries only the bar's own controls (S27). Since
-- v1.1.0 the pair is the whole story — shift-right-click is
-- gone, and plain right click opens the options menu, exactly
-- like the coin (mirror standard).
local function TitanTooltip(tooltip)
    if IGOLD.TooltipSuppressed and IGOLD.TooltipSuppressed() then return end
    IGOLD.BuildTooltip(tooltip)
    if tooltip and tooltip.AddLine then
        tooltip:AddLine("|cffb3b3b3Left click: toggle panel|r")
        tooltip:AddLine("|cffb3b3b3Right click: Options|r")
    end
end

-- Register the LDB feed whenever LibDataBroker is available
-- (S75, standing rule 2026-12-24): the feed is the broker-bar
-- surface, and other data broker bars must find IGOLD even with
-- no Titan installed. Titan-specific dressing (category inserts,
-- menuText rewrite) stays guarded on Titan's presence.
function IGOLD.RegisterTitanFeed()
    if not LibStub then -- LibStub is a callable table, not a function
        IGOLD.LogAnomaly("ldb", "LibStub unavailable; feed not registered")
        return
    end
    local ok, LDB = pcall(LibStub, "LibDataBroker-1.1", true)
    if not ok or not LDB or not LDB.NewDataObject then
        IGOLD.LogAnomaly("ldb", "LibDataBroker-1.1 unavailable; feed not registered")
        return
    end
    -- The category inserts land BEFORE the object is registered, so
    -- the heading exists by the time Titan files the plugin under it.
    if TitanPresent() then EnsureIdealCategory() end
    local existing = LDB:GetDataObjectByName(IGOLD.NAME)
    if existing then
        -- Adopt the object (a /reload keeps LDB's registry): rebind
        -- its callbacks to THIS namespace's core functions and
        -- re-assert the text, so the feed always speaks for the
        -- live core.
        IGOLD.dataObject = existing
        existing.OnTooltipShow = TitanTooltip
        existing.OnClick = function(frame, button) IGOLD.TitanOnClick(frame, button) end
        existing.text = IGOLD.BarText()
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
        -- TitanLDB resolves the registry category as (the .toc
        -- X-Category, mapped) OR this field OR "General". The .toc
        -- carries no X-Category, so this field is what files the
        -- plugin under the "Ideal" heading EnsureIdealCategory adds.
        category = "Ideal",
        text = IGOLD.BarText(),
        label = IGOLD.VERSION:find("-T", 1, true) and "IGOLD |cffff2020T|r" or "IGOLD",
        icon = "Interface\\Icons\\INV_Misc_Coin_02",
        OnTooltipShow = TitanTooltip,
        OnClick = function(frame, button) IGOLD.TitanOnClick(frame, button) end,
    })
end

-- The plugin-list name fix (parked polish, proven shape): TitanLDB
-- sets the registry's menuText from the feed's label ("IGOLD"), and
-- the same label drives the bar text — one field, two surfaces. The
-- plugin list reads menuText live at menu-build time, so rewriting
-- the registry entry (guarded) at entering-world gives the list —
-- and the right-click menu title and TitanConfig header, same field
-- — the FULL name, while the bar keeps its short label.
function IGOLD.TitanEnteringWorld()
    if not TitanPresent() then return end
    local plugins = Titan_G and Titan_G.plugins
    local info = plugins and plugins.info
    local entry = info and info[IGOLD.NAME]
    if type(entry) == "table" then
        entry.menuText = IGOLD.NAME
        entry.menuText_NC = IGOLD.NAME
        entry.menuTextFunction = PrepareTitanMenu
        entry.menuContextFunction = nil
        -- TitanLDB registers LDB objects with ShowColoredText
        -- control OFF (TitanLDB.lua registry), so AddControlVars
        -- would omit Show Colored Text from the Plugin block.
        -- Turn the control on (IMOB's native registry carries
        -- ShowIcon/ShowLabelText/ShowColoredText = true); the
        -- player's saved choice itself is Titan's, untouched.
        if type(entry.controlVariables) ~= "table" then
            entry.controlVariables = {}
        end
        entry.controlVariables.ShowIcon = true
        entry.controlVariables.ShowLabelText = true
        entry.controlVariables.ShowRegularText = true
        entry.controlVariables.ShowColoredText = true
        -- Placement too: AddControlVars only builds Display
        -- on Right Side when this control is on, and a
        -- registry entry rebuilt without it would silently
        -- lose the item (TitanMenu.lua AddToggleRightSide).
        entry.controlVariables.DisplayOnRightSide = true
    end
end
