local _, VM = ...
VM.Ledger = {}
local Ledger = VM.Ledger

-- One category for everything the guild pays. RAID / MEMBER / TABS were separate up to 2.0.2: the codes
-- stay valid in saved data and sync (older clients only know these), but all show as "Guild expense".
-- New entries use GUILD_EXPENSE.
Ledger.GUILD_EXPENSE = "MEMBER"
Ledger.GUILD_CATEGORY_LABELS = {
    RAID = "Guild expense",
    MEMBER = "Guild expense",
    TABS = "Guild expense",
    CLEANOUT = "Clean-out",
}

function Ledger:NormalizeGuildCategory(cat)
    if not cat or cat == "" then return nil end
    local u = strupper(strtrim(tostring(cat)))
    if u == "RAID" or u == "RAIDS" then return "RAID" end
    if u == "MEMBER" or u == "MEMBERS" then return "MEMBER" end
    if u == "TAB" or u == "TABS" then return "TABS" end
    -- Items cleared out of the bank and sold to a vendor (not offered in the category pickers)
    if u == "CLEANOUT" or u == "CLEAN-OUT" then return "CLEANOUT" end
    return nil
end

function Ledger:GetGuildCategoryLabel(cat)
    local norm = self:NormalizeGuildCategory(cat)
    return norm and self.GUILD_CATEGORY_LABELS[norm] or nil
end

local function GenerateTxID(prefix)
    return string.format("%s_%d_%d", prefix, time(), math.random(10000, 99999))
end

function Ledger:RecordFulfillment(req, officerName, customTimestamp)
    -- The member is charged the price locked at approval (the same amount CoD/Trade asks them to pay)
    local livePrice = VM:GetEffectiveLivePrice(req.itemID, req.itemLink, req.priceAtRequest or req.quotedUnitPrice)
    local unitAH = (tonumber(req.priceAtRequest) and tonumber(req.priceAtRequest) > 0) and tonumber(req.priceAtRequest) or livePrice
    local qty = tonumber(req.count) or 1
    local rule = { mode = req.priceMode or "FREE", percent = req.pricePercent or 50 }
    local totalCharged = (req.quotedTotalPrice ~= nil) and tonumber(req.quotedTotalPrice) or VM:CalculateMemberTotalPrice(unitAH, qty, rule)
    if rule.mode == "FREE" then totalCharged = 0 end
    livePrice = unitAH
    local unitCharged = (qty > 0) and math.floor(totalCharged / qty) or totalCharged

    local now = time()
    local txTimestamp = customTimestamp or now
    -- rawSender = who physically took it out of the bank (the officer), so the bank-log dedupe matches the
    -- officer's log line and never swallows the member's own later withdrawals of the same item
    local mover = VM:NormalizeName((req.preparedBy and req.preparedBy ~= "") and req.preparedBy or officerName)
    if mover == "" then mover = VM:NormalizeName(req.requester) end
    local tx = {
        id = GenerateTxID("OUT"),
        type = "OUT",
        player = VM:NormalizeName(req.requester),
        rawSender = mover,
        attributedTo = VM:NormalizeName(req.requester),
        itemID = req.itemID,
        itemLink = req.itemLink,
        itemName = req.itemName,
        count = qty,
        unitPriceAtTime = livePrice,
        chargedUnitPrice = unitCharged,
        chargedTotalPrice = totalCharged,
        priceMode = req.priceMode,
        pricePercent = req.pricePercent,
        guildCategory = (not req.isGoldRequest) and self:NormalizeGuildCategory(req.guildCategory) or nil,
        isFFA = (req.priceMode == "FREE"),
        tab = req.tab,
        timestamp = txTimestamp,
        updatedAt = now,
        officer = VM:NormalizeName(officerName),
        source = "REQUEST",
        status = "pending_confirmation",
        fulfillmentId = req.id,
        withdrawnBy = VM:NormalizeName(officerName),
        recipient = VM:NormalizeName(req.requester),
        isManual = false,
        deleted = false
    }

    VM.db.ledger[tx.id] = tx
    VM.Comms:BroadcastTransaction(tx)
    return tx
end

function Ledger:RecordGoldFulfillment(req, officerName, customTimestamp)
    local amount = tonumber(req.goldAmount or req.quotedTotalPrice or req.quotedUnitPrice) or 0
    if amount <= 0 then return nil end
    if req.priceMode == "NEED_PAYOUT" then return self:RecordNeedPayout(req, officerName, customTimestamp) end

    local now = time()
    local txTimestamp = customTimestamp or now
    local requesterNorm = VM:NormalizeName(req.requester)
    local guildCat = self:NormalizeGuildCategory(req.guildCategory) or self.GUILD_EXPENSE
    local mover = VM:NormalizeName((req.preparedBy and req.preparedBy ~= "") and req.preparedBy or officerName)
    if mover == "" then mover = requesterNorm end
    local tx = {
        id = GenerateTxID("GOLD_OUT"),
        type = "OUT",
        player = "GUILD",
        rawSender = mover,
        attributedTo = "GUILD",
        guildCategory = guildCat,
        itemID = 0,
        itemLink = "GOLD",
        itemName = "Gold Withdrawal",
        count = 1,
        unitPriceAtTime = amount,
        chargedUnitPrice = amount,
        chargedTotalPrice = amount,
        note = req.reason or "",
        timestamp = txTimestamp,
        updatedAt = now,
        officer = VM:NormalizeName(officerName),
        source = "GOLD_REQUEST",
        fulfillmentId = req.id,
        recipient = requesterNorm,
        isFFA = false,
        isManual = false,
        deleted = false
    }

    VM.db.ledger[tx.id] = tx
    VM.Comms:BroadcastTransaction(tx)
    return tx
end

-- Guild Needs payout: gold paid to a member for items the guild needed. Charged to that member, so the
-- member keeps only the unpaid part of the item's value as contribution. rawSender = the officer who
-- withdrew the gold, so the officer's money log line is matched and not booked again.
function Ledger:RecordNeedPayout(req, officerName, customTimestamp)
    local amount = tonumber(req.goldAmount or req.quotedTotalPrice) or 0
    if amount <= 0 then return nil end
    for _, ex in pairs(VM.db.ledger) do
        if ex.source == "NEED_PAYOUT" and ex.fulfillmentId == req.id and not ex.deleted then return ex end
    end
    local now = time()
    local member = VM:NormalizeName(req.requester)
    local mover = VM:NormalizeName((req.preparedBy and req.preparedBy ~= "") and req.preparedBy or officerName)
    if mover == "" then mover = VM:GetPlayerName() end
    local tx = {
        id = GenerateTxID("GOLD_OUT"),
        type = "OUT",
        player = member,
        rawSender = mover,
        attributedTo = member,
        itemID = 0,
        itemLink = "GOLD",
        itemName = "Gold Withdrawal",
        count = 1,
        unitPriceAtTime = amount,
        chargedUnitPrice = amount,
        chargedTotalPrice = amount,
        note = req.reason or "Guild need payout",
        timestamp = customTimestamp or now,
        updatedAt = now,
        officer = VM:NormalizeName(officerName),
        source = "NEED_PAYOUT",
        fulfillmentId = req.id,
        recipient = member,
        isFFA = false,
        isManual = false,
        deleted = false
    }
    VM.db.ledger[tx.id] = tx
    VM.Comms:BroadcastTransaction(tx)
    return tx
end

-- Write off a PREPARED request when the responsible officer has left the guild (100% AH / gold charged to departed officer)
function Ledger:RecordWriteOff(req, officerName)
    if not req then return nil end
    local departedOfficer = VM:NormalizeName(req.preparedBy or req.approvedBy or "")
    if departedOfficer == "" then return nil end

    local now = time()
    local reqName = VM:NormalizeName(req.requester or "Unknown")
    local tx

    if req.isGoldRequest then
        local amount = tonumber(req.goldAmount or req.quotedTotalPrice or req.quotedUnitPrice) or 0
        if amount <= 0 then return nil end
        tx = {
            id = GenerateTxID("GOLD_WO"),
            type = "OUT",
            player = departedOfficer,
            rawSender = departedOfficer,
            attributedTo = departedOfficer,
            itemID = 0,
            itemLink = "GOLD",
            itemName = "Gold Write-Off",
            count = 1,
            unitPriceAtTime = amount,
            chargedUnitPrice = amount,
            chargedTotalPrice = amount,
            note = string.format("Write-off: unfulfilled gold request for %s", reqName),
            timestamp = now,
            updatedAt = now,
            officer = VM:NormalizeName(officerName),
            source = "WRITE_OFF",
            fulfillmentId = req.id,
            recipient = departedOfficer,
            isFFA = false,
            isManual = false,
            deleted = false
        }
    else
        local qty = tonumber(req.count) or 1
        local fullUnit = VM:GetEffectiveLivePrice(req.itemID, req.itemLink, req.priceAtRequest or req.quotedUnitPrice)
        local fullTotal = fullUnit * qty
        tx = {
            id = GenerateTxID("OUT_WO"),
            type = "OUT",
            player = departedOfficer,
            rawSender = departedOfficer,
            attributedTo = departedOfficer,
            itemID = req.itemID,
            itemLink = req.itemLink,
            itemName = req.itemName,
            count = qty,
            unitPriceAtTime = fullUnit,
            chargedUnitPrice = fullUnit,
            chargedTotalPrice = fullTotal,
            priceMode = "WRITE_OFF",
            isFFA = false,
            tab = req.tab,
            note = string.format("Write-off: unfulfilled request for %s", reqName),
            timestamp = now,
            updatedAt = now,
            officer = VM:NormalizeName(officerName),
            source = "WRITE_OFF",
            fulfillmentId = req.id,
            recipient = departedOfficer,
            isManual = false,
            deleted = false
        }
    end

    VM.db.ledger[tx.id] = tx
    VM.Comms:BroadcastTransaction(tx)
    return tx
end

-- General officer guild expense / write-off under GUILD
function Ledger:RecordGuildExpense(copperAmount, guildCategory, note, actorName)
    if not VM:IsOfficer() then return nil end
    local amount = math.floor(tonumber(copperAmount) or 0)
    if amount <= 0 then return nil end

    local now = time()
    local cat = self:NormalizeGuildCategory(guildCategory) or self.GUILD_EXPENSE
    local actor = (actorName and actorName ~= "") and VM:NormalizeName(actorName) or VM:GetPlayerName()
    local tx = {
        id = GenerateTxID("GOLD_EXP"),
        type = "OUT",
        player = "GUILD",
        rawSender = actor,
        attributedTo = "GUILD",
        guildCategory = cat,
        itemID = 0,
        itemLink = "GOLD",
        itemName = "Guild Expense",
        count = 1,
        unitPriceAtTime = amount,
        chargedUnitPrice = amount,
        chargedTotalPrice = amount,
        note = strtrim(tostring(note or "")),
        timestamp = now,
        updatedAt = now,
        officer = VM:GetPlayerName(),
        source = "GUILD_EXPENSE",
        isFFA = false,
        isManual = true,
        deleted = false
    }

    VM.db.ledger[tx.id] = tx
    VM.Comms:BroadcastTransaction(tx)
    if VM.UI then VM.UI:RefreshAll() end
    return tx
end

-- Automatic Guild Bank Tab purchase booking under GUILD with 48h duplicate protection
function Ledger:RecordTabPurchase(copperAmount, buyerName, customTimestamp, tabNumber)
    local amount = math.floor(tonumber(copperAmount) or 0)
    if amount <= 0 then return nil end

    local now = time()
    local txTimestamp = customTimestamp or now
    for _, exTx in pairs(VM.db.ledger or {}) do
        if not exTx.deleted and exTx.source == "TAB_PURCHASE" then
            local exCopper = (exTx.unitPriceAtTime or 0) * (exTx.count or 1)
            if exCopper == amount and math.abs((exTx.timestamp or 0) - txTimestamp) <= 172800 then
                return exTx
            end
        end
    end

    local actor = (buyerName and buyerName ~= "") and VM:NormalizeName(buyerName) or "GUILD"
    local noteStr = tabNumber and ("Guild Bank Tab " .. tostring(tabNumber)) or "New Guild Bank Tab"
    local tx = {
        id = GenerateTxID("GOLD_TAB"),
        type = "OUT",
        player = "GUILD",
        rawSender = actor,
        attributedTo = "GUILD",
        guildCategory = self.GUILD_EXPENSE,
        itemID = 0,
        itemLink = "GOLD",
        itemName = "Guild Bank Tab Purchase",
        count = 1,
        unitPriceAtTime = amount,
        chargedUnitPrice = amount,
        chargedTotalPrice = amount,
        note = noteStr,
        timestamp = txTimestamp,
        updatedAt = now,
        officer = VM:GetPlayerName(),
        source = "TAB_PURCHASE",
        isFFA = false,
        isManual = false,
        deleted = false
    }

    VM.db.ledger[tx.id] = tx
    VM.Comms:BroadcastTransaction(tx)
    return tx
