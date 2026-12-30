local _, VM = ...
VM.Notices = {}
local N = VM.Notices

-- Important messages in one window with three parts:
--   For you        : what this player still has to do (debt, approved requests, approved Guild Needs
--                    offers). Worked out from the data, so a task disappears by itself once it is done.
--   Officer to-do  : officers only. Shared tasks (approvals, withdrawals, Guild Needs payouts) and
--                    personal ones (requests you withdrew, member payments you hold, reset approval).
--   News           : notices shown once (VM:Notify); kept per character (newest 50) as history.
-- The window only pops up by itself in a rest area (city, inn: IsResting, also at max level), out of
-- combat and outside instances: for unread news, for a task that appeared, and once per login when
-- tasks are open. Members and officer parts have their own popup setting; with popups off only the
-- Notices button count and the ! on the minimap button show it. Open it any time with /vm notices.
-- db.notices[character] = { list = { {text, at, key, read, officer} }, tabs = n }

local MAX_NOTICES = 50
local DEDUPE_SECONDS = 600     -- the same key within 10 minutes updates the notice instead of adding one
local TASK_CHECK_SECONDS = 60   -- fallback check, only in rest areas (changes trigger RequestCheck)
local CHECK_DEBOUNCE = 3
local WIDTH = 460
local MIN_HEIGHT, MAX_HEIGHT = 170, 440   -- the window grows with its content up to MAX_HEIGHT, then scrolls
local LIST_TOP = 40                      -- space above the list (title)

local frame, rows = nil, {}
local showPending, waitingForRest, wantShow = false, false, false
local seenTasks = {}           -- task keys seen this session: a new key pops the window up once
local taskCache, taskCacheAt = nil, -1
local checkPending = false

local function Now() return time() end
local function Clock() return (GetTime and GetTime()) or Now() end

local function Store()
    if not VM.db or not VM.GetPlayerName then return nil end
    VM.db.notices = VM.db.notices or {}
    local me = VM.CanonicalActor and VM:CanonicalActor(VM:GetPlayerName()) or VM:GetPlayerName()
    local s = VM.db.notices[me]
    if type(s) ~= "table" then
        s = { list = {} }
        VM.db.notices[me] = s
    end
    s.list = s.list or {}
    return s
end

local function IsOfficer() return VM.IsOfficer and VM:IsOfficer() and true or false end

-- group "member": news and own tasks; "officer": officer news and officer to-do
local function PopupsEnabled(group)
    local prefs = VM.db and VM.db.uiPrefs
    if group == "officer" then
        return IsOfficer() and not (prefs and prefs.officerPopups == false)
    end
    return not (prefs and prefs.noticePopups == false)
end

function N:GetList()
    local s = Store()
    return s and s.list or {}
end

-- "New request from ..." and Guild Needs offers are only news while someone still has to act on them.
-- Once handled they would look like new ones; the request history and Guild Needs keep the record.
local function IsHandled(e)
    if not e.officer or not VM.db then return false end
    local key = tostring(e.key or "")
    local reqID = key:match("^req:(.+)$")
    if reqID then
        local req = VM.db.requests and VM.db.requests[reqID]
        return not req or req.status ~= "PENDING"
    end
    local offerID = key:match("^noffer:(.+)$")
    if offerID then
        local o = VM.db.needOffers and VM.db.needOffers[offerID]
        return not o or not (o.status == "OFFERED" or (o.status == "DELIVERED" and (o.payoutReq or "") == ""))
    end
    return false
end

-- News for this character (officer news is left out when the character is no longer an officer)
function N:GetNews()
    local out, off = {}, IsOfficer()
    for _, e in ipairs(self:GetList()) do
        if (off or not e.officer) and not IsHandled(e) then table.insert(out, e) end
    end
    return out
end

function N:GetUnreadCount()
    local n = 0
    for _, e in ipairs(self:GetNews()) do
        if not e.read then n = n + 1 end
    end
    return n
