-- Vault Manager: Clean Out (2.0.1)
-- Officers clear items with no real value (AH price per item under a threshold, default 1g) out of
-- the Guild Bank: withdraw them, sell them at a vendor and deposit the gold again.
-- 2.0.3: each line goes to the vendor or to the AH; everything taken out is listed until it is sold, put back,
-- moved between vendor and AH or marked destroyed. AH items are listed at the auction house (one click puts
-- a stack in the auction slot), sales are read from the "Auction successful" mails (sale minus the AH cut;
-- lost deposits of expired auctions are taken off), unsold items can go on the AH again, to a vendor or back
-- into the bank.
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
    s.ah = s.ah or {}         -- [itemID] = count taken out for the AH and not sold, sent to a vendor or returned yet
    s.posted = s.posted or {} -- auctions running: { id, count, deposit, at }
    s.returns = s.returns or {} -- AH items put back into the bank, waiting for their bank log entry: { id, count, at }
    s.destroy = s.destroy or {} -- [itemID] = count taken out to be destroyed, still in the bags (the officer deletes it)
    local now = time()
    for i = #s.posted, 1, -1 do
        if now - (tonumber(s.posted[i].at) or 0) > 30 * 86400 then table.remove(s.posted, i) end
    end
    for _, list in ipairs({ s.items, s.gold, s.returns }) do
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
function C:IsShowAll()
    return VM.db and VM.db.uiPrefs and VM.db.uiPrefs.cleanoutShowAll == true or false
end

function C:SetShowAll(on)
    if not VM.db then return end
    VM.db.uiPrefs = VM.db.uiPrefs or {}
    VM.db.uiPrefs.cleanoutShowAll = on and true or nil
end

