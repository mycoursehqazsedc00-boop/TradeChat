-- TradeChat: Logs completed trades (gold, items, enchants) to chat with
-- searchable history, recent-trade reminders, anti-scam alerts, and optional
-- client-mod enhancements (ClassicAPI, Nampower, SuperWoW, UnitXP SP3).
-- Strict Lua 5.0 / WoW 1.12.1 compatible.

TradeChat = {}

local ADDON_NAME = "TradeChat"
local ADDON_VERSION = "1.0.0"
local PREFIX = "|cff33ccff[TradeChat]|r "
local WARN_PREFIX = "|cffff3333[TradeChat WARNING]|r "
local TRACE_PREFIX = "|cffaaaaaa[TradeChat Trace]|r "

-- Localize Lua 5.0 / WoW API globals for performance
local floor = math.floor
local mod = math.mod
local tonumber = tonumber
local tostring = tostring
local type = type
local pairs = pairs
local ipairs = ipairs
local pcall = pcall
local tinsert = table.insert
local tremove = table.remove
local getn = table.getn
local tconcat = table.concat
local strfind = string.find
local strlower = string.lower
local strsub = string.sub
local strgsub = string.gsub
local strlen = string.len
local format = string.format
local date = date
local time = time
local GetTime = GetTime
local UnitName = UnitName
local UnitClass = UnitClass
local UnitExists = UnitExists
local UnitIsPlayer = UnitIsPlayer
local GetPlayerTradeMoney = GetPlayerTradeMoney
local GetTargetTradeMoney = GetTargetTradeMoney
local GetTradePlayerItemInfo = GetTradePlayerItemInfo
local GetTradePlayerItemLink = GetTradePlayerItemLink
local GetTradeTargetItemInfo = GetTradeTargetItemInfo
local GetTradeTargetItemLink = GetTradeTargetItemLink
local GetRealZoneText = GetRealZoneText
local PlaySound = PlaySound
local SendChatMessage = SendChatMessage

-- Default SavedVariables
local DEFAULTS = {
	chatFrame = 1,
	logItems = true,
	logZeroTrades = true,
	logCancelled = false,
	recentReminder = true,
	recentWindowMinutes = 30,
	scamAlert = true,
	unitxpNotify = true,
	unitxpCooldown = 5,
	maxHistory = 100,
	trace = false,
	history = {},
}

-- Detected client mods (populated at PLAYER_LOGIN)
TradeChat.mods = {
	classicapi = false,
	nampower = false,
	superwow = false,
	unitxp = false,
}

-- Session statistics
TradeChat.session = {
	count = 0,
	recvMoney = 0,
	sentMoney = 0,
}

-- Active trade snapshot state
local state = {
	active = false,
	windowOpen = false,
	completed = false,
	closedAt = 0,
	partner = nil,
	partnerClass = nil,
	playerMoney = 0,
	targetMoney = 0,
	playerItems = {},
	targetItems = {},
	playerEnchant = nil,
	targetEnchant = nil,
	playerAccepted = false,
	targetAccepted = false,
	lastTargetMoney = 0,
	lastTargetItems = {},
}

local lastNotifyTime = 0

-- Known trade failure error strings (built lazily at PLAYER_LOGIN)
local TRADE_ERROR_MESSAGES = {}

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

local function GetDB()
	if type(TradeChatDB) ~= "table" then
		TradeChatDB = {}
	end
	for k, v in pairs(DEFAULTS) do
		if TradeChatDB[k] == nil then
			if type(v) == "table" then
				TradeChatDB[k] = {}
			else
				TradeChatDB[k] = v
			end
		end
	end
	if type(TradeChatDB.history) ~= "table" then
		TradeChatDB.history = {}
	end
	return TradeChatDB
end

function TradeChat:GetOutputFrame()
	local db = GetDB()
	local idx = tonumber(db.chatFrame) or 1
	local f = getglobal("ChatFrame" .. tostring(idx))
	if f and f.AddMessage then
		return f
	end
	return DEFAULT_CHAT_FRAME
end

function TradeChat:Print(msg, useOutputFrame)
	local f = useOutputFrame and self:GetOutputFrame() or DEFAULT_CHAT_FRAME
	if f and f.AddMessage then
		f:AddMessage(PREFIX .. tostring(msg))
	end
end

function TradeChat:Warn(msg)
	local f = self:GetOutputFrame()
	if f and f.AddMessage then
		f:AddMessage(WARN_PREFIX .. tostring(msg))
	end
end

function TradeChat:Trace(msg)
	local db = GetDB()
	if not db.trace then
		return
	end
	if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
		DEFAULT_CHAT_FRAME:AddMessage(TRACE_PREFIX .. tostring(msg))
	end
end

