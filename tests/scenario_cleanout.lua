-- Clean Out: officers list items worth less than 1g on the AH, take them out of the Guild Bank, sell
-- them at a vendor and deposit the gold; withdrawals and the deposit are booked on GUILD, not the officer
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Needs.lua", "Ranking.lua", "Minimap.lua", "UI.lua", "Cleanout.lua" })
local LINEN, JUNK, RUNE, BELT, SILK = 2589, 3300, 14047, 19146, 4306
M.items[LINEN] = { name = "Linen Cloth", link = "|cffffffff|Hitem:2589::::::::60:::::|h[Linen Cloth]|h|r", stack = 20, type = "Trade Goods", sell = 13 }
M.items[JUNK] = { name = "Rabbit's Foot", link = "|cff9d9d9d|Hitem:3300::::::::60:::::|h[Rabbit's Foot]|h|r", stack = 5, quality = 0, sell = 25 }
M.items[SILK] = { name = "Silk Cloth", link = "|cffffffff|Hitem:4306::::::::60:::::|h[Silk Cloth]|h|r", stack = 20, type = "Trade Goods", sell = 38 }
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(6)
VM.db.epochAt = 0
local now = time()
VM.db.sharedPrices[LINEN] = { p = 900, at = now - 60, by = "Raidboss Lead" }   -- 9s
VM.db.sharedPrices[RUNE] = { p = 25000, at = now - 60, by = "Raidboss Lead" }  -- 2g50
VM.db.sharedPrices[SILK] = { p = 4000, at = now - 60, by = "Raidboss Lead" }   -- 40s, but a member asked for it
VM:InvalidatePriceCache()
M.bank.open = true
M.bank.lockMoves = 1.0
VM.db.tabRules[1] = { mode = "FREE", percent = 50, updatedAt = 1 }
M.bank.tabs[1][10] = { id = LINEN, count = 20 }
M.bank.tabs[1][11] = { id = LINEN, count = 7 }
M.bank.tabs[1][12] = { id = JUNK, count = 3 }
M.bank.tabs[1][13] = { id = SILK, count = 20 }
M.fire("GUILDBANKBAGSLOTS_CHANGED"); M.advance(4)
VM.db.requests.R1 = { id = "R1", requester = "Mango Tidecaller", itemID = SILK, itemName = "Silk Cloth", count = 5, tab = 1, status = "PENDING", createdAt = now, updatedAt = now }

-- 1) Candidates
local list = VM.Cleanout:GetCandidates()
local by = {}
for _, c in ipairs(list) do by[c.itemID] = c end
check("cheap item listed and selected", by[LINEN] and by[LINEN].defaultOn == true and by[LINEN].count == 27)
check("grey item without AH price selected", by[JUNK] and by[JUNK].defaultOn == true and by[JUNK].noAH == true)
check("item without AH price listed, not selected", by[BELT] and by[BELT].defaultOn == false)
check("item worth more than 1g not listed", by[RUNE] == nil)
check("requested item not listed", by[SILK] == nil)
VM.Cleanout:SetThreshold(30000)
local by3 = {}
for _, c in ipairs(VM.Cleanout:GetCandidates()) do by3[c.itemID] = c end
check("higher threshold lists more", by3[RUNE] ~= nil)
VM.Cleanout:SetThreshold(10000)

-- 2) Withdraw the selected stacks (bank locked between moves)
local sel = {}
for _, c in ipairs(list) do if c.defaultOn then table.insert(sel, c) end end
VM.Cleanout:Withdraw(sel); M.advance(20)
local function bagCount(id) local n = 0 for _, it in pairs(M.bags[0]) do if it.id == id then n = n + it.count end end return n end
check("all linen and junk stacks withdrawn", bagCount(LINEN) == 27 and bagCount(JUNK) == 3)
check("other items stay in the bank", M.bank.tabs[1][1] ~= nil and M.bank.tabs[1][13] ~= nil)
check("not busy afterwards", VM.Cleanout.busy == false)
VM.BankScanner:ForceScan(); M.advance(8)
local outGuild, outMe = 0, 0
for _, tx in pairs(VM.db.ledger) do
    if tx.type == "OUT" and (tx.itemID == LINEN or tx.itemID == JUNK) and not tx.deleted then
        if tx.player == "GUILD" and tx.guildCategory == "CLEANOUT" then outGuild = outGuild + tx.count else outMe = outMe + tx.count end
    end
