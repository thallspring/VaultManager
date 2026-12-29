# Vault Manager

**Guild bank management, requests and accounting for Classic Era servers with a Guild Bank.**

Vault Manager gives every guild member a live view of the Guild Bank and a simple way to ask for items or gold. It gives officers a guided workflow from approval to delivery, and it keeps a shared, self-balancing guild ledger that every member's addon keeps in sync. There is no server, website or external tool to set up.

Built and tested on **WoW Forever** (client 1.60.1, Classic Era with Guild Banks). The file is also marked for Classic Era 1.15.9 and TBC Anniversary 2.5.6, but those clients are not tested. It works for any guild, and nothing is tied to a specific guild or realm.

---

## Features

### Vault
- Browse the Guild Bank from anywhere, by tab and category, with search, AH value and the price you will pay.
- Request items (up to 6 stacks) or gold with a reason and a category (Raid, Member, Tabs).
- Stock that is requested or approved is reserved, so two members can't claim the same items.
- Cancel your own request while it is still pending or approved.

### Pricing
- **Guild price list:** members with an auction addon (Auctionator, TSM, Aux, Auctioneer) share their AH prices automatically. Everyone uses the newest AH price known in the guild.
- **Tab rules** set by the Guild Master: *% of AH* (rounded to whole gold, minimum 1g), *Free-for-All* or *Locked*.
- **Item prices:** officers can set single items to free, 25 %, 50 % or 75 % of AH. This applies in every tab, and members only see the resulting price.
- Prices are locked when a request is approved. If an item only has a vendor price, it is clearly marked and the officer is asked to confirm.

### Officer workflow
- Vault Manager opens automatically at the Guild Bank (works with bag addons that replace the default window).
- **Approve → Withdraw → Fulfill → Complete**, with one button per step:
  - *Withdraw* takes the exact amount out of the Guild Bank, splitting stacks when needed, and checks that it really arrived in your bags.
  - *Fulfill* fills the Mail or Trade window with the items, gold and payment. **You always click Send or Trade yourself.**
  - *Complete* happens automatically when the mail is sent or the trade finishes.
- *Return* puts withdrawn items back. *Withdraw All* handles every approved request in one go.
- The bank log is read before every withdrawal, so a request another officer already handled is never withdrawn twice.

### Payments & debt
- Payments in a trade (or by Cash on Delivery, an option for officers that is off by default) are credited to the member right away and shown as *held* by the officer until it is deposited in the Guild Bank.
- Unpaid deliveries show up as debt and can be marked *Paid* or written off.
- *Refund* cancels a sale when a member brings an item back.

### Ledger
- Every deposit, withdrawal, request, payment and guild expense is recorded automatically from the Guild Bank logs.
- **Zero-sum accounting:** member balances and the GUILD account always add up to the bank's real value. Discounts show as guild subsidy, and expenses are grouped as Raid, Member or Tabs.
- Items returned to the bank are paired with their withdrawal automatically, so price changes in between don't count.
- Officers can reassign, pair or delete entries, and the change reaches every member.
- Export the ledger for spreadsheets.

### Ranking
- Contribution leaderboard per main character (alts count for their main).
- Filter by all time, this month or last month, with options for Free-for-All and legacy members.

### Guild Needs
- Officers post what the guild needs (for example raid consumables), either as a fixed amount or a stock level to keep, with a priority and an optional payout (donation, % of AH or a fixed price).
- Members offer to deliver. Deposits are matched automatically, and payouts go through the normal gold request flow.

### Notices
- One window for what matters, sorted into three parts:
  - **For you:** your debt, approved requests and accepted offers.
  - **Officer to-do:** requests to approve or withdraw, payouts, and gold you hold.
  - **News:** updates shown once, then kept as history.
- The window only pops up in cities and inns, never in combat or instances. You can switch popups off and use the indicator on the minimap button instead.

### Roster
- Link alts to mains, see levels and ranks, and sort or filter the roster.
- Two-word character names are fully supported (bank logs often record only the first word).

### Sync
- All data syncs peer-to-peer over the guild addon channel, throttled to stay well within the client limits even in large guilds.
- Members who were offline catch up automatically when they log in.
- *Members & Versions* in Settings shows who runs which version and whether their data is current.

---

## Roles
- **Members:** browse the vault, request items and gold, offer for Guild Needs, see the ledger and ranking.
- **Officers** (officer ranks set in Guild Control): approve, withdraw and deliver requests, manage the ledger and Guild Needs.
- **Guild Master and the first officer rank:** tab rules and guild-wide settings. A full guild data reset needs the Guild Master's approval.

---

## Commands

| Command | What it does |
| :--- | :--- |
| `/vm` or `/vaultmanager` | Open or close Vault Manager |
| `/vm notices` | Open the Notices window |
| `/vm scan` | Scan the open Guild Bank again |
| `/vm reset` | Reset window size, position and the minimap button |
| `/vm diag` | Show diagnostics (useful for bug reports) |
| `/vm debug` | Show the last debug log lines |
| `/vm perf` | Show performance counters (`/vm perf reset` clears them) |
| `/vm resetlocal` | Clear the data on this computer only (it syncs back from the guild) |
| `/vm resetguild` | Ask for a guild-wide data reset (admins only, needs the Guild Master's approval) |

**Minimap button:** click to open, Shift-click for Notices, drag to move.

---

## Good to know
- Vault Manager never clicks *Send Mail* or *Accept Trade* for you, and its whispers are plain text.
- The more members who run the addon, the more complete the shared prices and data are. Officers should keep it updated.
- No libraries required.

Found a bug or have an idea? Please include the output of `/vm diag` in your report.

## Support Development

If Vault Manager helps keep your guild bank organized and saves your officers time, consider supporting ongoing development with a coffee:

👉 **[Support Vault Manager on Ko-fi](https://ko-fi.com/thallspring)**

***Vault Manager is currently in active development, with UI, features and functionality undergoing frequent adjustments.***

Feedback, bug reports, and feature suggestions are always welcome!

**Thallspring**
