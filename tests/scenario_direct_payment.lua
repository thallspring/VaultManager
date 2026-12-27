-- Members who pay for a request with their own Guild Bank deposit: Paid uses that deposit, no officer
-- holds the gold; an officer who left the guild is not listed as holding payments
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
table.insert(M.roster, { "Snodda Jr", "Member", 3, 60, "Druid", "", "", "", false, 0, "DRUID" })
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Ranking.lua", "Minimap.lua", "UI.lua" })
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(6)
VM.db.epochAt = 0
VM.PAYMENT_TRACKING_SINCE = 0
local L, F = VM.Ledger, VM.Fulfillment
local me, now, DAY = VM:GetPlayerName(), time(), 86400
local link = M.items[19146].link

local function reset() VM.db.ledger, VM.db.requests = {}, {}; L:InvalidateRequestIndex(); M.advance(1) end
local function delivered(id, amount, method, created)
    VM.db.requests[id] = { id = id, requester = "Snodda", itemID = 19146, itemLink = link, itemName = "Item " .. id, count = 1, tab = 1, status = "FULFILLED",
        completedMethod = method, completedAt = now - DAY, createdAt = created or (now - 2 * DAY), updatedAt = now - DAY, quotedTotalPrice = amount,
        priceMode = "PERCENT", pricePercent = 50, preparedBy = me }
    VM.db.ledger["CH" .. id] = { id = "CH" .. id, type = "OUT", player = "Snodda Jr", rawSender = me, itemID = 19146, itemLink = link, count = 1, unitPriceAtTime = amount * 2,
        chargedTotalPrice = amount, timestamp = now - DAY, updatedAt = now - DAY, source = "REQUEST", fulfillmentId = id, priceMode = "PERCENT", pricePercent = 50 }
end
local function deposit(id, amount, at, who)
    VM.db.ledger[id] = { id = id, type = "IN", source = "BANK_MONEY_LOG", player = who or "Snodda Jr", rawSender = who or "Snodda Jr", itemID = 0, itemLink = "GOLD",
        itemName = "Gold Deposit", count = 1, unitPriceAtTime = amount, timestamp = at, updatedAt = at }
end
local function payment(id, req, amount, note)
    VM.db.ledger[id] = { id = id, type = "IN", source = "PAYMENT", player = "Snodda", rawSender = "Snodda", officer = me, itemID = 0, itemLink = "GOLD",
        itemName = "Gold Deposit", count = 1, unitPriceAtTime = amount, timestamp = now, updatedAt = now, fulfillmentId = req, note = note or "" }
end
local function settle() L:InvalidateRequestIndex(); M.advance(1) end
local function goldIn()
    local n = 0
    for _, tx in pairs(VM.db.ledger) do if tx.type == "IN" then n = n + L:GetTransactionValue(tx) end end
    return n
end

-- 1) One 54g deposit pays two requests sent by mail
reset()
delivered("A", 380000, "MAIL"); delivered("B", 160000, "MAIL"); deposit("D1", 540000, now - DAY)
settle(); F:MarkDebtPaid("A"); M.advance(1); F:MarkDebtPaid("B")
check("Paid uses the member's deposit: officer holds nothing", L:GetHeldCash(me) == 0 and next((L:GetPaymentCustody())) == nil)
check("both requests paid from one deposit", F:GetOwedAmount(VM.db.requests.A) == 0 and F:GetOwedAmount(VM.db.requests.B) == 0
    and VM.db.ledger.D1.source == "TRANSFER" and VM.db.ledger.D1.chargedTotalPrice == 540000)
check("member credited once", goldIn() == 540000)
local _, byReq = L:GetPaymentCustody()
check("request shows deposited", byReq.A.paid == 380000 and byReq.A.held == 0)

-- 2) Already marked Paid with an older build: repaired, also with an extra donation in the deposit
reset()
delivered("A", 380000, "MAIL"); delivered("B", 160000, "MANUAL"); deposit("D1", 600000, now - DAY)
payment("PA", "A", 380000, "Late payment"); payment("PB", "B", 160000)
check("held before the repair", L:GetHeldCash(me) == 540000)
L:ReconcileHeldDeposits()
check("repair moves it to the member's deposit", L:GetHeldCash(me) == 0 and VM.db.ledger.PA.officer == "Snodda Jr" and VM.db.ledger.D1.chargedTotalPrice == 540000)
check("rest stays a donation, nothing counted twice", goldIn() == 600000)
L:ReconcileHeldDeposits()
check("second run changes nothing", VM.db.ledger.D1.chargedTotalPrice == 540000)

