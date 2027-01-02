-- Gold a member pays in a trade is held in full: what the officer deposited too much earlier is not taken
-- off it, and deposits made before the payment never become its transfer
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Ranking.lua", "Minimap.lua", "UI.lua" })
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(6)
local L = VM.Ledger
local me = VM:CanonicalActor(VM:GetPlayerName())
local member = "Raidboss Lead"
local since = 1798761600 -- same date as in Ledger.lua
local t0 = since + 86400
local function Pay(id, amount, at, payer) return { id = id, type = "IN", source = "PAYMENT", player = payer or member, officer = me, unitPriceAtTime = amount, count = 1, timestamp = at } end
local function Dep(id, amount, at, part) return { id = id, type = "IN", source = part and "TRANSFER" or "BANK_MONEY_LOG", player = me, rawSender = me, itemID = 0, itemLink = "GOLD", unitPriceAtTime = amount, count = 1, chargedTotalPrice = part, timestamp = at } end
local function Set(...) VM.db.ledger = {}; for _, tx in ipairs({...}) do VM.db.ledger[tx.id] = tx end; L:InvalidateRequestIndex() end
check("payer is another member than the officer", VM:GetMainFor(member) ~= VM:GetMainFor(me))

-- The reported case: 6g 26s 80c deposited too much earlier, then 101g in a trade
Set(Dep("T0", 62680, t0 - 5 * 86400, 62680), Pay("P1", 1010000, t0))
check("101g paid in a trade: 101g to deposit", L:GetHeldCash(me) == 1010000)
local _, _, rest = L:GetPaymentCustody()
check("the earlier surplus is reported for /vm diag", rest[me] and rest[me].deposits == 62680)
VM.db.ledger.T1 = Dep("T1", 1010000, t0 + 7200, 1010000)
check("deposited after the payment: nothing held", L:GetHeldCash(me) == 0)

-- Deposits before and after the payment that are not booked as transfers yet
Set(Pay("P0", 100000, t0), Dep("D1", 300000, t0 + 2 * 3600), Pay("P1", 200000, t0 + 86400))
check("a deposit made before the second payment can only contain the first", L:GetHeldCash(me, t0 + 2 * 3600) == 100000)
L:ReconcileHeldDeposits()
check("the deposit becomes the transfer of the first payment only", VM.db.ledger.D1.source == "TRANSFER" and VM.db.ledger.D1.chargedTotalPrice == 100000)
check("the second payment is still held", L:GetHeldCash(me) == 200000)
VM.db.ledger.D2 = Dep("D2", 200000, t0 + 2 * 86400)
L:ReconcileHeldDeposits()
check("the next deposit settles it", L:GetHeldCash(me) == 0 and VM.db.ledger.D2.chargedTotalPrice == 200000)

-- The bank log only gives whole hours
Set(Pay("P1", 1010000, t0), Dep("T1", 1010000, t0 - 1800, 1010000))
check("a deposit dated slightly before the payment still counts", L:GetHeldCash(me) == 0)
-- Own request: deposited first, marked Paid later
Set(Dep("T1", 50000, t0 - 86400, 50000), Pay("P1", 50000, t0, me))
check("own payment deposited before it was marked Paid: nothing held", L:GetHeldCash(me) == 0)
-- Settled history before the date stays settled
Set(Dep("T1", 50000, since - 9 * 86400, 50000), Pay("P1", 50000, since - 5 * 86400))
check("older payments keep the earlier rule", L:GetHeldCash(me) == 0)
-- A refund is paid out of the officer's own hands
Set(Pay("P1", 50000, t0), Dep("T1", 50000, t0 + 7200, 50000),
    { id = "R1", type = "OUT", source = "REFUND", player = member, officer = me, unitPriceAtTime = 50000, count = 1, timestamp = t0 + 86400 },
    Pay("P2", 80000, t0 + 2 * 86400))
check("a refund still comes off later payments", L:GetHeldCash(me) == 30000)
M.dumpErrors("final")
