# Vault Manager — Development Log (archive)

Former CLAUDE.md content: the original v1.5.0 audit brief (sections 1-7, now resolved) and the per-build implementation notes (section 8, newest first). Read only when you need the history of a specific mechanism; the current overview is in CLAUDE.md. Append new per-build notes at the top of the "Implemented" list in section 8.

---

\# Vault Manager — Project Documentation \& Handover (v1.5.0-wip)



\## 1. Project Overview \& Intent

\*\*Vault Manager\*\* is a standalone World of Warcraft guild bank management, request fulfillment, and accounting addon written in pure \*\*Lua 5.1\*\* (no external libraries such as Ace3).



\* \*\*Target Environment:\*\* WoW Forever (a custom Classic Era 1.15.x / Interface `16001` server).

\* \*\*Distribution:\*\* Published on CurseForge. \*\*Hardcoding guild names, character names, or server-specific member data is strictly prohibited.\*\* Everything must work generically for any guild.

* **Current Release State:** `v1.6.2` released 2026-12-03 (fixes remote empty vault scans and held deposits; `v1.6.1` 2026-12-01 was the first public build with Guild Needs; v1.5.3 and v1.6.0 were committed but never tagged, so their notes are folded into 1.6.1; tags `v1.5.0` … `v1.5.2`, `v1.6.1`, `v1.6.2`; pushing a `v*` tag runs `.github/workflows/release.yml` -> BigWigs packager -> CurseForge; the workflow cuts CHANGELOG.md down to the `## [x.y.z]` section matching the tag, so CurseForge only shows that version's notes). Release steps: move `## [x.y.z] - Unreleased` to a date, bump `.toc`, set `VM.BUILD = nil`, push to `main`, push tag `vx.y.z` (the cloud session cannot push tags; the user pushes it). Development happens on the permanent branch `develop` (the user's addon folder stays on it; `git pull` brings both dev builds and releases). Release = release commit on `develop`, then fast-forward `main` to it and the user pushes the tag; afterwards set `VM.BUILD` to the next dev build on `develop`. (`dev/1.5.1` and `dev/1.5.2` are old per-version branches.) `main` stays = released code until the next release. During development of the next version keep the `.toc` at the last release and mark builds with `VM.BUILD` (nil in releases).

\* \*\*Core Goal:\*\* Give guild members live visibility into Guild Bank inventory and pricing rules, let them submit item and gold requests, give officers a streamlined withdrawal/delivery workflow (Guild Bank → Mail/Trade), and maintain a zero-sum, P2P-synchronized guild ledger and contribution leaderboard.



\---



\## 2. Repository Structure \& Module Responsibilities

All files load in order via `VaultManager.toc` into the shared addon namespace `VM` (`\_G.VaultManager`).



| File | Responsibility |

| :--- | :--- |

| `Core.lua` | Addon bootstrap, `VaultManagerDB` guild-bucket context switching, officer/rank checks, two-word character name resolution (`ResolveNameKey`, `GetMainFor`), class color resolution (`RAID\_CLASS\_COLORS` + fallback), price addon lookups (TSM, Auctionator, Aux, Auctioneer, vendor fallback), money formatting (`FormatMoney`, `FormatMoneyShort`, `FormatMoneyPlain`), tab rules + tamper signatures, `/vm` slash commands. Protocol constant: `VM.VERSION = 7`, prefix `VMGR\_V1`. |

| `Minimap.lua` | Circular minimap button with open-request count badge (color-coded by role/state) and status tooltip. Single source of truth for visibility is `VM.db.minimap.hide`. |

| `Comms.lua` | Throttled P2P synchronization over `GUILD` addon channel (`0.35s` queue, 255-byte payload limit with automatic `itemLink` stripping and `note`/`reason` truncation). Handles `HELLO` (randomized delay on login/reload; 15-min cooldown on zone loading screens), `INV\_META`/`INV\_TAB`/`INV\_ITEM`, `REQ`, `RULE`, `MAIN`, `TX`, `EPOCH`. Provides sync-button status (`GetSyncButtonStatus`, `RequestManualSync`). |

| `Ledger.lua` | Transaction recording (`REQUEST`, `GOLD\_REQUEST`, `WRITE\_OFF`, `GUILD\_EXPENSE`, `TAB\_PURCHASE`, `RETURN`, `BANK\_LOG`, `BANK\_MONEY\_LOG`, `MANUAL`, `MANUAL\_GOLD`, `MANUAL\_ASSIGN`), zero-sum dynamic `GUILD` subsidy/surplus calculation, `GUILD` expense categories (`RAID`, `MEMBER`, `TABS`), `ReassignTransaction`, `DeleteTransaction`, 60-day monthly compaction, and 48h bank-log deduplication. |

| `Ranking.lua` | Contribution leaderboard aggregating Ledger data per main character (excluding `GUILD` and `UNATTRIBUTED`), supporting live vs. locked pricing, period filters (`ALL`, `CURRENT`, `PREVIOUS`), Free-for-All toggle, officer hiding, and legacy member filtering. |

| `BankScanner.lua` | Scans Guild Bank tabs, item logs, and money logs. Tracks open bank state (`Scanner.isBankOpen` / `IsBankOpen()`), detects tab purchases, deduplicates officer request withdrawals against `PREPARED`/`FULFILLED` requests, auto-attributes recent trade payments, and broadcasts inventory updates. |

| `Fulfillment.lua` | Request lifecycle (`PENDING` → `APPROVED` → `PREPARED` → `FULFILLED` / `REJECTED` / `WRITTEN\_OFF`). Handles Guild Bank auto-withdrawal on `Prepare`, Mail/Trade bag attachment + stack splitting, `SendMail` hook + `TRADE\_ACCEPT\_UPDATE`/`UI\_INFO\_MESSAGE` auto-completion, plain-text Trade whisper, Guild Bank auto-open trigger, and 5s post-login relog reminder for unfulfilled `PREPARED` orders. |

| `UI.lua` | Full custom dark-themed 6-tab UI (`Vault \& Requests`, `Requests`, `Ledger`, `Ranking`, `Roster \& Mains`, `Settings`) plus modals (`Gold Request`, `Guild Expense`, `Assign`, `Export`, `Requests Help`, `RosterPicker`, `QtyPicker`, `Bank Value`) and floating delivery panels (`Mail` queue panel, `Trade` prompt, `Relog` reminder). |



\---



\## 3. Server Quirks \& Domain Rules (Must Be Preserved)



\### 3.1 Two-Word Character Names

On WoW Forever, characters often have two-word names (e.g. `Sukker Numse`, `Mango Tidecaller`).

\* Guild Roster (`GetGuildRosterInfo`) stores the full two-word name.

\* Guild Bank transaction logs sometimes record only the first word (`Sukker`, `Mango`).

\* `Core.lua` handles this generically via `VM:ResolveNameKey()` (exact match → case-insensitive exact → unambiguous first-word prefix match) and canonicalization in `VM:GetMainFor()`.



\### 3.2 Zero-Sum Accounting Model (v1.5.0)

The ledger is designed so member balances + `GUILD` account net out against actual Guild Bank value:

\* \*\*Tab Rule `PERCENT` (e.g. 50% of AH, rounded to nearest gold, min 1g):\*\*

&#x20; \* Member is charged `chargedTotalPrice` on `OUT`; paying via Mail CoD / Trade nets the member to `0g`.

&#x20; \* Remainder (`fullAH - chargedTotalPrice`) is \*\*derived dynamically\*\* in `Ledger:GetAggregatedByMain()` onto `GUILD` under category `MEMBER`: positive delta = `OUT` (`\[SUBSIDY]`), negative delta (when 1g minimum exceeds AH value) = `IN` (`\[SURPLUS]`). Never stored as duplicate P2P transactions (except rolled into `SUM\_GUILD\_ym` when a member's old transactions are actually compacted).

\* \*\*Tab Rule `FREE` (Free-for-All):\*\*

&#x20; \* Member pays `0g` in Mail/Trade (`CalculateMemberTotalPrice` returns `0`), \*\*but is debited 100% AH value in Ledger \& Ranking\*\*. No `GUILD` subsidy is created.

\* \*\*Direct Withdrawals (non-FFA tab without an `APPROVED` request):\*\*

&#x20; \* Logged as `OUT` at 100% AH value (`source = "BANK\_LOG"`, `priceMode = "DIRECT"`) so withdrawing and redepositing nets to `0g` (assuming identical valuation).

\* \*\*`GUILD` Expense Categories:\*\* `RAID`, `MEMBER`, `TABS`. Applied to `GOLD\_REQUEST`, `GUILD\_EXPENSE`, `TAB\_PURCHASE`, and any `Reassign` to `GUILD` (including item `IN` deposits such as raid loot/Onyxia scales deposited by a raider).

\* \*\*Departed Officer `Write Off`:\*\* If an officer holding a `PREPARED` order leaves the guild (`VM:IsLegacyMember(req.preparedBy)`), another officer can confirm `Write Off`, charging 100% AH value / gold to the departed officer (`source = "WRITE\_OFF"`).



\### 3.3 Request Ownership \& Security Constraints

\* Officers are never prompted to deliver another officer's `PREPARED` orders (`preparedBy` ownership).

\* Addons must \*\*never\*\* auto-click `Send Mail` or `Accept Trade`. `Fill Mail` / `Fill Trade` only populate the window; the officer manually verifies and clicks Send/Trade.

\* Whispers must use plain text (`VM:FormatMoneyPlain`, no `|cff` or texture escape codes). Allowed whispers (user decision, v1.5.0): the trade summary when the officer clicks `Fill Trade`, the payment result after a trade (incl. amount still owed), debt reminders, and status updates (approved/ready/sent/delivered/declined/CoD returned) to the member or an online alt (`Settings > Whisper members about request status`).

\* P2P sync must avoid broadcast storms in 50-player guilds (randomized delays, peer-suppression window, 15-min cooldown on zone loading screens).



\---



\## 4. Intended In-Game Workflows