-- 3) Gold really received stays held, even when the member also donated
reset()
delivered("A", 380000, "TRADE"); deposit("D1", 380000, now - DAY); payment("PA", "A", 380000)
L:ReconcileHeldDeposits()
check("trade payment stays held", L:GetHeldCash(me) == 380000 and VM.db.ledger.D1.source == "BANK_MONEY_LOG")
reset()
delivered("A", 380000, "MANUAL"); deposit("D1", 500000, now + DAY); payment("PA", "A", 380000)
L:ReconcileHeldDeposits()
check("later deposit of another amount is a donation", L:GetHeldCash(me) == 380000 and VM.db.ledger.D1.source == "BANK_MONEY_LOG")
deposit("D2", 380000, now + DAY)
L:ReconcileHeldDeposits()
check("later deposit of the exact amount is the payment", L:GetHeldCash(me) == 0 and VM.db.ledger.D2.source == "TRANSFER")

-- 4) No matching deposit: held by the officer as before
reset()
delivered("A", 380000, "MAIL"); deposit("D1", 380000, now - 5 * DAY); deposit("D2", 380000, now - DAY, "Raidboss Lead")
settle(); F:MarkDebtPaid("A")
check("deposit before the request or by someone else is not used", L:GetHeldCash(me) == 380000 and VM.db.ledger.D1.source == "BANK_MONEY_LOG" and VM.db.ledger.D2.source == "BANK_MONEY_LOG")

-- 7) Settled without a click when the deposit has exactly the owed amount
local function mine(id) VM.db.requests[id].fulfilledBy = me end
local function owedOf(id) M.advance(1); return F:GetOwedAmount(VM.db.requests[id]) end
reset()
delivered("A", 380000, "MAIL"); delivered("B", 160000, "MAIL"); mine("A"); mine("B"); deposit("D1", 540000, now - DAY); settle()
L:ReconcileHeldDeposits()
check("one deposit for everything owed settles both", owedOf("A") == 0 and owedOf("B") == 0 and VM.db.ledger.D1.chargedTotalPrice == 540000
    and VM.db.ledger.PAYD_A and VM.db.ledger.PAYD_B and L:GetHeldCash(me) == 0 and goldIn() == 540000)
L:ReconcileHeldDeposits()
check("not settled twice", goldIn() == 540000)
reset()
delivered("A", 380000, "MAIL"); delivered("B", 160000, "MAIL"); mine("A"); mine("B"); deposit("D1", 160000, now - DAY); settle()
L:ReconcileHeldDeposits()
check("exact deposit for one request settles that one", owedOf("A") == 380000 and owedOf("B") == 0)
L:DeleteTransaction("PAYD_B"); settle()
check("deleting the payment gives the deposit back as a donation", VM.db.ledger.D1.source == "BANK_MONEY_LOG" and L:GetTransactionValue(VM.db.ledger.D1) == 160000)
L:ReconcileHeldDeposits()
check("a deleted payment is not recorded again", owedOf("B") == 160000 and VM.db.ledger.PAYD_B.deleted == true)
reset()
delivered("A", 380000, "MAIL"); mine("A"); deposit("D1", 400000, now - DAY); settle()
L:ReconcileHeldDeposits()
check("another amount waits for Paid", owedOf("A") == 380000 and VM.db.ledger.D1.source == "BANK_MONEY_LOG")
reset()
delivered("A", 380000, "MAIL"); VM.db.requests.A.fulfilledBy = "Raidboss Lead"; deposit("D1", 380000, now - DAY); settle()
L:ReconcileHeldDeposits()
check("mail of another officer is left to them", owedOf("A") == 380000)
VM.db.requests.A.completedMethod = "TRADE"; settle()
L:ReconcileHeldDeposits()
check("unpaid trade of another officer is settled", owedOf("A") == 0)
reset()
delivered("A", 380000, "MAIL"); mine("A"); deposit("D1", 380000, now - DAY); VM.db.pendingCod = { X = { reqIds = { "A" } } }; settle()
L:ReconcileHeldDeposits()
check("Cash on Delivery under way is not touched", owedOf("A") == 380000)
VM.db.pendingCod = nil

-- 5) "Mango" left the guild and another Mango is still in it: the old payments stay with the one who deposited
reset()
for i = #M.roster, 1, -1 do if M.roster[i][1]:find("^Mango") then table.remove(M.roster, i) end end
table.insert(M.roster, { "Mango Plague", "Member", 3, 60, "Druid", "", "", "", false, 0, "DRUID" })
VM.db.rosterCache["Mango Tidecaller"] = nil; VM.db.rosterCache["Mango Plague"] = 3; VM:InvalidateNameIndex()
payment("P1", nil, 50000); payment("P2", nil, 50000)
VM.db.ledger.P1.officer, VM.db.ledger.P2.officer = "Mango", "Mango"
check("first word alone points to the other member", VM:CanonicalActor("Mango") == "Mango Plague")
VM.db.ledger.T1 = { id = "T1", type = "IN", source = "TRANSFER", player = "Mango Tidecaller", rawSender = "Mango Tidecaller", itemID = 0, itemLink = "GOLD",
    unitPriceAtTime = 100000, count = 1, chargedTotalPrice = 100000, timestamp = now, updatedAt = now }