function TradeChat:FormatMoney(copper, colored)
	local c = tonumber(copper) or 0
	local neg = false
	if c < 0 then
		neg = true
		c = -c
	end
	local gold = floor(c / 10000)
	local rem = c - (gold * 10000)
	local silver = floor(rem / 100)
	local cop = rem - (silver * 100)

	local parts = {}
	if gold > 0 then
		if colored then
			tinsert(parts, "|cffffd700" .. gold .. "g|r")
		else
			tinsert(parts, gold .. "g")
		end
	end
	if silver > 0 or (gold > 0 and cop > 0) then
		if colored then
			tinsert(parts, "|cffc7c7cf" .. silver .. "s|r")
		else
			tinsert(parts, silver .. "s")
		end
	end
	if cop > 0 or getn(parts) == 0 then
		if colored then
			tinsert(parts, "|cffeda55f" .. cop .. "c|r")
		else
			tinsert(parts, cop .. "c")
		end
	end

	local out = tconcat(parts, " ")
	if neg then
		return "-" .. out
	end
	return out
end

function TradeChat:StripColors(text)
	if not text then
		return ""
	end
	local s = strgsub(tostring(text), "|c%x%x%x%x%x%x%x%x", "")
	s = strgsub(s, "|r", "")
	s = strgsub(s, "|H[^|]+|h", "")
	s = strgsub(s, "|h", "")
	return s
end

function TradeChat:ColorPartner(name, classToken)
	local display = name or "Unknown"
	if classToken and RAID_CLASS_COLORS and RAID_CLASS_COLORS[classToken] then
		local c = RAID_CLASS_COLORS[classToken]
		local hex = format("%02x%02x%02x", floor(c.r * 255), floor(c.g * 255), floor(c.b * 255))
		return "|cff" .. hex .. display .. "|r"
	end
	return "|cffffffff" .. display .. "|r"
end

function TradeChat:ResolvePlayerClass(name, unitToken)
	if unitToken and UnitExists(unitToken) and UnitIsPlayer(unitToken) then
		local _, cls = UnitClass(unitToken)
		if cls then
			return cls
		end
	end
	if name then
		if UnitExists("target") and UnitIsPlayer("target") and UnitName("target") == name then
			local _, cls = UnitClass("target")
			if cls then
				return cls
			end
		end
		if UnitExists("mouseover") and UnitIsPlayer("mouseover") and UnitName("mouseover") == name then
			local _, cls = UnitClass("mouseover")
			if cls then
				return cls
			end
		end
		if self.mods.classicapi and C_PlayerCache and type(C_PlayerCache.GetPlayerInfoByName) == "function" then
			local ok, _, cls = pcall(C_PlayerCache.GetPlayerInfoByName, name)
			if ok and cls then
				return cls
			end
		end
	end
	return nil
end

function TradeChat:FormatAge(seconds)
	local s = tonumber(seconds) or 0
	if s < 60 then
		return floor(s) .. "s ago"
	elseif s < 3600 then
		return floor(s / 60) .. "m ago"
	elseif s < 86400 then
		local h = floor(s / 3600)
		local m = floor(mod(s, 3600) / 60)
		if m > 0 then
			return h .. "h " .. m .. "m ago"
		end
		return h .. "h ago"
	else
		return floor(s / 86400) .. "d ago"
	end
end

local function MergeItems(rawSlots)
	local merged = {}
	local indexByKey = {}
	for i = 1, 6 do
		local slot = rawSlots[i]
		if slot and slot.name then
			local key = slot.link or slot.name
			local existingIdx = indexByKey[key]
			if existingIdx then
				merged[existingIdx].qty = merged[existingIdx].qty + (slot.qty or 1)
			else
				tinsert(merged, {
					name = slot.name,
					link = slot.link or slot.name,
					qty = slot.qty or 1,
				})
				indexByKey[key] = getn(merged)
			end
		end
	end
	return merged
end

function TradeChat:FormatItemList(items, plain)
	if not items or getn(items) == 0 then
		return nil
	end
	local parts = {}
	local n = getn(items)
	for i = 1, n do
		local it = items[i]
		local label = plain and (it.name or self:StripColors(it.link)) or (it.link or it.name or "?")
		if (it.qty or 1) > 1 then
			label = label .. "x" .. tostring(it.qty)
		end
		tinsert(parts, label)
	end
	return tconcat(parts, ", ")
end