end

-- Unread news plus open tasks (button and minimap mark)
function N:GetAttentionCount()
    local t = self:GetTasks()
    return self:GetUnreadCount() + #t.mine + #t.officer
end

function N:MarkAllRead()
    for _, e in ipairs(self:GetList()) do e.read = true end
    self:UpdateIndicators()
end

function N:Clear()
    local s = Store()
    if s then s.list = {} end
    self:UpdateIndicators()
    if frame and frame:IsShown() then self:Render() end
end

-- Add a news notice. opts.key: same key within 10 minutes replaces the earlier notice;
-- opts.chat: other chat text (default: the notice text); opts.noPopup: list only;
-- opts.officer: officer news (follows the officer popup setting)
function VM:Notify(text, opts)
    opts = opts or {}
    text = tostring(text or "")
    if text == "" then return end
    self:Print(opts.chat or text)
    local s = Store()
    if not s then return end
    local now = Now()
    if opts.key then
        for i, e in ipairs(s.list) do
            if e.key == opts.key and (now - (tonumber(e.at) or 0)) < DEDUPE_SECONDS then
                table.remove(s.list, i)
                break
            end
        end
    end
    table.insert(s.list, 1, { text = text, at = now, key = opts.key, officer = opts.officer and true or nil })
    while #s.list > MAX_NOTICES do table.remove(s.list) end
    N:InvalidateTasks()
    N:UpdateIndicators()
    if not opts.noPopup and PopupsEnabled(opts.officer and "officer" or "member") then
        wantShow = true
        N:ScheduleShow()
    end
end

--------------------------------------------------------------------------------
-- Tasks (worked out from the data)
--------------------------------------------------------------------------------
local function ItemText(req)
    if req.isGoldRequest then
        return "gold " .. VM:FormatMoney(tonumber(req.goldAmount or req.quotedTotalPrice) or 0)
    end
    return string.format("%dx %s", tonumber(req.count) or 1, req.itemLink or req.itemName or "item")
end

local function Plural(n, one, many) return n == 1 and one or many end

