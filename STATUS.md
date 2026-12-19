# Vault Manager — Status

Updated 2026-12-17. Read this together with `CLAUDE.md` (how we work) and `DECISIONS.md` (standing decisions).

## Versions
* **Released:** `v1.6.6` (2026-12-10, tagged, on CurseForge). `main` = 1.6.6.
* **`develop`:** `2.0.0-dev.12`. `.toc` stays at 1.6.6 until release. CHANGELOG section `## [2.0.0] - Unreleased` is up to date.
* 2.0.0 contains: shared guild AH prices (dev.1), the Notices window (dev.2), popups only in rest areas plus the popups/indicator setting (dev.3), the window split into For you / Officer to-do / News with an officer popup setting (dev.4), task checks on changes instead of a short timer and withdrawals that wait for the bank log (dev.5), member price per item set by officers (dev.6), header scan age on the server clock in one line (dev.7), held member payments matched across first-word and full officer names (dev.8, confirmed in game), stale open requests closed from the Ledger (dev.9), the popup taint fix and "no pay popup without gold" (from 1.6.7-dev.2).
* **Release 2.0.0 only after the user has tested it in game and asks for it.**

## Waiting for the user's in-game test (planned for Sunday)
Everything below passes `sh tests/run_all.sh` but has not been seen in game.
1. **Shared prices (2.0.0-dev.1):** a character with Auctionator publishes ~1 min after login (PRICE in `/vm diag`); a character without a price addon then sees AH prices in the Vault, the tooltip names the source and age; an item without any AH price shows the orange `*` and approving it asks for confirmation.
2. **Notices window parts (2.0.0-dev.4):** an own approved request shows under *For you* until delivered; an officer sees pending/approved requests and held member payments under *Officer to-do*; news pops up only once; the window pops up once after login when tasks are open; Officer Settings > *Officer to-do popups* off stops popups for officer tasks only; the hint at the bottom points to Settings; a new Guild Need and a new bank tab arrive as news.
   Dev.5: tasks update a few seconds after a request changes (no 15s timer any more); at the bank, Withdraw right after opening prints "Reading the Guild Bank log first" and then withdraws; a request another officer already took out says "already handled" and nothing is withdrawn.
3. **Member price per item (2.0.0-dev.6/11):** an officer clicks the blue % button next to the price of an item in the Vault and picks free/25/50/75% or tab default; the item gets a blue + (officers only) and members see the new price (Free in green) after a moment; a request for a free item costs 0 and the Ledger books the value on GUILD; changing the price before approval changes the request's price, after approval not.
4. **Notices (2.0.0-dev.2/3):** a notice out in the world gives no popup but a gold `!` on the minimap button and `Notices (n)` in the header; entering a city/inn opens the window; never in combat, dungeons or raids; with *Notice popups* off only the indicators appear; Shift-click on the minimap button and `/vm notices` open the list.
5. **"Blocked by Blizzard UI" after Pay now on own request** (user on ROG Ally / Windows 11): popup taint fix. If it happens again, ask for the exact message text, the addon named in it, and what was clicked just before.
6. **Minimap button with EllesmereUI (1.6.6):** must stay in the grouped icons and not jump back to the minimap edge.
7. Older, still untested: 1.6.5 chat notice for an incomplete scan (now a Notice); 1.6.4 entry counts / incomplete vault copies, late-loaded log names, merge of double bookings, TRANSFER twins; 1.6.3 partial-vault protection; 1.6.2 window-only vault scans and held-deposit transfers.

## Open issues
* **Header scan age**: dev.7/9 show only "6d 14h ago" (server clock, tooltip with details). The old 158h was plausible (that PC had been offline). Still to confirm in game that the line is no longer cut off.
* In game OK (dev.8): Mango's "held member payments" line is gone.
* **Recipe request still PENDING** on the desktop PC: its Ledger has no recipe line at all (the ROG Ally's withdrawal and payment never synced there; the timestamp catch-up skips older entries). dev.11: the PC asks the guild about its open requests (REQCHK) ~25s after login/sync; an officer online who has the finished request (the ROG Ally itself, or an officer who was online then) answers. Test: be online at the same time as such an officer, wait a minute (or click Data Synced); the request should move to History and the recipe charge/payment appear under Thall. If nobody online has it: log in on the ROG Ally once while the desktop is online. The user cannot (same account on both). dev.12: Approve + *Complete* (now active on APPROVED) closes it by hand; *Paid* on an own request turns the matching earlier gold deposit into a TRANSFER (`Ledger:BookOwnDepositAsTransfer`); late copies of the charge/payment are dropped locally (`Ledger:ResolveRequestDuplicates`, dupOf, lowest id kept).
* **Mixed versions:** officers on versions before 1.6 book Guild Needs payouts as a guild expense; officers should update.

## Next steps
1. Collect the Sunday test results above and fix what fails (new dev build per fix).
2. Solve Mango's held payment once the Ledger details arrive.
3. When the user says so: release 2.0.0 (procedure in `CLAUDE.md` §2), give the tag commands, then start `2.0.1-dev.1`.

## Ideas offered, not decided
* Pack several alt links into one MAIN message so a member catching up after a reset syncs 3-4x faster (offered, no answer yet).
* Bag highlighting for Guild Needs (postponed by the user).
