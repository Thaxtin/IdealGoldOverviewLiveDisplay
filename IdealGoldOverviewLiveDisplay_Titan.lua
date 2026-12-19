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

-- Click dispatch for the Titan button:
--   SHIFT-right-click  toggles the standalone bar (hide / unhide) —
--                      the unhide path for a hidden bar, which cannot
--                      be clicked itself. Never opens Titan's menu.
--   plain left-click   opens the What's New / About panel (core's).
--   plain right-click  Titan's standard plugin menu (below).
--   anything else      nothing.
--
-- The right-click menu: Titan Panel leaves LDB plugins to control
-- their own menus (TitanMenu.lua's own header says so, and
-- TitanLDB.lua builds the registry for an LDB object with NO menu
-- function — so the old TitanPanelRightClickMenu_Toggle path, which
-- resolves to a per-plugin global Prepare function, has nothing to
-- resolve to for an LDB object and the toggle is dead, as proven
-- live on v0.2.0). Titan's current scheme is Titan_Menu:
-- AddContextMenu(frame, gen) builds the root menu and appends the
-- standard control vars itself (the label/icon toggles, right-side,
-- Hide — TitanMenu.lua), so the generator adds NOTHING of IGOLD's
-- own; this feed has no menu items of its own. Fallback: the legacy
-- toggle, guarded, for older Titan builds. Guarded throughout: a
-- silent no-op when Titan is absent, and for every other button.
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

function IGOLD.TitanOnClick(frame, button)
    if button == "RightButton" and IGOLD.ShiftDown() then
        IGOLD.ToggleAnchor()
        return
    end
    if button == "LeftButton" then
        if IGOLD.ShiftDown() then return end
        IGOLD.TogglePanel()
        return
    end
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

-- The Titan tooltip: the core's shared rows, plus ONE line of this
-- button's OWN. The Titan button's shift-right-click toggles the
-- standalone bar, and since v0.3.7 its tooltip finally says so. The
-- line lives HERE, not in the core's BuildTooltip: it documents this
-- button's control, and the bar's tooltip carries only the bar's own
-- controls (S27). The button never disappears, so the claim is true
-- on this surface in every state — unlike the bar's own toggle,
-- which v0.3.7 removed for exactly that reason.
local function TitanTooltip(tooltip)
    IGOLD.BuildTooltip(tooltip)
    if tooltip and tooltip.AddLine then
        -- The standard pair (the no-one-click rule, Thaxtin's
        -- wording): the left click's destination, then "Options"
        -- for the right click's menu — then this button's own
        -- third gesture as its own line.
        tooltip:AddLine("Left click: open or close the Ideal Gold Overview, Live Display panel", 0.7, 0.7, 0.7)
        tooltip:AddLine("Right click: Options", 0.7, 0.7, 0.7)
        tooltip:AddLine("Shift right click to hide or unhide the gold bar", 0.7, 0.7, 0.7)
    end
end

-- Register the LDB feed — only when Titan Panel is present. With no
-- Titan, nothing is registered and the standalone bar stands alone.
function IGOLD.RegisterTitanFeed()
    if not TitanPresent() then return end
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
    EnsureIdealCategory()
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
        label = "IGOLD",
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
    end
end
