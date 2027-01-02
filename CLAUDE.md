# Vault Manager — Working Notes for Claude

Guild bank addon for **WoW Forever** (custom Classic Era 1.15.x, Interface `16001`). Pure **Lua 5.1**, no libraries. Published on CurseForge. Repo: `thallspring/VaultManager`.
Start a new thread by reading `STATUS.md` (where we are) and `DECISIONS.md` (what is decided).
Detailed per-build history and the old audit brief: `docs/DEVLOG.md` (read only when you need the background of a specific mechanism; add a short note there for every dev build).

## 1. How we work
* The user (guild master / officer, tests in game) writes **Danish**; answer in Danish, short and concrete. Explain causes in plain words, no code walls.
* Everything in the repo is **English**: UI text, code comments, commit messages, CHANGELOG.
* The user tests each dev build in game and reports with screenshots, `/vm diag` output or `/vm debug` lines. Ask for exactly the lines you need.
* Before a bigger feature: give a short proposal with the decisions the user must make, then build after approval.
* After a change: say what was fixed, how to test it in game, and that it is untested in game.
* **Never hardcode** guild names, character names or server data; everything works for any guild.
* Don't create pull requests unless asked.

## 2. Branches, builds, releases
* `develop` = permanent dev branch; the user's addon folder tracks it (`git pull` + `/reload`). `main` = last release. Old `dev/*` branches are finished.
* Dev builds: keep `.toc` at the last release, set `VM.BUILD = "x.y.z-dev.N (date)"` in `Core.lua` (shown in header, chat on load, `/vm diag`). Bump N on every pushed change the user should test.
* **Release** (when the user says "push"/"release"): in `CHANGELOG.md` date `## [x.y.z] - Unreleased`; bump `## Version` in `VaultManager.toc`; fallback `ver = "x.y.z"` in `VM:GetAddonVersion` (Core.lua); `VM.BUILD = nil`; update the release line in this file; run tests; commit "Release vX.Y.Z"; push `develop`; `git push origin HEAD:main`. Then start the next dev build (`VM.BUILD = "x.y.(z+1)-dev.1 (…)"`, new `## [x.y.(z+1)] - Unreleased`), commit "Start x.y.z development", push.
* **The cloud session cannot push tags** (proxy disconnect). Give the user, as separate bash blocks: `git pull` (develop contains the release commit), `git tag -a vX.Y.Z <release sha> -m "Release vX.Y.Z"`, `git log -1 --oneline vX.Y.Z` (must show "Release vX.Y.Z"), `git push origin vX.Y.Z`. Do not tag `origin/main`: the addon folder fetches only `develop`, so `git fetch origin main` updates FETCH_HEAD but leaves `origin/main` stale. A pushed `v*` tag runs `.github/workflows/release.yml` (BigWigs packager -> CurseForge; release notes = only the matching `## [x.y.z]` section). Check with `git ls-remote --tags origin`. If a version was never tagged, fold its notes into the next release.
* **Current release: `v2.0.5` (2027-01-02)**, tagged releases `v1.5.0`–`v1.5.2`, `v1.6.1`–`v1.6.6`, `v2.0.0`, `v2.0.1` (v2.0.2 was never tagged; its notes are in 2.0.3), `v2.0.3`, `v2.0.4` and `v2.0.5` (tags pushed by the user). `develop` = `2.0.6-dev.1`. Dev builds send no addon version in HELLO/VER (only the build tag), so members get no update notice from them.

## 3. Conventions
* `.lua` files and `CHANGELOG.md` use **CRLF**; edit with a Python load/replace that keeps `\r\n` (assert each old string occurs once). New files: convert to CRLF.
* CHANGELOG is user-facing only (no file/function names): `### Added / Changed / Fixed / Removed`.
* Commit messages end with the attribution lines from the system reminder; no model names in commits or code.
* Tests: `sh tests/run_all.sh` (Lua 5.1 + `tests/wowmock.lua`, scenarios print `OK`/`FAIL`). Add or extend a scenario for every fix. Mock quirks: unknown frame fields return a stub table (compare flags with `== true`/`tonumber`), `print` goes to `M.prints`, sent addon messages to `M.sent` (queued; `M.advance(n)` first), `GuildBankFrame` starts shown.
* Requests: a finished status never goes back to an open one in sync; open requests with a request charge in the Ledger are closed (`Fulfillment:RepairFinishedRequests`). Request/ledger timestamps still use each PC's `time()`.
* Times: scan and sync timestamps are server time; compare with `VM:ServerNow()` (not `time()`), format ages with `VM:FormatAgo()`.
* Lua pitfalls seen here: `x and f()` keeps only one return value; `gsub` returns two values (wrap in parentheses before `tonumber`); check new globals with `luac5.1 -l -p file | grep SETGLOBAL`.
* Sync messages must fit **255 bytes including the guild name**; shorten optional text, never drop required fields.

