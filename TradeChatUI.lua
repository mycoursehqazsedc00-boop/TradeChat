-- TradeChatUI: Lightweight searchable trade history browser (/tc or /tc ui)
-- with automatic pfUI skinning when pfUI is loaded.
-- Strict Lua 5.0 / WoW 1.12.1 compatible.

if not TradeChat then
	return
end

local getn = table.getn
local tinsert = table.insert
local strlower = string.lower
local strsub = string.sub
local tonumber = tonumber
local tostring = tostring

local NUM_ROWS = 10
local ROW_HEIGHT = 24
local FRAME_WIDTH = 560
local FRAME_HEIGHT = 340

local mainFrame = nil
local scrollFrame = nil
local searchBox = nil
local footerText = nil
local rows = {}
local filtered = {}

local function HasPfUI()
	return (pfUI ~= nil and pfUI.api ~= nil and type(pfUI.api.CreateBackdrop) == "function")
end

local function ApplyBackdrop(frame, transparent)
	if HasPfUI() then
		if transparent and pfUI.api.CreateBackdrop then
			pfUI.api.CreateBackdrop(frame, nil, true)
		else
			pfUI.api.CreateBackdrop(frame, nil, nil, 0.85)
		end
	else
		frame:SetBackdrop({
			bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
			edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			tile = true,
			tileSize = 16,
			edgeSize = 12,
			insets = { left = 3, right = 3, top = 3, bottom = 3 },
		})
		frame:SetBackdropColor(0.06, 0.06, 0.08, transparent and 0.65 or 0.92)
		frame:SetBackdropBorderColor(0.45, 0.45, 0.5, 1)
	end
end

local function SkinButton(btn)
	if HasPfUI() and pfUI.api.SkinButton then
		pfUI.api.SkinButton(btn)
	end
end

local function BuildFilteredList()
	filtered = {}
	if type(TradeChatDB) ~= "table" or type(TradeChatDB.history) ~= "table" then
		return
	end
	local hist = TradeChatDB.history
	local q = ""
	if searchBox and searchBox.GetText then
		q = strlower(searchBox:GetText() or "")
	end
	-- Newest first
	for i = getn(hist), 1, -1 do
		local entry = hist[i]
		if entry and TradeChat:EntryMatchesQuery(entry, q) then
			tinsert(filtered, { idx = i, entry = entry })
		end
	end
end

local function FormatRowGold(entry)
	local recv = tonumber(entry.recvMoney) or 0
	local sent = tonumber(entry.sentMoney) or 0
	if recv > 0 and sent > 0 then
		return "|cff33ff66+" .. TradeChat:FormatMoney(recv, false) .. "|r / |cffff6666-" .. TradeChat:FormatMoney(sent, false) .. "|r"
	elseif recv > 0 then
		return "|cff33ff66+" .. TradeChat:FormatMoney(recv, true) .. "|r"
	elseif sent > 0 then
		return "|cffff6666-" .. TradeChat:FormatMoney(sent, true) .. "|r"
	end
	return "|cff8888880c|r"
end

local function FormatRowSummary(entry)
	local parts = {}
	local rStr = TradeChat:FormatItemList(entry.recvItems, false)
	if rStr then
		tinsert(parts, "|cff33ff66+|r" .. rStr)
	end
	local sStr = TradeChat:FormatItemList(entry.sentItems, false)
	if sStr then
		tinsert(parts, "|cffff6666-|r" .. sStr)
	end
	if entry.enchantGiven then
		tinsert(parts, "|cffcc88ffEnc>|r" .. (entry.enchantGiven.item or ""))
	end
	if entry.enchantRecv then
		tinsert(parts, "|cffcc88ffEnc<|r" .. (entry.enchantRecv.item or ""))
	end
	if getn(parts) == 0 then
		return "|cff888888(gold only)|r"
	end
	return table.concat(parts, " ")
end

