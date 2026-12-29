-- Debts tab (officers): who owes the guild for delivered requests. Shown instead of Ledger and Ranking
-- when the guild uses "requests and debt only" (Settings > Guild Configuration > Bookkeeping).
local VM = _G.VaultManager
local UI = VM.UI
local W, THEME, debtsPanel

UI.TAB_HELP = UI.TAB_HELP or {}
UI.TAB_HELP.DEBTS = {
    title = "Debts — Help",
    body =
        "|cffffaa00Officers|r\n" ..
        "• Everyone who still owes gold for a delivered request, largest amount first. Alts are counted under their main.\n" ..
        "• |cff44dd77Paid|r: the member paid. If they put the gold in the Guild Bank themselves, that deposit is used; otherwise it is recorded as held by you.\n" ..
        "• |cffff5555Write off|r: the guild takes the loss and the member owes nothing.\n" ..
        "• A deposit of exactly the owed amount settles the debt by itself.\n" ..
        "• |cff26a6f2Full log|r opens every deposit and withdrawal, for corrections (Reassign, Pair, delete, + Add Entry). Members do not see it.\n\n" ..
        "This tab replaces Ledger and Ranking while the guild uses |cffffffffRequests and debt only|r (Settings > Guild Configuration > Bookkeeping). Members see their own debt on their requests and in Notices.",
}

local function CreateRow(content)
    local row = CreateFrame("Frame", nil, content, "BackdropTemplate")
    row:SetSize(732, 28)
    W.ApplyModernBackdrop(row, THEME.rowOdd, { 0, 0, 0, 0 })
    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    row.when = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    row.when:SetPoint("LEFT", 370, 0)
    row.when:SetWidth(110)
    row.when:SetJustifyH("LEFT")
    row.amount = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.amount:SetPoint("LEFT", 484, 0)
    row.amount:SetWidth(90)
    row.amount:SetJustifyH("RIGHT")
    row.paidBtn = W.CreateModernButton(row, 60, 20, "Paid", THEME.green)
    row.paidBtn:SetPoint("RIGHT", -84, 0)
    row.paidBtn:SetScript("OnClick", function()
        if row.reqID then VM.Fulfillment:MarkDebtPaid(row.reqID) end
    end)
    W.AttachHelp(row.paidBtn, "The member paid. If they put the gold in the Guild Bank themselves, that deposit is used; otherwise it is recorded as held by you.")
    row.offBtn = W.CreateModernButton(row, 72, 20, "Write off", THEME.red)
    row.offBtn:SetPoint("RIGHT", -6, 0)
    row.offBtn:SetScript("OnClick", function()
        local req = row.reqID and VM.db.requests[row.reqID]
        if not req or not StaticPopup_Show then return end
        local desc = string.format("%s owes %s for %dx %s", req.requester or "?", VM:FormatMoneyPlain(VM.Fulfillment:GetOwedAmount(req)),
            req.count or 1, req.itemName or "Item")
        StaticPopup_Show("VAULTMANAGER_WRITEOFF_DEBT", desc, req.requester or "?", { reqID = req.id })
    end)
    W.AttachHelp(row.offBtn, "Write off the unpaid amount: the guild takes the loss.")
    return row
end

function UI:BuildDebtsPanel(panel)
    W, THEME = UI.W, UI.W.THEME
    debtsPanel = panel
    panel.summary = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.summary:SetPoint("TOPLEFT", 12, -14)
    panel.summary:SetWidth(520)
    panel.summary:SetJustifyH("LEFT")

    local helpBtn = W.CreateModernButton(panel, 60, 24, "? Help", THEME.accent)
    helpBtn:SetPoint("TOPRIGHT", -10, -8)
    helpBtn:SetScript("OnClick", function() UI:ShowTabHelp("DEBTS") end)

    local logBtn = W.CreateModernButton(panel, 80, 24, "Full log", THEME.accent)
    logBtn:SetPoint("RIGHT", helpBtn, "LEFT", -6, 0)
    logBtn:SetScript("OnClick", function() UI:SelectTab(3) end)
    W.AttachHelp(logBtn, "Every deposit and withdrawal, for corrections. Only officers can open it. Click Debts to come back.")
    panel.logBtn = logBtn

    panel.scroll = W.CreateScrollArea(panel, -40, 4)
    panel.rows = {}
end

function UI:RefreshDebts()
    if not debtsPanel or not VM.Fulfillment then return end
    local list, sum = VM.Fulfillment:GetDebtOverview()
    if #list == 0 then
        debtsPanel.summary:SetText("|cff44dd77Nobody owes anything for delivered requests.|r")
    else
        debtsPanel.summary:SetText(string.format("|cffff5555%s|r unpaid by %d member%s", VM:FormatMoneyShort(sum), #list, #list == 1 and "" or "s"))
    end

    for _, r in ipairs(debtsPanel.rows) do r:Hide() end
    local n, y = 0, 0
    local function NextRow()
        n = n + 1
        local row = debtsPanel.rows[n]
        if not row then
            row = CreateRow(debtsPanel.scroll.content)
            debtsPanel.rows[n] = row
        end
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 4, -y)
        row.name:ClearAllPoints()
        row:Show()
        y = y + 30
        return row
    end
    local function SetBg(row, bg) row:SetBackdropColor(bg[1], bg[2], bg[3], bg[4] or 1) end

    for _, g in ipairs(list) do
        local head = NextRow()
        head.reqID = nil
        SetBg(head, THEME.rowHover)
        head.name:SetPoint("LEFT", 8, 0)
        head.name:SetWidth(355)
        head.name:SetText(string.format("%s  |cff888888%d request%s|r", VM:ColorizeName(g.main), #g.reqs, #g.reqs == 1 and "" or "s"))
        head.when:SetText("")
        head.amount:SetText("|cffff5555" .. VM:FormatMoneyShort(g.total) .. "|r")
        head.paidBtn:Hide()
        head.offBtn:Hide()
        for i, e in ipairs(g.reqs) do
            local req, row = e.req, NextRow()
            row.reqID = req.id
            SetBg(row, (i % 2 == 0) and THEME.rowEven or THEME.rowOdd)
            row.name:SetPoint("LEFT", 24, 0)
            row.name:SetWidth(339)
            local who = VM:NormalizeName(req.requester)
            row.name:SetText(string.format("%dx %s%s", tonumber(req.count) or 1, req.itemLink or req.itemName or "Item",
                who ~= g.main and ("  |cff888888(" .. who .. ")|r") or ""))
            local at = tonumber(req.completedAt) or 0
            row.when:SetText(at > 0 and (VM:FormatAgo(time() - at) .. " ago") or "")
            row.amount:SetText(VM:FormatMoneyShort(e.owed))
            row.paidBtn:Show()
            row.offBtn:Show()
        end
    end
    debtsPanel.scroll.content:SetHeight(math.max(1, y + 4))
end