function TradeChat:FormatEntryLine(entry, includeTime, plain)
	if not entry then
		return ""
	end
	local parts = {}
	local recvM = tonumber(entry.recvMoney) or 0
	local sentM = tonumber(entry.sentMoney) or 0

	-- Received side
	local recvParts = {}
	if recvM > 0 then
		local mStr = self:FormatMoney(recvM, not plain)
		tinsert(recvParts, plain and ("+" .. mStr) or ("|cff33ff66+" .. mStr .. "|r"))
	end
	local recvItemStr = self:FormatItemList(entry.recvItems, plain)
	if recvItemStr then
		tinsert(recvParts, recvItemStr)
	end
	if getn(recvParts) > 0 then
		tinsert(parts, "Received " .. tconcat(recvParts, ", "))
	end

	-- Sent side
	local sentParts = {}
	if sentM > 0 then
		local mStr = self:FormatMoney(sentM, not plain)
		tinsert(sentParts, plain and ("-" .. mStr) or ("|cffff6666-" .. mStr .. "|r"))
	end
	local sentItemStr = self:FormatItemList(entry.sentItems, plain)
	if sentItemStr then
		tinsert(sentParts, sentItemStr)
	end
	if getn(sentParts) > 0 then
		tinsert(parts, "Gave " .. tconcat(sentParts, ", "))
	end

	-- Enchants (Slot 7 - Will not be traded)
	if entry.enchantGiven then
		local itemLabel = plain and self:StripColors(entry.enchantGiven.item) or entry.enchantGiven.item
		local enc = entry.enchantGiven.enchant or "Enchant"
		tinsert(parts, "Enchanted " .. itemLabel .. " (" .. enc .. ")")
	end
	if entry.enchantRecv then
		local itemLabel = plain and self:StripColors(entry.enchantRecv.item) or entry.enchantRecv.item
		local enc = entry.enchantRecv.enchant or "Enchant"
		tinsert(parts, "Got enchant on " .. itemLabel .. " (" .. enc .. ")")
	end

	if getn(parts) == 0 then
		tinsert(parts, "0c (no items)")
	end

	local partnerStr = plain and (entry.partner or "Unknown") or self:ColorPartner(entry.partner, entry.class)
	local body = partnerStr .. ": " .. tconcat(parts, " | ")
	if includeTime and entry.dateStr then
		local timePart = strsub(entry.dateStr, 12, 16)
		if plain then
			return "[" .. timePart .. "] " .. body
		end
		return "|cff999999[" .. timePart .. "]|r " .. body
	end
	return body
end

-- ---------------------------------------------------------------------------
-- Client Mod Detection & Error Table
-- ---------------------------------------------------------------------------

function TradeChat:DetectMods()
	self.mods.classicapi = (CLASSIC_API_VERSION ~= nil)
	self.mods.nampower = (type(GetNampowerVersion) == "function")
	self.mods.superwow = (SUPERWOW_VERSION ~= nil)
	local okXP = pcall(UnitXP, "nop", "nop")
	self.mods.unitxp = (okXP == true)

	-- Populate known trade error messages
	local errGlobals = {
		"ERR_TRADE_BAG_FULL",
		"ERR_TRADE_TARGET_BAG_FULL",
		"ERR_TRADE_MAX_COUNT_EXCEEDED",
		"ERR_TRADE_TARGET_MAX_COUNT_EXCEEDED",
		"ERR_TRADE_GROUND_ITEM",
		"ERR_TRADE_BOUND_ITEM",
		"ERR_TRADE_QUEST_ITEM",
		"ERR_TRADE_TEMP_ENCHANT_BOUND",
		"ERR_TRADE_EQUIPPED_BAG",
	}
	for i = 1, getn(errGlobals) do
		local val = getglobal(errGlobals[i])
		if type(val) == "string" and val ~= "" then
			TRADE_ERROR_MESSAGES[val] = true
		end
	end
end

-- ---------------------------------------------------------------------------
-- Trade State Machine
-- ---------------------------------------------------------------------------

local function ResetState()
	state.active = false
	state.windowOpen = false
	state.completed = false
	state.closedAt = 0
	state.partner = nil
	state.partnerClass = nil
	state.playerMoney = 0
	state.targetMoney = 0
	state.playerItems = {}
	state.targetItems = {}
	state.playerEnchant = nil
	state.targetEnchant = nil
	state.playerAccepted = false
	state.targetAccepted = false
	state.lastTargetMoney = 0
	state.lastTargetItems = {}
end

local function CheckScamChanges(newTargetMoney, newTargetItems)
	local db = GetDB()
	if not db.scamAlert or not state.windowOpen then
		return
	end
	local partnerStr = TradeChat:ColorPartner(state.partner, state.partnerClass)
	local warned = false

	-- 1. Target lowered gold after entering a positive amount
	if state.lastTargetMoney > 0 and newTargetMoney < state.lastTargetMoney then
		TradeChat:Warn(
			partnerStr .. " lowered gold from " ..
			TradeChat:FormatMoney(state.lastTargetMoney, true) .. " to " ..
			TradeChat:FormatMoney(newTargetMoney, true) .. "!"
		)
		warned = true
	end

	-- 2. Target removed, swapped, or reduced an item
	for i = 1, 6 do
		local prev = state.lastTargetItems[i]
		local curr = newTargetItems[i]
		if prev and prev.name then
			local prevLabel = (prev.link or prev.name) .. ((prev.qty or 1) > 1 and ("x" .. prev.qty) or "")
			if not curr or not curr.name then
				TradeChat:Warn(partnerStr .. " removed " .. prevLabel .. "!")
				warned = true
			elseif curr.name ~= prev.name then
				local currLabel = (curr.link or curr.name) .. ((curr.qty or 1) > 1 and ("x" .. curr.qty) or "")
				TradeChat:Warn(partnerStr .. " swapped " .. prevLabel .. " for " .. currLabel .. "!")
				warned = true
			elseif (curr.qty or 1) < (prev.qty or 1) then
				TradeChat:Warn(
					partnerStr .. " reduced " .. (curr.link or curr.name) ..
					" from x" .. tostring(prev.qty) .. " to x" .. tostring(curr.qty) .. "!"
				)
				warned = true
			end
		end
	end

	if warned then
		PlaySound("RaidWarning")
	end
end