local function ShowRowTooltip(btn)
	local item = btn.tcRecord
	if not item or not item.entry then
		return
	end
	local e = item.entry
	GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")
	GameTooltip:ClearLines()
	GameTooltip:AddLine("Trade #" .. tostring(item.idx) .. " - " .. TradeChat:ColorPartner(e.partner, e.class))
	if e.dateStr then
		local zonePart = (e.zone and e.zone ~= "") and (" (" .. e.zone .. ")") or ""
		GameTooltip:AddLine(e.dateStr .. zonePart, 0.7, 0.7, 0.7)
	end
	GameTooltip:AddLine(" ")

	local recvM = tonumber(e.recvMoney) or 0
	local sentM = tonumber(e.sentMoney) or 0
	if recvM > 0 then
		GameTooltip:AddDoubleLine("Gold Received:", TradeChat:FormatMoney(recvM, true), 0.2, 1.0, 0.4, 1, 1, 1)
	end
	if sentM > 0 then
		GameTooltip:AddDoubleLine("Gold Given:", TradeChat:FormatMoney(sentM, true), 1.0, 0.4, 0.4, 1, 1, 1)
	end
	if e.recvItems and getn(e.recvItems) > 0 then
		GameTooltip:AddLine("Items Received:", 0.2, 1.0, 0.4)
		for i = 1, getn(e.recvItems) do
			local it = e.recvItems[i]
			GameTooltip:AddLine("  " .. (it.link or it.name or "?") .. ((it.qty or 1) > 1 and (" x" .. it.qty) or ""), 1, 1, 1)
		end
	end
	if e.sentItems and getn(e.sentItems) > 0 then
		GameTooltip:AddLine("Items Given:", 1.0, 0.4, 0.4)
		for i = 1, getn(e.sentItems) do
			local it = e.sentItems[i]
			GameTooltip:AddLine("  " .. (it.link or it.name or "?") .. ((it.qty or 1) > 1 and (" x" .. it.qty) or ""), 1, 1, 1)
		end
	end
	if e.enchantGiven then
		GameTooltip:AddLine("Enchant Applied: " .. (e.enchantGiven.item or "") .. " (" .. (e.enchantGiven.enchant or "Enchant") .. ")", 0.8, 0.6, 1.0)
	end
	if e.enchantRecv then
		GameTooltip:AddLine("Enchant Received: " .. (e.enchantRecv.item or "") .. " (" .. (e.enchantRecv.enchant or "Enchant") .. ")", 0.8, 0.6, 1.0)
	end

	GameTooltip:AddLine(" ")
	GameTooltip:AddLine("Shift-Click: Link in chat  |  Right-Click: Whisper receipt", 0.6, 0.6, 0.6)
	GameTooltip:Show()
end

local function UpdateScrollList()
	if not mainFrame or not scrollFrame then
		return
	end
	local total = getn(filtered)
	FauxScrollFrame_Update(scrollFrame, total, NUM_ROWS, ROW_HEIGHT)
	local offset = FauxScrollFrame_GetOffset(scrollFrame) or 0

	for i = 1, NUM_ROWS do
		local row = rows[i]
		local rec = filtered[offset + i]
		if rec and rec.entry then
			local e = rec.entry
			row.tcRecord = rec
			local timeStr = e.dateStr and strsub(e.dateStr, 6, 16) or ""
			row.timeText:SetText("|cff999999" .. timeStr .. "|r")
			row.partnerText:SetText(TradeChat:ColorPartner(e.partner, e.class))
			row.goldText:SetText(FormatRowGold(e))
			row.itemText:SetText(FormatRowSummary(e))
			row:Show()
		else
			row.tcRecord = nil
			row:Hide()
		end
	end

	if footerText then
		local s = TradeChat.session
		local net = (s.recvMoney or 0) - (s.sentMoney or 0)
		local netColor = net >= 0 and "|cff33ff66+" or "|cffff6666"
		footerText:SetText(
			"Showing " .. total .. " trade(s)  |  Session (" .. (s.count or 0) .. "): Net " ..
			netColor .. TradeChat:FormatMoney(net, true) .. "|r"
		)
	end
end

