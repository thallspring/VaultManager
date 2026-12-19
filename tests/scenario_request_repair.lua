-- Requests already delivered according to the Ledger are closed; PC clock differences never reopen
-- a finished request or keep an open copy over a finished one
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Ranking.lua", "Minimap.lua", "UI.lua" })
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(6)
local function recv(msg, sender) M.fire("CHAT_MSG_ADDON", "VMGR_V1", msg .. "|Test Guild", "GUILD", sender) end
VM.db.epochAt = 0

-- 1) Open request, but the Ledger has its delivery (synced charge): closed by the next task check
local now = time()
VM.db.requests["RQ1"] = { id = "RQ1", status = "PENDING", requester = "Thallock Dotcom", itemID = 13494, itemName = "Recipe", count = 1, tab = 1, createdAt = now - 8 * 86400, updatedAt = now - 8 * 86400 }
VM.db.ledger["OUTRQ1"] = { id = "OUTRQ1", type = "OUT", source = "REQUEST", fulfillmentId = "RQ1", player = "Thallock Dotcom", rawSender = "Thallock Dotcom", itemID = 13494, count = 1, unitPriceAtTime = 179700, chargedTotalPrice = 90000, timestamp = now - 7 * 86400, updatedAt = now - 7 * 86400 }
VM.Ledger:InvalidateRequestIndex()
M.sent = {}
VM.Notices:CheckTasks(); M.advance(3)
local r = VM.db.requests["RQ1"]
check("request with a booked delivery becomes FULFILLED", r.status == "FULFILLED" and r.completedMethod == "BANK" and r.fulfilledBy == "Thallock Dotcom")
local told = false
for _, s in ipairs(M.sent) do if s:find("^REQ|RQ1|") then told = true end end
check("officer tells the guild", told)
check("no request task left", #VM.Notices:GetTasks().mine == 0)

VM.IsOfficerName = function(self, n) return n ~= nil and n:find("Raidboss") ~= nil end
-- 2) Finished request: an open copy with a newer time (other PC clock ahead) does not reopen it
local fmt = "REQ|%s|Mango|14047|20|1|%s|%d|%d|||400|PERCENT|50|Runecloth||0|0|10000|0||||0|"
VM.db.requests["RQ2"] = { id = "RQ2", status = "FULFILLED", requester = "Mango Tidecaller", itemID = 14047, itemName = "Runecloth", count = 20, tab = 1, createdAt = now - 100, updatedAt = now - 50, completedMethod = "TRADE" }
recv(string.format(fmt, "RQ2", "APPROVED", now - 100, now + 3600), "Raidboss Lead")
check("open copy does not reopen a finished request", VM.db.requests["RQ2"].status == "FULFILLED")
-- A normal newer update still applies (sanity: officer sender accepted)
VM.db.requests["RQ4"] = { id = "RQ4", status = "PENDING", requester = "Mango Tidecaller", itemID = 14047, itemName = "Runecloth", count = 20, tab = 1, createdAt = now - 100, updatedAt = now - 100 }
recv(string.format(fmt, "RQ4", "APPROVED", now - 100, now - 5), "Raidboss Lead")
check("normal newer update applies", VM.db.requests["RQ4"].status == "APPROVED")

-- 3) Open request with a time in the future (created on a PC clock ahead): a finished copy still wins
VM.db.requests["RQ3"] = { id = "RQ3", status = "PENDING", requester = "Mango Tidecaller", itemID = 14047, itemName = "Runecloth", count = 20, tab = 1, createdAt = now + 7200, updatedAt = now + 7200 }
recv(string.format(fmt, "RQ3", "REJECTED", now + 7200, now - 10), "Raidboss Lead")
check("finished copy replaces an open one with a newer-looking time", VM.db.requests["RQ3"].status == "REJECTED" and VM.db.requests["RQ3"].updatedAt > now + 7200)

-- 4) A PC that was offline asks about its open requests; an officer with the finished copy answers
VM.db.requests["RQ5"] = { id = "RQ5", status = "PENDING", requester = "Thallock Dotcom", itemID = 13494, itemName = "Recipe", count = 1, tab = 1, createdAt = now - 8 * 86400, updatedAt = now - 8 * 86400 }
M.sent = {}
VM.Comms.lastReqChkAt = nil
VM.Comms:CheckOpenRequests(); M.advance(3)
local asked
for _, m in ipairs(M.sent) do if m:find("^REQCHK|") and m:find("RQ5", 1, true) then asked = m end end
check("open requests are asked about", asked ~= nil and #asked <= 255)
-- Answer side: this client has RQ1 finished with its charge
M.sent = {}
recv("REQCHK|RQ1,UNKNOWN", "Mango Tidecaller")
M.advance(8)
local gotReq, gotTx = false, false
for _, m in ipairs(M.sent) do
    if m:find("^REQ|RQ1|") then gotReq = true end
    if m:find("^TX|OUTRQ1|") then gotTx = true end
end
check("officer answers with the finished request and its Ledger entry", gotReq and gotTx)
M.sent = {}
recv("REQCHK|RQ1", "Mango Tidecaller"); M.advance(8)
local again = false
for _, m in ipairs(M.sent) do if m:find("^REQ|RQ1|") then again = true end end
check("no second answer right after the first", not again)
M.dumpErrors("final")
