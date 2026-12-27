-- Items put back into the Guild Bank are booked and paired with their withdrawal, also when an older deposit
-- of the same item and count by the same character has already left the 25-line bank log
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Ranking.lua", "Minimap.lua", "UI.lua" })
-- Log lines with an age in whole hours
GetGuildBankTransaction = function(t, i)
    local e = M.bank.log[t][i]
    local age = e.at and math.floor((time() - e.at) / 3600) or 0
    return e.type, e.name, e.link, e.count, 1, 1, 0, 0, math.floor(age / 24), age % 24
end
M.items[20725] = { name = "Nexus Crystal", link = "|cffa335ee|Hitem:20725::::::::60:::::|h[Nexus Crystal]|h|r", stack = 20, type = "Trade Goods", sell = 0 }
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(6)
VM.db.epochAt = 0
M.bank.open = true
local link, me, now = M.items[20725].link, VM:CanonicalActor(VM:GetPlayerName()), time()
local function line(kind, at, count, item) table.insert(M.bank.log[1], 1, { type = kind, name = me, link = item or link, count = count or 3, at = at }) end
local function scan() VM.BankScanner:SchedulePostWithdrawScan(); M.advance(4) end
local function crystals()
    local r = { IN = 0, OUT = 0, open = 0 }
    for _, tx in pairs(VM.db.ledger) do
        if tx.itemID == 20725 and not tx.deleted then
            r[tx.type] = r[tx.type] + 1
            if not tx.voided then r.open = r.open + 1 end
        end
    end
    return r
end

-- 1) Deposited 3 crystals two days ago; that line has left the log since (oldest line is one day old)
M.bank.log[1] = {}
VM.db.ledger = { OLD = { id = "OLD", type = "IN", source = "BANK_LOG", player = me, rawSender = me, itemID = 20725, itemLink = link, itemName = "Nexus Crystal",
    count = 3, unitPriceAtTime = 400000, tab = 1, timestamp = now - 48 * 3600, updatedAt = now - 48 * 3600 } }
line("withdraw", now - 24 * 3600, 20, M.items[14047].link)
line("withdraw", now - 60); scan()
local c = crystals()
check("withdrawal booked", c.OUT == 1 and c.IN == 1)
line("deposit", now - 30); scan()
c = crystals()
check("crystals put back are booked", c.IN == 2)
check("and paired with the withdrawal: only the old deposit counts", c.open == 1 and not VM.db.ledger.OLD.voided)
scan(); M.advance(7200); scan()
c = crystals()
check("nothing booked twice later", c.IN == 2 and c.OUT == 1)

-- 2) The older line is still in the log: counted once as before
VM.db.ledger, M.bank.log[1] = {}, {}
now = time()
line("deposit", now - 48 * 3600); scan(); M.advance(5400); scan()
check("old line in the log booked once", crystals().IN == 1)
line("withdraw", time() - 60); line("deposit", time() - 30); scan(); scan()
c = crystals()
check("take and put back nets to 0", c.IN == 2 and c.OUT == 1 and c.open == 1)

-- 3) Request withdrawn, cancelled with the crystals in the bags, put back afterwards
VM.db.ledger, M.bank.log[1] = {}, {}
VM.db.requests = { R = { id = "R", requester = "Mango Tidecaller", itemID = 20725, itemLink = link, itemName = "Nexus Crystal", count = 3, tab = 1,
    status = "PREPARED", preparedBy = me, preparedAt = time(), createdAt = time() - 7200, updatedAt = time(), quotedTotalPrice = 700000, priceMode = "PERCENT", pricePercent = 50 } }
line("withdraw", time() - 60); scan()
check("withdrawal for the request is not charged to the officer", crystals().OUT == 0)
VM.Fulfillment:RejectRequest("R"); scan()
check("cancelled: charged to the officer", crystals().OUT == 1 and crystals().open == 1)
line("deposit", time() - 10); scan()
check("put back: 0g again", crystals().IN == 1 and crystals().open == 0)
M.dumpErrors("final")