local function BuildTasks()
    local t = { mine = {}, officer = {} }
    local db = VM.db
    if not db or VM.isUnguilded or not VM.GetPlayerName then return t end
    local me = VM:GetPlayerName()
    local myMain = (VM.GetMainFor and VM:GetMainFor(me)) or me
    myMain = (myMain or ""):lower()
    local function IsMine(name)
        if not name or name == "" then return false end
        local m = (VM.GetMainFor and VM:GetMainFor(name)) or name
        return m ~= "" and myMain ~= "" and m:lower() == myMain
    end
    local function Add(list, key, text) table.insert(list, { key = key, text = text }) end

    local F = VM.Fulfillment
    local off = IsOfficer()
    local owed, owedCount, owedReq = 0, 0, nil
    local pending, approved, preparedMine = 0, 0, 0
    local mineReq = {}
    for id, req in pairs(db.requests or {}) do
        if type(req) == "table" then
            local st = req.status
            if IsMine(req.requester) then
                if st == "APPROVED" or st == "PREPARED" then
                    table.insert(mineReq, req)
                elseif st == "FULFILLED" and F and F.GetOwedAmount then
                    local o = F:GetOwedAmount(req) or 0
                    if o > 0 then
                        owed = owed + o
                        owedCount = owedCount + 1
                        owedReq = req
                    end
                end
            end
            if off then
                if st == "PENDING" then
                    pending = pending + 1
                elseif st == "APPROVED" then
                    approved = approved + 1
                elseif st == "PREPARED" and req.preparedBy and VM.IsSameCharacter and VM:IsSameCharacter(req.preparedBy, me) then
                    preparedMine = preparedMine + 1
                end
            end
        end
    end

    -- For you
    if owed > 0 then
        local what = owedCount == 1 and ItemText(owedReq) or string.format("%d requests", owedCount)
        Add(t.mine, "debt", string.format("You owe |cffffd700%s|r for %s. Pay it to an officer in a trade or put it in the Guild Bank.", VM:FormatMoney(owed), what))
    end
    table.sort(mineReq, function(a, b) return (a.createdAt or 0) < (b.createdAt or 0) end)
    for _, req in ipairs(mineReq) do
        if req.status == "PREPARED" then
            local by = (req.preparedBy and req.preparedBy ~= "") and VM:NormalizeName(req.preparedBy) or "an officer"
            Add(t.mine, "req:" .. tostring(req.id) .. ":P", string.format("Your request %s is ready: %s has it for you. Meet them for a trade.", ItemText(req), by))
        else
            Add(t.mine, "req:" .. tostring(req.id) .. ":A", string.format("Your request %s is approved: an officer will hand it over in a trade.", ItemText(req)))
        end
    end
    local Needs = VM.Needs
    for id, o in pairs(db.needOffers or {}) do
        if type(o) == "table" and o.status == "APPROVED" and VM.IsSameCharacter and VM:IsSameCharacter(o.member, me) then
            local need = db.needs and db.needs[o.needId]
            local left = (tonumber(o.count) or 0) - (tonumber(o.delivered) or 0)
            if left > 0 then
                Add(t.mine, "offer:" .. tostring(id), string.format("Deposit %dx %s in the Guild Bank: your Guild Needs offer was approved.",
                    left, (need and Needs and Needs.GetItemLabel) and Needs:GetItemLabel(need) or "items"))
            end
        end
    end

    -- Officer to-do
    if off then
        if pending > 0 then
            Add(t.officer, "o:pending", string.format("%d %s waiting for approval (Requests tab).", pending, Plural(pending, "request is", "requests are")))
        end
        if approved > 0 then
            Add(t.officer, "o:approved", string.format("%d approved %s to withdraw from the Guild Bank.", approved, Plural(approved, "request", "requests")))
        end
        if preparedMine > 0 then
            Add(t.officer, "o:prepared", string.format("You withdrew %d %s: hand %s over in a trade.", preparedMine,
                Plural(preparedMine, "request", "requests"), Plural(preparedMine, "it", "them")))
        end
        local needActions = (Needs and Needs.GetOfficerActionCount) and Needs:GetOfficerActionCount() or 0
        if needActions > 0 then
            Add(t.officer, "o:needs", string.format("%d Guild Needs %s waiting for an officer (approval or payout).", needActions,
                Plural(needActions, "offer is", "offers are")))
        end
        local held = (VM.Ledger and VM.Ledger.GetHeldCash) and VM.Ledger:GetHeldCash(me) or 0
        if held > 0 then
            Add(t.officer, "o:held", string.format("You hold |cffffd700%s|r of member payments: deposit it in the Guild Bank.", VM:FormatMoney(held)))
        end
        -- Personal: what this officer took out with Clean Out and has not sold, deleted or deposited yet
        local co = VM.Cleanout and VM.Cleanout.GetTaskText and VM.Cleanout:GetTaskText()
        if co then
            table.insert(t.officer, { key = "o:cleanout", text = co, onClick = function()
                N:Hide()
                if VM.Cleanout.OpenTakenFrame then VM.Cleanout:OpenTakenFrame() end
            end })
        end
        local reset = VM.IsGuildMaster and VM:IsGuildMaster() and VM.GetPendingReset and VM:GetPendingReset()
        if reset then
            Add(t.officer, "o:reset", string.format("A guild-wide reset requested by %s waits for your approval (Settings).", tostring(reset.by or "an officer")))
        end
    end
    return t
end

function N:InvalidateTasks() taskCacheAt = -1 end