local function CreateUI()
	if mainFrame then
		return mainFrame
	end

	mainFrame = CreateFrame("Frame", "TradeChatHistoryFrame", UIParent)
	mainFrame:SetWidth(FRAME_WIDTH)
	mainFrame:SetHeight(FRAME_HEIGHT)
	mainFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
	mainFrame:SetFrameStrata("DIALOG")
	mainFrame:EnableMouse(true)
	mainFrame:SetMovable(true)
	mainFrame:RegisterForDrag("LeftButton")
	mainFrame:SetScript("OnDragStart", function() this:StartMoving() end)
	mainFrame:SetScript("OnDragStop", function() this:StopMovingOrSizing() end)
	mainFrame:Hide()
	ApplyBackdrop(mainFrame, false)

	-- Allow Escape key to close the window
	tinsert(UISpecialFrames, "TradeChatHistoryFrame")

	-- Title
	local title = mainFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 12, -10)
	title:SetText("|cff33ccffTradeChat|r History")

	-- Close button
	local closeBtn = CreateFrame("Button", "TradeChatCloseButton", mainFrame, "UIPanelCloseButton")
	closeBtn:SetWidth(24)
	closeBtn:SetHeight(24)
	closeBtn:SetPoint("TOPRIGHT", mainFrame, "TOPRIGHT", -4, -4)
	closeBtn:SetScript("OnClick", function() mainFrame:Hide() end)

	-- Search label & EditBox
	local searchLabel = mainFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	searchLabel:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 12, -34)
	searchLabel:SetText("Filter:")

	searchBox = CreateFrame("EditBox", "TradeChatSearchBox", mainFrame)
	searchBox:SetWidth(210)
	searchBox:SetHeight(20)
	searchBox:SetPoint("LEFT", searchLabel, "RIGHT", 6, 0)
	searchBox:SetFontObject(ChatFontNormal)
	searchBox:SetAutoFocus(false)
	searchBox:SetTextInsets(5, 5, 2, 2)
	ApplyBackdrop(searchBox, true)
	searchBox:SetScript("OnEscapePressed", function() this:ClearFocus() end)
	searchBox:SetScript("OnEnterPressed", function() this:ClearFocus() end)
	searchBox:SetScript("OnTextChanged", function()
		BuildFilteredList()
		UpdateScrollList()
	end)

	-- Reset filter button
	local clearSearchBtn = CreateFrame("Button", "TradeChatClearSearchBtn", mainFrame, "UIPanelButtonTemplate")
	clearSearchBtn:SetWidth(46)
	clearSearchBtn:SetHeight(20)
	clearSearchBtn:SetPoint("LEFT", searchBox, "RIGHT", 6, 0)
	clearSearchBtn:SetText("Clear")
	SkinButton(clearSearchBtn)
	clearSearchBtn:SetScript("OnClick", function()
		searchBox:SetText("")
		searchBox:ClearFocus()
	end)

	-- Stats button
	local statsBtn = CreateFrame("Button", "TradeChatStatsBtn", mainFrame, "UIPanelButtonTemplate")
	statsBtn:SetWidth(54)
	statsBtn:SetHeight(20)
	statsBtn:SetPoint("LEFT", clearSearchBtn, "RIGHT", 6, 0)
	statsBtn:SetText("Stats")
	SkinButton(statsBtn)
	statsBtn:SetScript("OnClick", function() TradeChat:PrintStats() end)

	-- Export CSV button
	local exportBtn = CreateFrame("Button", "TradeChatExportBtn", mainFrame, "UIPanelButtonTemplate")
	exportBtn:SetWidth(64)
	exportBtn:SetHeight(20)
	exportBtn:SetPoint("LEFT", statsBtn, "RIGHT", 6, 0)
	exportBtn:SetText("Export")
	SkinButton(exportBtn)
	exportBtn:SetScript("OnClick", function() TradeChat:ExportHistory("csv") end)

	-- Column headers
	local hdrY = -60
	local hTime = mainFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	hTime:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 14, hdrY)
	hTime:SetText("Date / Time")

	local hPartner = mainFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	hPartner:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 104, hdrY)
	hPartner:SetText("Partner")

	local hGold = mainFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	hGold:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 204, hdrY)
	hGold:SetText("Gold")

	local hItems = mainFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	hItems:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 314, hdrY)
	hItems:SetText("Items / Enchants")

	-- List container
	local listBox = CreateFrame("Frame", "TradeChatListBox", mainFrame)
	listBox:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 10, -76)
	listBox:SetPoint("BOTTOMRIGHT", mainFrame, "BOTTOMRIGHT", -32, 30)
	ApplyBackdrop(listBox, true)

	-- ScrollFrame
	scrollFrame = CreateFrame("ScrollFrame", "TradeChatScrollFrame", mainFrame, "FauxScrollFrameTemplate")
	scrollFrame:SetPoint("TOPLEFT", listBox, "TOPLEFT", 0, -2)
	scrollFrame:SetPoint("BOTTOMRIGHT", listBox, "BOTTOMRIGHT", 0, 2)
	scrollFrame:SetScript("OnVerticalScroll", function()
		FauxScrollFrame_OnVerticalScroll(ROW_HEIGHT, UpdateScrollList)
	end)

	-- Rows
	for i = 1, NUM_ROWS do
		local row = CreateFrame("Button", "TradeChatRow" .. i, listBox)
		row:SetHeight(ROW_HEIGHT)
		row:SetPoint("TOPLEFT", listBox, "TOPLEFT", 4, -((i - 1) * ROW_HEIGHT) - 2)
		row:SetPoint("TOPRIGHT", listBox, "TOPRIGHT", -4, -((i - 1) * ROW_HEIGHT) - 2)
		row:RegisterForClicks("LeftButtonUp", "RightButtonUp")

		local hl = row:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints(row)
		hl:SetTexture(1, 1, 1, 0.12)

		row.timeText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.timeText:SetWidth(86)
		row.timeText:SetPoint("LEFT", row, "LEFT", 2, 0)
		row.timeText:SetJustifyH("LEFT")

		row.partnerText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.partnerText:SetWidth(96)
		row.partnerText:SetPoint("LEFT", row.timeText, "RIGHT", 4, 0)
		row.partnerText:SetJustifyH("LEFT")

		row.goldText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.goldText:SetWidth(106)
		row.goldText:SetPoint("LEFT", row.partnerText, "RIGHT", 4, 0)
		row.goldText:SetJustifyH("LEFT")

		row.itemText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.itemText:SetPoint("LEFT", row.goldText, "RIGHT", 4, 0)
		row.itemText:SetPoint("RIGHT", row, "RIGHT", -4, 0)
		row.itemText:SetJustifyH("LEFT")

		row:SetScript("OnEnter", function() ShowRowTooltip(this) end)
		row:SetScript("OnLeave", function() GameTooltip:Hide() end)
		row:SetScript("OnClick", function()
			if not this.tcRecord then
				return
			end
			if arg1 == "RightButton" then
				TradeChat:WhisperReceipt(this.tcRecord.idx)
			elseif IsShiftKeyDown() and ChatFrameEditBox and ChatFrameEditBox:IsVisible() then
				ChatFrameEditBox:Insert(TradeChat:FormatEntryLine(this.tcRecord.entry, true, true))
			end
		end)

		rows[i] = row
	end

	-- Footer
	footerText = mainFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	footerText:SetPoint("BOTTOMLEFT", mainFrame, "BOTTOMLEFT", 12, 10)
	footerText:SetJustifyH("LEFT")

	mainFrame:SetScript("OnShow", function()
		BuildFilteredList()
		UpdateScrollList()
	end)

	return mainFrame
end

function TradeChat:RefreshUI()
	if mainFrame and mainFrame:IsVisible() then
		BuildFilteredList()
		UpdateScrollList()
	end
end

function TradeChat:ToggleUI()
	local f = CreateUI()
	if f:IsVisible() then
		f:Hide()
	else
		f:Show()
	end
end
