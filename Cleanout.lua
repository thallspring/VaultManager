-- Vault Manager: Clean Out (2.0.1)
-- Officers clear items with no real value (AH price per item under a threshold, default 1g) out of
-- the Guild Bank: withdraw them, sell them at a vendor and deposit the gold again.
--
-- Accounting: the withdrawals and the deposit of the sale gold are booked on GUILD (category
-- "Clean-out") instead of on the officer, so the officer is neither charged the AH value nor
-- credited a donation. What this character withdrew, still has to sell and still has to deposit is
-- kept per character in db.cleanout (local only); bank log entries are matched against it.
local VM = _G.VaultManager
local C = {}
VM.Cleanout = C

local MAX_SLOTS_PER_TAB = 98
local PENDING_TTL = 3 * 86400
C.DEFAULT_THRESHOLD = 10000 -- 1g

local function After(sec, fn)
    if C_Timer and C_Timer.After then C_Timer.After(sec, fn) else fn() end
end

local function ItemInfo(item)
    local fn = GetItemInfo or (C_Item and C_Item.GetItemInfo)
    if not fn or not item then return nil end
    return fn(item)
end

-- Bag helpers (C_Container on newer clients)
local function BagSlots(bag)
    if C_Container and C_Container.GetContainerNumSlots then return C_Container.GetContainerNumSlots(bag) or 0 end
    if GetContainerNumSlots then return GetContainerNumSlots(bag) or 0 end
    return 0
end

local function BagFreeType(bag)
    if C_Container and C_Container.GetContainerNumFreeSlots then return C_Container.GetContainerNumFreeSlots(bag) end
    if GetContainerNumFreeSlots then return GetContainerNumFreeSlots(bag) end
    return 0, 0
end

local function BagSlotInfo(bag, slot)
    if C_Container and C_Container.GetContainerItemInfo then
        local info = C_Container.GetContainerItemInfo(bag, slot)
        if info then return info.hyperlink, info.stackCount or 1, info.isLocked end
        return nil, 0, false
    elseif GetContainerItemInfo then
        local _, count, locked, _, _, _, link = GetContainerItemInfo(bag, slot)
        return link, count or 0, locked
    end
    return nil, 0, false
end

local function PickupBag(bag, slot)
    if C_Container and C_Container.PickupContainerItem then C_Container.PickupContainerItem(bag, slot)
    elseif PickupContainerItem then PickupContainerItem(bag, slot) end
end

local function UseBag(bag, slot)
    if C_Container and C_Container.UseContainerItem then C_Container.UseContainerItem(bag, slot)
    elseif UseContainerItem then UseContainerItem(bag, slot) end
end

local function EmptyBagSlot()
    for bag = 0, 4 do
        local _, bagType = BagFreeType(bag)
        if not bagType or bagType == 0 then
            for slot = 1, BagSlots(bag) do
                if not BagSlotInfo(bag, slot) then return bag, slot end
            end
        end
    end
    return nil
end

local function LinkID(link)
    return link and tonumber(tostring(link):match("item:(%d+)")) or nil
end

local function IsBankOpen()
    return VM.BankScanner and VM.BankScanner.IsBankOpen and VM.BankScanner:IsBankOpen() and true or false
end

C.merchantOpen = false
function C:IsMerchantOpen()
    if self.merchantOpen then return true end
    return MerchantFrame and MerchantFrame.IsShown and MerchantFrame:IsShown() == true or false
end

--------------------------------------------------------------------------------
-- Per-character state
--------------------------------------------------------------------------------
function C:GetState()
    if not VM.db then return nil end
    VM.db.cleanout = VM.db.cleanout or {}
    local me = VM:GetPlayerName()
    local s = VM.db.cleanout[me]
    if type(s) ~= "table" then
        s = {}
        VM.db.cleanout[me] = s
    end
    s.items = s.items or {}   -- withdrawn stacks waiting for their bank log entry: { id, count, at }
    s.sell = s.sell or {}     -- [itemID] = count still to sell
    s.gold = s.gold or {}     -- deposits waiting for their money log entry: { amount, at }
    s.saleGold = tonumber(s.saleGold) or 0
    local now = time()
    for _, list in ipairs({ s.items, s.gold }) do
        for i = #list, 1, -1 do
            if now - (tonumber(list[i].at) or 0) > PENDING_TTL then table.remove(list, i) end
        end
    end
    return s
end

function C:GetThreshold()
    local p = VM.db and VM.db.uiPrefs
    local t = p and tonumber(p.cleanoutThreshold)
    if not t or t <= 0 then t = self.DEFAULT_THRESHOLD end
    return t
end

-- Tabs the officer chose to clean (uiPrefs.cleanoutTabs = { [tab] = true }); nil = all tabs
function C:GetTabFilter()
    local p = VM.db and VM.db.uiPrefs
    local f = p and p.cleanoutTabs
    if type(f) ~= "table" or next(f) == nil then return nil end
    return f
end

function C:IsTabChosen(tab)
    local f = self:GetTabFilter()
    return f == nil or f[tonumber(tab)] == true
end

-- tabs: nil/empty = all tabs, else a list or set of tab numbers
function C:SetTabFilter(tabs)
    if not VM.db then return end
    VM.db.uiPrefs = VM.db.uiPrefs or {}
    local f = {}
    for k, v in pairs(tabs or {}) do
        local t = (v == true) and tonumber(k) or tonumber(v)
        if t then f[t] = true end
    end
    VM.db.uiPrefs.cleanoutTabs = next(f) and f or nil
