# Ideal Gold Overview, Live Display — Changelog

## 0.3.14 — 2026-12-19

- The panel clicks toggle: the bar, the minimap coin and the Titan
  button now close the panel as well as open it — the same click
  map on both buttons, as the rest of the family runs.
- The scrollbars' range is computed from the page's own heights
  instead of the client's scroll bookkeeping, which read empty at
  every moment that mattered — the bar now shows from first open.

## 0.3.13 — 2026-12-19

The panel and minimap round, all from live use:

- The panel grows to the family size floor: 560 wide, at least 450
  tall (it opened at 470×320).
- The minimap coin is simplified: left click opens the panel, left
  click and hold drags it, right click hides or unhides the gold
  bar. Its right-click menu is gone, and its hide option is a
  "Minimap button" tick in the panel — the tick is the only hide.
- The About page's scrollbar shows from the moment the page opens
  and stays while the page is up.
- The coin's tooltip lists its clicks in order (the two left-click
  lines together, then the right-click line).

## 0.3.12 — 2026-12-19
- New: a minimap button — a gold coin on the minimap's ring. Left-click it to hide or unhide the gold bar; right-click and hold to drag it around the ring (where you leave it is where it stays). Its tooltip shows the same gold breakdown as the bar, plus its own controls. To hide the button itself: /igold button (the same command brings it back). Thaxtin's direction — it reverses the addon's original no-minimap-button call; players expect a minimap button.

## 0.3.11 — 2026-12-19
- Footer shortened to one line that fits inside the panel: "An Ideal addon by Thaxtin — Ideal Gold Overview, Live Display (/igold)". The other Ideal addons are listed on the About page, not the footer (Thaxtin's ruling; the 0.3.10 footer ran past the panel's edges, his live catch).
- The title now fits its header: IGOLD's full name is the family's longest, and at the standard size the version's tail ran under the X (Thaxtin's live catch). The title steps its size down only until the whole name and version sit clear of the X — same lettering, same form.
- The Titan button's tooltip now says "hide or unhide the gold bar" — the bar it means is IGOLD's own gold bar, not Titan's bar.

## 0.3.10 — 2026-12-19
- The panel takes the full family standard — the same basics the other Ideal panels ship. The What's New / About tabs are house buttons in the family colours, with a gold line under the tab you are on and the other tab dimmed, and the labelled Close button at the bottom is gone: the X in the top-right corner closes the panel now (Esc still works too).
- A tagline sits under the title: "Your gold, day by day."
- The About page is laid out in spaced blocks instead of one packed page of text, and its family section now lists only the published Ideal addons — Ideal Reminder System and Ideal Dungeon Level Explorer. It has a visible scrollbar on its right edge, which hides itself when the whole page fits, and the About always opens at its own top.
- The footer along the bottom now names the other published Ideal addons as well: "Also: Ideal Reminder System (/irs)" and "Also: Ideal Dungeon Level Explorer (/idle)".

