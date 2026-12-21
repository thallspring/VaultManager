-- Simpler UI: tab names, Scan Now only at the bank, members see their own requests first,
-- request rows show the next step plus a "..." menu, one Add Entry button in the Ledger
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Ranking.lua", "Minimap.lua", "UI.lua" })
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(6)
VM.db.epochAt = 0
local me = VM:GetPlayerName()
local link = M.items[19146].link
local t = time() - 600
VM.UI:Toggle(); M.advance(1)
local main = _G["VaultManagerMainFrame"]

-- 1) Tab names
local names = {}
for i = 1, 7 do names[i] = main.navButtons[i].label:GetText() end
check("tab names are short", names[1] == "Vault" and names[5] == "Roster" and names[7] == "Guild Needs")

-- 4) Scan Now only while the Guild Bank is open
local vault = main.panels[1]
VM.BankScanner.isBankOpen = true
VM.UI:RefreshInventory()
check("Scan Now shown at the open bank", vault.scanBtn:IsShown() == true)
VM.BankScanner.isBankOpen = false
GuildBankFrame:Hide()
VM.UI:RefreshInventory()
check("Scan Now hidden away from the bank", vault.scanBtn:IsShown() == false)

-- Requests: one of mine, one of another member
VM.db.requests.R_OWN = { id = "R_OWN", requester = "Mango Tidecaller", itemID = 19146, itemLink = link, itemName = "Devout Belt", count = 1, tab = 1,
    status = "APPROVED", createdAt = t, updatedAt = t, approvedAt = t, approvedBy = me, quotedTotalPrice = 10000, priceMode = "PERCENT", pricePercent = 50 }
VM.db.requests.R_OTHER = { id = "R_OTHER", requester = "Raidboss Lead", itemID = 14047, itemLink = M.items[14047].link, itemName = "Runecloth", count = 20, tab = 1,
    status = "PENDING", createdAt = t, updatedAt = t, quotedTotalPrice = 10000, priceMode = "PERCENT", pricePercent = 50 }
VM.Ledger:InvalidateRequestIndex()

local req = main.panels[2]
req.scroll.secHeaders = {}   -- mock: an unset field reads as a stub table
local function headers()
    local out = {}
    for _, k in ipairs({ "PENDING", "APPROVED", "PREPARED", "UNPAID", "HISTORY", "OTHERS" }) do
        local hdr = rawget(req.scroll.secHeaders, k)
        if hdr and hdr:IsShown() == true then out[k] = true end
    end
    return out
end
local function rowFor(id)
    for _, r in ipairs(req.scroll.rows) do if r:IsShown() == true and r.reqData and r.reqData.id == id then return r end end
end
local function shownButtons(row)
    local out = {}
    for _, b in ipairs(row.btns) do if b:IsShown() == true then out[#out + 1] = b.label:GetText() end end
    return table.concat(out, ",")
end

-- 5) Officer: Approved row shows Withdraw + Cancel, the rest under "..."
VM.UI:SelectTab(2); VM.UI:RefreshRequests()
local h = headers()
check("officer sees all sections, no Other Members", h.PENDING and h.APPROVED and not h.OTHERS)
local row = rowFor("R_OWN")
check("approved row: Withdraw and Cancel", row and shownButtons(row) == "Withdraw,Cancel")
check("approved row: ... button with Complete and Guild pays", row and row.moreBtn:IsShown() == true and #row.moreSpecs == 2)
local pend = rowFor("R_OTHER")
check("pending row away from bank: Approve and Reject", pend and shownButtons(pend) == "Approve,Reject")
-- "..." opens the menu; picking Guild pays shows the confirmation (no booking without it)
row.moreBtn:GetScript("OnClick")(row.moreBtn)
local menu = _G["VaultManagerChoiceMenu"]
check("... opens the action menu", menu and menu:IsShown() == true)
local gpIdx
for i, s in ipairs(row.moreSpecs) do if s.key == "GUILD_PAYS" then gpIdx = i end end
local shownPopup
local origShow = StaticPopup_Show
StaticPopup_Show = function(which) shownPopup = which; return {} end
row.actionLockUntil = 0   -- mock: unknown fields are stub tables
menu.buttons[gpIdx]:GetScript("OnClick")(menu.buttons[gpIdx])
StaticPopup_Show = origShow
check("menu action runs with its confirmation", shownPopup == "VAULTMANAGER_GUILD_PAYS")

-- 2) Member: own requests first, others collapsed in one section
M.playerRank = 3; M.playerName = "Mango"
VM.UI:RefreshRequests()
h = headers()
check("member sees own request under Approved", h.APPROVED and rowFor("R_OWN") ~= nil)
check("other member's request in Other Members' Requests (collapsed)", h.OTHERS and not h.PENDING and rowFor("R_OTHER") == nil)
local ownRow = rowFor("R_OWN")
check("member can cancel own request, no ... menu", ownRow and shownButtons(ownRow) == "Cancel" and ownRow.moreBtn:IsShown() == false)
M.playerRank = 1; M.playerName = nil