local function SnapshotTrade(checkScam)
	if not state.windowOpen then
		return
	end

	if not state.partner then
		local name = UnitName("NPC")
		if (not name or name == "") and TradeFrameRecipientNameText and TradeFrameRecipientNameText.GetText then
			name = TradeFrameRecipientNameText:GetText()
		end
		if name and name ~= "" then
			state.partner = name
			state.partnerClass = TradeChat:ResolvePlayerClass(name, "NPC")
		end
	end

	local pMoney = tonumber(GetPlayerTradeMoney()) or 0
	local tMoney = tonumber(GetTargetTradeMoney()) or 0

	local newPlayerItems = {}
	local newTargetItems = {}

	for i = 1, 6 do
		local pName, _, pQty = GetTradePlayerItemInfo(i)
		if pName then
			newPlayerItems[i] = {
				name = pName,
				link = GetTradePlayerItemLink(i) or pName,
				qty = tonumber(pQty) or 1,
			}
		end

		local tName, _, tQty = GetTradeTargetItemInfo(i)
		if tName then
			newTargetItems[i] = {
				name = tName,
				link = GetTradeTargetItemLink(i) or tName,
				qty = tonumber(tQty) or 1,
			}
		end
	end

	-- Slot 7: "Will not be traded" (Enchant / Lockpick / Gem apply)
	local pEncItemName, _, _, _, pEnchant = GetTradePlayerItemInfo(7)
	if pEncItemName and pEnchant and pEnchant ~= "" then
		state.playerEnchant = {
			item = GetTradePlayerItemLink(7) or pEncItemName,
			enchant = pEnchant,
		}
	else
		state.playerEnchant = nil
	end

	local tEncItemName, _, _, _, _, tEnchant = GetTradeTargetItemInfo(7)
	if tEncItemName and tEnchant and tEnchant ~= "" then
		state.targetEnchant = {
			item = GetTradeTargetItemLink(7) or tEncItemName,
			enchant = tEnchant,
		}
	else
		state.targetEnchant = nil
	end

	if checkScam then
		CheckScamChanges(tMoney, newTargetItems)
	end

	state.playerMoney = pMoney
	state.targetMoney = tMoney
	state.playerItems = newPlayerItems
	state.targetItems = newTargetItems
	state.lastTargetMoney = tMoney
	state.lastTargetItems = newTargetItems
end

local function CheckRecentTradeReminder(partnerName)
	local db = GetDB()
	if not db.recentReminder or not partnerName or partnerName == "" then
		return
	end
	local windowSec = (tonumber(db.recentWindowMinutes) or 30) * 60
	if windowSec <= 0 then
		return
	end
	local now = time()
	local hist = db.history
	local targetLower = strlower(partnerName)

	for i = getn(hist), 1, -1 do
		local entry = hist[i]
		if entry and entry.partner and strlower(entry.partner) == targetLower then
			local age = now - (tonumber(entry.ts) or 0)
			if age >= 0 and age <= windowSec then
				TradeChat:Print(
					"Recent (" .. TradeChat:FormatAge(age) .. ") — " ..
					TradeChat:FormatEntryLine(entry, false, false),
					true
				)
			end
			return
		end
	end
end

local function CommitCompletedTrade()
	if not state.active or state.completed then
		return
	end
	-- Guard against stale closed state (> 5s after TRADE_CLOSED)
	if not state.windowOpen and (GetTime() - (state.closedAt or 0)) > 5 then
		TradeChat:Trace("Ignored ERR_TRADE_COMPLETE: snapshot expired.")
		ResetState()
		return
	end

	state.completed = true
	local db = GetDB()

	local recvItems = MergeItems(state.targetItems)
	local sentItems = MergeItems(state.playerItems)

	local entry = {
		ts = time(),
		dateStr = date("%Y-%m-%d %H:%M:%S"),
		partner = state.partner or "Unknown",
		class = state.partnerClass,
		recvMoney = state.targetMoney or 0,
		sentMoney = state.playerMoney or 0,
		recvItems = recvItems,
		sentItems = sentItems,
		enchantGiven = state.targetEnchant,
		enchantRecv = state.playerEnchant,
		zone = GetRealZoneText() or "",
	}

	-- Update session stats
	TradeChat.session.count = TradeChat.session.count + 1
	TradeChat.session.recvMoney = TradeChat.session.recvMoney + entry.recvMoney
	TradeChat.session.sentMoney = TradeChat.session.sentMoney + entry.sentMoney

	-- Save to persistent history
	local hist = db.history
	tinsert(hist, entry)
	local maxH = tonumber(db.maxHistory) or 100
	while getn(hist) > maxH do
		tremove(hist, 1)
	end

	-- Decide whether to print to chat
	local hasMoney = (entry.recvMoney > 0 or entry.sentMoney > 0)
	local hasItems = (getn(recvItems) > 0 or getn(sentItems) > 0 or entry.enchantGiven ~= nil or entry.enchantRecv ~= nil)
	if hasMoney or (db.logItems and hasItems) or db.logZeroTrades then
		-- If logItems is off, build a money-only view for chat output
		local displayEntry = entry
		if not db.logItems then
			displayEntry = {
				ts = entry.ts,
				dateStr = entry.dateStr,
				partner = entry.partner,
				class = entry.class,
				recvMoney = entry.recvMoney,
				sentMoney = entry.sentMoney,
			}
		end
		TradeChat:Print(TradeChat:FormatEntryLine(displayEntry, false, false), true)
	end

	TradeChat:Trace("Committed trade #" .. getn(hist) .. " with " .. entry.partner)
	ResetState()

	if TradeChat.RefreshUI then
		TradeChat:RefreshUI()
	end
