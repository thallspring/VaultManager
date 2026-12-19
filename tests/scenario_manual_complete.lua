-- A request delivered on another PC whose update never arrived: Approve + Complete closes it by hand,
-- an own payment already deposited becomes a transfer, and the original entries arriving later are not counted twice
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Ranking.lua", "Minimap.lua", "UI.lua" })
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(6)
local function recv(msg, sender) M.fire("CHAT_MSG_ADDON", "VMGR_V1", msg .. "|Test Guild", "GUILD", sender) end
VM.db.epochAt = 0
local me = VM:GetPlayerName()
local now = time()
VM.db.tabRules[1] = { mode = "PERCENT", percent = 50, updatedAt = 1 }

-- Own request, still PENDING here; paid earlier with a 9g deposit straight into the bank (log imported)
VM.db.requests["RQX"] = { id = "RQX", status = "PENDING", requester = me, itemID = 13494, itemName = "Recipe", count = 1, tab = 1,
    priceMode = "PERCENT", pricePercent = 50, priceAtRequest = 180000, quotedTotalPrice = 90000, createdAt = now - 8 * 86400, updatedAt = now - 8 * 86400 }
VM.db.ledger["DEP1"] = { id = "DEP1", type = "IN", source = "BANK_MONEY_LOG", player = me, rawSender = me, itemID = 0, itemLink = "GOLD", itemName = "Gold Deposit",
    count = 1, unitPriceAtTime = 90000, timestamp = now - 7 * 86400, updatedAt = now - 7 * 86400 }
VM.Ledger:InvalidateRequestIndex()

VM.Fulfillment:ApproveRequest("RQX")
check("approved", VM.db.requests["RQX"].status == "APPROVED")
VM.Fulfillment:CompleteManually("RQX", true)
local r = VM.db.requests["RQX"]
check("Complete on an approved request closes it", r.status == "FULFILLED" and r.completedMethod == "MANUAL")
local charge = VM.Ledger:FindRequestCharge("RQX")
check("request charge booked", charge ~= nil and charge.chargedTotalPrice == 90000)
check("nothing owed", VM.Fulfillment:GetOwedAmount(r) == 0)
check("earlier deposit becomes the transfer of that payment", VM.db.ledger["DEP1"].source == "TRANSFER" and VM.db.ledger["DEP1"].chargedTotalPrice == 90000)
check("no payment left held", (VM.Ledger:GetHeldCash(me) or 0) == 0)

-- The original charge and payment from the other PC arrive later under other ids
local function count(src)
    local n = 0
    for _, tx in pairs(VM.db.ledger) do if tx.fulfillmentId == "RQX" and tx.source == src and not tx.deleted then n = n + 1 end end
    return n
end
local myPay
for _, tx in pairs(VM.db.ledger) do if tx.fulfillmentId == "RQX" and tx.source == "PAYMENT" then myPay = tx end end
-- Simulate arrival through the same path Comms uses after storing a received entry
VM.db.ledger["OUT_AAA"] = { id = "OUT_AAA", type = "OUT", source = "REQUEST", fulfillmentId = "RQX", player = me, rawSender = me, itemID = 13494, count = 1,
    unitPriceAtTime = 180000, chargedTotalPrice = 90000, timestamp = now - 7 * 86400, updatedAt = now - 7 * 86400 }
VM.Ledger:ResolveRequestDuplicates("RQX")
VM.db.ledger["PAY_AAA"] = { id = "PAY_AAA", type = "IN", source = "PAYMENT", fulfillmentId = "RQX", player = me, rawSender = me, itemID = 0, itemLink = "GOLD",
    count = 1, unitPriceAtTime = 90000, officer = me, timestamp = now - 7 * 86400, updatedAt = now - 7 * 86400 }
VM.Ledger:ResolveRequestDuplicates("RQX")
check("one request charge kept", count("REQUEST") == 1 and VM.Ledger:FindRequestCharge("RQX") ~= nil)
check("one payment kept", count("PAYMENT") == 1)
check("still nothing owed", VM.Fulfillment:GetOwedAmount(r) == 0)
-- A real second partial payment is never dropped
VM.db.ledger["PAY_ZZZ"] = { id = "PAY_ZZZ", type = "IN", source = "PAYMENT", fulfillmentId = "RQX", player = me, rawSender = me, itemID = 0, itemLink = "GOLD",
    count = 1, unitPriceAtTime = 5000, officer = me, timestamp = now, updatedAt = now }
VM.Ledger:ResolveRequestDuplicates("RQX")
check("payment of another amount kept", not VM.db.ledger["PAY_ZZZ"].deleted)
M.dumpErrors("final")