-- 7) Ledger: one Add Entry button; logging gold from a member through it
local led = main.panels[3]
VM.UI:SelectTab(3); VM.UI:RefreshLedger()
check("Add Entry button for officers", led.addEntryBtn and led.officerBar:IsShown() == true)
led.addEntryBtn:GetScript("OnClick")(led.addEntryBtn)
local modal = _G["VaultManagerGuildExpenseModal"]
check("Add Entry opens on Guild expense", modal:IsShown() == true and modal.mode == "EXPENSE" and modal.catButtons[1]:IsShown() == true and modal.donorBtn:IsShown() == false)
modal.modeButtons[2]:GetScript("OnClick")(modal.modeButtons[2])
check("switching to Gold from a member shows the donor picker", modal.donorBtn:IsShown() == true and modal.catButtons[1]:IsShown() == false)
modal.goldBox:SetText("12")
modal.saveBtn:GetScript("OnClick")(modal.saveBtn)
check("no donor: nothing recorded, modal stays open", modal:IsShown() == true)
modal.donor = "Mango Tidecaller"
modal.saveBtn:GetScript("OnClick")(modal.saveBtn)
local found
for _, tx in pairs(VM.db.ledger) do
    if tx.source == "MANUAL_GOLD" and tx.player == "Mango Tidecaller" then found = tx end
end
check("gold donation recorded for the member", found ~= nil and modal:IsShown() == false)


-- Shift-click on a Vault item puts its link in chat
M.bank.open = true; GuildBankFrame:Show(); M.fire("GUILDBANKBAGSLOTS_CHANGED"); M.advance(5)
VM.UI:SelectTab(1); VM.UI:RefreshInventory()
vault.toggleAllBtn:GetScript("OnClick")(vault.toggleAllBtn)   -- expand all categories
local vrow
for _, r in ipairs(vault.scroll.rows) do if r:IsShown() == true and type(r.itemData) == "table" and rawget(r, "itemData") then vrow = r break end end
local inserted
local origIns, origShift = ChatEdit_InsertLink, IsShiftKeyDown
ChatEdit_InsertLink = function(l) inserted = l; return true end
IsShiftKeyDown = function() return true end
if vrow then vrow.nameBtn:GetScript("OnClick")(vrow.nameBtn) end
IsShiftKeyDown = function() return false end
check("shift-click links a Vault item in chat", vrow ~= nil and type(inserted) == "string" and inserted:find("|Hitem:") ~= nil)
inserted = nil
if vrow then vrow.nameBtn:GetScript("OnClick")(vrow.nameBtn) end
check("plain click does not link", inserted == nil)
ChatEdit_InsertLink, IsShiftKeyDown = origIns, origShift

-- Who took what: recent withdrawals of an item, and the newest-first Ledger view
local now = time()
local function out(id, who, ago, extra)
    local tx = { id = id, type = "OUT", player = who, rawSender = who, itemID = 14047, itemLink = M.items[14047].link, itemName = "Runecloth",
        count = 5, unitPriceAtTime = 1000, timestamp = now - ago, updatedAt = now - ago, source = "BANK_LOG" }
    for k, v in pairs(extra or {}) do tx[k] = v end
    VM.db.ledger[id] = tx
end
out("W1", "Mango Tidecaller", 3600)
out("W2", "Raidboss Lead", 60)
out("W3", "Mango Tidecaller", 86400 * 2)
out("W4", "Raidboss Lead", 30, { deleted = true })
out("W5", "Mango Tidecaller", 86400 * 5)
VM.db.ledger.D1 = { id = "D1", type = "IN", player = "Mango Tidecaller", itemID = 14047, itemLink = M.items[14047].link, itemName = "Runecloth",
    count = 5, unitPriceAtTime = 1000, timestamp = now - 10, updatedAt = now - 10, source = "BANK_LOG" }