function N:GetTasks()
    local now = Clock()
    if not taskCache or taskCacheAt < 0 or (now - taskCacheAt) > 2 then
        local ok, t = pcall(BuildTasks)
        taskCache = ok and t or { mine = {}, officer = {} }
        taskCacheAt = now
    end
    return taskCache
end

-- The Guild Bank got a new tab: news for everyone (first sight of the bank only remembers the count)
function N:CheckBankTabs()
    local s = Store()
    local inv = VM.db and VM.db.inventory
    local n = inv and tonumber(inv.numTabs) or 0
    if not s or n <= 0 then return end
    local seen = tonumber(s.tabs)
    s.tabs = n
    if seen and n > seen then
        local label = VM.FormatTabLabel and VM:FormatTabLabel(n) or ("Tab " .. n)
        VM:Notify(string.format("The Guild Bank has a new tab: %s (%d tabs now).", label, n), { key = "banktabs" })
    end
end

-- New tasks since the last check (the first check of a session counts all): pop up once
function N:CheckTasks()
    -- Requests already delivered according to the Ledger are closed first (no stale tasks)
    if VM.Fulfillment and VM.Fulfillment.RepairFinishedRequests then
        local ok, n = pcall(VM.Fulfillment.RepairFinishedRequests, VM.Fulfillment)
        if ok and (n or 0) > 0 and VM.UI and VM.UI.RefreshAllTabs then pcall(VM.UI.RefreshAllTabs, VM.UI) end
    end
    self:InvalidateTasks()
    self:CheckBankTabs()
    local t = self:GetTasks()
    local current, popup = {}, false
    for group, list in pairs({ member = t.mine, officer = t.officer }) do
        for _, task in ipairs(list) do
            current[task.key] = true
            if not seenTasks[task.key] and PopupsEnabled(group) then popup = true end
        end
    end
    seenTasks = current
    self:UpdateIndicators()
    if popup then
        wantShow = true
        self:ScheduleShow()
    end
end

-- Data changed (request or offer synced, bank log read, own action): check tasks shortly after,
-- so several changes arriving together cost one check
function N:RequestCheck()
    self:InvalidateTasks()
    if checkPending then return end
    checkPending = true
    local function Run()
        checkPending = false
        N:CheckTasks()
    end
    if C_Timer and C_Timer.After then C_Timer.After(CHECK_DEBOUNCE, Run) else Run() end
end

-- Main window button and minimap mark
function N:UpdateIndicators()
    local n = self:GetAttentionCount()
    local btn = VM.UI and VM.UI.noticeBtn
    if btn and btn.SetText then
        btn:SetText(n > 0 and string.format("Notices (%d)", n) or "Notices")
        local W = VM.UI.W
        if W and W.SetButtonAccent and W.THEME then
            W.SetButtonAccent(btn, n > 0 and W.THEME.gold or nil)
        end
    end
    if VM.Minimap and VM.Minimap.UpdateNoticeMark then VM.Minimap:UpdateNoticeMark(n) end
    if frame and frame:IsShown() then self:Render() end
end

-- A popup may open by itself only in a rest area, out of combat and outside instances
function N:CanPopUpNow()
    if InCombatLockdown and InCombatLockdown() then return false end
    if IsInInstance then
        local inInstance = IsInInstance()
        if inInstance then return false end
    end
    if IsResting then return IsResting() and true or false end
    return true
end

-- Pop up shortly after the trigger (so several arrive as one), or later in a rest area
function N:ScheduleShow()
    if not wantShow or showPending then return end
    showPending = true
    local function Run()
        showPending = false
        if N:IsShown() then wantShow = false return end
        if not wantShow then return end
        if not N:CanPopUpNow() then
            waitingForRest = true
            return
        end
        waitingForRest = false
        wantShow = false
        N:Show()
    end
    if C_Timer and C_Timer.After then C_Timer.After(0.5, Run) else Run() end
end

