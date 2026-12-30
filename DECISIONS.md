# Vault Manager — Standing Decisions

Decisions made with the user that still apply. Newest context first within each section. Change a line here only when the user decides otherwise.

## Prices (2.0)
* The **newest AH price known in the guild wins**, whether it is the own auction addon's price or one shared by a member.
* Only members with a price addon publish prices; the vendor price is never shared as an AH price.
* **Vendor price only as last resort** (no AH price anywhere in the guild): marked with an orange `*` in the Vault, named in the tooltip, and the officer must confirm before approving.
* Prices of auction addons that do not report their age (TSM, Aux, Auctioneer, Auctionator without age data) are dated to the account's **last auction house visit**, never "now"; without a visit they are used locally but not shared (user, 2026-12-20: the addon is used by other guilds too, assume the conflict happens).
* **No age limit** on shared prices; the tooltip shows who shared it and how old it is.
* The price is locked at approval (now from the shared price list).
* **Member price per item:** officers (all of them) choose tab default, 0%, 25%, 50% or 75% of AH per item. One rule per item for **all tabs**; it overrides the tab rule, a locked tab stays locked. Only officers see the control and the marker; members see the resulting price.
* **0% means the guild pays everything:** the member owes nothing and it does not count against the member in the Ranking (unlike a Free-for-All tab, which debits the full value).
* A changed item price applies to requests **not yet approved**; approved requests keep their locked price.
* Default tab rule for the guild is 50% of AH (whole gold, min 1g); tab rules stay configurable per guild.

## Guild expenses on requests (2.0.1)
* Officers can mark an item request **Guild pays** (before approval or after delivery): the member owes 0g and the full value goes on GUILD; there is no category to pick (see below). A *Paid* already recorded on that request is removed.
* **One category "Guild expense"** (user, 2026-12-22): Raid, Member and Tabs are merged everywhere on the GUILD account. Clean-out keeps its own label. The Raid/Member purpose on a Guild Need is not a Ledger category and stays.
* **Write Off stays** next to Guild pays: it is for a member who should have paid and did not (marked [UNPAID]); Guild pays is a planned guild expense with no mark on the member.

## Notices (2.0)
* Important messages go to **Notices** instead of only chat; a **short chat line is kept** as well.
* The **newest 50 notices are stored per character** (survive logout); the same message within 10 minutes replaces the earlier one.
* The popup window opens by itself **only in rest areas** (`IsResting()`: cities, inns; works at max level), **never in combat, dungeons or raids**; otherwise it waits.
* Each user chooses in Settings: **popups** (default) **or indicator only** (header `Notices (n)` button and gold `!` on the minimap button).
* Direct feedback on a click and error messages stay plain chat lines.
* The window is our own frame, not a Blizzard StaticPopup.
* The window has three parts: **For you** (own tasks: debt, approved requests, approved Guild Needs offers), **Officer to-do** (officers only, its own part) and **News**.
* **News is shown once** (then history); **tasks stay until they are done** (worked out from the data, no clicking away).
* "New request" news disappears once the request is handled, so it never looks like a new one (user, 2026-12-30).
* The window pops up for new news, for a new task, and **once per login** when tasks are open.
* Officer tasks: shared ones (approvals, withdrawals, Guild Needs offers/payouts) for all officers; personal ones (requests you withdrew, member payments you hold, reset for the GM) only for that officer.
* **Two popup settings:** *Notice popups* (news and own tasks) and *Officer to-do popups* (officer tasks and officer news).
* New Guild Needs and a new Guild Bank tab are news for all members.
* Tasks are checked when data changes (synced request/offer, bank log read, own action) and otherwise at most every 60 seconds in rest areas.
* The window shows a short note at the bottom that the settings decide when it opens.

## UI and popups
* Never write `dlg.data =` on Blizzard StaticPopups; pass data as the 4th argument of `StaticPopup_Show` (avoids taint / "blocked" errors). A test checks this.
* An officer withdrawing their own request without enough gold in their bags gets no "pay now" popup, only a notice to pay later with *Paid*.
* When another addon (e.g. EllesmereUI) has taken over the minimap button, Vault Manager does not move it; drag and *Reset Position* still force it.
* **UI simplification (2.0.1):** tab names Vault, Requests, Guild Needs, Ledger, Ranking, Roster, Settings. Members see their own requests first, other members' requests in one closed section. Members do not see officer settings or guild configuration; sync/maintenance sits under a closed *Advanced* section. Request rows show only the next step plus Cancel/Reject; rare actions go under a "..." menu. *Scan Now* only at the open bank. Ledger: one *+ Add Entry* button; entry buttons (Reassign/Pair/X) always shown at full strength, no hover show/hide or dimming (user, 2026-12-21: hover pop-in and fading were unstable).
* **Member status by hand** (user, 2026-12-25): officers can mark a member Legacy or Active; the mark is shared with the whole guild, wins over the guild list until an officer picks Automatic, and changes only the display (no balances, no rights).
* **Who took what:** both a Ledger view (By member / Newest first / Withdrawals only) and the last 3 withdrawals in the Vault item tooltip.
* Not chosen in the UI review (keep as is unless the user asks): one "..." per Vault row instead of Assign + %, removing *Expand All*, removing the role badge.