end

function C:ToggleTab(tab)
    tab = tonumber(tab)
    if not tab then return end
    local cur = {}
    local f = self:GetTabFilter()
    if f then
        for t in pairs(f) do cur[t] = true end
        if cur[tab] then cur[tab] = nil else cur[tab] = true end
    else
        cur[tab] = true -- from "all tabs" to only this tab
    end
    self:SetTabFilter(cur)
end

-- Purchased tabs of the last vault scan, sorted
function C:GetTabs()
    local tabs = {}
    local inv = VM.db and VM.db.inventory
    for tabIdx, tabData in pairs((inv and inv.tabs) or {}) do
        local t = tonumber(tabIdx)
        if t and tabData and tabData.isPurchased ~= false and (not VM.IsTabPurchased or VM:IsTabPurchased(t)) then
            table.insert(tabs, t)
        end
    end
    table.sort(tabs)
    return tabs
end

-- Threshold in gold for the edit box: "5", "0.5"
function C:FormatThreshold()
    local g = self:GetThreshold() / 10000
    if g == math.floor(g) then return tostring(g) end
    return (string.format("%.2f", g):gsub("0+$", ""))
end

function C:SetThreshold(copper)
    copper = math.floor(tonumber(copper) or 0)
    if copper <= 0 or not VM.db then return end
    VM.db.uiPrefs = VM.db.uiPrefs or {}
    VM.db.uiPrefs.cleanoutThreshold = copper
end

-- Items to sell that are still in the bags: total count and vendor value
function C:GetSellableInBags()
    local s = self:GetState()
    if not s then return 0, 0 end
    local left, count, value = {}, 0, 0
    for id, n in pairs(s.sell) do left[id] = tonumber(n) or 0 end
    for bag = 0, 4 do
        for slot = 1, BagSlots(bag) do
            local link, cnt = BagSlotInfo(bag, slot)
            local id = LinkID(link)
            if id and (left[id] or 0) > 0 then
                local n = math.min(cnt or 1, left[id])
                left[id] = left[id] - n
                count = count + n
                value = value + (VM:GetItemVendorPrice(id) or 0) * n
            end
        end
    end
    return count, value
end

--------------------------------------------------------------------------------
-- Candidates
--------------------------------------------------------------------------------
-- Items members asked for or the guild collects stay in the bank
function C:GetReservedIDs()
    local ids = {}
    for _, req in pairs((VM.db and VM.db.requests) or {}) do
        if req.status == "PENDING" or req.status == "APPROVED" then
            local id = tonumber(req.itemID)
            if id and id > 0 then ids[id] = true end
        end
    end
    if VM.Needs and VM.db and VM.db.needs then
        for _, n in pairs(VM.db.needs) do
            local st = VM.Needs.GetState and VM.Needs:GetState(n)
            if st == "OPEN" or st == "STOCKED" then
                local id = tonumber(n.itemID)
                if id then ids[id] = true end
            end
        end
    end
    return ids
end

-- List of { key, tab, itemID, link, name, count, ahUnit, vendorUnit, defaultOn, noAH } from the last
-- vault scan. Items with an AH price under the threshold are selected; grey items without an AH price
-- too; other items without any AH price are listed but not selected. Items a vendor does not buy are left out.
-- allTabs = true ignores the tab choice (used for the per-tab counts in the tab picker).
function C:GetCandidates(threshold, allTabs)
    threshold = threshold or self:GetThreshold()
    local list = {}
    local inv = VM.db and VM.db.inventory
    if not inv or not inv.tabs then return list end
    local reserved = self:GetReservedIDs()
    for tabIdx, tabData in pairs(inv.tabs) do
        local t = tonumber(tabIdx)
        if t and tabData and tabData.items and tabData.isPurchased ~= false and (not VM.IsTabPurchased or VM:IsTabPurchased(t))
            and (allTabs or self:IsTabChosen(t)) then
            for _, item in pairs(tabData.items) do
                local id = tonumber(item.itemID)
                local count = tonumber(item.count) or 0
                if id and id > 0 and count > 0 and not reserved[id] then
                    local link = item.itemLink or item.link
                    local vendor = VM:GetItemVendorPrice(id)
                    if vendor and vendor > 0 then
                        local ah = VM:GetItemAHPrice(id, link)
                        local _, _, quality = ItemInfo(id)
                        local entry
                        if ah and ah > 0 then
                            if ah < threshold then entry = { defaultOn = true } end
                        elseif tonumber(quality) == 0 then
                            entry = { defaultOn = true, noAH = true }
                        else
                            entry = { defaultOn = false, noAH = true }
                        end
                        if entry then
                            entry.key = t .. ":" .. id
                            entry.tab = t
                            entry.itemID = id
                            entry.link = link
                            entry.name = item.name or (link and link:match("%[(.-)%]")) or ("Item " .. id)
                            entry.count = count
                            entry.ahUnit = ah
                            entry.vendorUnit = vendor
                            table.insert(list, entry)
                        end
                    end
                end
            end
        end
    end
    table.sort(list, function(a, b)
        if a.noAH ~= b.noAH then return not a.noAH end
        if a.tab ~= b.tab then return a.tab < b.tab end
        return tostring(a.name) < tostring(b.name)
    end)
    return list
end