end
check("withdrawals booked on GUILD (Clean-out, Free-for-All tab)", outGuild == 30 and outMe == 0)

-- 3) Sell at a vendor: only the clean-out items, not an own stack of the same item
M.bags[0][16] = { id = LINEN, count = 20 } -- own linen: bigger than what is left to sell
M.merchantOpen = true
M.fire("MERCHANT_SHOW")
local n, val = VM.Cleanout:GetSellableInBags()
check("sellable count", n == 30)
local money0 = M.money
VM.Cleanout:Sell(); M.advance(5)
check("sold clean-out items only", bagCount(LINEN) == 20 and bagCount(JUNK) == 0)
local expected = 27 * 13 + 3 * 25
check("sale gold remembered", VM.Cleanout:GetState().saleGold == expected and M.money - money0 == expected)
M.merchantOpen = false
M.fire("MERCHANT_CLOSED")

-- 4) Deposit at the bank; the officer holds member payments, still no transfer or donation
VM.db.ledger.PAY1 = { id = "PAY1", type = "IN", player = "Mango Tidecaller", itemID = 0, itemLink = "GOLD", itemName = "Payment", count = 1,
    unitPriceAtTime = 50000, timestamp = now - 300, updatedAt = now - 300, source = "PAYMENT", holder = VM:GetPlayerName(), officer = VM:GetPlayerName() }
VM.Cleanout:DepositSaleGold(); M.advance(1)
VM.BankScanner:ForceScan(); M.advance(8)
local dep
for _, tx in pairs(VM.db.ledger) do
    if tx.itemLink == "GOLD" and tx.type == "IN" and (tx.unitPriceAtTime or 0) == expected then dep = tx end
end
check("sale deposit booked on GUILD", dep and dep.player == "GUILD" and dep.guildCategory == "CLEANOUT" and dep.source == "BANK_MONEY_LOG")
check("nothing left to deposit", VM.Cleanout:GetState().saleGold == 0 and #VM.Cleanout:GetState().gold == 0)

-- 5) Entry booked on the officer elsewhere (e.g. scanned by another member) is moved to GUILD
local s = VM.Cleanout:GetState()
table.insert(s.items, { id = LINEN, count = 5, at = time() })
VM.db.ledger.OTHER = { id = "OTHER", type = "OUT", player = VM:GetPlayerName(), rawSender = VM:GetPlayerName(), itemID = LINEN, itemLink = M.items[LINEN].link,
    itemName = "Linen Cloth", count = 5, unitPriceAtTime = 900, timestamp = time(), updatedAt = time(), source = "BANK_LOG", priceMode = "DIRECT" }
VM.db.ledger.OLD = { id = "OLD", type = "OUT", player = VM:GetPlayerName(), rawSender = VM:GetPlayerName(), itemID = LINEN, itemLink = M.items[LINEN].link,
    itemName = "Linen Cloth", count = 5, unitPriceAtTime = 900, timestamp = time() - 86400, updatedAt = time() - 86400, source = "BANK_LOG", priceMode = "DIRECT" }
VM.Cleanout:Reconcile()
check("later entry moved to GUILD", VM.db.ledger.OTHER.player == "GUILD" and VM.db.ledger.OTHER.guildCategory == "CLEANOUT")
check("older own withdrawal untouched", VM.db.ledger.OLD.player ~= "GUILD")

