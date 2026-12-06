-- A smaller vault from an older build (scanned away from the bank or before all item data loaded) must
-- not replace a complete vault, and a scan with missing item data is never published
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
local VM = M.load(arg[1], { "Core.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Needs.lua", "Ranking.lua", "Minimap.lua", "UI.lua", "NeedsUI.lua" })
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(6)
local function recv(msg, sender) M.fire("CHAT_MSG_ADDON", "VMGR_V1", msg .. "|Test Guild", "GUILD", sender) end
local function countItems() local n = 0 for _, t in pairs(VM.db.inventory.tabs or {}) do for _ in pairs(t.items or {}) do n = n + 1 end end return n end
local function sent(prefix) for _, m in ipairs(M.sent) do if m:find("^" .. prefix) then return m end end end

-- 1) Complete scan at the bank: published with the window marker
M.sent = {}
M.bank.open = true; GuildBankFrame:Hide(); GuildBankFrame:Show(); M.advance(6)
local meta = sent("INV_META")
check("complete scan published with marker", countItems() == 2 and meta and meta:find("^INV_META|%d+|[^|]*|%d+|%d+|1|"))
VM.BankScanner:SetBankOpen(false, "test"); GuildBankFrame:Hide(); M.advance(1)
local good = VM.db.inventory.lastScan
M.epoch = M.epoch + 3600   -- peers' snapshots below are newer, not in the future

-- 2) Newer snapshot without marker (older build), relayed by another member: ignored
recv(string.format("INV_META|%d|Otto|100|1", good + 100), "Kaiju Noy")
recv(string.format("INV_TAB|%d|1|Tab 1|icon|1", good + 100), "Kaiju Noy")
recv(string.format("INV_ITEM|%d|1|19146|1|Devout Belt||icon|5000||", good + 100), "Kaiju Noy")
check("unmarked smaller snapshot ignored", VM.db.inventory.lastScan == good and countItems() == 2)
check("refused snapshot remembered", VM.db.inventory.rejectedScan == good + 100)

-- 3) The relaying member says HELLO: no sync request for the refused snapshot, and our HELLO reports it
VM.Comms.peerHasNewerData = false
recv(string.format("HELLO|9|1|%d|0|0|0|0|1.6.2||0", good + 100), "Kaiju Noy")
check("no sync request for the refused snapshot", not VM.Comms.peerHasNewerData)

-- 4) Unmarked delta on our snapshot: ignored
recv(string.format("INV_DELTA|%d|%d|Otto|100|1|14047|0||||||", good, good + 200), "Kaiju Noy")
check("unmarked delta ignored", VM.db.inventory.lastScan == good and countItems() == 2)

-- 5) A complete scan from a 1.6.3 member: accepted
recv(string.format("INV_META|%d|Mango|100|1|1", good + 300), "Mango Tidecaller")
recv(string.format("INV_TAB|%d|1|Tab 1|icon|1", good + 300), "Mango Tidecaller")
recv(string.format("INV_ITEM|%d|1|19146|1|Devout Belt||icon|5000||", good + 300), "Mango Tidecaller")
check("marked snapshot accepted", VM.db.inventory.lastScan == good + 300 and countItems() == 1 and VM.db.inventory.windowScan == true)

-- 6) Without any vault data an unmarked snapshot is better than nothing
VM.db.inventory = { lastScan = 0, scannedBy = "", gold = 0, tabs = {} }
recv(string.format("INV_META|%d|Otto|100|1", good + 400), "Kaiju Noy")
recv(string.format("INV_ITEM|%d|1|19146|1|Devout Belt||icon|5000||", good + 400), "Kaiju Noy")
check("empty vault takes an unmarked snapshot", VM.db.inventory.lastScan == good + 400 and countItems() == 1 and not VM.db.inventory.windowScan)

-- 7) At the bank, a slot whose item data never loads: nothing is published or replaced
M.items[20000] = { name = "Slow Item", link = nil, stack = 1, sell = 1 }
M.bank.tabs[1][4] = { id = 20000, count = 1 }
local before = VM.db.inventory.lastScan
M.sent = {}
M.bank.open = true; GuildBankFrame:Hide(); GuildBankFrame:Show(); M.advance(15)
check("scan with missing item data not published", not sent("INV_META") and not sent("INV_DELTA") and VM.db.inventory.lastScan == before)
M.dumpErrors()
