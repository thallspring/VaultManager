-- Member payments held by an officer whose name appears as first word only (trade) and in full
-- (bank log): transfers and deposits must settle the same holder
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
-- Two characters start with "Mango": the first word alone cannot be resolved through the roster
table.insert(M.roster, { "Mango Leafwhisper", "Member", 3, 60, "Druid", "", "", "", false, 0, "DRUID" })
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Ranking.lua", "Minimap.lua", "UI.lua" })
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(6)
local L = VM.Ledger
local t0 = time() - 20 * 86400
VM.db.ledger = {
    P1 = { id = "P1", type = "IN", source = "PAYMENT", player = "Raidboss Lead", officer = "Mango", unitPriceAtTime = 50000, count = 1, timestamp = t0 },
    P2 = { id = "P2", type = "IN", source = "PAYMENT", player = "Raidboss Lead", officer = "Mango", unitPriceAtTime = 50000, count = 1, timestamp = t0 + 60 },
    T1 = { id = "T1", type = "IN", source = "TRANSFER", player = "Mango Tidecaller", rawSender = "Mango Tidecaller", unitPriceAtTime = 50000, count = 1, chargedTotalPrice = 50000, timestamp = t0 + 3600 },
}
local holders = L:GetPaymentCustody()
local total, names = 0, {}
for who, h in pairs(holders) do total = total + h.held; table.insert(names, who) end
check("transfer under the full name settles the first-name payment (5g left, not 10g)", total == 50000 and #names == 1 and names[1] == "Mango Tidecaller")
-- A later bank log deposit by the full name becomes a transfer of the rest
VM.db.ledger.D1 = { id = "D1", type = "IN", source = "BANK_MONEY_LOG", player = "Mango Tidecaller", rawSender = "Mango Tidecaller", itemLink = "GOLD", unitPriceAtTime = 160000, count = 1, timestamp = t0 + 14 * 86400 }
L:ReconcileHeldDeposits()
holders = L:GetPaymentCustody()
total = 0
for _, h in pairs(holders) do total = total + h.held end
check("later deposit by the full name books the rest as a transfer", total == 0 and VM.db.ledger.D1.source == "TRANSFER" and VM.db.ledger.D1.chargedTotalPrice == 50000)
M.dumpErrors("final")