## Clean Out (2.0.1 / 2.0.3)
* Officers only. Items under a limit (default 1g AH per item, set in the window) are suggested for the vendor; withdrawals, returns and the sale gold are booked on **GUILD** (category Clean-out), never on the officer.
* **Vendor or AH per line** (user, 2026-12-22): every item in the bank can go to the AH (*Show all items*); the limit only suggests vendor items.
* AH sales are settled **automatically from the "Auction successful" mails**, with a manual *Sold for...* as fallback.
* Only what really came in is booked: the AH cut and **lost deposits of expired auctions are taken off**; the deposit refund on a sale belongs to the officer who paid it.
* Unsold items: on the AH again, to a vendor, or back into the bank (evens out on GUILD).
* Everything taken out stays listed until settled (user, 2026-12-22); worthless items can be marked **Destroy**: they leave the list and no gold is expected. The addon does not delete items itself.

## Clean Out
* Officers only (all officers and the Guild Master), including *Destroy* (user, 2026-12-22: they handle the bank equally).
* Layout (user, 2026-12-22): tick items, then one *Withdraw* menu: For a vendor / For the AH / Destroy (no Vendor/AH button per line). What was taken out sits in its own *Taken out* window and as a personal Officer to-do task in Notices.
* AH sales are read from the AH mails, *Sold for...* by hand as fallback; AH cut and lost deposits are deducted; everything is booked on GUILD (user, 2026-12-22).
* Vault Manager never deletes items: Destroy books the withdrawal on GUILD and the officer deletes the items by hand.

## Withdrawals
* An officer at the bank never withdraws before the session's bank log is read; requests already taken out are completed from the log first.

## Sync and resets
* Guild-wide reset: admin requests, the Guild Master approves; members accept EPOCH only from admins with approval by the **current** Guild Master. If the original approver is no longer GM, re-sends name the current GM (confirmed in game).
* Vault snapshots: only complete scans made at the bank are shared, marked complete plus item entry count; clients refuse newer snapshots without both, never relay incomplete copies and request them again.

## Guild usage (context for texts and features)
* **CoD is blocked** until Blizzard re-enables it (user, 2026-12-27): requests are delivered by trade (paid in the trade) or by plain mail, and then the member puts the gold in the Guild Bank themselves. *Paid* uses that deposit; the officer does not hold it.
* **CoD is opt-in** (user, 2026-12-29): off by default per officer; no amount may ever be left in the mail window unless CoD is really selected. The mail text itself must say how much the member owes (user, 2026-12-29).
* **Ledger and Ranking can be turned off for the whole guild** (user, 2026-12-29): one guild-wide setting. **Off by default for new users**, must be turned on actively; guilds that already use Vault Manager keep both until an admin turns them off (Claude's reading of "new users"). Only hidden, still recorded and synced, because debt, refunds and Guild Needs read the Ledger. Officers keep a debt overview and the full log.
* **Request history is kept** (user, 2026-12-29) and can be viewed by month (this month open, earlier folded) or by member (folded until clicked), also when Ledger and Ranking are off. Kept for one year (chosen by Claude, not confirmed).
* A deposit of **exactly** the owed amount (one request or everything owed) settles the debt without a click; any other amount waits for *Paid* (user, 2026-12-27).
* Any officer can mark gold held by another officer as **Deposited** in Requests (user, 2026-12-27).
* Officers who left the guild are not listed as holding payments in Requests; at most their open amount shows under Legacy Members in the Ledger (user, 2026-12-27).
* Mats go to those who need them, **raid preparation first**: lower-level mats are open for levelling, max-level mats are meant for raid prep.
* Donations need no announcement; the addon records them from the bank log.

## Versioning
* The shared prices + Notices make the next release **2.0.0** (1.6.7 was renamed).
* Release only after in-game testing, unless the user explicitly asks to release untested.