-- Each line has a defaultMode: "VENDOR" for items under the limit, "AH" for the rest (shown with
-- "Show all items"); items a vendor does not buy can only go to the AH (canVendor = false).
function C:GetCandidates(threshold, allTabs, showAll)
    threshold = threshold or self:GetThreshold()
    if showAll == nil then showAll = self:IsShowAll() end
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
                    local canVendor = (vendor and vendor > 0) and true or false
                    do
                        local ah = VM:GetItemAHPrice(id, link)
                        local _, _, quality = ItemInfo(id)
                        local entry
                        if not canVendor then
                            if showAll then entry = { defaultOn = false, noAH = not (ah and ah > 0), defaultMode = "AH" } end
                        elseif ah and ah > 0 then
                            if ah < threshold then entry = { defaultOn = true, defaultMode = "VENDOR" }
                            elseif showAll then entry = { defaultOn = false, defaultMode = "AH" } end
                        elseif tonumber(quality) == 0 then
                            entry = { defaultOn = true, noAH = true, defaultMode = "VENDOR" }
                        else
                            entry = { defaultOn = false, noAH = true, defaultMode = "VENDOR" }
                        end
                        if entry then
                            entry.canVendor = canVendor
                            entry.overLimit = (ah and ah >= threshold) or (not canVendor) or nil
                            entry.key = t .. ":" .. id
                            entry.tab = t
                            entry.itemID = id
                            entry.link = link
                            entry.name = item.name or (link and link:match("%[(.-)%]")) or ("Item " .. id)
                            entry.count = count
                            entry.ahUnit = ah
                            entry.vendorUnit = vendor or 0
                            table.insert(list, entry)
                        end
                    end
                end
            end
        end
    end
    table.sort(list, function(a, b)
        if (a.overLimit and true or false) ~= (b.overLimit and true or false) then return not a.overLimit end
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
        if c.mode == "DESTROY" then
            byTab[c.tab][c.itemID] = "DESTROY"
        else
            byTab[c.tab][c.itemID] = (c.mode == "AH" or c.canVendor == false) and "AH" or "VENDOR"
        end
    end
    table.sort(tabs)
    if #tabs == 0 then
        VM:Print("Nothing selected.")
        return
    end

    local s = self:GetState()
    local run = { stacks = 0, items = 0, value = 0, ahItems = 0, destroyItems = 0 }
    -- Every stack of this run is matched against log entries that arrive after the run started (another
    -- member's client may book the bank log before the stack shows up in our bags)
    local runStart = time()
    self.busy = true
    local tabPos, slots, slotPos, tab, remaining = 0, nil, 0, nil, nil

    local NextTab, NextSlot
    local function Finish(msg)
        self.busy = false
        if msg then VM:Print(msg) end
        if run.stacks > 0 then
            local vendorItems = run.items - run.ahItems - run.destroyItems
            if run.destroyItems > 0 then
                VM:Print(string.format("Clean Out: took %d item(s) out to destroy. Delete them from your bags; they are booked on the guild.", run.destroyItems))
            end
            if vendorItems > 0 then
                VM:Print(string.format("Clean Out: took %d item(s) out for a vendor (vendor value %s). Sell them with |cff26a6f2Sell clean-out items|r, then deposit the gold here.",
                    vendorItems, VM:FormatMoney(run.value)))
            end
            if run.ahItems > 0 then
                VM:Print(string.format("Clean Out: took %d item(s) out for the AH. At the auction house Vault Manager lists them; the sales are read from your mail.", run.ahItems))
            end
            if VM.BankScanner and VM.BankScanner.SchedulePostWithdrawScan then VM.BankScanner:SchedulePostWithdrawScan() end
            C:ScheduleReconcile()
        end
        if onDone then pcall(onDone) end
        if VM.UI and VM.UI.RefreshAll then VM.UI:RefreshAll() end
    end

    local function WaitArrival(st, bag, bslot, n)
        local link = BagSlotInfo(bag, bslot)
        if LinkID(link) == st.id then
            local mode = byTab[tab][st.id]
            local forAH = mode == "AH"
            table.insert(s.items, { id = st.id, count = st.count, at = runStart, ah = forAH or nil, destroy = (mode == "DESTROY") or nil })
            if mode == "DESTROY" then
                s.destroy[st.id] = (tonumber(s.destroy[st.id]) or 0) + st.count
                run.destroyItems = run.destroyItems + st.count
            elseif forAH then
                s.ah[st.id] = (tonumber(s.ah[st.id]) or 0) + st.count
                run.ahItems = run.ahItems + st.count
            else
                s.sell[st.id] = (tonumber(s.sell[st.id]) or 0) + st.count
                run.value = run.value + (VM:GetItemVendorPrice(st.id) or 0) * st.count
            end
            run.stacks = run.stacks + 1
            run.items = run.items + st.count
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

-- Sale gold is deposited in whole gold, rounded like request prices (nearest gold, at least 1g);
-- capped to the whole gold in the bags. Returns the amount to deposit (0 = nothing).
function C:GetDepositAmount(saleGold, money)
    local sale = math.floor(tonumber(saleGold) or 0)
    if sale <= 0 then return 0 end
    local amount = math.max(10000, math.floor((sale + 5000) / 10000) * 10000)
    money = tonumber(money)
    if money and money < amount then amount = math.floor(money / 10000) * 10000 end
    return math.max(0, amount)
end

function C:DepositSaleGold()
    if not VM:IsOfficer() then return end
    local s = self:GetState()
    if not s then return end
    if not IsBankOpen() then
        VM:Print("|cffffaa00Open the Guild Bank first.|r")
        return
    end
    local sale = tonumber(s.saleGold) or 0
    if sale <= 0 then
        VM:Print("No sale gold to deposit.")
        return
    end
    local amount = self:GetDepositAmount(sale, (GetMoney and GetMoney()) or 0)
    if amount <= 0 then
        VM:Print("|cffffaa00You need at least 1g in your bags to deposit the sale gold.|r")
        return
    end
    if not DepositGuildBankMoney then return end
    table.insert(s.gold, { amount = amount, at = time() })
    -- The whole rounded amount settles the sale; only a deposit cut short by the bags leaves a rest
    local full = self:GetDepositAmount(sale)
    s.saleGold = (amount >= full) and 0 or math.max(0, sale - amount)
    DepositGuildBankMoney(amount)
    VM:Print(string.format("Clean Out: deposited %s. It is booked on the guild (Clean-out).", VM:FormatMoney(amount)))
    if VM.BankScanner and VM.BankScanner.SchedulePostWithdrawScan then VM.BankScanner:SchedulePostWithdrawScan() end
    C:ScheduleReconcile()
    if VM.UI and VM.UI.RefreshAll then VM.UI:RefreshAll() end
end

--------------------------------------------------------------------------------
-- AH: items taken out for the auction house
--------------------------------------------------------------------------------
local function BagCount(id)
    local n = 0
    for bag = 0, 4 do
        for slot = 1, BagSlots(bag) do
            local link, cnt = BagSlotInfo(bag, slot)
            if LinkID(link) == id then n = n + (tonumber(cnt) or 1) end
        end
    end
    return n
end

function C:GetPostedCount(id)
    local s = self:GetState()
    local n = 0
    for _, p in ipairs((s and s.posted) or {}) do
        if p.id == id then n = n + (tonumber(p.count) or 0) end
    end
    return n
end

-- AH items not sold yet: list of { id, total, posted, inBags, name, link, ahUnit }
function C:GetAHItems()
    local s = self:GetState()
    local list = {}
    if not s then return list end
    for id, n in pairs(s.ah) do
        n = tonumber(n) or 0
        if n > 0 then
            local posted = math.min(n, self:GetPostedCount(id))
            local name, link = ItemInfo(id)
            table.insert(list, {
                id = id, total = n, posted = posted,
                inBags = math.min(BagCount(id), n - posted),
                name = name or ("Item " .. id), link = link,
                ahUnit = VM:GetItemAHPrice(id, link),
            })
        else
            s.ah[id] = nil
        end
    end
    table.sort(list, function(a, b) return tostring(a.name) < tostring(b.name) end)
    return list
end

-- Everything taken out and not settled yet: vendor items (kind VENDOR) and AH items (kind AH)
function C:GetTakenItems()
    local list = {}
    local s = self:GetState()
    if not s then return list end
    for id, n in pairs(s.sell) do
        n = tonumber(n) or 0
        if n > 0 then
            local name, link = ItemInfo(id)
            table.insert(list, {
                kind = "VENDOR", id = id, total = n, posted = 0, inBags = math.min(BagCount(id), n),
                name = name or ("Item " .. id), link = link, ahUnit = VM:GetItemAHPrice(id, link),
                canVendor = VM:GetItemVendorPrice(id) ~= nil,
            })
        end
    end
    -- To destroy: shown until it is gone from the bags (the officer deletes it)
    for id, n in pairs(s.destroy) do
        n = math.min(tonumber(n) or 0, BagCount(id))
        if n > 0 then
            s.destroy[id] = n
            local name, link = ItemInfo(id)
            table.insert(list, {
                kind = "DESTROY", id = id, total = n, posted = 0, inBags = n,
                name = name or ("Item " .. id), link = link, ahUnit = VM:GetItemAHPrice(id, link),
                canVendor = VM:GetItemVendorPrice(id) ~= nil,
            })
        else
            s.destroy[id] = nil
        end
    end
    for _, it in ipairs(self:GetAHItems()) do
        it.kind = "AH"
        it.canVendor = VM:GetItemVendorPrice(it.id) ~= nil
        table.insert(list, it)
    end
    table.sort(list, function(a, b)
        if a.name ~= b.name then return tostring(a.name) < tostring(b.name) end
        return a.kind < b.kind
    end)
    return list
end

local function Pool(s, kind)
    if kind == "VENDOR" then return s.sell end
    if kind == "DESTROY" then return s.destroy end
    return s.ah
end

-- Counts for the Notices task and the "Taken out" button: vendor, AH, destroy item counts and sale gold
function C:GetTakenSummary()
    local r = { vendor = 0, ah = 0, destroy = 0, lines = 0, saleGold = 0 }
    if not VM.db or not VM:IsOfficer() then return r end
    for _, it in ipairs(self:GetTakenItems()) do
        r.lines = r.lines + 1
        if it.kind == "VENDOR" then r.vendor = r.vendor + it.total
        elseif it.kind == "DESTROY" then r.destroy = r.destroy + it.total
        else r.ah = r.ah + it.total end
    end
    local s = self:GetState()
    r.saleGold = math.max(0, s and tonumber(s.saleGold) or 0)
    return r
end

-- One line for the Notices task, nil when nothing is open
function C:GetTaskText()
    local r = self:GetTakenSummary()
    local parts = {}
    if r.vendor > 0 then table.insert(parts, string.format("%d item(s) to sell at a vendor", r.vendor)) end
    if r.ah > 0 then table.insert(parts, string.format("%d for the AH", r.ah)) end
    if r.destroy > 0 then table.insert(parts, string.format("%d to delete from your bags", r.destroy)) end
    if r.saleGold > 0 then table.insert(parts, VM:FormatMoney(r.saleGold) .. " sale gold to deposit") end
    if #parts == 0 then return nil end
    return "Clean Out: " .. table.concat(parts, ", ") .. ". Click to see the list."
end

local function Refresh()
    if C.RefreshFrame then C:RefreshFrame(true) end
    if C.RefreshTakenFrame then C:RefreshTakenFrame() end
    if VM.Notices and VM.Notices.RequestCheck then VM.Notices:RequestCheck() end
    if C.RefreshAHPanel then C:RefreshAHPanel() end
    if VM.UI and VM.UI.RefreshAll then VM.UI:RefreshAll() end
end

-- Puts the first whole stack of an AH item from the bags into the auction slot
function C:PutOnAuction(id)
    local s = self:GetState()
    if not s then return end
    local free = (tonumber(s.ah[id]) or 0) - self:GetPostedCount(id)
    for bag = 0, 4 do
        for slot = 1, BagSlots(bag) do
            local link, cnt, locked = BagSlotInfo(bag, slot)
            cnt = tonumber(cnt) or 1
            if LinkID(link) == id and not locked and cnt <= free then
                -- The auction slot is on the Auctions tab
                if AuctionFrameAuctions and AuctionFrameAuctions.IsShown and AuctionFrameAuctions:IsShown() ~= true
                    and AuctionFrameTab3 and AuctionFrameTab3.Click then
                    pcall(AuctionFrameTab3.Click, AuctionFrameTab3)
                end
                ClearCursor()
                PickupBag(bag, slot)
                if ClickAuctionSellItemButton then pcall(ClickAuctionSellItemButton) end
                if CursorHasItem and CursorHasItem() then
                    VM:Print("Drop the item in the auction slot on the Auctions tab.")
                end
                return true
            end
        end
    end
    VM:Print("No whole stack of that item in your bags (an auction is only counted for the guild with a whole stack it took out).")
    return false
end

-- An auction was posted: when it is a clean-out item, remember it with the deposit paid
function C:OnAuctionPosted(stackSize, numStacks)
    local s = self:GetState()
    if not s or not next(s.ah) then return end
    local id, count
    if GetAuctionSellItemInfo then
        local r = { pcall(GetAuctionSellItemInfo) }
        if r[1] then
            count = tonumber(r[4])
            id = tonumber(r[11])
            if not id and r[2] then
                for aid in pairs(s.ah) do
                    if ItemInfo(aid) == r[2] then id = aid break end
                end
            end
        end
    end
    id = id or self.pendingSellID
    if not id or not s.ah[id] then return end
    stackSize = tonumber(stackSize) or count or 1
    numStacks = math.max(1, tonumber(numStacks) or 1)
    local free = (tonumber(s.ah[id]) or 0) - self:GetPostedCount(id)
    local entries = {}
    for _ = 1, numStacks do
        if free < stackSize then break end
        local e = { id = id, count = stackSize, deposit = 0, at = time() }
        table.insert(s.posted, e)
        table.insert(entries, e)
        free = free - stackSize
    end
    if #entries == 0 then return end
    -- Deposit: what left the bags right after posting
    local before = (GetMoney and GetMoney()) or 0
    After(1.5, function()
        local paid = before - ((GetMoney and GetMoney()) or before)
        if paid > 0 then
            local each = math.floor(paid / #entries)
            for _, e in ipairs(entries) do e.deposit = each end
        end
        Refresh()
    end)
    Refresh()
end

local function SubjectPattern(fmt, fallback)
    fmt = (type(fmt) == "string" and fmt ~= "") and fmt or fallback
    local p = fmt:gsub("([%^%$%(%)%.%[%]%*%+%-%?])", "%%%1"):gsub("%%s", "(.+)", 1)
    return "^" .. p .. "$"
end

local function IDByName(s, name)
    if not name then return nil end
    for id in pairs(s.ah) do
        if ItemInfo(id) == name then return id end
    end
    return nil
end

local function TakePosted(s, id, count)
    local best
    for i, p in ipairs(s.posted) do
        if p.id == id and (not best or (count and tonumber(p.count) == count and tonumber(s.posted[best].count) ~= count)) then best = i end
    end
    if best then return table.remove(s.posted, best) end
    return nil
end

local mailSeen = {}
-- A mail is being emptied (money or item taken): count auction sales and returned items
function C:OnMailTaken(index)
    local s = self:GetState()
    if not s or not next(s.ah) or not GetInboxHeaderInfo then return end
    local _, _, sender, subject, money, _, _, hasItem = GetInboxHeaderInfo(index)
    if not subject then return end
    money = tonumber(money) or 0
    local key = tostring(sender) .. "|" .. tostring(subject) .. "|" .. money
    local now = (GetTime and GetTime()) or 0
    if mailSeen[key] and now - mailSeen[key] < 30 then return end

    local invType, invItem, _, _, _, invDeposit, _, _, _, invCount
    if GetInboxInvoiceInfo then
        local r = { pcall(GetInboxInvoiceInfo, index) }
        if r[1] then invType, invItem, invDeposit, invCount = r[2], r[3], tonumber(r[7]), tonumber(r[11]) end
    end
    local soldName = (invType == "seller" and invItem) or subject:match(SubjectPattern(AUCTION_SOLD_MAIL_SUBJECT, "Auction successful: %s"))
    if soldName and money > 0 then
        local id = IDByName(s, soldName)
        if not id then return end
        mailSeen[key] = now
        local p = TakePosted(s, id, invCount)
        local count = (p and tonumber(p.count)) or invCount or 1
        local deposit = invDeposit or (p and tonumber(p.deposit)) or 0
        local net = math.max(0, money - deposit) -- the deposit refund belongs to the officer who paid it
        s.ah[id] = math.max(0, (tonumber(s.ah[id]) or 0) - count)
        if s.ah[id] == 0 then s.ah[id] = nil end
        s.saleGold = (tonumber(s.saleGold) or 0) + net
        VM:Print(string.format("Clean Out: %dx %s sold on the AH for %s (after the AH cut). Deposit it in the Guild Bank with |cff26a6f2Deposit sale gold|r.",
            count, soldName, VM:FormatMoney(net)))
        Refresh()
        return
    end
    local backName = subject:match(SubjectPattern(AUCTION_EXPIRED_MAIL_SUBJECT, "Auction expired: %s"))
        or subject:match(SubjectPattern(AUCTION_REMOVED_MAIL_SUBJECT, "Auction cancelled: %s"))
    if backName and hasItem then
        local id = IDByName(s, backName)
        if not id then return end
        mailSeen[key] = now
        local p = TakePosted(s, id, nil)
        local lost = p and tonumber(p.deposit) or 0
        -- The lost deposit is a cost of the sale: it comes off the gold the guild gets
        if lost > 0 then s.saleGold = (tonumber(s.saleGold) or 0) - lost end
        VM:Print(string.format("Clean Out: %s came back from the AH%s. Put it on the AH again, sell it to a vendor or put it back in the bank (Clean Out window).",
            backName, lost > 0 and (" (lost deposit " .. VM:FormatMoney(lost) .. ")") or ""))
        Refresh()
    end
end

-- Manual settlement: the whole remaining amount of the item was sold for this much gold
function C:MarkSold(id, copper)
    local s = self:GetState()
    copper = math.floor(tonumber(copper) or 0)
    if not s or not s.ah[id] or copper < 0 then return end
    local n = tonumber(s.ah[id]) or 0
    for i = #s.posted, 1, -1 do
        if s.posted[i].id == id then table.remove(s.posted, i) end
    end
    s.ah[id] = nil
    s.saleGold = (tonumber(s.saleGold) or 0) + copper
    VM:Print(string.format("Clean Out: %dx %s marked as sold for %s.", n, ItemInfo(id) or ("Item " .. id), VM:FormatMoney(copper)))
    Refresh()
end

-- Vendor items that are no longer in the bags were sold at a vendor by hand (or by another addon):
-- their vendor value is added to the sale gold and the line closes
function C:MarkVendored(id, quiet)
    local s = self:GetState()
    if not s or not s.sell[id] then return 0 end
    local n = (tonumber(s.sell[id]) or 0) - BagCount(id)
    if n <= 0 then
        if not quiet then VM:Print("It is still in your bags: sell it at a vendor first (Sell clean-out items).") end
        return 0
    end
    local v = (VM:GetItemVendorPrice(id) or 0) * n
    s.sell[id] = (tonumber(s.sell[id]) or 0) - n
    if s.sell[id] <= 0 then s.sell[id] = nil end
    s.saleGold = (tonumber(s.saleGold) or 0) + v
    VM:Print(string.format("Clean Out: %dx %s counted as sold at a vendor for %s. Deposit it with Deposit sale gold.", n, ItemInfo(id) or ("Item " .. id), VM:FormatMoney(v)))
    if not quiet then Refresh() end
    return n
end

-- At an open vendor: clean-out items that left the bags were sold there
function C:DetectVendorSales()
    if not self:IsMerchantOpen() or self.selling then return 0 end
    local s = self:GetState()
    if not s then return 0 end
    local total = 0
    for id in pairs(s.sell) do total = total + self:MarkVendored(id, true) end
    if total > 0 then Refresh() end
    return total
end

-- Unsold AH items in the bags go to the vendor list instead
function C:SendToVendor(id)
    local s = self:GetState()
    if not s or not s.ah[id] then return end
    local n = math.min(BagCount(id), (tonumber(s.ah[id]) or 0) - self:GetPostedCount(id))
    if n <= 0 then
        VM:Print("None of it is in your bags.")
        return
    end
    if not VM:GetItemVendorPrice(id) then
        VM:Print("|cffffaa00A vendor does not buy this item.|r")
        return
    end
    s.ah[id] = (tonumber(s.ah[id]) or 0) - n
    if s.ah[id] <= 0 then s.ah[id] = nil end
    s.sell[id] = (tonumber(s.sell[id]) or 0) + n
    VM:Print(string.format("Clean Out: %dx %s moved to the vendor list.", n, ItemInfo(id) or ("Item " .. id)))
    Refresh()
end

-- Unsold AH items go back into the open Guild Bank (current tab); booked on the guild, so it evens out
-- Vendor items go on the AH instead
function C:SendToAH(id)
    local s = self:GetState()
    if not s or not s.sell[id] then return end
    local n = tonumber(s.sell[id]) or 0
    s.sell[id] = nil
    if n <= 0 then return end
    s.ah[id] = (tonumber(s.ah[id]) or 0) + n
    VM:Print(string.format("Clean Out: %dx %s moved to the AH list.", n, ItemInfo(id) or ("Item " .. id)))
    Refresh()
end

-- The items were destroyed (or are otherwise gone without gold): they leave the list. The withdrawal
-- stays on GUILD at its value; nothing is deposited for it.
function C:MarkDestroyed(id, kind)
    local s = self:GetState()
    if not s then return end
    local pool = Pool(s, kind)
    local n = tonumber(pool[id]) or 0
    if kind == "AH" then n = n - self:GetPostedCount(id) end
    if n <= 0 then
        VM:Print("Nothing left to mark (what is on the AH stays until it sells or comes back).")
        return
    end
    pool[id] = (tonumber(pool[id]) or 0) - n
    if pool[id] <= 0 then pool[id] = nil end
    local left = math.min(n, BagCount(id))
    if left > 0 then s.destroy[id] = (tonumber(s.destroy[id]) or 0) + left end
    VM:Print(string.format("Clean Out: %dx %s marked as destroyed. Delete it from your bags yourself.", n, ItemInfo(id) or ("Item " .. id)))
    Refresh()
end

function C:ReturnToBank(id, kind)
    kind = kind or "AH"
    local s = self:GetState()
    local pool = s and Pool(s, kind)
    if not s or not pool[id] or self.busy then return end
    if not IsBankOpen() then
        VM:Print("|cffffaa00Open the Guild Bank first.|r")
        return
    end
    local free = (tonumber(pool[id]) or 0) - ((kind == "AH") and self:GetPostedCount(id) or 0)
    local stacks = {}
    for bag = 0, 4 do
        for slot = 1, BagSlots(bag) do
            local link, cnt, locked = BagSlotInfo(bag, slot)
            cnt = tonumber(cnt) or 1
            if LinkID(link) == id and not locked and cnt <= free then
                free = free - cnt
                table.insert(stacks, { bag = bag, slot = slot, count = cnt })
            end
        end
    end
    if #stacks == 0 then
        VM:Print("No whole stack of that item in your bags.")
        return
    end
    local tab = (GetCurrentGuildBankTab and GetCurrentGuildBankTab()) or 1
    self.busy = true
    local i, moved = 0, 0
    local function Done(msg)
        self.busy = false
        if msg then VM:Print(msg) end
        if moved > 0 then
            VM:Print(string.format("Clean Out: put %dx %s back in the Guild Bank (tab %d).", moved, ItemInfo(id) or ("Item " .. id), tab))
            if VM.BankScanner and VM.BankScanner.SchedulePostWithdrawScan then VM.BankScanner:SchedulePostWithdrawScan() end
            C:ScheduleReconcile()
        end
        Refresh()
    end
    local function Step(tries)
        local st = stacks[i]
        if not st then return Done() end
        if not IsBankOpen() then return Done("|cffffaa00Stopped: the Guild Bank was closed.|r") end
        local empty
        for slot = 1, MAX_SLOTS_PER_TAB do
            if not GetGuildBankItemLink(tab, slot) and not GetGuildBankItemInfo(tab, slot) then empty = slot break end
        end
        if not empty then return Done(string.format("|cffffaa00Stopped: tab %d of the Guild Bank is full.|r", tab)) end
        ClearCursor()
        PickupBag(st.bag, st.slot)
        if not (CursorHasItem and CursorHasItem()) then
            if tries < 10 then After(0.5, function() Step(tries + 1) end) else i = i + 1 After(0.3, function() Step(0) end) end
            return
        end
        PickupGuildBankItem(tab, empty)
        if CursorHasItem and CursorHasItem() then
            ClearCursor()
            if tries < 10 then After(0.5, function() Step(tries + 1) end) return end
        else
            table.insert(s.returns, { id = id, count = st.count, at = time() })
            pool[id] = (tonumber(pool[id]) or 0) - st.count
            if pool[id] <= 0 then pool[id] = nil end
            moved = moved + st.count
        end
        i = i + 1
        After(1.2, function() Step(0) end)
    end
    i = 1
    Step(0)
end

-- Mail and auction hooks (C functions that exist at load; Postal and other mail addons call them too)
local function SafeHook(name, fn)
    if type(_G[name]) == "function" and hooksecurefunc then pcall(hooksecurefunc, name, fn) end
end
SafeHook("TakeInboxMoney", function(i) pcall(C.OnMailTaken, C, i) end)
SafeHook("TakeInboxItem", function(i) pcall(C.OnMailTaken, C, i) end)
SafeHook("AutoLootMailItem", function(i) pcall(C.OnMailTaken, C, i) end)
SafeHook("PostAuction", function(_, _, _, stackSize, numStacks) pcall(C.OnAuctionPosted, C, stackSize, numStacks) end)
SafeHook("StartAuction", function(_, _, _, stackSize, numStacks) pcall(C.OnAuctionPosted, C, stackSize, numStacks) end)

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

-- Gold this officer deposited by hand in the last 14 days and that is booked on them (newest first):
-- candidates for "Deposited by hand"
function C:GetHandDeposits()
    local list = {}
    if not VM.db or not VM.db.ledger then return list end
    local me = VM:GetPlayerName()
    local now = (VM.ServerNow and VM:ServerNow()) or time()
    for _, tx in pairs(VM.db.ledger) do
        if type(tx) == "table" and not tx.deleted and not tx.voided and not tx.isDerived and IsGoldTx(tx)
            and tx.source == "BANK_MONEY_LOG" and VM:NormalizeAction(tx.type) == "IN"
            and VM:NormalizeName(tx.player) ~= "GUILD"
            and VM:IsSameCharacter(tx.rawSender or tx.player, me)
            and now - (tonumber(tx.timestamp) or 0) <= 14 * 86400 then
            table.insert(list, tx)
        end
    end
    table.sort(list, function(a, b) return (tonumber(a.timestamp) or 0) > (tonumber(b.timestamp) or 0) end)
    while #list > 8 do table.remove(list) end
    return list
end

-- A deposit made by hand pays the sale gold: it moves from the officer to the guild (Clean-out)
function C:ClaimHandDeposit(txId)
    local s = self:GetState()
    local tx = VM.db and VM.db.ledger and VM.db.ledger[txId]
    if not s or not tx or not VM.Comms then return false end
    local amount = (tonumber(tx.unitPriceAtTime) or 0) * (tonumber(tx.count) or 1)
    local sale = tonumber(s.saleGold) or 0
    BookOnGuild(tx, "Clean-out: sale")
    if amount >= self:GetDepositAmount(sale) then s.saleGold = 0 else s.saleGold = math.max(0, sale - amount) end
    if VM.Ledger and VM.Ledger.InvalidateRequestIndex then VM.Ledger:InvalidateRequestIndex() end
    VM:Print(string.format("Clean Out: your deposit of %s is now booked on the guild as clean-out sale gold.", VM:FormatMoney(amount)))
    if self.RefreshTakenFrame then self:RefreshTakenFrame() end
    if self.RefreshFrame then self:RefreshFrame(true) end
    if VM.Notices and VM.Notices.RequestCheck then VM.Notices:RequestCheck() end
    if VM.UI and VM.UI.RefreshAll then VM.UI:RefreshAll() end
    return true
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
            return VM.Ledger:RecordGoldDeposit("GUILD", copper, "BANK_MONEY_LOG", actor, "GUILD", ts, "Clean-out: sale", "CLEANOUT")
        end
    end
    return nil
end

-- Entries already in the Ledger (booked on this officer, e.g. scanned by another member) are moved to
-- GUILD. Only entries that arrived after the clean-out started are considered.
-- Log entries can also arrive later through sync (booked by another member's client): check again a few times
function C:ScheduleReconcile()
    for _, d in ipairs({ 5, 15, 40, 90, 180 }) do
        After(d, function() pcall(C.Reconcile, C) end)
    end
end

function C:Reconcile()
    if not VM.db or not VM.db.ledger or not VM.Comms then return 0 end
    local s = self:GetState()
    if not s or (#s.items == 0 and #s.gold == 0 and #s.returns == 0) then return 0 end
    local me = VM:GetPlayerName()
    local cands = {}
    for _, tx in pairs(VM.db.ledger) do
        if tx and not tx.deleted and not tx.voided and not tx.isDerived and tx.type ~= "SUMMARY"
            and VM:NormalizeName(tx.player) ~= "GUILD"
            and (VM:IsSameCharacter(tx.rawSender or tx.player, me) or VM:IsSameCharacter(tx.player, me)) then
            local dir = VM:NormalizeAction(tx.type)
            if (dir == "OUT" and (tx.source == "BANK_LOG" or tx.source == "FFA_SCAN") and not IsGoldTx(tx))
                or (dir == "IN" and tx.source == "BANK_MONEY_LOG" and IsGoldTx(tx))
                or (dir == "IN" and tx.source == "BANK_LOG" and not IsGoldTx(tx) and #s.returns > 0) then
                table.insert(cands, tx)
            end
        end
    end
    table.sort(cands, function(a, b) return (a.timestamp or 0) < (b.timestamp or 0) end)
    local changed = 0
    for _, tx in ipairs(cands) do
        local isIn = VM:NormalizeAction(tx.type) == "IN"
        local list = IsGoldTx(tx) and s.gold or (isIn and s.returns or s.items)
        for i, p in ipairs(list) do
            local at = tonumber(p.at) or 0
            -- The bank log was read before the clean-out started, so entries booked since then are its moves
            -- (5 minutes of slack for other PCs' clocks)
            local fresh = (tonumber(tx.updatedAt) or 0) >= at - 300 and (tonumber(tx.timestamp) or 0) >= at - 7200
            local match
            if IsGoldTx(tx) then
                match = (tonumber(tx.unitPriceAtTime) or 0) * (tonumber(tx.count) or 1) == tonumber(p.amount)
            else
                match = tonumber(tx.itemID) == tonumber(p.id) and tonumber(tx.count) == tonumber(p.count)
            end
            if fresh and match then
                table.remove(list, i)
                local note
                if IsGoldTx(tx) then note = "Clean-out: sale"
                elseif isIn then note = "Clean-out: back in the bank"
                elseif p.ah then note = "Clean-out (for the AH)"
                elseif p.destroy then note = "Clean-out (destroyed)"
                else note = "Clean-out (sold to a vendor)" end
                BookOnGuild(tx, note)
                changed = changed + 1
                break
            end
        end
    end
    if changed > 0 and VM.UI and VM.UI.RefreshAll then After(0, function() VM.UI:RefreshAll() end) end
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
    frame:SetSize(520, 440)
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

    local helpBtn = w.CreateModernButton(frame, 22, 22, "?", THEME.accent)
    helpBtn:SetPoint("RIGHT", closeBtn, "LEFT", -4, 0)
    w.AttachHelp(helpBtn, "Tick the items, then Withdraw: for a vendor, for the AH or to destroy. Everything is booked on the guild, not on you. Requested items and Guild Needs are not listed. What you took out and still have to sell or deposit is under Taken out and in Notices.")

    -- Tab choice and select all / none
    local tabLbl = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    tabLbl:SetPoint("TOPLEFT", 12, -44)
    tabLbl:SetText("Tabs:")
    local tabBtn = w.CreateModernButton(frame, 150, 22, "All tabs", THEME.accent)
    tabBtn:SetPoint("LEFT", tabLbl, "RIGHT", 6, 0)
    w.AttachHelp(tabBtn, "Choose which Guild Bank tabs to clean: one, several or all.")
    tabBtn:SetScript("OnClick", function() C:ToggleTabPicker() end)
    frame.tabBtn = tabBtn

    local allItemsBtn = w.CreateModernButton(frame, 96, 22, "Show all items", THEME.accent)
    allItemsBtn:SetPoint("LEFT", tabBtn, "RIGHT", 6, 0)
    w.AttachHelp(allItemsBtn, "Also list items worth more than the limit, to sell them on the AH.")
    allItemsBtn:SetScript("OnClick", function()
        C:SetShowAll(not C:IsShowAll())
        frame.list = nil
        C:RefreshFrame()
    end)
    frame.allItemsBtn = allItemsBtn

    local noneBtn = w.CreateModernButton(frame, 60, 22, "None", THEME.accent)
    noneBtn:SetPoint("TOPRIGHT", -12, -40)
    noneBtn:SetScript("OnClick", function() C:SelectAll(false) end)
    local allBtn = w.CreateModernButton(frame, 60, 22, "All", THEME.accent)
    allBtn:SetPoint("RIGHT", noneBtn, "LEFT", -6, 0)
    allBtn:SetScript("OnClick", function() C:SelectAll(true) end)
    local selLbl = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    selLbl:SetPoint("RIGHT", allBtn, "LEFT", -6, 0)
    selLbl:SetText("Select:")

    frame.scroll = w.CreateScrollArea(frame, -70, 72)
    frame.scroll.content:SetSize(480, 1)

    local summary = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    summary:SetPoint("BOTTOMLEFT", 12, 50)
    summary:SetPoint("BOTTOMRIGHT", -12, 50)
    summary:SetJustifyH("LEFT")
    frame.summary = summary

    -- One Withdraw button with a menu: for a vendor, for the AH, to destroy
    local wdBtn = w.CreateModernButton(frame, 150, 26, "Withdraw  |cff26a6f2v|r", THEME.accent)
    wdBtn:SetPoint("BOTTOMLEFT", 12, 14)
    w.AttachHelp(wdBtn, "Takes the ticked stacks out of the open Guild Bank into your bags (whole stacks, one at a time). Choose what happens to them: vendor, AH or destroy.")
    wdBtn:SetScript("OnClick", function() C:ToggleWithdrawMenu() end)
    frame.wdBtn = wdBtn

    local takenBtn = w.CreateModernButton(frame, 150, 26, "Taken out", THEME.green)
    takenBtn:SetPoint("BOTTOMRIGHT", -12, 14)
    w.AttachHelp(takenBtn, "What you took out and still have to sell, delete or deposit.")
    takenBtn:SetScript("OnClick", function() C:ToggleTakenFrame() end)
    frame.takenBtn = takenBtn

    frame:SetScript("OnShow", function() C:RefreshFrame() end)
    frame:SetScript("OnHide", function()
        if frame.picker then frame.picker:Hide() end
        if frame.wdMenu then frame.wdMenu:Hide() end
    end)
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
    row.name:SetWidth(210)
    row.name:SetJustifyH("LEFT")

    row.info = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.info:SetPoint("RIGHT", -6, 0)
    row.info:SetWidth(240)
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
        if c.canVendor == false then
            GameTooltip:AddLine("A vendor does not buy this item: with Withdraw > For a vendor it goes on your AH list.", 1, 0.67, 0, true)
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

local function CreateAHRow(content)
    local w = W()
    local THEME = w.THEME
    local row = CreateFrame("Frame", nil, content, "BackdropTemplate")
    row:SetSize(480, ROW_H)
    w.ApplyModernBackdrop(row, { 0.10, 0.09, 0.04, 0.9 }, { 0, 0, 0, 0 })
    row:EnableMouse(true)
    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.name:SetPoint("LEFT", 6, 0)
    row.name:SetWidth(232)
    row.name:SetJustifyH("LEFT")
    row.destroyBtn = w.CreateModernButton(row, 54, 18, "Destroy", THEME.red)
    row.destroyBtn:SetPoint("RIGHT", -4, 0)
    row.destroyBtn:SetScript("OnClick", function()
        local it = row.item
        if it and StaticPopup_Show then
            StaticPopup_Show("VAULTMANAGER_CLEANOUT_DESTROY", string.format("%dx %s", it.total - (it.posted or 0), it.link or it.name), nil, { id = it.id, kind = it.kind })
        end
    end)
    w.AttachHelp(row.destroyBtn, "The items are worth nothing and get destroyed: they leave this list, no gold is expected. Delete them from your bags yourself.")
    row.bankBtn = w.CreateModernButton(row, 42, 18, "Bank", THEME.accent)
    row.bankBtn:SetPoint("RIGHT", row.destroyBtn, "LEFT", -4, 0)
    row.bankBtn:SetScript("OnClick", function() if row.item then C:ReturnToBank(row.item.id, row.item.kind) end end)
    w.AttachHelp(row.bankBtn, "Put what is in your bags back into the open Guild Bank (booked on the guild, so it evens out).")
    row.vendorBtn = w.CreateModernButton(row, 50, 18, "Vendor", THEME.accent)
    row.vendorBtn:SetPoint("RIGHT", row.bankBtn, "LEFT", -4, 0)
    row.vendorBtn:SetScript("OnClick", function()
        local it = row.item
        if not it then return end
        if it.kind == "VENDOR" then C:SendToAH(it.id) else C:SendToVendor(it.id) end
    end)
    w.AttachHelp(row.vendorBtn, "Switch between selling it to a vendor (Sell clean-out items) and on the AH.")
    row.soldBtn = w.CreateModernButton(row, 62, 18, "Sold for...", THEME.green)
    row.soldBtn:SetPoint("RIGHT", row.vendorBtn, "LEFT", -4, 0)
    row.soldBtn:SetScript("OnClick", function()
        local it = row.item
        if not it then return end
        if it.kind == "VENDOR" then
            C:MarkVendored(it.id)
            return
        end
        if StaticPopup_Show then
            StaticPopup_Show("VAULTMANAGER_CLEANOUT_SOLD", string.format("%dx %s", it.total, it.link or it.name), nil, { id = it.id })
        end
    end)
    w.AttachHelp(row.soldBtn, "AH: enter by hand what you got for all of it (after the AH cut); normally the sale is read from your mail. Vendor: sold at a vendor already; Vault Manager counts the vendor price of what is no longer in your bags.")
    row:SetScript("OnEnter", function(selfRow)
        local it = selfRow.item
        if not it then return end
        GameTooltip:SetOwner(selfRow, "ANCHOR_RIGHT")
        if it.link and GameTooltip.SetHyperlink then GameTooltip:SetHyperlink(it.link) else GameTooltip:SetText(it.name or "Item", 1, 1, 1) end
        if it.kind == "VENDOR" then
            GameTooltip:AddLine(string.format("Taken out for a vendor: %d. In your bags: %d.", it.total, it.inBags), 0.8, 0.8, 0.8, true)
        else
            GameTooltip:AddLine(string.format("Taken out for the AH: %d. On the AH: %d. In your bags: %d.", it.total, it.posted, it.inBags), 0.8, 0.8, 0.8, true)
        end
        if not it.canVendor then GameTooltip:AddLine("A vendor does not buy this item.", 1, 0.67, 0, true) end
        if it.ahUnit then GameTooltip:AddLine("Guild AH price each: " .. VM:FormatMoneyShort(it.ahUnit), 0.8, 0.8, 0.8) end
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return row
end

if StaticPopupDialogs then
    StaticPopupDialogs["VAULTMANAGER_CLEANOUT_DESTROY"] = {
        text = "Clean Out: mark as destroyed?\n\n%s\n\nIt leaves the list and no gold is expected for it. Delete it from your bags yourself.",
        button1 = "Destroyed",
        button2 = "Cancel",
        OnAccept = function(self, data)
            if data and data.id then C:MarkDestroyed(data.id, data.kind) end
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
    }
    StaticPopupDialogs["VAULTMANAGER_CLEANOUT_WITHDRAW_DESTROY"] = {
        text = "Clean Out: take out and destroy?\n\n%s\n\nThe items are booked on the guild. Vault Manager does not delete anything: delete them from your bags yourself.",
        button1 = "Take out",
        button2 = "Cancel",
        OnAccept = function(self, data)
            if data and data.sel then
                C:Withdraw(data.sel, function() C:RefreshFrame() C:RefreshTakenFrame() end)
                C:RefreshFrame(true)
            end
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
    }
    StaticPopupDialogs["VAULTMANAGER_CLEANOUT_SOLD"] = {
        text = "Clean Out: what did you get for\n%s?\n\nGold after the AH cut (for example 12.5):",
        button1 = "Save",
        button2 = "Cancel",
        hasEditBox = true,
        OnAccept = function(self, data)
            local box = self.editBox or self.EditBox or (self.GetName and _G[(self:GetName() or "") .. "EditBox"])
            local g = box and tonumber((tostring(box:GetText() or ""):gsub(",", ".")))
            if data and data.id and g and g >= 0 then C:MarkSold(data.id, math.floor(g * 10000 + 0.5)) end
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
    }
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

    frame.allItemsBtn:SetText(self:IsShowAll() and "Under limit only" or "Show all items")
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
    frame.selCount = selStacks

    local bankOpen = IsBankOpen()
    frame.wdBtn:SetModernEnabled(bankOpen and not self.busy and selStacks > 0)
    if self.busy then
        frame.wdBtn:SetText("Withdrawing...")
    else
        frame.wdBtn:SetText(bankOpen and "Withdraw  |cff26a6f2v|r" or "Withdraw (at the bank)")
    end
    if frame.wdMenu and (not bankOpen or self.busy or selStacks == 0) then frame.wdMenu:Hide() end
    local sum = self:GetTakenSummary()
    local n = sum.vendor + sum.ah + sum.destroy
    frame.takenBtn:SetText(n > 0 and string.format("Taken out (%d)", n) or (sum.saleGold > 0 and "Taken out (gold)" or "Taken out"))
    frame.takenBtn:SetModernEnabled(n > 0 or sum.saleGold > 0)
end

-- Withdraw menu: the ticked lines go out for a vendor, for the AH or to be destroyed
function C:GetSelected(mode)
    local sel = {}
    for _, c in ipairs((frame and frame.list) or {}) do
        if self:IsSelected(c) then
            c.mode = mode
            table.insert(sel, c)
        end
    end
    return sel
end

function C:WithdrawAs(mode)
    if frame and frame.wdMenu then frame.wdMenu:Hide() end
    local sel = self:GetSelected(mode)
    if #sel == 0 then
        VM:Print("Nothing selected.")
        return
    end
    if mode == "DESTROY" then
        local items, value = 0, 0
        for _, c in ipairs(sel) do
            items = items + c.count
            value = value + (c.ahUnit or c.vendorUnit or 0) * c.count
        end
        if StaticPopup_Show then
            StaticPopup_Show("VAULTMANAGER_CLEANOUT_WITHDRAW_DESTROY", string.format("%d item(s) of %d kind(s), worth %s", items, #sel, VM:FormatMoney(value)), nil, { sel = sel })
            return
        end
    end
    self:Withdraw(sel, function() C:RefreshFrame() C:RefreshTakenFrame() end)
    self:RefreshFrame(true)
end

function C:ToggleWithdrawMenu()
    if not frame then return end
    local m = frame.wdMenu
    if m and m:IsShown() then m:Hide() return end
    local w = W()
    local THEME = w.THEME
    if not m then
        m = CreateFrame("Frame", nil, frame, "BackdropTemplate")
        m:SetFrameStrata("FULLSCREEN_DIALOG")
        m:SetFrameLevel(frame:GetFrameLevel() + 20)
        m:EnableMouse(true)
        m:SetSize(166, 86)
        w.ApplyModernBackdrop(m, THEME.bg, THEME.accent)
        local opts = {
            { "For a vendor", "VENDOR", THEME.accent, "Sell them at any vendor with Sell clean-out items. Items a vendor does not buy go on your AH list." },
            { "For the AH", "AH", THEME.accent, "Post them at the auction house (Vault Manager lists them there); the sales are read from your mail." },
            { "Destroy", "DESTROY", THEME.red, "Worthless items: delete them from your bags yourself. Asks first." },
        }
        for i, o in ipairs(opts) do
            local b = w.CreateModernButton(m, 150, 22, o[1], o[3])
            b:SetPoint("TOPLEFT", 8, -8 - (i - 1) * 25)
            w.AttachHelp(b, o[4])
            b:SetScript("OnClick", function() C:WithdrawAs(o[2]) end)
        end
        frame.wdMenu = m
    end
    m:ClearAllPoints()
    m:SetPoint("BOTTOMLEFT", frame.wdBtn, "TOPLEFT", 0, 4)
    m:Show()
end

--------------------------------------------------------------------------------
-- "Taken out" window: what this officer took out and has not settled yet
--------------------------------------------------------------------------------
local takenFrame

function C:CreateTakenFrame()
    local w = W()
    local THEME = w.THEME
    local f = CreateFrame("Frame", "VaultManagerCleanoutTakenFrame", UIParent, "BackdropTemplate")
    f:SetSize(520, 320)
    f:SetPoint("CENTER")
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    f:SetFrameLevel(60)
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    w.ApplyModernBackdrop(f, THEME.bg, THEME.accent)
    f:Hide()
    if UISpecialFrames then table.insert(UISpecialFrames, "VaultManagerCleanoutTakenFrame") end

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 12, -12)
    title:SetText("|cff26a6f2Clean Out|r — taken out, not settled yet")
    local closeBtn = w.CreateModernButton(f, 22, 22, "X", THEME.red)
    closeBtn:SetPoint("TOPRIGHT", -10, -10)
    closeBtn:SetScript("OnClick", function() f:Hide() end)
    local helpBtn = w.CreateModernButton(f, 22, 22, "?", THEME.accent)
    helpBtn:SetPoint("RIGHT", closeBtn, "LEFT", -4, 0)
    w.AttachHelp(helpBtn, "Vendor items: sell them with Sell clean-out items at any vendor. AH items: post them at the auction house; sales are read from your mail, or use Sold for... Destroy items stay here until you deleted them. Bank puts what is in your bags back into the open Guild Bank. At the end deposit the sale gold at the bank.")

    f.scroll = w.CreateScrollArea(f, -40, 72)
    f.scroll.content:SetSize(480, 1)

    f.pending = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.pending:SetPoint("BOTTOMLEFT", 12, 50)
    f.pending:SetPoint("BOTTOMRIGHT", -12, 50)
    f.pending:SetJustifyH("LEFT")

    f.sellBtn = w.CreateModernButton(f, 160, 26, "Sell clean-out items", THEME.green)
    f.sellBtn:SetPoint("BOTTOMLEFT", 12, 14)
    w.AttachHelp(f.sellBtn, "At a vendor: sells only the items Clean Out took out for a vendor.")
    f.sellBtn:SetScript("OnClick", function() C:Sell(function() C:RefreshFrame(true) C:RefreshTakenFrame() end) end)

    f.depBtn = w.CreateModernButton(f, 160, 26, "Deposit sale gold", THEME.green)
    f.depBtn:SetPoint("LEFT", f.sellBtn, "RIGHT", 8, 0)
    w.AttachHelp(f.depBtn, "At the Guild Bank: deposits the gold from the sales. It is booked on the guild, not as your donation.")
    f.depBtn:SetScript("OnClick", function() C:DepositSaleGold() C:RefreshFrame(true) C:RefreshTakenFrame() end)

    f.handBtn = w.CreateModernButton(f, 150, 26, "Deposited by hand", THEME.accent)
    f.handBtn:SetPoint("BOTTOMRIGHT", -12, 14)
    w.AttachHelp(f.handBtn, "You already put the sale gold into the Guild Bank yourself: pick that deposit. It moves from you to the guild and the sale gold is settled.")
    f.handBtn:SetScript("OnClick", function() C:ToggleHandPicker() end)

    f:SetScript("OnShow", function() C:RefreshTakenFrame() end)
    takenFrame = f
end

-- Beside the Clean Out window when it is open, else beside the main window
function C:PlaceTakenFrame()
    if not takenFrame then return end
    takenFrame:ClearAllPoints()
    if frame and frame:IsShown() == true then
        local screenH = (GetScreenHeight and GetScreenHeight()) or 1080
        local bottom = tonumber(frame.GetBottom and frame:GetBottom()) or 0
        if bottom > 330 or bottom == 0 then
            takenFrame:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", 0, -4)
        else
            takenFrame:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", 0, 4)
        end
        return
    end
    local main = _G.VaultManagerMainFrame
    if main and main.IsShown and main:IsShown() == true then
        takenFrame:SetPoint("TOPLEFT", main, "TOPRIGHT", 4, 0)
    else
        takenFrame:SetPoint("CENTER")
    end
end

function C:OpenTakenFrame()
    if not VM:IsOfficer() then
        VM:Print("Clean Out is for officers.")
        return
    end
    if not W() then return end
    if not takenFrame then self:CreateTakenFrame() end
    if not takenFrame:IsShown() then
        self:PlaceTakenFrame()
        takenFrame:Show()
    end
    if takenFrame.Raise then takenFrame:Raise() end
    self:RefreshTakenFrame()
end

function C:ToggleTakenFrame()
    if takenFrame and takenFrame:IsShown() then takenFrame:Hide() else self:OpenTakenFrame() end
end

function C:RefreshTakenFrame()
    local f = takenFrame
    if not f or not f:IsShown() then return end
    if not VM:IsOfficer() then f:Hide() return end
    local w = W()
    local THEME = w.THEME
    local items = self:GetTakenItems()
    local content = f.scroll.content
    for _, r in ipairs(f.scroll.rows) do r:Hide() end
    local y = 0
    for i, it in ipairs(items) do
        local row = f.scroll.rows[i]
        if not row then
            row = CreateAHRow(content)
            f.scroll.rows[i] = row
        end
        row.item = it
        local bg = (i % 2 == 0) and THEME.rowEven or THEME.rowOdd
        row:SetBackdropColor(bg[1], bg[2], bg[3], bg[4])
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 0, -y)
        local where
        if it.kind == "AH" then
            where = { "|cffffd100AH|r" }
            if it.posted > 0 then table.insert(where, it.posted .. " on the AH") end
        elseif it.kind == "DESTROY" then
            where = { "|cffff5555delete|r" }
        else
            where = { "vendor" }
        end
        if it.kind ~= "DESTROY" and it.inBags < it.total - it.posted then table.insert(where, it.inBags .. " in bags") end
        row.name:SetText(string.format("%dx %s |cff999999(%s)|r", it.total, it.link or it.name, table.concat(where, ", ")))
        row.soldBtn:SetShown(it.kind ~= "DESTROY")
        if it.kind == "VENDOR" then
            row.soldBtn:SetText("Vendored")
            row.soldBtn:SetModernEnabled(it.inBags < it.total)
        else
            row.soldBtn:SetText("Sold for...")
            row.soldBtn:SetModernEnabled(true)
        end
        row.vendorBtn:SetShown(it.kind ~= "DESTROY")
        row.destroyBtn:SetShown(it.kind ~= "DESTROY")
        if it.kind == "AH" then
            row.vendorBtn:SetText("Vendor")
            row.vendorBtn:SetModernEnabled(it.inBags > 0 and it.canVendor)
        else
            row.vendorBtn:SetText("AH")
            row.vendorBtn:SetModernEnabled(true)
        end
        row.bankBtn:SetModernEnabled(it.inBags > 0 and IsBankOpen() and not self.busy)
        row.destroyBtn:SetModernEnabled(it.total - it.posted > 0)
        row:Show()
        y = y + ROW_H
    end
    content:SetHeight(math.max(1, y))

    local toSell, sellValue = self:GetSellableInBags()
    local s = self:GetState()
    local saleGold = s and tonumber(s.saleGold) or 0
    local parts = {}
    if #items == 0 then table.insert(parts, "Nothing taken out.") end
    if toSell > 0 then table.insert(parts, string.format("In your bags to sell: %d item(s) (%s)", toSell, VM:FormatMoneyShort(sellValue))) end
    if saleGold > 0 then
        local dep = self:GetDepositAmount(saleGold)
        table.insert(parts, "Sale gold: " .. VM:FormatMoneyShort(saleGold) .. (dep ~= saleGold and (", deposit " .. VM:FormatMoneyShort(dep) .. " (whole gold)") or ""))
    elseif saleGold < 0 then table.insert(parts, "Lost AH deposits: " .. VM:FormatMoneyShort(-saleGold) .. " (taken off the next sale)") end
    f.pending:SetText(table.concat(parts, "   "))

    -- Sell and Deposit only show when there is something to do
    local merchant, bankOpen = self:IsMerchantOpen(), IsBankOpen()
    f.sellBtn:SetShown(toSell > 0)
    f.sellBtn:SetModernEnabled(merchant and not self.selling)
    f.sellBtn:SetText(merchant and "Sell clean-out items" or "Sell (at a vendor)")
    f.depBtn:SetShown(saleGold > 0)
    f.depBtn:SetModernEnabled(bankOpen)
    f.depBtn:SetText(bankOpen and "Deposit sale gold" or "Deposit (at the bank)")
    f.depBtn:ClearAllPoints()
    if toSell > 0 then f.depBtn:SetPoint("LEFT", f.sellBtn, "RIGHT", 8, 0) else f.depBtn:SetPoint("BOTTOMLEFT", 12, 14) end
    f.handBtn:SetShown(saleGold > 0)
    if f.handPicker and saleGold <= 0 then f.handPicker:Hide() end
end

-- Picker for "Deposited by hand": the officer's own recent gold deposits
function C:ToggleHandPicker()
    local f = takenFrame
    if not f then return end
    local p = f.handPicker
    if p and p:IsShown() then p:Hide() return end
    local list = self:GetHandDeposits()
    if #list == 0 then
        VM:Print("No gold deposit of yours from the last 14 days is booked on you. Use Deposit sale gold at the bank.")
        return
    end
    local w = W()
    local THEME = w.THEME
    if not p then
        p = CreateFrame("Frame", nil, f, "BackdropTemplate")
        p:SetFrameStrata("FULLSCREEN_DIALOG")
        p:SetFrameLevel(f:GetFrameLevel() + 20)
        p:EnableMouse(true)
        w.ApplyModernBackdrop(p, THEME.bg, THEME.accent)
        p.title = p:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        p.title:SetPoint("TOPLEFT", 8, -8)
        p.title:SetText("Which deposit was the sale gold?")
        p.btns = {}
        f.handPicker = p
    end
    for _, b in ipairs(p.btns) do b:Hide() end
    local now = (VM.ServerNow and VM:ServerNow()) or time()
    for i, tx in ipairs(list) do
        local b = p.btns[i]
        if not b then
            b = w.CreateModernButton(p, 220, 20, "", THEME.accent)
            b:SetScript("OnClick", function(selfBtn)
                p:Hide()
                if selfBtn.txId then C:ClaimHandDeposit(selfBtn.txId) end
            end)
            p.btns[i] = b
        end
        b.txId = tx.id
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", 8, -24 - (i - 1) * 22)
        local amount = (tonumber(tx.unitPriceAtTime) or 0) * (tonumber(tx.count) or 1)
        b:SetText(string.format("%s  |cff999999%s ago|r", VM:FormatMoneyShort(amount), VM:FormatAgo(now - (tonumber(tx.timestamp) or now))))
        b:Show()
    end
    p:SetSize(236, 32 + #list * 22)
    p:ClearAllPoints()
    p:SetPoint("BOTTOMRIGHT", f.handBtn, "TOPRIGHT", 0, 4)
    p:Show()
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
                C:RefreshTakenFrame()
                C:RefreshFrame(true)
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

--------------------------------------------------------------------------------
-- Auction house list
--------------------------------------------------------------------------------
local ahPanel
C.auctionOpen = false

function C:RefreshAHPanel()
    if not self.auctionOpen or not VM:IsOfficer() then
        if ahPanel then ahPanel:Hide() end
        return
    end
    local items = {}
    for _, it in ipairs(self:GetAHItems()) do
        if it.inBags > 0 or it.posted > 0 then table.insert(items, it) end
    end
    if #items == 0 then
        if ahPanel then ahPanel:Hide() end
        return
    end
    local w = W()
    if not w then return end
    local THEME = w.THEME
    if not ahPanel then
        ahPanel = CreateFrame("Frame", "VaultManagerCleanoutAHFrame", UIParent, "BackdropTemplate")
        ahPanel:SetSize(300, 100)
        ahPanel:SetFrameStrata("DIALOG")
        ahPanel:SetClampedToScreen(true)
        ahPanel:EnableMouse(true)
        w.ApplyModernBackdrop(ahPanel, THEME.bg, THEME.accent)
        ahPanel.title = ahPanel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        ahPanel.title:SetPoint("TOPLEFT", 10, -8)
        ahPanel.title:SetText("|cff26a6f2Clean Out|r — for the AH")
        ahPanel.sub = ahPanel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        ahPanel.sub:SetPoint("TOPLEFT", 10, -26)
        ahPanel.sub:SetWidth(280)
        ahPanel.sub:SetJustifyH("LEFT")
        ahPanel.sub:SetText("Click a line to put a stack in the auction slot, then set the price and post it.")
        local close = w.CreateModernButton(ahPanel, 20, 20, "X", THEME.red)
        close:SetPoint("TOPRIGHT", -6, -6)
        close:SetScript("OnClick", function() ahPanel:Hide() end)
        ahPanel.rows = {}
    end
    ahPanel:ClearAllPoints()
    if AuctionFrame and AuctionFrame.IsShown and AuctionFrame:IsShown() == true then
        ahPanel:SetPoint("TOPLEFT", AuctionFrame, "TOPRIGHT", 4, -12)
    else
        ahPanel:SetPoint("CENTER", 300, 100)
    end
    for _, r in ipairs(ahPanel.rows) do r:Hide() end
    local y = 48
    for i, it in ipairs(items) do
        local r = ahPanel.rows[i]
        if not r then
            r = w.CreateModernButton(ahPanel, 280, 20, "")
            r.label:ClearAllPoints()
            r.label:SetPoint("LEFT", 6, 0)
            r.label:SetPoint("RIGHT", -6, 0)
            r.label:SetJustifyH("LEFT")
            r:SetScript("OnClick", function(selfBtn)
                if selfBtn.item and selfBtn.item.inBags > 0 then C:PutOnAuction(selfBtn.item.id) end
            end)
            ahPanel.rows[i] = r
        end
        r.item = it
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 10, -y)
        local price = it.ahUnit and (" — guild price " .. VM:FormatMoneyShort(it.ahUnit) .. " each") or " — no guild AH price"
        local tail = (it.posted > 0) and string.format(" |cff999999(%d on the AH)|r", it.posted) or ""
        r:SetText(string.format("%dx %s%s%s", it.inBags, it.name, price, tail))
        r:SetModernEnabled(it.inBags > 0)
        r:Show()
        y = y + 22
    end
    ahPanel:SetHeight(y + 8)
    ahPanel:Show()
end

local ev = CreateFrame("Frame")
for _, e in ipairs({ "MERCHANT_SHOW", "MERCHANT_CLOSED", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "BAG_UPDATE_DELAYED", "PLAYER_ENTERING_WORLD" }) do pcall(ev.RegisterEvent, ev, e) end
ev:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_ENTERING_WORLD" then
        After(20, function() pcall(C.Reconcile, C) end)
        return
    end
    if event == "AUCTION_HOUSE_SHOW" or event == "AUCTION_HOUSE_CLOSED" then
        C.auctionOpen = (event == "AUCTION_HOUSE_SHOW")
        C:RefreshAHPanel()
        return
    elseif event == "BAG_UPDATE_DELAYED" then
        if C.merchantOpen then C:DetectVendorSales() end
        if C.auctionOpen then C:RefreshAHPanel() end
        if C.merchantOpen then UpdateMerchantButton() end
        C:RefreshTakenFrame()
        -- Items to destroy leave the list (and the Notices task) once they are deleted from the bags
        local st = VM.db and VM.db.cleanout and VM.db.cleanout[VM:GetPlayerName()]
        if st and type(st.destroy) == "table" and next(st.destroy) and VM.Notices and VM.Notices.RequestCheck then
            VM.Notices:RequestCheck()
        end
        return
    end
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
    C:RefreshFrame(true)
    C:RefreshTakenFrame()
end)