check("deposited payments of a former officer are settled", next((L:GetPaymentCustody())) == nil)

-- 6) A former officer who really still holds gold: not in the Requests header, shown under Legacy in the Ledger
VM.db.ledger.T1.chargedTotalPrice = 40000
local function shownText(needle)
    for _, p in ipairs(_G["VaultManagerMainFrame"].panels) do
        local h = p.scroll and p.scroll.heldHeader
        if needle == "HELD" and h and h.IsShown and h:IsShown() == true then return true end
        for _, r in ipairs(p.scroll and p.scroll.rows or {}) do
            local t = r.nameText and r.nameText.GetText and r.nameText:GetText()
            if r:IsShown() == true and type(t) == "string" and t:find(needle, 1, true) then return true end
        end
    end
    return false
end
VM.UI:Toggle()
-- The mock returns a stub for unknown fields: clear the lazily created headers so the real ones are made
_G["VaultManagerMainFrame"].panels[2].scroll.heldHeader = false
_G["VaultManagerMainFrame"].panels[3].scroll.legacyHeader = false
VM.UI:SelectTab(2); M.advance(1); VM.UI:RefreshRequests()
check("former officer not in the held line", VM:IsLegacyMember("Mango Tidecaller") and not shownText("HELD"))
payment("P3", nil, 70000); VM.UI:RefreshRequests()
check("officer still in the guild is in the held line", shownText("HELD"))
VM.UI:SelectTab(3); M.advance(1)
local lh = _G["VaultManagerMainFrame"].panels[3].scroll.legacyHeader
if not shownText("Holds member payments") then lh:GetScript("OnClick")(lh); M.advance(1) end
check("held gold shown under Legacy in the Ledger", shownText("Holds member payments"))

-- 8) Deposited: an officer settles gold another officer is listed with
local function heldBy(n) local h = (L:GetPaymentCustody())[n]; return h and h.held or 0 end
reset()
payment("P1", nil, 50000); payment("P2", nil, 50000)
VM.db.ledger.P1.officer, VM.db.ledger.P2.officer = "Mango Plague", "Mango Plague"
deposit("M1", 50000, now + DAY, "Mango Tidecaller"); deposit("M2", 50000, now + 5 * DAY, "Mango Tidecaller")
local info = L:GetHeldSettlement("Mango Plague")
check("deposits of the same first name found", info.held == 100000 and info.depositor == "Mango Tidecaller" and #info.deposits == 2)
VM.UI:SelectTab(2); VM.UI:RefreshRequests()
local btn = _G["VaultManagerMainFrame"].panels[2].scroll.heldHeader.doneBtn
local asked
local realShow = StaticPopup_Show
StaticPopup_Show = function(which, a, b, data) asked = { which = which, a = a, b = b, data = data } end
btn:GetScript("OnClick")(btn)
StaticPopup_Show = realShow
check("button asks and names the deposit", asked and asked.which == "VAULTMANAGER_HELD_DEPOSITED" and asked.b:find("Mango Tidecaller", 1, true) ~= nil)
StaticPopupDialogs[asked.which].OnAccept({}, asked.data)
check("settled with these deposits, counted once", next((L:GetPaymentCustody())) == nil and goldIn() == 100000)
reset()
payment("P1", nil, 100000); VM.db.ledger.P1.officer = "Mango Plague"
M.sent = {}
L:SettleHeldPayments("Mango Plague")
local set
for _, tx in pairs(VM.db.ledger) do if L:IsHeldSettlement(tx) then set = tx end end
check("without a deposit: settled, balances unchanged", heldBy("Mango Plague") == 0 and set and L:GetTransactionValue(set) == 0 and goldIn() == 100000)
M.advance(10)
local wire
for _, m in ipairs(M.sent) do
    local msg = tostring(type(m) == "table" and (m.msg or m[2] or m.text) or m)
    if msg:find("^TX|GOLD_SETTLED") then wire = msg end
end
-- Another client that also has a real 10g deposit by that member: both entries stay
VM.db.ledger[set.id] = nil
deposit("R1", 100000, now, "Mango Plague")
M.fire("CHAT_MSG_ADDON", "VMGR_V1", wire, "GUILD", "Raidboss Lead"); M.advance(1)
check("synced as its own entry", wire and #wire <= 255 and VM.db.ledger[set.id] ~= nil and VM.db.ledger.R1.source == "BANK_MONEY_LOG" and heldBy("Mango Plague") == 0)
L:DeleteTransaction(set.id)
check("deleting the entry undoes it", heldBy("Mango Plague") == 100000)
M.dumpErrors("final")