VM.Ledger:InvalidateRequestIndex()
local rec = VM.UI:GetRecentWithdrawals(14047, 3)
check("last 3 withdrawals, newest first, deleted skipped", #rec == 3 and rec[1].id == "W2" and rec[2].id == "W1" and rec[3].id == "W3")

VM.UI:SelectTab(3)
VM.db.uiPrefs.ledgerView = "OUT"
VM.UI:RefreshLedger()
local lines = {}
for _, r in ipairs(led.scroll.rows) do
    if r:IsShown() == true and type(r.txData) == "table" and rawget(r, "txData") then lines[#lines + 1] = r end
end
local okOrder = #lines >= 3 and lines[1].txData.id == "W2" and lines[2].txData.id == "W1"
local anyIn = false
for _, r in ipairs(lines) do if r.txData.type ~= "OUT" then anyIn = true end end
check("Withdrawals only: newest first, no deposits", okOrder and not anyIn)
check("line names who took it", lines[1] and lines[1].subText:GetText():find("Raidboss") ~= nil)
VM.db.uiPrefs.ledgerView = "NEWEST"
VM.UI:RefreshLedger()
local posD1, posW2
local n = 0
for _, r in ipairs(led.scroll.rows) do
    if r:IsShown() == true and type(r.txData) == "table" and rawget(r, "txData") then
        n = n + 1
        if r.txData.id == "D1" then posD1 = n elseif r.txData.id == "W2" then posW2 = n end
    end
end
check("Newest first includes deposits in time order", posD1 and posW2 and posD1 < posW2)
-- Entry buttons stay in place (dimmed) and light up on hover instead of popping in and out
local hrow
for _, r in ipairs(led.scroll.rows) do
    if r:IsShown() == true and rawget(r, "txData") and r.actionBtn:IsShown() == true then hrow = r; break end
end
check("Reassign stays visible, dimmed, without hover", hrow and hrow.actionBtn:GetAlpha() < 1 and hrow.deleteBtn:IsShown() == true)
if hrow then
    hrow:GetScript("OnEnter")(hrow)
    check("Reassign lights up on hover", hrow.actionBtn:GetAlpha() == 1)
    hrow:GetScript("OnLeave")(hrow)
    check("Reassign stays shown after leaving", hrow.actionBtn:IsShown() == true and hrow.actionBtn:GetAlpha() < 1)
end
VM.db.uiPrefs.ledgerView = nil
VM.UI:RefreshLedger()

-- Prices: tooltip and /vm price show the shared price and the own addon's price side by side
local srvNow = (GetServerTime and GetServerTime()) or time()
VM.db.sharedPrices[19146] = { p = 19000, at = srvNow + 100, by = "Raidboss Lead" }
local origOwn = VM.LookupOwnAHPrice
VM.LookupOwnAHPrice = function(id) if id == 19146 then return 34544 end end
VM:InvalidatePriceCache()
local desc = VM.Prices:Describe(19146) or ""
check("tooltip names the shared price and the own addon's price", desc:find("Raidboss") and desc:find("Your auction addon") ~= nil)
M.prints = {}
SlashCmdList["VAULTMANAGER"]("price " .. M.items[19146].link)
local all = table.concat(M.prints, "\n")
check("/vm price lists own, shared and used price", all:find("Your auction addon") and all:find("Shared:") and all:find("Used:") ~= nil)
VM.LookupOwnAHPrice = origOwn
VM:InvalidatePriceCache()

-- Assign: the total is entered in whole gold
VM.UI:OpenAssignModal({ itemID = 14047, itemLink = M.items[14047].link, link = M.items[14047].link, name = "Runecloth", count = 20, ahPrice = 0 }, 1)
local am = _G["VaultManagerAssignModal"]
am.priceBox:SetText("7")
am.priceBox:GetScript("OnTextChanged")(am.priceBox)
check("assign total in gold", am.totalLbl:GetText():find("^= 7") ~= nil or am.totalLbl:GetText():find("70000") ~= nil)
am:Hide()
M.dumpErrors("final")
