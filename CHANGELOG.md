<!-- User-facing release notes only: no file names or code internals. Use Added / Changed / Fixed / Removed. -->

# Changelog

All notable changes to **Vault Manager** will be documented in this file.

## [2.0.6] - Unreleased

## [2.0.5] - 2027-01-02

### Fixed
- **Gold to deposit after a trade or Cash on Delivery** is now exactly what the member paid. Gold an officer had deposited too much earlier was taken off the next payment, so a payment of 101g could show as 94g 73s 20c to deposit.

## [2.0.4] - 2026-12-30

### Added
- **Ledger and Ranking are now optional** for the whole guild (Settings > *Guild Configuration* > *Bookkeeping* > *Requests and debt only*; Guild Master or the officer rank). Both tabs disappear for everyone, and officers get a **Debts** tab that shows who owes what, with *Paid* and *Write off*. Requests, payments and Guild Needs work as before, and everything is still recorded, so nothing is lost when you turn it on again. New guilds start with both off and can turn them on; guilds that already use Vault Manager keep them until they are turned off. Members on older versions keep seeing both tabs until they update.
- **Vendored** on vendor lines in Clean Out's *Taken out* list: for items you already sold at a vendor by hand, Vault Manager counts the vendor price of what is no longer in your bags, closes the line and adds the gold to the sale gold to deposit. Selling clean-out items by hand while a vendor is open is now counted by itself.
- **Deposited by hand** in Clean Out's *Taken out* window: if you already put the sale gold into the Guild Bank yourself, pick that deposit from your last ones. It is moved from you to the guild as clean-out sale gold, and the sale gold is settled, so nothing is deposited twice.
- **Status** on each main character in the Roster (officers): mark a member *Legacy* or *Active* by hand when the guild list gets it wrong. The choice is shared with the whole guild, applies in Roster, Ledger and Ranking, is shown as *[Set by hand]* and stays until an officer picks *Automatic* again. Balances and officer rights do not change.
- **Deposited** on the *Held by officers, not deposited* line in Requests: any officer can mark gold that is already in the Guild Bank as deposited, also for another officer who is away or left. A matching deposit is looked up in the Ledger and shown before you confirm.
- Unpaid requests are settled by themselves when the member puts **exactly the owed amount** in the Guild Bank (for one request, or for everything they owe in one deposit). It happens when an officer opens the Guild Bank or logs in; for requests sent by mail it is the officer who sent them. With any other amount the officer still clicks *Paid*.

### Changed
- **Request history** is kept for a year instead of 30 days, and can be sorted *By month* (this month open, earlier months folded) or *By member* (one line per member, click it to see their requests).
- Long reasons on gold requests no longer run into the line below; hover the request to read all of it. Request prices are shown without empty silver and copper.
- **Cash on Delivery is now off by default** (Officer Settings > *Cash on Delivery*). *Fill Mail* no longer enters the member's price in the mail window, because with CoD blocked by the server that gold could be sent to the member instead. Turn it on once CoD works again; if the mail window still does not accept it, the amount is removed and you are told.
- *Fill Mail* now writes in the mail how much the member owes: the price of each item, the total for the mail and, if they still owe for earlier deliveries, the total amount.
- A request sent by mail without CoD now shows as **unpaid** instead of *awaiting CoD payment*: it counts in what the member owes, a later trade can pay it, and it can be written off.
- **Paid** now recognises a member who put the gold in the Guild Bank themselves: their own deposit since the request is used as the payment, so it shows as *deposited* and no officer is listed as holding it. One deposit can pay for several requests; what is left over stays the member's donation. Without such a deposit the gold is recorded as held by the officer, as before.
- Officers who left the guild are no longer listed under *Held by officers, not deposited* in Requests. If they really still hold member payments, the amount is shown on their name under Legacy Members in the Ledger.
- Clean Out deposits the sale gold in whole gold, rounded like request prices (to the nearest gold, at least 1g). The Taken out window shows the amount that will be deposited.

### Fixed
- Notices no longer lists handled requests under News, where "New request from ..." looked like a request still waiting. The same goes for Guild Needs offers. You find them in the request history and in Guild Needs.
- A Guild Needs payout that is due is now counted under *Officer to-do*.
- Requests marked *Paid* although the member had already deposited the gold themselves showed the officer as holding it, and the member was credited twice. Existing ones are corrected for the officer who clicked *Paid*, after login or the next bank visit.
- Items put back into the Guild Bank could stay charged to the member when they had deposited the same item and amount before and that older line had already left the bank log. The return is now recorded and paired with the withdrawal.
- When an officer left the guild, payments they had deposited long ago could show up again as held by another member with the same first name.

## [2.0.3] - 2026-12-23

### Added
- **Clean Out to the AH.** Tick the items and pick *Withdraw* > *For a vendor*, *For the AH* or *Destroy*. *Show all items* also lists items worth more than the limit. At the auction house a list of your AH items opens next to the window; click a line to put a stack in the auction slot, then set the price and post it. Sales are read from the "Auction successful" mails when you take the gold (after the AH cut; the deposit refund stays with you). Items that come back unsold can go on the AH again, to a vendor or back into the bank, and *Sold for...* settles a sale by hand. Deposits lost on expired auctions are taken off the gold the guild gets. Everything is booked on the guild.
- **Taken out** (button in the Clean Out window, and a task under *Officer to-do* in Notices for the officer who took the items): everything you took out and have not settled yet, for the vendor, for the AH and to destroy. Each line can switch between vendor and AH, go back into the bank, or be marked *Destroy* for items nobody buys (no gold is expected for them). Items to destroy stay on the list until you deleted them from your bags; Vault Manager never deletes anything itself. *Sell* and *Deposit sale gold* only show when there is something to sell or deposit. Clicking the Notices task opens the list.
- *Withdraw* > *Destroy* asks first and shows what the items are worth.
- **Clean Out** can be limited to one or several Guild Bank tabs (the *Tabs* button shows how many items each tab has), and *All* / *None* tick or untick the whole list.