--------------------------------------------------------------------------------
-- Withdraw (whole stacks only, one move at a time: the server locks the bank until it confirmed a move)
--------------------------------------------------------------------------------
function C:Withdraw(selected, onDone)
    if not VM:IsOfficer() then return end
    if self.busy then
        VM:Print("Clean Out is still busy.")
        return
    end
    if not IsBankOpen() then
        VM:Print("|cffffaa00Open the Guild Bank first.|r")
        return
    end
    -- Read the bank log first, so older withdrawals are never taken for this clean-out
    local S = VM.BankScanner
    if S and S.HasReadLogs and not S:HasReadLogs() then
        VM:Print("Reading the Guild Bank log first. Click Withdraw again in a few seconds.")
        if S.ForceScan then S:ForceScan() end
        return
    end
    local byTab, tabs = {}, {}
    for _, c in ipairs(selected or {}) do
        if not byTab[c.tab] then
            byTab[c.tab] = {}
            table.insert(tabs, c.tab)
        end
        byTab[c.tab][c.itemID] = true
    end
    table.sort(tabs)
    if #tabs == 0 then
        VM:Print("Nothing selected.")
        return
    end

    local s = self:GetState()
    local run = { stacks = 0, items = 0, value = 0 }
    self.busy = true
    local tabPos, slots, slotPos, tab, remaining = 0, nil, 0, nil, nil

    local NextTab, NextSlot
    local function Finish(msg)
        self.busy = false
        if msg then VM:Print(msg) end
        if run.stacks > 0 then
            VM:Print(string.format("Clean Out: took %d item(s) in %d stack(s) out of the Guild Bank (vendor value %s). Sell them at a vendor with |cff26a6f2Sell clean-out items|r, then deposit the gold here.",
                run.items, run.stacks, VM:FormatMoney(run.value)))
            if VM.BankScanner and VM.BankScanner.SchedulePostWithdrawScan then VM.BankScanner:SchedulePostWithdrawScan() end
        end
        if onDone then pcall(onDone) end
        if VM.UI and VM.UI.RefreshAll then VM.UI:RefreshAll() end
    end

    local function WaitArrival(st, bag, bslot, n)
        local link = BagSlotInfo(bag, bslot)
        if LinkID(link) == st.id then
            table.insert(s.items, { id = st.id, count = st.count, at = time() })
            s.sell[st.id] = (tonumber(s.sell[st.id]) or 0) + st.count
            run.stacks = run.stacks + 1
            run.items = run.items + st.count
            run.value = run.value + (VM:GetItemVendorPrice(st.id) or 0) * st.count
            if type(remaining) == "number" and remaining > 0 then remaining = remaining - 1 end
            After(0.3, NextSlot)
            return
        end
        if n < 24 then
            After(0.25, function() WaitArrival(st, bag, bslot, n + 1) end)
        else
            VM:LogDebug("Clean Out: stack did not arrive in the bags, skipped")
            NextSlot()
        end
    end

    local function Move(st, tries)
        if not IsBankOpen() then return Finish("|cffffaa00Clean Out stopped: the Guild Bank was closed.|r") end
        local bag, bslot = EmptyBagSlot()
        if not bag then return Finish("|cffffaa00Clean Out stopped: your bags are full. Sell what you took and run Clean Out again.|r") end
        ClearCursor()
        if PickupGuildBankItem then PickupGuildBankItem(tab, st.slot) end
        if GetCursorInfo and not GetCursorInfo() then
            -- The bank is still busy with the previous move
            if tries < 12 then
                After(0.5, function() Move(st, tries + 1) end)
            else
                NextSlot()
            end
            return
        end
        PickupBag(bag, bslot)
        if CursorHasItem and CursorHasItem() then ClearCursor() end
        WaitArrival(st, bag, bslot, 0)
    end

    NextSlot = function()
        slotPos = slotPos + 1
        local st = slots and slots[slotPos]
        if not st then return NextTab() end
        if type(remaining) == "number" and remaining == 0 then
            VM:Print(string.format("|cffffaa00No withdrawals left today on Guild Bank tab %d.|r", tab))
            return NextTab()
        end
        -- The slot must still hold the same stack
        local _, cnt, locked = GetGuildBankItemInfo(tab, st.slot)
        if locked or tonumber(cnt) ~= st.count or LinkID(GetGuildBankItemLink(tab, st.slot)) ~= st.id then
            return NextSlot()
        end
        Move(st, 0)
    end

    local function Collect(attempt)
        slots, slotPos = {}, 0
        for slot = 1, MAX_SLOTS_PER_TAB do
            local link = GetGuildBankItemLink(tab, slot)
            local id = LinkID(link)
            if id and byTab[tab][id] then
                local _, cnt, locked = GetGuildBankItemInfo(tab, slot)
                cnt = tonumber(cnt) or 0
                if cnt > 0 and not locked then table.insert(slots, { slot = slot, id = id, count = cnt }) end
            end
        end
        if #slots == 0 and attempt < 3 then
            if QueryGuildBankTab then QueryGuildBankTab(tab) end
            After(0.6, function() Collect(attempt + 1) end)
            return
        end
        remaining = nil
        if GetGuildBankTabInfo then
            local _, _, isViewable, _, _, rem = GetGuildBankTabInfo(tab)
            if isViewable == false then slots = {} end
            if type(rem) == "number" and rem >= 0 then remaining = rem end
        end
        NextSlot()
    end

    NextTab = function()
        tabPos = tabPos + 1
        tab = tabs[tabPos]
        if not tab then return Finish() end
        if not IsBankOpen() then return Finish("|cffffaa00Clean Out stopped: the Guild Bank was closed.|r") end
        local cur = GetCurrentGuildBankTab and GetCurrentGuildBankTab() or 0
        if cur ~= tab then
            if SetCurrentGuildBankTab then SetCurrentGuildBankTab(tab) end
            if QueryGuildBankTab then QueryGuildBankTab(tab) end
            After(0.5, function() Collect(1) end)
        else
            Collect(1)
        end
    end

    VM:Print("Clean Out: taking the selected items out of the Guild Bank...")
    NextTab()
