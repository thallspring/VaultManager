-- Bookkeeping choice: Ledger and Ranking hidden for the guild, Debts tab for officers, nothing lost
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Needs.lua", "Ranking.lua", "Minimap.lua", "UI.lua", "NeedsUI.lua", "DebtsUI.lua" })
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(6)
local function recv(msg, sender) M.fire("CHAT_MSG_ADDON", "VMGR_V1", msg .. "|Test Guild", "GUILD", sender) end
local function sentWith(prefix) for _, s in ipairs(M.sent) do if s:sub(1, #prefix) == prefix then return s end end end
local BK, UI, F, NAME = VM.Bookkeeping, VM.UI, VM.Fulfillment, "Mango Tidecaller"
local admin, officer = true, true
VM.IsAdmin = function() return admin end
VM.IsOfficer = function() return officer end
VM.IsAdminName = function(_, n) return n == "Raidboss Lead" end
UI:Toggle(); M.advance(1)
local main = _G["VaultManagerMainFrame"]
local function nav()
    local t = {}
    for i, b in ipairs(main.navButtons) do
        if b:IsShown() then local p = b.__points[1]; t[#t + 1] = { x = p[4], name = b.label:GetText():match("^%a+ ?%a*") } end
    end
    table.sort(t, function(a, b) return a.x < b.x end)
    local s = {}
    for i, e in ipairs(t) do s[i] = e.name; if e.x ~= 14 + (i - 1) * 110 then s[i] = s[i] .. "!gap" end end
    return table.concat(s, ",")
end
local FULL = "Vault,Requests,Guild Needs,Ledger,Ranking,Roster,Settings"

-- New install: off. A guild that already has data keeps both tabs.
check("new users start without Ledger and Ranking", BK:GetMode() == "REQUESTS" and nav() == "Vault,Requests,Guild Needs,Debts,Roster,Settings")
M.sent = {}
recv("HELLO|9|1|0|0|0|0|0|2.0.4||0|0|0|0|0", "Kaiju Noy"); M.advance(12)
check("the default is not announced", sentWith("BOOKS|") == nil)
local old = VM.InitGuildSubTables({ ledger = { x = {} } })
check("existing guild data keeps full bookkeeping", old.bookkeeping.mode == "FULL" and old.bookkeeping.at == 1)
local again = VM.InitGuildSubTables({ bookkeeping = { mode = "REQUESTS", at = 0, by = "" }, ledger = { x = {} } })
check("a new user stays off after the first data arrived", again.bookkeeping.mode == "REQUESTS")
local fresh = VM.InitGuildSubTables({})
VM:MergeGuildData(fresh, { ledger = { x = {} } })
check("merging an older copy of the guild keeps it on", fresh.bookkeeping.mode == "FULL")
M.prints = {}
recv("BOOKS|r|FULL|1|", "Raidboss Lead"); M.advance(3)
check("a new member of an existing guild gets both tabs, without a notice", nav() == FULL and not table.concat(M.prints, "\n"):find("turned on", 1, true))

-- A member who owes for a delivered request
VM.db.requests.A = { id = "A", requester = NAME, itemID = 14047, itemName = "Runecloth", itemLink = M.items[14047].link,
    count = 20, tab = 1, status = "PREPARED", preparedBy = VM:GetPlayerName(), preparedAt = M.epoch, createdAt = M.epoch, updatedAt = M.epoch,
    priceMode = "PERCENT", pricePercent = 50, priceAtRequest = 47000, quotedUnitPrice = 23500, quotedTotalPrice = 470000 }
M.bags[0][10] = { id = 14047, count = 20 }
M.fire("MAIL_SHOW"); MailFrame:Show()
F:PopulateMailFor(NAME); M.advance(2); _G.SendMail(NAME, "x", ""); M.advance(2)
check("the member owes 47g", F:GetOutstandingFor(NAME) == 470000)

-- Admin turns it off through Settings
UI:SelectTab(4); UI:SelectTab(6)
local set = main.panels[6]
admin = false
check("only the Guild Master / officer rank can change it", BK:Set("REQUESTS") == false)
admin = true
M.sent = {}
set.booksDropdown:GetScript("OnClick")(set.booksDropdown)
local menu = _G["VaultManagerChoiceMenu"]
menu.buttons[1]:GetScript("OnClick")(menu.buttons[1]); M.advance(3)
check("sent to the guild", sentWith("BOOKS|p|REQUESTS|") ~= nil)
check("officer: Debts instead of Ledger and Ranking", nav() == "Vault,Requests,Guild Needs,Debts,Roster,Settings")
UI:RefreshSettings()
check("Ranking option hidden in Settings", set.legacyRow.wanted == false and set.legacyRow:IsShown() == false)
UI:SelectTab(8)
local rows = main.panels[8].rows
check("Debts lists the member and the item", main.panels[8]:IsShown() and rows[1].amount:GetText():find("47g") and rows[2].name:GetText():find("Runecloth") and rows[2].paidBtn:IsShown() and not rows[1].paidBtn:IsShown())
UI:SelectTab(3)
check("officer opens the full log, Debts stays marked", main.panels[3]:IsShown() and not main.panels[8]:IsShown() and main.navButtons[8].activeBar:IsShown())
for _ = 1, 6 do UI:CycleTab(1); if main.panels[4]:IsShown() then check("Tab key skips Ranking", false) end end
UI:SelectTab(8)
rows[2].paidBtn:GetScript("OnClick")(rows[2].paidBtn)
check("Paid settles the debt", F:GetOutstandingFor(NAME) == 0 and not rows[1]:IsShown())

-- A member
UI:SelectTab(3)
officer, admin = false, false
UI:RefreshAll()
check("member: neither Ledger, Ranking nor Debts", nav() == "Vault,Requests,Guild Needs,Roster,Settings" and main.panels[1]:IsShown())
UI:SelectTab(3); UI:SelectTab(8)
check("member cannot open them another way", not main.panels[3]:IsShown() and not main.panels[8]:IsShown())

-- Still recorded while hidden
local paid = false
for _, tx in pairs(VM.db.ledger) do if tx.source == "PAYMENT" and tx.fulfillmentId == "A" then paid = true end end
check("the payment was recorded in the hidden Ledger", paid)

-- Synced choice
M.prints = {}
recv("BOOKS|p|FULL|" .. (BK:GetTs() + 5) .. "|Kaiju Noy", "Kaiju Noy"); M.advance(1)
check("ignored from someone without the rank", BK:GetMode() == "REQUESTS")
recv("BOOKS|p|FULL|" .. (VM:ServerNow() + 9999) .. "|Raidboss Lead", "Raidboss Lead"); M.advance(1)
check("ignored from a clock far ahead", BK:GetMode() == "REQUESTS")
recv("BOOKS|p|FULL|" .. (BK:GetTs() - 5) .. "|Raidboss Lead", "Raidboss Lead"); M.advance(1)
check("an older choice does not win", BK:GetMode() == "REQUESTS")
M.epoch = M.epoch + 60
recv("BOOKS|p|FULL|" .. (BK:GetTs() + 5) .. "|Raidboss Lead", "Raidboss Lead"); M.advance(3)
check("a newer choice from an admin wins, tabs are back", BK:GetMode() == "FULL" and nav() == FULL)
check("the member is told", table.concat(M.prints, "\n"):find("turned on Ledger and Ranking", 1, true) ~= nil)

-- Catch-up after login
local OLD = "HELLO|9|1|0|0|0|0|0|2.0.3||0|0|0"
M.advance(5); M.sent = {}; admin = true
recv(OLD, "Kaiju Noy"); M.advance(12)
check("no answer to older versions", sentWith("BOOKS|") == nil)
recv(OLD .. "|0|0", "Kaiju Noy"); M.advance(12)
check("an admin answers a peer without the choice", sentWith("BOOKS|r|FULL|") ~= nil)
M.advance(20); M.sent = {}
recv(OLD .. "|0|0", "Kaiju Noy"); recv("BOOKS|r|FULL|" .. BK:GetTs() .. "|Raidboss Lead", "Raidboss Lead"); M.advance(12)
check("no second answer when another admin already did", sentWith("BOOKS|") == nil)
VM:WipeGuildData()
check("a guild reset keeps the choice", BK:GetTs() > 0)
M.sent = {}; VM.Comms:SendHello(); M.advance(2)
check("HELLO fits and carries the time", (sentWith("HELLO|") or ""):find("|" .. BK:GetTs() .. "|", 1, true) ~= nil and #sentWith("HELLO|") <= 255)
check("no errors", #M.errors == 0)
M.dumpErrors("bookkeeping")