### Changed
- The guild categories *Raid*, *Member* and *Tabs* are now one: **Guild expense**. Reassign, Assign, + Add Entry, + Request Gold and *Guild pays* no longer ask for a category, and existing Ledger entries show the new name. Amounts do not change.
- Clean Out stays officers only: members never see the button, the window or the vendor button.
- An officer testing a development build no longer makes members see "a newer version is available": development builds are not announced as a new version. *Members & Versions* shows them as *dev build*.
- The Clean Out window opens next to the main window (or on top of it when there is no room) and always stays in front of it, instead of in the middle of the screen behind it.

### Fixed
- Members who were just promoted could end up under *Legacy Members* as if they had left the guild. Members now stay in the Roster when the game sends incomplete guild data, and the roster is requested again after a guild change.
- Clean Out withdrawals could stay on the officer who took the items out instead of moving to the guild, when another member's client recorded them first or they arrived a little later. They are now checked again for a few minutes and after login.
- Clean Out showed the AH price of one item next to the vendor price of the whole stack. Both are now for the whole amount; hover a line for the price of one.
- The Clean Out price limit can be changed again: typing a new value (also with decimals, like 0.5) and pressing Enter no longer jumps back to 1g.

## [2.0.1] - 2026-12-21

### Added
- **Clean Out** (officers): the *Clean Out* button on the Vault tab lists every item worth less than 1g on the AH (the limit can be changed in the window). Untick what should stay, click *Withdraw Selected* at the bank, then *Sell clean-out items* at any vendor and *Deposit sale gold* back at the bank. The withdrawals and the gold are booked on the guild, not on the officer. Items members requested and items on Guild Needs are never listed; items without any AH price are listed but not selected (grey junk is).
- **See who took what.** The Ledger has a view button: *By member* (as before), *Newest first* (every deposit and withdrawal in the order it happened, with who did it) and *Withdrawals only*. The filter box works in every view.
- Hovering an item in the Vault shows the last 3 members who took it out of the bank, with the amount and how long ago.
- Shift-click an item in the Vault, on the Requests tab or in the Ledger to link it in chat (the chat box opens if needed); Ctrl-click previews it.

- **Guild pays** button on item requests (officers). Use it when the guild covers the item, for example consumables or repair bots for a raid: the member owes nothing and the full value is booked on GUILD as a Raid or Member expense, which you pick in the confirmation. It works before approval (the approval keeps it) and after delivery; a payment already marked with *Paid* on that request is removed, so you no longer hold gold that was never paid.
- **Open Vault Manager** button in the Notices window. It opens the main window on the Requests tab when a request waits for you, on Guild Needs for Guild Needs tasks, and closes the Notices window.
### Fixed
- A request could show a member as owing money although the Ledger never charged them for it (for example an item taken out and put back again). Only requests with a charge in the Ledger show a debt now.
- Shared AH prices from auction addons that do not report how old their data is (TSM, Aux, Auctioneer) were treated as brand new and always won over newer prices from other members. They are now dated to that player's last visit at the auction house, and are only shared after such a visit.

### Changed
- Officers enter the total in *Assign* in whole gold instead of copper.
- The item tooltip in the Vault shows the AH price that is used, and your own auction addon's price next to it when a member's shared price wins. `/vm price <item>` lists every price known for an item and which one is used.
- Simpler main window. The tabs are now called *Vault*, *Requests*, *Guild Needs*, *Ledger*, *Ranking*, *Roster* and *Settings*.
- Members see their own requests first on the Requests tab; requests of other members are collected in one closed section at the bottom.
- Officers see only the next step on a request (for example Approve, Withdraw, Fulfill or Paid) plus Cancel or Reject. Less common actions (Complete by hand, Return to bank, Guild pays, Refund, Write off debt, CoD came back) are under the small *...* button. *Approve + Withdraw* only shows while the Guild Bank is open.
- Settings: members no longer see the officer settings and the guild configuration. Sync status, versions, window reset and the local cache are under *Advanced*, closed by default.
- *Scan Now* in the Vault only shows while the Guild Bank is open.
- Ledger: *+ Expense* and *+ Log Gold* are one *+ Add Entry* button that opens a small window for a guild expense or gold a member gave outside the bank. The buttons on an entry (Reassign, Pair, X) always stay visible on every entry.
- Members hovering the tab rule in the Vault get it explained in the tooltip.
- The Notices window now fits its size to the number of notices: small for a single line, growing with more notices up to a limit (it never covers more than about half the screen; longer lists scroll).
- The hint at the bottom of the Notices window is one short line above the buttons.

## [2.0.0] - 2026-12-19