local function Backdrop(f, bg, border)
    local W = VM.UI and VM.UI.W
    if W and W.ApplyModernBackdrop then
        W.ApplyModernBackdrop(f, bg, border)
        return
    end
    if not f.SetBackdrop and Mixin and BackdropTemplateMixin then Mixin(f, BackdropTemplateMixin) end
    if f.SetBackdrop then
        f:SetBackdrop({ bgFile = "Interface\\ChatFrame\\ChatFrameBackground", edgeFile = "Interface\\ChatFrame\\ChatFrameBackground", edgeSize = 1 })
        f:SetBackdropColor(bg[1], bg[2], bg[3], bg[4])
        f:SetBackdropBorderColor(border[1], border[2], border[3], border[4])
    end
end

local function Button(parent, w, text, onClick)
    local W = VM.UI and VM.UI.W
    local b
    if W and W.CreateModernButton then
        b = W.CreateModernButton(parent, w, 24, text)
    else
        b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
        b:SetSize(w, 24)
        b:SetText(text)
    end
    b:SetScript("OnClick", onClick)
    return b
end

local function Build()
    if frame then return frame end
    frame = CreateFrame("Frame", "VaultManagerNoticeFrame", UIParent, "BackdropTemplate")
    frame:SetSize(WIDTH, MIN_HEIGHT)
    frame:SetPoint("TOP", UIParent, "TOP", 0, -140)
    frame:SetFrameStrata("DIALOG")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    Backdrop(frame, { 0.06, 0.07, 0.09, 0.97 }, { 0.15, 0.65, 0.95, 1 })
    if UISpecialFrames then table.insert(UISpecialFrames, "VaultManagerNoticeFrame") end

    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 14, -12)
    title:SetText("|cff26a6f2VAULT|r |cffffffffMANAGER|r  |cff8899aaNotices|r")

    local close = Button(frame, 24, "X", function() N:Hide() end)
    close:SetPoint("TOPRIGHT", -8, -8)

    local scroll = CreateFrame("ScrollFrame", "VaultManagerNoticeScroll", frame, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 12, -40)
    scroll:SetPoint("BOTTOMRIGHT", -32, 80)
    local child = CreateFrame("Frame", nil, scroll)
    child:SetSize(WIDTH - 50, 10)
    scroll:SetScrollChild(child)
    frame.scroll, frame.child = scroll, child

    frame.empty = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    frame.empty:SetPoint("CENTER", 0, 0)
    frame.empty:SetText("No notices.")

    local ok = Button(frame, 70, "OK", function() N:Hide() end)
    ok:SetPoint("BOTTOMRIGHT", -12, 12)
    local clear = Button(frame, 90, "Clear news", function() N:Clear() end)
    clear:SetPoint("RIGHT", ok, "LEFT", -8, 0)
    frame.clearBtn = clear
    local open = Button(frame, 150, "Open Vault Manager", function() N:OpenMain() end)
    open:SetPoint("BOTTOMLEFT", 12, 12)
    frame.openBtn = open
    -- The hint gets its own line above the buttons, so it never wraps into three lines
    frame.hint = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    frame.hint:SetPoint("BOTTOMLEFT", 14, 44)
    frame.hint:SetWidth(WIDTH - 28)
    frame.hint:SetJustifyH("LEFT")
    if frame.hint.SetWordWrap then frame.hint:SetWordWrap(true) end
    frame.hint:SetText("Popups: Settings > Messages.  Open again: Notices button, Shift-click minimap or /vm notices.")

    -- Hide first: a new frame starts shown, and the first Hide must not mark notices read
    frame:Hide()
    frame:SetScript("OnHide", function() N:MarkAllRead() end)
    return frame
end

local function FormatTime(at)
    at = tonumber(at) or 0
    if date then
        if (Now() - at) < 86400 then return date("%H:%M", at) end
        return date("%d.%m %H:%M", at)
    end
    return ""
end

local SECTION_COLORS = { mine = "ffd700", officer = "ffaa00", news = "26a6f2" }

