-- Guild price list: AH prices shared by members with an auction addon; newest wins, vendor last
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Ranking.lua", "Minimap.lua", "UI.lua" })
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(6)
local function recv(msg, sender) M.fire("CHAT_MSG_ADDON", "VMGR_V1", msg .. "|Test Guild", "GUILD", sender) end
local P = VM.Prices
local B = P.ToB36
local now = time()
local DAY = 86400
local RUNE = 14047

check("base 36 round trip", P.FromB36(B(1764300000)) == 1764300000 and P.FromB36(B(14047)) == 14047 and P.FromB36("x|y") == nil)

-- 1) No auction addon, nothing shared: vendor price, marked as such
check("no AH price known", VM:GetItemAHPrice(RUNE) == nil and not P:HasAHPrice(RUNE))
check("vendor price as last resort", VM:GetEffectiveLivePrice(RUNE, nil, 0) == 400)
check("tooltip says vendor price", (P:Describe(RUNE) or ""):find("vendor") ~= nil)

-- 2) A member with Auctionator shares a price
recv(string.format("PRICE|p|%s:%s:%s", B(RUNE), B(90000), B(now - DAY)), "Raidboss Lead")
check("shared AH price used instead of the vendor price", VM:GetEffectiveLivePrice(RUNE, nil, 0) == 90000 and P:HasAHPrice(RUNE))
check("tooltip names who shared it and its age", (P:Describe(RUNE) or ""):find("Raidboss") and (P:Describe(RUNE) or ""):find("1 day old"))
local rule = { mode = "PERCENT", percent = 50 }
check("member price follows the shared AH price (20x 9g at 50% = 90g)", VM:CalculateMemberTotalPrice(VM:GetEffectiveLivePrice(RUNE, nil, 0), 20, rule) == 900000)

-- 3) Older data never replaces newer data; future times are refused
recv(string.format("PRICE|p|%s:%s:%s", B(RUNE), B(10000), B(now - 5 * DAY)), "Mango Tidecaller")
check("older shared price ignored", VM:GetEffectiveLivePrice(RUNE, nil, 0) == 90000)
recv(string.format("PRICE|p|%s:%s:%s", B(RUNE), B(1), B(now + 3600)), "Mango Tidecaller")
check("price from the future ignored", VM:GetEffectiveLivePrice(RUNE, nil, 0) == 90000)
recv(string.format("PRICE|p|%s:%s:%s,bad,%s:0:%s", B(RUNE), B(95000), B(now - 3600), B(19146), B(now)), "Mango Tidecaller")
check("newer shared price wins, bad entries skipped", VM:GetEffectiveLivePrice(RUNE, nil, 0) == 95000 and P:GetShared(19146) == nil)

-- 4) Own auction addon: the newer of own and shared wins
local ah, age = { [RUNE] = 120000 }, { [RUNE] = 0 }
_G.Auctionator = { API = { v1 = {
    GetAuctionPriceByItemID = function(_, id) return ah[id] end,
    GetAuctionAgeByItemID = function(_, id) return age[id] end,
} } }
VM:InvalidatePriceCache()
check("own fresh scan beats an older shared price", VM:GetEffectiveLivePrice(RUNE, nil, 0) == 120000)
age[RUNE] = 5
VM:InvalidatePriceCache()
check("newer shared price beats an old own scan", VM:GetEffectiveLivePrice(RUNE, nil, 0) == 95000)

-- 5) Publishing: only prices that are new to the guild, once
age[RUNE] = 0
VM.db.inventory.tabs = { [1] = { name = "Tab 1", items = { [RUNE] = { itemID = RUNE, count = 20, name = "Runecloth" } } } }
M.sent = {}
P:Publish(); M.advance(3)
local pub
for _, m in ipairs(M.sent) do if m:find("^PRICE|p|") then pub = m end end
check("changed own price published", pub ~= nil and pub:find(B(RUNE) .. ":" .. B(120000) .. ":", 1, true) ~= nil)
M.sent = {}
P:Publish(); M.advance(3)
local again = false
for _, m in ipairs(M.sent) do if m:find("^PRICE|") then again = true end end
check("unchanged price not published again", not again)
ah[RUNE] = 122000
P:Publish(); M.advance(3)
for _, m in ipairs(M.sent) do if m:find("^PRICE|") then again = true end end
check("small change (under 5%) not published", not again)

