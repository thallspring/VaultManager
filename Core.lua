local ADDON_NAME, VM = ...
-- Newer clients only offer C_Item.GetItemInfo (same return values); looked up on every call
local function GetItemInfo(...)
    local f = _G.GetItemInfo or (C_Item and C_Item.GetItemInfo)
    if f then return f(...) end
end
_G.VaultManager = VM

VM.PREFIX = "VMGR_V1"
VM.VERSION = 9
-- Development build marker: set to e.g. "1.6.0-dev.1 (date)" while testing, nil for releases
VM.BUILD = "2.0.5-dev.2 (2027-01-02)"
VM.OFFICER_MAX_RANK_INDEX = 1
-- Admin ranks (by index, never by name): 0 = Guild Master, 1 = the guild's built-in officer rank.
-- Only admin ranks may change Vault Manager configuration (officer ranks, tab rules, guild reset).
VM.ADMIN_MAX_RANK_INDEX = 1
-- Monthly compaction is paused until P2P ledger state is stable across clients (tombstone purge still runs)
VM.COMPACTION_ENABLED = false
VM.debugLog = {}
VM.pendingTradePayments = {}

function VM:LogDebug(msg)
    local line = string.format("[%s] %s", date("%H:%M:%S"), tostring(msg or ""))
    table.insert(VM.debugLog, line)
    if #VM.debugLog > 50 then
        table.remove(VM.debugLog, 1)
    end
end

local DEFAULT_UI_PREFS = {
    useHistoricalPrices = false,
    showLockedPrices = false,
    rankingPriceMode = "live",
    hideOfficers = false,
    showLegacyRanking = true,
    hideLegacyLedger = false,
    rankingPeriod = "ALL",
    rankingSortBy = "net",
    rankingSortDir = "desc",
    enableChatNotifications = true,
    notifyNewerVersion = true,
    autoOpenAtBank = true,
    memberWhispers = true,
    autoFillNextMail = true,
}

function VM:Print(msg)
    local prefs = self.db and self.db.uiPrefs
    if prefs and prefs.enableChatNotifications == false then
        return
    end
    print(string.format("|cff00ccff[Vault Manager]|r %s", tostring(msg)))
end

-- Important message: replaced by the Notices window (Notify.lua); plain chat until it is loaded
function VM:Notify(text, opts)
    self:Print((opts and opts.chat) or text)
end

function VM:GetAddonVersion()
    local getMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    local ver = getMeta and getMeta("VaultManager", "Version")
    if not ver or ver == "" then
        ver = "2.0.4"
    end
    ver = tostring(ver):gsub("^[vV]", ""):gsub("^%s*(.-)%s*$", "%1")
    return ver
end

function VM:ParseSemVer(verStr)
    if not verStr then return 0, 0, 0 end
    local clean = tostring(verStr):gsub("^[vV]", "")
    local nums = {}
    for n in clean:gmatch("%d+") do
        table.insert(nums, tonumber(n) or 0)
    end
    return nums[1] or 0, nums[2] or 0, nums[3] or 0
end

function VM:CompareVersions(v1, v2)
    local maj1, min1, pat1 = self:ParseSemVer(v1)
    local maj2, min2, pat2 = self:ParseSemVer(v2)
    if maj1 ~= maj2 then
        return (maj1 > maj2) and 1 or -1
    end
    if min1 ~= min2 then
        return (min1 > min2) and 1 or -1
    end
    if pat1 ~= pat2 then
        return (pat1 > pat2) and 1 or -1
    end
    return 0
end

--------------------------------------------------------------------------------
-- Performance probe (/vm perf): time spent in Vault Manager's heavy functions, and whether frame
-- hitches happened while Vault Manager was busy.
--------------------------------------------------------------------------------
VM.perf = { stats = {}, depth = 0, frameMs = 0, lastFrameMs = 0, hitches = 0, vmHitches = 0, maxFrameMs = 0, since = 0 }
local function PerfNow()
    if debugprofilestop then return debugprofilestop() end
    return (GetTime and GetTime() or 0) * 1000
end

function VM:PerfWrap(obj, method, label)
    if type(obj) ~= "table" or type(obj[method]) ~= "function" or obj["__perf_" .. method] then return end
    local orig = obj[method]
    local st = { calls = 0, total = 0, max = 0 }
    VM.perf.stats[label] = st
    obj["__perf_" .. method] = true
    local function finish(t0, ...)
        local dt = PerfNow() - t0
        local P = VM.perf
        P.depth = P.depth - 1
        st.calls = st.calls + 1
        st.total = st.total + dt
        if dt > st.max then st.max = dt end
        if P.depth == 0 then P.frameMs = P.frameMs + dt end
        return ...
    end
    obj[method] = function(...)
        VM.perf.depth = VM.perf.depth + 1
        return finish(PerfNow(), orig(...))
    end
end

function VM:InstallPerfProbes()
    if self.perfInstalled then return end
    self.perfInstalled = true
    self.perf.since = time()
    local probes = {
        { self.UI, "RefreshInventory", "UI: Vault tab" }, { self.UI, "RefreshRequests", "UI: Requests tab" },
        { self.UI, "RefreshLedger", "UI: Ledger tab" }, { self.UI, "RefreshRanking", "UI: Ranking tab" },
        { self.UI, "RefreshRoster", "UI: Roster tab" }, { self.UI, "RefreshSettings", "UI: Settings tab" },
        { self.Comms, "OnMessageReceived", "Sync: incoming message" },
        { self.BankScanner, "ScanBank", "Bank: scan items" }, { self.BankScanner, "ScanLogs", "Bank: item log" },
        { self.BankScanner, "ScanMoneyLogs", "Bank: money log" },
        { self.Ledger, "GetAggregatedByMain", "Ledger: totals" }, { self.Ledger, "AutoPairReturns", "Ledger: auto-pair" },
        { self.Ledger, "CleanupDuplicates", "Ledger: duplicates" }, { self.Ledger, "GetPaymentCustody", "Ledger: payments" },
        { self.Minimap, "UpdateBadge", "Minimap badge" },
    }
    for _, p in ipairs(probes) do self:PerfWrap(p[1], p[2], p[3]) end
    -- Frame hitches: a frame over 100ms, and how much of the previous frame Vault Manager used
    local f = CreateFrame("Frame")
    f:SetScript("OnUpdate", function(_, elapsed)
        local P = VM.perf
        if elapsed > 0.1 then
            P.hitches = P.hitches + 1
            if P.frameMs > 30 then P.vmHitches = P.vmHitches + 1 end
        end
        if P.frameMs > P.maxFrameMs then P.maxFrameMs = P.frameMs end
        P.lastFrameMs = P.frameMs
        P.frameMs = 0
    end)
end

