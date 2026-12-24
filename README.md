# Ideal Gold Overview, Live Display

**Status:** 1.0.0 — first release, live-tested on WoW Forever.

Author: Thaxtin, author of the Ideal addon family. MIT License — Copyright (c) 2026 Thaxtin (see `LICENSE`).

A featherweight gold tracker for World of Warcraft Forever. It shows your current character's gold — on its own small bar, on Titan Panel, or both — coloured by whether you're up or down on the day, with a tooltip that breaks down today, yesterday, the week, the month, and every character's balance.

## The bar

- The standalone bar shows your gold and nothing else, sized to fit it. A brand-new character shows 0g 0s 0c.
- First install, it appears in the middle of your screen with "Shift left click to move" written on it. That note disappears the first time you move it.
- **Shift-left-click** drags the bar. **/igold** hides or unhides the bar.
- Left-click the bar (or the Titan button, or the minimap coin) to open or close the panel — What's New, Settings and About. The Settings tab chooses which lines the tooltip shows.
- The tooltip on the bar carries the same two reminders.

## Titan Panel

If you run Titan Panel, IGOLD also appears there as a plugin — same numbers, same tooltip (without the bar's movement reminders, which don't apply there). Right-click opens options — Show gold bar, Characters and Total ticks — inside Titan's own menu.

Hid the bar and can't remember how to get it back? Right-click either button and tick Show gold bar — or type /igold.

## The minimap button

A gold coin button sits on the minimap ring. Left click opens or closes the panel;
left click and hold drags the coin around the ring; right click opens
options (Show gold bar, Characters, Total). The button's own hide option
is the "Minimap button" tick in the panel's Settings tab (`/igold button`
opens the panel, where the tick is).

## Commands

- `/igold` — hide or unhide the gold bar
- `/igold button` — open the panel (the minimap button's hide tick is there)
- `/igold help` — the full list in chat

## Install

Copy the `IdealGoldOverviewLiveDisplay` folder into your WoW Forever
`Interface/AddOns/` folder (the `_forever_` client's AddOns folder)
and enable it on the character screen.

## Reporting a problem

Reporting a problem? Copy this and fill it in — and post it in CurseForge Comments:
Version:
What happened:
What you expected instead:
Screenshot or error text, if you have it:
Standalone bar, Titan button, or both:
