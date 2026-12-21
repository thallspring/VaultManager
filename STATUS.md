# Vault Manager — Status

Updated 2026-12-21. Read this together with `CLAUDE.md` (how we work) and `DECISIONS.md` (standing decisions).

## Versions
* **Released:** `v2.0.0` (2026-12-19; the user pushes the tag). `main` = 2.0.0.
* **`develop`:** `2.0.1-dev.10` (dev.10: Ledger entry buttons always shown at full strength; dev.9: dimmed until hover, faded unreliably; dev.8: undated addon prices dated to the last AH visit; dev.7: Assign total in whole gold, price values in the tooltip, `/vm price`; dev.6: Ledger view Newest first / Withdrawals only, last 3 withdrawals in the Vault tooltip; dev.5: shift-click item links from Vault/Requests/Ledger; dev.2: Notices window sized to its content, Open Vault Manager button; dev.3: *Guild pays* on item requests; dev.4: simpler UI for members and officers; all untested in game). `.toc` stays at 2.0.0 until the next release. CHANGELOG section `## [2.0.1] - Unreleased`.
* 2.0.0 contains: shared guild AH prices (dev.1), the Notices window (dev.2), popups only in rest areas plus the popups/indicator setting (dev.3), the window split into For you / Officer to-do / News with an officer popup setting (dev.4), task checks on changes instead of a short timer and withdrawals that wait for the bank log (dev.5), member price per item set by officers (dev.6), header scan age on the server clock in one line (dev.7), held member payments matched across first-word and full officer names (dev.8, confirmed in game), stale open requests closed from the Ledger (dev.9), the popup taint fix and "no pay popup without gold" (from 1.6.7-dev.2).
* Dev.12-16 (manual Complete, duplicate entries, split stacks, mail full name, delivery copies) were released untested in game except Complete on approved requests.

## Waiting for the user's in-game test (planned for Sunday)
Everything below passes `sh tests/run_all.sh` but has not been seen in game.
00000. **Ledger entry buttons (2.0.1-dev.10):** Reassign/Pair/X stay on every entry at full strength, no longer pop in/out or fade while scrolling or vanish when the member picker opens.
0000. **Who took what (2.0.1-dev.6):** Ledger view button > Withdrawals only lists newest first with the name on each line; Newest first includes deposits; the filter box narrows both; hovering a Vault item shows "Last taken out:" with up to 3 names.
000. **Item links (2.0.1-dev.5):** shift-click an item name/icon in the Vault (and a request or Ledger item line) puts the link in chat; with the chat box closed it opens with the link.
00. **Simpler UI (2.0.1-dev.4):** in game OK at first look (user, 2026-12-20). tab names (Vault, Roster); as a member (rank 2+ alt): Requests shows own requests first and "Other Members' Requests" closed, Settings shows only Member Settings and Advanced; as an officer: request rows show the next step plus Cancel/Reject and a "..." menu (hover an item for its explanation, picking one asks for confirmation as before); Approve + Withdraw only with the bank open; Scan Now only at the bank; Ledger "+ Add Entry" (Guild expense / Gold from a member), Reassign/Pair/X only on mouse-over.
0. **Guild pays (2.0.1-dev.3):** on the repair bot request (delivered, marked Paid) click *Guild pays* > *Raid*: the request shows `[Guild pays: Raid]`, nothing is owed, the officer no longer holds the gold (Notices/Ledger custody), the member's Ledger line is 0g and GUILD shows "Guild expense (Raid)" with the full value. Before approval: Guild pays on a pending request, then Approve keeps 0g.
1. **Shared prices (2.0.0-dev.1):** a character with Auctionator publishes ~1 min after login (PRICE in `/vm diag`); a character without a price addon then sees AH prices in the Vault, the tooltip names the source and age; an item without any AH price shows the orange `*` and approving it asks for confirmation.
2. **Notices window parts (2.0.0-dev.4):** an own approved request shows under *For you* until delivered; an officer sees pending/approved requests and held member payments under *Officer to-do*; news pops up only once; the window pops up once after login when tasks are open; Officer Settings > *Officer to-do popups* off stops popups for officer tasks only; the hint at the bottom points to Settings; a new Guild Need and a new bank tab arrive as news.
   Dev.5: tasks update a few seconds after a request changes (no 15s timer any more); at the bank, Withdraw right after opening prints "Reading the Guild Bank log first" and then withdraws; a request another officer already took out says "already handled" and nothing is withdrawn.
3. **Member price per item (2.0.0-dev.6/11):** an officer clicks the blue % button next to the price of an item in the Vault and picks free/25/50/75% or tab default; the item gets a blue + (officers only) and members see the new price (Free in green) after a moment; a request for a free item costs 0 and the Ledger books the value on GUILD; changing the price before approval changes the request's price, after approval not.
4. **Notices (2.0.0-dev.2/3):** a notice out in the world gives no popup but a gold `!` on the minimap button and `Notices (n)` in the header; entering a city/inn opens the window; never in combat, dungeons or raids; with *Notice popups* off only the indicators appear; Shift-click on the minimap button and `/vm notices` open the list.
5. **"Blocked by Blizzard UI" after Pay now on own request** (user on ROG Ally / Windows 11): popup taint fix. If it happens again, ask for the exact message text, the addon named in it, and what was clicked just before.
6. **Minimap button with EllesmereUI (1.6.6):** must stay in the grouped icons and not jump back to the minimap edge.
7. Older, still untested: 1.6.5 chat notice for an incomplete scan (now a Notice); 1.6.4 entry counts / incomplete vault copies, late-loaded log names, merge of double bookings, TRANSFER twins; 1.6.3 partial-vault protection; 1.6.2 window-only vault scans and held-deposit transfers.

## Open issues
* **Shared price lower than own AH data (2026-12-20), handled in dev.8:** `/vm price` showed own Auctionator 3g45 (26 days old) vs shared 2g20 by Sortestorm "today", so the newest correctly won. The user asked to fix the general case anyway: prices of addons without an age are now dated to the last AH visit (`db.lastAHSeen`) and not shared without one. Prices already stored as "today" by older clients stay until newer ones arrive; members on 2.0.0 still stamp "now" until they update. Old notes: Beaststalker's Belt shows 1g (50%); the user's own tooltip says AH 3g45, the Vault tooltip says "shared by Sortestorm Thecarnage". The shared price is newer and wins. Waiting for `/vm price <belt>` output and which auction addon Sortestorm uses. Suspicion: addons without an age (TSM, Aux, Auctioneer, or Auctionator without age data) are stamped "now" in `Prices:GetOwn`, so their (possibly stale) prices always count as the newest.
* **Header scan age**: dev.7/9 show only "6d 14h ago" (server clock, tooltip with details). The old 158h was plausible (that PC had been offline). Still to confirm in game that the line is no longer cut off.
* In game OK (dev.8): Mango's "held member payments" line is gone.
* In game OK (dev.12): the recipe request on the desktop PC was closed with Approve + Complete (Paid); manual Complete on APPROVED rows works.
* **Mixed versions:** officers on versions before 1.6 book Guild Needs payouts as a guild expense; officers should update.

## Next steps
1. Collect the Sunday test results above and fix what fails (new dev build per fix).
2. Solve Mango's held payment once the Ledger details arrive.
3. When the user says so: release 2.0.0 (procedure in `CLAUDE.md` §2), give the tag commands, then start `2.0.1-dev.1`.

## Ideas offered, not decided
* Pack several alt links into one MAIN message so a member catching up after a reset syncs 3-4x faster (offered, no answer yet).
* Bag highlighting for Guild Needs (postponed by the user).