1\. \*\*Member Request:\*\* Opens `/vm` (or minimap icon) → browses `Vault \& Requests` → selects quantity → clicks `Request` (or `+ Request Gold` in `Requests` tab with category `Raid`/`Member`/`Tabs`).

2\. \*\*Officer at Guild Bank:\*\*

&#x20;  \* Opens Guild Bank → VM should automatically open (to `Requests` if open orders exist, otherwise `Vault \& Requests`, controlled by `autoOpenAtBank` in Settings).

&#x20;  \* Officer clicks `Approve` (`PENDING` → `APPROVED`, soft-locks Vault stock).

&#x20;  \* Officer clicks `Prepare` → VM withdraws exact item count (splitting stacks if needed into empty general bag slots) or exact gold amount from the open Guild Bank → status becomes `PREPARED` with `preparedBy = officer` (or `FULFILLED` if officer withdrew their own request).

3\. \*\*Officer at Mailbox:\*\* Opens Mailbox → side panel lists officer's own `PREPARED` orders → clicking `Fill Mail` populates recipient, subject, CoD/Send Money, and items → officer clicks `Send` → `MAIL\_SEND\_SUCCESS` auto-completes the request.

4\. \*\*Officer in Trade:\*\* Opens Trade with a member matching a `PREPARED` order → prompt asks `"<Name> has a prepared request in your inventory. Fulfill now?"` → clicking `Fill Trade` places items/gold in Trade window and whispers payment instructions → trade completion auto-completes request and records received gold in `VM.pendingTradePayments` for bank deposit auto-attribution.

5\. \*\*Relog Reminder:\*\* 5 seconds after login, if the officer still has `PREPARED` orders assigned to them, a reminder popup opens.



\---



\## 5. Development History \& Process Context

\* Versions `1.1.0`–`1.4.3` were built and published on CurseForge.

\* `v1.5.0` refactoring was implemented across all 8 `.lua` files via GitHub web commits (in full-file passes).

\* Current build loads with \*\*zero Lua errors\*\*, and basic request tracking, class colors, and UI layout work, \*\*but live in-game testing revealed critical functional failures\*\* listed below.



\---



\## 6. Known Bugs, In-Game Test Findings \& New Requirements (Audit Priority)



\### Issue A (CRITICAL): VM Does Not Auto-Open at Guild Bank

\* \*\*Observed in game:\*\* Opening the Guild Bank does not open `VaultManagerMainFrame`, even after delaying `OnGuildBankOpened()` by `0.25s`.

\* \*\*Diagnostic data collected with Guild Bank open:\*\*

&#x20; \* `GuildBankFrame \~= nil` → `true`

&#x20; \* `GuildBankFrame:IsVisible()` → `false` (likely a bag/bank addon replaces or hides the default `GuildBankFrame`, or client uses modern interaction events)

&#x20; \* `VaultManager:IsOfficer()` → `true`

&#x20; \* `GetGuildBankWithdrawMoney()` → `450000` (45g)

&#x20; \* `PickupGuildBankItem`, `SplitGuildBankItem`, `AutoStoreGuildBankItem`, `WithdrawGuildBankMoney` → all `true`

&#x20; \* `enableChatNotifications` → `true`

\* \*\*Suspected causes to investigate:\*\*

&#x20; 1. Classic Era 1.15.x client backbone (`Interface: 16001`) may fire `PLAYER\_INTERACTION\_MANAGER\_FRAME\_SHOW` / `PLAYER\_INTERACTION\_MANAGER\_FRAME\_HIDE` (`Enum.PlayerInteractionType.GuildBanker == 10`) instead of, or differently from, `GUILDBANKFRAME\_OPENED` / `GUILDBANKFRAME\_CLOSED`.

&#x20; 2. Interaction with `UISpecialFrames` / `ShowUIPanel` / third-party bag addons (e.g. Bagnon, ElvUI, ArkInventory) closing or obscuring `VaultManagerMainFrame`.



\### Issue B (CRITICAL): `Prepare` Moves Neither Items Nor Gold, Yet Immediately Marked Self-Request as `FULFILLED`

\* \*\*Observed in game:\*\* Clicking `Prepare` did not move items or gold out of the Guild Bank, yet immediately marked the officer's own request as `FULFILLED`.

\* \*\*Root cause \& investigation targets:\*\*

&#x20; 1. `Fulfillment:ExecuteBankWithdrawSteps()` and `PrepareRequest()` (gold branch) \*\*unconditionally call `FinalizePreparedState(req, true)` without verifying\*\* that items actually arrived in the player's bags or that player money increased.

&#x20; 2. For self-requests (`IsSameRecipient(req.requester, me)`), `FinalizePreparedState()` immediately calls `CompleteRequest(..., method = "BANK")`, falsely fulfilling the order even when the withdrawal failed.

&#x20; 3. Investigate \*\*why the withdrawal API calls failed silently\*\* on this client:

&#x20;    \* `PickupGuildBankItem` + `PickupContainerItem` vs. `AutoStoreGuildBankItem` (hardware event / protected-action / taint / cursor state / `ClearCursor()` timing).

&#x20;    \* Tab loading state when `SetCurrentGuildBankTab` + `QueryGuildBankTab` is called programmatically.

&#x20;    \* Whether `WithdrawGuildBankMoney()` requires a direct hardware click without intermediate timer/wrapper or fails due to `IsBankOpen` / interaction type.

&#x20; 4. Because no order stayed in `PREPARED`, the Mailbox panel also could not be triggered/tested end-to-end. Verify Mail panel \& `PopulateMail` against both default `MailFrame` and common mail addons.



\### Issue C (HIGH): Live Gold Withdrawals Only Register After Closing \& Reopening Guild Bank

\* \*\*Observed in game:\*\* Manual gold withdrawal from the Guild Bank did not show up in the Ledger until closing and reopening the Guild Bank.

\* \*\*Investigation targets:\*\*

&#x20; \* Verify which `QueryGuildBankLog(tabIndex)` argument queries the money log on Classic 1.15.x (`MAX\_GUILDBANK\_TABS + 1` = 9 vs. 7 vs. `GetNumGuildBankTabs() + 1`).

&#x20; \* Verify whether `GUILDBANKLOG\_UPDATE` is being swallowed by `ignoreLogEventsUntil` or whether `ScanMoneyLogs()` runs \*before\* the server responds to `QueryMoneyLogThrottled()`.



\### Issue D (NEW REQUIREMENT): Officer Ledger Deletion \& Price Drift on Withdraw/Return

\* \*\*Problem described by user:\*\*

&#x20; 1. If a player withdraws an item today and returns the exact same item a week later, and the AH price changed in the meantime, the player gets credited/debited the price difference (especially under historical/locked prices or when `OUT` had a locked `chargedTotalPrice`).

&#x20; 2. When testing or when items move back and forth repeatedly, officers currently \*\*cannot delete non-manual Ledger entries\*\* (`Ledger:DeleteTransaction` restricts deletion to `tx.isManual == true`).

\* \*\*Required capabilities:\*\*

&#x20; 1. Allow officers to \*\*delete/void any Ledger transaction\*\* (not only `isManual`), with a confirmation dialog, setting `tx.deleted = true` and `tx.updatedAt = time()`, and broadcasting the tombstone via `Comms:BroadcastTransaction(tx)` so it stays deleted across all guild clients.

&#x20; 2. Guard `BankScanner:ScanLogs()` / `ScanMoneyLogs()` so deleted bank-log transactions within the 72h bank log window are \*\*not immediately re-imported\*\* on the next bank scan (important edge case: currently `existingCounts` skips `exTx.deleted == true`!).

&#x20; 3. Design a clean way to handle \*\*item returns across price changes\*\* (e.g., officer "Void / Pair Return" action or matching return deposit against an open withdrawal so both transactions net to `0g` regardless of AH price drift).



\---



\## 7. Audit Checklist for Claude Code

Before making edits, perform a full read-only review of all 8 `.lua` files and report:

1\. Exact root causes for Issues A, B, C, and D (with file paths and line numbers).

2\. Any Classic Era 1.15.x / custom-server API incompatibilities (events, container APIs, Guild Bank APIs, protected functions, `C\_Timer`, `SendMail`, `TradeFrame`).

3\. Any P2P sync / deduplication / tombstone bugs (especially re-import of deleted bank-log entries and `Comms.lua` 255-byte limits on `REQ` v7 / `TX` v7).

4\. Any accounting edge cases where Ledger totals could drift from zero-sum or diverge from Ranking.

5\. A concrete, prioritized fix plan (keeping `VaultManager.toc` at `1.4.3` until user confirms in-game tests pass).


---

## 8. Audit Status (fix/v1.5.0-audit, pending in-game verification)

**In-game Step 0 findings (WoW Forever 1.15.x):** opening the Guild Bank fires *no* `GUILDBANKFRAME_OPENED` and *no* `PLAYER_INTERACTION_MANAGER_FRAME_SHOW`; only `GUILDBANKBAGSLOTS_CHANGED` / `GUILDBANKLOG_UPDATE`. `GuildBankFrame` exists but is not visible. `MAX_GUILDBANK_TABS = 8` (money log index 9). Bank logs record full two-word names (`Thallock Dotcom`) while `UnitName("player")` returns only the first word (`Thallock`).