-- 6) Window builds without errors
VM.Cleanout:Open(); M.advance(1)
check("window opens", _G.VaultManagerCleanoutFrame ~= nil)
-- Row prices are for the whole amount (AH and vendor alike)
VM.Cleanout:SetThreshold(30000); VM.Cleanout:RefreshFrame(); M.advance(1)
local totalOK, seen = true, 0
for _, r in ipairs(_G.VaultManagerCleanoutFrame.scroll.rows) do
    local c = r.cand
    if c and c.ahUnit and c.count > 1 and r.__shown then
        seen = seen + 1
        local txt = r.info:GetText()
        if not txt:find("AH " .. VM:FormatMoneyShort(c.ahUnit * c.count), 1, true) then totalOK = false end
    end
end
check("AH price shown for the whole amount", seen > 0 and totalOK)

-- 7) Tab choice: one tab, several tabs, all tabs
local origTabs = _G.GetNumGuildBankTabs
_G.GetNumGuildBankTabs = function() return 3 end
VM.db.inventory.tabs[2] = { items = { { itemID = LINEN, count = 12, itemLink = M.items[LINEN].link, name = "Linen Cloth" } } }
VM.db.inventory.tabs[3] = { items = { { itemID = JUNK, count = 2, itemLink = M.items[JUNK].link, name = "Rabbit's Foot" } } }
local function tabsOf(l) local t = {} for _, c in ipairs(l) do t[c.tab] = true end return t end
local allT = tabsOf(VM.Cleanout:GetCandidates())
check("all tabs listed by default", allT[1] and allT[2] and allT[3] and VM.Cleanout:GetTabFilterLabel() == "All tabs")
VM.Cleanout:SetTabFilter({ 2 })
local oneT = tabsOf(VM.Cleanout:GetCandidates())
check("one tab chosen lists only that tab", oneT[2] and not oneT[1] and not oneT[3])
VM.Cleanout:ToggleTab(3)
local twoT = tabsOf(VM.Cleanout:GetCandidates())
check("two tabs chosen", twoT[2] and twoT[3] and not twoT[1] and VM.Cleanout:GetTabFilterLabel() == "2 tabs")
check("tab counts ignore the choice", tabsOf(VM.Cleanout:GetCandidates(nil, true))[1] == true)
VM.Cleanout:RefreshFrame(); VM.Cleanout:ToggleTabPicker(); VM.Cleanout:SelectAll(false); M.advance(1)
local anySel = false
for _, c in ipairs(VM.Cleanout:GetCandidates()) do if VM.Cleanout:IsSelected(c) then anySel = true end end
check("None unticks everything", anySel == false)
VM.Cleanout:SelectAll(true)
local allSel = true
for _, c in ipairs(VM.Cleanout:GetCandidates()) do if not VM.Cleanout:IsSelected(c) then allSel = false end end
check("All ticks everything", allSel)
VM.Cleanout:ToggleTab(2); VM.Cleanout:ToggleTab(3)
check("unticking the last tab goes back to all tabs", VM.Cleanout:GetTabFilter() == nil)
VM.db.inventory.tabs[2], VM.db.inventory.tabs[3] = nil, nil
_G.GetNumGuildBankTabs = origTabs

-- 7b) Threshold box: ClearFocus fires OnEditFocusLost right away (as in the game)
do
    local box = _G.VaultManagerCleanoutFrame.thrBox
    box.ClearFocus = function(selfBox) local fn = selfBox:GetScript("OnEditFocusLost"); if fn then fn(selfBox) end end
    box:SetText("5")
    box:GetScript("OnEnterPressed")(box)
    check("threshold 5g accepted", VM.Cleanout:GetThreshold() == 50000 and box:GetText() == "5")
    box:SetText("0,5")
    box:GetScript("OnEnterPressed")(box)
    check("threshold 0.5g accepted", VM.Cleanout:GetThreshold() == 5000 and box:GetText() == "0.5")
    VM.Cleanout:SetThreshold(10000)
end

-- 8) Members cannot use Clean Out
local origOfficer = VM.IsOfficer
_G.VaultManagerCleanoutFrame:Hide()
VM.IsOfficer = function() return false end
VM.Cleanout:Toggle()
check("member cannot open the window", _G.VaultManagerCleanoutFrame:IsShown() ~= true)
VM.IsOfficer = origOfficer
M.dumpErrors("final")
