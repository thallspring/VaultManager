-- Bank log lines whose character name has not loaded yet: wait for the name, name entries booked
-- without it, and remove older double bookings (one unattributed, one named)
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Needs.lua", "Ranking.lua", "Minimap.lua", "UI.lua", "NeedsUI.lua" })
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(6)
local cloth = M.items[14047].link
local function entries(actor, source)
    local n = 0
    for _, tx in pairs(VM.db.ledger) do
        if not tx.deleted and tx.source == source and VM:CanonicalActor(tx.player) == actor then n = n + 1 end
    end
    return n
end
local mango = VM:CanonicalActor("Mango")

-- 1) Name loads a few seconds after the bank opened: booked with the name, never unattributed
table.insert(M.bank.log[1], 1, { type = "deposit", name = nil, link = cloth, count = 5 })
table.insert(M.bank.moneylog, 1, { type = "deposit", name = nil, amount = 30000 })
M.bank.open = true; GuildBankFrame:Hide(); GuildBankFrame:Show(); M.advance(2)
check("unnamed lines wait for the name", entries("UNATTRIBUTED", "BANK_LOG") == 0 and entries("UNATTRIBUTED", "BANK_MONEY_LOG") == 0)
M.bank.log[1][1].name = "Mango"; M.bank.moneylog[1].name = "Mango"
M.advance(6)
check("item deposit booked with the loaded name", entries(mango, "BANK_LOG") == 1 and entries("UNATTRIBUTED", "BANK_LOG") == 0)
check("gold deposit booked with the loaded name", entries(mango, "BANK_MONEY_LOG") == 1 and entries("UNATTRIBUTED", "BANK_MONEY_LOG") == 0)

-- 2) A name that never loads: booked unattributed after a few re-scans
table.insert(M.bank.log[1], 1, { type = "deposit", name = nil, link = cloth, count = 3 })
VM.BankScanner:SchedulePostWithdrawScan(); M.advance(25)
check("name never loaded: booked unattributed", entries("UNATTRIBUTED", "BANK_LOG") == 1)

-- 3) A later scan sees the name: the unattributed entry gets it, nothing is booked twice
M.bank.log[1][1].name = "Mango"
VM.BankScanner:SetBankOpen(false, "test"); M.advance(1)
M.bank.open = true; GuildBankFrame:Hide(); GuildBankFrame:Show(); M.advance(8)
check("unattributed entry named from the log", entries("UNATTRIBUTED", "BANK_LOG") == 0 and entries(mango, "BANK_LOG") == 2)

-- 4) Double booking from an older build: the unattributed copy is removed
local ts = time() - 3600
VM.Ledger:RecordGoldDeposit("UNATTRIBUTED", 70000, "BANK_MONEY_LOG", "UNATTRIBUTED", "UNATTRIBUTED", ts)
VM.Ledger:RecordGoldDeposit(mango, 70000, "BANK_MONEY_LOG", mango, mango, ts + 1800)
VM.Ledger:MergeUnattributedDuplicates()
local named70 = 0
for _, tx in pairs(VM.db.ledger) do
    if not tx.deleted and tx.source == "BANK_MONEY_LOG" and (tx.unitPriceAtTime or 0) * (tx.count or 1) == 70000 then named70 = named70 + 1 end
end
check("double booking: one entry left", named70 == 1 and entries("UNATTRIBUTED", "BANK_MONEY_LOG") == 0)
-- 5) The named copy was booked as a transfer of held payments: still a double booking
local ts2 = time() - 7200
VM.Ledger:RecordGoldDeposit("UNATTRIBUTED", 80000, "BANK_MONEY_LOG", "UNATTRIBUTED", "UNATTRIBUTED", ts2 + 720)
VM.Ledger:RecordTransferDeposit(mango, 80000, 10000, ts2)
VM.Ledger:MergeUnattributedDuplicates()
check("transfer copy: unattributed duplicate removed", entries("UNATTRIBUTED", "BANK_MONEY_LOG") == 0 and entries(mango, "TRANSFER") == 1)
M.dumpErrors()
