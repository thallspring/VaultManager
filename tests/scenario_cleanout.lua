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
    if tx.itemLink == "GOLD" and tx.type == "IN" and (tx.unitPriceAtTime or 0) == 10000 then dep = tx end
end
check("sale gold under 1g deposited as 1g, booked on GUILD", dep and dep.player == "GUILD" and dep.guildCategory == "CLEANOUT" and dep.source == "BANK_MONEY_LOG")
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
-- Booked by another member's client and synced a little later (no scan pass here): the scheduled
-- re-check moves it; the entry may also carry the name only in player (rawSender unnamed)
table.insert(s.items, { id = JUNK, count = 2, at = time() - 60 })
VM.db.ledger.SYNCED = { id = "SYNCED", type = "OUT", player = VM:GetPlayerName(), rawSender = "UNATTRIBUTED", itemID = JUNK, itemLink = M.items[JUNK].link,
    itemName = "Rabbit's Foot", count = 2, unitPriceAtTime = 25, timestamp = time() - 30, updatedAt = time() - 30, source = "BANK_LOG", priceMode = "DIRECT" }
VM.Cleanout:ScheduleReconcile(); M.advance(6)
check("synced entry moved to GUILD by the scheduled check", VM.db.ledger.SYNCED.player == "GUILD")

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
-- 8) AH: Vendor/AH per line, list at the AH, sale from the mail, expired auction, back to the bank
VM.Cleanout:SetTabFilter(nil)
VM.Cleanout:SetThreshold(10000)
local POT = 13444
M.items[POT] = { name = "Major Mana Potion", link = "|cffffffff|Hitem:13444::::::::60:::::|h[Major Mana Potion]|h|r", stack = 5, type = "Consumable", sell = 1000 }
VM.db.sharedPrices[POT] = { p = 60000, at = now - 60, by = "Raidboss Lead" } -- 6g each: over the limit
VM:InvalidatePriceCache()
for k in pairs(M.bags[0]) do M.bags[0][k] = nil end
M.bank.tabs[1][20] = { id = POT, count = 5 }
M.bank.tabs[1][21] = { id = POT, count = 5 }
M.bank.tabs[1][22] = { id = POT, count = 5 }
M.bank.tabs[1][23] = { id = LINEN, count = 4 }
M.fire("GUILDBANKBAGSLOTS_CHANGED"); M.advance(4)
local function find(l, id) for _, c in ipairs(l) do if c.itemID == id then return c end end end
check("over-limit item hidden by default", find(VM.Cleanout:GetCandidates(), POT) == nil)
VM.Cleanout:SetShowAll(true)
local all = VM.Cleanout:GetCandidates()
local potC, linC = find(all, POT), find(all, LINEN)
check("show all lists it for the AH, not selected", potC and potC.defaultMode == "AH" and potC.defaultOn == false and linC and linC.defaultMode == "VENDOR")
potC.mode = "AH"; linC.mode = "AH"
VM.Cleanout:Withdraw({ potC, linC }); M.advance(25)
local st = VM.Cleanout:GetState()
check("withdrawn for the AH", st.ah[POT] == 15 and st.ah[LINEN] == 4 and (st.sell[POT] or 0) == 0)
VM.BankScanner:ForceScan(); M.advance(8)
local ahOut = 0
for _, tx in pairs(VM.db.ledger) do
    if tx.type == "OUT" and tx.itemID == POT and tx.player == "GUILD" and tx.note == "Clean-out (for the AH)" then ahOut = ahOut + tx.count end
end
check("AH withdrawals booked on GUILD", ahOut == 15)