end

-- ---------------------------------------------------------------------------
-- Whisper Receipt & File Export
-- ---------------------------------------------------------------------------

function TradeChat:WhisperReceipt(index)
	local db = GetDB()
	local hist = db.history
	local total = getn(hist)
	if total == 0 then
		self:Print("No trade history available.")
		return
	end
	local idx = tonumber(index) or total
	if idx < 1 or idx > total then
		self:Print("Invalid trade index (1.." .. total .. ").")
		return
	end
	local entry = hist[idx]
	if not entry or not entry.partner or entry.partner == "Unknown" then
		self:Print("Cannot whisper: unknown trade partner.")
		return
	end

	local summary = self:FormatEntryLine(entry, false, true)
	-- Remove leading "Partner: " from summary so whisper reads naturally
	local _, colonEnd = strfind(summary, ": ", 1, true)
	if colonEnd then
		summary = strsub(summary, colonEnd + 1)
	end
	local msg = "[Trade Receipt] " .. summary
	if strlen(msg) > 250 then
		msg = strsub(msg, 1, 247) .. "..."
	end
	SendChatMessage(msg, "WHISPER", nil, entry.partner)
	self:Print("Sent receipt to " .. self:ColorPartner(entry.partner, entry.class) .. ".")
end

local function CsvEscape(s)
	local str = tostring(s or "")
	if strfind(str, ",", 1, true) or strfind(str, '"', 1, true) or strfind(str, "\n", 1, true) then
		str = '"' .. strgsub(str, '"', '""') .. '"'
	end
	return str
end

function TradeChat:ExportHistory(fmt)
	local db = GetDB()
	local hist = db.history
	if getn(hist) == 0 then
		self:Print("No trade history to export.")
		return
	end

	local mode = strlower(fmt or "txt")
	if mode ~= "csv" then
		mode = "txt"
	end

	local lines = {}
	if mode == "csv" then
		tinsert(lines, "Date,Partner,Class,ReceivedCopper,SentCopper,ReceivedItems,SentItems,EnchantGiven,EnchantReceived,Zone")
		for i = 1, getn(hist) do
			local e = hist[i]
			local encG = e.enchantGiven and (self:StripColors(e.enchantGiven.item) .. " (" .. (e.enchantGiven.enchant or "") .. ")") or ""
			local encR = e.enchantRecv and (self:StripColors(e.enchantRecv.item) .. " (" .. (e.enchantRecv.enchant or "") .. ")") or ""
			tinsert(lines, tconcat({
				CsvEscape(e.dateStr or ""),
				CsvEscape(e.partner or ""),
				CsvEscape(e.class or ""),
				tostring(e.recvMoney or 0),
				tostring(e.sentMoney or 0),
				CsvEscape(self:FormatItemList(e.recvItems, true) or ""),
				CsvEscape(self:FormatItemList(e.sentItems, true) or ""),
				CsvEscape(encG),
				CsvEscape(encR),
				CsvEscape(e.zone or ""),
			}, ","))
		end
	else
		for i = 1, getn(hist) do
			local e = hist[i]
			local line = format("[%s] %s", e.dateStr or "?", self:FormatEntryLine(e, false, true))
			tinsert(lines, line)
		end
	end

	local content = tconcat(lines, "\n") .. "\n"

	if self.mods.nampower and type(WriteCustomFile) == "function" then
		local filename = "TradeChat_Export." .. mode
		local ok, err = pcall(WriteCustomFile, filename, content)
		if ok then
			self:Print("Exported " .. getn(hist) .. " trades to CustomData/" .. filename .. " (Nampower).")
		else
			self:Print("Nampower export failed: " .. tostring(err))
		end
		return
	end

	if self.mods.superwow and type(ExportFile) == "function" then
		local filename = (mode == "csv") and "TradeChat_Export_csv" or "TradeChat_Export"
		local ok, err = pcall(ExportFile, filename, content)
		if ok then
			self:Print("Exported " .. getn(hist) .. " trades to imports/" .. filename .. ".txt (SuperWoW).")
		else
			self:Print("SuperWoW export failed: " .. tostring(err))
		end
		return
	end

	self:Print("File export requires Nampower (WriteCustomFile) or SuperWoW (ExportFile).")
end

-- ---------------------------------------------------------------------------
-- Stats & Search
-- ---------------------------------------------------------------------------

function TradeChat:GetAllTimeStats()
	local db = GetDB()
	local hist = db.history
	local recv = 0
	local sent = 0
	for i = 1, getn(hist) do
		recv = recv + (tonumber(hist[i].recvMoney) or 0)
		sent = sent + (tonumber(hist[i].sentMoney) or 0)
	end
	return getn(hist), recv, sent