### Added
- **Shared guild prices.** Members with an auction addon (Auctionator, TSM and others) now share their auction house prices for the items the guild deals in. Everyone uses the newest AH price known in the guild, so members and officers without an auction addon no longer price items at the vendor price (which often meant paying the 1g minimum).
- When nobody in the guild has an AH price for an item, the vendor price is still used, but it is marked with an orange * in the Vault, the item tooltip says so, and an officer approving such a request is asked to confirm the price first.
- **Member price per item.** Officers can give single items their own member price (free, 25%, 50% or 75% of AH) with the small % button next to the price in the Vault. It applies in every tab and overrides the tab rule; a locked tab stays locked. Members only see the resulting price. A free item costs the member nothing; the guild carries its value. A changed price counts for requests that are not approved yet.
- Item tooltips in the Vault show where the price comes from (your auction addon, or which member shared it) and how old it is.
- **Notices.** Important messages (new requests, your request approved or delivered, payments and debt, Guild Needs offers and payouts, guild-wide resets, new versions, a bank scan that was not saved) are collected under *Notices*. The Notices window only opens by itself in cities and inns (never in combat, dungeons or raids; this also works at max level). In Settings you choose between these popups and only being told that there are new notices: the *Notices* button in the main window shows the number of unread notices and the minimap button gets a gold !. Open the list any time with the *Notices* button, Shift-click on the minimap button or `/vm notices`. Your last 50 notices are kept per character, and a short line still appears in chat.
- The Notices window has three parts. **For you** lists what you still have to do (gold you owe, approved requests waiting for a trade, approved Guild Needs offers to deposit) and stays until it is done. **Officer to-do** (officers only) lists requests to approve or withdraw, Guild Needs offers and payouts, member payments you hold and a reset waiting for the Guild Master. **News** is shown once and then kept as history: request updates, new Guild Needs, a new Guild Bank tab, new versions and more.
- The window pops up when something new arrives and once per login when tasks are open. Officers can switch off the popups for officer tasks separately in Settings, and the window itself says where to change when it opens.

### Changed
- When an officer clicks Withdraw right after opening the Guild Bank, Vault Manager first reads the bank log. A request another officer already took out is completed from the log and is not withdrawn a second time.
- An officer who withdraws their own request without enough gold in their bags is no longer asked to pay right away; the chat message says to pay later with *Paid* on the request.