**Implemented:**
* Root cause of A/B/C in the pre-audit build: `RegisterEvent("GUILDBANKFRAME_OPENED")` throws "unknown event" on the 1.15 engine, aborting `Scanner:Init()` and the rest of `PLAYER_LOGIN` init (Comms/Fulfillment/UI:Init). All optional events are now registered via `pcall` (`SafeRegister`).
* Bank session detection: ANY Guild Bank event opens a session (slot/log events may auto-open the window, money/tab events open it quietly); close via `CloseGuildBankFrame` hook, `GuildBankFrame` OnHide, close/interaction events, loading screens or 10 min idle. **No active probing** (this server does not reliably answer repeated queries; a probe-based close blocked Prepare and money logs). Withdraw/Return/Force Scan are always attempted and verified (empty cursor after pickup = bank not reachable). Auto-open is sticky for 2s against `CloseSpecialWindows`; officers get a chat summary and, with auto-open off, a reminder toast. `/vm diag` shows build and detection state.
* Prepare is verified (`BAG_UPDATE` / `PLAYER_MONEY`, 5s timeout, `UI_ERROR_MESSAGE` captured, daily withdrawal limit pre-check). Scanner auto-completion of approved requests requires an exact count.
* Log answers are never dropped (`pendingRescan`, capped chain) and money changes trigger a 2s follow-up money log query.
* Dedup keys use `VM:CanonicalActor()` (roster-resolved two-word names). Tombstones of bank-log sourced entries count as consumed log lines (no re-import) and win against peers' re-imports. `CleanupDuplicates` only tombstones copies from *different* scanners (`dupOf`, local only).
* Officers can delete any non-derived entry (confirm popup). Pair / Void Return (`Ledger:PairTransactions`, synced via TX state flag `2` + `pairId`).
* Member payments (`source = "PAYMENT"`, holder = `tx.officer`) are credited at Mail CoD / Trade delivery; the holder's later bank deposit becomes `source = "TRANSFER"` (`chargedTotalPrice` = transferred part, valued 0).
* Ranks: **admin ranks** = index 0 (Guild Master) and 1 (built-in officer rank), by index never by name (`VM:IsAdminRank/IsAdmin/IsAdminName`); only they may change configuration (officer ranks, tab rules incl. RULE sync/tamper validation, `/vm resetguild`) and they are always officers. Admins can delegate officer functions to extra ranks (`db.officerRanks = { ranks = {[idx]=true}, updatedAt, updatedBy }`, Settings > Officer Ranks, synced via `ORANKS|csv|ts|by`, accepted only from admin senders). `VM:IsOfficerRank()` (admin or delegated) gates officer actions everywhere.
* PENDING requests also reserve stock (`VM:GetReservedCount`). Window height is resizable (`prefs.windowHeight`). `VM.BUILD` marks dev builds (chat on load, header, `/vm diag`).
* Headless simulator: `sh tests/run_all.sh` (Lua 5.1 + `tests/wowmock.lua`) runs login, bank detection, withdraw/return, trade debt, sync and UI refresh scenarios.
* Comms: high/low priority queues, `INV_GOLD`, content-signature inventory broadcasts, TX/REQ byte budget, no fake `lastScan`, officer-only deletes/voids, unified `VM:IsOfficerRank()`.
* Monthly compaction paused (`VM.COMPACTION_ENABLED = false`); 90-day tombstone purge still runs.
* Request workflow (UI `RefreshRequests`): APPROVED → `Withdraw` (PrepareRequest) → `Fulfill` (`Fulfillment:FulfillPrepared`, local `fulfillStarted[reqID]`) → `Complete` (auto on MAIL_SEND_SUCCESS / trade complete, manual fallback after Fulfill) plus `Return` (`ReturnPreparedRequest`: verified deposit back to the request's tab, then release) and `Cancel`. Button states: active / disabled / done (`ApplyButtonState`).
* Members cancel own PENDING/APPROVED requests (`CancelOwnRequest`: status `REJECTED` + `completedMethod = "CANCELLED"`; Comms accepts this from non-officers only for their own request). Duplicate open requests per item/tab are blocked; max 6 stacks per request (`VM:GetMaxRequestQty`).
* Debt: trade payments are split per delivered request (`PAYMENT` with `fulfillmentId`). `Fulfillment:GetOwedAmount` = quoted price − payments − write-offs (TRADE deliveries only). `MarkDebtPaid` records a late PAYMENT; `WriteOffDebt` records `DEBT_WRITEOFF` IN on the member + OUT on GUILD (Member). Requests with debt are not pruned.
* Delivery module (`Delivery.lua`, loaded after Fulfillment): name variants (full roster name first, first-name fallback; `db.nameFormat` remembers per character), online lookup incl. alts, whisper fallback on `ERR_CHAT_PLAYER_NOT_FOUND_S`, mail recipient fallback on "cannot find player", member status messages (`OnRequestUpdated` from Comms), CoD tracking (`db.pendingCod`, settled from `MAIL_INBOX_UPDATE` "COD Payment" mail; returned mail -> `MarkCodReturned`), auto-fill next mail, `WithdrawAllApproved` batch.
* Price is locked at Approve (`priceAtRequest`/`quotedTotalPrice`) and used by `RecordFulfillment`, scanner self-withdrawals, CoD and debt. `RecordFulfillment`/`RecordGoldFulfillment` set `rawSender` = withdrawing officer (`preparedBy` or completer) so bank-log dedupe matches the officer's log line.
* Withdraw claim: `PrepareRequest` broadcasts APPROVED + `preparedBy = me` and waits 1s; same-second ties resolve to the lower name (Comms REQ). Claims expire after 120s. `prepareBusy` covers claim + withdrawal.
* Auto-complete from Mail/Trade only matches PREPARED orders of this officer. Payment states: `GetOwedAmount` covers TRADE always and MAIL/MANUAL completed after `VM.PAYMENT_TRACKING_SINCE`; MAIL = "Awaiting CoD", others = "Owes". Trade money pays delivered requests, then older debts (`GetOutstandingRequests`), then counts as contribution. `CompleteManually(reqID, paid)` via the Complete popup.
* 1.6.2-dev.2 (user report: vault empty for everyone after "scanned by Kaiju", Mango's deposited 5g still "held"): `Scanner.windowSeen` (session opened by the window or `frame-show` later); `ScanBank` skips unless `windowSeen` or `GuildBankFrame:IsShown()` (remote slot events gave an empty snapshot that overwrote a freshly reset vault). `Ledger:ReconcileHeldDeposits()` (officers, after every scan and 20s after login) converts BANK_MONEY_LOG gold IN by a holder of member payments, made after the oldest held payment, into TRANSFER (`chargedTotalPrice` = transferred part). `tests/scenario_remote_scan.lua`.
* 1.6.1-dev.3 (user report: VM pops up randomly after a sync, member on 1.5.2): slot/log events can arrive away from the bank (another member using it); they still open a bank session for scanning but `SetBankOpen(true, reason, noAutoOpen)` skips the auto-open. Only `frame-show`, `GUILDBANKFRAME_OPENED` or the interaction event schedule it (once per session via `autoOpenSessionId`).
* 1.6.1-dev.2: `Needs:CalcPayout` rounds to the nearest whole gold, min 1g. `Needs:AutoOfferDeposits(used)` (end of `MatchDeposits`, officers): paid OPEN needs turn unmatched member deposits (`IsNeedDeposit`, not GUILD/UNATTRIBUTED) into DELIVERED offers with id `NOFFA<depositTxId>` (same id on every officer client, so no double payout), capped at `qty` minus delivered (COUNT) or `qty` per deposit (STOCK); the member gets a chat line.
* 1.6.0-dev.8 (review): `IsNeedDeposit` (paired returns count only when the paired withdrawal is older than the need/offer) for progress and matching; matching sums up to 3 deposits (`depositTx` comma list); offers capped at the remaining amount and allowed without carrying the item; `DeleteNeed` refuses while an offer awaits payout; short ids (`NEED<time><4 digits>`) and `Broadcast`/`BroadcastOffer` shorten note/name or `by`/deposit ids to stay within 255 bytes incl. guild name; Pay switches to the Requests tab.
* 1.6.0-dev.7: item picker keyboard control (item box `OnArrowPressed` UP/DOWN with `SetAltArrowKeyMode(false)`, `OnEnterPressed`/`OnTabPressed` pick the selection `p.sel` (first entry preselected), Escape closes the list; a pick moves focus to the amount box); scroll bar hidden when the list fits.
* 1.6.0-dev.5 (user: needs for items nobody has, e.g. Arcane Crystal): `db.knownItems[id] = name` remembered whenever a name resolves; the picker also lists Ledger, request and need items and remembered names; hint explains chat/AH links and item IDs.
* 1.6.0-dev.4: picker = scrollable alphabetical list under the item box (`VaultManagerNeedPicker`, Pick button or typing 2+ letters, click selects); `Needs:EditNeed` + Edit button (New Need window in edit mode, "Keep" expiry option; item change only without offers); state `STOCKED` (STOCK need met) listed in its own group in the main list (`GetSortedNeeds(includeClosed, includeStocked)`), FILLED/EXPIRED/CLOSED under Finished; group header rows; `GetOtherOpenNeed` duplicate hint. Need rows have up to 4 buttons.
* 1.6.0-dev.3 (in-game: still no shift-click, IDs never loaded, drag put "nil" in the box): drag bug fixed (`GetCursorInfo and GetCursorInfo()` kept only one value). Item data: `GetItemInfo` or `C_Item.GetItemInfo` (pcall), hidden `VaultManagerItemScanTip` `SetHyperlink("item:N")` query, 0.5s polling for 15s, tooltip first line as name fallback (`tipNames`), vault item names. "Pick" button in New Need (`Needs:GetPickableItems(filter)`: own bags/bank + vault). Shift-click also via `ChatFrameUtil.InsertLink` and `HandleModifiedItemClick` (closes `StackSplitFrame`). `/vm diag` shows which item APIs exist.
* 1.6.0-dev.2 (in-game: shift-click opened the stack split, typed IDs showed "Item N"): `ChatEdit_InsertLink` is wrapped while the New Need window is open and no chat line is active (returns true, so bags skip the split); items can be dropped on the box (`GetCursorInfo`); names load via `C_Item.RequestLoadItemDataByID` + `GET_ITEM_INFO_RECEIVED` (`Needs:OnItemInfo` fills placeholder names locally); icons from `GetItemInfoInstant`.
* 1.6.0-dev.1 (branch `dev/1.6.0`, protocol `VM.VERSION = 9`): Guild Needs. `Needs.lua` (data/sync/matching) and `NeedsUI.lua` (tab 7, shown 3rd in the nav bar via `NAV_POS`; `UI:CycleTab` follows the nav order; shared widgets exported as `UI.W`, help via `UI.TAB_HELP.NEEDS`). `db.needs[id]` (itemID, mode COUNT/STOCK, qty, payMode DONATION/PERCENT/FIXED, payValue, category, priority, expiresAt, status OPEN/CLOSED/DELETED), `NEED|...` officers only. `db.needOffers[id]` (OFFERED/APPROVED/DELIVERED/DONE/DECLINED/CANCELLED, unitPrice locked at approval, delivered, depositTx, payoutReq, payout), `NOFFER|...` members create/cancel their own, officers anything. `db.charInventory[char]` = own bags/bank counts, local only (never synced). COUNT progress = BANK_LOG/FFA_SCAN IN deposits since createdAt (not paired); STOCK = target - vault count. Officers run `Needs:MatchDeposits()` after scans (same main + item, after the offer) -> DONE (donation) or DELIVERED with payout (PERCENT rounds to the silver, no minimum). `CreatePayout` = APPROVED gold request with `priceMode = "NEED_PAYOUT"` to the member; `Ledger:RecordNeedPayout` books gold OUT on the member (source NEED_PAYOUT, rawSender = withdrawing officer so the money log line is consumed; officer-only/protected in Comms). HELLO field 11 = newest need/offer time -> `Needs:OnPeerHello` sends newer entries. Notices: new needs (batched), login reminder, tooltip line; `uiPrefs.notifyNeeds`. Reset wipes needs/offers. `tests/scenario_needs.lua`.
* 1.5.3-dev.4: `OnMessageReceived` drops own echoed messages (full two-word sender with the same `CanonicalActor` as the player); `Comms:ScheduleStatusRecheck()` sends a HELLO 65s after an EPOCH relay (peers answer VER once per sender per 60s); Members & Versions shows own epoch and the peer epoch on "missed the guild reset".
* 1.5.3-dev.3: resets made by older builds stored no `epochApprovedBy` (all characters of an account share the data, so an officer alt of the GM had none): `GetEpochApprover` now falls back, for any admin, to `VM:GetGuildMasterName()` (the single rank-0 name in `rosterCache`) and stores it; receivers still require an admin sender and a rank-0 approver.
* 1.5.3-dev.2 (user report: members still "missed the guild reset" after a sync): `Comms:GetEpochApprover()` (stored `epochApprovedBy`, or the Guild Master vouches for the current epoch when none is stored) used by `BroadcastEpoch` and both relay paths; a relay prints "<name> missed the guild reset: re-sent it (epoch N)"; no approver -> debug log; `/vm diag` shows the epoch approver.
* 1.5.3-dev.1: a VER answer with an older data epoch also makes an admin re-announce EPOCH (60s limit shared with the HELLO relay), so members who missed a reset catch up when an admin opens Members & Versions, not only when they log in while an admin is online.
* 1.5.2-dev.3: an unchanged bank scan confirms the snapshot: `lastScan`/`lastScanBy` move to now and an empty `INV_DELTA` (tab 0, no items) is sent (at most once a minute in server time, `Scanner.lastInvBroadcastAt`, also set by full broadcasts); receivers on the same base update the time and scanner.
* 1.5.2-dev.2: Members & Versions: opening it calls `Comms:RequestManualSync()` (HELLO -> peers answer VER; per-peer VER limit now 60s), `RememberPeer` triggers `UI:RefreshSyncStatus()` and the window re-renders every 5s while open. Data state `pending` = peer report older than our newest change (`max(invTs, reqTs, txTs)`).
* 1.5.2-dev.1: Settings no longer offers extra officer ranks. `VM:SyncOfficerRanksFromGame()` (admins, on roster update, max once per 60s) sets `db.officerRanks` to every non-admin rank with officer chat in Guild Control (`RankHasOfficerRights`) and broadcasts ORANKS; if this client cannot read rank permissions it changes nothing. `SetOfficerRank` stays as internal API (tests).
* 1.5.1-dev.16: Roster & Mains shows levels (`db.memberLevels` from `UpdateRosterCache`, `VM:GetMemberLevel`), sort dropdown (`prefs.rosterSort` NAME / LEVEL_DESC / LEVEL_ASC; mains within rank, alts under main, legacy) and a numeric filter matches the level. `tests/scenario_roster_level.lua`.
* 1.5.1-dev.15: only the two sections collapse (`MakeHeader(..., key)` title button, `IsSectionOpen`: member default open, officer default closed, `prefs.settingsOpen[key]` true/false); sub-headings are plain (`MakeGroupTitle`); `StackRows(items, y, open)`; Guild Configuration follows the officer section. (dev.14 had per-group collapsing.)
* 1.5.1-dev.14: Settings groups are collapsible buttons (`MakeGroupTitle(parent, text, key, hint)`, `prefs.settingsOpen[key]`, default collapsed, title shows [+]/[-] and row count). `StackRows` hides rows of closed groups, honours `row.wanted` (tab rule rows, unpurchased note) and grows rows to fit their explanation (`hasDesc`, `baseHeight`, `minHeight`). Mock note: unknown frame fields return a stub table, so flags are compared with `== true` / `tonumber`.
* 1.5.1-dev.13: `GetOwedAmount` also tracks `completedMethod == "BANK"` (own withdrawals) after `VM.SELF_DEBT_SINCE`; `Fulfillment:OfferOwnPayment` (popup after an own withdrawal) / `PayOwnRequest` (RecordPayment held by me + `DepositGuildBankMoney`, then TRANSFER). `OPEN_STATUSES` (duplicate block) = PENDING/APPROVED only. Withdraw claims use `GetServerTime()` (`ServerNow`). `VM:RankHasOfficerRights(rankIndex)` (GuildControlSetRank + GuildControlGetRankFlags, officer chat listen flag found via `GUILDCONTROL_OPTIONn` labels, fallback index 3; nil = unknown) gates `SetOfficerRank(…, true)`; Settings removes ranks that lost the right. Gold request text mentions reimbursements (they are GUILD expenses already).
* 1.5.1-dev.12 (review): `Ledger:GetRequestIndex()` (settled / active charge / cancelled per request, rebuilt once per frame and on `InvalidateRequestIndex` from every `BroadcastTransaction` and received TX) backs `GetSettledForRequest`, `IsSaleCancelled`, `FindRequestCharge`, `GetChargeIndex` (bench 300 members / 1500 entries / 200 requests: Requests tab 50 -> 8ms, GetUnpaidByMain 27 -> 2.5ms). `VM:GetItemAHPrice` caches per item+link (30s, misses 5s). `GetAggregatedByMain` memoizes main per player. Rules: `Fulfillment:IsPreparerGone(req)` (legacy, or roster loaded and no longer an officer rank) gates Write Off / Release of another officer's PREPARED order; `RejectRequest` refuses another officer's PREPARED or actively claimed order; `CancelOwnRequest` and Comms refuse member cancels during an active claim; `CompleteManually` records the payment only when that call completed the request. `tests/scenario_privileges.lua`.
* 1.5.1-dev.11: Refund. `Fulfillment:GetRefundInfo(req, byReq, chargeIdx)` (FULFILLED item request with an active REQUEST OUT) / `RefundRequest`: needs the requester's return deposit (`Ledger:FindReturnDeposit`: BANK_LOG IN, same main/item/count, after delivery), pairs it with the charge, books `source = "REFUND"` (gold OUT on the member, `officer` = refunding officer, `fulfillmentId`) for paid - refunded. Refunds reduce the officer's held cash (`GetHeldCash`, FIFO in `GetPaymentCustody`, `byRequest.refunded`). `IsSaleCancelled` (charge voided/deleted) -> `GetOwedAmount` = 0. `Ledger:GetChargeIndex()` precomputes charges per refresh. REFUND is officer-only in Comms and excluded from money-log matching.
* 1.5.1-dev.10: Settings rebuilt as rows (`MakeSettingRow`: name + desc left, controls anchored right; `AddRowCheck` = right checkbox, whole row toggles; `AddRowDropdown` + shared `UI:OpenChoiceMenu` (`VaultManagerChoiceMenu`); `MakeGroupTitle`; `StackRows` lays out and stripes). Window scale, delivery preference and tab rule mode are dropdowns; the % box only shows for % of AH; Save is active only with unsaved changes ("not saved"). Officer ranks are a 3-column checkbox grid in one row. `tests/scenario_settings.lua` drives the controls.
* 1.5.1-dev.9 (user report: stutter when members log in/out): `ResolveNameKey` used a linear scan with `:lower()` per key for every non-exact name (first names from bank logs), called per Ledger entry in totals and in the TX dedupe loop of every incoming message (bench: 53ms per incoming TX, 68ms per Ledger total with 300 members / 600 entries). Now a cached per-table index (lowercase + first word, weak-keyed, 5s TTL, `VM:InvalidateNameIndex()` on roster update and guild switch) and a memoized `CanonicalActor` -> 1.5ms / 9ms.
* 1.5.1-dev.8: tab names: `VM:GetTabDisplayName/FormatTabLabel` ("Tab 1" for unnamed tabs); officers suggest names (`VM:ProposeTabRename`, `db.tabRenames[i] = {name,by,at}`, `TABREN|i|name|by|at`, officers only, newest wins, empty = cleared); the Guild Master (`VM:CanRenameBankTab`: `CanEditGuildTabInfo` or `IsGuildLeader`) gets a popup 4s after opening the bank (`Fulfillment:PromptTabRenames`) -> `VM:ResolveTabRename`: tries `SetGuildBankTabInfo` (pcall) and stores `db.tabAliases[i] = {name, base, at, by}` (`TABALIAS`, admin senders only) used until the game name changes from `base`. Both ride on the RULE sync timestamp.
* 1.5.1-dev.7: protocol `VM.VERSION = 8`. `VER|proto|epoch|addon|build|invTs|reqTs|txTs` answers a peer's HELLO (2-12s random delay, once per peer per 10 min, shared 10s cooldown; never triggers data sync); HELLO carries the build as field 10. `Comms:GetPeerStatusList()` (version older/newer/same by addon version + proto; data reset/behind/ahead/current from the reported timestamps) -> `UI:ShowSyncStatus()` (Settings > Members & Versions). Inventory: content signature compared with the currently shown inventory (also synced ones), so an unchanged vault is never re-broadcast; small changes (<= 20 items, all peers seen in 3h on proto 8+) go out as `INV_DELTA|base|new|scanBy|gold|tab|key|count|name|icon|ah|type|equip` (count 0 = removed), applied only by receivers whose `lastScan == base` (or already moved to `new` from the same base); others wait for the full snapshot via HELLO. Scan time is always > the previous snapshot. `/vm perf` (`VM:InstallPerfProbes`, `PerfWrap` on refresh/scan/ledger/sync functions + frame hitch counter >100ms).
* 1.5.1-dev.6: `Ledger:GetPaymentCustody()` (PAYMENT held by `tx.officer`, settled FIFO by that officer's TRANSFER deposits) -> Requests tab header "Held by officers, not deposited" (officers; red after 3 days) and per-request "Paid … — held by X / deposited". `Fulfillment:RemindHeldPayments()` 2s after the bank opens: chat line + StaticPopup "Deposit" (`DepositGuildBankMoney`, officer clicks). Still open from the accountability plan: own requests as debt, member self-deposit pairing, review of unrequested withdrawals.
* 1.5.1-dev.5: single `PopulateTrade` whispers via `Fulfillment:WhisperTradeOrder` -> `Delivery:WhisperTradeSummary` (name variants; `UnitName("NPC")` gives only the first name on this server). Items already in the trade window count toward the order (`CountInTrade`, measured before placing and shared across orders in Fill All), so they are not reported missing.
* 1.5.1-dev.4 (user report: after Mango's vault sync, gear/reagents showed under Other): `GetItemCategory` caches only when `item.infoChecked` (GetItemInfo succeeded) and trusts a cached "Other" only with `infoChecked`; good categories are remembered per item ID in `db.itemCats` and reused after a snapshot sync (INV_META wipes the tabs); INV_ITEM ignores the sender's fallback itemType "Other".
* 1.5.1-dev.3 (user report: "disconnected from the Chat Server", stutter, peers missing updates): Comms sends via token bucket (burst 6, 1 msg / 1.1s; the client allows ~10 burst then ~1/s per prefix and drops the rest), checks the `SendAddonMessage` result (3/8/false = throttled -> requeue + 3s pause), three queues (urgent control msgs > TX > INV_*), a queued TX/REQ with the same id is replaced, UI refresh debounce 1.5s (max 5s). `/vm diag` shows sent messages per command.
* 1.5.1-dev.2: member status messages (`Delivery:OnRequestUpdated`) only for changes with `updatedAt` within 15 min (login sync replayed old requests as news); Comms ignores REQ with `createdAt` before `db.epochAt` (last guild reset).
* dev.19: the merge also collapses several `TAB_PURCHASE` entries of the same amount within 2h (keeps the one with category + note; the dev.18 version skipped them, so the user's duplicate stayed). `/vm debug` logs removed/kept candidates. Ranking top bar shows totals of the listed mains (`panel.totalsText`).
* dev.18: `Ledger:MergeTabPurchaseDuplicates()` (officers, after every bank scan and 20s after login) deletes (synced tombstone) a plain gold OUT of exactly the tab cost within 2h of a `TAB_PURCHASE`, booked on GUILD or on the buyer (user report: 2x 100g for one tab).
* dev.17: multi-stack Withdraw waits for the previous stack to reach the bags and retries an empty pickup for ~6s (the server keeps the Guild Bank locked until it confirmed a move; before, step 2 failed and every click withdrew one more stack). A partly failed attempt is remembered in `Fulfillment.partialWithdrawn[reqID]` (local), so the next Withdraw only takes the rest. Mock: `M.bank.lockMoves`.
* dev.16: after every bank scan `Ledger:AutoPairReturns()` (officers) pairs each `BANK_LOG` deposit with the most recent open `BANK_LOG`/`FFA_SCAN` withdrawal of the same main, item and count, with no time limit (REQUEST withdrawals and GUILD/UNATTRIBUTED never). A manual Unpair sets `noAutoPair` on both entries, synced as TX state flag `3` (1.4.x reads it as active). Manual Pair has no time limit either. `CompleteRequest` from APPROVED (no VM withdrawal) tombstones the officer's matching manual OUT within 48h (`ReconcileDirectWithdrawal`).
* Guild-wide reset (two-step): admin `VM:RequestGuildReset()` (typed RESET popup / `/vm resetguild`) -> `RESETREQ|id|by|at` stored as `db.pendingReset` (24h) -> Guild Master (rank 0) approves via popup (typed RESET) -> `VM:ResetGuildData()` bumps `dbEpoch`, `VM:WipeGuildData()` (ledger, requests, inventory, pendingCod; config kept) and sends `EPOCH|n|approvedBy|at`. EPOCH is accepted only from admin senders with a GM `approvedBy`; HELLO never wipes. Admins re-announce EPOCH to lagging peers and re-announce pending requests when the GM says HELLO. Messages from peers on an older epoch are ignored (`peerEpochs`). `RESETDECLINE` from the GM clears the request.
* Compatibility with released 1.4.2/1.4.3 (protocol 6): they adopt ANY higher epoch (EPOCH or HELLO, no checks) and also wipe tab rules + alt links. A GM reset therefore resets them too; `ResetGuildData` picks an epoch above `Comms.maxSeenEpoch` and re-sends RULE/ORANKS/MAIN after 3s so 1.4.x clients get their config back (they accept RULE/MAIN from rank 0/1). A reset started from a 1.4.x client is rejected by 1.5.0 clients (no GM approval). 1.4.x clients ignore unknown messages (RESETREQ, ORANKS, INV_GOLD) and extra fields; they value TRANSFER/voided pairs differently, so their Ledger totals can differ until they update.
* Item valuation: Ledger & Ranking always use the current AH price (`VM:GetValuationMode()` always returns "live"; stored `unitPriceAtTime` is only a fallback when no current price exists). User decision: values at time of entry caused balances to drift when prices changed, so the option was removed (no guild setting, no VALMODE message, no per-user toggles).
* In-game (dev.11): the bank session opens via `GuildBankFrame` OnShow ("frame-show"), Withdraw works, but auto-open did not show the window. dev.12: a `GuildBankFrame` hide within 3s of opening is ignored (bag addons replace the default frame), auto-open is attempted at 0.25s/1.5s/3s (skipped if the player closed the window or the bank closed), the sticky re-show window is 5s, and `/vm debug` logs the auto-open decision and who hid the main window (`debugstack`).
* dev.13 (user report: auto-open only worked on the 2nd bank visit after login, EllesmereUI bags): quiet events (money/tab updates) no longer START a session, they only keep an open one alive (a quiet open before the first visit swallowed the auto-open). `frame-show` in a session that has not auto-opened yet triggers `Scanner:ScheduleAutoOpen()` (once per session).
* dev.14 (pre-release review): Settings rebuilt in a scroll area with `memberSec` (own client only), `officerSec` (officer workflow: auto-open, member whispers, auto-fill mail; dimmed/disabled unless `IsOfficer`) and `adminSec` (tab rules, officer ranks, guild reset; dimmed/disabled unless `IsAdmin`). Tooltip helper `AttachHelp`, per-tab help modal `UI:ShowTabHelp(key)` with *?* buttons on Vault/Ledger/Ranking/Roster (Everyone vs Officers sections), role badge in the header (`UI:UpdateRoleBadge`). Fix: Fill All with several gold requests now completes them together (`CompleteFromTransfer` matches the summed amount).
* Settings no longer shows the bare protocol number ("v7" confused users); it shows sync compatibility instead (`Comms:GetPeerCompatibility()` from `Comms.peerVersions`, filled by HELLO: members seen in the last 3h and those with a lower `VM.VERSION`). The protocol number is still in `/vm diag`.
* 1.6.3-dev.2 (user report: vault shrank from 37 to 7 entries, "scanned 10h ago by Otto (synced via Kaiju Noy)", the guild has one tab): sender: `ScanBank` retries slots with texture but no link up to 6x (1s) and then publishes nothing (before: after 2 retries the scan was published without those items); a tab with `isViewable == false` and no old data also makes the scan incomplete. Complete window scans set `inv.windowScan`; `INV_META` field 6 and `INV_DELTA` field 14 = "1" (older builds ignore extra fields and relay without it). Receiver: a newer `INV_META`/`INV_DELTA` without the marker is refused unless this client has no vault items (`AcceptVaultSnapshot`); refused times go to `inv.rejectedScan`, `INV_TAB`/`INV_ITEM` of a refused snapshot are dropped, `Comms:GetKnownInvTs()` (max of lastScan/rejectedScan) is sent in HELLO and used for "peer has newer" so peers are not asked for it again. Consequence: 1.6.3 clients with data ignore snapshots scanned or relayed by 1.6.2 and older. `tests/scenario_partial_vault.lua`.
* 1.6.4-dev.2 (user report: crafting mats vanished again, relayed by a 1.6.3 member): a vault snapshot is ~40 low-priority messages at ~1/s; a receiver that zones/logs out mid-transfer kept a partial copy marked `windowScan` and relayed it. `INV_META` field 7 = item entry count, `INV_DELTA` field 15 = entry count after the delta (1.6.3 ignores both). Receivers: `AcceptVaultSnapshot(marker, count)` needs marker + count (1.6.3 scans/relays are refused while we have data); `inv.expectedEntries`, `Comms:IsVaultComplete()`; an incomplete copy is not relayed (`ExecutePendingHelloSync`, `BroadcastInventory` sends it unmarked), `GetKnownInvTs()` reports `lastScan - 1` once no INV message came for 20s (`Comms.lastInvMsgAt`) so peers resend; the same snapshot again refills an incomplete copy (`refill`); checks 60s after a META / 20s after a delta send a HELLO (max every 120s). Own scans clear `expectedEntries`. Tests in `scenario_partial_vault.lua`.
* 1.6.5-dev.2, released in 1.6.4 (user report: 12 Unattributed Deposits although the item/money logs show the names): `GetGuildBankTransaction`/`GetGuildBankMoneyTransaction` return no name until the client loaded it, and those lines were booked as UNATTRIBUTED (a later scan with the name then booked them again). Now: `IsUnnamedLogName` (nil, empty, UNKNOWNOBJECT) lines are skipped for up to 4 re-scans 3s apart per session (`unnamedDeferrals`, reset on session open), then booked unattributed; a named line without a match first claims an unattributed BANK_LOG/FFA_SCAN or BANK_MONEY_LOG entry of the same direction and item/count or amount within 2h (`ClaimUnattributed` -> `Ledger:AttributeLogEntry`: rawSender = name, player/attributedTo only if still UNATTRIBUTED, synced); `Ledger:MergeUnattributedDuplicates()` (officers, every scan and 20s after login) tombstones the unattributed copy of an old double booking (or keeps an officer-assigned unattributed copy and drops the named one). `tests/scenario_unnamed_log.lua`.
* 1.6.5-dev.3, released in 1.6.4 (in game: the merge removed 11 of 12 unattributed entries; the 12th, Mahia 8g, was booked on her as TRANSFER 8g with 1g transferred): `MergeUnattributedDuplicates` also matches named TRANSFER entries (money-log gold, `IsMoneyLogEntry`); unnamed candidates stay BANK_LOG/FFA_SCAN/BANK_MONEY_LOG. The merge is officer-only (synced tombstones): on a member character nothing happens. Note: dev builds 1.6.5-dev.1/dev.2 numbering: dev.2 was the late-names fix (released in 1.6.4), so the next build is dev.3.
* 1.6.5-dev.5 (user report: after a sync from Mahia (1.6.4) every vault item showed as Gear): newer clients return `INVTYPE_NON_EQUIP_IGNORE` as equip slot for items that are not worn; scan/sync/category code took any `INVTYPE_*` as gear. `VM:CleanEquipSlot()` (nil for empty, non-INVTYPE, NON_EQUIP_IGNORE, NON_EQUIP) in `ScanBank`, Comms `INV_ITEM`/`INV_DELTA`, `GetItemCategory`. Category cache version `db.itemCatsVersion = 2` (`ResetStaleCategories`: wipes `db.itemCats`, clears `cachedCategory` and bad equip slots once). The user's client has no global `GetItemInfo` (only `C_Item.GetItemInfo`): BankScanner/Comms/Core/UI use a file-local `GetItemInfo(...)` wrapper that looks up `_G.GetItemInfo` or `C_Item.GetItemInfo` on every call (so `if GetItemInfo then` is always true now; callers handle nil returns). `tests/scenario_equip_slot.lua`.
* 1.6.5 release (code review before release, no critical findings): Comms sends `INV_ITEM`/`INV_DELTA` equip slots through `VM:CleanEquipSlot` (receivers on 1.6.4 no longer see NON_EQUIP_IGNORE); `ScanBank` prints a chat notice once per bank session (`Scanner.incompleteNoticeSession`) when a scan is dropped because item data had not loaded. Test in `scenario_partial_vault.lua`.
* 1.6.6-dev.2 (officer saw "Tom Blackrose missed the guild reset: re-sent it (epoch 3)" repeatedly; reset approved by a character that is no longer Guild Master): receivers accept `EPOCH` only if `approvedBy` is rank 0 now, so every re-send was ignored. `Comms:GetEpochApprover()` returns the current Guild Master (own character if GM, else roster rank 0 for admins) when the stored approver is known in the roster but not rank 0; `db.epochApprovedBy` keeps the original name. Test in `scenario_reset.lua`.
* 1.6.7-dev.2 (user report: with EllesmereUI the minimap button first sat outside the grouped icons, then moved in by itself): `MM:SyncVisibility` runs on every `GUILD_ROSTER_UPDATE`/`PLAYER_ENTERING_WORLD` (and `Minimap` OnSizeChanged) and re-anchored the button to the minimap rim, pulling it out of the minimap addon's grouping until that addon re-collected it. `IsManagedElsewhere()` (parent not `Minimap`, or first anchor relative to another frame) now skips positioning, frame level and dragging; drag and Reset Position force it. Mock frames now keep parent/points. `tests/scenario_minimap.lua`.
* 1.6.6 re-release: the first "Release v1.6.6" commit was never tagged; 1.6.7-dev.2 (minimap button) was folded into 1.6.6 at the user's request, untested in game.
* 1.6.7-dev.2 (user report: officer withdrew own recipe request, clicked "Pay now" without enough gold, got a "blocked by Blizzard UI"-like message; ROG Ally): no protected call runs on that path (PayOwnRequest returns before DepositGuildBankMoney), suspected taint: 13 places wrote `dlg.data = {...}` on the shared StaticPopup frames after `StaticPopup_Show`. Now the data goes as the 4th argument of `StaticPopup_Show` (Blizzard sets it before OnShow, so OnShow defaults now work too). `OfferOwnPayment` shows no popup when the bags hold less than the owed amount. Mock `StaticPopup_Show` keeps `data`. `tests/scenario_popup_taint.lua` (static check for `.data =`).
* 2.0.0-dev.1 (user: members/officers without an auction addon priced items at the vendor price, so members paid the 1g minimum; 1.6.7 renamed 2.0.0 at the user's suggestion): new `Prices.lua`. `VM:GetItemAHPrice` = newest of own addon price (Auctionator age via `GetAuctionAgeByItemID`, other addons = now) and `db.sharedPrices` (cached 30s, `VM:InvalidatePriceCache`); never vendor. `VM:GetEffectiveLivePrice` = AH, then `VM:GetItemVendorPrice`, then the stored fallback (same order as before for no-AH items). Vault scans now store `ahPrice = 0` for vendor-only items. Publish (`Prices:Publish`, 45-75s after login, 10-20s after AUCTION_HOUSE_CLOSED, only with a price addon): vault/request/90-day Ledger items whose own price is new, moved >=5% or is >=3 days newer than the shared entry. `PRICE|p|...` / `PRICE|r|...` (base 36 `id:price:at`, low queue). HELLO field 12 = `Prices:GetMaxTs()`; peers with newer prices answer after 2-8s unless a `PRICE|r` was seen in the last 20s (max 600 entries). UI: orange * on vendor-priced Vault rows, price source line in the item tooltip, `VAULTMANAGER_APPROVE_VENDOR` confirm for % of AH requests without an AH price (UI only; `Fulfillment:ApproveRequest` unchanged). All test scenarios load `Prices.lua`; `tests/scenario_prices.lua`.
* 2.0.0-dev.2 (user: important information in popups instead of chat, reopenable; approved: keep a short chat line, store the newest 50 per character): new `Notify.lua` (`VM:Notify`, module `VM.Notices`; a module named `VM.Notify` clashed with the method). Popup is an own frame (no StaticPopup), shown 0.5s after the notice, after PLAYER_REGEN_ENABLED in combat, and 8s after login when unread notices exist; OnHide marks all read (script set after the first Hide). Converted: incomplete bank scan, reset adopted/requested/declined/done, new requests (officers), new version (was a raw print), member request status (replaces the UIErrorsFrame line), CoD payment received, own debt without gold, refund to hand over, Guild Needs offer/payout/thanks. Header button "Notices (n)", Settings "Notice popups", `/vm notices`. Core has a fallback `VM:Notify` (chat only) until Notify.lua loads. `tests/scenario_notices.lua`; all scenarios load Notify.lua.
* 2.0.0-dev.3 (user: no popups in raids/dungeons; only in rest areas, also at level 60; player chooses popups or only an indicator): `Notices:CanPopUpNow()` = out of combat, not `IsInInstance()`, `IsResting()` (rest state also applies at max level). Waiting popups open on PLAYER_UPDATE_RESTING / PLAYER_REGEN_ENABLED / PLAYER_ENTERING_WORLD. Indicator: header button count plus gold "!" on the minimap button (`MM:UpdateNoticeMark`), tooltip line, Shift-click toggles Notices. Mock: `M.resting`, `M.inInstance`.
* 2.0.0-dev.4 (user: split notices into member and officer parts; news only once, member tasks stay until done; footer note about the settings; approved: popup once per login with open tasks and on new tasks, shared vs personal officer tasks, separate officer popup setting, new Guild Needs as news): Notify.lua builds tasks from the data (`N:GetTasks()` -> `{mine, officer}`, cached 2s, `BuildTasks` in pcall). Mine: debt (`Fulfillment:GetOwedAmount` on FULFILLED requests of my main), APPROVED/PREPARED own requests, APPROVED own Needs offers. Officer: PENDING count, APPROVED count, PREPARED by me, `Needs:GetOfficerActionCount`, `Ledger:GetHeldCash(me)`, pending reset (GM only). `N:CheckTasks()` (login +8s, then `C_Timer.NewTicker` 15s): task keys not seen this session pop the window up (first check = once per login). News entries carry `officer = true` (new requests, offers/payouts, CoD received, refund, reset requested/declined) and follow `uiPrefs.officerPopups` (Officer Settings); hidden for non-officers. New Guild Needs announcements and a new bank tab (`N:CheckBankTabs`, per-character `tabs` count) are news. Own debt without gold is a chat line now (the task covers it). Badge/minimap = unread news + open tasks (`N:GetAttentionCount`). `tests/scenario_notice_tasks.lua`.
* 2.0.0-dev.5 (user: 15s task checks too often; check in rest areas, 30-60s, or on officer actions; officers should read the bank log before withdrawing so requests are not filled twice): `N:RequestCheck()` (3s debounce) from `UI:RefreshAll` (covers synced REQ/NEED/NOFFER via the Comms UI refresh and own actions), after a bank scan pass and on entering a rest area; fallback ticker 60s only when `CanPopUpNow()`. Bank: `RunFullScanPass` sets `Scanner.logsReadSession = sessionId`, `Scanner:HasReadLogs()`. `Fulfillment:PrepareRequest(reqID, logsWaited)` waits (0.5s poll, max 10s) for the session log before claiming; if the request is no longer APPROVED afterwards it prints "already handled". `tests/scenario_log_before_withdraw.lua`.
* 2.0.0-dev.6 (user: some items should be free while the only tab is 50%; officers set 0/25/50/75% per item, hidden from members; approved: one rule per item for all tabs, 0% = guild pays everything (PERCENT 0, not FREE), all officers may set it, a change counts for requests not yet approved): `VM.ItemRules` in Prices.lua, `db.itemRules[itemID] = {pct (-1 = tab default), at, by}` (kept on guild reset, like tab rules). `IRULE|p|r|id:code:at,...` (base 36, code = pct+1, 0 = tab default; normal queue; accepted only from officer senders, newest wins). HELLO field 13 = `ItemRules:GetMaxTs()`, answers like PRICE (2-8s, suppressed after a `IRULE|r`). `VM:GetEffectivePriceRule(tab, itemID)` (LOCKED tab wins, then item rule, then tab rule) used by CreateRequest, ApproveRequest (re-applies the current rule for PERCENT/FREE requests before locking the price), Vault rows and the Assign modal. `CalculateMemberTotalPrice` PERCENT <= 0% returns 0 (no 1g minimum). Vault: officers click the price (`row.priceBtn`, `UI:OpenItemPriceMenu`), blue + marks items with their own price, "Free" in green. Direct bank-log withdrawals stay 100% AH. `tests/scenario_item_price_rules.lua`.
* 2.0.0-dev.7 (user screenshot: header "Vault scanned 158h 53m ago by Mango (synced via …)" wrapped over 6 lines and the age looked wrong): scan times are stored as `GetServerTime()` but the header and minimap tooltip compared with `time()` (PC clock). New `VM:ServerNow()` and `VM:FormatAgo()` ("6d 14h"); header shows "Scanned X ago" on one line (no word wrap), details in a hover tooltip (`mainFrame.scanInfoTip`). `/vm diag` adds "Vault scanned" and "Clock: server minus PC (s)". If the age is still wrong, that diag line tells whether the clocks differ or the snapshot is really old. `tests/scenario_scan_age.lua`.
* 2.0.0-dev.8 (user: Mango still listed with 10g held after depositing 5g, then 16g and 154g; this solves the open "Mango 10g" issue): `Ledger:GetPaymentCustody` keyed holders by `CanonicalActor`; PAYMENT `officer` was the first word ("Mango", from the trade window) and could not be resolved (e.g. two roster names starting with "Mango"), TRANSFER/BANK_MONEY_LOG used the full name, so transfers never covered the payments and `ReconcileHeldDeposits` (exact canonical compare) never matched. Now first-word holder names that match exactly one full holder name are merged (`HolderAliases`), and `ReconcileHeldDeposits` compares with `IsSameCharacter`. `tests/scenario_held_names.lua` (fails without the fix).
* 2.0.0-dev.9 (user: own recipe request still PENDING on the desktop PC although withdrawn and paid on the ROG Ally; Ledger shows it; header "Scanned ..." cut off): `Fulfillment:RepairFinishedRequests()` (run at the start of every `Notices:CheckTasks`): an open request with an active request charge in the Ledger (`Ledger:FindRequestCharge`) becomes FULFILLED (method BANK unless set), updatedAt bumped; officers broadcast it. REQ merge in Comms: a finished status (FULFILLED/DELIVERED/REJECTED/WRITTEN_OFF/DELETED) is never replaced by an open one (PENDING/APPROVED/PREPARED), and replaces an open one even with an older updatedAt (bumped to existing+1). Cause suspected: request timestamps use each PC's own clock (`time()`); the user's machines/peers may differ. Header now only "6d 14h ago" (tooltip has the rest). `tests/scenario_request_repair.lua`.
* 2.0.0-dev.10 (user: "cannot clear the news, only close"; the window only held an officer task; recipe request still PENDING after dev.9, so its delivery is not linked to the request in that PC's Ledger): task section titles say "(goes away when done)", "Clear news" only shows when there is news, footer hint on two short lines. Recipe: waiting for the Ledger lines.
* 2.0.0-dev.11 (user: Ledger on the desktop has no recipe line at all, so the ROG Ally's withdrawal/payment never reached it; also "cannot set the individual price"; Lightforge Belt 1g at 2g98s AH is correct: 50% = 1g49s, rounded to whole gold): `REQCHK|id,...` sent 25s after each HELLO (at most every 10 min, up to 3 messages) for open requests older than 10 min (`Comms:CheckOpenRequests`). Officers holding a finished copy answer after 1-5s with the REQ and all TX with that `fulfillmentId` (`Comms:OnRequestCheck`); any REQ seen for that id in the last 30s suppresses the answer. The timestamp catch-up misses entries older than the peer's newest one. Vault: officers get a visible blue "%" button (22px, at 460) next to the price instead of an invisible click area; price text 84px wide then. Tests extended (menu click from the row, REQCHK ask/answer).
* 2.0.0-dev.12 (user marked the recipe as self-paid on the desktop, but the withdrawal is still missing; ROG Ally and desktop share one account, so both cannot be online): Complete is active on APPROVED rows (CompleteRequest already supported APPROVED + ReconcileDirectWithdrawal). CompleteManually(paid) on an own request calls `Ledger:BookOwnDepositAsTransfer` (newest own BANK_MONEY_LOG IN of exactly the due amount since createdAt -> TRANSFER). `Ledger:ResolveRequestDuplicates(reqID)` after every received REQUEST/PAYMENT TX: one REQUEST charge per request (lowest id), payments of an equal amount beyond the charge dropped (dupOf, local). `tests/scenario_manual_complete.lua`.
* 2.0.0-dev.13 (user: after Complete/Paid, "Held by officers: Thall 9g"; they had deposited 16g, the price when withdrawn): `BookOwnDepositAsTransfer` takes the exact deposit or else the smallest larger one (transfer part = due, rest stays a donation); `ReconcileHeldDeposits` also looks at deposits since the createdAt of the holder's own requests with held payments (fixes the already-held 9g after login/scan).
* 2.0.0-dev.14 (user in game: "Cannot deposit, withdraw or combine split stacks" on Withdraw; wants approved-but-not-withdrawn visible): partial steps get `splitTo` (free slot in the same tab): SplitGuildBankItem -> PickupGuildBankItem(tab, splitTo), wait until that slot holds takeCount, then withdraw it as a full stack (in-tab moves are not logged, so the log shows the exact count). No free slot -> FailWithdraw with a hint. `Fulfillment.withdrawFailures[reqID]` (local) + `partialWithdrawn` shown on APPROVED rows. Mock: `M.bank.noSplitWithdraw`, gb-to-gb moves. `tests/scenario_split_stack.lua`. Untested in game whether splitting inside the bank is allowed on this server.
* 2.0.0-dev.15 (user: Fill Mail fills only the first name, the Name button does not switch): `Delivery:SetMailRecipientText` lifts a `SetMaxLetters` cap below the name length (suspected 12-letter cap of the Classic mail box), reads the box back and prints when it differs; `BeginMailRecipient` logs the variants (`/vm debug`) and prints when only a one-word name is known (no roster match); the Name button says when there is no other variant. Cause not confirmed in game.
* 2.0.0-dev.16 (user: recipe "You owe 9g" after deleting the duplicate 9g payment; the 16g late payment sat on another FULFILLED copy of the recipe request without a charge, which came from the ROG Ally): `GetOwedAmount` uses a per-frame twin index (same requester main/item/count, FULFILLED): copies without an active charge owe 0 and their settled amount counts for the lowest-id charged copy.
* 2.0.1-dev.2 (user: Notices window too big for one line; wants to open Vault Manager from it): `N:FitHeight` sizes the frame to the list height (min 170, max 440 or 45% of UIParent, then the scroll frame scrolls); hint moved to its own line above the buttons; `Open Vault Manager` button -> `N:OpenMain` (tab from task keys via `N:GetMainTab`: requests -> 2, needs -> 7), hides the notices. Tests in `scenario_notices.lua`.
* 2.0.1-dev.3 (user: repair bots for a raid were approved and delivered, the officer clicked Paid, but the guild should carry the cost): `Fulfillment:SetGuildPays(reqID, cat)` (officers; `CanSetGuildPays`: item request, PENDING/APPROVED/PREPARED, or FULFILLED while owed or within 7 days) sets `req.guildCategory` (RAID/MEMBER; the REQ field already existed for gold requests), PERCENT 0, quoted 0; active REQUEST charges get chargedTotalPrice/UnitPrice 0, isFFA false, `guildCategory` (TX field 24) and are re-broadcast; PAYMENT and DEBT_WRITEOFF entries on the request are tombstoned. `ApproveRequest` keeps PERCENT 0 for such requests; `RecordFulfillment` and the bank-log request match copy the category onto the charge. `Ledger:GetGuildPaysCategory(tx)` (charge 0g + category on the tx or its request) puts the derived subsidy in that category with note "Guild expense (Raid)" instead of Member. UI: row button *Guild pays* (6 row buttons now), popup `VAULTMANAGER_GUILD_PAYS` (Raid / Member / Cancel), tag `[Guild pays: Raid]`. `tests/scenario_guild_pays.lua`.
* 2.0.1-dev.4 (user: UI review, make it intuitive for members and officers without reading the help; approved points 1, 2, 3, 4, 5, 7 of the proposal): tab names Vault/Roster; Requests for non-officers puts other members' requests (not same character, not same main) in bucket `OTHERS` (section collapsed by default, summary "Your open requests"); request rows: `AddBtn(..., more)` specs go into `row.moreSpecs` and the "..." `row.moreBtn` (opens `UI:OpenChoiceMenu` with per-option tooltips and a min width), "done" specs are dropped, Approve + Withdraw only with the bank open, prepared-by-someone-else shows one disabled "Prepared"; Fulfill stays non-repeatable after it started (Complete becomes the visible step). Settings: `advancedSec` (key `advanced`, closed by default) holds Sync & Diagnostics and Local Maintenance; `officerSec`/`adminSec` hidden for non-officers; the Vault rule banner only jumps to Settings for officers. Vault `panel.UpdateScanButton` (Scan Now only when `IsBankCurrentlyOpen`, also from `UpdateScanStatusButton`). Ledger: guild expense modal became "Add Ledger Entry" with modes EXPENSE/GOLD (`UI:OpenGuildExpenseModal(mode)`), `row.hoverBtns` shown on row OnEnter and hidden when `IsMouseOver()` is false. Mock quirk: unset fields on frames (e.g. `scroll.secHeaders`, `row.actionLockUntil`) are stub tables, set them in tests. `tests/scenario_ui_simplify.lua`, `scenario_settings.lua` updated.
* 2.0.1-dev.5 (user: cannot link Vault items to chat): `TryLinkItem(link)` in UI.lua (`UI.TryLinkItem`): Shift = `ChatEdit_InsertLink`, then `ChatFrameUtil.InsertLink`, then `ChatFrame_OpenChat(link)`; Ctrl = `DressUpItemLink`. Wired to Vault `nameBtn`/`iconBtn` OnClick and OnMouseUp of request rows and Ledger item rows. Test in `scenario_ui_simplify.lua`.
* 2.0.1-dev.6 (user: see in VM who took what out of the bank; chose both a Ledger view and a Vault tooltip): Ledger `panel.viewBtn` (`uiPrefs.ledgerView` nil/NEWEST/OUT); `RefreshLedger` renders entry lines through `RenderTxRow(tx, grp, flat)` (extracted from `RenderGroup`); flat view = all non-derived, non-summary entries of all groups (legacy unless hidden), filter matches entry or group main name, sorted by timestamp, max 300 rows plus a note. `UI:GetRecentWithdrawals(itemID, n)` (OUT, not deleted/derived/dupOf/WRITE_OFF, newest first) feeds "Last taken out:" in the Vault row tooltip (ages from each PC's `time()`, like all Ledger timestamps). Tests in `scenario_ui_simplify.lua`.
* 2.0.1-dev.7 (user: Assign asks for copper, the guild works in whole gold; belt still 1g although own AH says 3g45, tooltip "shared by Sortestorm"): Assign modal price box in gold (shown rounded, stored x10000). `Prices:Describe` adds the price value and, when a shared price wins and the own addon differs, a "Your auction addon" line; `Prices:Explain` + `/vm price <link|id>` (plain `print`, not muted by the chat setting). Tests in `scenario_ui_simplify.lua`.
* 2.0.1-dev.8 (`/vm price` on Beaststalker's Belt: own Auctionator 3g45 26 days old, shared 2g20 "today", correct by the rules; user: fix the general case anyway): `LookupItemAHPrice` returns price, addon name; `Prices:GetOwn` -> price, at, addon: Auctionator age only when the price came from Auctionator, otherwise `db.lastAHSeen` (set on AUCTION_HOUSE_SHOW/CLOSED, 0 = never); `Publish` skips `at == 0`; `AgeText` says "age unknown" for 0; `/vm price` names the addon. Test in `scenario_prices.lua` (5b; advances past the login publish so step 8 stays quiet).
* 2.0.1-dev.9 (user screenshots: Ledger Reassign/X popped in on every row while moving/scrolling, stayed stuck on several rows and vanished when the member picker opened): `row.SetHoverButtonsShown` no longer shows/hides `row.hoverBtns`; it always shows them and sets alpha 1 (hover) or 0.35. Row show/hide relied on OnEnter/OnLeave plus `IsMouseOver()`, which misses events when rows move under the cursor. Mock gained `SetAlpha/GetAlpha`; `tests/scenario_ui_simplify.lua`.
* 2.0.1-dev.10 (user: a function to clear items with no real value (under 1g AH) out of the bank, vendor them and deposit the gold): new `Cleanout.lua` (`VM.Cleanout`, loaded after NeedsUI). Candidates from `db.inventory` (last scan): AH unit < `uiPrefs.cleanoutThreshold` (default 10000) selected; no AH price: grey (quality 0) selected, others listed unselected; no vendor price, PENDING/APPROVED requests and OPEN/STOCKED Guild Needs left out. `Withdraw` waits for `HasReadLogs`, moves whole stacks one at a time into an empty bag slot (waits for arrival, honours tab withdrawals left). Per-character `db.cleanout[me]` = items {id,count,at} waiting for their log entry, sell[id], gold {amount,at}, saleGold (TTL 3 days). `Sell` (merchant open; button next to MerchantFrame on MERCHANT_SHOW) sells whole stacks up to the remaining count via `UseContainerItem`. `DepositSaleGold` -> `DepositGuildBankMoney`. Ledger: money-log deposits are claimed in `ScanMoneyLogs` before the held-payment transfer (`ClaimGoldDeposit` -> GOLD IN on GUILD, category `CLEANOUT`); `Cleanout:Reconcile()` (in `RunFullScanPass` before AutoPairReturns) moves this officer's BANK_LOG/FFA_SCAN OUT and BANK_MONEY_LOG IN entries that arrived after the clean-out (updatedAt >= at-5, timestamp >= at-2h, exact id/count or amount) to GUILD/CLEANOUT, note "Clean-out". `ReconcileHeldDeposits`/`BookOwnDepositAsTransfer` skip deposits on GUILD. Category label "Clean-out" (not in the pickers). `/vm cleanout`. `tests/scenario_cleanout.lua`; mock `UseContainerItem` + `M.merchantOpen`, item `quality`.
* 2.0.1-dev.11 (user screenshot: dev.9 dimming stuck at full on some rows and dim on others, looked like fading): hover alpha dropped; entry buttons are always shown at alpha 1 (OnLeave is missed when rows move under the cursor).
* 2.0.1-dev.12 (user screenshot: Mango "Owes 38g" on a FULFILLED BANK request for 1x Malleable Essence, user says he returned it; "..." menu had no Refund, so this PC has no REQUEST charge for it): `GetOwedAmount` returns 0 when `Ledger:FindRequestCharge(req.id)` is nil (debt only against a Ledger charge). Tests that built requests without a charge now add one (`scenario_privileges`, `scenario_refund` invalidates the request index after direct ledger writes).
* 2.0.2-dev.2 (user: Clean Out should be a tick list, let you pick one or several tabs, and be officers only; the tick list and officer gate already existed in dev.10): `uiPrefs.cleanoutTabs` = set of chosen tabs (nil = all; unticking the last returns to all); `GetCandidates(threshold, allTabs)` honours it; tab picker popup under the *Tabs* button (checkbox per purchased tab with candidate counts, All tabs / Done); *All* / *None* buttons; `RefreshFrame` hides the window for non-officers; `Sell` checks `IsOfficer`. Window 470 high. Tests 7-8 in `scenario_cleanout.lua`.
* 2.0.2-dev.3 (user: Clean Out popped up in the middle of the screen, should be in front or beside): window strata FULLSCREEN_DIALOG (main window is DIALOG + toplevel and covered it); `PlaceFrame` anchors TOPLEFT to the main window's right edge when it fits on screen, else to its left edge, else centred on it; centre of the screen when the main window is closed.
* 2.0.2-dev.4 (user: typing 5 + Enter in the Clean Out limit box jumped back to 1g): OnEnterPressed called ClearFocus before GetText; in the game ClearFocus fires OnEditFocusLost synchronously, which rewrote the text with the old threshold. Value is read first now (also on focus lost), box no longer numeric so decimals work (comma accepted). Test 7b emulates the synchronous focus-lost.
* 2.0.3-dev.2 (user screenshot: 20x Superior Discolored Healing Potion "AH 22s vendor 50s"; AH was per item, vendor per stack): row AH text uses `ahUnit * count`; tooltip adds the per-item line. Test in `scenario_cleanout.lua`.
* 2.0.3-dev.3 (user: withdraw for the AH or for clean out; vendor with one click, at the AH get the right items listed, settle afterwards or vendor them; approved: all items may go to the AH, settlement from AH mails plus manual fallback, AH cut and lost deposits deducted, officers only): Cleanout.lua state adds `ah[id]` (outstanding AH count), `posted` {id,count,deposit,at} (30 days), `returns`. Candidates: `defaultMode` VENDOR/AH, `canVendor`, `overLimit`, `uiPrefs.cleanoutShowAll`. Row mode button (`frame.modes`). `Withdraw` books AH stacks into `s.ah` (pending item `ah = true`, note "Clean-out (for the AH)"). AH panel `VaultManagerCleanoutAHFrame` on AUCTION_HOUSE_SHOW (`PutOnAuction`: Auctions tab, pickup, `ClickAuctionSellItemButton`). `OnAuctionPosted` (hooks PostAuction and StartAuction): item from `GetAuctionSellItemInfo` (10th return = id, else name), deposit = money drop after 1.5s. `OnMailTaken` (hooks TakeInboxMoney/TakeInboxItem/AutoLootMailItem, 30s dedupe): seller invoice or `AUCTION_SOLD_MAIL_SUBJECT` -> net = money - deposit; `AUCTION_EXPIRED/REMOVED_MAIL_SUBJECT` with item -> posted entry removed, deposit subtracted from `saleGold` (may go negative). `MarkSold` (popup `VAULTMANAGER_CLEANOUT_SOLD`), `SendToVendor`, `ReturnToBank` (current tab, whole stacks; IN BANK_LOG entries reconciled to GUILD "Clean-out: back in the bank"). Mock: inbox invoice/take functions, auction sell slot/PostAuction. `tests/scenario_cleanout.lua` step 8.
* 2.0.3-dev.4 (user: a list of what was taken out; some items cannot be vendored, some go back to the bank, some must be destroyed): `GetTakenItems()` = `s.sell` (kind VENDOR) + `GetAHItems()` (kind AH), shown in the window section "Taken out, not settled yet" (`CreateAHRow`: Sold for... (AH only), Vendor/AH switch (`SendToVendor`/`SendToAH`), Bank (`ReturnToBank(id, kind)`), Destroy (popup `VAULTMANAGER_CLEANOUT_DESTROY` -> `MarkDestroyed(id, kind)`, only the part not on the AH; the GUILD withdrawal stays, nothing is deleted by the addon)). Tests in `scenario_cleanout.lua`.