end

-- A Guild Bank tab purchase can also show up as a plain gold withdrawal (money log line of the buyer,
-- or an older client's copy). Such a withdrawal of exactly the tab cost within 2h of a TAB_PURCHASE,
-- booked on GUILD or on the buyer, is the same event: it is deleted (synced tombstone, so the bank log
-- line counts as consumed and is not imported again).
local TAB_DUP_SKIP_SOURCES = {
    TAB_PURCHASE = true, GOLD_REQUEST = true, GUILD_EXPENSE = true, MANUAL = true, MANUAL_GOLD = true,
    MANUAL_ASSIGN = true, MANUAL_ASSIGN_PAYMENT = true, PAYMENT = true, DEBT_WRITEOFF = true,
    WRITE_OFF = true, TRANSFER = true, NEED_PAYOUT = true,
}
-- A bank log entry booked before the client knew the character's name gets the name from the log.
-- An officer's manual assignment (player) is kept; only the log name (rawSender) is filled in.
function Ledger:AttributeLogEntry(tx, name)
    if not tx or not name or name == "" then return end
    tx.rawSender = name
    if VM:NormalizeName(tx.player) == "UNATTRIBUTED" then
        tx.player = name
        tx.attributedTo = name
    end
    tx.updatedAt = time()
    VM:LogDebug(string.format("Unattributed log entry %s named: %s", tostring(tx.id), tostring(name)))
    if VM.Comms and VM.Comms.BroadcastTransaction then VM.Comms:BroadcastTransaction(tx) end
end

-- Older builds booked a log line twice when the name loaded between two scans: once unattributed
-- and once with the name. The named copy stays (an officer's assignment on the unnamed one wins).
-- Gold from the money log: plain deposits/withdrawals, or deposits booked as a transfer of held payments
local function IsMoneyLogEntry(tx)
    return tx.source == "BANK_MONEY_LOG" or tx.source == "TRANSFER"
end

local function LogEntryAmountKey(tx)
    if IsMoneyLogEntry(tx) then
        return "G:" .. tostring((tonumber(tx.unitPriceAtTime) or 0) * (tonumber(tx.count) or 1))
    end
    return "I:" .. tostring(VM:NormalizeItemKey(tx.itemID, tx.itemLink, tx.itemName)) .. ":" .. tostring(tonumber(tx.count) or 1)
end

function Ledger:MergeUnattributedDuplicates()
    if not VM:IsOfficer() or not VM.db or not VM.db.ledger then return 0 end
    local LOG = { BANK_LOG = true, FFA_SCAN = true, BANK_MONEY_LOG = true }
    local unnamed, named = {}, {}
    for _, tx in pairs(VM.db.ledger) do
        if not tx.deleted and not tx.voided and (LOG[tx.source or ""] or tx.source == "TRANSFER") and tx.timestamp
            and not self:IsHeldSettlement(tx) then
            local actor = VM:CanonicalActor(tx.rawSender or tx.player)
            if actor == "UNATTRIBUTED" then
                if LOG[tx.source or ""] then unnamed[#unnamed + 1] = tx end
            elseif actor ~= "GUILD" then
                named[#named + 1] = tx
            end
        end
    end
    if #unnamed == 0 or #named == 0 then return 0 end
    table.sort(unnamed, function(a, b) return tostring(a.id) < tostring(b.id) end)
    table.sort(named, function(a, b) return tostring(a.id) < tostring(b.id) end)
    local used, removed, now = {}, 0, time()
    for _, u in ipairs(unnamed) do
        local uKey, uDir = LogEntryAmountKey(u), VM:NormalizeAction(u.type)
        for _, n in ipairs(named) do
            if not used[n] and IsMoneyLogEntry(n) == IsMoneyLogEntry(u)
                and VM:NormalizeAction(n.type) == uDir and LogEntryAmountKey(n) == uKey
                and math.abs((n.timestamp or 0) - (u.timestamp or 0)) <= 7200 and not n.pairId then
                used[n] = true
                local keep, drop = n, u
                if VM:NormalizeName(u.player) ~= "UNATTRIBUTED" then
                    -- An officer assigned the unnamed copy: keep that assignment, name it from the log
                    keep, drop = u, n
                    keep.rawSender = VM:CanonicalActor(n.rawSender or n.player)
                    keep.updatedAt = now
                    VM.Comms:BroadcastTransaction(keep)
                end
                drop.deleted, drop.updatedAt = true, now
                VM.Comms:BroadcastTransaction(drop)
                removed = removed + 1
                VM:LogDebug(string.format("Unattributed duplicate removed: %s (kept %s)", tostring(drop.id), tostring(keep.id)))
                break
            end
        end
    end
    return removed
end

function Ledger:MergeTabPurchaseDuplicates()
    if not VM:IsOfficer() or not VM.db or not VM.db.ledger then return 0 end
    local function Amount(tx) return (tonumber(tx.unitPriceAtTime) or 0) * (tonumber(tx.count) or 1) end
    local function IsGoldOut(tx)
        return not tx.deleted and not tx.voided and not tx.isDerived and VM:NormalizeAction(tx.type) == "OUT"
            and (tonumber(tx.itemID) == 0 or tx.itemLink == "GOLD")
    end

    -- Tab purchases, the most complete entry (category + note) first
    local tabs = {}
    for _, tx in pairs(VM.db.ledger) do
        if tx.source == "TAB_PURCHASE" and IsGoldOut(tx) then tabs[#tabs + 1] = tx end
    end
    if #tabs == 0 then return 0 end
    table.sort(tabs, function(a, b)
        local sa = (a.guildCategory and 2 or 0) + ((a.note and a.note ~= "") and 1 or 0)
        local sb = (b.guildCategory and 2 or 0) + ((b.note and b.note ~= "") and 1 or 0)
        if sa ~= sb then return sa > sb end
        if (a.timestamp or 0) ~= (b.timestamp or 0) then return (a.timestamp or 0) < (b.timestamp or 0) end
        return tostring(a.id) < tostring(b.id)
    end)

    local now, removed = time(), 0
    local function Remove(tx, keep)
        tx.deleted, tx.updatedAt = true, now
        VM.Comms:BroadcastTransaction(tx)
        removed = removed + 1
        VM:LogDebug(string.format("Tab purchase duplicate removed: %s (%s) = %s", tostring(tx.id), tostring(tx.source), tostring(keep.id)))
    end

    -- 1) The same purchase recorded twice as TAB_PURCHASE (e.g. by two clients or two log lines)
    local kept = {}
    for _, tab in ipairs(tabs) do
        local dup
        for _, k in ipairs(kept) do
            if Amount(k) == Amount(tab) and math.abs((k.timestamp or 0) - (tab.timestamp or 0)) <= 7200 then
                dup = k
                break
            end
        end
        if dup then Remove(tab, dup) else kept[#kept + 1] = tab end
    end

    -- 2) The same purchase as a plain gold withdrawal on GUILD or on the buyer
    for _, tab in ipairs(kept) do
        local amount = Amount(tab)
        local buyer = VM:CanonicalActor(tab.rawSender or "")
        for _, tx in pairs(VM.db.ledger) do
            if tx ~= tab and IsGoldOut(tx) and Amount(tx) == amount
                and math.abs((tx.timestamp or 0) - (tab.timestamp or 0)) <= 7200 then
                local p = VM:NormalizeName(tx.player)
                local actor = VM:CanonicalActor(tx.rawSender or tx.player)
                if TAB_DUP_SKIP_SOURCES[tx.source or ""] then
                    VM:LogDebug(string.format("Tab purchase: kept %s (source %s)", tostring(tx.id), tostring(tx.source)))
                elseif p == "GUILD" or (buyer ~= "" and actor == buyer) then
                    Remove(tx, tab)
                    break
                end
            end
        end
    end
    if removed > 0 and VM.UI then VM.UI:RefreshAll() end
    return removed
end

-- Member payment received by an officer (Mail CoD / Trade / manual) credited to the payer at delivery.
-- tx.officer is the holder of the gold; their later Guild Bank deposit is booked as TRANSFER.
-- txID: optional fixed id, so several officers recording the same payment create one entry
function Ledger:RecordPayment(payerName, copperAmount, holderName, method, note, fulfillmentId, txID)
    local amount = math.floor(tonumber(copperAmount) or 0)
    if amount <= 0 then return nil end
    local payer = VM:NormalizeName(payerName)
    if payer == "" then return nil end
    local now = time()
    local methodLabel = (method == "MAIL" and "CoD payment") or (method == "TRADE" and "Trade payment") or "Payment"
    local tx = {
        id = txID or GenerateTxID("PAY"),
        type = "IN",
        player = payer,
        rawSender = payer,
        attributedTo = payer,
        itemID = 0,
        itemLink = "GOLD",
        itemName = "Gold Deposit",
        count = 1,
        unitPriceAtTime = amount,
        chargedUnitPrice = 0,
        note = note or (fulfillmentId and "" or methodLabel),
        timestamp = now,
        updatedAt = now,
        -- Full name while the roster still knows it (UnitName often gives only the first word)
        officer = VM:CanonicalActor(holderName or VM:GetPlayerName()),
        source = "PAYMENT",
        fulfillmentId = fulfillmentId,
        isFFA = false,
        isManual = false,
        deleted = false
    }
    VM.db.ledger[tx.id] = tx
    VM.Comms:BroadcastTransaction(tx)
    if VM.UI then VM.UI:RefreshAll() end
    return tx
end

-- Payments + debt write-offs recorded against a request (used to compute what a member still owes)
-- Per-request index of the Ledger in one pass: payments + write-offs (settled), and the request
-- charge (active / cancelled). Rebuilt at most once per frame and whenever the Ledger changes
-- (Ledger:InvalidateRequestIndex, called on every broadcast and received transaction). Used for
-- debt, refunds and the Requests tab, which otherwise scanned the whole Ledger per request.
local reqIndex, reqIndexAt, reqIndexLedger = nil, nil, nil

function Ledger:InvalidateRequestIndex()
    reqIndex = nil
end

-- The same delivery booked twice under different ids: an officer closed a request by hand (Complete on an
-- approved request) on a PC that never got the delivery from another PC, and the original entries arrive
-- later. Keeps one request charge (lowest id) and drops payments of the same amount beyond what the
-- request costs. Dropped copies become local tombstones (dupOf, never broadcast), the same on every client.
function Ledger:ResolveRequestDuplicates(reqID)
    if not reqID or not VM.db or not VM.db.ledger then return 0 end
    local charges, payments = {}, {}
    for _, tx in pairs(VM.db.ledger) do
        if type(tx) == "table" and tx.fulfillmentId == reqID and not tx.deleted and not tx.voided and not tx.dupOf then
            if tx.source == "REQUEST" and tx.type == "OUT" then table.insert(charges, tx)
            elseif tx.source == "PAYMENT" and tx.type == "IN" then table.insert(payments, tx) end
        end
    end
    local byId = function(a, b) return tostring(a.id) < tostring(b.id) end
    local dropped = 0
    table.sort(charges, byId)
    for i = 2, #charges do
        charges[i].deleted = true
        charges[i].dupOf = charges[1].id
        dropped = dropped + 1
    end
    local due = charges[1] and tonumber(charges[1].chargedTotalPrice) or nil
    if due and #payments > 1 then
        table.sort(payments, byId)
        local paid = 0
        for _, p in ipairs(payments) do paid = paid + (p.unitPriceAtTime or 0) * (p.count or 1) end
        for i = #payments, 2, -1 do
            if paid <= due then break end
            local p = payments[i]
            local amt = (p.unitPriceAtTime or 0) * (p.count or 1)
            for j = 1, i - 1 do
                local q = payments[j]
                if not q.dupOf and (q.unitPriceAtTime or 0) * (q.count or 1) == amt then
                    p.deleted = true
                    p.dupOf = q.id
                    paid = paid - amt
                    dropped = dropped + 1
                    break
                end
            end
        end
    end
    if dropped > 0 then
        reqIndex = nil
        VM:LogDebug(string.format("ResolveRequestDuplicates: %s dropped %d duplicate entries", tostring(reqID), dropped))
    end
    return dropped
end

function Ledger:GetRequestIndex()
    local now = (GetTime and GetTime()) or 0
    local ledger = VM.db and VM.db.ledger
    if reqIndex and reqIndexAt == now and reqIndexLedger == ledger then return reqIndex end
    local settled, active, cancelled = {}, {}, {}
    for _, tx in pairs(ledger or {}) do
        local rid = tx and tx.fulfillmentId
        if rid then
            if not tx.deleted and tx.type == "IN" and (tx.source == "PAYMENT" or tx.source == "DEBT_WRITEOFF") then
                settled[rid] = (settled[rid] or 0) + (tx.unitPriceAtTime or 0) * (tx.count or 1)
            elseif tx.source == "REQUEST" and tx.type == "OUT" then
                if not tx.deleted and not tx.voided then
                    active[rid] = tx
                    cancelled[rid] = nil
                elseif not active[rid] then
                    cancelled[rid] = true
                end
            end
        end
    end
    reqIndex = { settled = settled, active = active, cancelled = cancelled }
    reqIndexAt, reqIndexLedger = now, ledger
    return reqIndex
end

function Ledger:GetSettledForRequest(reqID)
    if not reqID or not VM.db or not VM.db.ledger then return 0 end
    return self:GetRequestIndex().settled[reqID] or 0
end

-- Unpaid trade written off: the member is credited (debt cleared, visible as [UNPAID]) and the loss
-- is booked on GUILD under the Member category, keeping the ledger zero-sum.
function Ledger:RecordDebtWriteOff(req, copperAmount, officerName)
    local amount = math.floor(tonumber(copperAmount) or 0)
    if not req or amount <= 0 then return nil end
    local now = time()
    local member = VM:NormalizeName(req.requester)
    local officer = VM:NormalizeName(officerName or VM:GetPlayerName())
    local memberTx = {
        id = GenerateTxID("GOLD_DEBT"),
        type = "IN",
        player = member,
        rawSender = member,
        attributedTo = member,
        itemID = 0,
        itemLink = "GOLD",
        itemName = "Gold Deposit",
        count = 1,
        unitPriceAtTime = amount,
        chargedUnitPrice = 0,
        note = "",
        timestamp = now,
        updatedAt = now,
        officer = officer,
        source = "DEBT_WRITEOFF",
        fulfillmentId = req.id,
        isFFA = false,
        isManual = false,
        deleted = false
    }
    local guildTx = {
        id = GenerateTxID("GOLD_DEBT_OUT"),
        type = "OUT",
        player = "GUILD",
        rawSender = member,
        attributedTo = "GUILD",
        guildCategory = self.GUILD_EXPENSE,
        itemID = 0,
        itemLink = "GOLD",
        itemName = "Gold Withdrawal",
        count = 1,
        unitPriceAtTime = amount,
        chargedUnitPrice = amount,
        chargedTotalPrice = amount,
        note = "",
        timestamp = now,
        updatedAt = now,
        officer = officer,
        source = "DEBT_WRITEOFF",
        fulfillmentId = req.id,
        isFFA = false,
        isManual = false,
        deleted = false
    }
    VM.db.ledger[memberTx.id] = memberTx
    VM.db.ledger[guildTx.id] = guildTx
    VM.Comms:BroadcastTransaction(memberTx)
    VM.Comms:BroadcastTransaction(guildTx)
    return memberTx, guildTx
end

-- Unpaid amounts per main: written-off debt (from the ledger) plus outstanding debt on delivered requests
function Ledger:GetUnpaidByMain()
    local result = {}
    local function Add(name, amt)
        local n = VM:NormalizeName(name)
        if n == "" or amt <= 0 then return end
        local main = VM:GetMainFor(n)
        result[main] = result[main] or { writtenOff = 0, outstanding = 0 }
        return result[main]
    end
    for _, tx in pairs(VM.db.ledger or {}) do
        if tx and not tx.deleted and tx.source == "DEBT_WRITEOFF" and tx.type == "IN" then
            local amt = (tx.unitPriceAtTime or 0) * (tx.count or 1)
            local e = Add(tx.player, amt)
            if e then e.writtenOff = e.writtenOff + amt end
        end
    end
    if VM.Fulfillment and VM.Fulfillment.GetOwedAmount then
        for _, req in pairs(VM.db.requests or {}) do
            local owed = VM.Fulfillment:GetOwedAmount(req)
            if owed > 0 then
                local e = Add(req.requester, owed)
                if e then e.outstanding = e.outstanding + owed end
            end
        end
    end
    return result
end

local DEPOSIT_TIME_SLACK = 3600 -- the bank log only gives whole hours

-- Gold received from a member since this date (2027-01-01) is only settled by a deposit made after it. Older
-- payments keep the earlier rule (any deposit counts), so long settled history does not show as held again.
local DEPOSIT_ORDER_SINCE = 1798761600

-- Can a deposit made at this time contain this open payment (an entry of holders[x].open)?
local function DepositCanSettle(open, depositAt)
    return not open.after or depositAt >= open.after - DEPOSIT_TIME_SLACK
end

-- Gold of member payments an officer still holds (payments received minus transfers deposited)
-- depositAt: optional, only payments that a deposit made at that time can contain
function Ledger:GetHeldCash(officerName, depositAt)
    local held = 0
    for who, h in pairs((self:GetPaymentCustody())) do
        if VM:IsSameCharacter(who, officerName) then
            for _, o in ipairs(h.open) do
                if not depositAt or DepositCanSettle(o, depositAt) then held = held + o.left end
            end
        end
    end
    return held
end

-- Where member payments are now: each officer holds what was paid to them until they deposit it.
-- Deposits (TRANSFER) settle the holder's oldest payments first, but never gold received after the deposit:
-- what an earlier deposit had too much is not taken off a new payment. Exception: payments out of the
-- holder's own pocket, where the deposit often comes before the payment is recorded (Paid).
-- Returns holders[canonicalName] = { name, held, oldestAt, newestAt, open }, byRequest[reqID] = { paid, held, holder }
-- and rest[canonicalName] = { deposits = deposited beyond the payments, refunds = refunds taken off payments }
-- Officer names in payments (often only the first word, from the trade window) and in bank log
-- deposits (full name) must count as the same holder: a first-word name that matches exactly one
-- full name among the holders is merged into it
local function HolderAliases(names)
    local alias = {}
    for n in pairs(names) do
        if not n:find("%s") then
            local match, count = nil, 0
            local prefix = n:lower() .. " "
            for m in pairs(names) do
                if m:lower():sub(1, #prefix) == prefix then match, count = m, count + 1 end
            end
            if count == 1 then alias[n] = match end
        end
    end
    return alias
end

function Ledger:GetPaymentCustody()
    local holders, byRequest, rest = {}, {}, {}
    if not VM.db or not VM.db.ledger then return holders, byRequest, rest end
    local payments, transfers, refunded, refunds = {}, {}, {}, {}
    local names, alias, depositors = {}, {}, {}
    for _, tx in pairs(VM.db.ledger) do
        if tx and not tx.deleted and not tx.voided then
            if tx.source == "PAYMENT" and tx.officer and tx.officer ~= "" then
                names[VM:CanonicalActor(tx.officer)] = true
            elseif tx.source == "TRANSFER" then
                local who = VM:CanonicalActor(tx.rawSender or tx.player)
                names[who], depositors[who] = true, true
            elseif tx.source == "REFUND" and tx.officer and tx.officer ~= "" then
                names[VM:CanonicalActor(tx.officer)] = true
            end
        end
    end
    alias = HolderAliases(names)
    -- A first-word name is looked up in the roster, which changes: once an officer left the guild, "Mango"
    -- can point to another member. The one full name that deposited member payments wins over that.
    local memo = {}
    local function Holder(name)
        if memo[name] then return memo[name] end
        local c = VM:CanonicalActor(name)
        c = alias[c] or c
        local raw = VM:NormalizeName(name):lower()
        if not depositors[c] and raw ~= "" and not raw:find("%s") then
            local match, count = nil, 0
            for d in pairs(depositors) do
                if d:lower():sub(1, #raw + 1) == raw .. " " then match, count = d, count + 1 end
            end
            if count == 1 then c = match end
        end
        memo[name] = c
        return c
    end
    for _, tx in pairs(VM.db.ledger) do
        if tx and not tx.deleted and not tx.voided then
            if tx.source == "PAYMENT" and tx.officer and tx.officer ~= "" then
                payments[#payments + 1] = tx
            elseif tx.source == "TRANSFER" then
                local who = Holder(tx.rawSender or tx.player)
                local full = (tx.unitPriceAtTime or 0) * (tx.count or 1)
                transfers[who] = transfers[who] or {}
                table.insert(transfers[who], { id = tostring(tx.id), at = tonumber(tx.timestamp) or 0, left = tonumber(tx.chargedTotalPrice) or full })
            elseif tx.source == "REFUND" and tx.officer and tx.officer ~= "" then
                -- A refund is paid out of what the refunding officer holds
                local who = Holder(tx.officer)
                local amount = (tx.unitPriceAtTime or 0) * (tx.count or 1)
                refunded[who] = (refunded[who] or 0) + amount
                if tx.fulfillmentId then
                    refunds[tx.fulfillmentId] = (refunds[tx.fulfillmentId] or 0) + amount
                end
            end
        end
    end
    table.sort(payments, function(a, b)
        if (a.timestamp or 0) ~= (b.timestamp or 0) then return (a.timestamp or 0) < (b.timestamp or 0) end
        return tostring(a.id) < tostring(b.id)
    end)
    for _, list in pairs(transfers) do
        table.sort(list, function(a, b)
            if a.at ~= b.at then return a.at < b.at end
            return a.id < b.id
        end)
    end
    for _, tx in ipairs(payments) do
        local who = Holder(tx.officer)
        local amount = (tx.unitPriceAtTime or 0) * (tx.count or 1)
        local at = tonumber(tx.timestamp) or 0
        local entry = { tx = tx }
        if at >= DEPOSIT_ORDER_SINCE and VM:GetMainFor(VM:CanonicalActor(tx.player)) ~= VM:GetMainFor(who) then
            entry.after = at
        end
        local open = amount
        for _, t in ipairs(transfers[who] or {}) do
            if open <= 0 then break end
            if t.left > 0 and DepositCanSettle(entry, t.at) then
                local part = math.min(open, t.left)
                t.left = t.left - part
                open = open - part
            end
        end
        -- Refunds were paid out of the officer's own hands: they come off whatever is still held
        local back = math.min(open, refunded[who] or 0)
        if back > 0 then
            refunded[who] = refunded[who] - back
            open = open - back
            rest[who] = rest[who] or { deposits = 0, refunds = 0 }
            rest[who].refunds = rest[who].refunds + back
        end
        if open > 0 then
            local h = holders[who]
            if not h then h = { name = who, held = 0, oldestAt = at, open = {} }; holders[who] = h end
            h.held = h.held + open
            h.newestAt = at
            entry.left, entry.part = open, open < amount
            h.open[#h.open + 1] = entry
        end
        if tx.fulfillmentId then
            local r = byRequest[tx.fulfillmentId]
            if not r then r = { paid = 0, held = 0, holder = who }; byRequest[tx.fulfillmentId] = r end
            r.paid = r.paid + amount
            r.held = r.held + open
            if open > 0 then r.holder = who end
        end
    end
    for reqID, amount in pairs(refunds) do
        local r = byRequest[reqID]
        if not r then r = { paid = 0, held = 0 }; byRequest[reqID] = r end
        r.refunded = amount
        -- Refunded money is no longer waiting to be deposited
        r.held = math.max(0, r.held - amount)
    end
    for who, list in pairs(transfers) do
        rest[who] = rest[who] or { deposits = 0, refunds = 0 }
        for _, t in ipairs(list) do rest[who].deposits = rest[who].deposits + t.left end
    end
    return holders, byRequest, rest
end

--------------------------------------------------------------------------------
-- "Deposited" in Requests: an officer confirms that gold another officer is listed with is in the Guild Bank
--------------------------------------------------------------------------------
-- Entry that only says "deposited": worth 0g, not a line of the bank log (never matched with one)
function Ledger:IsHeldSettlement(tx)
    return tostring(tx and tx.id or ""):find("^GOLD_SETTLED") ~= nil
end

-- What the officer still holds and the deposits that explain it: made by a character of the same main or
-- with the same first name (names of trades have only the first word, so the wrong one can be listed)
function Ledger:GetHeldSettlement(holderName)
    local h = (self:GetPaymentCustody())[holderName]
    if not h then return nil end
    local main, first = VM:GetMainFor(holderName), holderName:lower():match("^%S+")
    local info = { holder = holderName, held = h.held, open = h.open }
    for _, o in ipairs(h.open) do
        if o.part then return info end
    end
    -- Since 2027 only a deposit made after all of these payments can contain them
    local since = (h.newestAt >= DEPOSIT_ORDER_SINCE) and h.newestAt or h.oldestAt
    info.deposits, info.depositor = self:FindDirectDeposits(holderName, h.held, since, nil, function(name)
        return VM:GetMainFor(name) == main or name:lower():match("^%S+") == first
    end)
    return info
end

function Ledger:SettleHeldPayments(holderName)
    if not VM:IsOfficer() then return end
    local info = self:GetHeldSettlement(holderName)
    if not info or info.held <= 0 then return end
    local now = time()
    for _, o in ipairs(info.open) do
        VM:LogDebug(string.format("Held payment %s settled: officer '%s', listed as %s, deposit by %s", tostring(o.tx.id),
            tostring(o.tx.officer), holderName, tostring(info.depositor)))
    end
    if info.deposits then
        -- The gold is in the Ledger as a donation: that deposit becomes the transfer of these payments
        self:UseDirectDeposits(info.deposits, info.held, "Transfer of member payments")
        for _, o in ipairs(info.open) do
            o.tx.officer = info.depositor
            o.tx.updatedAt = math.max(now, (o.tx.updatedAt or 0) + 1)
            VM.Comms:BroadcastTransaction(o.tx)
        end
    else
        -- No free deposit found: only settles who holds the gold, no balance changes
        self:RecordTransferDeposit(holderName, info.held, info.held, nil, GenerateTxID("GOLD_SETTLED"),
            "Marked as deposited by " .. VM:NormalizeName(VM:GetPlayerName()))
    end
    self:InvalidateRequestIndex()
    VM:Print(string.format("%s of member payments listed with |cffffff00%s|r marked as deposited.", VM:FormatMoney(info.held), holderName))
    if VM.Notices and VM.Notices.RequestCheck then VM.Notices:RequestCheck() end
    if VM.UI then VM.UI:RefreshAll() end
end

--------------------------------------------------------------------------------
-- Members who paid straight into the Guild Bank (no CoD, no trade): their own deposit is the payment.
-- The payment is held by the member who deposited (tx.officer = depositor) and their deposit becomes the
-- transfer of it, so no officer holds the gold and it is not counted twice. What is left of a larger
-- deposit stays the member's donation and can pay for another request.
--------------------------------------------------------------------------------
local function UnusedDeposit(tx)
    local full = (tonumber(tx.unitPriceAtTime) or 0) * (tonumber(tx.count) or 1)
    if tx.source ~= "TRANSFER" then return full end
    return math.max(0, full - (tonumber(tx.chargedTotalPrice) or full))
end

-- Deposits of one character of the member that cover the amount, or nil.
-- accept(tx, unused): optional extra condition per deposit
-- isPayer(name): optional, replaces "same main as the payer"
function Ledger:FindDirectDeposits(payer, amount, since, accept, isPayer)
    if not VM.db or not VM.db.ledger or amount <= 0 then return nil end
    local main = VM:GetMainFor(VM:CanonicalActor(payer))
    local byActor = {}
    for _, tx in pairs(VM.db.ledger) do
        if (tx.source == "BANK_MONEY_LOG" or tx.source == "TRANSFER") and VM:NormalizeAction(tx.type) == "IN"
            and not tx.deleted and not tx.voided and not tx.dupOf
            and (tonumber(tx.timestamp) or 0) >= since - DEPOSIT_TIME_SLACK
            and VM:NormalizeName(tx.player) ~= "GUILD"
            and ((isPayer and isPayer(VM:CanonicalActor(tx.player))) or (not isPayer and VM:GetMainFor(VM:CanonicalActor(tx.player)) == main)) then
            local unused = UnusedDeposit(tx)
            if unused > 0 and (not accept or accept(tx, unused)) then
                local who = VM:CanonicalActor(tx.rawSender or tx.player)
                byActor[who] = byActor[who] or { who = who, total = 0, list = {} }
                byActor[who].total = byActor[who].total + unused
                table.insert(byActor[who].list, { tx = tx, unused = unused })
            end
        end
    end
    -- One deposit that covers it (the closest amount) first, else several of the same character
    local best, bestWho, several
    for who, a in pairs(byActor) do
        for _, d in ipairs(a.list) do
            if d.unused >= amount and (not best or d.unused < best.unused
                or (d.unused == best.unused and tostring(d.tx.id) < tostring(best.tx.id))) then
                best, bestWho = d, who
            end
        end
        if a.total >= amount and (not several or who < several.who) then several = a end
    end
    if best then return { best }, bestWho end
    if not several then return nil end
    table.sort(several.list, function(x, y)
        if (x.tx.timestamp or 0) ~= (y.tx.timestamp or 0) then return (x.tx.timestamp or 0) < (y.tx.timestamp or 0) end
        return tostring(x.tx.id) < tostring(y.tx.id)
    end)
    return several.list, several.who
end

function Ledger:UseDirectDeposits(deposits, amount, label)
    local left = amount
    for _, d in ipairs(deposits) do
        if left <= 0 then break end
        local tx, part = d.tx, math.min(left, d.unused)
        local used = (tx.source == "TRANSFER") and (tonumber(tx.chargedTotalPrice) or 0) or 0
        tx.source = "TRANSFER"
        tx.chargedUnitPrice = 0
        tx.chargedTotalPrice = used + part
        tx.note = string.format("%s (%s)", label or "Payment for requests", VM:FormatMoneyPlain(used + part))
        tx.updatedAt = math.max(time(), (tx.updatedAt or 0) + 1)
        VM.Comms:BroadcastTransaction(tx)
        left = left - part
    end
    self:InvalidateRequestIndex()
end

-- A removed payment (deleted, Guild pays) that came from the member's own deposit: that gold is their
-- donation again, otherwise it would count for nobody
function Ledger:ReleaseDirectDeposit(payment)
    if payment.source ~= "PAYMENT" or not payment.officer
        or VM:GetMainFor(VM:CanonicalActor(payment.officer)) ~= VM:GetMainFor(VM:CanonicalActor(payment.player)) then return end
    local left = (tonumber(payment.unitPriceAtTime) or 0) * (tonumber(payment.count) or 1)
    local list = {}
    for _, tx in pairs(VM.db.ledger) do
        if tx.source == "TRANSFER" and not tx.deleted and not tx.voided and (tx.note or ""):find("^Payment for requests")
            and VM:CanonicalActor(tx.rawSender or tx.player) == VM:CanonicalActor(payment.officer) then
            list[#list + 1] = tx
        end
    end
    -- The deposit of this amount first, then the newest
    table.sort(list, function(a, b)
        local ea, eb = tonumber(a.chargedTotalPrice) == left, tonumber(b.chargedTotalPrice) == left
        if ea ~= eb then return ea end
        if (a.timestamp or 0) ~= (b.timestamp or 0) then return (a.timestamp or 0) > (b.timestamp or 0) end
        return tostring(a.id) < tostring(b.id)
    end)
    for _, tx in ipairs(list) do
        if left <= 0 then break end
        local used = tonumber(tx.chargedTotalPrice) or 0
        local part = math.min(left, used)
        left, used = left - part, used - part
        tx.chargedTotalPrice = used
        tx.source = (used > 0) and "TRANSFER" or "BANK_MONEY_LOG"
        tx.note = (used > 0) and string.format("Payment for requests (%s)", VM:FormatMoneyPlain(used)) or ""
        tx.updatedAt = math.max(time(), (tx.updatedAt or 0) + 1)
        VM.Comms:BroadcastTransaction(tx)
    end
end

-- Payment confirmed by an officer (Paid). Returns the depositor's name when the member's own deposit
-- paid it, or nil when the officer holds the gold.
function Ledger:RecordConfirmedPayment(req, amount, note)
    local deposits, who = self:FindDirectDeposits(req.requester, amount, tonumber(req.createdAt) or time())
    if deposits then self:UseDirectDeposits(deposits, amount) end
    self:RecordPayment(req.requester, amount, who or VM:GetPlayerName(), "MANUAL", note, req.id)
    return who
end

-- Paid was clicked before the member's deposit was known here (or by an older version): the payment shows as
-- held by this officer. Moves it to the member's deposit. Only payments an officer confirmed by hand, never
-- gold that arrived in a trade or CoD mail. Deposits made after the click count only with the exact amount.
function Ledger:ReconcileDirectPayments()
    if not VM:IsOfficer() or not VM.db or not VM.db.ledger then return 0 end
    local me = VM:GetPlayerName()
    if self:GetHeldCash(me) <= 0 then return 0 end
    local _, byRequest = self:GetPaymentCustody()
    local open, totals = {}, {}
    for _, tx in pairs(VM.db.ledger) do
        local req = tx.fulfillmentId and VM.db.requests and VM.db.requests[tx.fulfillmentId]
        local r = req and byRequest[tx.fulfillmentId]
        if r and r.held > 0 and tx.source == "PAYMENT" and not tx.deleted and not tx.voided
            and VM:IsSameCharacter(tx.officer, me) and not VM:IsSameCharacter(tx.player, me)
            and (tx.note == "Late payment" or ((tx.note or "") == "" and req.completedMethod == "MANUAL")) then
            local e = { tx = tx, amount = (tx.unitPriceAtTime or 0) * (tx.count or 1), since = tonumber(req.createdAt) or tx.timestamp or 0,
                main = VM:GetMainFor(VM:CanonicalActor(tx.player)) }
            open[#open + 1] = e
            totals[e.main] = (totals[e.main] or 0) + e.amount
        end
    end
    table.sort(open, function(a, b)
        if (a.tx.timestamp or 0) ~= (b.tx.timestamp or 0) then return (a.tx.timestamp or 0) < (b.tx.timestamp or 0) end
        return tostring(a.tx.id) < tostring(b.tx.id)
    end)
    local changed = 0
    for _, e in ipairs(open) do
        local before = (e.tx.timestamp or 0) + DEPOSIT_TIME_SLACK
        local deposits, who = self:FindDirectDeposits(e.tx.player, e.amount, e.since, function(dep, unused)
            return (dep.timestamp or 0) <= before or unused == e.amount or unused == totals[e.main]
        end)
        if deposits then
            self:UseDirectDeposits(deposits, e.amount)
            e.tx.officer = who
            e.tx.updatedAt = math.max(time(), (e.tx.updatedAt or 0) + 1)
            VM.Comms:BroadcastTransaction(e.tx)
            totals[e.main] = totals[e.main] - e.amount
            changed = changed + 1
        end
    end
    if changed > 0 then
        VM:LogDebug(string.format("ReconcileDirectPayments: %d payment(s) matched to the member's own deposit", changed))
        if VM.Notices and VM.Notices.RequestCheck then VM.Notices:RequestCheck() end
        if VM.UI then VM.UI:RefreshAll() end
    end
    return changed
end

-- An officer who holds member payments deposited gold, but it was booked as an ordinary gold deposit
-- (e.g. scanned by an older version or before the payment had synced). Convert such deposits made
-- after the oldest held payment into transfers, so the money is not counted twice (member payment
-- plus officer donation) and no longer shows as held.
function Ledger:ReconcileHeldDeposits()
    if not VM:IsOfficer() or not VM.db or not VM.db.ledger then return 0 end
    self:ReconcileDirectPayments()
    local holders, byRequest = self:GetPaymentCustody()
    local changed = 0
    for who, h in pairs(holders) do
        local held = tonumber(h.held) or 0
        if held > 0 then
            -- An officer's own request paid straight into the bank earlier (often on another PC) and marked
            -- Paid later: deposits since that request was made count too
            local since = tonumber(h.oldestAt) or 0
            for reqID, r in pairs(byRequest or {}) do
                local req = VM.db.requests and VM.db.requests[reqID]
                if req and (r.held or 0) > 0 and r.holder == who and VM:IsSameCharacter(req.requester, who) then
                    since = math.min(since, tonumber(req.createdAt) or since)
                end
            end
            local cands = {}
            for _, tx in pairs(VM.db.ledger) do
                if tx.source == "BANK_MONEY_LOG" and VM:NormalizeAction(tx.type) == "IN" and not tx.deleted and not tx.voided
                    and VM:NormalizeName(tx.player) ~= "GUILD"
                    and (tonumber(tx.timestamp) or 0) >= since - 60
                    and VM:IsSameCharacter(tx.rawSender or tx.player, who) then
                    table.insert(cands, tx)
                end
            end
            table.sort(cands, function(a, b) return (a.timestamp or 0) < (b.timestamp or 0) end)
            for _, tx in ipairs(cands) do
                if held <= 0 then break end
                local deposit = (tonumber(tx.unitPriceAtTime) or 0) * (tonumber(tx.count) or 1)
                -- Only payments this deposit can contain, oldest first
                local part = 0
                for _, o in ipairs(h.open) do
                    if part >= deposit then break end
                    if o.left > 0 and DepositCanSettle(o, tonumber(tx.timestamp) or 0) then
                        local take = math.min(o.left, deposit - part)
                        o.left = o.left - take
                        part = part + take
                    end
                end
                if part > 0 then
                    tx.source = "TRANSFER"
                    tx.chargedUnitPrice = 0
                    tx.chargedTotalPrice = part
                    tx.note = string.format("Transfer of member payments (%s)", VM:FormatMoneyPlain(part))
                    tx.updatedAt = math.max(time(), (tx.updatedAt or 0) + 1)
                    VM.Comms:BroadcastTransaction(tx)
                    held = held - part
                    changed = changed + 1
                end
            end
        end
    end
    if changed > 0 then
        VM:LogDebug(string.format("ReconcileHeldDeposits: %d deposit(s) booked as transfer", changed))
        if self.InvalidateRequestIndex then self:InvalidateRequestIndex() end
    end
    self:SettleDebtsFromDeposits()
    return changed
end

-- A member put the gold for a delivered request in the Guild Bank themselves: settled without a click when
-- one deposit since the request has exactly the owed amount (of one request, or of everything they owe).
-- Any other amount could be a donation and waits for Paid. The payment id is fixed per request: officers
-- scanning at the same time create one entry, and a payment an officer deleted is not recorded again.
local SETTLE_DELAY = 600 -- other officers' deliveries: their trade payment may still be on its way
function Ledger:SettleDebtsFromDeposits()
    if not VM:IsOfficer() or not VM.db or not VM.db.requests or not VM.Fulfillment then return 0 end
    self:InvalidateRequestIndex()
    local myMain, now = VM:GetMainFor(VM:CanonicalActor(VM:GetPlayerName())), time()
    local members = {}
    for id, req in pairs(VM.db.requests) do
        local owed = (req.status == "FULFILLED") and VM.Fulfillment:GetOwedAmount(req) or 0
        if owed > 0 and not VM.db.ledger["PAYD_" .. id] then
            local mine = VM:GetMainFor(VM:CanonicalActor(req.fulfilledBy or "")) == myMain
            local ok
            if req.completedMethod == "MAIL" then
                -- Only the sender knows whether the mail was Cash on Delivery
                ok = mine and not (VM.Delivery and VM.Delivery:IsCodTracked(id))
            else
                ok = mine or now - (tonumber(req.completedAt) or 0) >= SETTLE_DELAY
            end
            if ok then
                local main = VM:GetMainFor(VM:CanonicalActor(req.requester))
                local m = members[main] or { total = 0, list = {} }
                members[main] = m
                m.total = m.total + owed
                m.list[#m.list + 1] = { req = req, owed = owed, since = tonumber(req.createdAt) or now }
            end
        end
    end

    local settled = 0
    local function Settle(e, deposit, who)
        self:UseDirectDeposits({ deposit }, e.owed)
        self:RecordPayment(e.req.requester, e.owed, who, "BANK", "Own deposit", e.req.id, "PAYD_" .. e.req.id)
        VM:Print(string.format("%s paid %s for %s: found their deposit in the Guild Bank.", VM:NormalizeName(e.req.requester),
            VM:FormatMoney(e.owed), e.req.itemLink or e.req.itemName or "a request"))
        settled = settled + 1
    end
    local function Exact(payer, amount, since)
        local deposits, who = self:FindDirectDeposits(payer, amount, since, function(_, unused) return unused == amount end)
        return deposits and deposits[1], who
    end
    for _, m in pairs(members) do
        table.sort(m.list, function(a, b)
            if a.since ~= b.since then return a.since < b.since end
            return tostring(a.req.id) < tostring(b.req.id)
        end)
        -- An officer's deposits belong to the member payments they hold first
        if self:GetHeldCash(m.list[1].req.requester) <= 0 then
            -- One deposit for everything: made after the newest of these requests
            local newest = m.list[#m.list].since
            local all, who = Exact(m.list[1].req.requester, m.total, newest)
            for _, e in ipairs(m.list) do
                if all then
                    all.unused = UnusedDeposit(all.tx)
                    Settle(e, all, who)
                else
                    local one, oneWho = Exact(e.req.requester, e.owed, e.since)
                    if one then Settle(e, one, oneWho) end
                end
            end
        end
    end
    if settled > 0 then
        self:InvalidateRequestIndex()
        if VM.Notices and VM.Notices.RequestCheck then VM.Notices:RequestCheck() end
        if VM.UI then VM.UI:RefreshAll() end
    end
    return settled
end

-- Refund: the member gave the item back and got their gold back. Booked as gold OUT on the member
-- (cancels their payment); the refunding officer paid it out of the payments they hold.
function Ledger:RecordRefund(req, amount, officerName)
    amount = math.floor(tonumber(amount) or 0)
    if not req or amount <= 0 then return nil end
    local now = time()
    local member = VM:NormalizeName(req.requester)
    local tx = {
        id = GenerateTxID("REFUND"),
        type = "OUT",
        player = member,
        rawSender = member,
        attributedTo = member,
        itemID = 0,
        itemLink = "GOLD",
        itemName = "Gold Withdrawal",
        count = 1,
        unitPriceAtTime = amount,
        chargedUnitPrice = amount,
        chargedTotalPrice = amount,
        note = string.format("Refund for %dx %s", tonumber(req.count) or 1, req.itemName or "item"),
        timestamp = now,
        updatedAt = now,
        officer = VM:NormalizeName(officerName or VM:GetPlayerName()),
        source = "REFUND",
        fulfillmentId = req.id,
        isFFA = false,
        isManual = false,
        deleted = false
    }
    VM.db.ledger[tx.id] = tx
    VM.Comms:BroadcastTransaction(tx)
    return tx
end

-- Request charges by request id: active[reqID] = tx, cancelled[reqID] = true
function Ledger:GetChargeIndex()
    return self:GetRequestIndex()
end

-- The request's charge (REQUEST OUT) was cancelled: paired with the returned item or deleted
function Ledger:IsSaleCancelled(reqID)
    if not reqID or not VM.db or not VM.db.ledger then return false end
    return self:GetRequestIndex().cancelled[reqID] == true
end

function Ledger:FindRequestCharge(reqID)
    if not reqID then return nil end
    return self:GetRequestIndex().active[reqID]
end

-- The requester's deposit of the same item and count after the delivery (not yet paired)
function Ledger:FindReturnDeposit(req)
    if not req then return nil end
    local main = VM:GetMainFor(VM:NormalizeName(req.requester))
    local itemKey = VM:NormalizeItemKey(req.itemID, req.itemLink, req.itemName)
    local count = tonumber(req.count) or 1
    local since = (tonumber(req.completedAt) or 0) - 3600
    local best
    for _, tx in pairs(VM.db.ledger or {}) do
        if tx.type == "IN" and tx.source == "BANK_LOG" and not tx.deleted and not tx.voided and not tx.dupOf
            and (tonumber(tx.count) or 1) == count and (tx.timestamp or 0) >= since
            and VM:GetMainFor(VM:NormalizeName(tx.player)) == main
            and VM:NormalizeItemKey(tx.itemID, tx.itemLink, tx.itemName) == itemKey then
            if not best or (tx.timestamp or 0) < (best.timestamp or 0) then best = tx end
        end
    end
    return best
end

-- Officer deposit of collected member payments: full log amount kept for deduplication,
-- chargedTotalPrice = transferred part (valued 0). Any remainder counts as the officer's donation.
function Ledger:RecordTransferDeposit(officerName, depositCopper, transferCopper, customTimestamp, txID, note)
    local deposit = math.floor(tonumber(depositCopper) or 0)
    local transfer = math.min(deposit, math.floor(tonumber(transferCopper) or 0))
    if deposit <= 0 or transfer <= 0 then return nil end
    local now = time()
    local actor = VM:NormalizeName(officerName)
    local tx = {
        id = txID or GenerateTxID("GOLD_TRF"),
        type = "IN",
        player = actor,
        rawSender = actor,
        attributedTo = actor,
        itemID = 0,
        itemLink = "GOLD",
        itemName = "Gold Deposit",
        count = 1,
        unitPriceAtTime = deposit,
        chargedUnitPrice = 0,
        chargedTotalPrice = transfer,
        note = note or string.format("Transfer of member payments (%s)", VM:FormatMoneyPlain(transfer)),
        timestamp = customTimestamp or now,
        updatedAt = now,
        officer = VM:GetPlayerName(),
        source = "TRANSFER",
        isFFA = false,
        isManual = false,
        deleted = false
    }
    VM.db.ledger[tx.id] = tx
    VM.Comms:BroadcastTransaction(tx)
    return tx
end

function Ledger:RecordDeposit(playerName, itemID, itemLink, count, source, customTimestamp, tab, isFFA)
    local ahPrice = VM:GetEffectiveLivePrice(itemID, itemLink, 0) or 0
    local cleanLink = itemLink or "item:0"
    local itemName = "Item " .. tostring(itemID or 0)
    if cleanLink:find("%[") then
        local m = cleanLink:match("%[(.-)%]")
        if m then itemName = m end
    elseif cleanLink ~= "" and cleanLink ~= "Unknown" then
        itemName = cleanLink:gsub("^%[", ""):gsub("%]$", "")
    end

    local now = time()
    local txTimestamp = customTimestamp or now
    local isMan = (source == "MANUAL")
    local normPlayer = (playerName == "UNATTRIBUTED") and "UNATTRIBUTED" or VM:NormalizeName(playerName)
    local tx = {
        id = GenerateTxID("IN"),
        type = "IN",
        player = normPlayer,
        rawSender = normPlayer,
        attributedTo = normPlayer,
        itemID = itemID or 0,
        itemLink = cleanLink,
        itemName = itemName,
        count = count or 1,
        unitPriceAtTime = ahPrice,
        chargedUnitPrice = 0,
        tab = tab,
        isFFA = isFFA,
        timestamp = txTimestamp,
        updatedAt = now,
        officer = VM:GetPlayerName(),
        source = source or "BANK_LOG",
        isManual = isMan,
        deleted = false
    }

    VM.db.ledger[tx.id] = tx
    VM.Comms:BroadcastTransaction(tx)
    return tx
end

function Ledger:RecordGoldDeposit(playerName, copperAmount, source, rawSender, attributedTo, customTimestamp, note, guildCategory)
    local now = time()
    local txTimestamp = customTimestamp or now
    local isMan = (source == "MANUAL_GOLD" or source == "MANUAL")
    local finalPlayer = attributedTo or playerName
    local normFinal = (finalPlayer == "UNATTRIBUTED") and "UNATTRIBUTED" or VM:NormalizeName(finalPlayer)
    local normRaw = (rawSender and rawSender ~= "") and VM:NormalizeName(rawSender) or VM:NormalizeName(playerName)
    local normCat = (normFinal == "GUILD") and self:NormalizeGuildCategory(guildCategory) or nil
    local tx = {
        id = GenerateTxID("GOLD_IN"),
        type = "IN",
        player = normFinal,
        rawSender = normRaw,
        attributedTo = normFinal,
        guildCategory = normCat,
        itemID = 0,
        itemLink = "GOLD",
        itemName = "Gold Deposit",
        count = 1,
        unitPriceAtTime = copperAmount or 0,
        chargedUnitPrice = 0,
        note = note or "",
        timestamp = txTimestamp,
        updatedAt = now,
        officer = VM:GetPlayerName(),
        source = source or "BANK_MONEY_LOG",
        isFFA = false,
        isManual = isMan,
        deleted = false
    }

    VM.db.ledger[tx.id] = tx
    VM.Comms:BroadcastTransaction(tx)
    return tx
end

function Ledger:RecordGoldWithdrawal(playerName, copperAmount, source, customTimestamp, rawSender, attributedTo, note, guildCategory)
    local now = time()
    local txTimestamp = customTimestamp or now
    local finalPlayer = attributedTo or playerName
    local normFinal = (finalPlayer == "UNATTRIBUTED") and "UNATTRIBUTED" or VM:NormalizeName(finalPlayer)
    local normRaw = (rawSender and rawSender ~= "") and VM:NormalizeName(rawSender) or VM:NormalizeName(playerName)
    local normCat = (normFinal == "GUILD") and self:NormalizeGuildCategory(guildCategory) or nil
    local tx = {
        id = GenerateTxID("GOLD_OUT"),
        type = "OUT",
        player = normFinal,
        rawSender = normRaw,
        attributedTo = normFinal,
        guildCategory = normCat,
        itemID = 0,
        itemLink = "GOLD",
        itemName = "Gold Withdrawal",
        count = 1,
        unitPriceAtTime = copperAmount or 0,
        chargedUnitPrice = 0,
        note = note or "",
        timestamp = txTimestamp,
        updatedAt = now,
        officer = VM:GetPlayerName(),
        source = source or "BANK_MONEY_LOG",
        isFFA = false,
        isManual = false,
        deleted = false
    }

    VM.db.ledger[tx.id] = tx
    VM.Comms:BroadcastTransaction(tx)
    return tx
end

function Ledger:ReassignTransaction(txID, newPlayerName, guildCategory)
    if not VM:IsOfficer() then return end
    local tx = VM.db.ledger[txID]
    if not tx or tx.deleted or tx.type == "SUMMARY" or tx.isDerived then return end
    local norm = VM:NormalizeName(newPlayerName)
    if norm == "" then return end

    if not tx.rawSender or tx.rawSender == "" then
        tx.rawSender = tx.player
    end
    tx.attributedTo = norm
    tx.player = norm
    if norm == "GUILD" then
        tx.guildCategory = self:NormalizeGuildCategory(guildCategory) or tx.guildCategory or self.GUILD_EXPENSE
    else
        tx.guildCategory = nil
    end
    tx.updatedAt = time()

    VM.Comms:BroadcastTransaction(tx)
    if VM.UI then VM.UI:RefreshAll() end
end

function Ledger:ReassignGoldDeposit(txID, newPlayerName, guildCategory)
    return self:ReassignTransaction(txID, newPlayerName, guildCategory)
end

function Ledger:AssignUnattributed(txID, memberName, guildCategory)
    if not VM:IsOfficer() then return end
    local tx = VM.db.ledger[txID]
    if not tx or tx.isDerived then return end
    local norm = VM:NormalizeName(memberName)
    if norm == "" then return end
    if not tx.rawSender or tx.rawSender == "" then
        tx.rawSender = tx.player
    end
    tx.player = norm
    tx.attributedTo = norm
    if norm == "GUILD" then
        tx.guildCategory = self:NormalizeGuildCategory(guildCategory) or tx.guildCategory or self.GUILD_EXPENSE
    else
        tx.guildCategory = nil
    end
    tx.updatedAt = time()
    VM.Comms:BroadcastTransaction(tx)
    if VM.UI then VM.UI:RefreshAll() end
end

-- Tombstone without the UI officer check (used by internal reconciliation that already checked rights)
function Ledger:TombstoneTransaction(tx, note)
    if not tx or tx.deleted or tx.isDerived or tx.type == "SUMMARY" then return end
    local now = time()
    if tx.pairId then self:ClearPair(tx, now) end
    self:ReleaseDirectDeposit(tx)
    tx.deleted = true
    tx.updatedAt = now
    if note and note ~= "" then tx.note = note end
    VM.Comms:BroadcastTransaction(tx)
end

function Ledger:CanDeleteTransaction(tx)
    return tx ~= nil and not tx.deleted and not tx.isDerived and tx.type ~= "SUMMARY"
end

-- Officers may void any non-derived entry. The tombstone (deleted = true) is synced guild-wide and
-- also blocks re-import of bank-log entries (BankScanner counts tombstones as consumed log lines).
function Ledger:DeleteTransaction(txID)
    if not VM:IsOfficer() then return end
    local tx = VM.db.ledger[txID]
    if not self:CanDeleteTransaction(tx) then return end
    local now = time()
    if tx.pairId then
        self:ClearPair(tx, now)
    end
    self:ReleaseDirectDeposit(tx)
    tx.deleted = true
    tx.updatedAt = now
    VM.Comms:BroadcastTransaction(tx)
    if VM.UI then VM.UI:RefreshAll() end
end

--------------------------------------------------------------------------------
-- Pair / Void Return: an item OUT and its matching return IN (same main, item and count)
-- are both voided, so they net to 0g regardless of AH price drift or discounted pricing.
--------------------------------------------------------------------------------
local function IsPairableTx(tx)
    if not tx or tx.deleted or tx.isDerived or tx.type == "SUMMARY" then return false end
    if tx.itemID == 0 or tx.itemLink == "GOLD" or tx.itemLink == "SUMMARY" then return false end
    if tx.source == "WRITE_OFF" then return false end
    return tx.type == "IN" or tx.type == "OUT"
end

local function MainOf(tx)
    local p = VM:NormalizeName(tx.player)
    if p == "GUILD" or p == "UNATTRIBUTED" then return p end
    return VM:GetMainFor(p)
end

function Ledger:FindPairCandidate(tx)
    if not IsPairableTx(tx) or tx.voided then return nil end
    local main = MainOf(tx)
    if main == "GUILD" or main == "UNATTRIBUTED" then return nil end
    local itemKey = VM:NormalizeItemKey(tx.itemID, tx.itemLink, tx.itemName)
    local count = tonumber(tx.count) or 1
    local ts = tx.timestamp or 0
    local wantType = (tx.type == "IN") and "OUT" or "IN"
    local best, bestGap = nil, nil
    for _, other in pairs(VM.db.ledger) do
        if other ~= tx and other.type == wantType and IsPairableTx(other) and not other.voided
            and (tonumber(other.count) or 1) == count
            and VM:NormalizeItemKey(other.itemID, other.itemLink, other.itemName) == itemKey
            and MainOf(other) == main then
            local ots = other.timestamp or 0
            -- The OUT must come before (or within an hour of) the return IN
            local outTs, inTs = (wantType == "OUT") and ots or ts, (wantType == "OUT") and ts or ots
            local gap = inTs - outTs
            if gap >= -3600 then
                local absGap = math.abs(gap)
                if not bestGap or absGap < bestGap then
                    best, bestGap = other, absGap
                end
            end
        end
    end
    return best
end

-- Automatic return pairing (no time limit): a bank deposit of the same item and count by the same
-- main voids the most recent unpaired direct/FFA withdrawal before it. Request withdrawals (paid or
-- quoted) and GUILD/UNATTRIBUTED entries are never paired automatically; manually unpaired entries
-- (noAutoPair) are left alone.
local AUTO_PAIR_OUT_SOURCES = { BANK_LOG = true, FFA_SCAN = true }

local function IsAutoPairable(tx)
    if not IsPairableTx(tx) or tx.voided or tx.noAutoPair or tx.dupOf then return false end
    if tx.type == "OUT" then return AUTO_PAIR_OUT_SOURCES[tx.source or ""] == true end
    return tx.source == "BANK_LOG"
end

function Ledger:AutoPairReturns()
    if not VM:IsOfficer() or not VM.db or not VM.db.ledger then return 0 end
    local groups = {}
    for _, tx in pairs(VM.db.ledger) do
        if IsAutoPairable(tx) then
            local main = MainOf(tx)
            if main ~= "GUILD" and main ~= "UNATTRIBUTED" then
                local key = main .. "|" .. tostring(VM:NormalizeItemKey(tx.itemID, tx.itemLink, tx.itemName)) .. "|" .. tostring(tonumber(tx.count) or 1)
                local g = groups[key]
                if not g then g = {}; groups[key] = g end
                g[#g + 1] = tx
            end
        end
    end

    local now, paired = time(), 0
    for _, list in pairs(groups) do
        if #list > 1 then
            table.sort(list, function(a, b)
                local ta, tb = a.timestamp or 0, b.timestamp or 0
                if ta ~= tb then return ta < tb end
                if a.type ~= b.type then return a.type == "OUT" end
                return tostring(a.id) < tostring(b.id)
            end)
            local openOuts = {}
            for _, tx in ipairs(list) do
                if tx.type == "OUT" then
                    openOuts[#openOuts + 1] = tx
                else
                    -- Most recent open withdrawal (bank log timestamps can be up to an hour off)
                    local pick
                    for i = #openOuts, 1, -1 do
                        if (openOuts[i].timestamp or 0) <= (tx.timestamp or 0) + 3600 then
                            pick = i
                            break
                        end
                    end
                    if pick then
                        local outTx = table.remove(openOuts, pick)
                        outTx.voided, outTx.pairId, outTx.updatedAt = true, tx.id, now
                        tx.voided, tx.pairId, tx.updatedAt = true, outTx.id, now
                        VM.Comms:BroadcastTransaction(outTx)
                        VM.Comms:BroadcastTransaction(tx)
                        paired = paired + 1
                        VM:LogDebug("Auto-paired return: " .. tostring(tx.itemName) .. " x" .. tostring(tx.count))
                    end
                end
            end
        end
    end
    if paired > 0 and VM.UI then VM.UI:RefreshAll() end
    return paired
end

function Ledger:PairTransactions(txIdA, txIdB)
    if not VM:IsOfficer() then return false end
    local a, b = VM.db.ledger[txIdA], VM.db.ledger[txIdB]
    if not IsPairableTx(a) or not IsPairableTx(b) or a.voided or b.voided or a.type == b.type then return false end
    local now = time()
    a.voided, a.pairId, a.updatedAt, a.noAutoPair = true, b.id, now, nil
    b.voided, b.pairId, b.updatedAt, b.noAutoPair = true, a.id, now, nil
    VM.Comms:BroadcastTransaction(a)
    VM.Comms:BroadcastTransaction(b)
    if VM.UI then VM.UI:RefreshAll() end
    return true
end

function Ledger:ClearPair(tx, now)
    local partner = tx.pairId and VM.db.ledger[tx.pairId]
    if partner and partner.pairId == tx.id then
        partner.voided, partner.pairId, partner.updatedAt = nil, nil, now
        -- A manual unpair is final: automatic pairing must not pair these entries again
        partner.noAutoPair = true
        VM.Comms:BroadcastTransaction(partner)
    end
    tx.voided, tx.pairId, tx.noAutoPair = nil, nil, true
end

function Ledger:UnpairTransaction(txID)
    if not VM:IsOfficer() then return end
    local tx = VM.db.ledger[txID]
    if not tx or not tx.voided then return end
    local now = time()
    self:ClearPair(tx, now)
    tx.updatedAt = now
    VM.Comms:BroadcastTransaction(tx)
    if VM.UI then VM.UI:RefreshAll() end
end

-- TRANSFER deposits: only the part exceeding the transferred member payments counts as donation
local function TransferValue(tx)
    local full = (tx.unitPriceAtTime or 0) * (tx.count or 1)
    local transferred = tonumber(tx.chargedTotalPrice) or full
    return math.max(0, full - transferred)
end

function Ledger:GetFullItemValue(tx, useHistorical, priceMode)
    if not tx or tx.voided or tx.netValue == 0 or tx.tag == "[RETURNED]" then
        return 0
    end
    if tx.source == "TRANSFER" then
        return TransferValue(tx)
    end
    if tx.itemID == 0 or tx.itemLink == "GOLD" then
        return (tx.unitPriceAtTime or 0) * (tx.count or 1)
    end

    -- Always the current AH price (useHistorical/priceMode arguments are ignored on purpose);
    -- the stored price is only a fallback when no current price is known
    local unitVal = 0
    do
        local livePrice = VM:GetEffectiveLivePrice(tx.itemID, tx.itemLink, tx.unitPriceAtTime) or 0
        unitVal = (livePrice > 0) and livePrice or (tx.unitPriceAtTime or 0)
    end
    return unitVal * (tx.count or 0)
end

-- Returns member/account valuation:
-- * Gold: exact copper
-- * FFA (FREE) & WRITE_OFF OUT: 100% AH value on member
-- * % of AH OUT: rounded member price (chargedTotalPrice); remainder goes dynamically to GUILD
function Ledger:GetTransactionValue(tx, useHistorical, priceMode)
    if not tx then return 0 end
    if tx.isDerived and tx.derivedValue ~= nil then
        return tx.derivedValue
    end
    if tx.voided or tx.netValue == 0 or tx.tag == "[RETURNED]" then
        return 0
    end
    if tx.source == "TRANSFER" then
        return TransferValue(tx)
    end
    if tx.itemID == 0 or tx.itemLink == "GOLD" then
        return (tx.unitPriceAtTime or 0) * (tx.count or 1)
    end

    local isFFA = (tx.isFFA == true) or (tx.priceMode == "FREE")
    if tx.type == "OUT" and not isFFA and tx.source ~= "WRITE_OFF" then
        if tx.chargedTotalPrice ~= nil and tx.chargedTotalPrice >= 0 then
            return tx.chargedTotalPrice
        elseif tx.chargedUnitPrice ~= nil and tx.chargedUnitPrice > 0 then
            return tx.chargedUnitPrice * (tx.count or 1)
        elseif tx.priceMode == "PERCENT" then
            local base = (tx.unitPriceAtTime and tx.unitPriceAtTime > 0) and tx.unitPriceAtTime or (VM:GetEffectiveLivePrice(tx.itemID, tx.itemLink, tx.unitPriceAtTime) or 0)
            return VM:CalculateMemberTotalPrice(base, tx.count or 1, { mode = "PERCENT", percent = tx.pricePercent or 50 })
        end
    end

    return self:GetFullItemValue(tx, useHistorical, priceMode)
end

-- Category of a request charge the guild pays in full (Guild pays on the request), else nil
function Ledger:GetGuildPaysCategory(tx)
    if not tx or tx.type ~= "OUT" or tx.source ~= "REQUEST" then return nil end
    if tonumber(tx.chargedTotalPrice) ~= 0 then return nil end
    local cat = self:NormalizeGuildCategory(tx.guildCategory)
    if not cat and tx.fulfillmentId and VM.db and VM.db.requests then
        local req = VM.db.requests[tx.fulfillmentId]
        if req and not req.isGoldRequest then cat = self:NormalizeGuildCategory(req.guildCategory) end
    end
    return cat
end

-- Computes dynamic zero-sum GUILD adjustment for discounted (% of AH) member withdrawals:
-- Positive = Guild subsidy (OUT on GUILD); Negative = 1g min rounding surplus (IN on GUILD)
function Ledger:GetGuildSubsidyDelta(tx, useHistorical, priceMode)
    if not tx or tx.deleted or tx.voided or tx.netValue == 0 or tx.tag == "[RETURNED]" then return 0 end
    if tx.type ~= "OUT" or tx.type == "SUMMARY" or tx.isDerived then return 0 end
    if tx.itemID == 0 or tx.itemLink == "GOLD" then return 0 end
    if tx.source == "WRITE_OFF" then return 0 end

    local pNorm = VM:NormalizeName(tx.player)
    if pNorm == "GUILD" then return 0 end

    local isFFA = (tx.isFFA == true) or (tx.priceMode == "FREE")
    if isFFA then return 0 end

    local isDiscounted = (tx.priceMode == "PERCENT")
        or (tx.chargedTotalPrice ~= nil and tx.chargedTotalPrice >= 0)
        or (tx.chargedUnitPrice ~= nil and tx.chargedUnitPrice > 0)
    if not isDiscounted then return 0 end

    local fullAH = self:GetFullItemValue(tx, useHistorical, priceMode)
    if fullAH <= 0 then return 0 end

    local memberVal = self:GetTransactionValue(tx, useHistorical, priceMode)
    return fullAH - memberVal
end

local function MatchesPeriod(txTimestamp, period)
    if not period or period == "ALL" or period == "" then return true end
    local txDate = date("*t", txTimestamp or 0)
    local nowDate = date("*t", time())
    if period == "CURRENT" then
        return txDate.year == nowDate.year and txDate.month == nowDate.month
    elseif period == "PREVIOUS" then
        local prevMonth = nowDate.month - 1
        local prevYear = nowDate.year
        if prevMonth <= 0 then
            prevMonth = 12
            prevYear = prevYear - 1
        end
        return txDate.year == prevYear and txDate.month == prevMonth
    end
    return true
end

local function EnsureGroup(groups, key)
    if not groups[key] then
        groups[key] = {
            mainName = key,
            isLegacy = VM:IsLegacyMember(key),
            totalOutValue = 0,
            totalInValue = 0,
            totalGoldIn = 0,
            totalGoldOut = 0,
            totalItemsIn = 0,
            totalCharged = 0,
            transactions = {},
            latestDonationTimestamp = 0
        }
    end
    return groups[key]
end

function Ledger:GetAggregatedByMain(useHistorical, periodFilter, priceMode)
    local groups = {}
    local includeFFA = (VM.db and VM.db.uiPrefs and VM.db.uiPrefs.includeFFA ~= false)
    -- Main character per player name, looked up once per pass (many entries share a player)
    local mainOf = {}

    for _, tx in pairs(VM.db.ledger) do
        local isGold = (tx.itemID == 0 or tx.itemLink == "GOLD")
        local isFFA = (tx.isFFA == true) or (tx.priceMode == "FREE")
        if not tx.deleted and (includeFFA or not isFFA or isGold) and MatchesPeriod(tx.timestamp, periodFilter) then
            local rawPlayer = tx.player or ""
            local pNorm = VM:NormalizeName(rawPlayer)
            local key = mainOf[rawPlayer]
            if not key then
                if pNorm == "UNATTRIBUTED" or pNorm == "GUILD" then
                    key = pNorm
                else
                    key = VM:GetMainFor(pNorm)
                end
                mainOf[rawPlayer] = key
            end

            local grp = EnsureGroup(groups, key)
            local val = self:GetTransactionValue(tx, useHistorical, priceMode)

            if tx.type == "SUMMARY" then
                grp.totalInValue = grp.totalInValue + (tx.contributed or 0)
                grp.totalOutValue = grp.totalOutValue + (tx.received or 0)
                grp.totalGoldIn = grp.totalGoldIn + (tx.goldIn or 0)
                grp.totalGoldOut = (grp.totalGoldOut or 0) + (tx.goldOut or 0)
                grp.totalItemsIn = grp.totalItemsIn + (tx.itemsIn or 0)
                grp.latestDonationTimestamp = math.max(grp.latestDonationTimestamp, tx.timestamp or 0)
            elseif tx.type == "OUT" then
                grp.totalOutValue = grp.totalOutValue + val
                local chargedAmt = (tx.chargedTotalPrice ~= nil) and tx.chargedTotalPrice or ((tx.chargedUnitPrice or 0) * (tx.count or 0))
                grp.totalCharged = grp.totalCharged + chargedAmt
                if isGold then
                    grp.totalGoldOut = (grp.totalGoldOut or 0) + val
                end
            else
                grp.totalInValue = grp.totalInValue + val
                grp.latestDonationTimestamp = math.max(grp.latestDonationTimestamp, tx.timestamp or 0)
                if isGold then
                    grp.totalGoldIn = grp.totalGoldIn + val
                else
                    grp.totalItemsIn = grp.totalItemsIn + val
                end
            end

            table.insert(grp.transactions, tx)

            -- Zero-sum dynamic GUILD entry for % of AH member subsidy or 1g-minimum rounding surplus
            local delta = self:GetGuildSubsidyDelta(tx, useHistorical, priceMode)
            if delta ~= 0 then
                local guildGrp = EnsureGroup(groups, "GUILD")
                -- Guild pays (officer choice on the request): the whole value is a guild expense
                local subCat, subNote = self.GUILD_EXPENSE, string.format("Member subsidy (%d%% AH)", tx.pricePercent or 50)
                local expCat = self:GetGuildPaysCategory(tx)
                if expCat then
                    subCat = expCat
                    subNote = "Guild pays"
                end
                if delta > 0 then
                    local subTx = {
                        id = "DERIVED_SUB_" .. tostring(tx.id),
                        type = "OUT",
                        player = "GUILD",
                        rawSender = pNorm,
                        attributedTo = "GUILD",
                        guildCategory = subCat,
                        itemID = tx.itemID,
                        itemLink = tx.itemLink,
                        itemName = tx.itemName,
                        count = tx.count or 1,
                        unitPriceAtTime = tx.unitPriceAtTime,
                        derivedValue = delta,
                        isDerived = true,
                        derivedKind = "SUBSIDY",
                        note = subNote,
                        timestamp = tx.timestamp or 0,
                        source = "DERIVED_SUBSIDY",
                    }
                    guildGrp.totalOutValue = guildGrp.totalOutValue + delta
                    table.insert(guildGrp.transactions, subTx)
                else
                    local surplus = -delta
                    local surTx = {
                        id = "DERIVED_SUR_" .. tostring(tx.id),
                        type = "IN",
                        player = "GUILD",
                        rawSender = pNorm,
                        attributedTo = "GUILD",
                        itemID = tx.itemID,
                        itemLink = tx.itemLink,
                        itemName = tx.itemName,
                        count = tx.count or 1,
                        unitPriceAtTime = tx.unitPriceAtTime,
                        derivedValue = surplus,
                        isDerived = true,
                        derivedKind = "SURPLUS",
                        note = "Rounding surplus (1g min)",
                        timestamp = tx.timestamp or 0,
                        source = "DERIVED_SURPLUS",
                    }
                    guildGrp.totalInValue = guildGrp.totalInValue + surplus
                    table.insert(guildGrp.transactions, surTx)
                end
            end
        end
    end

    local sorted = {}
    for _, grp in pairs(groups) do
        table.sort(grp.transactions, function(a, b) return (a.timestamp or 0) > (b.timestamp or 0) end)
        table.insert(sorted, grp)
    end

    table.sort(sorted, function(a, b)
        if a.mainName ~= b.mainName then
            if a.mainName == "UNATTRIBUTED" then return true end
            if b.mainName == "UNATTRIBUTED" then return false end
            if a.mainName == "GUILD" then return true end
            if b.mainName == "GUILD" then return false end
        end
        if a.isLegacy ~= b.isLegacy then
            return not a.isLegacy
        end
        if (a.latestDonationTimestamp or 0) ~= (b.latestDonationTimestamp or 0) then
            return (a.latestDonationTimestamp or 0) > (b.latestDonationTimestamp or 0)
        end
        if a.totalOutValue ~= b.totalOutValue then
            return a.totalOutValue > b.totalOutValue
        end
        return a.mainName < b.mainName
    end)

    return sorted
end

-- Donation leaderboard (sortMode: "TOTAL" | "GOLD" | "ITEMS", periodFilter, hideOfficers)
function Ledger:GetDonationRanking(sortMode, useHistorical, periodFilter, hideOfficers, priceMode)
    local allGroups = self:GetAggregatedByMain(useHistorical, periodFilter, priceMode)
    local ranked = {}

    for _, grp in ipairs(allGroups) do
        local isOfficer = VM:IsOfficerName(grp.mainName)
        if (not hideOfficers or not isOfficer) and grp.mainName ~= "UNATTRIBUTED" and grp.mainName ~= "GUILD" then
            local netTotal = grp.totalInValue - grp.totalOutValue
            local netGold = grp.totalGoldIn - (grp.totalGoldOut or 0)
            local netItems = grp.totalItemsIn - (grp.totalOutValue - (grp.totalGoldOut or 0))

            grp.netTotal = netTotal
            grp.netGold = netGold
            grp.netItems = netItems

            if netTotal > 0 or grp.totalInValue > 0 then
                table.insert(ranked, grp)
            end
        end
    end

    table.sort(ranked, function(a, b)
        if a.isLegacy ~= b.isLegacy then
            return not a.isLegacy
        end
        local valA = (sortMode == "GOLD" and a.netGold) or (sortMode == "ITEMS" and a.netItems) or a.netTotal
        local valB = (sortMode == "GOLD" and b.netGold) or (sortMode == "ITEMS" and b.netItems) or b.netTotal
        if valA ~= valB then
            return valA > valB
        end
        return a.mainName < b.mainName
    end)

    return ranked
end

function Ledger:HasCompactedMonth(playerName, timestamp)
    if not VM.db or not VM.db.ledger or not timestamp or timestamp <= 0 then return false end
    local ym = date("%Y-%m", timestamp)
    local norm = VM:NormalizeName(playerName)
    local main = (norm == "UNATTRIBUTED" or norm == "GUILD" or norm == "") and norm or VM:GetMainFor(norm)
    if main == "" then return false end
    local summaryID = string.format("SUM_%s_%s", main, ym)
    local sumTx = VM.db.ledger[summaryID]
    return (sumTx ~= nil and not sumTx.deleted and sumTx.type == "SUMMARY")
end

-- Monthly History Compaction (Rolls up ledger entries older than 60 days into monthly summaries & purges 90-day tombstones)
function Ledger:CompactMonthlyHistory()
    if not VM.db or not VM.db.ledger then return end
    local now = time()
    local cutoff = now - (60 * 86400)
    local tombstoneCutoff = now - (90 * 86400)

    if not VM.COMPACTION_ENABLED then
        -- Compaction paused: only purge tombstones older than 90 days (well outside any bank log window)
        local purged = 0
        for id, tx in pairs(VM.db.ledger) do
            if tx and tx.deleted and (tx.updatedAt or tx.timestamp or 0) < tombstoneCutoff then
                VM.db.ledger[id] = nil
                purged = purged + 1
            end
        end
        if purged > 0 then
            VM:LogDebug(string.format("Purged %d old tombstones (compaction paused).", purged))
        end
        return
    end
    local groups = {}
    local purgedTombstones = 0

    for id, tx in pairs(VM.db.ledger) do
        if tx and tx.deleted then
            if (tx.updatedAt or tx.timestamp or 0) < tombstoneCutoff then
                VM.db.ledger[id] = nil
                purgedTombstones = purgedTombstones + 1
            end
        elseif tx and not tx.isCompacted and (tx.timestamp or 0) < cutoff and tx.type ~= "SUMMARY" then
            local ym = date("%Y-%m", tx.timestamp or 0)
            local pNorm = VM:NormalizeName(tx.player)
            local main = (pNorm == "UNATTRIBUTED" or pNorm == "GUILD") and pNorm or VM:GetMainFor(pNorm)
            local key = main .. "_" .. ym
            if not groups[key] then
                groups[key] = {
                    txs = {},
                    totalIn = 0,
                    totalOut = 0,
                    totalGoldIn = 0,
                    totalGoldOut = 0,
                    totalItemsIn = 0,
                    subsidyIn = 0,
                    subsidyOut = 0,
                    main = main,
                    ym = ym,
                    ts = tx.timestamp or 0
                }
            end

            local val = self:GetTransactionValue(tx, true)
            if tx.type == "OUT" then
                groups[key].totalOut = groups[key].totalOut + val
                if tx.itemID == 0 or tx.itemLink == "GOLD" then
                    groups[key].totalGoldOut = groups[key].totalGoldOut + val
                end
            else
                groups[key].totalIn = groups[key].totalIn + val
                if tx.itemID == 0 or tx.itemLink == "GOLD" then
                    groups[key].totalGoldIn = groups[key].totalGoldIn + val
                else
                    groups[key].totalItemsIn = groups[key].totalItemsIn + val
                end
            end

            -- Track per-group subsidy/surplus so it is ONLY rolled into GUILD if this group is actually compacted
            local delta = self:GetGuildSubsidyDelta(tx, true)
            if delta > 0 then
                groups[key].subsidyOut = groups[key].subsidyOut + delta
            elseif delta < 0 then
                groups[key].subsidyIn = groups[key].subsidyIn + (-delta)
            end

            table.insert(groups[key].txs, id)
        end
    end

    local compactedGuildSubsidy = {}
    local compactedCount = 0
    for _, g in pairs(groups) do
        local summaryID = string.format("SUM_%s_%s", g.main, g.ym)
        local existingSum = VM.db.ledger[summaryID]
        if #g.txs > 1 or (existingSum and not existingSum.deleted and existingSum.type == "SUMMARY") then
            local baseIn = (existingSum and existingSum.contributed) or 0
            local baseOut = (existingSum and existingSum.received) or 0
            local baseGoldIn = (existingSum and existingSum.goldIn) or 0
            local baseGoldOut = (existingSum and existingSum.goldOut) or 0
            local baseItemsIn = (existingSum and existingSum.itemsIn) or 0

            local totalIn = baseIn + g.totalIn
            local totalOut = baseOut + g.totalOut
            local summaryTx = {
                id = summaryID,
                type = "SUMMARY",
                player = g.main,
                itemName = string.format("%s Monthly Summary", g.ym),
                itemLink = "SUMMARY",
                itemID = 0,
                isManual = false,
                isCompacted = true,
                contributed = totalIn,
                received = totalOut,
                goldIn = baseGoldIn + g.totalGoldIn,
                goldOut = baseGoldOut + g.totalGoldOut,
                itemsIn = baseItemsIn + g.totalItemsIn,
                unitPriceAtTime = totalIn - totalOut,
                chargedUnitPrice = 0,
                count = 1,
                timestamp = (existingSum and existingSum.timestamp) or g.ts,
                updatedAt = now,
                officer = VM:GetPlayerName(),
                source = "COMPACTED",
                deleted = false
            }

            for _, oldID in ipairs(g.txs) do
                VM.db.ledger[oldID] = nil
            end

            VM.db.ledger[summaryID] = summaryTx
            compactedCount = compactedCount + 1

            if g.subsidyIn > 0 or g.subsidyOut > 0 then
                local bucket = compactedGuildSubsidy[g.ym]
                if not bucket then
                    bucket = { inVal = 0, outVal = 0, ts = g.ts }
                    compactedGuildSubsidy[g.ym] = bucket
                end
                bucket.inVal = bucket.inVal + g.subsidyIn
                bucket.outVal = bucket.outVal + g.subsidyOut
            end
        end
    end

    -- Roll preserved subsidy/surplus into GUILD's monthly summary strictly for compacted & deleted member rows
    for ym, sub in pairs(compactedGuildSubsidy) do
        if sub.inVal > 0 or sub.outVal > 0 then
            local gSumID = "SUM_GUILD_" .. ym
            local existing = VM.db.ledger[gSumID]
            local totalIn = ((existing and existing.contributed) or 0) + sub.inVal
            local totalOut = ((existing and existing.received) or 0) + sub.outVal
            VM.db.ledger[gSumID] = {
                id = gSumID,
                type = "SUMMARY",
                player = "GUILD",
                itemName = string.format("%s Monthly Summary", ym),
                itemLink = "SUMMARY",
                itemID = 0,
                isManual = false,
                isCompacted = true,
                contributed = totalIn,
                received = totalOut,
                goldIn = (existing and existing.goldIn) or 0,
                goldOut = (existing and existing.goldOut) or 0,
                itemsIn = (existing and existing.itemsIn) or 0,
                unitPriceAtTime = totalIn - totalOut,
                chargedUnitPrice = 0,
                count = 1,
                timestamp = (existing and existing.timestamp) or sub.ts,
                updatedAt = now,
                officer = VM:GetPlayerName(),
                source = "COMPACTED",
                deleted = false
            }
        end
    end

    if compactedCount > 0 or purgedTombstones > 0 then
        VM:LogDebug(string.format("Compacted %d monthly summaries, purged %d old tombstones.", compactedCount, purgedTombstones))
    end
end

-- Removes cross-client duplicates of the same bank log line (same action/actor/item/count within 48h,
-- recorded by DIFFERENT scanners). Repeated identical transactions by the same scanner are legitimate
-- and kept. Duplicates become local tombstones (dupOf) instead of being hard-deleted, so peers cannot
-- resurrect them and the bank scanner does not re-import them.
function Ledger:CleanupDuplicates()
    if not VM.db or not VM.db.ledger then return 0 end

    local protectedSources = {
        MANUAL = true,
        MANUAL_GOLD = true,
        MANUAL_ASSIGN = true,
        MANUAL_ASSIGN_PAYMENT = true,
        PAYMENT = true,
        DEBT_WRITEOFF = true,
        REFUND = true,
        REQUEST = true,
        GOLD_REQUEST = true,
        RETURN = true,
        COMPACTED = true,
        WRITE_OFF = true,
        TAB_PURCHASE = true,
        GUILD_EXPENSE = true,
        NEED_PAYOUT = true,
    }

    local groups = {}
    for id, tx in pairs(VM.db.ledger) do
        if tx and tx.timestamp and not tx.deleted and not tx.voided and not tx.isManual and tx.type ~= "SUMMARY" and not protectedSources[tx.source or ""] then
            local groupKey = VM:GetTxMatchKey(tx)
            groups[groupKey] = groups[groupKey] or {}
            table.insert(groups[groupKey], { id = id, tx = tx })
        end
    end

    local WINDOW_48H = 172800
    local removedCount = 0

    for _, entries in pairs(groups) do
        if #entries > 1 then
            table.sort(entries, function(a, b)
                local tsA = a.tx.timestamp or 0
                local tsB = b.tx.timestamp or 0
                if tsA ~= tsB then
                    return tsA < tsB
                end
                return tostring(a.id) < tostring(b.id)
            end)

            local kept = {}
            for _, entry in ipairs(entries) do
                local dupOf = nil
                local entryOfficer = VM:NormalizeName(entry.tx.officer or "")
                for _, k in ipairs(kept) do
                    local keptOfficer = VM:NormalizeName(k.tx.officer or "")
                    local timeDiff = math.abs((entry.tx.timestamp or 0) - (k.tx.timestamp or 0))
                    -- Each kept entry absorbs at most one copy per other scanner
                    if timeDiff <= WINDOW_48H and entryOfficer ~= keptOfficer and not k.absorbed[entryOfficer] then
                        dupOf = k
                        break
                    end
                end

                if dupOf then
                    dupOf.absorbed[entryOfficer] = true
                    entry.tx.deleted = true
                    entry.tx.dupOf = dupOf.id
                    removedCount = removedCount + 1
                else
                    table.insert(kept, { id = entry.id, tx = entry.tx, absorbed = {} })
                end
            end
        end
    end

    if removedCount > 0 then
        VM:LogDebug(string.format("Ledger:CleanupDuplicates tombstoned %d cross-client duplicates.", removedCount))
        if VM.UI and VM.UI.RefreshAll then
            VM.UI:RefreshAll()
        end
    end
    return removedCount
end