### Fixed
- One delivery could show up as two finished requests (handled on two computers that never synced), one paid and one with the Ledger entry, so the member was asked to pay twice. The payment of the one now counts for the other.
- Fill Mail could put only the first name of a two-word character name in the recipient box. The box now takes the whole name; if it still cuts the name, or the guild roster only knows the first name, a chat line says so.
- Withdrawing part of a stack failed with "Cannot deposit, withdraw or combine split stacks". Vault Manager now splits the stack inside the Guild Bank first (it needs one free slot in that tab) and then withdraws the new stack. A request that is approved but not (fully) withdrawn shows how much is still in the Guild Bank and why the last try failed.
- Officers can now click *Complete* on an approved request that was already delivered without *Withdraw* in Vault Manager (taken out by hand, or handled on another computer whose update never arrived). It asks whether it was paid. For your own request paid straight into the Guild Bank, that deposit counts as the payment, also when you deposited more than the request costs (the rest counts as your donation). If the original entries from the other computer arrive later, they are not counted twice.
- A computer that was offline now asks the guild about requests it still shows as open; an officer who has the finished request sends it with its Ledger entries, so the request and its payment catch up.
- A request could stay "Pending" on one computer although it was already withdrawn and paid, when that computer missed the update or members' PC clocks differ. A request whose delivery is in the Ledger is now closed automatically, and an older "open" copy of a request can no longer reopen a finished one.
- Member payments an officer received in a trade could stay listed as "held, not deposited" after the officer put the gold in the Guild Bank. The trade often gives only the first word of the officer's name and the bank log the full name; both now count as the same officer, so the deposit settles the held gold.
- The "Vault scanned … ago" line at the top of the window could show a wrong age (it compared the server's time with your PC clock) and spilled over several lines. It now uses the server clock, shows days for old scans ("6d 14h ago") on one short line, and tells who scanned and who passed it on when you hover over it.
- Vault Manager's confirmation windows could cause "blocked" errors in the game's own popups afterwards (for example after paying for your own request). They now hand their data to the game the intended way.

## [1.6.6] - 2026-12-10

### Fixed
- With minimap addons that group buttons (such as EllesmereUI), the Vault Manager button no longer jumps back to the edge of the minimap whenever the guild roster updates; it stays where the minimap addon placed it.
- Members who missed a guild-wide reset could not catch up when the Guild Master who approved it had since handed over leadership; officers kept re-sending the reset without effect. The current Guild Master now vouches for the earlier reset.

## [1.6.5] - 2026-12-08

### Changed
- When you are at the Guild Bank and some items have not loaded yet, Vault Manager now tells you in chat that the vault contents were not updated, so you can click *Scan Now* again.

### Fixed
- After a vault sync from some members, reagents, recipes, food and other items were all listed under *Gear*. Newer game clients mark items that are not worn in a way Vault Manager read as gear; such items are now sorted correctly again, also for categories remembered from before.
- Item details (type, stack size, vendor price) are now also read on game clients that only offer the newer item functions.
- Vault syncs no longer pass on the newer clients' "not worn" item marking, so members on any version sort shared items correctly.

## [1.6.4] - 2026-12-07

### Fixed
- Items could still disappear from the vault when a member missed part of a vault update (for example while zoning or logging out) and passed the incomplete copy on. Vault updates now say how many items they hold: an incomplete copy is never passed on and is fetched again from a guildmate who has the full vault. Members on 1.6.3 and older can still pass on an incomplete vault among themselves until they update.
- Guild Bank deposits could end up under *Unattributed Deposits* even though the bank log shows who made them: the game sometimes loads the names in the log a few seconds late. Vault Manager now waits for the names, gives existing unattributed entries their name when it appears in the log, and removes entries that were booked twice (once without and once with the name). Entries whose log lines are too old to be in the bank log any more still have to be assigned by hand.
- An unattributed gold deposit was not removed as a double booking when the same deposit was already booked on the member as a transfer of collected payments.

## [1.6.3] - 2026-12-06

### Fixed
- The vault could shrink for the whole guild when a member's scan was incomplete (made away from the Guild Bank or before all items had loaded) and other members passed it on. Incomplete scans are no longer shared, and members on this version only accept vault updates from complete scans at the bank. Members on older versions may still pass on a smaller vault until they update.

## [1.6.2] - 2026-12-03

### Fixed
- The vault could be shown as empty for the whole guild after Guild Bank activity while the scanning player was not at the bank. Vault contents are now only scanned while the Guild Bank window is open; the next scan at the bank restores them.
- Gold that an officer deposited from member payments could stay listed as "held by officers, not deposited" (and count twice in the Ledger) when the deposit was booked as an ordinary gold deposit. Such deposits are now booked as a transfer automatically.

## [1.6.1] - 2026-12-01

### Added
- **Guild Needs**: a new tab where officers list items the guild needs, either a fixed amount or a stock level to keep in the Guild Bank.
- Members see which needed items they carry in their bags or bank, on all their characters in the guild. Bags and bank are only read on your own computer and are never shared.
- Members offer items with one click, also items they still have to farm or craft, and deposit them in the Guild Bank in one or a few deposits. Vault Manager links the deposits to the offer automatically, also when the items were borrowed from the bank earlier.
- Needs can be a donation (full value credited), a percentage of the AH price or a fixed price per item. A paid need pays the member that part in gold, rounded to the nearest whole gold (at least 1g); the rest counts as their donation in the Ledger and Ranking.
- Officers approve paid offers (locking the AH price) and pay out through the usual Requests workflow (Withdraw, then Mail or Trade).
- Officers can edit a need (amount, payment, priority, expiry, note). A stock level that is met stays in the list and opens again when the Guild Bank runs low; filled fixed amounts move to Finished.
- Items can be chosen by shift-click (also from chat links or the Auction House), by dragging them onto the item box, from a scrollable list, by typing a name and clicking a suggestion, or by item ID. Use the arrow keys and Enter to choose from the suggestions without the mouse. The list also offers items that are not in your bags or the bank, such as items from the Ledger and requests, and items looked up before.
- A member who deposits items for a paid need without pressing Offer is paid too: officers see who delivered how many and the payout that is due. A need never pays for more items than it asked for.
- Chat notices when officers add a need and at login when you carry something the guild needs, plus a line in item tooltips. The notices can be turned off in Settings.

### Changed
- The tab bar has room for seven tabs; Guild Needs sits next to Requests.
- Members on older versions do not see guild needs until they update. All officers should update before the guild uses paid needs, so payouts are booked on the member.
- *Members & Versions* shows your data epoch and the epoch of members who missed a reset.

### Fixed
- Vault Manager no longer pops up on its own away from the Guild Bank (for example when another member uses the bank). It only opens automatically when you open the Guild Bank yourself.
- *Members & Versions* checks again about a minute after a missed reset was re-sent, so members who caught up are shown as up to date without reopening the window.
- Your own characters no longer show up in *Members & Versions* as other members.
- Officers can now re-send a missed guild reset even when the reset was made by an older version that did not record who approved it. Members who missed the reset now catch up when an officer is online, not only the Guild Master.
- Members who missed a guild-wide reset now get it the next time they report their version to the Guild Master or an officer (for example when *Members & Versions* is opened), not only when they log in while one is online.

## [1.5.2] - 2026-11-29

### Changed
- **Members & Versions updates live:** Opening it asks online members for their status, and the list refreshes as answers come in. A member who last reported before your newest change is shown as *not confirmed yet* instead of *behind*.
- **Officer ranks come from the game:** The *Extra officer ranks* setting is removed. The Guild Master and the officer rank always have full access, and any other rank the Guild Master gives officer rights in Guild Control (Officer Chat), for example a raid leader rank, gets Vault Manager's officer functions automatically.

### Fixed
- Opening the Guild Bank when nothing changed now updates *Vault scanned … ago* and who scanned it, for you and your guildmates, without sending the whole vault again.

## [1.5.1] - 2026-11-29

### Added
- **Members & Versions:** *Settings > Sync & Diagnostics > Members & Versions* lists the guild members running Vault Manager, their version, and whether their data was up to date, behind, or missed a guild reset. Members who were already online when you log in now answer with their version.
- `/vm perf` shows how much time Vault Manager spends on its heavy tasks and whether frame hitches happened while it was busy (`/vm perf reset` starts over).
- **Where the payment is:** Delivered requests show *Paid … — held by <officer>* until that officer deposits the gold in the Guild Bank, then *Paid … — deposited*. Officers see at the top of *Requests* how much member gold each officer still holds (red after 3 days).
- **Deposit reminder:** An officer who holds member payments is reminded when opening the Guild Bank and can deposit the amount with one click.
- **Rename Guild Bank tabs:** Officers can suggest a name for a tab in *Settings* (*Rename*). The Guild Master is asked to approve or reject it when opening the Guild Bank; approved names are used in Vault Manager for everyone and the tab is renamed in the game where the client allows it.
- **Refund:** When a member puts a delivered item back in the Guild Bank, officers click *Refund* on the request. The sale and the returned item net to 0g, the amount the member paid is booked as refunded (the officer hands the gold back), and any remaining debt is cleared. The request then shows *Returned*.
- **Levels in Roster & Mains:** Every main and alt shows its level. Sort by name or level, and type a level in the filter box (for example *20*) to find characters of that level without opening the guild window.

### Changed
- **Officers pay for their own requests too:** When an officer withdraws their own request (or anyone withdraws an approved request of their own by hand), the price is tracked as debt like any member's. Vault Manager offers *Pay now*, which deposits the amount in the Guild Bank; otherwise the request shows under *Unpaid*.
- **Officer ranks follow the game's rank rights:** Extra officer ranks can only be ticked when the rank has Officer Chat in Guild Control. A rank that loses it also loses Vault Manager's officer functions. Give a raid leader such a rank to let them work with requests.
- **Request again while an order waits for delivery:** A prepared order no longer blocks a new request for the same item, so another officer can fulfill it if the first one is away (the first officer uses *Return*).
- The gold request window explains that it is also for reimbursements, e.g. raid consumables you made and handed out.
- **Clearer Settings:** Every setting is one row with its name and a short explanation on the left and the choice on the right, in two sections you can fold away: *Member Settings* (open by default) and *Officer Settings* with the guild configuration (closed by default). Click a section title to open or close it; Vault Manager remembers your choice. Window scale, delivery preference and tab rules are now dropdowns, and a tab rule shows *not saved* until you click *Save*.
- **Faster vault sync:** When only a few items changed, only those items are sent to guildmates instead of the whole vault, and an unchanged vault is not sent again at all. Members on older versions still receive the full vault.

### Fixed
- The withdraw lock (one officer withdrawing a request at a time) uses the server clock, so it also works when players' computer clocks differ.
- **Faster Requests, Ledger and Ranking tabs:** Debt, payments and refunds are looked up from one index instead of scanning the whole Ledger for every request, and auction prices are remembered for a short time.
- Fixed *Complete* recording a member's payment twice when clicked twice.
- Fixed a member being able to cancel, or another officer reject, a request while an officer is withdrawing it, which left the withdrawn items without a request.
- Officers can no longer reject, release or write off another active officer's prepared order. *Write Off* is offered when the officer who withdrew it left the guild **or is no longer an officer**.
- **Less stuttering when guild members log in or out:** Looking up character names (especially first names only, as in the Guild Bank log) no longer searches the whole guild roster every time. Incoming sync messages and Ledger totals are processed many times faster.
- Unnamed Guild Bank tabs are shown as *Tab 1* instead of *Tab 1: Tab 1*.
- Fixed *Fill Trade* for a single order not reaching members with two-word names: the trade message now uses the full name (with first-name fallback) and includes older debt, like *Fill All*.
- Fixed *Fill Trade* reporting items as missing from your bags when they were already in the trade window.
- Fixed vault items (gear, crafting reagents and more) moving to *Other* after receiving the vault from a guildmate. The category is no longer fixed while the item information is still loading, and each item keeps the category it had before the sync.
- **Sync no longer floods the chat server:** Vault Manager now stays within the game's limit for addon messages. Before, a large sync (for example after a guild reset) could disconnect you from the chat server, make the game stutter, and guildmates missed updates. Requests and other important messages are sent before Ledger and vault data, and the window is redrawn less often while data is arriving.
- Fixed members getting a burst of old *declined* and *delivered* messages after logging in. Only request changes from the last few minutes are announced.
- Fixed requests from before a guild-wide reset coming back through syncing with other guild members.

## [1.5.0] - 2026-11-28

### Added
- **Officer Request Workflow:** Approved requests show the buttons *Withdraw*, *Fulfill*, *Complete*, *Return* and *Cancel*. Only the next step can be clicked; finished steps turn green and dim. *Withdraw* takes the items from the right bank tab automatically, *Fulfill* fills the open Mail or Trade window, *Complete* happens automatically when the mail is sent or the trade finishes, and *Return* puts the items or gold back in the Guild Bank and sets the request back to *Approved*.
- **Cancel Your Own Requests:** Members can cancel their own pending or approved requests (and no one else's).
- **Cancel from the Vault:** Your open request can be cancelled directly from the item row in *Vault & Requests*.
- **Request Feedback:** The *Request* button changes to *Requested* right away and shows how many you have requested. A second request for the same item is blocked until the first one is cancelled, and pending requests reserve stock so nobody can request more than the bank holds.
- **Request Size Limit:** One request can hold at most 6 stacks, the most a trade window can hold (for example 6 for gear or 120 for items that stack to 20).
- **Delivery per Member:** *Fulfill* fills one mail (up to 12 attachments, combined Cash on Delivery) or one trade window with all of your prepared orders for that member. After you click *Send*, the next member's mail is filled automatically.
- **Approve + Withdraw and Withdraw All:** Approve and take out a request in one click, or take out every approved request one after another. Each one is checked, and the run stops with a clear message if one fails.
- **No Double Withdrawals:** When an officer starts a withdrawal, the request is reserved for them across the guild, so two officers can never take out the same order.
- **Payment Status:** Delivered requests are paid, awaiting payment or owed. A Cash on Delivery mail stays *awaiting payment* until the money arrives in the officer's mailbox and is then recorded automatically. If the mail comes back unpaid, the request returns to *Prepared* and the charge is reversed. *Complete* asks whether the member has already paid.
- **Member Updates:** Members see a message in Vault Manager when their request is approved, ready, sent, delivered or declined. They also get a whisper on their character or an online alt, which can be turned off in *Settings*.
- **Trade Payment Messages:** After a trade the member is told what was received and what they still owe. When they trade an officer again, older debt is shown, included in the amount to pay and settled automatically.
- **Preferred Delivery:** Members can choose *Mail* or *Trade* in *Settings*. The choice is shown on their requests.
- **Unpaid Trades:** If a member pays less than the price in the trade, the request moves to a new *Unpaid* section and shows the amount still owed. Officers can mark it *Paid* or *Write Off* the debt. Written-off amounts are charged to the guild account (*Member*) and stay visible as unpaid on that member in the *Ledger*.
- **Bank Tab on Requests:** Every item request shows which Guild Bank tab the item is in.
- **Configurable Officer Ranks:** *Settings > Officer Ranks* lets the Guild Master and the guild's officer rank give officer functions (approve, withdraw, Ledger) to additional ranks, for example *Raid Leader* or *Officer Alt*. The choice is shared with all guild members. Only the Guild Master and the officer rank can change this setting and the bank tab rules.
- **Resizable Window:** Drag the corner of the Vault Manager window to make it taller. The height is remembered.
- **Guild Bank Reminder:** Officers get a short reminder of pending, approved and prepared requests when they open the Guild Bank. If auto-open is turned off, a small pop-up with an *Open Requests* button is shown instead.
- **Prepared Requests with Officer Ownership:** Officers can now *Withdraw* an approved request, which withdraws the exact items (splitting stacks into free bag slots when needed) or gold from the open Guild Bank and assigns the delivery to that officer. Officers are never asked to deliver another officer's prepared orders.
- **Verified Guild Bank Withdrawals:** *Withdraw* only marks a request as prepared (or fulfilled, for your own request) after the items have actually arrived in your bags or the gold in your purse. Failed withdrawals leave the request approved and explain why (daily withdrawal limit, missing permission, missing stock, no free bag slots).
- **Write Off for Departed Officers:** Orders held by an officer who has left the guild can be written off and charged to that officer, or released back to *Approved*.
- **Mail Side Panel:** Opening a mailbox shows your prepared orders with a *Fill Mail* button that fills in recipient, subject, items and Cash on Delivery or gold. It refuses to fill if Send Mail already holds attachments or gold. Sending the mail completes the request automatically.
- **Trade Prompt:** Trading a member with a prepared order offers *Fill Trade* per order or *Fill All*, which places the items or gold in the trade window and whispers the amount due in plain text. Several gold requests can be delivered in one trade. Completing the trade completes the requests automatically.
- **Relog Reminder:** After logging in, officers are reminded about prepared orders that are still waiting for delivery.
- **Auto-Open at Guild Bank:** Vault Manager opens automatically at the Guild Bank (on *Requests* when orders are waiting, otherwise on *Vault & Requests*). This can be turned off in *Settings*.
- **Gold Requests:** Members can request gold from the Guild Bank with an expense category (*Raid*, *Member* or *Tabs*).
- **Guild Expenses:** New *+ Expense* window in the *Ledger* for logging guild expenses and write-offs under the guild account.
- **Guild Bank Tab Purchases:** Buying a new Guild Bank tab is recorded automatically as a guild expense (*Tabs*).
- **Member Payments:** Cash on Delivery and trade payments for requests are credited to the paying member when the order is delivered. When the officer later deposits that gold in the Guild Bank, the deposit is booked as a transfer and does not count as the officer's personal donation.
- **Delete Any Ledger Entry:** Officers can delete any non-derived Ledger entry after confirming. The deletion syncs to all guild members, and deleted bank log entries are not re-imported by later bank scans.
- **Ranking totals:** The top of the *Ranking* tab shows the total contributed, received and net of everyone listed (follows the filters and period).
- **Automatic Return Pairing:** When a member deposits the same item and amount they withdrew earlier, the two Ledger entries are paired automatically, no matter how much time passed in between. Both entries are voided and net to 0g. Items received through a request are not paired automatically.
- **Pair / Void Return:** Officers can also pair a withdrawn item with its matching return by hand (same member, item and count), or unpair an automatic pairing. An entry that was unpaired by hand is never paired automatically again.
- **Expand / Collapse All** in the *Ledger*, a **? Help** window that explains request statuses and officer buttons, and *(Active)* tab rule tooltips for each bank tab.
- **Data Synced / Request Sync** status button in the header that checks online guild members for newer data.
- **Guild-Wide Reset with Guild Master Approval:** *Settings > Reset Guild Data* (or `/vm resetguild`) clears the Ledger, requests and vault data for the whole guild and rebuilds them from the Guild Bank logs on the next scan. Tab rules, officer ranks and alt links are kept. The Guild Master or the officer rank asks for the reset by typing *RESET*. The Guild Master must then approve it by typing *RESET* too; a request waits up to 24 hours. A Guild Master who asks for the reset approves it in the same step.
- **Help Everywhere:** Each tab has a *?* button explaining what it shows and what members and officers can do. Settings and buttons explain themselves in tooltips.
- **Sync Compatibility:** *Settings > Sync & Diagnostics* shows how many guild members with Vault Manager were seen recently and names anyone on an older version whose data may not sync fully. It replaces the bare protocol number.
- **Role Badge:** The window header shows whether you are a *Member*, an *Officer* or an *Officer · Admin*, with a tooltip listing what that role can do.
- `/vm diag` command that shows Guild Bank detection, sync queue and payment status, to help with troubleshooting.

### Changed
- **Price Lock at Approval:** The member price is fixed when a request is approved and used for the Ledger, Cash on Delivery, trade messages and debt alike.
- **Full Names First:** Mail recipients and whispers use the full two-word character name and automatically fall back to the first name if the server does not accept it. The working form is remembered.
- **Zero-Sum Guild Accounting:** On *% of AH* tabs the member is charged the discounted price (rounded to the nearest gold, minimum 1g). The rest is shown on the guild account as a *[SUBSIDY]*, or as a *[SURPLUS]* when the 1g minimum is more than the item is worth.
- **Free-for-All and Direct Withdrawals:** Items taken from Free-for-All tabs, or withdrawn without an approved request, are tracked at 100% of their auction value in the *Ledger* and *Ranking*, so taking an item out and putting it back nets to 0g.
- **Reassign** now works on every non-derived Ledger entry, including item deposits (for example raid loot) moved to the guild account with an expense category.
- **Two-Word Character Names:** Names that appear only partly in the Guild Bank log (first word only) are matched to the full guild roster name everywhere, including class colors and duplicate detection.
- **Live Prices Only:** Ledger and Ranking always value items at the current auction house price, so taking an item out and putting it back always nets to 0g. The *Historical price* and *Historical / Current values* options have been removed.
- **Settings Split into Member and Officer Sections:** Personal preferences are in *Member Settings*. Officer workflow options and guild configuration (tab rules, officer ranks, guild reset) are in *Officer Settings*, which stays greyed out and locked until you have the required rank. Unpurchased Guild Bank tabs are shown in a compact list.
- **Sync Protocol:** The protocol version is now 7. Request and Ledger messages go out before bulk inventory data, the inventory is only re-sent when its contents change (gold-only changes send a small update), and long messages are shortened to fit the chat channel limit instead of being dropped silently.
- **Officer Rank Detection:** Officer permissions are now determined the same way for your own client, other members' messages and tab rule checks.
- **Request Cleanup:** Completed, rejected and written-off requests are removed after 30 days.
- **Monthly Ledger Compaction** is paused for now so that all clients keep identical Ledger data. Old deletion records are still cleaned up after 90 days.

### Fixed
- **Guild Bank tab purchases counted twice:** A tab purchase that was recorded twice (as two tab purchases, or also as a plain gold withdrawal of the same amount) is now booked only once, under *Tabs*. Existing double entries are removed automatically.
- **Withdraw of several stacks:** Requests that need more than one stack (e.g. 10 potions that stack to 5) no longer stop after the first stack. Vault Manager waits for the Guild Bank to finish each move before taking the next stack. If a withdrawal still stops halfway, the next *Withdraw* only takes the missing items instead of the full amount again.
- Fixed Vault Manager failing to start its Guild Bank, sync and delivery features on clients that do not know the old Guild Bank open/close events.
- Vault Manager now detects an open Guild Bank on clients and bag addons that do not report it (no Guild Bank open event, hidden default Guild Bank window). Withdraw, Return and scanning no longer depend on that detection: they are attempted directly and checked afterwards.
- Fixed Vault Manager closing again right after opening automatically at the Guild Bank.
- Fixed *Withdraw* (formerly *Prepare*) doing nothing, and fixed requests being marked as fulfilled without the items or gold actually being withdrawn.
- Fixed a Guild Bank withdrawal by an officer with a different number of items being auto-matched to an approved request.
- Fixed gold deposits and withdrawals only appearing in the *Ledger* after closing and reopening the Guild Bank.
- Fixed deleted Ledger entries coming back after the next bank scan or from other guild members.
- Fixed two identical transactions by the same member within two days being merged into one.
- Fixed a member with no bank data being able to wipe the vault view for the whole guild.
- Fixed any guild member being able to trigger a guild-wide data reset. Resets now need the Guild Master's approval, and members who missed a reset can no longer send old data back.
- Fixed attaching several stacks to Send Mail overwriting the first attachment.
- Fixed members being charged a different price in the Ledger than the amount they were asked to pay.
- Fixed Mail and Trade completing approved requests that were never withdrawn through Vault Manager.
- Fixed several gold requests delivered together in one trade not being completed.
- Fixed a member's own withdrawal being ignored for three days after a request for the same item was delivered to them.
- Fixed items taken out by hand and then completed being charged twice.
- Fixed the *X* in the mail panel releasing an order while the items stayed in the officer's bags.
- Fixed pressing Escape in Vault Manager also opening the game menu.
- Fixed the minimap button sitting inside the minimap. It now sits on the outer edge like other addon buttons and follows the minimap's size and shape.
- Fixed a double click on a request button triggering the next action after the button changed.
- Fixed the relog reminder sometimes not appearing because guild rank information was not loaded yet.

### Removed
- Removed the unused automatic return tracking, which is replaced by *Pair / Void Return*.

## [1.4.3] - 2026-11-25

### Added
- **Crafting Reagents Category:** Added a dedicated *Crafting Reagents* category in *Vault & Requests* for items marked as crafting reagents.
- **Custom UI Scaling & Reset Command:** Replaced the fixed scale buttons in *Settings* with a custom percentage input (50%–200%) and added the `/vm reset` command to restore 100% scale and center the window on screen.
- **Controller & Keyboard Navigation:** Added gamepad and keyboard navigation support for switching tabs, moving through lists, toggling categories, activating buttons, and closing dialogs.

### Changed
- **Ledger Sorting:** Member groups in the *Ledger* tab are now ordered with the most recent donor at the top while keeping individual entries nested under each member.
- **Window Layering:** Raised the Vault Manager window and popups above other addon frames so they stay visible in front of overlays such as quest trackers, and prevented windows from being dragged off-screen.

### Fixed
- Fixed incomplete bank scans overwriting cached guild bank items during peer-to-peer syncing when item data had not finished loading.
- Fixed guild bank log timestamp parsing and duplicate ledger entries when multiple guild members scan the bank, including automatic cleanup of existing duplicates.
- Fixed gold donations and withdrawals failing to sync automatically after bank money log scans or being filtered out by duplicate detection.
- Fixed the header status button occasionally staying stuck on *Scanning...* after a bank scan completed.

## [1.4.2] - 2026-11-24

### Added
- **Categorized Vault View:** Items in *Vault & Requests* are now grouped into collapsible categories (*Gear*, *Consumables*, *Crafting Mats*, *Recipes*, and *Other*), starting collapsed by default and expanding automatically when searching.
- **Manual Item Assignment:** Officers can now assign vault items directly to any guild member (including members without the addon) with automatic rule-based pricing and optional immediate payment logging.
- **Free-for-All Filter:** Added an *Include Free-for-All* toggle on both the *Ledger* and *Ranking* tabs to include or exclude Free-for-All tab activity from transaction lists and member balances.

### Changed
- **Discounted Member Pricing in Ledger:** Withdrawals and deliveries from *% of AH* tabs now record at the discounted member price in the Ledger so member gold payments balance out accurately.
- **Unpurchased Guild Bank Tabs:** Tabs that have not yet been purchased in the guild bank are now disabled and clearly labeled *Not purchased* in *Settings*.

### Fixed
- Fixed unpurchased guild bank tabs falsely triggering rule tamper resets.
- Fixed an issue where items synced from other guild members could fail to categorize properly until cached locally.

## [1.4.0] - 2026-11-24

### Added
- Six-tab navigation layout with dedicated Settings tab for guild bank rules and preferences.
- Automated guild bank tab rule synchronization among officers with anti-tamper signature protection.
- Peer-to-peer addon version handshaking and update alerts in the header.
- Historical vs. live valuation basis toggles and ASCII sort indicators in ranking leaderboards.
- Class colorization for member names across all tabs and status indicators in the header.

### Fixed
- Item tooltip hover errors on WoW 1.60.1 client.

## [1.3.5] - 2026-11-24

### Fixed
- Database splitting issues caused by empty realm strings during early load on WoW 1.60.1.
- Logout and login data loss bugs by preserving guild data without premature purging.

## [1.3.4] - 2026-11-24

### Added
- Global valuation mode toggle with historical price fallbacks.
- Multi-column sorting with persistent preferences.
- Legacy member filter and export options.

## [1.3.3] - 2026-11-24

### Fixed
- UI preferences crash guard and defensive sub-table initialization.
- Top-level slash command registration for /vm.
- Header version display and layout overlap.

## [1.3.2] - 2026-11-24

### Added
- Strict per-guild data isolation and automated migration.
- Guild join and leave detection with automatic cleanup.
- Strict guild verification in peer-to-peer communications.

## [1.3.1] - 2026-11-24

### Added
- Live AH valuation default and price mode selection.
- Clarified locked versus current price labels and color-coded comparison highlighting.
- Dynamic addon version display in the header.

### Fixed
- Guild bank log deduplication using a rolling time window.

## [1.3.0] - 2026-11-24

### Added
- Stable log deduplication and time bucketing.
- Strict price locking against scan overwrites.
- Clock-skew protection and sync provenance tracking.
- Fulfillment confirmation modal and value-neutral bank returns.
- Edge-case hardening for tab viewability, FIFO trade matching, and audit detection.
- Live search, tab filters, tooltip valuation breakdowns, and main/alt ranking grouping.

## [1.2.2] - 2026-11-23

### Added
- Interactive tooltips across Vault, Ledger, and Ranking tabs.
- Persistent item linking on all scanned vault items and transactions.

## [1.2.1] - 2026-11-23

### Added
- Modern custom dropdown menu for ranking period selection.

### Fixed
- Infinite scan loop and chat spam prevention.

## [1.2.0] - 2026-11-23

### Added
- Expandable nested ranking breakdown for player transactions.
- Officer payment tracking with trade-to-bank auto-attribution and manual gold reassignment.
- Automatic scanning with dynamic status button.
- Multi-addon AH pricing support and peer snapshots.
- Markdown and CSV data export options.
- Automated monthly history compaction.

## [1.1.6] - 2026-11-23

### Added
- Net contribution ranking calculations factoring in donations and withdrawals.

### Fixed
- Restricted automatically scanned entries to read-only status.

## [1.1.5] - 2026-11-23

### Added
- Gold withdrawal tracking in guild bank money logs.
- Ledger and ranking integration for direct member gold withdrawals.

## [1.1.4] - 2026-11-23

### Fixed
- Zero-amount unattributed gold entries and automatic startup cleanup.
- Asynchronous guild bank log scanning and transfer parsing.

## [1.1.3] - 2026-11-23

### Fixed
- Prevented guild bank scans from overwriting cached inventory before server data arrives.
- Deterministic transaction log deduplication on repeated scans.
- Officer rank verification fallback and newer version alerts.

## [1.1.0] - 2026-11-22

### Added
- Packaging configuration for automated release distribution.

### Fixed
- Item parsing and stack counting for items lacking full item ID links.
- Disconnect prevention when scanning invalid item links.
- Item and gold transaction log parsing for accurate member attribution.
- Display error when opening data export dialog in the Ranking tab.

## [1.0.0] - 2026-11-22

### Added
- Initial release of Vault Manager with guild bank inventory scanning, item request queue, donation ledger, main/alt ranking, and guild peer-to-peer synchronization.