end

--------------------------------------------------------------------------------
-- Sell at a vendor (only what Clean Out took out) and deposit the gold
--------------------------------------------------------------------------------
function C:Sell(onDone)
    if self.selling or not VM:IsOfficer() then return end
    if not self:IsMerchantOpen() then
        VM:Print("|cffffaa00Talk to a vendor first.|r")
        return
    end
    local s = self:GetState()
    if not s then return end
    local left, queue = {}, {}
    for id, n in pairs(s.sell) do left[id] = tonumber(n) or 0 end
    for bag = 0, 4 do
        for slot = 1, BagSlots(bag) do
            local link, cnt, locked = BagSlotInfo(bag, slot)
            local id = LinkID(link)
            cnt = tonumber(cnt) or 1
            -- Whole stacks only; a bigger stack would sell some of the officer's own items
            if id and not locked and (left[id] or 0) >= cnt then
                left[id] = left[id] - cnt
                table.insert(queue, { bag = bag, slot = slot, id = id, count = cnt })
            end
        end
    end
    if #queue == 0 then
        VM:Print("No clean-out items in your bags to sell.")
        return
    end
    self.selling = true
    local sold, value, i = 0, 0, 0
    local function Done()
        self.selling = false
        for id, n in pairs(s.sell) do
            if (tonumber(n) or 0) <= 0 then s.sell[id] = nil end
        end
        if sold > 0 then
            VM:Print(string.format("Clean Out: sold %d item(s) for %s. Deposit it in the Guild Bank with |cff26a6f2Deposit sale gold|r (Clean Out window).",
                sold, VM:FormatMoney(value)))
        end
        if onDone then pcall(onDone) end
        if VM.UI and VM.UI.RefreshAll then VM.UI:RefreshAll() end
    end
    local function Step()
        i = i + 1
        local q = queue[i]
        if not q or not self:IsMerchantOpen() then return Done() end
        UseBag(q.bag, q.slot)
        After(0.3, function()
            if LinkID((BagSlotInfo(q.bag, q.slot))) ~= q.id then
                local v = (VM:GetItemVendorPrice(q.id) or 0) * q.count
                s.sell[q.id] = math.max(0, (tonumber(s.sell[q.id]) or 0) - q.count)
                s.saleGold = (tonumber(s.saleGold) or 0) + v
                sold = sold + q.count
                value = value + v
            end
            Step()
        end)
    end
    Step()
end

function C:DepositSaleGold()
    if not VM:IsOfficer() then return end
    local s = self:GetState()
    if not s then return end
    if not IsBankOpen() then
        VM:Print("|cffffaa00Open the Guild Bank first.|r")
        return
    end
    local amount = math.min(tonumber(s.saleGold) or 0, (GetMoney and GetMoney()) or 0)
    if amount <= 0 then
        VM:Print("No sale gold to deposit.")
        return
    end
    if not DepositGuildBankMoney then return end
    table.insert(s.gold, { amount = amount, at = time() })
    s.saleGold = math.max(0, (tonumber(s.saleGold) or 0) - amount)
    DepositGuildBankMoney(amount)
    VM:Print(string.format("Clean Out: deposited %s. It is booked on the guild (Clean-out).", VM:FormatMoney(amount)))
    if VM.BankScanner and VM.BankScanner.SchedulePostWithdrawScan then VM.BankScanner:SchedulePostWithdrawScan() end
    if VM.UI and VM.UI.RefreshAll then VM.UI:RefreshAll() end
end

--------------------------------------------------------------------------------
-- Ledger: book this character's clean-out moves on GUILD
--------------------------------------------------------------------------------
local function BookOnGuild(tx, note)
    tx.player = "GUILD"
    tx.attributedTo = "GUILD"
    tx.guildCategory = "CLEANOUT"
    tx.note = note
    tx.updatedAt = math.max(time(), (tonumber(tx.updatedAt) or 0) + 1)
    VM.Comms:BroadcastTransaction(tx)
end

local function IsGoldTx(tx)
    return tonumber(tx.itemID) == 0 or tx.itemLink == "GOLD"
end

-- Called by the money log scan before a deposit is booked: returns the transaction when it was one of
-- this character's clean-out deposits (never booked as a transfer of held member payments)
function C:ClaimGoldDeposit(actor, copper, ts)
    if not VM.db or not VM:IsSameCharacter(actor, VM:GetPlayerName()) then return nil end
    local s = self:GetState()
    if not s or #s.gold == 0 then return nil end
    for i, g in ipairs(s.gold) do
        if tonumber(g.amount) == tonumber(copper) then
            table.remove(s.gold, i)
            return VM.Ledger:RecordGoldDeposit("GUILD", copper, "BANK_MONEY_LOG", actor, "GUILD", ts, "Clean-out: vendor sale", "CLEANOUT")
        end
    end
    return nil
end