end

function TradeChat:PrintStats()
	local s = self.session
	local sNet = s.recvMoney - s.sentMoney
	self:Print(
		"Session (" .. s.count .. " trades): " ..
		"Recv " .. self:FormatMoney(s.recvMoney, true) .. " | " ..
		"Gave " .. self:FormatMoney(s.sentMoney, true) .. " | " ..
		"Net " .. (sNet >= 0 and "|cff33ff66+" or "|cffff6666") .. self:FormatMoney(sNet, true) .. "|r"
	)

	local totalCount, totalRecv, totalSent = self:GetAllTimeStats()
	local tNet = totalRecv - totalSent
	self:Print(
		"Saved (" .. totalCount .. " trades): " ..
		"Recv " .. self:FormatMoney(totalRecv, true) .. " | " ..
		"Gave " .. self:FormatMoney(totalSent, true) .. " | " ..
		"Net " .. (tNet >= 0 and "|cff33ff66+" or "|cffff6666") .. self:FormatMoney(tNet, true) .. "|r"
	)
end

function TradeChat:PrintLast(count)
	local db = GetDB()
	local hist = db.history
	local total = getn(hist)
	if total == 0 then
		self:Print("No trade history yet.")
		return
	end
	local n = tonumber(count) or 5
	if n < 1 then n = 1 end
	if n > total then n = total end
	local startIdx = total - n + 1
	self:Print("Last " .. n .. " of " .. total .. " trades:")
	for i = startIdx, total do
		DEFAULT_CHAT_FRAME:AddMessage("  |cffaaaaaa#" .. i .. "|r " .. self:FormatEntryLine(hist[i], true, false))
	end
end

function TradeChat:EntryMatchesQuery(entry, queryLower)
	if not queryLower or queryLower == "" then
		return true
	end
	if entry.partner and strfind(strlower(entry.partner), queryLower, 1, true) then
		return true
	end
	if entry.zone and strfind(strlower(entry.zone), queryLower, 1, true) then
		return true
	end
	if entry.recvItems then
		for i = 1, getn(entry.recvItems) do
			if entry.recvItems[i].name and strfind(strlower(entry.recvItems[i].name), queryLower, 1, true) then
				return true
			end
		end
	end
	if entry.sentItems then
		for i = 1, getn(entry.sentItems) do
			if entry.sentItems[i].name and strfind(strlower(entry.sentItems[i].name), queryLower, 1, true) then
				return true
			end
		end
	end
	if entry.enchantGiven then
		if entry.enchantGiven.enchant and strfind(strlower(entry.enchantGiven.enchant), queryLower, 1, true) then
			return true
		end
		if entry.enchantGiven.item and strfind(strlower(self:StripColors(entry.enchantGiven.item)), queryLower, 1, true) then
			return true
		end
	end
	if entry.enchantRecv then
		if entry.enchantRecv.enchant and strfind(strlower(entry.enchantRecv.enchant), queryLower, 1, true) then
			return true
		end
		if entry.enchantRecv.item and strfind(strlower(self:StripColors(entry.enchantRecv.item)), queryLower, 1, true) then
			return true
		end
	end
	return false
end

function TradeChat:SearchHistory(query)
	local db = GetDB()
	local hist = db.history
	local q = strlower(query or "")
	if q == "" then
		self:Print("Usage: /tc find <player or item>")
		return
	end
	local matches = {}
	for i = getn(hist), 1, -1 do
		if self:EntryMatchesQuery(hist[i], q) then
			tinsert(matches, { idx = i, entry = hist[i] })
			if getn(matches) >= 10 then
				break
			end
		end
	end
	if getn(matches) == 0 then
		self:Print("No trades matching '" .. query .. "'.")
		return
	end
	self:Print("Found " .. getn(matches) .. " recent match(es) for '" .. query .. "':")
	for i = getn(matches), 1, -1 do
		local m = matches[i]
		DEFAULT_CHAT_FRAME:AddMessage("  |cffaaaaaa#" .. m.idx .. "|r " .. self:FormatEntryLine(m.entry, true, false))
	end
end

-- ---------------------------------------------------------------------------
-- Event Handling
-- ---------------------------------------------------------------------------

local eventFrame = CreateFrame("Frame", "TradeChatEventFrame")
eventFrame:RegisterEvent("PLAYER_LOGIN")
eventFrame:RegisterEvent("TRADE_REQUEST")
eventFrame:RegisterEvent("TRADE_SHOW")
eventFrame:RegisterEvent("TRADE_CLOSED")
eventFrame:RegisterEvent("PLAYER_TRADE_MONEY")
eventFrame:RegisterEvent("TRADE_MONEY_CHANGED")
eventFrame:RegisterEvent("TRADE_PLAYER_ITEM_CHANGED")
eventFrame:RegisterEvent("TRADE_TARGET_ITEM_CHANGED")
eventFrame:RegisterEvent("TRADE_UPDATE")
eventFrame:RegisterEvent("TRADE_ACCEPT_UPDATE")
eventFrame:RegisterEvent("UI_INFO_MESSAGE")
eventFrame:RegisterEvent("UI_ERROR_MESSAGE")