function VM:PrintPerf()
    local P = self.perf
    local mins = math.max(1, math.floor((time() - (P.since or time())) / 60))
    print(string.format("|cff00ccff[Vault Manager Performance]|r last %d min", mins))
    print(string.format("  Frame hitches over 100ms: |cffffff00%d|r, with Vault Manager busy (>30ms): |cffffff00%d|r, most VM time in one frame: |cffffff00%.0fms|r",
        P.hitches, P.vmHitches, P.maxFrameMs))
    local rows = {}
    for label, st in pairs(P.stats) do
        if st.calls > 0 then rows[#rows + 1] = { label = label, st = st } end
    end
    table.sort(rows, function(a, b) return a.st.total > b.st.total end)
    for i = 1, math.min(10, #rows) do
        local st = rows[i].st
        print(string.format("  %s: %d calls, %.0fms total, avg %.1fms, max %.0fms", rows[i].label, st.calls, st.total, st.total / st.calls, st.max))
    end
    if #rows == 0 then print("  No measurements yet.") end
end

function VM:ResetPerf()
    local P = self.perf
    for _, st in pairs(P.stats) do st.calls, st.total, st.max = 0, 0, 0 end
    P.hitches, P.vmHitches, P.maxFrameMs, P.since = 0, 0, 0, time()
end

function VM:IsNewerVersion(remoteVer, localVer)
    return self:CompareVersions(remoteVer, localVer) > 0
end

-- Ledger and Ranking are off until an admin turns them on. A guild that already used Vault Manager
-- keeps them: marked with time 1, so new members get it from an admin and any real choice wins.
local function InitBookkeeping(db)
    if type(db.bookkeeping) ~= "table" then
        local used = next(db.ledger or {}) or next(db.requests or {}) or next(db.tabRules or {})
            or (db.inventory and (tonumber(db.inventory.lastScan) or 0) > 0)
        db.bookkeeping = { mode = used and "FULL" or "REQUESTS", at = used and 1 or 0, by = "" }
    end
    return db.bookkeeping
end

local function InitGuildSubTables(db)
    if not db then return end
    InitBookkeeping(db)
    db.uiPrefs = db.uiPrefs or {}
    for k, v in pairs(DEFAULT_UI_PREFS) do
        if db.uiPrefs[k] == nil then
            db.uiPrefs[k] = v
        end
    end
    db.minimap = db.minimap or { angle = 220, hide = false }
    if db.minimap.angle == nil then db.minimap.angle = 220 end
    if db.minimap.hide == nil then db.minimap.hide = false end

    db.inventory = db.inventory or { lastScan = 0, scannedBy = "", gold = 0, tabs = {} }
    if db.inventory.gold == nil then db.inventory.gold = 0 end
    db.vault = db.vault or db.inventory
    db.ledger = db.ledger or {}
    db.requests = db.requests or {}
    db.fulfillments = db.fulfillments or db.requests
    db.mains = db.mains or {}
    db.roster = db.roster or db.mains
    db.rosterCache = db.rosterCache or {}
    db.memberClasses = db.memberClasses or {}
    db.rankNames = db.rankNames or {}
    db.lastRanks = db.lastRanks or {}
    db.memberStatus = db.memberStatus or {}
    db.archivedMembers = db.archivedMembers or {}
    db.tabRules = db.tabRules or {}
    db.scanMetadata = db.scanMetadata or db.inventory
    db.processedBankLogs = db.processedBankLogs or {}
    db.dbEpoch = db.dbEpoch or 1
    return db
end
VM.InitGuildSubTables = InitGuildSubTables

VM.CLASS_COLORS = {
    WARRIOR = "C79C6E",
    PALADIN = "F58CBA",
    HUNTER = "ABD473",
    ROGUE = "FFF569",
    PRIEST = "FFFFFF",
    SHAMAN = "0070DE",
    MAGE = "69CCF0",
    WARLOCK = "9482C9",
    DRUID = "FF7D0A",
    DEATHKNIGHT = "C41F3B",
    MONK = "00FF96",
    DEMONHUNTER = "A330C9",
    EVOKER = "33937F",
}

function VM:NormalizeClassToken(classStr)
    if not classStr or classStr == "" then return nil end
    local upper = strupper(tostring(classStr)):gsub("%s+", "")
    if self.CLASS_COLORS[upper] or (RAID_CLASS_COLORS and RAID_CLASS_COLORS[upper]) then
        return upper
    end
    local lowerIn = tostring(classStr):lower()
    if LOCALIZED_CLASS_NAMES_MALE then
        for token, locName in pairs(LOCALIZED_CLASS_NAMES_MALE) do
            if type(locName) == "string" and locName:lower() == lowerIn then
                return strupper(token):gsub("%s+", "")
            end
        end
    end
    if LOCALIZED_CLASS_NAMES_FEMALE then
        for token, locName in pairs(LOCALIZED_CLASS_NAMES_FEMALE) do
            if type(locName) == "string" and locName:lower() == lowerIn then
                return strupper(token):gsub("%s+", "")
            end
        end
    end
    return upper
end

function VM:GetHexForClassToken(token)
    if not token or token == "" then return nil end
    local normToken = self:NormalizeClassToken(token)
    if not normToken then return nil end
    if self.CLASS_COLORS[normToken] then
        return self.CLASS_COLORS[normToken]
    end
    if RAID_CLASS_COLORS and RAID_CLASS_COLORS[normToken] then
        local c = RAID_CLASS_COLORS[normToken]
        if c.colorStr and type(c.colorStr) == "string" and #c.colorStr >= 8 then
            return c.colorStr:sub(3, 8)
        elseif c.r and c.g and c.b then
            return string.format("%02X%02X%02X",
                math.floor(c.r * 255 + 0.5),
                math.floor(c.g * 255 + 0.5),
                math.floor(c.b * 255 + 0.5))
        end
    end
    return nil
end

-- Generic name key resolver: exact match -> case-insensitive exact -> unambiguous first-word match
-- Lookup index per name table (lowercase name -> key, first word -> key or false when ambiguous).
-- Built once and reused for a few seconds: a linear scan per lookup made Ledger totals and every
-- incoming sync message scan the whole roster for each entry (stutter when members log in).
local nameIndexCache = setmetatable({}, { __mode = "k" })
local NAME_INDEX_TTL = 5

local function GetNameIndex(tbl)
    local now = (GetTime and GetTime()) or 0
    local idx = nameIndexCache[tbl]
    if idx and (now - idx.at) < NAME_INDEX_TTL then return idx end
    idx = { at = now, lower = {}, first = {} }
    for k in pairs(tbl) do
        if type(k) == "string" then
            local kl = k:lower()
            if idx.lower[kl] == nil then idx.lower[kl] = k end
            local first = kl:match("^(%S+)%s+%S")
            if first then
                if idx.first[first] == nil then idx.first[first] = k else idx.first[first] = false end
            end
        end
    end
    nameIndexCache[tbl] = idx
    return idx
end

function VM:InvalidateNameIndex()
    nameIndexCache = setmetatable({}, { __mode = "k" })
    self.canonicalCache = nil
end

function VM:ResolveNameKey(tbl, charName)
    if type(tbl) ~= "table" then return nil end
    local norm = self:NormalizeName(charName)
    if norm == "" or norm == "GUILD" or norm == "UNATTRIBUTED" then return nil end
    if tbl[norm] ~= nil then return norm end

    local idx = GetNameIndex(tbl)
    local normLower = norm:lower()
    local k = idx.lower[normLower]
    if k ~= nil and tbl[k] ~= nil then return k end

    -- First-word fallback (for servers with two-word character names where logs only record the first name)
    if not norm:find("%s") then
        local fk = idx.first[normLower]
        if fk and tbl[fk] ~= nil then return fk end
    end
    return nil
end

function VM:GetClassHex(charName)
    local norm = self:NormalizeName(charName)
    if norm == "" or norm == "GUILD" or norm == "UNATTRIBUTED" then return nil end
    local classes = self.db and self.db.memberClasses
    if classes then
        local key = self:ResolveNameKey(classes, norm)
        if key then
            local hex = self:GetHexForClassToken(classes[key])
            if hex then return hex end
        end
    end
    if IsInGuild() and GetNumGuildMembers then
        local normLower = norm:lower()
        local allowPrefix = not norm:find("%s")
        local prefix = normLower .. " "
        local prefixLen = #prefix
        local total = GetNumGuildMembers() or 0
        local prefixToken, prefixCount = nil, 0

        for i = 1, total do
            local rName, _, _, _, rClass, _, _, _, _, _, rClassFile = GetGuildRosterInfo(i)
            if rName then
                local rNorm = self:NormalizeName(rName)
                local rLower = rNorm:lower()
                local token = (rClassFile and rClassFile ~= "") and self:NormalizeClassToken(rClassFile) or self:NormalizeClassToken(rClass)
                if rLower == normLower then
                    local hex = self:GetHexForClassToken(token)
                    if hex then
                        if self.db then
                            self.db.memberClasses = self.db.memberClasses or {}
                            self.db.memberClasses[rNorm] = token
                        end
                        return hex
                    end
                    return nil
                elseif allowPrefix and #rLower > prefixLen and rLower:sub(1, prefixLen) == prefix then
                    prefixToken = token
                    prefixCount = prefixCount + 1
                end
            end
        end

        if prefixCount == 1 and prefixToken then
            return self:GetHexForClassToken(prefixToken)
        end
    end
    return nil
end

function VM:ColorizeName(charName, fallbackHex)
    if not charName or charName == "" then return "" end
    local hex = self:GetClassHex(charName)
    if hex then
        return string.format("|cff%s%s|r", hex, charName)
    elseif fallbackHex then
        return string.format("|cff%s%s|r", fallbackHex, charName)
    else
        return charName
    end
end

VM.db = InitGuildSubTables({})

local DEFAULT_DB = {
    dbEpoch = 1,
    guilds = {},
    charGuilds = {},
    uiPrefs = {
        useHistoricalPrices = false,
        rankingPriceMode = "live",
        hideOfficers = false,
        rankingPeriod = "ALL",
        autoOpenAtBank = true,
    }
}

local function DeepCopyDefaults(dst, src)
    for k, v in pairs(src) do
        if type(v) == "table" then
            if type(dst[k]) ~= "table" then dst[k] = {} end
            DeepCopyDefaults(dst[k], v)
        elseif dst[k] == nil then
            dst[k] = v
        end
    end
end

-- Equip slot of an item, or nil for items that are not worn. Newer clients report
-- "INVTYPE_NON_EQUIP_IGNORE" for everything else (reagents, recipes, food ...), which must not count as gear.
function VM:CleanEquipSlot(slot)
    if type(slot) ~= "string" or slot == "" then return nil end
    if not slot:find("^INVTYPE_") then return nil end
    if slot == "INVTYPE_NON_EQUIP_IGNORE" or slot == "INVTYPE_NON_EQUIP" then return nil end
    return slot
end

function VM:NormalizeName(name)
    if not name or name == "" then return "" end
    local clean = strtrim(strsplit("-", name))
    if clean == "" then return "" end
    local upper = clean:upper()
    if upper == "GUILD" then return "GUILD" end
    if upper == "UNATTRIBUTED" then return "UNATTRIBUTED" end
    return clean:sub(1, 1):upper() .. clean:sub(2)
end

function VM:NormalizeActor(name)
    if not name or name == "" then return "UNATTRIBUTED" end
    local n = self:NormalizeName(name)
    if n == "" or n == "UNATTRIBUTED" then return "UNATTRIBUTED" end
    return n
end

function VM:NormalizeAction(actionOrType)
    local s = tostring(actionOrType or ""):upper()
    if s:find("OUT") or s:find("WITHDRAW") or s == "2" then
        return "OUT"
    end
    return "IN"
end

function VM:NormalizeItemKey(itemID, itemLink, itemName)
    local id = tonumber(itemID) or 0
    if id == 0 and itemLink and type(itemLink) == "string" then
        id = tonumber(itemLink:match("item:(%d+)")) or 0
    end
    local name = ""
    if itemName and type(itemName) == "string" and itemName ~= "" and not itemName:find("^Item %d+$") then
        name = itemName:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("^%[", ""):gsub("%]$", ""):match("^%s*(.-)%s*$")
    end
    if (not name or name == "") and itemLink and type(itemLink) == "string" then
        name = itemLink:match("%[(.-)%]")
        if name then
            name = name:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):match("^%s*(.-)%s*$")
        end
    end
    if (not name or name == "") and id > 0 and GetItemInfo then
        local n = GetItemInfo(id)
        if n and n ~= "" then name = n end
    end
    if name and name ~= "" and name:lower() ~= "unknown item" and name:lower() ~= "unknown" then
        return "NAME:" .. name:lower()
    elseif id > 0 then
        return "ID:" .. id
    else
        return "ID:0"
    end
end

-- Canonical actor key for log deduplication: resolves first-word log/UnitName variants
-- (e.g. "Thallock" vs "Thallock Dotcom") to the guild roster name when unambiguous.
function VM:CanonicalActor(name)
    if name == nil then return self:NormalizeActor(name) end
    -- Memoized per name until the roster changes (called for every Ledger entry in sync and scans)
    local memo = self.canonicalCache
    local now = (GetTime and GetTime()) or 0
    if not memo or (now - memo.at) >= NAME_INDEX_TTL then
        memo = { at = now, map = {} }
        self.canonicalCache = memo
    end
    local hit = memo.map[name]
    if hit then return hit end
    local n = self:NormalizeActor(name)
    local result = n
    if n ~= "UNATTRIBUTED" and n ~= "GUILD" then
        local cache = self.db and self.db.rosterCache
        if cache and next(cache) then
            local key = self:ResolveNameKey(cache, n)
            if key then result = key end
        end
    end
    memo.map[name] = result
    return result
end

-- Loose character comparison: exact, case-insensitive, or first-word vs two-word name
function VM:IsSameCharacter(a, b)
    local na, nb = self:NormalizeName(a), self:NormalizeName(b)
    if na == "" or nb == "" then return false end
    local la, lb = na:lower(), nb:lower()
    if la == lb then return true end
    if not la:find("%s") and lb:sub(1, #la + 1) == (la .. " ") then return true end
    if not lb:find("%s") and la:sub(1, #lb + 1) == (lb .. " ") then return true end
    return self:CanonicalActor(na) == self:CanonicalActor(nb)
end

function VM:GetTxMatchKey(tx)
    if not tx then return "" end
    local isGold = (tx.itemID == 0 or tx.itemLink == "GOLD" or tx.source == "BANK_MONEY_LOG" or tx.source == "MANUAL_GOLD" or (tx.itemName and (tx.itemName:find("Gold Deposit") or tx.itemName:find("Gold Withdrawal"))))
    local action = self:NormalizeAction(tx.type)
    local actor = self:CanonicalActor(tx.rawSender or tx.player)
    if isGold then
        local copper = (tx.unitPriceAtTime or 0) * (tx.count or 1)
        return string.format("GOLD:%s:%s:%d", action, actor, copper)
    else
        local itemKey = self:NormalizeItemKey(tx.itemID, tx.itemLink, tx.itemName)
        local count = tonumber(tx.count or 1)
        return string.format("ITEM:%s:%s:%s:%d", action, actor, itemKey, count)
    end
end

function VM:GetPlayerName()
    return self:NormalizeName(UnitName("player"))
end

-- Single source of truth for officer ranks (used locally, for peers, for tab rules and P2P trust).
-- Guild Master (rank 0) is always an officer. Other ranks come from the guild-wide officer rank
-- setting (Settings > Officer Ranks, synced between officers); default = ranks 0 and 1.
function VM:IsAdminRank(rankIndex)
    return type(rankIndex) == "number" and rankIndex >= 0 and rankIndex <= VM.ADMIN_MAX_RANK_INDEX
end

function VM:IsAdmin()
    if not IsInGuild() then return false end
    local _, _, rankIndex = GetGuildInfo("player")
    if self:IsAdminRank(rankIndex) then return true end
    return (IsGuildLeader and IsGuildLeader()) and true or false
end

function VM:IsOfficerRank(rankIndex)
    if type(rankIndex) ~= "number" or rankIndex < 0 then return false end
    -- Admin ranks are always officers; delegated ranks come from the admin-managed setting
    if self:IsAdminRank(rankIndex) then return true end
    local cfg = self.db and self.db.officerRanks
    if type(cfg) == "table" and type(cfg.ranks) == "table" then
        return cfg.ranks[rankIndex] == true
    end
    return rankIndex <= VM.OFFICER_MAX_RANK_INDEX
end

-- Guild ranks as { index = 0.., name = "..." } (index 0 = Guild Master)
function VM:GetGuildRankList()
    local list = {}
    local num = (GuildControlGetNumRanks and GuildControlGetNumRanks()) or 0
    if num <= 0 and self.db and self.db.rankNames then
        for idx in pairs(self.db.rankNames) do
            if type(idx) == "number" and idx + 1 > num then num = idx + 1 end
        end
    end
    for i = 0, math.max(0, num - 1) do
        local name = (self.db and self.db.rankNames and self.db.rankNames[i]) or nil
        if (not name or name == "") and GuildControlGetRankName then
            local ok, n = pcall(GuildControlGetRankName, i + 1)
            if ok and n and n ~= "" then name = n end
        end
        table.insert(list, { index = i, name = name or ("Rank " .. i) })
    end
    return list
end

-- Admin (Guild Master / built-in officer rank): choose which additional ranks get officer functions
-- (e.g. "Raid Leader", "Officer Alt"). Delegated ranks can never change this setting themselves.
-- Trust follows the in-game rank: an extra rank only gets Vault Manager's officer functions when it
-- can read the officer chat in Guild Control. Returns true / false, or nil when this client cannot
-- read rank permissions (then the Guild Master's choice is used as is).
local officerChatFlagIndex
local function OfficerChatFlagIndex()
    if officerChatFlagIndex then return officerChatFlagIndex end
    for i = 1, 24 do
        local label = _G["GUILDCONTROL_OPTION" .. i]
        if type(label) == "string" then
            local l = label:lower()
            if l:find("officer") and l:find("listen") then
                officerChatFlagIndex = i
                return i
            end
        end
    end
    officerChatFlagIndex = 3   -- standard order: guild chat listen/speak, officer chat listen
    return officerChatFlagIndex
end

function VM:RankHasOfficerRights(rankIndex)
    if type(rankIndex) ~= "number" then return nil end
    if self:IsAdminRank(rankIndex) then return true end
    if not GuildControlSetRank or not GuildControlGetRankFlags then return nil end
    local ok, flags = pcall(function()
        GuildControlSetRank(rankIndex + 1)
        local first = GuildControlGetRankFlags(rankIndex + 1)
        if type(first) == "table" then return first end
        return { GuildControlGetRankFlags(rankIndex + 1) }
    end)
    if not ok or type(flags) ~= "table" or #flags == 0 then return nil end
    local v = flags[OfficerChatFlagIndex()]
    if v == nil then return nil end
    return (v == true or v == 1) and true or false
end

-- Officer functions follow the game: besides the Guild Master and the officer rank, every rank the
-- Guild Master gave officer rights in Guild Control (Officer Chat) gets them automatically. An admin
-- client that can read rank permissions keeps the shared list (ORANKS) in line with the game.
local lastRankSyncAt = 0
function VM:SyncOfficerRanksFromGame(force)
    if not self.db or not self:IsAdmin() then return end
    local nowGT = (GetTime and GetTime()) or 0
    if not force and (nowGT - lastRankSyncAt) < 60 then return end
    lastRankSyncAt = nowGT
    local ranks, names = {}, {}
    for _, r in ipairs(self:GetGuildRankList()) do
        if not self:IsAdminRank(r.index) then
            local has = self:RankHasOfficerRights(r.index)
            if has == nil then return end   -- this client cannot read rank permissions: change nothing
            if has then
                ranks[r.index] = true
                table.insert(names, r.name)
            end
        end
    end
    local cur = (type(self.db.officerRanks) == "table" and self.db.officerRanks.ranks) or {}
    local same = true
    for idx in pairs(ranks) do if not cur[idx] then same = false end end
    for idx, on in pairs(cur) do if on and not ranks[idx] then same = false end end
    if same then return end
    self.db.officerRanks = { ranks = ranks, updatedAt = time(), updatedBy = self:GetPlayerName() }
    if self.Comms and self.Comms.BroadcastOfficerRanks then self.Comms:BroadcastOfficerRanks() end
    self:ValidateTabRules()
    if #names > 0 then
        self:Print("Officer functions also apply to: " .. table.concat(names, ", ") .. " (officer rights in Guild Control).")
    else
        self:Print("Officer functions apply to the Guild Master and the officer rank (no other rank has officer rights in Guild Control).")
    end
    if self.UI then self.UI:RefreshAll() end
end

function VM:SetOfficerRank(rankIndex, isOfficer)
    if type(rankIndex) ~= "number" or self:IsAdminRank(rankIndex) then return end
    if not self:IsAdmin() then
        self:Print("|cffff4444Only the Guild Master and the guild's officer rank can change officer ranks.|r")
        return
    end
    if isOfficer and self:RankHasOfficerRights(rankIndex) == false then
        self:Print("|cffff4444This rank has no officer rights in the game. Give it Officer Chat in Guild Control first.|r")
        return
    end
    local ranks = {}
    for _, r in ipairs(self:GetGuildRankList()) do
        if not self:IsAdminRank(r.index) and self:IsOfficerRank(r.index) then ranks[r.index] = true end
    end
    ranks[rankIndex] = isOfficer and true or nil
    self.db.officerRanks = { ranks = ranks, updatedAt = time(), updatedBy = self:GetPlayerName() }
    if self.Comms and self.Comms.BroadcastOfficerRanks then self.Comms:BroadcastOfficerRanks() end
    self:ValidateTabRules()
    if self.UI then self.UI:RefreshAll() end
end

function VM:IsOfficer()
    if not IsInGuild() then return false end
    local _, _, rankIndex = GetGuildInfo("player")
    if self:IsOfficerRank(rankIndex) then
        return true
    end
    if IsGuildLeader and IsGuildLeader() then
        return true
    end
    return false
end

-- Guild rank index of a character (roster cache, then live roster incl. first-word match); nil if unknown
function VM:GetRankIndexForName(name)
    local norm = self:NormalizeName(name)
    if norm == "" or norm == "GUILD" or norm == "UNATTRIBUTED" then return nil end

    local key = self:ResolveNameKey(self.db.rosterCache, norm)
    local rankIndex = key and self.db.rosterCache[key] or nil
    if type(rankIndex) == "number" then return rankIndex end

    if IsInGuild() and GetNumGuildMembers then
        local total = GetNumGuildMembers() or 0
        local normLower = norm:lower()
        local allowPrefix = not norm:find("%s")
        local prefix = normLower .. " "
        local prefixLen = #prefix
        local prefixRank, prefixCount = nil, 0

        for i = 1, total do
            local rName, _, rIndex = GetGuildRosterInfo(i)
            if rName then
                local rNorm = self:NormalizeName(rName)
                local rLower = rNorm:lower()
                if rLower == normLower then
                    self.db.rosterCache[rNorm] = rIndex or 99
                    return rIndex
                elseif allowPrefix and #rLower > prefixLen and rLower:sub(1, prefixLen) == prefix then
                    prefixRank = rIndex
                    prefixCount = prefixCount + 1
                end
            end
        end
        if prefixCount == 1 and type(prefixRank) == "number" then
            return prefixRank
        end
    end
    return nil
end

function VM:IsOfficerName(name)
    return self:IsOfficerRank(self:GetRankIndexForName(name))
end

function VM:IsGuildMaster()
    if not IsInGuild() then return false end
    local _, _, rankIndex = GetGuildInfo("player")
    if rankIndex == 0 then return true end
    return (IsGuildLeader and IsGuildLeader()) and true or false
end

function VM:IsGuildMasterName(name)
    return self:GetRankIndexForName(name) == 0
end

-- Roster name of the Guild Master (rank 0), or nil when the roster has not loaded
function VM:GetGuildMasterName()
    local cache = self.db and self.db.rosterCache
    if not cache then return nil end
    local found
    for name, rank in pairs(cache) do
        if rank == 0 and type(name) == "string" then
            if found and found ~= name then return nil end
            found = name
        end
    end
    return found
end

--------------------------------------------------------------------------------
-- Guild-wide data reset (two-step: an admin requests, the Guild Master approves)
-- Data only (ledger, requests, vault cache, pending CoD); configuration (tab rules, officer ranks,
-- alt links) is kept. Everything is rebuilt from the visible Guild Bank logs on the next scan.
--------------------------------------------------------------------------------
VM.RESET_REQUEST_TTL = 24 * 3600

function VM:WipeGuildData()
    if not self.db then return end
    self.db.inventory = { lastScan = 0, scannedBy = "", gold = 0, tabs = {} }
    self.db.vault = self.db.inventory
    self.db.scanMetadata = self.db.inventory
    self.db.ledger = {}
    self.db.processedBankLogs = {}
    self.db.requests = {}
    self.db.fulfillments = self.db.requests
    self.db.pendingCod = nil
    self.db.pendingReset = nil
    if self.Needs then self.Needs:Wipe() end
    if self.Fulfillment then self.Fulfillment.fulfillStarted = {} end
end

function VM:GetPendingReset()
    local r = self.db and self.db.pendingReset
    if type(r) ~= "table" then return nil end
    if (time() - (tonumber(r.at) or 0)) > VM.RESET_REQUEST_TTL then
        self.db.pendingReset = nil
        return nil
    end
    return r
end

-- Guild Master only: performs the reset and announces the new epoch to the guild
function VM:ResetGuildData(requestedBy)
    if not self:IsGuildMaster() then
        self:Print("|cffff4444Only the Guild Master can carry out a guild-wide reset.|r")
        return
    end
    local me = self:CanonicalActor(self:GetPlayerName())
    -- Always above any epoch seen in the guild (older 1.4.x clients could have counted it up themselves),
    -- otherwise those clients would ignore this reset
    local seen = (self.Comms and self.Comms.maxSeenEpoch) or 0
    self.db.dbEpoch = math.max(self.db.dbEpoch or 1, seen) + 1
    self:WipeGuildData()
    self.db.epochApprovedBy = me
    self.db.epochAt = time()
    if self.Comms then
        self.Comms:BroadcastEpoch()
        -- Older 1.4.x clients also wipe tab rules and alt links on a reset: re-send the configuration
        -- right away (they accept RULE/MAIN from the Guild Master)
        local comms = self.Comms
        local function ResendConfig()
            comms:BroadcastTabRules(0)
            comms:BroadcastMains(0)
        end
        if C_Timer and C_Timer.After then C_Timer.After(3, ResendConfig) else ResendConfig() end
    end
    self:Notify(string.format("|cffffaa00Guild-wide reset done (epoch %d%s). All members' data is cleared; it is rebuilt from the Guild Bank logs on the next scan.|r",
        self.db.dbEpoch, (requestedBy and requestedBy ~= "") and (", requested by " .. requestedBy) or ""))
    if self.BankScanner and self.BankScanner:IsBankOpen() then
        self.BankScanner:SchedulePostWithdrawScan()
    end
    if self.Minimap and self.Minimap.UpdateBadge then self.Minimap:UpdateBadge() end
    if self.UI then self.UI:RefreshAll() end
end

-- Step 1 (admin): the Guild Master resets directly; other admins send a request for GM approval
function VM:RequestGuildReset()
    if not self:IsAdmin() then
        self:Print("|cffff4444Only the Guild Master or the guild's officer rank can request a guild-wide reset.|r")
        return
    end
    if self:IsGuildMaster() then
        self:ResetGuildData()
        return
    end
    local me = self:CanonicalActor(self:GetPlayerName())
    self.db.pendingReset = {
        id = string.format("RST_%d_%d", time(), math.random(1000, 9999)),
        by = me,
        at = time(),
    }
    if self.Comms then self.Comms:BroadcastResetRequest() end
    self:Notify("|cffffaa00Guild-wide reset requested. The Guild Master must approve it (valid for 24 hours).|r", { key = "resetreq", officer = true })
    if self.UI then self.UI:RefreshAll() end
end

-- Step 2 (Guild Master)
function VM:ApproveGuildReset(id)
    local r = self:GetPendingReset()
    if not r or (id and r.id ~= id) then return end
    self:ResetGuildData(r.by)
end

function VM:DeclineGuildReset(id)
    local r = self:GetPendingReset()
    if not r or (id and r.id ~= id) or not self:IsGuildMaster() then return end
    self.db.pendingReset = nil
    if self.Comms then self.Comms:BroadcastResetDecline(r.id) end
    self:Print("Guild-wide reset request declined.")
    if self.UI then self.UI:RefreshAll() end
end

function VM:IsAdminName(name)
    return self:IsAdminRank(self:GetRankIndexForName(name))
end

-- Ask the server for a fresh guild roster (the client allows one request per 10 seconds)
local lastRosterRequest
function VM:RequestRoster()
    if not IsInGuild() then return end
    local now = (GetTime and GetTime()) or 0
    if lastRosterRequest and (now - lastRosterRequest) < 10 then return end
    lastRosterRequest = now
    if C_GuildInfo and C_GuildInfo.GuildRoster then
        C_GuildInfo.GuildRoster()
    elseif GuildRoster then
        GuildRoster()
    end
end

-- Rank index for a roster entry that came without one: the rank with that name (the lowest when
-- several share it), else the last known rank of the member, else 99 (no rights)
local function GuessRankIndex(rankNames, rankName, previous)
    local found
    if rankName and rankName ~= "" then
        for idx, n in pairs(rankNames) do
            if n == rankName and type(idx) == "number" and (not found or idx > found) then found = idx end
        end
    end
    return found or previous or 99
end

-- Right after a guild change (e.g. a promotion) the client can report a member without a rank index
-- or skip the entry while the member count still includes it. Such members are kept: only someone
-- missing from a complete roster has left the guild.
function VM:UpdateRosterCache()
    if not IsInGuild() then return end
    local total = GetNumGuildMembers()
    if total and total > 0 then
        local fresh = {}
        local levels = {}
        self.db.memberClasses = self.db.memberClasses or {}
        self.db.rankNames = self.db.rankNames or {}
        local previous = self.db.rosterCache or {}
        local read, noRank, kept = 0, {}, {}
        for i = 1, total do
            local name, rankName, rankIndex, level, class, _, _, _, _, _, classFileName = GetGuildRosterInfo(i)
            if name then
                local norm = self:NormalizeName(name)
                read = read + 1
                if rankIndex == nil then noRank[#noRank + 1] = norm end
                fresh[norm] = rankIndex or GuessRankIndex(self.db.rankNames, rankName, previous[norm])
                if tonumber(level) then levels[norm] = tonumber(level) end
                if rankIndex ~= nil and rankName and rankName ~= "" then
                    self.db.rankNames[rankIndex] = rankName
                end
                local token = (classFileName and classFileName ~= "") and self:NormalizeClassToken(classFileName) or self:NormalizeClassToken(class)
                if token and token ~= "" then
                    self.db.memberClasses[norm] = token
                end
            end
        end
        if read < total then
            local oldLevels = self.db.memberLevels or {}
            for name, rank in pairs(previous) do
                if fresh[name] == nil then
                    fresh[name] = rank
                    levels[name] = oldLevels[name]
                    kept[#kept + 1] = name
                end
            end
        end
        self.db.rosterCache = fresh
        self.db.memberLevels = levels
        -- Last known rank per name, kept after a member disappears from the guild list
        self.db.lastRanks = self.db.lastRanks or {}
        for name, rank in pairs(fresh) do self.db.lastRanks[name] = rank end
        self.rosterRead = { total = total, read = read, noRank = noRank, kept = kept }
        if read < total or #noRank > 0 then self:RequestRoster() end
    end
    self:InvalidateNameIndex()
    local pName = self:GetPlayerName()
    if pName ~= "" then
        self.db.memberClasses = self.db.memberClasses or {}
        local _, pClass = UnitClass("player")
        if pClass then
            self.db.memberClasses[pName] = self:NormalizeClassToken(pClass)
        end
    end
end

-- Character level from the guild roster (nil for former members)
function VM:GetMemberLevel(charName)
    local levels = self.db and self.db.memberLevels
    if not levels then return nil end
    local key = self:ResolveNameKey(levels, charName)
    return key and levels[key] or nil
end

function VM:GetMemberRankIndex(charName)
    local norm = self:NormalizeName(charName)
    if norm == "" or not self.db or not self.db.rosterCache then return 999 end
    local key = self:ResolveNameKey(self.db.rosterCache, norm)
    if key and type(self.db.rosterCache[key]) == "number" then
        return self.db.rosterCache[key]
    end
    return 999
end

function VM:GetRankName(rankIndex)
    if type(rankIndex) ~= "number" or rankIndex >= 999 then return "Legacy Members" end
    if self.db and self.db.rankNames and self.db.rankNames[rankIndex] then
        return self.db.rankNames[rankIndex]
    end
    if GuildControlGetRankName then
        local ok, rName = pcall(GuildControlGetRankName, rankIndex + 1)
        if ok and rName and rName ~= "" then return rName end
    end
    return "Rank " .. tostring(rankIndex)
end

-- Not in the guild list (a mark set by hand in the Roster is ignored)
function VM:IsMissingFromRoster(charName)
    local norm = self:NormalizeName(charName)
    if norm == "" or norm == "UNATTRIBUTED" or norm == "GUILD" then return false end
    if not self.db or not self.db.rosterCache or not next(self.db.rosterCache) then return false end
    if self:ResolveNameKey(self.db.rosterCache, norm) ~= nil then
        return false
    end
    return true
end

-- Former member as shown in Roster, Ledger and Ranking: a mark set by hand wins over the guild list.
-- For display only; rights and deliveries use the guild list itself (IsMissingFromRoster).
function VM:IsLegacyMember(charName)
    local state = self.MemberStatus:Get(charName)
    if state then return state == "L" end
    return self:IsMissingFromRoster(charName)
end

--------------------------------------------------------------------------------
-- Member status set by hand (2.0.4): officers can mark a member Legacy or Active when the guild list
-- gets it wrong. Synced to everyone, stays until an officer sets it back to Automatic.
--   db.memberStatus[name] = { state = "L" | "A" | "-" (automatic again), rank, at, by }
-- Message: MSTAT|<mode>|<name>:<state>:<rank>:<at>:<by>,...  (always the whole list; rank -1 = unknown)
--------------------------------------------------------------------------------
VM.MemberStatus = {}
local MS = VM.MemberStatus
MS.STATES = { L = true, A = true, ["-"] = true }
MS.UNKNOWN_RANK = 998
local STATUS_ANSWER_SUPPRESS = 15

local function StatusStore()
    if not VM.db then return {} end
    VM.db.memberStatus = VM.db.memberStatus or {}
    return VM.db.memberStatus
end

-- "L", "A" or nil (automatic), plus the stored entry
function MS:Get(charName)
    local store = StatusStore()
    if not next(store) then return nil end
    local norm = VM:NormalizeName(charName)
    if norm == "" or norm == "GUILD" or norm == "UNATTRIBUTED" then return nil end
    local roster = VM.db.rosterCache
    local e = store[(roster and VM:ResolveNameKey(roster, norm)) or norm] or store[norm]
    if type(e) == "table" and (e.state == "L" or e.state == "A") then return e.state, e end
    return nil
end

-- Rank to show for a member marked Active who is missing from the guild list
function MS:GetShownRank(name)
    local rank = VM.db.lastRanks and VM.db.lastRanks[name]
    local e = StatusStore()[name]
    rank = tonumber(rank) or (e and tonumber(e.rank))
    if not rank or rank < 0 or rank >= 99 then return self.UNKNOWN_RANK end
    return rank
end

function MS:GetMaxTs()
    local m = 0
    for _, e in pairs(StatusStore()) do
        local at = tonumber(e.at) or 0
        if at > m then m = at end
    end
    return m
end

local function StatusField(s)
    return (tostring(s or ""):gsub("[|:,%%\n\r]", ""))
end

local function SendStatuses(mode)
    if not VM.Comms then return end
    local list = {}
    for name, e in pairs(StatusStore()) do list[#list + 1] = { name = name, e = e } end
    table.sort(list, function(a, b)
        local x, y = tonumber(a.e.at) or 0, tonumber(b.e.at) or 0
        if x ~= y then return x > y end
        return a.name < b.name
    end)
    local head = "MSTAT|" .. mode .. "|"
    local limit = 254 - 1 - #((GetGuildInfo("player")) or "")
    local parts, len = {}, #head
    local function Flush()
        if #parts > 0 then VM.Comms:SendRaw(head .. table.concat(parts, ",")) end
        parts, len = {}, #head
    end
    for _, item in ipairs(list) do
        local e = item.e
        local s = string.format("%s:%s:%d:%d:%s", StatusField(item.name), e.state, tonumber(e.rank) or -1, tonumber(e.at) or 0, StatusField(e.by))
        if len + #s + 1 > limit then Flush() end
        parts[#parts + 1] = s
        len = len + #s + 1
    end
    Flush()
end

-- Officer: state "L" (Legacy), "A" (Active) or nil (the guild list decides again)
function MS:Set(charName, state)
    if not VM:IsOfficer() then return false end
    state = state or "-"
    local name = VM:CanonicalActor(charName)
    if not self.STATES[state] or name == "" or name == "GUILD" or name == "UNATTRIBUTED" then return false end
    local store = StatusStore()
    local old = store[name]
    if ((old and old.state) or "-") == state then return false end
    -- Always newer than the mark it replaces, also when that came from a PC with a clock ahead
    local at = math.max(VM:ServerNow(), (old and tonumber(old.at) or 0) + 1)
    store[name] = { state = state, rank = (VM.db.lastRanks and VM.db.lastRanks[name]) or (old and old.rank) or -1,
        at = at, by = VM:CanonicalActor(VM:GetPlayerName()) }
    SendStatuses("p")
    if VM.UI then VM.UI:RefreshAll() end
    return true
end

-- Only officers' marks are accepted; newest wins
function MS:OnMessage(parts, fromOfficer)
    if not fromOfficer then return false end
    local store, now, changed = StatusStore(), VM:ServerNow(), false
    for entry in tostring(parts[3] or ""):gmatch("[^,]+") do
        local n, state, rank, at, by = entry:match("^([^:]+):([LA%-]):(%-?%d+):(%d+):([^:]*)$")
        local name = n and VM:NormalizeName(n) or ""
        at = tonumber(at)
        if name ~= "" and name ~= "GUILD" and name ~= "UNATTRIBUTED" and at <= now + 300 then
            if parts[2] == "r" and at >= (self.answerSeenTs or 0) then
                self.answerSeenTs, self.answerSeenAt = at, GetTime()
            end
            local old = store[name]
            if not old or at > (tonumber(old.at) or 0) then
                store[name] = { state = state, rank = tonumber(rank), at = at, by = by }
                changed = true
            end
        end
    end
    return changed
end

-- A peer has older marks (HELLO field 14): one officer answers with the list
function MS:OnPeerHello(peerTs)
    if self.answerPending or not VM:IsOfficer() or self:GetMaxTs() <= (tonumber(peerTs) or 0) then return end
    self.answerPending = true
    local function Run()
        MS.answerPending = nil
        if (MS.answerSeenTs or 0) >= MS:GetMaxTs() and (GetTime() - (MS.answerSeenAt or 0)) < STATUS_ANSWER_SUPPRESS then return end
        SendStatuses("r")
    end
    if C_Timer and C_Timer.After then C_Timer.After(2 + math.random() * 6, Run) else Run() end
end

--------------------------------------------------------------------------------
-- Bookkeeping (2.0.4): guild-wide choice between full bookkeeping (Ledger and Ranking for everyone)
-- and "requests and debt only" (both hidden, officers get a Debts tab). Only the view changes: the
-- Ledger is still recorded and synced, because debt, refunds and Guild Needs are read from it.
--   db.bookkeeping = { mode = "FULL" | "REQUESTS", at, by }   (new installs: REQUESTS at 0, see InitGuildSubTables)
-- Message: BOOKS|<p|r>|<mode>|<at>|<by>   (p = changed now, r = answer to a HELLO)
--------------------------------------------------------------------------------
VM.Bookkeeping = {}
local BK = VM.Bookkeeping
BK.MODES = { FULL = true, REQUESTS = true }

local function BookEntry()
    local e = VM.db and VM.db.bookkeeping
    return (type(e) == "table" and BK.MODES[e.mode]) and e or nil
end

function BK:GetMode()
    local e = BookEntry()
    return e and e.mode or "REQUESTS", e
end

function BK:IsRequestsOnly()
    return self:GetMode() == "REQUESTS"
end

function BK:GetTs()
    local e = BookEntry()
    return e and tonumber(e.at) or 0
end

local function SendBookkeeping(kind)
    local e = BookEntry()
    if not e or not VM.Comms then return end
    VM.Comms:SendRaw(string.format("BOOKS|%s|%s|%d|%s", kind, e.mode, tonumber(e.at) or 0, StatusField(e.by)))
end

-- Guild configuration: Guild Master / officer rank only
function BK:Set(mode)
    if not VM:IsAdmin() or not self.MODES[mode] or self:GetMode() == mode then return false end
    -- Always newer than the choice it replaces, also when that came from a PC with a clock ahead
    VM.db.bookkeeping = { mode = mode, at = math.max(VM:ServerNow(), self:GetTs() + 1), by = VM:CanonicalActor(VM:GetPlayerName()) }
    SendBookkeeping("p")
    if VM.UI then VM.UI:RefreshAll() end
    return true
end

-- Only accepted from the Guild Master / officer rank; newest wins
function BK:OnMessage(parts, sender)
    if not VM:IsAdminName(sender) then return false end
    local mode, at = parts[3], tonumber(parts[4])
    if not mode or not self.MODES[mode] or not at or at > VM:ServerNow() + 300 then return false end
    if parts[2] == "r" and at >= (self.answerSeenTs or 0) then
        self.answerSeenTs, self.answerSeenAt = at, GetTime()
    end
    if at <= self:GetTs() then return false end
    local before = self:GetMode()
    local by = StatusField(parts[5])
    VM.db.bookkeeping = { mode = mode, at = at, by = by }
    if before ~= mode and at > 1 then
        VM:Notify(mode == "REQUESTS"
            and string.format("%s turned off Ledger and Ranking for the guild. Requests and what members owe work as before.", by ~= "" and by or "An officer")
            or string.format("%s turned on Ledger and Ranking for the guild.", by ~= "" and by or "An officer"),
            { key = "bookkeeping", noPopup = true })
    end
    return true
end

-- A peer has an older choice (HELLO field 15): one admin answers
function BK:OnPeerHello(peerTs)
    if self.answerPending or not VM:IsAdmin() or self:GetTs() <= (tonumber(peerTs) or 0) then return end
    self.answerPending = true
    local function Run()
        BK.answerPending = nil
        if (BK.answerSeenTs or 0) >= BK:GetTs() and (GetTime() - (BK.answerSeenAt or 0)) < STATUS_ANSWER_SUPPRESS then return end
        SendBookkeeping("r")
    end
    if C_Timer and C_Timer.After then C_Timer.After(2 + math.random() * 6, Run) else Run() end
end

function VM:MigrateMainsFormat()
    for char, val in pairs(self.db.mains) do
        if type(val) == "string" then
            self.db.mains[char] = { main = val, updatedAt = time() }
        end
    end
end

-- Resolves character to its canonical guild-roster name (merges first-word log names with two-word roster names) and main link
function VM:GetMainFor(charName)
    local norm = self:NormalizeName(charName)
    if norm == "" or norm == "GUILD" or norm == "UNATTRIBUTED" then return norm end

    local function Canonicalize(n)
        if self.db and self.db.rosterCache then
            local rKey = self:ResolveNameKey(self.db.rosterCache, n)
            if rKey then return rKey end
        end
        return n
    end

    local visited = {}
    local curr = norm
    while not visited[curr] do
        visited[curr] = true
        local canonical = Canonicalize(curr)
        visited[canonical] = true

        local entry = self.db and self.db.mains and (self.db.mains[canonical] or self.db.mains[curr])
        if entry and entry.main and entry.main ~= "" then
            curr = self:NormalizeName(entry.main)
        else
            return canonical
        end
    end
    return Canonicalize(curr)
end

function VM:SetMainCharacter(newMain, charsToLink)
    local targetMain = self:NormalizeName(newMain)
    if targetMain == "" or targetMain == "GUILD" or targetMain == "UNATTRIBUTED" then return end

    local now = time()
    local group = { [targetMain] = true }

    local queue = {}
    if charsToLink then
        for _, c in ipairs(charsToLink) do
            local normC = self:NormalizeName(c)
            if normC ~= "" and normC ~= "GUILD" and normC ~= "UNATTRIBUTED" then
                table.insert(queue, normC)
            end
        end
    end

    while #queue > 0 do
        local curr = table.remove(queue, 1)
        if not group[curr] then
            group[curr] = true
            for char, entry in pairs(self.db.mains) do
                local m = type(entry) == "table" and entry.main or entry
                if m == curr and not group[char] then
                    table.insert(queue, char)
                end
            end
        end
    end

    local changed = true
    while changed do
        changed = false
        for char, entry in pairs(self.db.mains) do
            local m = type(entry) == "table" and entry.main or entry
            if m and m ~= "" and (group[char] or group[m]) then
                if not group[char] then group[char] = true; changed = true end
                if not group[m] then group[m] = true; changed = true end
            end
        end
    end

    for char in pairs(group) do
        if char == targetMain then
            self.db.mains[char] = { main = "", updatedAt = now }
        else
            self.db.mains[char] = { main = targetMain, updatedAt = now }
        end
    end

    if self.Comms then self.Comms:BroadcastMains() end
    if self.UI then self.UI:RefreshAll() end
end

function VM:UnlinkCharacter(charName)
    local norm = self:NormalizeName(charName)
    if norm == "" then return end

    local now = time()
    local parentMain = self:GetMainFor(norm)
    for otherChar, entry in pairs(self.db.mains) do
        local m = type(entry) == "table" and entry.main or entry
        if m == norm then
            if parentMain ~= norm then
                self.db.mains[otherChar] = { main = parentMain, updatedAt = now }
            else
                self.db.mains[otherChar] = { main = "", updatedAt = now }
            end
        end
    end

    self.db.mains[norm] = { main = "", updatedAt = now }

    if self.Comms then self.Comms:BroadcastMains() end
    if self.UI then self.UI:RefreshAll() end
end

function VM:MergeCharacter(oldName, newName)
    local oldNorm = self:NormalizeName(oldName)
    local newNorm = self:NormalizeName(newName)
    if oldNorm == "" or newNorm == "" or oldNorm == newNorm then return end

    if self.db.ledger then
        for _, tx in pairs(self.db.ledger) do
            if tx.player and self:NormalizeName(tx.player) == oldNorm then
                tx.player = newNorm
            end
            if tx.rawSender and self:NormalizeName(tx.rawSender) == oldNorm then
                tx.rawSender = newNorm
            end
        end
    end

    if self.db.mains[oldNorm] then
        self.db.mains[newNorm] = self.db.mains[oldNorm]
        self.db.mains[oldNorm] = nil
    end
    for char, entry in pairs(self.db.mains) do
        local m = type(entry) == "table" and entry.main or entry
        if m == oldNorm then
            if type(entry) == "table" then
                entry.main = newNorm
            else
                self.db.mains[char] = { main = newNorm, updatedAt = time() }
            end
        end
    end

    if self.Comms then
        self.Comms:BroadcastMains()
        self.Comms:BroadcastLedgerSync()
    end
    if self.UI then self.UI:RefreshAll() end
end

function VM:ToggleArchiveMember(charName)
    local norm = self:NormalizeName(charName)
    if norm == "" then return end
    if not self.db.archivedMembers then self.db.archivedMembers = {} end
    self.db.archivedMembers[norm] = not self.db.archivedMembers[norm]
    if self.UI then self.UI:RefreshAll() end
end

function VM:IsArchivedMember(charName)
    local norm = self:NormalizeName(charName)
    if norm == "" then return false end
    return self.db.archivedMembers and self.db.archivedMembers[norm] == true
end

function VM:GetGuildRosterNames(includeLegacy)
    self:UpdateRosterCache()
    local active = {}
    local seen = {}

    -- Marks set by hand decide first: Legacy leaves the active list, Active joins it
    local legacy = {}
    for name in pairs(self.db.rosterCache) do
        table.insert(self:IsLegacyMember(name) and legacy or active, name)
        seen[name] = true
    end
    for name, e in pairs(self.db.memberStatus or {}) do
        if e.state ~= "-" and not seen[name] and self:IsMissingFromRoster(name) then
            table.insert(e.state == "A" and active or legacy, name)
            seen[name] = true
        end
    end
    table.sort(active)

    if includeLegacy then
        for char in pairs(self.db.mains) do
            if char ~= "UNATTRIBUTED" and char ~= "GUILD" and not seen[char] then
                local canon = self:GetMainFor(char)
                if not seen[canon] then
                    table.insert(legacy, char)
                    seen[char] = true
                end
            end
        end
        for _, tx in pairs(self.db.ledger) do
            if tx.player and tx.player ~= "UNATTRIBUTED" and tx.player ~= "GUILD" and not seen[tx.player] then
                local canon = self:GetMainFor(tx.player)
                if not seen[canon] then
                    table.insert(legacy, tx.player)
                    seen[tx.player] = true
                end
            end
        end
        table.sort(legacy)
        for _, lName in ipairs(legacy) do
            table.insert(active, lName)
        end
    end

    return active
end

function VM:GetRosterHierarchy(includeLegacy)
    local allNames = self:GetGuildRosterNames(includeLegacy)
    local nameSet = {}
    for _, name in ipairs(allNames) do nameSet[name] = true end

    local mainsMap = {}
    for _, name in ipairs(allNames) do
        local main = self:GetMainFor(name)
        if not nameSet[main] then
            main = name
        end
        mainsMap[main] = mainsMap[main] or {}
        if name ~= main then
            table.insert(mainsMap[main], name)
        end
    end

    local hierarchy = {}
    for mainName, alts in pairs(mainsMap) do
        table.sort(alts)
        local isLeg = self:IsLegacyMember(mainName)
        local rankIdx = isLeg and 999 or self:GetMemberRankIndex(mainName)
        if not isLeg and rankIdx >= 999 and self.MemberStatus:Get(mainName) == "A" then
            rankIdx = self.MemberStatus:GetShownRank(mainName)
        end
        local rankName = isLeg and "Legacy Members" or self:GetRankName(rankIdx)
        if rankIdx == self.MemberStatus.UNKNOWN_RANK then rankName = "Rank unknown" end
        table.insert(hierarchy, {
            name = mainName,
            isLegacy = isLeg,
            rankIndex = rankIdx,
            rankName = rankName,
            alts = alts
        })
    end

    table.sort(hierarchy, function(a, b)
        if a.isLegacy ~= b.isLegacy then return not a.isLegacy end
        if (a.rankIndex or 999) ~= (b.rankIndex or 999) then
            return (a.rankIndex or 999) < (b.rankIndex or 999)
        end
        return a.name < b.name
    end)

    return hierarchy
end

function VM:HasPriceAddon()
    if Auctionator and Auctionator.API and Auctionator.API.v1 then return true end
    if Atr_GetAuctionBuyout then return true end
    if TSM_API and TSM_API.GetCustomPriceValueFromItemString then return true end
    if aux and aux.history then return true end
    if AucAdvanced and AucAdvanced.API and AucAdvanced.API.GetMarketValue then return true end
    return false
end

-- Prices from the auction addons are remembered for 30s (missing prices for 5s): Ledger and
-- Ranking value every entry, often the same item hundreds of times per refresh.
local priceCache = {}
local priceCacheCount = 0
local PRICE_TTL, PRICE_MISS_TTL = 30, 5
local LookupItemAHPrice

-- Newest AH price known in the guild (own auction addon or the shared guild price list); nil when
-- nobody in the guild has an AH price for the item. Never the vendor price.
function VM:GetItemAHPrice(itemID, itemLink)
    if not itemID or itemID == 0 then return nil end
    local key = tostring(itemID) .. "|" .. tostring(itemLink or "")
    local now = (GetTime and GetTime()) or 0
    local hit = priceCache[key]
    if hit and now < hit.untilT then
        return hit.price or nil
    end
    local price
    if self.Prices and self.Prices.GetBest then
        price = self.Prices:GetBest(itemID, itemLink)
    else
        price = (LookupItemAHPrice(itemID, itemLink))
    end
    if not hit then
        priceCacheCount = priceCacheCount + 1
        if priceCacheCount > 2000 then priceCache, priceCacheCount = {}, 1 end
    end
    priceCache[key] = { price = price or false, untilT = now + (price and PRICE_TTL or PRICE_MISS_TTL) }
    return price
end

-- New shared prices arrived: forget cached lookups
function VM:InvalidatePriceCache()
    priceCache, priceCacheCount = {}, 0
end

-- Vendor sell price (last resort when nobody in the guild has an AH price)
function VM:GetItemVendorPrice(itemID)
    local id = tonumber(itemID)
    if not id or id <= 0 or not GetItemInfo then return nil end
    local _, _, _, _, _, _, _, _, _, _, sellPrice = GetItemInfo(id)
    if type(sellPrice) == "number" and sellPrice > 0 then return sellPrice end
    return nil
end

LookupItemAHPrice = function(itemID, itemLink)

    -- 1. TradeSkillMaster (TSM_API)
    if TSM_API and TSM_API.GetCustomPriceValueFromItemString then
        local ok, price = pcall(TSM_API.GetCustomPriceValueFromItemString, "DBMarket", "i:" .. tostring(itemID))
        if ok and type(price) == "number" and price > 0 then
            return price, "TSM"
        end
    end

    -- 2. Auctionator (API v1 or classic Atr_GetAuctionBuyout)
    if Auctionator and Auctionator.API and Auctionator.API.v1 then
        local ok, price = pcall(Auctionator.API.v1.GetAuctionPriceByItemID, ADDON_NAME, itemID)
        if ok and type(price) == "number" and price > 0 then
            return price, "Auctionator"
        end
    end
    if Atr_GetAuctionBuyout then
        local ok, price = pcall(Atr_GetAuctionBuyout, itemLink or itemID)
        if ok and type(price) == "number" and price > 0 then
            return price, "Auctionator (old)"
        end
    end

    -- 3. Aux (aux.history)
    if aux and aux.history and aux.history.value then
        local ok, price = pcall(aux.history.value, itemID)
        if ok and type(price) == "number" and price > 0 then
            return price, "Aux"
        end
    end

    -- 4. Auctioneer (AucAdvanced)
    if AucAdvanced and AucAdvanced.API and AucAdvanced.API.GetMarketValue then
        local ok, price = pcall(AucAdvanced.API.GetMarketValue, itemLink or ("item:" .. tostring(itemID)))
        if ok and type(price) == "number" and price > 0 then
            return price, "Auctioneer"
        end
    end

    return nil
end
-- This client's own auction addon (no vendor price); used by the guild price list.
-- Returns price, addon name
VM.LookupOwnAHPrice = function(itemID, itemLink) return LookupItemAHPrice(itemID, itemLink) end

-- Max stack size for an item (nil when the item is not cached yet)
function VM:GetItemMaxStack(itemID, itemLink)
    if not GetItemInfo then return nil end
    local lookup = (tonumber(itemID) and tonumber(itemID) > 0) and tonumber(itemID) or itemLink
    if not lookup then return nil end
    local _, _, _, _, _, _, _, stack = GetItemInfo(lookup)
    stack = tonumber(stack)
    if stack and stack > 0 then return stack end
    return nil
end

-- A single request may hold at most 6 stacks (the Trade window limit): 6 items for unstackable gear, 6 x stack size otherwise
VM.MAX_REQUEST_STACKS = 6
function VM:GetMaxRequestQty(itemID, itemLink)
    local stack = self:GetItemMaxStack(itemID, itemLink)
    if not stack then return nil end
    return stack * VM.MAX_REQUEST_STACKS
end

-- Ledger & Ranking always value items at the current (live) AH price, so a withdrawal and a later
-- return of the same item net to 0g. The value stored with a transaction is only a fallback when
-- no current price is available.
function VM:GetValuationMode()
    return "live"
end

function VM:GetEffectiveLivePrice(itemID, itemLink, fallbackScanPrice)
    local livePrice = self:GetItemAHPrice(itemID, itemLink)
    if livePrice and livePrice > 0 then
        return livePrice
    end
    -- Nobody in the guild has an AH price: vendor price, as before the shared price list
    local vendor = self:GetItemVendorPrice(itemID)
    if vendor then return vendor end
    if fallbackScanPrice and type(fallbackScanPrice) == "number" and fallbackScanPrice > 0 then
        return fallbackScanPrice
    end
    return 0
end

function VM:CalculateMemberTotalPrice(unitAHPrice, count, rule)
    local qty = tonumber(count) or 1
    if qty <= 0 then return 0 end
    local mode = rule and rule.mode or "FREE"
    if mode == "FREE" then
        return 0
    elseif mode == "PERCENT" then
        local unit = tonumber(unitAHPrice) or 0
        if unit <= 0 then return 0 end
        local pct = tonumber(rule.percent) or 50
        -- 0% (item price rule): free, the guild pays the full value
        if pct <= 0 then return 0 end
        local rawTotal = unit * (pct / 100) * qty
        return math.max(10000, math.floor((rawTotal + 5000) / 10000) * 10000)
    else
        return math.floor((tonumber(unitAHPrice) or 0) * qty)
    end
end

-- Current server time (what scan times and synced timestamps are stored in)
function VM:ServerNow()
    return (GetServerTime and GetServerTime()) or time()
end

-- "12m", "3h 12m", "6d 14h"
function VM:FormatAgo(seconds)
    local s = math.max(0, math.floor(tonumber(seconds) or 0))
    local days = math.floor(s / 86400)
    local hours = math.floor((s % 86400) / 3600)
    local mins = math.floor((s % 3600) / 60)
    if days > 0 then return string.format("%dd %dh", days, hours) end
    if hours > 0 then return string.format("%dh %dm", hours, mins) end
    return string.format("%dm", mins)
end

function VM:FormatMoney(copper)
    if not copper then return "|cff777777N/A|r" end
    if copper == 0 then return "|cffaaaaaa0g|r" end
    local isNeg = copper < 0
    local absCopper = math.floor(math.abs(copper))
    local prefix = isNeg and "-" or ""
    if GetCoinTextureString then
        local ok, res = pcall(GetCoinTextureString, absCopper)
        if ok and res then return prefix .. res end
    end
    local g = math.floor(absCopper / 10000)
    local s = math.floor((absCopper % 10000) / 100)
    local c = absCopper % 100
    local txt = ""
    if g > 0 then txt = txt .. g .. "|cffffd700g|r " end
    if s > 0 or g > 0 then txt = txt .. s .. "|cffc0c0c0s|r " end
    txt = txt .. c .. "|cffcd7f32c|r"
    return prefix .. txt
end

function VM:FormatMoneyShort(copper)
    if not copper or copper == 0 then return "0g" end
    local isNeg = copper < 0
    local absCopper = math.floor(math.abs(copper))
    local prefix = isNeg and "-" or ""
    local g = math.floor(absCopper / 10000)
    local s = math.floor((absCopper % 10000) / 100)
    if g > 0 then
        if s > 0 and g < 100 then
            return string.format("%s%dg %ds", prefix, g, s)
        else
            return string.format("%s%dg", prefix, g)
        end
    elseif s > 0 then
        return string.format("%s%ds", prefix, s)
    else
        return string.format("%s%dc", prefix, absCopper)
    end
end

-- Plain-text currency string safe for SendChatMessage / whispers (no escape codes or textures)
function VM:FormatMoneyPlain(copper)
    if not copper or copper == 0 then return "0g" end
    local isNeg = copper < 0
    local absCopper = math.floor(math.abs(copper))
    local prefix = isNeg and "-" or ""
    local g = math.floor(absCopper / 10000)
    local s = math.floor((absCopper % 10000) / 100)
    local c = absCopper % 100
    local parts = {}
    if g > 0 then table.insert(parts, g .. "g") end
    if s > 0 then table.insert(parts, s .. "s") end
    if c > 0 and g == 0 then table.insert(parts, c .. "c") end
    if #parts == 0 then return "0g" end
    return prefix .. table.concat(parts, " ")
end

function VM:CalculateBankWealth()
    local inv = self.db and self.db.inventory or {}
    local gold = tonumber(inv.gold) or 0
    local tabsResult = {}
    local itemsTotal = 0

    if inv.tabs then
        local tabIndices = {}
        for tabIdx in pairs(inv.tabs) do
            table.insert(tabIndices, tonumber(tabIdx) or tabIdx)
        end
        table.sort(tabIndices, function(a, b) return tostring(a) < tostring(b) end)

        for _, tabIdx in ipairs(tabIndices) do
            local tabData = inv.tabs[tabIdx]
            if tabData and tabData.isPurchased ~= false and self:IsTabPurchased(tabIdx) then
                local tabItemCount = 0
                local tabVal = 0
                if tabData.items then
                    local itemKeys = {}
                    for k in pairs(tabData.items) do table.insert(itemKeys, k) end
                    table.sort(itemKeys, function(a, b) return tostring(a) < tostring(b) end)
                    for _, k in ipairs(itemKeys) do
                        local item = tabData.items[k]
                        if item then
                            local count = tonumber(item.count) or 1
                            tabItemCount = tabItemCount + count
                            local price = self:GetEffectiveLivePrice(item.itemID, item.itemLink or item.link, item.ahPrice) or 0
                            tabVal = tabVal + (price * count)
                        end
                    end
                end
                itemsTotal = itemsTotal + tabVal
                table.insert(tabsResult, {
                    index = tabIdx,
                    name = tabData.name or ("Tab " .. tabIdx),
                    itemCount = tabItemCount,
                    value = tabVal
                })
            end
        end
    end

    local total = gold + itemsTotal
    return {
        total = total,
        gold = gold,
        itemsTotal = itemsTotal,
        tabs = tabsResult
    }
end

function VM:GetTabRule(tabIndex)
    if not self.db.tabRules[tabIndex] then
        self.db.tabRules[tabIndex] = { mode = "FREE", percent = 50, updatedAt = 0 }
    else
        if not self.db.tabRules[tabIndex].percent or self.db.tabRules[tabIndex].percent <= 0 then
            self.db.tabRules[tabIndex].percent = 50
        end
    end
    return self.db.tabRules[tabIndex]
end

-- Price rule for an item in a tab: the item's own percent (officers, all tabs) wins over the tab rule;
-- a locked tab stays locked. Returns { mode, percent, item = true when the item rule applies }
function VM:GetEffectivePriceRule(tabIndex, itemID)
    local tabRule = self:GetTabRule(tonumber(tabIndex) or 1)
    if tabRule.mode == "LOCKED" then return tabRule end
    local pct = self.ItemRules and self.ItemRules:Get(itemID)
    if pct then return { mode = "PERCENT", percent = pct, item = true } end
    return tabRule
end

function VM:ComputeRuleSignature(guildName, tabIdx, rule)
    if not rule then return "" end
    local gName = tostring(guildName or GetGuildInfo("player") or self:GetActiveGuildKey() or "")
    local tIdx = tonumber(tabIdx) or 1
    local mode = tostring(rule.mode or "FREE")
    local pct = tonumber(rule.percent) or 50
    local uBy = tostring(rule.updatedBy or "")
    local uAt = tonumber(rule.updatedAt) or 0

    local str = string.format("%s:%d:%s:%d:%s:%d",
        gName, tIdx, mode, pct, uBy, uAt
    )
    local hash = 5381
    for i = 1, #str do
        hash = (hash * 33 + str:byte(i)) % 2147483647
    end
    return string.format("%x", hash)
end

--------------------------------------------------------------------------------
-- Guild Bank tab names: an officer suggests a name, the Guild Master approves it at the bank
-- (renamed in the game when possible). Until the game shows the new name, Vault Manager uses it.
--------------------------------------------------------------------------------
local function ScannedTabName(i)
    local t = VM.db and VM.db.inventory and VM.db.inventory.tabs and VM.db.inventory.tabs[i]
    local n = t and t.name
    return (n and n ~= "") and n or nil
end

function VM:GetTabDisplayName(i)
    i = tonumber(i) or 1
    local scanned = ScannedTabName(i)
    local alias = self.db and self.db.tabAliases and self.db.tabAliases[i]
    if alias and alias.name and alias.name ~= "" then
        -- The game name changed since the approval (renamed in the game): the game name wins
        if not scanned or scanned == alias.base or scanned == alias.name then
            return alias.name
        end
    end
    return scanned or ("Tab " .. i)
end

-- "Tab 2" for unnamed tabs, "Tab 2: Consumables" for named ones
function VM:FormatTabLabel(i)
    local name = self:GetTabDisplayName(i)
    if name == ("Tab " .. tostring(i)) then return name end
    return string.format("Tab %d: %s", tonumber(i) or 1, name)
end

function VM:GetPendingTabRename(i)
    local p = self.db and self.db.tabRenames and self.db.tabRenames[tonumber(i) or 0]
    return (p and p.name and p.name ~= "") and p or nil
end

-- Renaming Guild Bank tabs in the game is a Guild Master permission
function VM:CanRenameBankTab(i)
    if CanEditGuildTabInfo then
        local ok, res = pcall(CanEditGuildTabInfo, i)
        if ok and res ~= nil then return res and true or false end
    end
    return (IsGuildLeader and IsGuildLeader()) and true or false
end

function VM:ProposeTabRename(i, name)
    if not self:IsOfficer() then return end
    i = tonumber(i)
    if not i then return end
    name = strtrim(tostring(name or "")):sub(1, 16)
    self.db.tabRenames = self.db.tabRenames or {}
    local now = time()
    self.db.tabRenames[i] = { name = name, by = self:GetPlayerName(), at = now }
    if self.Comms and self.Comms.BroadcastTabRename then self.Comms:BroadcastTabRename(i) end
    if name == "" then
        self:Print(string.format("Rename suggestion for Tab %d removed.", i))
    else
        self:Print(string.format("Suggested renaming Tab %d to \"%s\". The Guild Master is asked to approve it at the Guild Bank.", i, name))
    end
    if self.UI then self.UI:RefreshAll() end
end

-- Guild Master at the bank: approve (rename in the game, use the name in Vault Manager) or reject
function VM:ResolveTabRename(i, approve)
    local p = self:GetPendingTabRename(i)
    if not p or not self:IsAdmin() then return end
    local now = time()
    if approve then
        local scanned = ScannedTabName(i)
        local renamed = false
        if SetGuildBankTabInfo and GetGuildBankTabInfo then
            local _, icon = GetGuildBankTabInfo(i)
            renamed = pcall(SetGuildBankTabInfo, i, p.name, icon)
        end
        self.db.tabAliases = self.db.tabAliases or {}
        self.db.tabAliases[i] = { name = p.name, base = scanned or ("Tab " .. i), at = now, by = self:GetPlayerName() }
        if self.Comms and self.Comms.BroadcastTabAlias then self.Comms:BroadcastTabAlias(i) end
        self:Print(string.format("Tab %d is now called \"%s\"%s.", i, p.name,
            renamed and "" or " in Vault Manager (rename it in the Guild Bank tab settings to change it in the game too)"))
    else
        self:Print(string.format("Rename of Tab %d to \"%s\" rejected.", i, p.name))
    end
    self.db.tabRenames[i] = { name = "", by = self:GetPlayerName(), at = now }
    if self.Comms and self.Comms.BroadcastTabRename then self.Comms:BroadcastTabRename(i) end
    if self.UI then self.UI:RefreshAll() end
end

function VM:SetTabRule(tabIndex, mode, percent)
    if not self:IsAdmin() then return end
    local pName = self:GetPlayerName()
    local pct = tonumber(percent) or 50
    local m = mode or "FREE"
    if m == "PERCENT" and (not pct or pct <= 0) then
        pct = 50
    end
    local guildName = GetGuildInfo("player") or self:GetActiveGuildKey() or ""
    local rule = {
        mode = m,
        percent = pct,
        updatedAt = time(),
        updatedBy = pName ~= "" and pName or UnitName("player") or "Officer",
        tampered = nil
    }
    rule.sig = self:ComputeRuleSignature(guildName, tabIndex, rule)
    self.db.tabRules[tabIndex] = rule
    if self.Comms then self.Comms:BroadcastTabRules() end
    if self.UI then self.UI:RefreshAll() end
end

function VM:IsTabPurchased(tabIdx)
    tabIdx = tonumber(tabIdx)
    if not tabIdx or tabIdx < 1 then return false end
    if GetNumGuildBankTabs then
        local liveTabs = GetNumGuildBankTabs()
        if liveTabs and liveTabs > 0 then
            return tabIdx <= liveTabs
        end
    end
    local inv = self.db and self.db.inventory
    if inv then
        if inv.numTabs and inv.numTabs > 0 then
            return tabIdx <= inv.numTabs
        end
        if inv.tabs and inv.tabs[tabIdx] then
            local t = inv.tabs[tabIdx]
            if t.isPurchased ~= nil then return t.isPurchased end
            if t.name == "Not purchased" then return false end
            return true
        end
    end
    return tabIdx == 1
end

function VM:ValidateTabRules()
    if not self.db or not self.db.tabRules then return end
    if not IsInGuild() or GetNumGuildMembers() == 0 then return end
    self:UpdateRosterCache()
    local guildName = GetGuildInfo("player") or self:GetActiveGuildKey() or ""
    local isLocalOfficer = self:IsAdmin()

    for i, rule in pairs(self.db.tabRules) do
        if rule then
            if not self:IsTabPurchased(i) then
                if rule.updatedBy == "System(TamperReset)" then
                    self.db.tabRules[i] = nil
                end
            else
                local updatedBy = tostring(rule.updatedBy or "")
                local cleanBy = updatedBy:match("^[^-]+") or updatedBy
                cleanBy = self:NormalizeName(cleanBy)

                if cleanBy ~= "" and cleanBy ~= "System(TamperReset)" and cleanBy ~= "Default" then
                    local expectedSig = self:ComputeRuleSignature(guildName, i, rule)
                    local hasInvalidSig = not rule.sig or rule.sig == "" or rule.sig ~= expectedSig

                    local foundInRoster = false
                    local isNonOfficer = false
                    local rKey = self:ResolveNameKey(self.db.rosterCache, cleanBy)
                    local rankIndex = rKey and self.db.rosterCache[rKey] or nil

                    if rankIndex == nil then
                        local total = GetNumGuildMembers() or 0
                        for j = 1, total do
                            local rName, _, rIndex = GetGuildRosterInfo(j)
                            if rName then
                                local rClean = rName:match("^[^-]+") or rName
                                if self:NormalizeName(rClean) == cleanBy then
                                    rankIndex = rIndex
                                    foundInRoster = true
                                    self.db.rosterCache[cleanBy] = rIndex or 99
                                    break
                                end
                            end
                        end
                    else
                        foundInRoster = true
                    end

                    if foundInRoster and rankIndex ~= nil then
                        if not self:IsAdminRank(rankIndex) then
                            isNonOfficer = true
                        end
                    end

                    local isTampered = false
                    if isNonOfficer then
                        isTampered = true
                    elseif hasInvalidSig then
                        if isLocalOfficer then
                            rule.sig = expectedSig
                            rule.tampered = nil
                        else
                            isTampered = true
                        end
                    end

                    if isTampered then
                        local resetRule = {
                            mode = "LOCKED",
                            percent = 50,
                            updatedAt = time(),
                            updatedBy = "System(TamperReset)",
                            tampered = true
                        }
                        resetRule.sig = self:ComputeRuleSignature(guildName, i, resetRule)
                        self.db.tabRules[i] = resetRule
                    else
                        rule.tampered = (rule.updatedBy == "System(TamperReset)") and true or nil
                    end
                end
            end
        end
    end
end

-- PENDING and APPROVED items still sitting in the bank are reserved, so nobody can request more than
-- the bank actually holds; PREPARED items have already been withdrawn
function VM:GetReservedCount(itemID, tabIndex)
    local reserved = 0
    for _, req in pairs(self.db.requests) do
        if (req.status == "APPROVED" or req.status == "PENDING") and not req.isGoldRequest and (req.itemID == itemID or req.itemName == itemID) then
            if not tabIndex or req.tab == tabIndex then
                reserved = reserved + (req.count or 0)
            end
        end
    end
    return reserved
end

function VM:GetRealmName()
    local realm = ""
    if GetNormalizedRealmName then
        local ok, r = pcall(GetNormalizedRealmName)
        if ok and type(r) == "string" and r ~= "" then
            realm = r
        end
    end
    if realm == "" and GetRealmName then
        local ok, r = pcall(GetRealmName)
        if ok and type(r) == "string" and r ~= "" then
            realm = r
        end
    end
    return realm
end

function VM:GetCharKey()
    local pName = self:GetPlayerName()
    if pName == "" then return "" end
    return pName
end

function VM:GetStoredGuildKeyForPlayer()
    if not VaultManagerDB or not VaultManagerDB.charGuilds then return nil end
    local pName = self:GetPlayerName()
    if pName == "" then return nil end

    if VaultManagerDB.charGuilds[pName] and VaultManagerDB.charGuilds[pName] ~= "" then
        local gKey = VaultManagerDB.charGuilds[pName]
        if gKey:sub(1, 1) == "-" then gKey = gKey:sub(2) end
        local ext = gKey:match("^.-%-(.+)$")
        if ext and ext ~= "" then gKey = ext end
        return strtrim(gKey)
    end

    for cKey, gKey in pairs(VaultManagerDB.charGuilds) do
        local cleanC = self:NormalizeName(cKey)
        if cleanC == pName and gKey and gKey ~= "" then
            local cleanG = gKey
            if cleanG:sub(1, 1) == "-" then cleanG = cleanG:sub(2) end
            local ext = cleanG:match("^.-%-(.+)$")
            if ext and ext ~= "" then cleanG = ext end
            cleanG = strtrim(cleanG)

            VaultManagerDB.charGuilds[pName] = cleanG
            if cKey ~= pName then
                VaultManagerDB.charGuilds[cKey] = nil
            end
            return cleanG
        end
    end
    return nil
end

function VM:NormalizeGuildKey(guildName)
    if not guildName or guildName == "" then return nil end
    local clean = strtrim(guildName)
    if clean:sub(1, 1) == "-" then clean = clean:sub(2) end
    local ext = clean:match("^.-%-(.+)$")
    if ext and ext ~= "" then clean = ext end
    clean = strtrim(clean)
    return clean ~= "" and clean or nil
end

function VM:MergeGuildData(target, source)
    if not target or not source or target == source then return target end

    -- 1. inventory (and vault / scanMetadata)
    local tScan = (target.inventory and target.inventory.lastScan) or 0
    local sScan = (source.inventory and source.inventory.lastScan) or 0
    local tHasTabs = target.inventory and target.inventory.tabs and next(target.inventory.tabs)
    local sHasTabs = source.inventory and source.inventory.tabs and next(source.inventory.tabs)

    if sScan > tScan or (not tHasTabs and sHasTabs) then
        target.inventory = source.inventory
    elseif tHasTabs and sHasTabs then
        target.inventory = target.inventory or { lastScan = 0, scannedBy = "", tabs = {} }
        target.inventory.tabs = target.inventory.tabs or {}
        for tabIdx, tabData in pairs(source.inventory.tabs) do
            if not target.inventory.tabs[tabIdx] then
                target.inventory.tabs[tabIdx] = tabData
            end
        end
    end
    target.vault = target.inventory
    target.scanMetadata = target.inventory

    -- 2. ledger & processedBankLogs
    target.ledger = target.ledger or {}
    if source.ledger then
        for id, tx in pairs(source.ledger) do
            if not target.ledger[id] then
                target.ledger[id] = tx
            end
        end
    end

    target.processedBankLogs = target.processedBankLogs or {}
    if source.processedBankLogs then
        for sig, val in pairs(source.processedBankLogs) do
            if not target.processedBankLogs[sig] then
                target.processedBankLogs[sig] = val
            end
        end
    end

    -- 3. mains & roster
    target.mains = target.mains or {}
    if source.mains then
        for char, entry in pairs(source.mains) do
            if not target.mains[char] then
                target.mains[char] = entry
            else
                local tUp = (type(target.mains[char]) == "table" and target.mains[char].updatedAt) or 0
                local sUp = (type(entry) == "table" and entry.updatedAt) or 0
                if sUp > tUp then
                    target.mains[char] = entry
                end
            end
        end
    end
    target.roster = target.mains

    -- 4. archivedMembers, memberClasses & rankNames
    target.archivedMembers = target.archivedMembers or {}
    if source.archivedMembers then
        for char, isArchived in pairs(source.archivedMembers) do
            if target.archivedMembers[char] == nil then
                target.archivedMembers[char] = isArchived
            end
        end
    end

    target.memberClasses = target.memberClasses or {}
    if source.memberClasses then
        for char, token in pairs(source.memberClasses) do
            if not target.memberClasses[char] then
                target.memberClasses[char] = token
            end
        end
    end

    target.rankNames = target.rankNames or {}
    if source.rankNames then
        for rIdx, rName in pairs(source.rankNames) do
            if not target.rankNames[rIdx] then
                target.rankNames[rIdx] = rName
            end
        end
    end

    -- 5. requests & fulfillments
    target.requests = target.requests or {}
    if source.requests then
        for id, req in pairs(source.requests) do
            if not target.requests[id] then
                target.requests[id] = req
            end
        end
    end
    target.fulfillments = target.requests

    -- 6. tabRules
    target.tabRules = target.tabRules or {}
    if source.tabRules then
        for i, rule in pairs(source.tabRules) do
            if not target.tabRules[i] then
                target.tabRules[i] = rule
            else
                local tUp = (target.tabRules[i] and target.tabRules[i].updatedAt) or 0
                local sUp = (rule and rule.updatedAt) or 0
                if sUp > tUp then
                    target.tabRules[i] = rule
                end
            end
        end
    end

    -- 7. uiPrefs
    target.uiPrefs = target.uiPrefs or {}
    if source.uiPrefs then
        for k, v in pairs(source.uiPrefs) do
            if target.uiPrefs[k] == nil then
                target.uiPrefs[k] = v
            end
        end
    end

    -- 8. bookkeeping choice (newest wins), dbEpoch
    if type(source) == "table" and (tonumber(InitBookkeeping(source).at) or 0) > (tonumber(InitBookkeeping(target).at) or 0) then
        target.bookkeeping = source.bookkeeping
    end
    target.dbEpoch = math.max(target.dbEpoch or 1, (source and source.dbEpoch) or 1)

    InitGuildSubTables(target)
    return target
end

function VM:MergeSplitBucketsForGuild(guildName)
    if not guildName or guildName == "" or not VaultManagerDB or not VaultManagerDB.guilds then
        return
    end
    local canonicalKey = self:NormalizeGuildKey(guildName)
    if not canonicalKey or canonicalKey == "" then return end

    local suffix = "-" .. canonicalKey
    local canonicalBucket = VaultManagerDB.guilds[canonicalKey]

    local keysToMerge = {}
    for k in pairs(VaultManagerDB.guilds) do
        if k ~= canonicalKey then
            local cleanK = k
            if cleanK:sub(1, 1) == "-" then cleanK = cleanK:sub(2) end
            local ext = cleanK:match("^.-%-(.+)$")
            if ext and ext ~= "" then cleanK = ext end
            cleanK = strtrim(cleanK)

            if cleanK == canonicalKey or k == suffix or (k:len() >= #suffix and k:sub(-#suffix) == suffix) then
                table.insert(keysToMerge, k)
            end
        end
    end

    for _, oldKey in ipairs(keysToMerge) do
        local oldBucket = VaultManagerDB.guilds[oldKey]
        if oldBucket then
            if not canonicalBucket then
                VaultManagerDB.guilds[canonicalKey] = oldBucket
                canonicalBucket = VaultManagerDB.guilds[canonicalKey]
            else
                self:MergeGuildData(canonicalBucket, oldBucket)
            end
            VaultManagerDB.guilds[oldKey] = nil

            if VaultManagerDB.charGuilds then
                for c, g in pairs(VaultManagerDB.charGuilds) do
                    local cleanG = g
                    if cleanG:sub(1, 1) == "-" then cleanG = cleanG:sub(2) end
                    local ext = cleanG:match("^.-%-(.+)$")
                    if ext and ext ~= "" then cleanG = ext end
                    cleanG = strtrim(cleanG)
                    if g == oldKey or cleanG == canonicalKey then
                        VaultManagerDB.charGuilds[c] = canonicalKey
                    end
                end
            end
        end
    end

    if canonicalBucket then
        InitGuildSubTables(canonicalBucket)
    end
end

function VM:MergeAllSplitBuckets()
    if not VaultManagerDB or not VaultManagerDB.guilds then return end
    local guildsToProcess = {}
    for k in pairs(VaultManagerDB.guilds) do
        if k and k ~= "" then
            local gName = k
            if gName:sub(1, 1) == "-" then gName = gName:sub(2) end
            local ext = gName:match("^.-%-(.+)$")
            if ext and ext ~= "" then gName = ext end
            gName = strtrim(gName)
            if gName ~= "" then
                guildsToProcess[gName] = true
            end
        end
    end

    for gName in pairs(guildsToProcess) do
        self:MergeSplitBucketsForGuild(gName)
    end
end

function VM:GetActiveGuildKey()
    VaultManagerDB = VaultManagerDB or {}
    VaultManagerDB.charGuilds = VaultManagerDB.charGuilds or {}
    VaultManagerDB.guilds = VaultManagerDB.guilds or {}

    local liveGuildName = GetGuildInfo("player")
    if liveGuildName and liveGuildName ~= "" then
        return self:NormalizeGuildKey(liveGuildName)
    end

    local storedKey = self:GetStoredGuildKeyForPlayer()
    if storedKey and storedKey ~= "" then
        return self:NormalizeGuildKey(storedKey)
    end

    return nil
end

function VM:SwitchGuildContext(triggerEvent)
    VaultManagerDB = VaultManagerDB or {}
    VaultManagerDB.guilds = VaultManagerDB.guilds or {}
    VaultManagerDB.charGuilds = VaultManagerDB.charGuilds or {}
    VaultManagerDB.uiPrefs = VaultManagerDB.uiPrefs or {}
    for k, v in pairs(DEFAULT_UI_PREFS) do
        if VaultManagerDB.uiPrefs[k] == nil then
            VaultManagerDB.uiPrefs[k] = v
        end
    end

    local pName = self:GetPlayerName()
    local charKey = pName

    if pName ~= "" then
        for cKey, gKey in pairs(VaultManagerDB.charGuilds) do
            local cleanC = self:NormalizeName(cKey)
            if cleanC == pName then
                local cleanG = gKey
                if cleanG:sub(1, 1) == "-" then cleanG = cleanG:sub(2) end
                local ext = cleanG:match("^.-%-(.+)$")
                if ext and ext ~= "" then cleanG = ext end
                cleanG = strtrim(cleanG)

                if not VaultManagerDB.charGuilds[pName] or VaultManagerDB.charGuilds[pName] == "" then
                    VaultManagerDB.charGuilds[pName] = cleanG
                end
                if cKey ~= pName then
                    VaultManagerDB.charGuilds[cKey] = nil
                end
            end
        end
    end

    self:MergeAllSplitBuckets()

    local liveGuildName = GetGuildInfo("player")
    local guildKey = nil

    if liveGuildName and liveGuildName ~= "" then
        local gName = strtrim(liveGuildName)
        if gName ~= "" then
            self:MergeSplitBucketsForGuild(gName)
            guildKey = self:NormalizeGuildKey(gName)
        end
    else
        local storedKey = self:GetStoredGuildKeyForPlayer()
        if storedKey and storedKey ~= "" then
            local gName = storedKey
            if gName:sub(1, 1) == "-" then gName = gName:sub(2) end
            local ext = gName:match("^.-%-(.+)$")
            if ext and ext ~= "" then gName = ext end
            gName = strtrim(gName)
            if gName ~= "" then
                self:MergeSplitBucketsForGuild(gName)
                guildKey = self:NormalizeGuildKey(gName)
            end
        end
    end

    local isLoginEvent = (triggerEvent == "ADDON_LOADED" or triggerEvent == "PLAYER_LOGIN" or triggerEvent == "PLAYER_ENTERING_WORLD")

    if not guildKey or guildKey == "" then
        if not isLoginEvent and triggerEvent == "PLAYER_GUILD_UPDATE" and not IsInGuild() then
            if charKey ~= "" then
                VaultManagerDB.charGuilds[charKey] = nil
            end
        end

        if isLoginEvent and not guildKey then
            for gK, _ in pairs(VaultManagerDB.guilds) do
                if gK and gK ~= "" then
                    local gName = gK
                    if gName:sub(1, 1) == "-" then gName = gName:sub(2) end
                    local ext = gName:match("^.-%-(.+)$")
                    if ext and ext ~= "" then gName = ext end
                    guildKey = strtrim(gName)
                    break
                end
            end
        end

        if not guildKey or guildKey == "" then
            VM.isUnguilded = true
            VM.db = {
                inventory = { lastScan = 0, scannedBy = "", tabs = {} },
                vault = { lastScan = 0, scannedBy = "", tabs = {} },
                tabRules = {},
                requests = {},
                fulfillments = {},
                ledger = {},
                processedBankLogs = {},
                mains = {},
                roster = {},
                rosterCache = {},
                memberClasses = {},
                rankNames = {},
                archivedMembers = {},
                dbEpoch = 1,
                uiPrefs = VaultManagerDB.uiPrefs,
                scanMetadata = { lastScan = 0, scannedBy = "", tabs = {} },
            }
            InitGuildSubTables(VM.db)
            if self.Minimap and self.Minimap.SyncVisibility then self.Minimap:SyncVisibility() end
            if self.UI then self.UI:RefreshAll() end
            return
        end
    end

    VM.isUnguilded = false
    if charKey ~= "" then
        VaultManagerDB.charGuilds[charKey] = guildKey
    end

    if not VaultManagerDB.guilds[guildKey] then
        if VaultManagerDB.inventory and (VaultManagerDB.inventory.lastScan > 0 or (VaultManagerDB.inventory.tabs and next(VaultManagerDB.inventory.tabs))) then
            VaultManagerDB.guilds[guildKey] = {
                dbEpoch = VaultManagerDB.dbEpoch or 1,
                inventory = VaultManagerDB.inventory,
                vault = VaultManagerDB.vault or VaultManagerDB.inventory,
                tabRules = VaultManagerDB.tabRules or {},
                requests = VaultManagerDB.requests or {},
                fulfillments = VaultManagerDB.fulfillments or VaultManagerDB.requests,
                ledger = VaultManagerDB.ledger or {},
                processedBankLogs = VaultManagerDB.processedBankLogs or {},
                mains = VaultManagerDB.mains or {},
                roster = VaultManagerDB.roster or VaultManagerDB.mains,
                rosterCache = VaultManagerDB.rosterCache or {},
                archivedMembers = VaultManagerDB.archivedMembers or {},
                activeReturn = VaultManagerDB.activeReturn,
                uiPrefs = VaultManagerDB.uiPrefs,
                scanMetadata = VaultManagerDB.scanMetadata or VaultManagerDB.inventory,
            }
            VaultManagerDB.inventory = nil
            VaultManagerDB.vault = nil
            VaultManagerDB.ledger = nil
            VaultManagerDB.requests = nil
            VaultManagerDB.fulfillments = nil
            VaultManagerDB.tabRules = nil
            VaultManagerDB.mains = nil
            VaultManagerDB.roster = nil
            VaultManagerDB.processedBankLogs = nil
            VaultManagerDB.rosterCache = nil
            VaultManagerDB.scanMetadata = nil
        else
            VaultManagerDB.guilds[guildKey] = {
                dbEpoch = 1,
                inventory = { lastScan = 0, scannedBy = "", tabs = {} },
                vault = { lastScan = 0, scannedBy = "", tabs = {} },
                tabRules = {},
                requests = {},
                fulfillments = {},
                ledger = {},
                processedBankLogs = {},
                mains = {},
                roster = {},
                rosterCache = {},
                archivedMembers = {},
                uiPrefs = VaultManagerDB.uiPrefs,
                scanMetadata = { lastScan = 0, scannedBy = "", tabs = {} },
            }
        end
        InitGuildSubTables(VaultManagerDB.guilds[guildKey])
    end

    VM.db = VaultManagerDB.guilds[guildKey]
    InitGuildSubTables(VM.db)
    self:InvalidateNameIndex()
    self:ValidateTabRules()
    if self.Ledger and self.Ledger.CleanupDuplicates then
        self.Ledger:CleanupDuplicates()
    end
    if self.Minimap and self.Minimap.SyncVisibility then
        self.Minimap:SyncVisibility()
    end
    if self.UI then self.UI:RefreshAll() end
end

-- Top-level slash command registration before UI:Init()
SLASH_VAULTMANAGER1 = "/vm"
SLASH_VAULTMANAGER2 = "/vaultmanager"
SlashCmdList["VAULTMANAGER"] = function(msg)
    local args = { strsplit(" ", strtrim(msg or "")) }
    local cmd = (args[1] or ""):lower()
    if cmd == "scan" then
        if VM.BankScanner then VM.BankScanner:ForceScan() end
        print("|cff00ccff[Vault Manager]|r Manual Guild Bank scan triggered.")
    elseif cmd == "price" then
        local id = tonumber((msg or ""):match("item:(%d+)") or args[2])
        local link = (msg or ""):match("|c%x+|Hitem:.-|h|r")
        for _, line in ipairs(VM.Prices and VM.Prices:Explain(id, link) or {}) do print("|cff00ccff[Vault Manager]|r " .. line) end
    elseif cmd == "diag" then
        local S = VM.BankScanner
        local p = function(k, v) print(string.format("  %s: |cffffff00%s|r", k, tostring(v))) end
        print("|cff00ccff[Vault Manager Diagnostics]|r")
        p("Build", VM.BUILD or ("release " .. tostring(VM:GetAddonVersion())))
        p("Item API", string.format("GetItemInfo %s, C_Item.GetItemInfo %s, GetItemInfoInstant %s, C_Item.RequestLoad %s, ChatEdit_InsertLink %s, ChatFrameUtil %s",
            tostring(GetItemInfo ~= nil), tostring(C_Item ~= nil and C_Item.GetItemInfo ~= nil), tostring(GetItemInfoInstant ~= nil),
            tostring(C_Item ~= nil and C_Item.RequestLoadItemDataByID ~= nil), tostring(ChatEdit_InsertLink ~= nil), tostring(ChatFrameUtil ~= nil)))
        p("Bank open (detected)", S and S:IsBankOpen())
        p("Bank open reason", S and S.bankOpenReason)
        p("Last bank activity (s ago)", S and S.lastBankActivityAt and string.format("%.1f", GetTime() - S.lastBankActivityAt) or "never")
        p("Scan state", S and S.scanState)
        local inv = VM.db and VM.db.inventory
        p("Vault scanned", (inv and (inv.lastScan or 0) > 0) and string.format("%s ago by %s%s", VM:FormatAgo(VM:ServerNow() - inv.lastScan),
            tostring(inv.lastScanBy or inv.scannedBy or "?"), (inv.lastSyncedFrom and inv.lastSyncedFrom ~= "") and (" via " .. inv.lastSyncedFrom) or "") or "never")
        p("Clock: server minus PC (s)", GetServerTime and tostring(GetServerTime() - time()) or "n/a")
        p("Withdrawing", VM.Fulfillment and VM.Fulfillment.isWithdrawing)
        p("Officer / Admin / GM", tostring(VM:IsOfficer()) .. " / " .. tostring(VM:IsAdmin()) .. " / " .. tostring(VM:IsGuildMaster()))
        local approver = VM.Comms and VM.Comms.GetEpochApprover and VM.Comms:GetEpochApprover()
        p("Data epoch", string.format("%s (reset approved by %s)", tostring(VM.db and VM.db.dbEpoch), approver or "|cffff5555nobody stored|r"))
        p("Player / canonical", VM:GetPlayerName() .. " / " .. VM:CanonicalActor(VM:GetPlayerName()))
        VM:UpdateRosterCache()
        local rr = VM.rosterRead
        if rr then
            local function Names(list)
                table.sort(list)
                return #list == 0 and "none" or (#list .. " (" .. table.concat(list, ", ", 1, math.min(5, #list)) .. ")")
            end
            p("Guild roster", string.format("%d of %d read, without rank: %s, kept from before: %s", rr.read, rr.total, Names(rr.noRank), Names(rr.kept)))
        end
        p("Sync protocol", "v" .. tostring(VM.VERSION))
        p("Tabs / money log index", tostring(GetNumGuildBankTabs and GetNumGuildBankTabs()) .. " / " .. tostring((MAX_GUILDBANK_TABS or 8) + 1))
        p("Comms queue (high/low)", VM.Comms and VM.Comms.GetQueueSizes and string.format("%d/%d", VM.Comms:GetQueueSizes()) or "?")
        if VM.Comms and VM.Comms.sendStats then
            local st = VM.Comms.sendStats
            local parts = {}
            for cmd, n in pairs(st.byCmd) do parts[#parts + 1] = cmd .. " " .. n end
            table.sort(parts)
            local mins = (st.since > 0) and math.max(1, math.floor((time() - st.since) / 60)) or 0
            p("Sync messages sent", string.format("%d in %d min (throttled %d): %s", st.sent, mins, st.throttled, table.concat(parts, ", ")))
        end
        if VM.Ledger and VM.Ledger.GetHeldCash then
            local me, extra, back = VM:GetPlayerName(), 0, 0
            local _, _, rest = VM.Ledger:GetPaymentCustody()
            for who, r in pairs(rest) do
                if VM:IsSameCharacter(who, me) then extra, back = extra + r.deposits, back + r.refunds end
            end
            p("Held member payments", string.format("%s (deposited beyond payments %s, refunds taken off %s)",
                VM:FormatMoneyPlain(VM.Ledger:GetHeldCash(me)), VM:FormatMoneyPlain(extra), VM:FormatMoneyPlain(back)))
        end
    elseif cmd == "cleanout" then
        if VM.Cleanout then VM.Cleanout:Open() end
    elseif cmd == "notices" then
        if VM.Notices and VM.Notices.Toggle then VM.Notices:Toggle() end
    elseif cmd == "perf" then
        if (args[2] or ""):lower() == "reset" then
            VM:ResetPerf()
            print("|cff00ccff[Vault Manager]|r Performance counters reset.")
        else
            VM:PrintPerf()
        end
    elseif cmd == "debug" then
        print("|cff00ccff[Vault Manager Debug Log (last 15)]|r")
        local startIdx = math.max(1, #VM.debugLog - 14)
        for i = startIdx, #VM.debugLog do
            print("  " .. VM.debugLog[i])
        end
    elseif cmd == "reset" then
        if VM.db and VM.db.uiPrefs then
            VM.db.uiPrefs.uiScale = 1.0
            VM.db.uiPrefs.windowPos = nil
            VM.db.uiPrefs.showMinimap = true
        end
        if VM.Minimap and VM.Minimap.ResetPosition then
            VM.Minimap:ResetPosition()
        end
        local f = _G["VaultManagerMainFrame"]
        if f then
            f:SetScale(1.0)
            f:ClearAllPoints()
            f:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
            if not f:IsShown() then
                f:Show()
            end
        end
        if VM.UI and VM.UI.RefreshAll then
            VM.UI:RefreshAll()
        end
        print("|cff00ccff[Vault Manager]|r UI scale, window position, and minimap button reset.")
    elseif cmd == "resetlocal" then
        if VM.db then
            VM.db.inventory = { lastScan = 0, scannedBy = "", tabs = {} }
            VM.db.vault = VM.db.inventory
            VM.db.ledger = {}
            VM.db.processedBankLogs = {}
            VM.db.requests = {}
            VM.db.fulfillments = VM.db.requests
        end
        print("|cff00ccff[Vault Manager]|r Local cache reset. (Not broadcasted to guild).")
        if VM.UI then VM.UI:RefreshAll() end
    elseif cmd == "resetguild" then
        -- Same two-step flow as Settings: typed confirmation, then Guild Master approval
        if VM.UI and VM.UI.ShowResetGuildConfirm then
            VM.UI:ShowResetGuildConfirm()
        else
            VM:RequestGuildReset()
        end
    else
        if VM.UI then VM.UI:Toggle() end
    end
end

local guildEventFrame = CreateFrame("Frame")
guildEventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
guildEventFrame:RegisterEvent("PLAYER_GUILD_UPDATE")
guildEventFrame:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_ENTERING_WORLD" then
        VM:UpdateRosterCache()
    end
    if event == "PLAYER_GUILD_UPDATE" and VM.SwitchGuildContext then
        VM:SwitchGuildContext(event)
    end
    if C_Timer and C_Timer.After then
        C_Timer.After(0.5, function()
            VM:UpdateRosterCache()
            if VM.SwitchGuildContext then
                VM:SwitchGuildContext(event)
            end
        end)
    else
        VM:UpdateRosterCache()
        if VM.SwitchGuildContext then
            VM:SwitchGuildContext(event)
        end
    end
end)

local rosterUpdatePending = false

local initFrame = CreateFrame("Frame")
initFrame:RegisterEvent("ADDON_LOADED")
initFrame:RegisterEvent("PLAYER_LOGIN")
initFrame:RegisterEvent("GUILD_ROSTER_UPDATE")
initFrame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and arg1 == ADDON_NAME then
        VaultManagerDB = VaultManagerDB or {}
        DeepCopyDefaults(VaultManagerDB, DEFAULT_DB)
        VaultManagerDB.guilds = VaultManagerDB.guilds or {}
        for _, gTable in pairs(VaultManagerDB.guilds) do
            InitGuildSubTables(gTable)
        end
        VM:SwitchGuildContext("ADDON_LOADED")
        VM:MigrateMainsFormat()

        -- Purge any old 0g or invalid unattributed gold ledger entries
        if VM.db.ledger then
            for id, tx in pairs(VM.db.ledger) do
                if tx and (tx.itemLink == "GOLD" or tx.itemID == 0) and (not tx.unitPriceAtTime or tx.unitPriceAtTime <= 0 or tx.count == 0) then
                    VM.db.ledger[id] = nil
                end
            end
        end

        -- v1.3.0 Migration: Purge duplicate Guild Bank log entries sharing same tab, type, player, item/gold, count, and calendar day
        if not VM.db.migrationVersion or VM.db.migrationVersion < 130 then
            if VM.db.ledger then
                local seenLogs = {}
                for id, tx in pairs(VM.db.ledger) do
                    if tx and tx.timestamp then
                        local dayKey = date("%Y-%m-%d", tx.timestamp)
                        local isGold = (tx.itemID == 0 or tx.itemLink == "GOLD")
                        local itemKey = isGold and ("GOLD:" .. tostring((tx.unitPriceAtTime or 0) * (tx.count or 1))) or ((tx.itemID and tx.itemID > 0) and tostring(tx.itemID) or tostring(tx.itemLink or "GOLD"))
                        local sig = string.format("%s:%s:%s:%s:%s:%s", tostring(tx.tab or 1), tostring(tx.type or "IN"), tostring(tx.player or ""), itemKey, tostring(tx.count or 1), dayKey)
                        if seenLogs[sig] then
                            VM.db.ledger[id] = nil
                        else
                            seenLogs[sig] = id
                        end
                    end
                end
            end
            VM.db.migrationVersion = 130
        end

        -- v1.3.1 Migration (v131): Purge duplicate Guild Bank entries within 48-hour rolling window, keeping earliest entry
        if not VM.db.migrationVersion or VM.db.migrationVersion < 131 then
            if VM.db.ledger then
                local groups = {}
                for id, tx in pairs(VM.db.ledger) do
                    if tx and tx.type == "IN" and tx.timestamp then
                        local isGold = (tx.itemID == 0 or tx.itemLink == "GOLD")
                        local itemKey = isGold and ("GOLD:" .. tostring((tx.unitPriceAtTime or 0) * (tx.count or 1))) or ((tx.itemID and tx.itemID > 0) and tostring(tx.itemID) or tostring(tx.itemLink or tx.itemName or "GOLD"))
                        local groupKey = string.format("%s:%s:%s:%s:%d", tostring(tx.tab or 1), tostring(tx.type), tostring(tx.player or ""), itemKey, tonumber(tx.count or 1))
                        groups[groupKey] = groups[groupKey] or {}
                        table.insert(groups[groupKey], { id = id, tx = tx })
                    end
                end

                for _, entries in pairs(groups) do
                    table.sort(entries, function(a, b) return (a.tx.timestamp or 0) < (b.tx.timestamp or 0) end)
                    local kept = {}
                    for _, entry in ipairs(entries) do
                        local isDuplicate = false
                        for _, keptTx in ipairs(kept) do
                            if math.abs((entry.tx.timestamp or 0) - (keptTx.timestamp or 0)) <= 172800 then
                                isDuplicate = true
                                break
                            end
                        end
                        if isDuplicate then
                            VM.db.ledger[entry.id] = nil
                        else
                            table.insert(kept, entry.tx)
                        end
                    end
                end
            end
            VM.db.migrationVersion = 131
        end

        -- 48-hour rolling ledger duplication cleanup across all transaction types
        if VM.Ledger and VM.Ledger.CleanupDuplicates then
            VM.Ledger:CleanupDuplicates()
        end
    elseif event == "PLAYER_LOGIN" then
        if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
            C_ChatInfo.RegisterAddonMessagePrefix(VM.PREFIX)
        elseif RegisterAddonMessagePrefix then
            RegisterAddonMessagePrefix(VM.PREFIX)
        end

        VM:SwitchGuildContext("PLAYER_LOGIN")
        if VM.Ledger and VM.Ledger.CleanupDuplicates then
            VM.Ledger:CleanupDuplicates()
        end
        -- Officers: book a tab purchase only once (also cleans up older double entries)
        if C_Timer and C_Timer.After then
            C_Timer.After(20, function()
                if VM.db and VM.Ledger and VM.Ledger.MergeUnattributedDuplicates then
                    pcall(function() VM.Ledger:MergeUnattributedDuplicates() end)
                end
                if VM.db and VM.Ledger and VM.Ledger.MergeTabPurchaseDuplicates then
                    pcall(function() VM.Ledger:MergeTabPurchaseDuplicates() end)
                end
                if VM.db and VM.Ledger and VM.Ledger.ReconcileHeldDeposits then
                    pcall(function() VM.Ledger:ReconcileHeldDeposits() end)
                end
            end)
        end

        if IsInGuild() then
            if C_GuildInfo and C_GuildInfo.GuildRoster then
                C_GuildInfo.GuildRoster()
            elseif GuildRoster then
                GuildRoster()
            end
        end

        VM.BankScanner:Init()
        VM.Comms:Init()
        VM.Fulfillment:Init()
        if VM.Needs then VM.Needs:Init() end
        VM.UI:Init()
        pcall(function() VM:InstallPerfProbes() end)

        if VM.Ledger and VM.Ledger.CompactMonthlyHistory then
            VM.Ledger:CompactMonthlyHistory()
        end

        if VM.BUILD then
            print("|cff00ccff[Vault Manager]|r Loaded (build " .. tostring(VM.BUILD) .. "). Type |cffffff00/vm|r to open.")
        end
    elseif event == "GUILD_ROSTER_UPDATE" then
        -- true = something changed in the guild (promotion, join, leave) and this client's roster is outdated
        if arg1 == true then VM:RequestRoster() end
        if not rosterUpdatePending then
            rosterUpdatePending = true
            local function HandleRosterUpdate()
                rosterUpdatePending = false
                if VM.isUnguilded and IsInGuild() and VM.SwitchGuildContext then
                    VM:SwitchGuildContext("GUILD_ROSTER_UPDATE")
                end
                VM:UpdateRosterCache()
                VM:ValidateTabRules()
                VM:SyncOfficerRanksFromGame()
                local f = _G["VaultManagerMainFrame"]
                if f and f:IsShown() and VM.UI then
                    VM.UI:RefreshAll()
                end
            end
            if C_Timer and C_Timer.After then
                C_Timer.After(0.5, HandleRosterUpdate)
            else
                HandleRosterUpdate()
            end
        end
    end
end)