## 4. Files
| File | Role |
| :--- | :--- |
| `Core.lua` | Bootstrap, guild-bucket DB (`VaultManagerDB`, account-wide, so all characters of an account share data), ranks, names (`ResolveNameKey`, `CanonicalActor`, `GetMainFor`), prices, money format, tab rules, `/vm` commands (`diag`, `debug`, `perf`, `scan`, `resetguild`). `VM.MemberStatus`: Legacy/Active set by hand (`db.memberStatus`, `MSTAT`, HELLO field 14); `IsLegacyMember` is for display, `IsMissingFromRoster` for rights and deliveries. `VM.VERSION = 9` (protocol), prefix `VMGR_V1`. |
| `Prices.lua` | Guild price list (2.0): `db.sharedPrices[itemID] = {p, at, by}`; own auction addon vs shared, newest wins (`Prices:GetBest`); vendor only as last resort (`VM:GetEffectiveLivePrice`). `PRICE|p|r|id:price:at,...` (base 36) publish after login / AH close, answers to HELLO field 12 (newest price time). Also `VM.ItemRules`: officer price per item for all tabs (`db.itemRules`, `IRULE|p|r|id:pct+1:at`, HELLO field 13); `VM:GetEffectivePriceRule(tab, itemID)`. |
| `Notify.lua` | Notices (2.0): window parts For you / Officer to-do (tasks from the data, `N:GetTasks`, checked on data changes via `N:RequestCheck` plus every 60s in rest areas, stay until done) / News. `VM:Notify(text, {key, chat, noPopup, officer})` = chat line + entry in `db.notices[character].list` (newest 50, same key within 10 min replaces) + popup window (`VaultManagerNoticeFrame`) only when `IsResting()`, out of combat and outside instances, if `uiPrefs.noticePopups` (officer part: `uiPrefs.officerPopups`); else waits (PLAYER_UPDATE_RESTING/REGEN/ENTERING_WORLD). Unread: header button count + gold ! on the minimap button (Shift-click opens). Module is `VM.Notices` (not `VM.Notify`: that is the method). Use it for important messages; direct click feedback and errors stay `VM:Print`. |
| `Comms.lua` | P2P over the GUILD addon channel: token bucket (burst 6, ~1 msg/1.1s), queues urgent > TX/NEED > INV/PRICE, HELLO (field 12 = price time, 13 = item rule time, 14 = member status time, 15 = bookkeeping time)/VER, PRICE, IRULE, MSTAT, REQCHK (open request ids; officers answer with finished REQ + its TX), REQ, TX, RULE, MAIN, ORANKS, EPOCH/RESETREQ, INV_META/TAB/ITEM/DELTA/GOLD, TABREN/TABALIAS, NEED/NOFFER. Own echoes are ignored. |
| `BankScanner.lua` | Bank session detection, tab/log/money-log scans (`HasReadLogs`: withdrawals wait for the session log), inventory broadcast, dedupe against requests, auto-open. |
| `Ledger.lua` | Transactions, zero-sum GUILD subsidy, payments/transfers/refunds custody, pairing of returns, tab-purchase merge, `ReconcileHeldDeposits`. |
| `Fulfillment.lua` | Request lifecycle and bank withdrawals, mail/trade filling, payments and debt. |
| `Delivery.lua` | Name variants, whispers, member status notices, CoD tracking. |
| `Needs.lua` / `NeedsUI.lua` | Guild Needs (tab 7, shown 3rd): needs, offers, deposit matching, payouts, item picker. |
| `DebtsUI.lua` | Debts tab (tab 8, officers): who owes for delivered requests (`Fulfillment:GetDebtOverview`). Shown instead of Ledger/Ranking with `VM.Bookkeeping` (Core.lua, `db.bookkeeping`, `BOOKS`, HELLO field 15) on `REQUESTS`; tab visibility in `UI:IsTabAvailable`. |
| `Cleanout.lua` | Clean Out (officers): list cheap bank items, withdraw for vendor or AH, sell at a vendor, AH list + sale settlement from AH mails (hooks `TakeInboxMoney`/`TakeInboxItem`/`AutoLootMailItem`/`PostAuction`), deposit the sale gold; per-character state `db.cleanout[me]`, Ledger entries moved to GUILD (`CLEANOUT`) by `Reconcile`. |
| `Ranking.lua`, `Minimap.lua`, `UI.lua` | Leaderboard, minimap button, main window (7 tabs), Settings, modals. Shared widgets exported as `UI.W`, tab help in `UI.TAB_HELP`. |