eventFrame:SetScript("OnEvent", function()
	if event == "PLAYER_LOGIN" then
		GetDB()
		TradeChat:DetectMods()
		TradeChat:Trace("Loaded v" .. ADDON_VERSION)
		return
	end

	if event == "TRADE_REQUEST" then
		local db = GetDB()
		TradeChat:Trace("TRADE_REQUEST from " .. tostring(arg1))
		if TradeChat.mods.unitxp and db.unitxpNotify then
			local now = GetTime()
			local cd = tonumber(db.unitxpCooldown) or 5
			if (now - lastNotifyTime) >= cd then
				pcall(UnitXP, "notify", "taskbarIcon")
				lastNotifyTime = now
				TradeChat:Trace("UnitXP taskbarIcon notified.")
			end
		end
		return
	end

	if event == "TRADE_SHOW" then
		ResetState()
		state.active = true
		state.windowOpen = true
		SnapshotTrade(false)
		TradeChat:Trace("TRADE_SHOW partner=" .. tostring(state.partner) .. " class=" .. tostring(state.partnerClass))
		CheckRecentTradeReminder(state.partner)
		return
	end

	if event == "PLAYER_TRADE_MONEY" or event == "TRADE_MONEY_CHANGED"
		or event == "TRADE_PLAYER_ITEM_CHANGED" or event == "TRADE_TARGET_ITEM_CHANGED"
		or event == "TRADE_UPDATE" then
		if state.windowOpen then
			SnapshotTrade(true)
		end
		return
	end

	if event == "TRADE_ACCEPT_UPDATE" then
		if state.windowOpen then
			SnapshotTrade(false)
			state.playerAccepted = (arg1 == 1)
			state.targetAccepted = (arg2 == 1)
			TradeChat:Trace("TRADE_ACCEPT_UPDATE p=" .. tostring(arg1) .. " t=" .. tostring(arg2))
		end
		return
	end

	if event == "TRADE_CLOSED" then
		if state.windowOpen then
			-- Keep snapshot briefly so ERR_TRADE_COMPLETE arriving right after TRADE_CLOSED still commits
			state.windowOpen = false
			state.closedAt = GetTime()
			TradeChat:Trace("TRADE_CLOSED (pending server confirmation)")
		end
		return
	end

	if event == "UI_INFO_MESSAGE" then
		local completeMsg = ERR_TRADE_COMPLETE or "Trade complete."
		local cancelMsg = ERR_TRADE_CANCELLED or "Trade cancelled."
		if arg1 == completeMsg then
			CommitCompletedTrade()
		elseif arg1 == cancelMsg then
			if state.active and not state.completed then
				local db = GetDB()
				if db.logCancelled and state.partner then
					TradeChat:Print("Trade with " .. TradeChat:ColorPartner(state.partner, state.partnerClass) .. " cancelled.", true)
				end
				TradeChat:Trace("Trade cancelled.")
				ResetState()
			end
		end
		return
	end

	if event == "UI_ERROR_MESSAGE" then
		if state.active and not state.completed and arg1 and TRADE_ERROR_MESSAGES[arg1] then
			local db = GetDB()
			if db.logCancelled and state.partner then
				TradeChat:Print(
					"Trade with " .. TradeChat:ColorPartner(state.partner, state.partnerClass) ..
					" failed: " .. tostring(arg1),
					true
				)
			end
			TradeChat:Trace("Trade failed: " .. tostring(arg1))
			ResetState()
		end
		return
	end
end)

-- ---------------------------------------------------------------------------
-- Slash Commands (/tc, /tradechat)
-- ---------------------------------------------------------------------------

local function SplitArgs(msg)
	local s = strgsub(msg or "", "^%s+", "")
	s = strgsub(s, "%s+$", "")
	if s == "" then
		return "", ""
	end
	local sp = strfind(s, "%s+")
	if not sp then
		return strlower(s), ""
	end
	local cmd = strlower(strsub(s, 1, sp - 1))
	local rest = strgsub(strsub(s, sp + 1), "^%s+", "")
	return cmd, rest
end

local function PrintHelp()
	TradeChat:Print("v" .. ADDON_VERSION .. " commands:")
	DEFAULT_CHAT_FRAME:AddMessage("  |cffffff00/tc|r or |cffffff00/tc ui|r - Toggle Trade History window")
	DEFAULT_CHAT_FRAME:AddMessage("  |cffffff00/tc last [N]|r - Show last N trades (default 5)")
	DEFAULT_CHAT_FRAME:AddMessage("  |cffffff00/tc find <text>|r - Search history by player, item, enchant, or zone")
	DEFAULT_CHAT_FRAME:AddMessage("  |cffffff00/tc stats|r - Show session & saved gold summary")
	DEFAULT_CHAT_FRAME:AddMessage("  |cffffff00/tc whisper [index]|r - Manually whisper receipt for last (or #index) trade")
	DEFAULT_CHAT_FRAME:AddMessage("  |cffffff00/tc export [txt|csv]|r - Export history to file (Nampower/SuperWoW)")
	DEFAULT_CHAT_FRAME:AddMessage("  |cffffff00/tc frame <1..7>|r - Route chat logs to ChatFrame1..7")
	DEFAULT_CHAT_FRAME:AddMessage("  |cffffff00/tc items|r | |cffffff00zero|r | |cffffff00scam|r | |cffffff00cancel|r | |cffffff00notify|r - Toggle options")
	DEFAULT_CHAT_FRAME:AddMessage("  |cffffff00/tc remind [min|on|off]|r - Configure recent-trade reminder window")
	DEFAULT_CHAT_FRAME:AddMessage("  |cffffff00/tc clear confirm|r - Wipe saved trade history")
	DEFAULT_CHAT_FRAME:AddMessage("  |cffffff00/tc mods|r | |cffffff00trace|r - Show detected DLL mods / toggle debug trace")
