local ADDON_NAME, VM = ...
VM.Prices = {}
local Prices = VM.Prices

-- Guild price list: members with an auction addon (Auctionator, TSM, ...) share the AH prices of
-- the items the guild deals in, with the date of the price. Every client uses the newest AH price
-- known in the guild (its own addon or a shared one); the vendor price is only a last resort.
--   db.sharedPrices[itemID] = { p = copper, at = unix time of the AH data, by = member }
-- Message: PRICE|<mode>|<id>:<price>:<at>,...  (numbers in base 36; mode p = publish, r = answer)

local DAY = 86400
local CHANGE_SHARE = 0.05          -- publish when the price moved at least 5%...
local REFRESH_AGE = 3 * DAY        -- ...or our data is at least 3 days newer
local LEDGER_DAYS = 90             -- items from the Ledger of the last 90 days are covered too
local ANSWER_SUPPRESS = 20         -- seconds: another member already answered a HELLO
local MAX_ANSWER_ENTRIES = 600

local B36 = "0123456789abcdefghijklmnopqrstuvwxyz"
local function ToB36(n)
    n = math.floor(tonumber(n) or 0)
    if n <= 0 then return "0" end
    local s = ""
    while n > 0 do
        local d = n % 36
        s = B36:sub(d + 1, d + 1) .. s
        n = math.floor(n / 36)
    end
    return s
end
local function FromB36(s)
    if type(s) ~= "string" or s == "" or s:find("[^0-9a-z]") then return nil end
    return tonumber(s, 36)
end
Prices.ToB36, Prices.FromB36 = ToB36, FromB36

local function Now() return (GetServerTime and GetServerTime()) or time() end

local function Store()
    if not VM.db then return {} end
    VM.db.sharedPrices = VM.db.sharedPrices or {}
    return VM.db.sharedPrices
end

-- Own auction addon: price, time of its data and addon name. Only Auctionator reports the age of
-- a price; for other addons (or Auctionator without age data) the price is dated to this account's
-- last visit at the auction house (0 = never seen), never "now", so a stale price cannot win as the
-- newest one in the guild.
function Prices:GetOwn(itemID, itemLink)
    local id = tonumber(itemID)
    if not id or id <= 0 or not VM.LookupOwnAHPrice then return nil end
    local price, addon = VM.LookupOwnAHPrice(id, itemLink)
    if not price or price <= 0 then return nil end
    local at
    if addon == "Auctionator" and Auctionator and Auctionator.API and Auctionator.API.v1 and Auctionator.API.v1.GetAuctionAgeByItemID then
        local ok, days = pcall(Auctionator.API.v1.GetAuctionAgeByItemID, ADDON_NAME, id)
        if ok and tonumber(days) then at = Now() - math.floor(tonumber(days)) * DAY end
    end
    if not at then at = math.min(Now(), tonumber(VM.db and VM.db.lastAHSeen) or 0) end
    return price, at, addon
end

function Prices:GetShared(itemID)
    local id = tonumber(itemID)
    local e = id and Store()[id]
    if type(e) == "table" and tonumber(e.p) and e.p > 0 then return e end
    return nil
end

-- Newest AH price known in the guild: price, time of the data, source ("own"/"shared"), member
function Prices:GetBest(itemID, itemLink)
    local own, ownAt = self:GetOwn(itemID, itemLink)
    local s = self:GetShared(itemID)
    if s and (not own or (tonumber(s.at) or 0) > ownAt) then
        return s.p, tonumber(s.at) or 0, "shared", s.by
    end
    if own then return own, ownAt, "own", VM:GetPlayerName() end
    return nil
end

local function AgeText(at)
    if (tonumber(at) or 0) <= 0 then return "age unknown" end
    local days = math.floor((Now() - (tonumber(at) or 0)) / DAY)
    if days <= 0 then return "today" end
    if days == 1 then return "1 day old" end
    return days .. " days old"
end

-- One line for tooltips: where the price comes from
function Prices:Describe(itemID, itemLink)
    local id = tonumber(itemID)
    if not id or id <= 0 then return nil end
    local p, at, src, by = self:GetBest(id, itemLink)
    if p then
        if src == "own" then return string.format("AH price %s: your auction addon, %s", VM:FormatMoneyPlain(p), AgeText(at)) end
        local line = string.format("AH price %s: shared by %s, %s", VM:FormatMoneyPlain(p), VM:NormalizeName(by or "?"), AgeText(at))
        -- Own addon has another (older) price: show it too, so a difference is visible
        local own, ownAt = self:GetOwn(id, itemLink)
        if own and own ~= p then
            line = line .. string.format("\nYour auction addon: %s, %s", VM:FormatMoneyPlain(own), AgeText(ownAt))
        end
        return line
    end
    if VM.GetItemVendorPrice and VM:GetItemVendorPrice(id) then
        return "|cffff8844No AH price in the guild: vendor price used|r"
    end
    return nil