-- At the auction house: listed, one click puts a stack in the slot, posting records the deposit
M.fire("AUCTION_HOUSE_SHOW"); M.advance(0.5)
local items = VM.Cleanout:GetAHItems()
check("AH list shows the items", #items == 2 and _G.VaultManagerCleanoutAHFrame ~= nil)
M.ahDeposit = 300
VM.Cleanout:PutOnAuction(POT)
check("stack in the auction slot", M.ahSell and M.ahSell.id == POT and M.ahSell.count == 5)
PostAuction(250000, 300000, 2, 5, 1); M.advance(2)
VM.Cleanout:PutOnAuction(POT)
PostAuction(250000, 300000, 2, 5, 1); M.advance(2)
check("two auctions remembered with their deposit", #st.posted == 2 and st.posted[1].deposit == 300 and VM.Cleanout:GetPostedCount(POT) == 10)
M.fire("AUCTION_HOUSE_CLOSED")

-- Mail: one sold (money = sale - 5% cut + deposit back), one expired (item back, deposit lost)
local saleBefore = st.saleGold
M.inbox = {
    { sender = "Orgrimmar Auction House", subject = "Auction successful: Major Mana Potion", money = 285300, invoice = { type = "seller", item = "Major Mana Potion", bid = 300000, deposit = 300, cut = 15000 } },
    { sender = "Orgrimmar Auction House", subject = "Auction expired: Major Mana Potion", hasItem = true, item = { id = POT, count = 5 } },
}
TakeInboxMoney(1); TakeInboxMoney(1); M.advance(1)
check("sale counted once, deposit refund stays with the officer", st.saleGold - saleBefore == 285000 and st.ah[POT] == 10)
TakeInboxItem(2); M.advance(1)
check("expired: deposit lost comes off the sale gold", st.saleGold - saleBefore == 284700 and #st.posted == 0 and st.ah[POT] == 10)

-- Unsold: 5 to a vendor, 5 back to the bank, linen sold by hand
VM.Cleanout:SendToVendor(LINEN)
check("AH item moved to the vendor list", st.ah[LINEN] == nil and st.sell[LINEN] == 4)
VM.Cleanout:MarkSold(POT, 50000)
check("manual sale settles the rest", st.ah[POT] == nil and st.saleGold - saleBefore == 334700)
-- Back to the bank
st.ah[POT] = 5
VM.Cleanout:ReturnToBank(POT); M.advance(10)
local backInBank = 0
for _, it in pairs(M.bank.tabs[1]) do if it.id == POT then backInBank = backInBank + it.count end end
check("returned to the bank", backInBank == 5 and st.ah[POT] == nil)
VM.BankScanner:ForceScan(); M.advance(8)
local backTx
for _, tx in pairs(VM.db.ledger) do
    if tx.type == "IN" and tx.itemID == POT and not tx.deleted then backTx = tx end
end
check("return booked on GUILD", backTx and backTx.player == "GUILD" and backTx.note == "Clean-out: back in the bank")

-- Deposit the whole sale gold: booked on GUILD
M.money = M.money + 400000
local due = VM.Cleanout:GetDepositAmount(st.saleGold)
check("deposit rounded to whole gold", due % 10000 == 0 and math.abs(due - st.saleGold) <= 5000)
VM.Cleanout:DepositSaleGold(); M.advance(1)
VM.BankScanner:ForceScan(); M.advance(8)
local saleTx
for _, tx in pairs(VM.db.ledger) do
    if tx.itemLink == "GOLD" and tx.type == "IN" and (tx.unitPriceAtTime or 0) == due then saleTx = tx end
end
check("AH sale gold deposited on GUILD", saleTx and saleTx.player == "GUILD" and saleTx.note == "Clean-out: sale")
st.ah[POT] = 2
VM.Cleanout:Open(); VM.Cleanout:OpenTakenFrame(); M.advance(0.5)
local kinds = {}
for _, r in ipairs(_G.VaultManagerCleanoutTakenFrame.scroll.rows) do
    if r.__shown == true and r.item then kinds[r.item.id .. r.item.kind] = r end
end
check("taken-out list shows AH and vendor items", kinds[POT .. "AH"] ~= nil and kinds[LINEN .. "VENDOR"] ~= nil)
check("vendor line has a Vendored button", kinds[LINEN .. "VENDOR"].soldBtn.__shown ~= false and kinds[LINEN .. "VENDOR"].soldBtn.label:GetText() == "Vendored")
-- Notices: personal officer task with the counts; it opens the list
VM.Notices:InvalidateTasks()
local coTask
for _, e in ipairs(VM.Notices:GetTasks().officer) do if e.key == "o:cleanout" then coTask = e end end
check("Notices task for what is taken out", coTask and coTask.text:find("for the AH", 1, true) and coTask.text:find("vendor", 1, true) and type(coTask.onClick) == "function")
_G.VaultManagerCleanoutTakenFrame:Hide()
coTask.onClick()
check("task opens the taken-out list", _G.VaultManagerCleanoutTakenFrame:IsShown() == true)
st.ah[POT] = nil

-- Vendor line to the AH, destroyed, back to the bank from the vendor list
VM.Cleanout:SendToAH(LINEN)
check("vendor item moved to the AH list", st.sell[LINEN] == nil and st.ah[LINEN] == 4)
VM.Cleanout:MarkDestroyed(LINEN, "AH")
local function destroyLine() for _, it in ipairs(VM.Cleanout:GetTakenItems()) do if it.kind == "DESTROY" and it.id == LINEN then return it end end end
local linenInBags = 0
for _, b in pairs(M.bags) do for _, it in pairs(b) do if it.id == LINEN then linenInBags = linenInBags + it.count end end end
check("destroyed item leaves the AH list, stays as 'delete' while in the bags", st.ah[LINEN] == nil and ((linenInBags > 0) == (destroyLine() ~= nil)))
for k in pairs(M.bags[0]) do M.bags[0][k] = nil end
M.bags[0][1] = { id = JUNK, count = 3 }
st.sell[JUNK] = 3
VM.Cleanout:ReturnToBank(JUNK, "VENDOR"); M.advance(6)
local junkBack = 0
for _, it in pairs(M.bank.tabs[1]) do if it.id == JUNK then junkBack = junkBack + it.count end end
check("vendor item put back in the bank", junkBack >= 3 and st.sell[JUNK] == nil)
VM.Cleanout:SetShowAll(false)

-- 8b) Rounding like requests: nearest whole gold, at least 1g, capped to the gold in the bags
check("rounding: 12g49 -> 12g", VM.Cleanout:GetDepositAmount(124900) == 120000)
check("rounding: 12g50 -> 13g", VM.Cleanout:GetDepositAmount(125000) == 130000)
check("rounding: 30s -> 1g", VM.Cleanout:GetDepositAmount(3000) == 10000)
check("rounding: capped to whole gold in bags", VM.Cleanout:GetDepositAmount(125000, 75000) == 70000)

-- 8c) Vendor items sold by hand: Vendored counts what left the bags; at an open vendor it is counted by itself
do
    for k in pairs(M.bags[0]) do M.bags[0][k] = nil end
    st.sell, st.ah, st.destroy = {}, {}, {}
    local sale0 = st.saleGold
    st.sell[JUNK] = 4                       -- taken out, then sold by hand: nothing in the bags
    VM.Cleanout:MarkVendored(JUNK)
    check("Vendored adds the vendor value and closes the line", st.sell[JUNK] == nil and st.saleGold - sale0 == 4 * 25)
    M.bags[0][1] = { id = LINEN, count = 6 }
    st.sell[LINEN] = 6
    VM.Cleanout:MarkVendored(LINEN)
    check("Vendored does nothing while it is still in the bags", st.sell[LINEN] == 6)
    M.merchantOpen = true
    M.fire("MERCHANT_SHOW")
    M.bags[0][1] = { id = LINEN, count = 2 } -- 4 sold at the vendor by hand
    M.fire("BAG_UPDATE_DELAYED"); M.advance(0.5)
    check("selling by hand at a vendor is counted", st.sell[LINEN] == 2 and st.saleGold - sale0 == 4 * 25 + 4 * 13)
    M.merchantOpen = false
    M.fire("MERCHANT_CLOSED")
    st.sell = {}
    st.saleGold = sale0
end

-- 8d) Deposited by hand: an own gold deposit booked on the officer moves to GUILD and settles the sale gold
do
    local sale0 = st.saleGold
    st.saleGold = 22680
    local me = VM:GetPlayerName()
    VM.db.ledger.HAND = { id = "HAND", type = "IN", player = me, rawSender = me, attributedTo = me, itemID = 0, itemLink = "GOLD", itemName = "Gold Deposit",
        count = 1, unitPriceAtTime = 20000, timestamp = VM:ServerNow() - 3600, updatedAt = time() - 3600, source = "BANK_MONEY_LOG" }
    VM.db.ledger.OTHERDEP = { id = "OTHERDEP", type = "IN", player = "Mango Tidecaller", rawSender = "Mango Tidecaller", itemID = 0, itemLink = "GOLD",
        count = 1, unitPriceAtTime = 20000, timestamp = VM:ServerNow() - 3600, updatedAt = time() - 3600, source = "BANK_MONEY_LOG" }
    local found, other = false, false
    for _, tx in ipairs(VM.Cleanout:GetHandDeposits()) do
        if tx.id == "HAND" then found = true end
        if tx.id == "OTHERDEP" then other = true end
    end
    check("own hand deposit offered, other members' not", found and not other)
    VM.Cleanout:OpenTakenFrame(); M.advance(0.2)
    VM.Cleanout:ToggleHandPicker()
    check("picker lists the deposit", _G.VaultManagerCleanoutTakenFrame.handPicker ~= nil and _G.VaultManagerCleanoutTakenFrame.handPicker.btns[1].txId ~= nil)
    VM.Cleanout:ClaimHandDeposit("HAND")
    check("hand deposit moved to GUILD as clean-out sale", VM.db.ledger.HAND.player == "GUILD" and VM.db.ledger.HAND.guildCategory == "CLEANOUT" and VM.db.ledger.HAND.note == "Clean-out: sale")
    check("2g covers 2g26s (rounded): sale gold settled", st.saleGold == 0)
    VM.db.ledger.HAND, VM.db.ledger.OTHERDEP = nil, nil
    st.saleGold = sale0
