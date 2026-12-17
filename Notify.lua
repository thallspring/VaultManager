local _, VM = ...
VM.Notices = {}
local N = VM.Notices

-- Important messages: a short line in chat plus a notice in the Notices window. The window only pops
-- up by itself in a rest area (city, inn: IsResting, also at max level), out of combat and outside
-- instances, and only when the player chose popups; otherwise the Notices button and a mark on the
-- minimap button show that there are unread notices. Open it any time with /vm notices.
-- Kept per character (newest 50) in db.notices[character] = { list = { {text, at, key, read} } }

local MAX_NOTICES = 50
local DEDUPE_SECONDS = 600     -- the same key within 10 minutes updates the notice instead of adding one
local WIDTH, HEIGHT = 440, 280

local frame, rows = nil, {}
local showPending, waitingForRest = false, false

local function Now() return time() end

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

local function PopupsEnabled()
    local prefs = VM.db and VM.db.uiPrefs
    return not (prefs and prefs.noticePopups == false)
end

function N:GetList()
    local s = Store()
    return s and s.list or {}
end

function N:GetUnreadCount()
    local n = 0
    for _, e in ipairs(self:GetList()) do
        if not e.read then n = n + 1 end
    end
    return n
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

-- Add a notice. opts.key: same key within 10 minutes replaces the earlier notice;
-- opts.chat: other chat text (default: the notice text); opts.noPopup: list only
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
    table.insert(s.list, 1, { text = text, at = now, key = opts.key })
    while #s.list > MAX_NOTICES do table.remove(s.list) end
    N:UpdateIndicators()
    if not opts.noPopup then N:ScheduleShow() end
end

-- Main window button and minimap tooltip
function N:UpdateIndicators()
    local n = self:GetUnreadCount()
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

-- Pop up shortly after the notice (so several notices arrive as one), or later in a rest area
function N:ScheduleShow()
    if not PopupsEnabled() or showPending then return end
    showPending = true
    local function Run()
        showPending = false
        if N:IsShown() then return end
        if not PopupsEnabled() or N:GetUnreadCount() == 0 then return end
        if not N:CanPopUpNow() then
            waitingForRest = true
            return
        end
        waitingForRest = false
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
    frame:SetSize(WIDTH, HEIGHT)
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
    scroll:SetPoint("BOTTOMRIGHT", -32, 44)
    local child = CreateFrame("Frame", nil, scroll)
    child:SetSize(WIDTH - 50, 10)
    scroll:SetScrollChild(child)
    frame.scroll, frame.child = scroll, child

    frame.empty = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    frame.empty:SetPoint("CENTER", 0, 0)
    frame.empty:SetText("No notices.")

    local ok = Button(frame, 90, "OK", function() N:Hide() end)
    ok:SetPoint("BOTTOMRIGHT", -12, 12)
    local clear = Button(frame, 90, "Clear all", function() N:Clear() end)
    clear:SetPoint("RIGHT", ok, "LEFT", -8, 0)
    frame.hint = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    frame.hint:SetPoint("BOTTOMLEFT", 14, 18)
    frame.hint:SetText("Open again: Notices in the main window or /vm notices")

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

function N:Render()
    if not frame then return end
    local list = self:GetList()
    local child = frame.child
    local y = 0
    for i, e in ipairs(list) do
        local r = rows[i]
        if not r then
            r = {}
            r.time = child:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
            r.text = child:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            r.text:SetJustifyH("LEFT")
            r.text:SetWidth(WIDTH - 110)
            if r.text.SetWordWrap then r.text:SetWordWrap(true) end
            rows[i] = r
        end
        r.time:ClearAllPoints()
        r.time:SetPoint("TOPLEFT", 2, -y)
        r.time:SetText((e.read and "" or "|cffffaa00•|r ") .. FormatTime(e.at))
        r.text:ClearAllPoints()
        r.text:SetPoint("TOPLEFT", 68, -y)
        r.text:SetText(e.text)
        if e.read then r.text:SetTextColor(0.65, 0.68, 0.72) else r.text:SetTextColor(1, 1, 1) end
        r.time:Show(); r.text:Show()
        local h = tonumber(r.text.GetStringHeight and r.text:GetStringHeight()) or 14
        y = y + math.max(14, h) + 8
    end
    for i = #list + 1, #rows do rows[i].time:Hide(); rows[i].text:Hide() end
    child:SetHeight(math.max(10, y))
    if #list == 0 then frame.empty:Show() else frame.empty:Hide() end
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
        if waitingForRest and N:CanPopUpNow() then
            N:ScheduleShow()
        end
    elseif event == "PLAYER_LOGIN" then
        -- Unread notices from the last session: show the window once the UI has settled
        if C_Timer and C_Timer.After then
            C_Timer.After(8, function()
                N:UpdateIndicators()
                if N:GetUnreadCount() > 0 then N:ScheduleShow() end
            end)
        end
    end
end)