local function GetRow(i, child)
    local r = rows[i]
    if not r then
        r = {}
        r.time = child:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        r.text = child:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        r.text:SetJustifyH("LEFT")
        if r.text.SetWordWrap then r.text:SetWordWrap(true) end
        -- Click area for tasks that open something (e.g. the Clean Out list)
        r.click = CreateFrame("Button", nil, child)
        r.click:SetAllPoints(r.text)
        r.click:SetScript("OnClick", function(selfBtn) if selfBtn.onClick then selfBtn.onClick() end end)
        r.click:SetScript("OnEnter", function(selfBtn) if selfBtn.onClick then r.text:SetTextColor(0.6, 0.85, 1) end end)
        r.click:SetScript("OnLeave", function() r.text:SetTextColor(1, 1, 1) end)
        r.click:Hide()
        rows[i] = r
    end
    return r
end

function N:Render()
    if not frame then return end
    local child = frame.child
    local t = self:GetTasks()
    local news = self:GetNews()
    local entries = {}
    local function Section(key, title, list, isTask)
        if #list == 0 then return end
        table.insert(entries, { header = true, text = string.format("|cff%s%s|r", SECTION_COLORS[key], title) })
        for _, e in ipairs(list) do
            if isTask then
                table.insert(entries, { task = true, text = e.text, onClick = e.onClick })
            else
                table.insert(entries, { news = e })
            end
        end
    end
    -- Tasks cannot be cleared: they go away by themselves once they are done
    Section("mine", "For you  |cff777777(goes away when done)|r", t.mine, true)
    Section("officer", "Officer to-do  |cff777777(goes away when done)|r", t.officer, true)
    Section("news", "News", news, false)
    if frame.clearBtn then frame.clearBtn:SetShown(#news > 0) end

    local y, n = 0, 0
    for i, e in ipairs(entries) do
        n = i
        local r = GetRow(i, child)
        r.time:ClearAllPoints()
        r.text:ClearAllPoints()
        r.click.onClick = e.onClick
        r.click:SetShown(e.onClick ~= nil)
        if e.header then
            if i > 1 then y = y + 4 end
            r.time:SetText("")
            r.text:SetPoint("TOPLEFT", 2, -y)
            r.text:SetWidth(WIDTH - 60)
            r.text:SetText(e.text)
            r.text:SetTextColor(1, 1, 1)
        elseif e.task then
            r.time:SetPoint("TOPLEFT", 2, -y)
            r.time:SetText("|cffffd700>|r")
            r.text:SetPoint("TOPLEFT", 16, -y)
            r.text:SetWidth(WIDTH - 74)
            r.text:SetText(e.text)
            r.text:SetTextColor(1, 1, 1)
        else
            local ne = e.news
            r.time:SetPoint("TOPLEFT", 2, -y)
            r.time:SetText((ne.read and "" or "|cffffaa00•|r ") .. FormatTime(ne.at))
            r.text:SetPoint("TOPLEFT", 68, -y)
            r.text:SetWidth(WIDTH - 126)
            r.text:SetText(ne.text)
            if ne.read then r.text:SetTextColor(0.65, 0.68, 0.72) else r.text:SetTextColor(1, 1, 1) end
        end
        r.time:Show(); r.text:Show()
        local h = tonumber(r.text.GetStringHeight and r.text:GetStringHeight()) or 14
        y = y + math.max(14, h) + (e.header and 4 or 8)
    end
    for i = n + 1, #rows do rows[i].time:Hide(); rows[i].text:Hide(); rows[i].click:Hide() end
    child:SetHeight(math.max(10, y))
    if n == 0 then frame.empty:Show() else frame.empty:Hide() end
    self:FitHeight(y)
end

-- Size the window to its content: small for one or two lines, capped so it never covers half the screen
function N:GetMaxHeight()
    local screen = UIParent and UIParent.GetHeight and tonumber(UIParent:GetHeight())
    local cap = MAX_HEIGHT
    if screen and screen > 0 then cap = math.min(cap, math.floor(screen * 0.45)) end
    return math.max(MIN_HEIGHT, cap)
end

function N:FitHeight(contentHeight)
    if not frame then return end
    local hintH = tonumber(frame.hint.GetStringHeight and frame.hint:GetStringHeight()) or 12
    if hintH < 10 or hintH > 40 then hintH = 12 end
    local bottom = 44 + hintH + 8              -- buttons + hint line + gap
    if frame.scroll then
        frame.scroll:ClearAllPoints()
        frame.scroll:SetPoint("TOPLEFT", 12, -LIST_TOP)
        frame.scroll:SetPoint("BOTTOMRIGHT", -32, bottom)
    end
    local h = LIST_TOP + math.max(30, tonumber(contentHeight) or 0) + 6 + bottom
    h = math.max(MIN_HEIGHT, math.min(self:GetMaxHeight(), math.floor(h + 0.5)))
    frame:SetHeight(h)
    frame.fitHeight = h
end

-- Open the main window on the tab the open tasks point to (requests or Guild Needs)
function N:GetMainTab()
    local t = self:GetTasks()
    local needs = false
    for _, list in ipairs({ t.mine, t.officer }) do
        for _, e in ipairs(list) do
            local k = tostring(e.key or "")
            if k == "debt" or k:find("^req:") or k == "o:pending" or k == "o:approved" or k == "o:prepared" then return 2 end
            if k:find("^offer:") or k == "o:needs" then needs = true end
        end
    end
    if needs then return 7 end
    return nil
end

function N:OpenMain()
    local UI = VM.UI
    if not UI then return end
    local tab = self:GetMainTab()
    self:Hide()
    if tab == 2 and UI.OpenToRequestsTab then
        UI:OpenToRequestsTab()
        return
    end
    local f = _G.VaultManagerMainFrame
    if not (f and f.IsShown and f:IsShown()) and UI.Toggle then UI:Toggle() end
    if tab and UI.SelectTab then UI:SelectTab(tab) end
end

function N:Show()
    Build()
    self:Render()
    frame:Show()
    if frame.scroll and frame.scroll.SetVerticalScroll then frame.scroll:SetVerticalScroll(0) end
end

function N:Hide()
    if frame then frame:Hide() end
end

function N:Toggle()
    if frame and frame:IsShown() then self:Hide() else self:Show() end
end

function N:IsShown()
    return frame ~= nil and frame:IsShown() == true
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
pcall(ev.RegisterEvent, ev, "PLAYER_UPDATE_RESTING")
ev:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_REGEN_ENABLED" or event == "PLAYER_UPDATE_RESTING" or event == "PLAYER_ENTERING_WORLD" then
        -- Entered a rest area / left combat or an instance: show what is waiting
        if N:CanPopUpNow() then
            if event == "PLAYER_UPDATE_RESTING" then N:RequestCheck() end
            if waitingForRest then N:ScheduleShow() end
        end
    elseif event == "PLAYER_LOGIN" then
        -- Once the UI and the guild roster have settled: unread news from the last session and the
        -- open tasks (first check of a session) pop the window up once; then check tasks regularly
        if C_Timer and C_Timer.After then
            C_Timer.After(8, function()
                for _, e in ipairs(N:GetNews()) do
                    if not e.read and PopupsEnabled(e.officer and "officer" or "member") then wantShow = true break end
                end
                N:CheckTasks()
                N:ScheduleShow()
                if C_Timer.NewTicker then
                    -- Fallback for changes that trigger no check; only where the window may pop up
                    C_Timer.NewTicker(TASK_CHECK_SECONDS, function()
                        if N:CanPopUpNow() then N:CheckTasks() end
                    end)
                end
            end)
        end
    end
end)