-- Entries already in the Ledger (booked on this officer, e.g. scanned by another member) are moved to
-- GUILD. Only entries that arrived after the clean-out started are considered.
function C:Reconcile()
    if not VM.db or not VM.db.ledger or not VM.Comms then return 0 end
    local s = self:GetState()
    if not s or (#s.items == 0 and #s.gold == 0) then return 0 end
    local me = VM:GetPlayerName()
    local cands = {}
    for _, tx in pairs(VM.db.ledger) do
        if tx and not tx.deleted and not tx.voided and not tx.isDerived and tx.type ~= "SUMMARY"
            and VM:NormalizeName(tx.player) ~= "GUILD"
            and VM:IsSameCharacter(tx.rawSender or tx.player, me) then
            local dir = VM:NormalizeAction(tx.type)
            if (dir == "OUT" and (tx.source == "BANK_LOG" or tx.source == "FFA_SCAN") and not IsGoldTx(tx))
                or (dir == "IN" and tx.source == "BANK_MONEY_LOG" and IsGoldTx(tx)) then
                table.insert(cands, tx)
            end
        end
    end
    table.sort(cands, function(a, b) return (a.timestamp or 0) < (b.timestamp or 0) end)
    local changed = 0
    for _, tx in ipairs(cands) do
        local list = IsGoldTx(tx) and s.gold or s.items
        for i, p in ipairs(list) do
            local at = tonumber(p.at) or 0
            local fresh = (tonumber(tx.updatedAt) or 0) >= at - 5 and (tonumber(tx.timestamp) or 0) >= at - 7200
            local match
            if IsGoldTx(tx) then
                match = (tonumber(tx.unitPriceAtTime) or 0) * (tonumber(tx.count) or 1) == tonumber(p.amount)
            else
                match = tonumber(tx.itemID) == tonumber(p.id) and tonumber(tx.count) == tonumber(p.count)
            end
            if fresh and match then
                table.remove(list, i)
                BookOnGuild(tx, IsGoldTx(tx) and "Clean-out: vendor sale" or "Clean-out (sold to a vendor)")
                changed = changed + 1
                break
            end
        end
    end
    if changed > 0 then
        VM:LogDebug(string.format("Clean Out: %d Ledger entr%s booked on the guild", changed, changed == 1 and "y" or "ies"))
        if VM.Ledger and VM.Ledger.InvalidateRequestIndex then VM.Ledger:InvalidateRequestIndex() end
    end
    return changed
end

--------------------------------------------------------------------------------
-- Window
--------------------------------------------------------------------------------
local frame
local ROW_H = 22

local function W() return VM.UI and VM.UI.W end

function C:CreateFrame()
    local w = W()
    local THEME = w.THEME
    frame = CreateFrame("Frame", "VaultManagerCleanoutFrame", UIParent, "BackdropTemplate")
    frame:SetSize(520, 470)
    frame:SetPoint("CENTER")
    -- Always in front of the main window (which is DIALOG and raises itself on click)
    frame:SetFrameStrata("FULLSCREEN_DIALOG")
    frame:SetFrameLevel(50)
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    w.ApplyModernBackdrop(frame, THEME.bg, THEME.accent)
    frame:Hide()
    if UISpecialFrames then table.insert(UISpecialFrames, "VaultManagerCleanoutFrame") end
    frame.selected = {}

    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 12, -12)
    title:SetText("|cff26a6f2Clean Out|r — items worth less than")

    local thrBox = w.CreateModernEditBox(frame, 40, 20, false)
    thrBox:SetPoint("LEFT", title, "RIGHT", 6, 0)
    local gLbl = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    gLbl:SetPoint("LEFT", thrBox, "RIGHT", 4, 0)
    gLbl:SetText("g on the AH")
    -- Read the value before ClearFocus: ClearFocus fires OnEditFocusLost at once, which rewrites the text
    local function ApplyThreshold(selfBox)
        local txt = tostring(selfBox:GetText() or ""):gsub(",", ".")
        local g = tonumber(txt)
        if g and g > 0 and math.floor(g * 10000) ~= C:GetThreshold() then
            C:SetThreshold(g * 10000)
            frame.selected = {}
            frame.list = nil
        end
    end
    thrBox:SetScript("OnEnterPressed", function(selfBox)
        ApplyThreshold(selfBox)
        selfBox:ClearFocus()
        C:RefreshFrame()
    end)
    thrBox:SetScript("OnEditFocusLost", function(selfBox)
        ApplyThreshold(selfBox)
        selfBox:SetText(C:FormatThreshold())
        C:RefreshFrame()
    end)
    frame.thrBox = thrBox

    local closeBtn = w.CreateModernButton(frame, 22, 22, "X", THEME.red)
    closeBtn:SetPoint("TOPRIGHT", -10, -10)
    closeBtn:SetScript("OnClick", function() frame:Hide() end)

    local sub = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    sub:SetPoint("TOPLEFT", 12, -36)
    sub:SetPoint("TOPRIGHT", -12, -36)
    sub:SetJustifyH("LEFT")
    sub:SetText("Take the selected items out, sell them at a vendor and deposit the gold. Everything is booked on the guild. Requested items and Guild Needs are not listed.")
    frame.sub = sub

    -- Tab choice and select all / none
    local tabLbl = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    tabLbl:SetPoint("TOPLEFT", 12, -70)
    tabLbl:SetText("Tabs:")
    local tabBtn = w.CreateModernButton(frame, 230, 22, "All tabs", THEME.accent)
    tabBtn:SetPoint("LEFT", tabLbl, "RIGHT", 6, 0)
    w.AttachHelp(tabBtn, "Choose which Guild Bank tabs to clean: one, several or all.")
    tabBtn:SetScript("OnClick", function() C:ToggleTabPicker() end)
    frame.tabBtn = tabBtn

    local noneBtn = w.CreateModernButton(frame, 60, 22, "None", THEME.accent)
    noneBtn:SetPoint("TOPRIGHT", -12, -66)
    noneBtn:SetScript("OnClick", function() C:SelectAll(false) end)
    local allBtn = w.CreateModernButton(frame, 60, 22, "All", THEME.accent)
    allBtn:SetPoint("RIGHT", noneBtn, "LEFT", -6, 0)
    allBtn:SetScript("OnClick", function() C:SelectAll(true) end)
    local selLbl = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    selLbl:SetPoint("RIGHT", allBtn, "LEFT", -6, 0)
    selLbl:SetText("Select:")

    frame.scroll = w.CreateScrollArea(frame, -94, 104)
    frame.scroll.content:SetSize(480, 1)

    local summary = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    summary:SetPoint("BOTTOMLEFT", 12, 80)
    summary:SetPoint("BOTTOMRIGHT", -12, 80)
    summary:SetJustifyH("LEFT")
    frame.summary = summary

    local pending = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    pending:SetPoint("BOTTOMLEFT", 12, 62)
    pending:SetPoint("BOTTOMRIGHT", -12, 62)
    pending:SetJustifyH("LEFT")
    frame.pending = pending

    local wdBtn = w.CreateModernButton(frame, 140, 26, "Withdraw Selected", THEME.accent)
    wdBtn:SetPoint("BOTTOMLEFT", 12, 14)
    w.AttachHelp(wdBtn, "Takes the selected stacks out of the open Guild Bank into your bags (whole stacks, one at a time).")
    wdBtn:SetScript("OnClick", function()
        local sel = {}
        for _, c in ipairs(frame.list or {}) do
            if C:IsSelected(c) then table.insert(sel, c) end
        end
        C:Withdraw(sel, function() C:RefreshFrame() end)
        C:RefreshFrame()
    end)
    frame.wdBtn = wdBtn

    local sellBtn = w.CreateModernButton(frame, 150, 26, "Sell clean-out items", THEME.green)
    sellBtn:SetPoint("LEFT", wdBtn, "RIGHT", 8, 0)
    w.AttachHelp(sellBtn, "At a vendor: sells only the items Clean Out took out of the Guild Bank.")
    sellBtn:SetScript("OnClick", function() C:Sell(function() C:RefreshFrame() end) end)
    frame.sellBtn = sellBtn

    local depBtn = w.CreateModernButton(frame, 160, 26, "Deposit sale gold", THEME.green)
    depBtn:SetPoint("LEFT", sellBtn, "RIGHT", 8, 0)
    w.AttachHelp(depBtn, "At the Guild Bank: deposits the gold from the sale. It is booked on the guild, not as your donation.")
    depBtn:SetScript("OnClick", function() C:DepositSaleGold() C:RefreshFrame() end)
    frame.depBtn = depBtn

    local hint = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hint:SetPoint("BOTTOMLEFT", 12, 46)
    hint:SetPoint("BOTTOMRIGHT", -12, 46)
    hint:SetJustifyH("LEFT")
    frame.hint = hint

    frame:SetScript("OnShow", function() C:RefreshFrame() end)
    frame:SetScript("OnHide", function() if frame.picker then frame.picker:Hide() end end)
