-- Withdrawals wait for the bank log of the session; a request already handled is not taken out again.
-- Task checks follow data changes (debounced) instead of a short timer.
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
local function printed(s) for _, p in ipairs(M.prints) do if p:find(s, 1, true) then return true end end return false end
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Ranking.lua", "Minimap.lua", "UI.lua" })
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(10)
local S, F = VM.BankScanner, VM.Fulfillment

M.bank.open = true
M.fire("GUILDBANKBAGSLOTS_CHANGED"); M.fire("GUILDBANKLOG_UPDATE")
check("bank session open", S:IsBankOpen())
check("log not read right after opening", not S:HasReadLogs())

VM.db.requests["W1"] = { id = "W1", status = "APPROVED", requester = "Mango Tidecaller", itemID = 19146, itemName = "Test Item", count = 1, tab = 1, createdAt = time(), updatedAt = time() }
M.prints = {}
F:PrepareRequest("W1")
check("withdraw waits for the bank log", printed("Reading the Guild Bank log first") and VM.db.requests["W1"].status == "APPROVED" and (VM.db.requests["W1"].preparedBy or "") == "")
-- Meanwhile the log shows another officer already took it out: completed from the log
VM.db.requests["W1"].status = "FULFILLED"
M.advance(5)
check("bank log read during the session", S:HasReadLogs())
check("already handled request is not withdrawn", printed("already handled") and VM.db.requests["W1"].status == "FULFILLED")

-- Log read: a new withdrawal starts right away (no waiting line)
VM.db.requests["W2"] = { id = "W2", status = "APPROVED", requester = "Mango Tidecaller", itemID = 19146, itemName = "Test Item", count = 1, tab = 1, createdAt = time(), updatedAt = time() }
M.prints = {}
F:PrepareRequest("W2")
check("no wait once the log is read", not printed("Reading the Guild Bank log first"))
M.advance(8)

-- Task check after a data change (debounced, one check for several changes)
local N = VM.Notices
local calls = 0
local orig = N.CheckTasks
N.CheckTasks = function(self) calls = calls + 1 return orig(self) end
M.advance(5); calls = 0
VM.UI:RefreshAll(); VM.UI:RefreshAll(); VM.UI:RefreshAll()
M.advance(4)
check("several refreshes give one task check", calls == 1)
N.CheckTasks = orig
M.dumpErrors("final")