## 0.3.9 — 2026-12-19
- Panel rebuilt to the family spec (Thaxtin's live catches on 0.3.8): the panel now drags like its siblings', the What's New / About tabs and the Close button are drawn buttons with the house face and gold edge, and the About page is completed from the family master — the licence line, the other Ideal addons, and the pointer to the What's New tab.
- About scrolls (Thaxtin's ruling): with all eight family entries the completed About outgrew the panel, so the About page now scrolls with the mouse wheel — the full family text stays whole, at the panel's usual size. (IGUI's scrolling pages are the family precedent.)
- Watermark settlement (HQ): the ghosted panel watermark is the Ideal mark again. HQ retracted its 0.3.7 gate catch and filed the carve-out — the coloured seal's opaque crimson field can't ghost, so panel watermarks carry the mark (as IRS's and IDLE's panels do); the seal stays as the Titan / AddOns-list icon.

## 0.3.8 — 2026-12-19
- Fixed (HQ gate catch on 0.3.7): the panel's ghosted watermark carried the black-and-white mark, which is Lab-only — player-facing surfaces carry the coloured family seal. The watermark now uses the coloured IdealSeal that already ships with the addon, and the unused mark file no longer ships.

## 0.3.7 — 2026-12-19
- Simpler controls (Thaxtin's call): the gold bar's own shift-right-click hide is gone — /igold hides or unhides the bar, and a chat line at login says so. The Titan button keeps its shift-right-click toggle, and its tooltip now states it.

## 0.3.6 — 2026-12-19
- Wording: the README, the panel's Controls line, the About notes and the addon list description claimed the bar's shift-right-click could bring the bar back; they now match the tooltip — shift-right-click hides the bar; /igold unhides it.

## 0.3.5 — 2026-12-19
- Tooltip wording corrected (Thaxtin's catch, his words): the gold bar's tooltip now reads "Shift right click to hide /igold to unhide". The old line claimed shift-right-click would unhide the bar too — it can't; a hidden bar takes no clicks, and /igold is the way back.

## 0.3.4 — 2026-12-18
- The What's New / About panel now wears the family surface it shares with IDLE and IRS: the drawn banner plate behind the title, the Ideal seal ghosted behind the text, and the title set in Cinzel.
- The panel now grows to fit its text — the What's New page no longer runs over the bottom of the panel.
- New: /igold reset puts the gold bar back in the centre of the screen.
- A saved bar position is now validated when it loads; one that no longer checks out is set aside and the bar starts centred instead.
- Note: the new banner, seal and font files need one full game restart before they show.

## 0.3.3 — 2026-12-18
- Fixed: the "Ideal" category now actually files in Titan's plugin menu — v0.3.2 wrote the display name to a list Titan doesn't read; fixed to Titan's documented locale route.

## 0.3.2 — 2026-12-18
- Titan Panel: IGOLD now files under a new "Ideal" category in Titan's plugin menu — the first of the Ideal addons to do so (the family pilot).

## 0.3.1 — 2026-12-16
- Fixed the login error on clients without Titan — the bar and panel now create their backgrounds the way this client requires.

## 0.3.0 — 2026-12-15
- IGOLD no longer needs Titan Panel. The core is now a small standalone bar showing your current character's gold, coloured by the day's net — auto-sized to the amount (a new character shows 0g 0s 0c).
- First install, the bar sits in the middle of the screen with "Shift left click to move" on it; the note disappears after the first move. Shift-left-click drags, shift-right-click hides/unhides. No auto-hide, ever.
- The Titan Panel plugin is now a separate piece that reads from the core — same numbers, same tooltip (without the bar's movement reminders). Shift-right-click on the Titan button also hides/unhides the bar.
- New What's New / About panel, opened by left-clicking the bar or the Titan button.
- Titan's plugin list now shows the full name, and both tooltips open with "IGOLD 0.3.0".

## 0.2.5 — 2026-12-14
- Daily records older than about two years are now pruned at login, so the saved data stays lean.

## 0.2.4 — 2026-12-14
- Quiet diagnostic notes for odd readings (kept in the addon's saved data, capped, anomalies only), and hardening against unreadable game values.

## 0.2.3 — 2026-12-13
- Fixed: right-clicking the Titan button left the hover tooltip sitting in front of Titan's menu.

## 0.2.2 — 2026-12-13
- Fixed: IGOLD now files under Information in Titan's plugin list, with its version showing.

## 0.2.1 — 2026-12-13
- Fixed: right-click on the Titan button now opens Titan's standard menu.

## 0.2.0 — 2026-12-13
- The bar now shows your total gold, coloured green or red by the day's net.
- Tooltip gained Starting gold, Session, Per hour, and an all-characters total.

## 0.1.0 — 2026-12-13
- First build: daily gold tracking as a Titan Panel / data-broker plugin.