## 5. Server quirks (must be preserved)
* Opening the Guild Bank fires no `GUILDBANKFRAME_OPENED`; detection uses `GuildBankFrame` OnShow ("frame-show") plus slot/log events. Bag addons (user runs **EllesmereUI**) hide the default frame right away.
* Slot/log events can also arrive **away from the bank** (another member using it): they open a quiet session for log scans only; the window auto-opens and the vault contents are scanned only when the bank window was really shown (`Scanner.windowSeen`).
* Part of a stack cannot leave the Guild Bank ("Cannot deposit, withdraw or combine split stacks"): Withdraw splits into a free slot of the same tab first, then takes that whole stack.
* The server keeps the bank locked until it confirmed a move (multi-stack withdraw waits and retries). Unknown events throw on `RegisterEvent` -> always `pcall` (`SafeRegister`).
* Two-word character names (`Mango Tidecaller`); bank logs and `UnitName("player")`/`UnitName("NPC")` often give only the first word. Always resolve through the roster (`CanonicalActor`, `IsSameCharacter`).
* Newer clients: equip slot `INVTYPE_NON_EQUIP_IGNORE` for items that are not worn (always go through `VM:CleanEquipSlot`); some clients have no global `GetItemInfo`, only `C_Item.GetItemInfo` (file-local wrappers).
* `MAX_GUILDBANK_TABS = 8`, money log index 9. Item data may be uncached: use `Needs:GetItemName/GetItemIcon` style fallbacks (C_Item, tooltip query).

## 6. Domain rules (must be preserved)
* **Zero-sum ledger**: member balances + GUILD net to the bank's value. Items valued at the current AH price. Tab rule `PERCENT` (member pays a share, rounded to whole gold, min 1g; rest = GUILD subsidy), `FREE` (pays 0, debited full value). An officer item rule (0/25/50/75%, all tabs) overrides the tab rule except LOCKED; 0% = PERCENT 0 (pays 0, GUILD subsidy, no 1g minimum). Direct withdrawals are charged 100% AH; returns are auto-paired with withdrawals.
* Member payments (Trade/CoD) are credited to the member and held by the officer until deposited (`TRANSFER`).
* Guild Needs payouts are gold OUT on the member (`NEED_PAYOUT`, whole gold, min 1g), paid through an approved gold request; deposits without an offer on paid needs get an automatic offer.
* Ranks: admin = rank index 0/1 (config, tab rules, reset); officer functions also for ranks with officer chat rights in Guild Control. Never by rank name.
* Guild-wide reset: admin requests, the Guild Master approves; EPOCH only accepted from admin senders with GM approval; admins re-announce to members who missed it.
* Never auto-click Send Mail or Accept Trade; Fill only populates. Whispers plain text only.
* No broadcast storms: random delays, peer suppression, deltas instead of full snapshots, re-broadcast only on content change.

## 7. Status and decisions
* Current versions, open bugs, untested items and next steps: `STATUS.md`. Update it with every dev build and release.
* Standing decisions agreed with the user: `DECISIONS.md`. Add a line when the user decides something new; never re-ask what is decided there.
