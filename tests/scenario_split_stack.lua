-- WoW Forever refuses to withdraw part of a stack: Withdraw splits inside the Guild Bank first and then
-- takes the new whole stack; without a free bank slot the row says why it is not withdrawn
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Ranking.lua", "Minimap.lua", "UI.lua" })
M.items[13458] = { name = "Greater Nature Protection Potion", link = "|cffffffff|Hitem:13458::::::::60:::::|h[Greater Nature Protection Potion]|h|r", stack = 20, type = "Consumable", sell = 1000 }
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(6)
M.bank.open = true
M.bank.noSplitWithdraw = true
M.bank.lockMoves = 0.5
M.bank.tabs[1][5] = { id = 13458, count = 20 }
M.fire("GUILDBANKBAGSLOTS_CHANGED"); M.advance(3)
local function recv(msg, sender) M.fire("CHAT_MSG_ADDON", "VMGR_V1", msg .. "|Test Guild", "GUILD", sender) end
local function inBags() local n = 0 for _, it in pairs(M.bags[0]) do if it.id == 13458 then n = n + it.count end end return n end
local function inBank() local n = 0 for _, it in pairs(M.bank.tabs[1]) do if it.id == 13458 then n = n + it.count end end return n end

recv("REQ|S1|Mango|13458|5|1|PENDING|1764299000|1764299000|||1|PERCENT|50|Greater Nature Protection Potion||0|0|1|0||||0|", "Mango")
VM.Fulfillment:ApproveRequest("S1")
VM.Fulfillment:PrepareRequest("S1"); M.advance(15)
check("5 of a stack of 20 withdrawn via a split inside the bank", inBags() == 5 and inBank() == 15)
check("request PREPARED", VM.db.requests.S1.status == "PREPARED")
local wd = 0
for _, e in ipairs(M.bank.log[1]) do if e.type == "withdraw" then wd = wd + 1; check("bank log shows exactly 5 withdrawn", e.count == 5) end end
check("one withdrawal in the bank log", wd == 1)

-- No free slot in the tab: fails with a clear reason, shown on the request row
for k in pairs(M.bags[0]) do M.bags[0][k] = nil end
for i = 1, 98 do M.bank.tabs[1][i] = { id = 13458, count = 20 } end
recv("REQ|S2|Mango|13458|5|1|PENDING|1764299001|1764299001|||1|PERCENT|50|Greater Nature Protection Potion||0|0|1|0||||0|", "Mango")
VM.Fulfillment:ApproveRequest("S2")
M.prints = {}
VM.Fulfillment:PrepareRequest("S2"); M.advance(10)
check("stays APPROVED without a free bank slot", VM.db.requests.S2.status == "APPROVED" and inBags() == 0)
local said = false
for _, p in ipairs(M.prints) do if tostring(p):find("free one slot", 1, true) then said = true end end
check("tells the officer to free a bank slot", said)
local f = VM.Fulfillment.withdrawFailures["S2"]
check("failure remembered for the request row", f ~= nil and tostring(f.reason):find("free one slot", 1, true) ~= nil)
VM.UI:RefreshAll(); M.advance(2)
M.dumpErrors("final")
