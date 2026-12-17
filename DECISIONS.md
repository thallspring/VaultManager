# Vault Manager — Standing Decisions

Decisions made with the user that still apply. Newest context first within each section. Change a line here only when the user decides otherwise.

## Prices (2.0)
* The **newest AH price known in the guild wins**, whether it is the own auction addon's price or one shared by a member.
* Only members with a price addon publish prices; the vendor price is never shared as an AH price.
* **Vendor price only as last resort** (no AH price anywhere in the guild): marked with an orange `*` in the Vault, named in the tooltip, and the officer must confirm before approving.
* **No age limit** on shared prices; the tooltip shows who shared it and how old it is.
* The price is locked at approval (now from the shared price list).
* Default tab rule for the guild is 50% of AH (whole gold, min 1g); tab rules stay configurable per guild.

## Notices (2.0)
* Important messages go to **Notices** instead of only chat; a **short chat line is kept** as well.
* The **newest 50 notices are stored per character** (survive logout); the same message within 10 minutes replaces the earlier one.
* The popup window opens by itself **only in rest areas** (`IsResting()`: cities, inns; works at max level), **never in combat, dungeons or raids**; otherwise it waits.
* Each user chooses in Settings: **popups** (default) **or indicator only** (header `Notices (n)` button and gold `!` on the minimap button).
* Direct feedback on a click and error messages stay plain chat lines.
* The window is our own frame, not a Blizzard StaticPopup.

## UI and popups
* Never write `dlg.data =` on Blizzard StaticPopups; pass data as the 4th argument of `StaticPopup_Show` (avoids taint / "blocked" errors). A test checks this.
* An officer withdrawing their own request without enough gold in their bags gets no "pay now" popup, only a notice to pay later with *Paid*.
* When another addon (e.g. EllesmereUI) has taken over the minimap button, Vault Manager does not move it; drag and *Reset Position* still force it.

## Sync and resets
* Guild-wide reset: admin requests, the Guild Master approves; members accept EPOCH only from admins with approval by the **current** Guild Master. If the original approver is no longer GM, re-sends name the current GM (confirmed in game).
* Vault snapshots: only complete scans made at the bank are shared, marked complete plus item entry count; clients refuse newer snapshots without both, never relay incomplete copies and request them again.

## Guild usage (context for texts and features)
* **Trade is the only delivery way** until Blizzard re-enables CoD; members pay in the trade.
* Mats go to those who need them, **raid preparation first**: lower-level mats are open for levelling, max-level mats are meant for raid prep.
* Donations need no announcement; the addon records them from the bank log.

## Versioning
* The shared prices + Notices make the next release **2.0.0** (1.6.7 was renamed).
* Release only after in-game testing, unless the user explicitly asks to release untested.