VM.db.ledger["PAY_ZZZ"] = nil
-- Own request paid earlier with a larger deposit (16g at the old price), marked Paid now for 9g
VM.db.requests["RQY"] = { id = "RQY", status = "PENDING", requester = me, itemID = 13494, itemName = "Recipe", count = 1, tab = 1,
    priceMode = "PERCENT", pricePercent = 50, priceAtRequest = 180000, quotedTotalPrice = 90000, createdAt = now - 6 * 86400, updatedAt = now - 6 * 86400 }
VM.db.ledger["DEP2"] = { id = "DEP2", type = "IN", source = "BANK_MONEY_LOG", player = me, rawSender = me, itemID = 0, itemLink = "GOLD", itemName = "Gold Deposit",
    count = 1, unitPriceAtTime = 160000, timestamp = now - 5 * 86400, updatedAt = now - 5 * 86400 }
VM.Ledger:InvalidateRequestIndex()
VM.Fulfillment:ApproveRequest("RQY")
VM.Fulfillment:CompleteManually("RQY", true)
check("larger earlier deposit: 9g of it becomes the transfer", VM.db.ledger["DEP2"].source == "TRANSFER" and VM.db.ledger["DEP2"].chargedTotalPrice == 90000)
check("nothing held after the larger deposit", (VM.Ledger:GetHeldCash(me) or 0) == 0)

-- Already marked Paid with an older build (payment held, deposit untouched): the reconcile pass fixes it
VM.db.requests["RQZ"] = { id = "RQZ", status = "FULFILLED", requester = me, itemID = 13494, itemName = "Recipe", count = 1, tab = 1, completedMethod = "MANUAL",
    quotedTotalPrice = 90000, createdAt = now - 4 * 86400, updatedAt = now, completedAt = now }
VM.db.ledger["DEP3"] = { id = "DEP3", type = "IN", source = "BANK_MONEY_LOG", player = me, rawSender = me, itemID = 0, itemLink = "GOLD", itemName = "Gold Deposit",
    count = 1, unitPriceAtTime = 160000, timestamp = now - 3 * 86400, updatedAt = now - 3 * 86400 }
VM.db.ledger["PAYZ"] = { id = "PAYZ", type = "IN", source = "PAYMENT", fulfillmentId = "RQZ", player = me, rawSender = me, itemID = 0, itemLink = "GOLD",
    count = 1, unitPriceAtTime = 90000, officer = me, timestamp = now, updatedAt = now }
VM.Ledger:InvalidateRequestIndex()
check("payment held before the reconcile", (VM.Ledger:GetHeldCash(me) or 0) == 90000)
VM.Ledger:ReconcileHeldDeposits()
check("reconcile uses the deposit made after the own request", VM.db.ledger["DEP3"].source == "TRANSFER" and (VM.Ledger:GetHeldCash(me) or 0) == 0)
M.dumpErrors("final2")

-- Two finished copies of one delivery: one paid without a charge (16g, old price), one with the charge (9g)
VM.db.requests["TW1"] = { id = "TW1", status = "FULFILLED", requester = me, itemID = 13495, itemName = "Recipe B", count = 1, tab = 1, completedMethod = "BANK",
    priceMode = "PERCENT", quotedTotalPrice = 160000, createdAt = now - 8 * 86400, updatedAt = now, completedAt = now - 5 * 86400 }
VM.db.ledger["PAYTW1"] = { id = "PAYTW1", type = "IN", source = "PAYMENT", fulfillmentId = "TW1", player = me, rawSender = me, itemID = 0, itemLink = "GOLD",
    count = 1, unitPriceAtTime = 160000, officer = me, timestamp = now, updatedAt = now }
VM.db.requests["TW2"] = { id = "TW2", status = "FULFILLED", requester = me, itemID = 13495, itemName = "Recipe B", count = 1, tab = 1, completedMethod = "MANUAL",
    priceMode = "PERCENT", quotedTotalPrice = 90000, createdAt = now - 8 * 86400, updatedAt = now, completedAt = now }
VM.db.ledger["OUTTW2"] = { id = "OUTTW2", type = "OUT", source = "REQUEST", fulfillmentId = "TW2", player = me, rawSender = me, itemID = 13495, count = 1,
    unitPriceAtTime = 180000, chargedTotalPrice = 90000, timestamp = now, updatedAt = now }
VM.Ledger:InvalidateRequestIndex(); M.advance(1)
check("charged copy is paid by the payment of the uncharged copy", VM.Fulfillment:GetOwedAmount(VM.db.requests.TW2) == 0)
check("uncharged copy owes nothing", VM.Fulfillment:GetOwedAmount(VM.db.requests.TW1) == 0)
M.dumpErrors("twins")