end

SLASH_TRADECHAT1 = "/tc"
SLASH_TRADECHAT2 = "/tradechat"
SlashCmdList["TRADECHAT"] = function(msg)
	local db = GetDB()
	local cmd, rest = SplitArgs(msg)

	if cmd == "" or cmd == "ui" then
		if TradeChat.ToggleUI then
			TradeChat:ToggleUI()
		else
			TradeChat:PrintLast(5)
		end
	elseif cmd == "last" then
		TradeChat:PrintLast(tonumber(rest) or 5)
	elseif cmd == "find" or cmd == "search" then
		TradeChat:SearchHistory(rest)
	elseif cmd == "stats" then
		TradeChat:PrintStats()
	elseif cmd == "whisper" or cmd == "w" then
		TradeChat:WhisperReceipt(tonumber(rest))
	elseif cmd == "export" then
		TradeChat:ExportHistory(rest)
	elseif cmd == "frame" then
		local n = tonumber(rest)
		if n and n >= 1 and n <= 7 and getglobal("ChatFrame" .. n) then
			db.chatFrame = n
			TradeChat:Print("Trade log output routed to ChatFrame" .. n .. ".")
		else
			TradeChat:Print("Current output frame: ChatFrame" .. tostring(db.chatFrame) .. ". Usage: /tc frame <1..7>")
		end
	elseif cmd == "items" then
		db.logItems = not db.logItems
		TradeChat:Print("Log traded items & enchants: " .. (db.logItems and "ON" or "OFF"))
	elseif cmd == "zero" then
		db.logZeroTrades = not db.logZeroTrades
		TradeChat:Print("Log 0g/empty trades: " .. (db.logZeroTrades and "ON" or "OFF"))
	elseif cmd == "scam" then
		db.scamAlert = not db.scamAlert
		TradeChat:Print("Anti-scam trade change alerts: " .. (db.scamAlert and "ON" or "OFF"))
	elseif cmd == "cancel" then
		db.logCancelled = not db.logCancelled
		TradeChat:Print("Log cancelled/failed trades: " .. (db.logCancelled and "ON" or "OFF"))
	elseif cmd == "notify" then
		db.unitxpNotify = not db.unitxpNotify
		TradeChat:Print("UnitXP SP3 taskbar notification on trade request: " .. (db.unitxpNotify and "ON" or "OFF"))
	elseif cmd == "remind" then
		local lowerRest = strlower(rest)
		if lowerRest == "off" then
			db.recentReminder = false
			TradeChat:Print("Recent-trade reminder: OFF")
		elseif lowerRest == "on" then
			db.recentReminder = true
			TradeChat:Print("Recent-trade reminder: ON (" .. tostring(db.recentWindowMinutes) .. "m window)")
		elseif tonumber(rest) and tonumber(rest) > 0 then
			db.recentReminder = true
			db.recentWindowMinutes = floor(tonumber(rest))
			TradeChat:Print("Recent-trade reminder: ON (" .. tostring(db.recentWindowMinutes) .. "m window)")
		else
			db.recentReminder = not db.recentReminder
			TradeChat:Print("Recent-trade reminder: " .. (db.recentReminder and ("ON (" .. tostring(db.recentWindowMinutes) .. "m)") or "OFF"))
		end
	elseif cmd == "clear" then
		if strlower(rest) == "confirm" then
			db.history = {}
			TradeChat:Print("Saved trade history cleared.")
			if TradeChat.RefreshUI then
				TradeChat:RefreshUI()
			end
		else
			TradeChat:Print("Type '/tc clear confirm' to erase all " .. getn(db.history) .. " saved trades.")
		end
	elseif cmd == "mods" then
		TradeChat:DetectMods()
		TradeChat:Print(
			"Detected mods: ClassicAPI=" .. (TradeChat.mods.classicapi and "YES" or "no") ..
			", Nampower=" .. (TradeChat.mods.nampower and "YES" or "no") ..
			", SuperWoW=" .. (TradeChat.mods.superwow and "YES" or "no") ..
			", UnitXP=" .. (TradeChat.mods.unitxp and "YES" or "no")
		)
	elseif cmd == "trace" then
		db.trace = not db.trace
		TradeChat:Print("Debug trace: " .. (db.trace and "ON" or "OFF"))
	else
		PrintHelp()
	end
end