end

function C:SelectAll(on)
    if not frame then return end
    for _, c in ipairs(frame.list or {}) do frame.selected[c.key] = on and true or false end
    self:RefreshFrame(true)
end

-- Label for the tab button: "All tabs", one tab name, or "3 tabs"
function C:GetTabFilterLabel()
    local f = self:GetTabFilter()
    if not f then return "All tabs" end
    local chosen = {}
    for _, t in ipairs(self:GetTabs()) do
        if f[t] then table.insert(chosen, t) end
    end
    if #chosen == 0 then return "All tabs" end
    if #chosen == 1 then return (VM.GetTabDisplayName and VM:GetTabDisplayName(chosen[1])) or ("Tab " .. chosen[1]) end
    return string.format("%d tabs", #chosen)
end

function C:ToggleTabPicker()
    if not frame then return end
    local w = W()
    local THEME = w.THEME
    local p = frame.picker
    if p and p:IsShown() then p:Hide() return end
    if not p then
        p = CreateFrame("Frame", nil, frame, "BackdropTemplate")
        p:SetFrameStrata("FULLSCREEN_DIALOG")
        p:SetFrameLevel(frame:GetFrameLevel() + 20)
        p:EnableMouse(true)
        w.ApplyModernBackdrop(p, THEME.bg, THEME.accent)
        p.rows = {}
        local allBtn = w.CreateModernButton(p, 100, 20, "All tabs", THEME.accent)
        allBtn:SetPoint("BOTTOMLEFT", 8, 8)
        allBtn:SetScript("OnClick", function()
            C:SetTabFilter(nil)
            frame.selected = {}
            C:RefreshFrame()
        end)
        local doneBtn = w.CreateModernButton(p, 60, 20, "Done", THEME.green)
        doneBtn:SetPoint("BOTTOMRIGHT", -8, 8)
        doneBtn:SetScript("OnClick", function() p:Hide() end)
        frame.picker = p
    end
    p:ClearAllPoints()
    p:SetPoint("TOPLEFT", frame.tabBtn, "BOTTOMLEFT", 0, -2)
    p:Show()
    self:RefreshTabPicker()
end

function C:RefreshTabPicker()
    local p = frame and frame.picker
    if not p or not p:IsShown() then return end
    local counts = {}
    for _, c in ipairs(self:GetCandidates(nil, true)) do counts[c.tab] = (counts[c.tab] or 0) + 1 end
    local tabs = self:GetTabs()
    local f = self:GetTabFilter()
    for _, r in ipairs(p.rows) do r:Hide() end
    for i, t in ipairs(tabs) do
        local r = p.rows[i]
        if not r then
            r = CreateFrame("CheckButton", nil, p, "UICheckButtonTemplate")
            r:SetSize(20, 20)
            r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r.text:SetPoint("LEFT", r, "RIGHT", 4, 0)
            r.text:SetWidth(220)
            r.text:SetJustifyH("LEFT")
            r:SetScript("OnClick", function(selfCb)
                C:ToggleTab(selfCb.tab)
                frame.selected = {}
                C:RefreshFrame()
            end)
            p.rows[i] = r
        end
        r.tab = t
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 8, -8 - (i - 1) * 22)
        r:SetChecked(f ~= nil and f[t] == true)
        local name = (VM.GetTabDisplayName and VM:GetTabDisplayName(t)) or ("Tab " .. t)
        local n = counts[t] or 0
        r.text:SetText(string.format("%s |cff999999(%d)|r", name, n))
        r:Show()
    end
    p:SetSize(260, 44 + math.max(1, #tabs) * 22)
end

function C:IsSelected(c)
    local v = frame and frame.selected[c.key]
    if v == nil then return c.defaultOn == true end
    return v == true
end

local function CreateRow(content)
    local w = W()
    local THEME = w.THEME
    local row = CreateFrame("Frame", nil, content, "BackdropTemplate")
    row:SetSize(480, ROW_H)
    w.ApplyModernBackdrop(row, THEME.rowOdd, { 0, 0, 0, 0 })
    row:EnableMouse(true)

    row.cb = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
    row.cb:SetSize(20, 20)
    row.cb:SetPoint("LEFT", 2, 0)
    row.cb:SetScript("OnClick", function(selfCb)
        if row.cand and frame then
            frame.selected[row.cand.key] = selfCb:GetChecked() and true or false
            C:RefreshFrame(true)
        end
    end)

    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.name:SetPoint("LEFT", 26, 0)
    row.name:SetWidth(230)
    row.name:SetJustifyH("LEFT")

    row.info = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.info:SetPoint("RIGHT", -6, 0)
    row.info:SetWidth(220)
    row.info:SetJustifyH("RIGHT")

    row:SetScript("OnEnter", function(selfRow)
        local c = selfRow.cand
        if not c then return end
        GameTooltip:SetOwner(selfRow, "ANCHOR_RIGHT")
        if c.link and GameTooltip.SetHyperlink then
            GameTooltip:SetHyperlink(c.link)
        else
            GameTooltip:SetText(c.name or "Item", 1, 1, 1)
        end
        if c.noAH then
            GameTooltip:AddLine("Nobody in the guild has an AH price for this item.", 1, 0.67, 0, true)
        end
        -- The row shows totals for the whole amount; per item here
        if (c.count or 1) > 1 then
            GameTooltip:AddLine(string.format("Each: %sAH, vendor %s", c.ahUnit and (VM:FormatMoneyShort(c.ahUnit) .. " ") or "no price on the ",
                VM:FormatMoneyShort(c.vendorUnit or 0)), 0.8, 0.8, 0.8)
        end
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return row
end

function C:RefreshFrame(keepList)
    if not frame or not frame:IsShown() then return end
    local w = W()
    local THEME = w.THEME
    if not frame.thrBox:HasFocus() then
        frame.thrBox:SetText(self:FormatThreshold())
    end
    if not VM:IsOfficer() then frame:Hide() return end
    if not keepList or not frame.list then frame.list = self:GetCandidates() end
    frame.tabBtn:SetText(self:GetTabFilterLabel())
    self:RefreshTabPicker()
    local list = frame.list

    local content = frame.scroll.content
    for _, r in ipairs(frame.scroll.rows) do r:Hide() end
    local y, selStacks, selItems, selAH, selVendor = 0, 0, 0, 0, 0
    for i, c in ipairs(list) do
        local row = frame.scroll.rows[i]
        if not row then
            row = CreateRow(content)
            frame.scroll.rows[i] = row
        end
        row.cand = c
        local bg = (i % 2 == 0) and THEME.rowEven or THEME.rowOdd
        row:SetBackdropColor(bg[1], bg[2], bg[3], bg[4])
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 0, -y)
        local on = self:IsSelected(c)
        row.cb:SetChecked(on)
        row.name:SetText(string.format("%dx %s", c.count, c.link or c.name))
        local ahTxt = c.ahUnit and ("AH " .. VM:FormatMoneyShort(c.ahUnit * c.count)) or "|cffffaa00no AH price|r"
        row.info:SetText(string.format("|cff999999%s|r  %s  vendor %s", (VM.GetTabDisplayName and VM:GetTabDisplayName(c.tab)) or ("Tab " .. c.tab),
            ahTxt, VM:FormatMoneyShort((c.vendorUnit or 0) * c.count)))
        row:Show()
        if on then
            selStacks = selStacks + 1
            selItems = selItems + c.count
            selAH = selAH + (c.ahUnit or c.vendorUnit or 0) * c.count
            selVendor = selVendor + (c.vendorUnit or 0) * c.count
        end
        y = y + ROW_H
    end
    content:SetHeight(math.max(1, y))

    if #list == 0 then
        frame.summary:SetText(self:GetTabFilter() and "Nothing on the chosen tabs is worth less than that (from the last scan)."
            or "Nothing in the Guild Bank is worth less than that (from the last scan).")
    else
        frame.summary:SetText(string.format("Selected: %d item(s) of %d kind(s). AH value %s, vendor pays %s.",
            selItems, selStacks, VM:FormatMoneyShort(selAH), VM:FormatMoneyShort(selVendor)))
    end

    local toSell, sellValue = self:GetSellableInBags()
    local s = self:GetState()
    local saleGold = s and tonumber(s.saleGold) or 0
    local parts = {}
    if toSell > 0 then table.insert(parts, string.format("In your bags to sell: %d item(s) (%s)", toSell, VM:FormatMoneyShort(sellValue))) end
    if saleGold > 0 then table.insert(parts, "Sale gold to deposit: " .. VM:FormatMoneyShort(saleGold)) end
    frame.pending:SetText(table.concat(parts, "   "))

    local bankOpen, merchant = IsBankOpen(), self:IsMerchantOpen()
    frame.wdBtn:SetModernEnabled(bankOpen and not self.busy and selStacks > 0)
    frame.sellBtn:SetModernEnabled(merchant and toSell > 0 and not self.selling)
    frame.depBtn:SetModernEnabled(bankOpen and saleGold > 0)
    if self.busy then
        frame.hint:SetText("Taking items out of the Guild Bank...")
    elseif not bankOpen and not merchant then
        frame.hint:SetText("Withdraw and deposit work at the open Guild Bank, selling at a vendor.")
    else
        frame.hint:SetText("")
    end
end

function C:Toggle()
    if not VM:IsOfficer() then
        VM:Print("Clean Out is for officers.")
        return
    end
    if not W() then return end
    if not frame then self:CreateFrame() end
    if frame:IsShown() then
        frame:Hide()
    else
        frame.selected = {}
        frame.list = nil
        self:PlaceFrame()
        frame:Show()
        if frame.Raise then frame:Raise() end
    end
end

-- Next to the main window: right side when it fits on screen, else left side, else on top of it
function C:PlaceFrame()
    if not frame then return end
    local main = _G.VaultManagerMainFrame
    frame:ClearAllPoints()
    if not main or not main.IsShown or main:IsShown() ~= true then
        frame:SetPoint("CENTER")
        return
    end
    local screenW = (GetScreenWidth and GetScreenWidth()) or 1920
    local scale = (main.GetEffectiveScale and main:GetEffectiveScale()) or 1
    local fscale = (frame.GetEffectiveScale and frame:GetEffectiveScale()) or 1
    local left = tonumber(main.GetLeft and main:GetLeft()) or 0
    local right = tonumber(main.GetRight and main:GetRight()) or 0
    local need = (tonumber(frame.GetWidth and frame:GetWidth()) or 520) * fscale + 6
    local uiW = screenW * ((UIParent and UIParent.GetEffectiveScale and UIParent:GetEffectiveScale()) or 1)
    if right > 0 and right * scale + need <= uiW then
        frame:SetPoint("TOPLEFT", main, "TOPRIGHT", 4, 0)
    elseif left > 0 and left * scale >= need then
        frame:SetPoint("TOPRIGHT", main, "TOPLEFT", -4, 0)
    else
        frame:SetPoint("CENTER", main, "CENTER", 0, 0)
    end
end

function C:Open()
    if not frame or not frame:IsShown() then self:Toggle() else self:RefreshFrame() end
end

--------------------------------------------------------------------------------
-- Vendor button
--------------------------------------------------------------------------------
local merchantBtn

local function UpdateMerchantButton()
    if not C:IsMerchantOpen() or not VM:IsOfficer() then
        if merchantBtn then merchantBtn:Hide() end
        return
    end
    local n, value = C:GetSellableInBags()
    if n <= 0 then
        if merchantBtn then merchantBtn:Hide() end
        return
    end
    local w = W()
    if not w then return end
    if not merchantBtn then
        merchantBtn = w.CreateModernButton(UIParent, 190, 26, "", w.THEME.green)
        merchantBtn:SetFrameStrata("DIALOG")
        merchantBtn:SetScript("OnClick", function()
            C:Sell(function()
                UpdateMerchantButton()
                C:RefreshFrame()
            end)
        end)
        w.AttachHelp(merchantBtn, "Vault Manager: sells only the items Clean Out took out of the Guild Bank.")
    end
    merchantBtn:ClearAllPoints()
    if MerchantFrame and MerchantFrame.IsShown and MerchantFrame:IsShown() == true then
        merchantBtn:SetPoint("TOPLEFT", MerchantFrame, "TOPRIGHT", 4, -24)
    else
        merchantBtn:SetPoint("CENTER", 0, 200)
    end
    merchantBtn:SetText(string.format("Sell clean-out items (%d)", n))
    merchantBtn:Show()
end

local ev = CreateFrame("Frame")
for _, e in ipairs({ "MERCHANT_SHOW", "MERCHANT_CLOSED" }) do pcall(ev.RegisterEvent, ev, e) end
ev:SetScript("OnEvent", function(_, event)
    if event == "MERCHANT_SHOW" then
        C.merchantOpen = true
        UpdateMerchantButton()
        local n, value = C:GetSellableInBags()
        if n > 0 and VM:IsOfficer() then
            VM:Print(string.format("You carry %d clean-out item(s) from the Guild Bank (%s at the vendor).", n, VM:FormatMoney(value)))
        end
    else
        C.merchantOpen = false
        if merchantBtn then merchantBtn:Hide() end
    end
    C:RefreshFrame()
end)