end

-- /vm price <item>: every price known for an item and which one is used
function Prices:Explain(itemID, itemLink)
    local id = tonumber(itemID)
    if not id or id <= 0 then return { "Usage: /vm price <item link or item ID>" } end
    local lines = { string.format("Prices for item %d:", id) }
    local own, ownAt, addon = self:GetOwn(id, itemLink)
    lines[#lines + 1] = own and string.format("  Your auction addon (%s): %s, %s", tostring(addon or "?"), VM:FormatMoneyPlain(own),
        (ownAt > 0) and AgeText(ownAt) or "age unknown (visit the auction house)") or "  Your auction addon: none"
    local s = self:GetShared(id)
    lines[#lines + 1] = s and string.format("  Shared: %s by %s, %s", VM:FormatMoneyPlain(s.p), VM:NormalizeName(s.by or "?"), AgeText(s.at))
        or "  Shared: none"
    local p, _, src = self:GetBest(id, itemLink)
    if p then
        lines[#lines + 1] = string.format("  Used: %s (%s, the newest wins)", VM:FormatMoneyPlain(p), src == "own" and "your addon" or "shared")
    else
        local v = VM.GetItemVendorPrice and VM:GetItemVendorPrice(id)
        lines[#lines + 1] = "  Used: " .. (v and (VM:FormatMoneyPlain(v) .. " (vendor price)") or "none")
    end
    return lines
end

-- Cached through VM:GetItemAHPrice (vault rows ask this on every refresh)
function Prices:HasAHPrice(itemID, itemLink)
    local id = tonumber(itemID)
    return id ~= nil and id > 0 and VM:GetItemAHPrice(id, itemLink) ~= nil
end

function Prices:GetMaxTs()
    local maxAt = 0
    for _, e in pairs(Store()) do
        local at = type(e) == "table" and tonumber(e.at) or 0
        if at > maxAt then maxAt = at end
    end
    return maxAt
end

-- Items the guild deals in: vault, requests and the recent Ledger
function Prices:CollectItemIDs()
    local ids = {}
    local db = VM.db or {}
    for _, tab in pairs((db.inventory and db.inventory.tabs) or {}) do
        for _, item in pairs((type(tab) == "table" and tab.items) or {}) do
            local id = tonumber(item.itemID)
            if id and id > 0 then ids[id] = item.itemLink or item.link or true end
        end
    end
    for _, req in pairs(db.requests or {}) do
        local id = tonumber(req.itemID)
        if id and id > 0 and not req.isGoldRequest then ids[id] = ids[id] or req.itemLink or true end
    end
    local cutoff = Now() - LEDGER_DAYS * DAY
    for _, tx in pairs(db.ledger or {}) do
        local id = tonumber(tx.itemID)
        if id and id > 0 and not tx.deleted and (tonumber(tx.timestamp) or 0) >= cutoff then
            ids[id] = ids[id] or true
        end
    end
    return ids
end

local function MaxPayload()
    local guild = (GetGuildInfo and GetGuildInfo("player")) or ""
    return math.max(100, 254 - 1 - #guild)
end

-- Sends entries { id, p, at } in as few PRICE messages as fit
local function SendEntries(mode, entries)
    if not VM.Comms or #entries == 0 then return 0 end
    local limit = MaxPayload()
    local head = "PRICE|" .. mode .. "|"
    local parts, len, sent = {}, #head, 0
    local function Flush()
        if #parts > 0 then
            VM.Comms:SendRaw(head .. table.concat(parts, ","))
            sent = sent + 1
            parts, len = {}, #head
        end
    end
    for _, e in ipairs(entries) do
        local s = ToB36(e.id) .. ":" .. ToB36(e.p) .. ":" .. ToB36(e.at)
        if len + #s + 1 > limit then Flush() end
        table.insert(parts, s)
        len = len + #s + 1
    end
    Flush()
    return sent
end

-- Publish our own AH prices that are new to the guild (changed or clearly newer)
function Prices:Publish()
    if not VM.db or VM.isUnguilded or not (VM.HasPriceAddon and VM:HasPriceAddon()) then return 0 end
    local store = Store()
    local me = VM:GetPlayerName()
    local entries = {}
    for id, link in pairs(self:CollectItemIDs()) do
        local p, at = self:GetOwn(id, type(link) == "string" and link or nil)
        -- A price without any known date is used locally but never shared
        if p and at > 0 then
            local s = store[id]
            local sAt = s and tonumber(s.at) or 0
            local send = false
            if not s then
                send = true
            elseif at > sAt then
                local diff = math.abs(p - (tonumber(s.p) or 0)) / math.max(1, tonumber(s.p) or 1)
                send = diff >= CHANGE_SHARE or (at - sAt) >= REFRESH_AGE
            end
            if send then
                store[id] = { p = p, at = at, by = me }
                table.insert(entries, { id = id, p = p, at = at })
            end
        end
    end
    table.sort(entries, function(a, b) return a.id < b.id end)
    if #entries > 0 then
        if VM.InvalidatePriceCache then VM:InvalidatePriceCache() end
        VM:LogDebug(string.format("Prices: publishing %d AH price(s)", #entries))
    end
    return SendEntries("p", entries)
end

function Prices:SchedulePublish(delay)
    if self.publishPending then return end
    self.publishPending = true
    local function Run()
        Prices.publishPending = nil
        Prices:Publish()
    end
    if C_Timer and C_Timer.After then C_Timer.After(delay or 10, Run) else Run() end
end

-- A peer's HELLO showed older price data: answer with the newer entries, unless another member does
function Prices:OnPeerHello(peerTs)
    peerTs = tonumber(peerTs) or 0
    if self:GetMaxTs() <= peerTs then return end
    if self.answerSince then
        self.answerSince = math.min(self.answerSince, peerTs)
        return
    end
    self.answerSince = peerTs
    local delay = 2 + math.random() * 6
    local function Run()
        local since = Prices.answerSince or 0
        Prices.answerSince = nil
        local nowGT = GetTime and GetTime() or 0
        if Prices.lastAnswerSeenAt and (nowGT - Prices.lastAnswerSeenAt) < ANSWER_SUPPRESS then return end
        local entries = {}
        for id, e in pairs(Store()) do
            if type(e) == "table" and (tonumber(e.at) or 0) > since and tonumber(e.p) then
                table.insert(entries, { id = tonumber(id), p = e.p, at = e.at })
            end
        end
        table.sort(entries, function(a, b) return a.at > b.at end)
        while #entries > MAX_ANSWER_ENTRIES do table.remove(entries) end
        SendEntries("r", entries)
    end
    if C_Timer and C_Timer.After then C_Timer.After(delay, Run) else Run() end
end

-- Incoming PRICE message; returns true when something changed
function Prices:OnMessage(parts, sender)
    local mode = parts[2]
    if mode == "r" then self.lastAnswerSeenAt = GetTime and GetTime() or 0 end
    local store = Store()
    local now = Now()
    local changed = false
    for entry in tostring(parts[3] or ""):gmatch("[^,]+") do
        local a, b, c = entry:match("^([0-9a-z]+):([0-9a-z]+):([0-9a-z]+)$")
        local id, p, at = FromB36(a), FromB36(b), FromB36(c)
        if id and p and at and id > 0 and p > 0 and p < 1e11 and at <= now + 300 then
            local s = store[id]
            if not s or at > (tonumber(s.at) or 0) then
                store[id] = { p = p, at = at, by = sender }
                changed = true
            end
        end
    end
    if changed and VM.InvalidatePriceCache then VM:InvalidatePriceCache() end
    return changed
end

-- Publish after login and after the auction house closed (new scan data)
local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
pcall(f.RegisterEvent, f, "AUCTION_HOUSE_SHOW")
pcall(f.RegisterEvent, f, "AUCTION_HOUSE_CLOSED")
f:SetScript("OnEvent", function(_, event)
    if event == "AUCTION_HOUSE_SHOW" or event == "AUCTION_HOUSE_CLOSED" then
        -- Date for prices of addons that do not report their age (they scan at the auction house)
        if VM.db then VM.db.lastAHSeen = Now() end
    end
    if event == "AUCTION_HOUSE_SHOW" then return end
    if event == "PLAYER_LOGIN" then
        Prices:SchedulePublish(45 + math.random() * 30)
    else
        Prices:SchedulePublish(10 + math.random() * 10)
    end
end)
--------------------------------------------------------------------------------
-- Item price rules (2.0): officers set a member price per item (0/25/50/75% of AH) that applies
-- in every tab; without one the tab rule decides. Synced to everyone (the member's client works out
-- the price shown and quoted), but only officers see and change the rules.
--   db.itemRules[itemID] = { pct = 0..75 or -1 (back to the tab rule), at, by }
-- Message: IRULE|<mode>|<id>:<code>:<at>,...  (base 36; code = pct + 1, 0 = tab default)
--------------------------------------------------------------------------------
VM.ItemRules = {}
local IR = VM.ItemRules
IR.STEPS = { 0, 25, 50, 75 }

local function RuleStore()
    if not VM.db then return {} end
    VM.db.itemRules = VM.db.itemRules or {}
    return VM.db.itemRules
end

local function ValidPct(p)
    p = tonumber(p)
    return p == 0 or p == 25 or p == 50 or p == 75
end

-- Percent for the item, or nil (tab rule applies)
function IR:Get(itemID)
    local e = RuleStore()[tonumber(itemID) or itemID]
    if type(e) == "table" and ValidPct(e.pct) then return tonumber(e.pct), e end
    return nil
end

function IR:GetMaxTs()
    local m = 0
    for _, e in pairs(RuleStore()) do
        local at = type(e) == "table" and tonumber(e.at) or 0
        if at > m then m = at end
    end
    return m
end

local function SendRules(mode, entries)
    if not VM.Comms or #entries == 0 then return 0 end
    local limit = MaxPayload()
    local head = "IRULE|" .. mode .. "|"
    local parts, len, sent = {}, #head, 0
    local function Flush()
        if #parts > 0 then
            VM.Comms:SendRaw(head .. table.concat(parts, ","))
            sent = sent + 1
            parts, len = {}, #head
        end
    end
    for _, e in ipairs(entries) do
        local code = ValidPct(e.pct) and (tonumber(e.pct) + 1) or 0
        local s = ToB36(e.id) .. ":" .. ToB36(code) .. ":" .. ToB36(e.at)
        if len + #s + 1 > limit then Flush() end
        table.insert(parts, s)
        len = len + #s + 1
    end
    Flush()
    return sent
end

-- Officer: set the member price for an item in all tabs; pct nil = back to the tab rule
function IR:Set(itemID, pct)
    local id = tonumber(itemID)
    if not id or id <= 0 or not (VM.IsOfficer and VM:IsOfficer()) then return false end
    if pct ~= nil and not ValidPct(pct) then return false end
    local e = { pct = pct ~= nil and tonumber(pct) or -1, at = Now(), by = VM:GetPlayerName() }
    RuleStore()[id] = e
    SendRules("p", { { id = id, pct = e.pct, at = e.at } })
    if VM.InvalidatePriceCache then VM:InvalidatePriceCache() end
    if VM.UI and VM.UI.RefreshAll then VM.UI:RefreshAll() end
    return true
end

-- Only officers' rules are accepted; newest wins
function IR:OnMessage(parts, sender, fromOfficer)
    local mode = parts[2]
    if mode == "r" then self.lastAnswerSeenAt = GetTime and GetTime() or 0 end
    if not fromOfficer then return false end
    local store = RuleStore()
    local now = Now()
    local changed = false
    for entry in tostring(parts[3] or ""):gmatch("[^,]+") do
        local a, b, c = entry:match("^([0-9a-z]+):([0-9a-z]+):([0-9a-z]+)$")
        local id, code, at = FromB36(a), FromB36(b), FromB36(c)
        if id and code and at and id > 0 and at <= now + 300 then
            local pct = code > 0 and (code - 1) or -1
            if pct == -1 or ValidPct(pct) then
                local s = store[id]
                if not s or at > (tonumber(s.at) or 0) then
                    store[id] = { pct = pct, at = at, by = sender }
                    changed = true
                end
            end
        end
    end
    return changed
end

-- A peer has older rules (HELLO field 13): one member answers with what changed since
function IR:OnPeerHello(peerTs)
    peerTs = tonumber(peerTs) or 0
    if self:GetMaxTs() <= peerTs then return end
    if self.answerSince then
        self.answerSince = math.min(self.answerSince, peerTs)
        return
    end
    self.answerSince = peerTs
    local function Run()
        local since = IR.answerSince or 0
        IR.answerSince = nil
        local nowGT = GetTime and GetTime() or 0
        if IR.lastAnswerSeenAt and (nowGT - IR.lastAnswerSeenAt) < ANSWER_SUPPRESS then return end
        local entries = {}
        for id, e in pairs(RuleStore()) do
            if type(e) == "table" and (tonumber(e.at) or 0) > since and tonumber(id) then
                table.insert(entries, { id = tonumber(id), pct = e.pct, at = tonumber(e.at) })
            end
        end
        table.sort(entries, function(a, b) return a.at > b.at end)
        SendRules("r", entries)
    end
    if C_Timer and C_Timer.After then C_Timer.After(2 + math.random() * 6, Run) else Run() end
end