end

-- 9) Withdraw menu: Destroy asks first, takes the stacks out, keeps them listed until deleted
for k in pairs(M.bags[0]) do M.bags[0][k] = nil end
st.sell, st.ah, st.destroy = {}, {}, {}
M.bank.tabs[1][30] = { id = JUNK, count = 4 }
M.fire("GUILDBANKBAGSLOTS_CHANGED"); M.advance(4)
VM.Cleanout:Toggle(); VM.Cleanout:Toggle(); M.advance(0.5)
local cf = _G.VaultManagerCleanoutFrame
cf.selected = {}
for _, c in ipairs(cf.list) do cf.selected[c.key] = (c.itemID == JUNK) end
local shown
local origShow = _G.StaticPopup_Show
_G.StaticPopup_Show = function(which, a, b, data) shown = { which = which, data = data } end
VM.Cleanout:WithdrawAs("DESTROY")
check("Destroy asks first", shown and shown.which == "VAULTMANAGER_CLEANOUT_WITHDRAW_DESTROY" and #shown.data.sel >= 1)
_G.StaticPopup_Show = origShow
StaticPopupDialogs["VAULTMANAGER_CLEANOUT_WITHDRAW_DESTROY"].OnAccept(nil, shown.data); M.advance(20)
check("taken out to destroy", (st.destroy[JUNK] or 0) >= 4 and (st.sell[JUNK] or 0) == 0)
VM.Notices:InvalidateTasks()
local dTask
for _, e in ipairs(VM.Notices:GetTasks().officer) do if e.key == "o:cleanout" then dTask = e end end
check("task says delete from bags", dTask and dTask.text:find("to delete", 1, true))
VM.BankScanner:ForceScan(); M.advance(8)
local dOut = 0
for _, tx in pairs(VM.db.ledger) do if tx.type == "OUT" and tx.itemID == JUNK and tx.player == "GUILD" and tx.note == "Clean-out (destroyed)" then dOut = dOut + tx.count end end
check("destroy withdrawals booked on GUILD", dOut >= 4)
for _, b in pairs(M.bags) do for k, it in pairs(b) do if it.id == JUNK then b[k] = nil end end end
check("deleted from the bags: line and task gone", #VM.Cleanout:GetTakenItems() == 0 and VM.Cleanout:GetTaskText() == nil)

M.dumpErrors("final")