-- 5b) Addons without a price age (TSM etc.): dated to the last auction house visit, never "now"
local savedAtr = _G.Auctionator
_G.Auctionator = nil
local tsm = { [RUNE] = 60000 }
_G.TSM_API = { GetCustomPriceValueFromItemString = function(_, s) return tsm[tonumber(s:match("i:(%d+)"))] end }
VM.db.lastAHSeen = nil
VM.db.sharedPrices[RUNE] = { p = 95000, at = now - 10 * 86400, by = "Mango Tidecaller" }
VM:InvalidatePriceCache()
local tp, tat, taddon = P:GetOwn(RUNE)
check("TSM price without an AH visit has no date", tp == 60000 and tat == 0 and taddon == "TSM")
check("dated shared price beats an undated TSM price", VM:GetEffectiveLivePrice(RUNE, nil, 0) == 95000)
M.sent = {}
P:Publish(); M.advance(3)
local tsmPub = false
for _, m in ipairs(M.sent) do if m:find("^PRICE|") then tsmPub = true end end
check("undated price is not shared", not tsmPub)
M.fire("AUCTION_HOUSE_CLOSED"); M.advance(25)
VM:InvalidatePriceCache()
local _, tat2 = P:GetOwn(RUNE)
check("after an AH visit the TSM price is dated to it", tat2 > now - 60)
check("then it beats the older shared price", VM:GetEffectiveLivePrice(RUNE, nil, 0) == 60000)
M.advance(80)   -- let the publish scheduled at login run before the next steps
_G.TSM_API = nil
_G.Auctionator = savedAtr
VM.db.sharedPrices[RUNE] = nil
VM:InvalidatePriceCache()

-- 6) Many items fit the 255-byte limit
local entries = {}
for i = 1, 60 do VM.db.sharedPrices[20000 + i] = { p = 123456789, at = now - i, by = "Thallock" } end
M.sent = {}
recv("HELLO|9|1|0|0|0|0|0|2.0.0||0|0", "Raidboss")
M.advance(12)
local answers, maxLen, ok = 0, 0, true
for _, m in ipairs(M.sent) do
    if m:find("^PRICE|r|") then answers = answers + 1; if #m > maxLen then maxLen = #m end end
end
check("HELLO with older price data gets the prices", answers >= 2)
check("price messages fit 255 bytes", maxLen > 0 and maxLen <= 255)
check("HELLO announces the newest price time", (function()
    VM.Comms:SendHello(); M.advance(2)
    for _, m in ipairs(M.sent) do if m:find("^HELLO|") then return m:find("|" .. P:GetMaxTs() .. "|%d+|%d+|%d+|Test Guild") ~= nil end end
end)())

-- 7) Another member already answered: no second answer
M.sent = {}
recv("HELLO|9|1|0|0|0|0|0|2.0.0||0|0", "Raidboss")
recv(string.format("PRICE|r|%s:%s:%s", B(RUNE), B(95000), B(now - 3600)), "Mango Tidecaller")
M.advance(12)
local dup = false
for _, m in ipairs(M.sent) do if m:find("^PRICE|r|") then dup = true end end
check("answer suppressed when a peer answered first", not dup)

-- 8) Old clients (no field 12) get no price answer
M.sent = {}
recv("HELLO|9|1|0|0|0|0|0|1.6.6||0", "Raidboss")
M.advance(12)
dup = false
for _, m in ipairs(M.sent) do if m:find("^PRICE|") then dup = true end end
check("no prices sent to clients without the price list", not dup)
M.dumpErrors("final")
