-- Chatterdeck: speak chat messages on a Steam Deck.
--
-- How it talks to the voice service: an addon can't open files, sockets or the
-- microphone, but it can take a screenshot. To send a command, the addon shows
-- a small strip of colored squares in the top-left corner and calls
-- Screenshot(). The service on the Deck watches the Screenshots folder, reads
-- the squares, deletes that screenshot and acts (start, stop, cancel, ping, run).
-- Screenshots without the strip (your own) are left alone.
--
-- The service answers by typing: it types the transcription into this addon's
-- text box through a virtual keyboard and types "~" at the end. Nothing is
-- sent to chat until you press Send.

local ADDON_NAME = ...

local CD = {}
_G.Chatterdeck = CD

-- Sized for fingers on the Deck's touchscreen.
local PANEL_WIDTH = 320
local ROW_HEIGHT = 34
local BUTTON_HEIGHT = 36
local SIGNAL_GAP = 1.3        -- seconds between screenshots (file names only have seconds)
local LISTEN_DELAY = 0.6      -- time the service needs to open the microphone
local MAX_LISTEN = 20         -- seconds; a chat line is 255 letters, about 20 s of talk
local ARM_TIMEOUT = 20        -- seconds the mic stays on in the menu without a pick
local REPLY_TIMEOUT = 25      -- seconds to wait for the transcription
local BLOCK_PX = 24           -- size of one signal square, in screen pixels

local COLORS = {
	key1   = { 1, 0, 1 },
	key2   = { 0, 1, 1 },
	start  = { 0, 1, 0 },
	stop   = { 1, 0, 0 },
	cancel = { 0, 0, 1 },
	ping   = { 1, 1, 0 },
	run    = { 1, 1, 1 },
	arm    = { 0, 0, 0 },
}

local function Print(msg)
	DEFAULT_CHAT_FRAME:AddMessage("|cff66ccffChatterdeck|r: " .. tostring(msg))
end

local function Try(fn, ...)
	if not fn then return nil end
	local ok, a, b, c, d = pcall(fn, ...)
	if ok then return a, b, c, d end
	return nil
end

-- Forever names have two parts, like "Bold Bear"; the game stores the second
-- part as a realm, so the full name arrives as "Bold-Bear".
local function DisplayName(name)
	if type(name) ~= "string" then return "?" end
	return (name:gsub("%-", " "))
end

------------------------------------------------------------------------------
-- Signals to the voice service
------------------------------------------------------------------------------

local Signal = { queue = {}, busy = false, last = -100 }

local marker = CreateFrame("Frame", nil, UIParent)
marker:SetIgnoreParentScale(true)
marker:SetScale(1)
marker:SetFrameStrata("TOOLTIP")
marker:SetFrameLevel(9000)
marker:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, 0)
marker:Hide()
marker.blocks = {}
for i = 1, 4 do
	local t = marker:CreateTexture(nil, "OVERLAY", nil, 7)
	t:SetColorTexture(1, 1, 1, 1)
	marker.blocks[i] = t
end

-- The fourth square's gray says how long ago you tapped (1/50 s steps, up to
-- about 5 s), so the service can start a recording from the moment of the tap
-- even though the screenshot reaches it a little later.
local DELAY_STEPS = 50

local function ShowMarker(cmd, tapped)
	local size = BLOCK_PX * PixelUtil.GetPixelToUIUnitFactor()
	marker:SetSize(size * 4, size)
	local delay = tapped and math.min(255, math.floor((GetTime() - tapped) * DELAY_STEPS + 0.5)) or 0
	local gray = delay / 255
	local colors = { COLORS.key1, COLORS.key2, COLORS[cmd], { gray, gray, gray } }
	for i, t in ipairs(marker.blocks) do
		t:ClearAllPoints()
		t:SetPoint("TOPLEFT", marker, "TOPLEFT", (i - 1) * size, 0)
		t:SetSize(size, size)
		local c = colors[i]
		t:SetColorTexture(c[1], c[2], c[3], 1)
	end
	marker:Show()
end

local driver = CreateFrame("Frame")

function Signal.Finish()
	if not Signal.busy then return end
	marker:Hide()
	Signal.busy = false
	-- The game prints "Screen captured" for every screenshot; hide it.
	if ActionStatus then
		ActionStatus:Hide()
		C_Timer.After(0, function() ActionStatus:Hide() end)
	end
	local done = Signal.onSent
	Signal.onSent = nil
	if done then done() end
	Signal.Pump()
end

function Signal.Pump()
	if Signal.busy or #Signal.queue == 0 then return end
	local wait = Signal.last + SIGNAL_GAP - GetTime()
	if wait > 0 then
		if not Signal.timerSet then
			Signal.timerSet = true
			C_Timer.After(wait, function()
				Signal.timerSet = false
				Signal.Pump()
			end)
		end
		return
	end
	local item = table.remove(Signal.queue, 1)
	Signal.busy = true
	Signal.onSent = item.onSent
	if item.cmd == "arm" or item.cmd == "start" then
		Signal.live = true     -- the service has the mic on until stop or cancel
	elseif item.cmd == "stop" or item.cmd == "cancel" then
		Signal.live = false
	end
	ShowMarker(item.cmd, item.tapped)
	local frames = 0
	driver:SetScript("OnUpdate", function()
		frames = frames + 1
		if frames < 2 then return end   -- let the strip be drawn first
		driver:SetScript("OnUpdate", nil)
		Signal.last = GetTime()
		local token = {}
		Signal.token = token
		Screenshot()
		C_Timer.After(3, function()
			if Signal.token == token then Signal.Finish() end
		end)
	end)
end

function Signal.Send(cmd, onSent, tapped)
	if cmd == "cancel" then
		-- An arm or start that hasn't gone out yet can simply be dropped; a
		-- cancel is only needed if the service already has the mic on.
		for i = #Signal.queue, 1, -1 do
			local queued = Signal.queue[i].cmd
			if queued == "arm" or queued == "start" then
				table.remove(Signal.queue, i)
			end
		end
		if not Signal.live then return end
	end
	table.insert(Signal.queue, { cmd = cmd, onSent = onSent, tapped = tapped })
	Signal.Pump()
end

------------------------------------------------------------------------------
-- Where a message goes
------------------------------------------------------------------------------

local function ChatColor(chatType)
	local info = ChatTypeInfo and ChatTypeInfo[chatType]
	if info and info.r then return info.r, info.g, info.b end
	return 1, 1, 1
end

local function ChannelTargets()
	local list = {}
	local function add(chatType, label)
		list[#list + 1] = { kind = "chat", chatType = chatType, label = label }
	end
	add("SAY", SAY or "Say")
	add("YELL", YELL or "Yell")
	if IsInGroup(LE_PARTY_CATEGORY_HOME) then add("PARTY", PARTY or "Party") end
	if IsInRaid(LE_PARTY_CATEGORY_HOME) then add("RAID", RAID or "Raid") end
	if IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then add("INSTANCE_CHAT", INSTANCE_CHAT or "Instance") end
	if IsInGuild() then add("GUILD", GUILD or "Guild") end
	local channels = { Try(GetChannelList) }
	if #channels == 0 and C_ChatInfo and C_ChatInfo.GetChannelList then
		channels = { Try(C_ChatInfo.GetChannelList) }
	end
	for i = 1, #channels, 3 do
		local id, name, disabled = channels[i], channels[i + 1], channels[i + 2]
		if type(id) == "number" and type(name) == "string" and not disabled then
			list[#list + 1] = {
				kind = "chat", chatType = "CHANNEL", channel = id,
				label = id .. ". " .. name,
			}
		end
	end
	return list
end

local function FriendTargets()
	local list = {}
	local n = Try(C_FriendList.GetNumFriends) or 0
	for i = 1, n do
		local info = Try(C_FriendList.GetFriendInfoByIndex, i)
		if info and info.connected and info.name then
			list[#list + 1] = {
				kind = "whisper", name = info.name, label = DisplayName(info.name),
				detail = info.area,
			}
		end
	end
	local bn = Try(BNGetNumFriends) or 0
	for i = 1, bn do
		local acc = Try(C_BattleNet.GetFriendAccountInfo, i)
		local game = acc and acc.gameAccountInfo
		if acc and game and game.isOnline then
			local label = acc.accountName or acc.battleTag or "?"
			local detail
			if game.characterName and game.characterName ~= "" then
				detail = DisplayName(game.characterName)
			elseif game.clientProgram == "BSAp" or game.clientProgram == "App" then
				detail = "Battle.net app"
			end
			list[#list + 1] = {
				kind = "bnet", id = acc.bnetAccountID, label = label, detail = detail,
			}
		end
	end
	table.sort(list, function(a, b) return tostring(a.label) < tostring(b.label) end)
	return list
end

local function AllyTargets()
	local RA = C_RecentAllies
	if not RA then return {}, "Recent allies aren't in this version of the game." end
	if Try(RA.IsSystemEnabled) == false then return {}, "Recent allies are turned off." end
	if not Try(RA.IsRecentAllyDataReady) then
		Try(RA.TryRequestRecentAlliesData)
		return {}, "Loading..."
	end
	local list = {}
	for _, ally in ipairs(Try(RA.GetRecentAllies) or {}) do
		local char, state = ally.characterData, ally.stateData
		if char and char.fullName then
			list[#list + 1] = {
				kind = "whisper", name = char.fullName, label = DisplayName(char.fullName),
				offline = not (state and state.isOnline),
				detail = state and state.currentLocation,
			}
		end
	end
	table.sort(list, function(a, b)
		if a.offline ~= b.offline then return not a.offline end
		return a.label < b.label
	end)
	if #list == 0 then return list, "No recent allies yet." end
	return list
end

local function TargetTitle(target)
	if target.kind == "chat" or target.kind == "test" then return target.label end
	return WHISPER and (WHISPER .. ": " .. target.label) or ("Whisper: " .. target.label)
end

-- A send the game refuses raises no Lua error: it only fires one of these
-- events, during the call. Without this the panel closed as if it had worked.
local sendBlocked = false
local blockWatch = CreateFrame("Frame")
blockWatch:RegisterEvent("ADDON_ACTION_BLOCKED")
blockWatch:RegisterEvent("ADDON_ACTION_FORBIDDEN")
blockWatch:SetScript("OnEvent", function(_, _, addon)
	if addon == ADDON_NAME then sendBlocked = true end
end)

local function SendTo(target, text)
	if C_RestrictedActions and Enum.AddOnRestrictionType and
		Try(C_RestrictedActions.IsAddOnRestrictionActive, Enum.AddOnRestrictionType.Chat) then
		return false, "The game blocks addon chat right now (boss fight or similar). Try again in a moment."
	end
	local send = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
	local ok, err
	sendBlocked = false
	if target.kind == "chat" then
		ok, err = pcall(send, text, target.chatType, nil, target.channel)
	elseif target.kind == "whisper" then
		ok, err = pcall(send, text, "WHISPER", nil, target.name)
	elseif target.kind == "bnet" then
		local bnSend = (C_BattleNet and C_BattleNet.SendWhisper) or BNSendWhisper
		ok, err = pcall(bnSend, target.id, text)
	end
	if not ok then return false, tostring(err) end
	if sendBlocked then return false, "The game blocked that. Tap Send." end
	return true
end

------------------------------------------------------------------------------
-- Microphone button by the chat box
------------------------------------------------------------------------------

local mic = CreateFrame("Button", "ChatterdeckButton", UIParent)
mic:SetSize(27, 26)
mic:SetHitRectInsets(-6, -4, -10, -4)  -- a bigger target for a finger
mic:SetFrameStrata("MEDIUM")
mic:SetFrameLevel(20)
mic:SetNormalAtlas("chatframe-button-up")
mic:SetPushedAtlas("chatframe-button-down")
mic:SetHighlightAtlas("chatframe-button-highlight")
mic.icon = mic:CreateTexture(nil, "OVERLAY")
mic.icon:SetSize(15, 15)
mic.icon:SetPoint("CENTER", -1, 0)
if C_Texture.GetAtlasInfo("voicechat-icon-mic") then
	mic.icon:SetAtlas("voicechat-icon-mic")
else
	mic.icon:SetTexture("Interface\\Common\\VoiceChat-Speaker")
end
mic:SetScript("OnMouseDown", function(self) self.icon:SetPoint("CENTER", -2, -2) end)
mic:SetScript("OnMouseUp", function(self) self.icon:SetPoint("CENTER", -1, 0) end)

local function PlaceMic()
	mic:ClearAllPoints()
	if ChatFrame1EditBox then
		mic:SetPoint("RIGHT", ChatFrame1EditBox, "LEFT", -2, 0)
	else
		mic:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 4, 4)
	end
end

------------------------------------------------------------------------------
-- The panel
------------------------------------------------------------------------------

local panel = CreateFrame("Frame", "ChatterdeckPanel", UIParent, "BackdropTemplate")
panel:SetWidth(PANEL_WIDTH)
-- Above the chat window: in the controller interface the active chat box sits
-- in the DIALOG layer and its text drew over the panel.
panel:SetFrameStrata("FULLSCREEN_DIALOG")
panel:SetClampedToScreen(true)
panel:EnableMouse(true)
panel:SetBackdrop({
	bgFile = "Interface\\Buttons\\WHITE8x8",
	edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
	edgeSize = 14,
	insets = { left = 3, right = 3, top = 3, bottom = 3 },
})
panel:SetBackdropColor(0.05, 0.05, 0.07, 1)
panel:SetBackdropBorderColor(0.85, 0.7, 0.35, 1)
panel:Hide()

panel.title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
panel.title:SetPoint("TOPLEFT", 14, -14)
panel.title:SetPoint("RIGHT", -30, 0)
panel.title:SetJustifyH("LEFT")

panel.close = CreateFrame("Button", nil, panel, "UIPanelCloseButton")
panel.close:SetPoint("TOPRIGHT", 0, 0)
panel.close:SetSize(40, 40)

local pages = {}
local function NewPage(name)
	local p = CreateFrame("Frame", nil, panel)
	p:SetPoint("TOPLEFT", 12, -44)
	p:SetPoint("TOPRIGHT", -12, -44)
	p:Hide()
	pages[name] = p
	return p
end

local function ShowPage(name, title, height)
	for key, p in pairs(pages) do p:SetShown(key == name) end
	panel.title:SetText(title)
	pages[name]:SetHeight(height)
	panel:SetHeight(height + 58)
	panel.page = name
end

local function NewButton(parent, text, width)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(width, BUTTON_HEIGHT)
	b:SetNormalFontObject(GameFontNormalLarge)
	b:SetHighlightFontObject(GameFontHighlightLarge)
	b:SetDisabledFontObject(GameFontDisableLarge)
	b:SetText(text)
	return b
end

---------------------------------------------------------------- choose page

local choose = NewPage("choose")
choose.buttons = {}
-- Shown until the voice service has answered once, for anyone who installed
-- the addon without it (from an addon site, or on a PC).
choose.setup = choose:CreateFontString(nil, "OVERLAY", "GameFontDisable")
choose.setup:SetPoint("BOTTOMLEFT", 2, 0)
choose.setup:SetPoint("BOTTOMRIGHT", -2, 0)
choose.setup:SetJustifyH("LEFT")
choose.setup:SetText("Needs the Chatterdeck voice service on your Steam Deck. "
	.. "Install it from |cffffffffgithub.com/yblock/Chatterdeck|r")

---------------------------------------------------------------- whisper page

local whisper = NewPage("whisper")
whisper.scroll = CreateFrame("ScrollFrame", nil, whisper, "UIPanelScrollFrameTemplate")
whisper.scroll:SetPoint("TOPLEFT", 0, 0)
whisper.scroll:SetPoint("BOTTOMRIGHT", -26, BUTTON_HEIGHT + 8)
whisper.content = CreateFrame("Frame", nil, whisper.scroll)
whisper.content:SetSize(PANEL_WIDTH - 50, 10)
whisper.scroll:SetScrollChild(whisper.content)
whisper.back = NewButton(whisper, BACK or "Back", 110)
whisper.back:SetPoint("BOTTOMLEFT", 0, 2)
whisper.rows, whisper.headers = {}, {}

---------------------------------------------------------------- talk page

local talk = NewPage("talk")
talk.status = talk:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
talk.status:SetPoint("TOPLEFT", 2, 0)
talk.status:SetPoint("RIGHT", -2, 0)
talk.status:SetJustifyH("LEFT")
talk.timer = talk:CreateFontString(nil, "OVERLAY", "GameFontDisableLarge")
talk.timer:SetPoint("TOPRIGHT", -2, 0)

talk.boxFrame = CreateFrame("Frame", nil, talk, "BackdropTemplate")
talk.boxFrame:SetPoint("TOPLEFT", 0, -26)
talk.boxFrame:SetPoint("RIGHT", 0, 0)
talk.boxFrame:SetHeight(92)
talk.boxFrame:SetBackdrop({
	bgFile = "Interface\\Buttons\\WHITE8x8",
	edgeFile = "Interface\\Buttons\\WHITE8x8",
	edgeSize = 1,
})
talk.boxFrame:SetBackdropColor(0, 0, 0, 0.6)
talk.boxFrame:SetBackdropBorderColor(0.4, 0.4, 0.45, 1)

local box = CreateFrame("EditBox", "ChatterdeckEditBox", talk.boxFrame)
box:SetMultiLine(true)
box:SetAutoFocus(false)
box:SetMaxLetters(255)
box:SetFontObject(ChatFontNormal)
box:SetPoint("TOPLEFT", 6, -5)
box:SetPoint("BOTTOMRIGHT", -6, 5)
box:SetTextInsets(0, 0, 0, 0)
talk.box = box
talk.boxFrame:EnableMouse(true)
talk.boxFrame:SetScript("OnMouseDown", function() box:SetFocus() end)

talk.left = NewButton(talk, "", 92)
talk.middle = NewButton(talk, "", 92)
talk.right = NewButton(talk, "", 92)
talk.left:SetPoint("BOTTOMLEFT", 0, 2)
talk.middle:SetPoint("BOTTOM", 0, 2)
talk.right:SetPoint("BOTTOMRIGHT", 0, 2)

-- When a command was only guessed (you said a word that sounds like "slash",
-- such as "lush" or "crash"), this offers your actual words as a message.
talk.words = CreateFrame("Button", nil, talk)
talk.words:SetHeight(28)
talk.words:SetPoint("TOPLEFT", talk.boxFrame, "BOTTOMLEFT", 0, -4)
talk.words:SetPoint("TOPRIGHT", talk.boxFrame, "BOTTOMRIGHT", 0, -4)
talk.words:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
talk.words.label = talk.words:CreateFontString(nil, "OVERLAY", "GameFontNormal")
talk.words.label:SetPoint("LEFT", 4, 0)
talk.words.label:SetPoint("RIGHT", -4, 0)
talk.words.label:SetJustifyH("LEFT")
talk.words.label:SetWordWrap(false)
talk.words:Hide()

------------------------------------------------------------------------------
-- States
------------------------------------------------------------------------------

local state = "idle"   -- idle, choose, whisper, starting, listening, waiting, review
local target
local stateSince = 0

local function SetMicLook()
	if state == "starting" or state == "listening" then
		mic.icon:SetVertexColor(1, 0.25, 0.25)
	elseif state == "waiting" then
		mic.icon:SetVertexColor(1, 0.85, 0.3)
	else
		mic.icon:SetVertexColor(1, 1, 1)
		mic.icon:SetAlpha(1)
	end
end

local function SetState(new)
	state = new
	stateSince = GetTime()
	SetMicLook()
end

local function TalkButtons(a, b, c)
	local list = { talk.left, talk.middle, talk.right }
	local specs = { a, b, c }
	for i, btn in ipairs(list) do
		local spec = specs[i]
		btn:SetShown(spec ~= nil)
		if spec then
			btn:SetText(spec[1])
			btn:SetScript("OnClick", spec[2])
			btn:SetEnabled(spec[3] ~= false)
		end
	end
end

local Actions = {}

-- Game sound is turned down while you speak, so the microphone doesn't pick up
-- the speakers. To 1%, not 0: at zero the game stops the music track and
-- starts a new one afterward, while at 1% the song keeps playing, inaudibly.
-- The old volume is kept in the saved variables, so a /reload in the middle
-- of a recording still gets it back.
local QUIET_VOLUME = 0.01
local Quiet = {}
function Quiet.On()
	if ChatterdeckDB.gameSound == "on" or ChatterdeckDB.savedVolume then return end
	local volume = GetCVar("Sound_MasterVolume")
	if not volume or (tonumber(volume) or 0) <= QUIET_VOLUME then return end
	ChatterdeckDB.savedVolume = volume
	pcall(SetCVar, "Sound_MasterVolume", QUIET_VOLUME)
end
function Quiet.Off()
	local volume = ChatterdeckDB.savedVolume
	if not volume then return end
	ChatterdeckDB.savedVolume = nil
	pcall(SetCVar, "Sound_MasterVolume", volume)
end

-- If you close the panel while the service is still writing, its typing has
-- to land somewhere harmless: an invisible box keeps the keyboard until the
-- service's closing "~" arrives (it sends one right away after a cancel).
local sink = CreateFrame("EditBox", nil, UIParent)
sink:SetSize(1, 1)
sink:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", -10, -10)
sink:SetAlpha(0)
sink:SetMultiLine(true)
sink:SetAutoFocus(false)
sink:SetFontObject(ChatFontNormal)
sink:Hide()

local function EndDrain()
	sink:ClearFocus()
	sink:Hide()
	if state == "draining" then SetState("idle") end
end
sink:SetScript("OnTextChanged", function(self)
	if (self:GetText() or ""):find("~", 1, true) then EndDrain() end
end)
sink:SetScript("OnEscapePressed", EndDrain)
sink:SetScript("OnEditFocusLost", function(self)
	if state == "draining" then
		C_Timer.After(0, function()
			if state == "draining" then self:SetFocus() end
		end)
	end
end)

-- rec.on: the service has (or is about to have) the mic on. It takes about
-- half a second to notice a signal, so the mic button turns the mic on ahead
-- of time; closing the menu without picking turns it off again.
local rec = { on = false }

-- The mic button "arms": the service turns the mic on and keeps the last few
-- seconds in memory. Picking a channel mutes the game and "starts": the
-- recording begins at the moment of that tap, so you can talk right away.
local function Arm()
	rec.on = true
	rec.armedAt = GetTime()
	rec.readyAt = nil
	local token = {}
	rec.token = token
	Signal.Send("arm", function()
		if rec.token == token then rec.readyAt = GetTime() + LISTEN_DELAY end
	end)
end

function Actions.Close()
	Quiet.Off()
	if rec.on then
		rec.on = false
		rec.token = nil
		Signal.Send("cancel")
	end
	box:ClearFocus()
	panel:Hide()
	if state == "waiting" then
		Signal.Send("cancel")
		SetState("draining")
		sink:SetText("")
		sink:Show()
		sink:SetFocus()
		return
	end
	SetState("idle")
end
panel.close:SetScript("OnClick", function() Actions.Close() end)

function Actions.Listen()
	SetState("starting")
	Quiet.On()
	if not rec.on then Arm() end   -- Retry: the mic was off again
	Signal.Send("start", nil, GetTime())
	box:SetText("")
	box:ClearFocus()
	talk.boxFrame:Hide()
	talk.words:Hide()
	talk.words.said = nil
	ShowPage("talk", TargetTitle(target), 30 + BUTTON_HEIGHT + 6)
	talk.status:SetText("One moment...")   -- the ticker switches to Listening
	talk.timer:SetText("")
	TalkButtons({ DONE or "Done", function() Actions.Stop() end },
		nil,
		{ CANCEL or "Cancel", function() Actions.Close() end })
	CD.CheckReady()
end

function CD.CheckReady()
	if state == "starting" and rec.readyAt and GetTime() >= rec.readyAt then
		SetState("listening")
		talk.status:SetText("|cff66ff66Listening|r - speak now")
	end
end

local function StartWaiting(statusText, cmd)
	SetState("waiting")
	ShowPage("talk", TargetTitle(target), 26 + 92 + 8 + BUTTON_HEIGHT + 4)
	talk.boxFrame:Show()
	talk.words:Hide()
	talk.words.said = nil
	talk.status:SetText(statusText)
	talk.timer:SetText("")
	box:SetText("")
	box:SetFocus()
	TalkButtons(nil, nil, { CANCEL or "Cancel", function() Actions.Close() end })
	Signal.Send(cmd)
end

function Actions.Stop()
	if state ~= "starting" and state ~= "listening" then return end
	Quiet.Off()
	rec.on = false
	rec.token = nil
	StartWaiting("Writing it out...", "stop")
end

function Actions.Review(timedOut)
	SetState("review")
	box:ClearFocus()
	local text = strtrim(box:GetText() or "")
	box:SetText(text)
	local said = text:sub(1, 1) == "/" and talk.words.said or nil
	talk.words:SetShown(said ~= nil)
	if said then
		talk.words.label:SetText("Send |cffffffff\"" .. said .. "\"|r as a message instead")
		talk.words:SetScript("OnClick", function()
			talk.words.said = nil
			box:SetText(said)
			Actions.Review()
		end)
	end
	ShowPage("talk", TargetTitle(target), 26 + 92 + 8 + BUTTON_HEIGHT + 4 + (said and 32 or 0))
	talk.timer:SetText("")
	if timedOut then
		talk.status:SetText("|cffff6666No answer from the voice service.|r Is it running on your Deck?")
	elseif text == "" then
		talk.status:SetText("Didn't catch that.")
	elseif target.kind == "test" then
		talk.status:SetText("|cff66ff66The voice service answered.|r")
	elseif text:sub(1, 1) == "/" and CD.IsBlocked(text) then
		talk.status:SetText("|cffff6666Chatterdeck doesn't run combat or protected commands.|r")
	elseif text:sub(1, 1) == "/" then
		talk.status:SetText("Run this command?")
	else
		talk.status:SetText("Send this?")
	end
	-- "slash reload" arrives as "/reload". Commands aren't sent to chat: the
	-- service types them into the game's chat box like a real keyboard, so the
	-- game runs them as your own (an addon can't run most commands itself).
	talk.heard = text
	local isCommand = text:sub(1, 1) == "/"
	TalkButtons({ isCommand and "Run" or "Send", function() Actions.Send() end,
			text ~= "" and target.kind ~= "test" and not (isCommand and CD.IsBlocked(text)) },
		{ "Retry", function() Actions.Listen() end, target.kind ~= "test" },
		{ CANCEL or "Cancel", function() Actions.Close() end })
end

-- Spoken commands never run protected actions: anything the game itself marks
-- secure (combat like /cast, /use, /target, /castsequence, plus /logout,
-- /quit, /duel, guild management), and the commands that run Lua, which typed
-- from a keyboard could do the same. That keeps voice to chat and utilities.
local LUA_COMMANDS = { ["/run"] = true, ["/script"] = true, ["/dump"] = true }

local function IsBlocked(text)
	local command = text:match("^(/%S+)")
	if not command then return false end
	command = command:lower()
	if LUA_COMMANDS[command] then return true end
	local ok, secure = pcall(IsSecureCmd, command)
	return (ok and secure) and true or false
end
CD.IsBlocked = IsBlocked

function Actions.Run(text)
	if IsBlocked(text) then
		talk.status:SetText("|cffff6666Chatterdeck doesn't run combat or protected commands.|r")
		return
	end
	if text ~= talk.heard then
		-- The service can only type what it heard; it can't see your edits.
		talk.status:SetText("|cffff6666To change a command, tap Retry and say it again.|r")
		return
	end
	box:ClearFocus()
	panel:Hide()
	SetState("idle")
	Signal.Send("run")
end

function Actions.Send()
	if state ~= "review" then return end
	local text = strtrim((box:GetText() or ""):gsub("[\r\n]+", " "))
	if text == "" then return end
	if text:sub(1, 1) == "/" then
		Actions.Run(text)
		return
	end
	local ok, err = SendTo(target, text)
	if not ok then
		talk.status:SetText("|cffff6666" .. err .. "|r")
		return
	end
	if target.kind == "chat" or target.kind == "whisper" then
		ChatterdeckDB.last = {
			kind = target.kind, chatType = target.chatType, channel = target.channel,
			name = target.name, label = target.label,
		}
	end
	panel:Hide()
	SetState("idle")
end

local function PickTarget(t)
	target = t
	Actions.Listen()
end

-- The service types the words and then "~", which marks the end. (Not Enter:
-- once this box lets go of the keyboard, a leftover Enter would open the
-- game's chat box.)
box:SetScript("OnTextChanged", function(self)
	local text = self:GetText() or ""
	if text:find("~", 1, true) then
		text = text:gsub("~", "")
		-- A guessed command arrives as "/reload^Lush reload."
		local command, said = text:match("^(.-)%^(.*)$")
		if command then
			text = command
			said = strtrim(said)
			talk.words.said = said ~= "" and said or nil
		else
			talk.words.said = nil
		end
		self:SetText(text)
		ChatterdeckDB.serviceSeen = true   -- the service answered: no setup note
		if state == "waiting" then Actions.Review() end
		return
	end
	if not text:find("[\r\n]") then return end
	self:SetText((text:gsub("[\r\n]+", " ")))
end)
-- In review, your own Enter sends. It has to happen here: the game only lets an
-- addon send chat during a real key press or tap, and OnTextChanged runs after
-- the key press is over, so a send from there is blocked.
box:SetScript("OnEnterPressed", function()
	if state == "review" then Actions.Send() end
end)
box:SetScript("OnEscapePressed", function() Actions.Close() end)
box:SetScript("OnEditFocusLost", function(self)
	-- While the service is typing, the box must keep the keyboard, or the
	-- letters would reach the game's key bindings.
	if state == "waiting" then
		C_Timer.After(0, function()
			if state == "waiting" then self:SetFocus() end
		end)
	end
end)

------------------------------------------------------------------------------
-- Page contents
------------------------------------------------------------------------------

local function ShowChoose()
	SetState("choose")
	for _, b in ipairs(choose.buttons) do b:Hide() end
	local list = ChannelTargets()
	list[#list + 1] = { kind = "whisperMenu", label = (WHISPER or "Whisper") .. "..." }
	local last = ChatterdeckDB.last
	if last and last.kind == "whisper" then
		table.insert(list, 1, {
			kind = "whisper", name = last.name, label = last.label,
			short = "Again: " .. last.label,
		})
	end
	local colWidth = (PANEL_WIDTH - 30) / 2
	for i, t in ipairs(list) do
		local b = choose.buttons[i]
		if not b then
			b = NewButton(choose, "", colWidth)
			choose.buttons[i] = b
		end
		local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", col * (colWidth + 6), -row * (BUTTON_HEIGHT + 6))
		local r, g, bl
		if t.kind == "chat" then
			r, g, bl = ChatColor(t.chatType == "CHANNEL" and ("CHANNEL" .. t.channel) or t.chatType)
		else
			r, g, bl = ChatColor("WHISPER")
		end
		b:SetText(string.format("|cff%02x%02x%02x%s|r", r * 255, g * 255, bl * 255, t.short or t.label))
		b:SetScript("OnClick", function()
			if t.kind == "whisperMenu" then
				CD.ShowWhisper()
			else
				PickTarget(t)
			end
		end)
		b:Show()
	end
	local rows = math.ceil(#list / 2)
	local setup = not ChatterdeckDB.serviceSeen
	choose.setup:SetShown(setup)
	ShowPage("choose", "Speak to", rows * (BUTTON_HEIGHT + 6) + (setup and 40 or 0))
end

local function Header(i, text)
	local h = whisper.headers[i]
	if not h then
		h = whisper.content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		h:SetJustifyH("LEFT")
		whisper.headers[i] = h
	end
	h:SetText(text)
	h:Show()
	return h
end

local function Row(i)
	local r = whisper.rows[i]
	if r then return r end
	r = CreateFrame("Button", nil, whisper.content)
	r:SetSize(PANEL_WIDTH - 50, ROW_HEIGHT)
	r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
	r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
	r.name:SetPoint("LEFT", 4, 0)
	r.name:SetJustifyH("LEFT")
	r.detail = r:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	r.detail:SetPoint("RIGHT", -4, 0)
	r.detail:SetJustifyH("RIGHT")
	r.name:SetPoint("RIGHT", r.detail, "LEFT", -6, 0)
	r.detail:SetWidth(100)
	whisper.rows[i] = r
	return r
end

-- friends and allies are only passed in by /chatter demo (made-up names).
function CD.ShowWhisper(friends, allies)
	SetState("whisper")
	whisper.back:SetScript("OnClick", function() ShowChoose() end)
	for _, r in ipairs(whisper.rows) do r:Hide() end
	for _, h in ipairs(whisper.headers) do h:Hide() end
	if not friends then Try(C_FriendList.ShowFriends) end   -- demo lists need no refresh

	local y, rowIndex = 0, 0
	local function section(headerIndex, title, list, emptyText)
		local h = Header(headerIndex, title)
		h:ClearAllPoints()
		h:SetPoint("TOPLEFT", whisper.content, "TOPLEFT", 2, -y)
		y = y + 20
		if #list == 0 then
			rowIndex = rowIndex + 1
			local r = Row(rowIndex)
			r:ClearAllPoints()
			r:SetPoint("TOPLEFT", whisper.content, "TOPLEFT", 0, -y)
			r.name:SetText("|cff888888" .. emptyText .. "|r")
			r.detail:SetText("")
			r:SetEnabled(false)
			r:SetScript("OnClick", nil)
			r:Show()
			y = y + ROW_HEIGHT
		end
		for _, t in ipairs(list) do
			rowIndex = rowIndex + 1
			local r = Row(rowIndex)
			r:ClearAllPoints()
			r:SetPoint("TOPLEFT", whisper.content, "TOPLEFT", 0, -y)
			r.name:SetText(t.label)
			if t.offline then
				r.name:SetTextColor(0.5, 0.5, 0.5)
				r.detail:SetText("offline")
			else
				r.name:SetTextColor(ChatColor(t.kind == "bnet" and "BN_WHISPER" or "WHISPER"))
				r.detail:SetText(t.detail or "")
			end
			r:SetEnabled(not t.offline)
			r:SetScript("OnClick", function() PickTarget(t) end)
			r:Show()
			y = y + ROW_HEIGHT
		end
		y = y + 8
	end

	section(1, "Friends online", friends or FriendTargets(), "Nobody online")
	local note
	if not allies then allies, note = AllyTargets() end
	section(2, "Recent allies", allies, note or "")

	whisper.content:SetHeight(math.max(y, 10))
	whisper.scroll:SetVerticalScroll(0)
	ShowPage("whisper", "Whisper to", 330)
end

whisper.back:SetScript("OnClick", function() ShowChoose() end)

------------------------------------------------------------------------------
-- Ticking: timers, pulsing mic, timeouts
------------------------------------------------------------------------------

local ticker = CreateFrame("Frame")
ticker:SetScript("OnUpdate", function()
	local elapsed = GetTime() - stateSince
	if state == "draining" then
		if elapsed >= REPLY_TIMEOUT then EndDrain() end
		return
	end
	if state == "starting" then CD.CheckReady() end
	if rec.on and (state == "choose" or state == "whisper") then
		if GetTime() - rec.armedAt >= ARM_TIMEOUT then
			-- Still picking after a while: turn the mic off. Picking a channel
			-- later turns it back on (with a short "One moment...").
			rec.on = false
			rec.token = nil
			Signal.Send("cancel")
			mic.icon:SetVertexColor(1, 1, 1)
		else
			mic.icon:SetVertexColor(1, 0.25, 0.25)   -- the mic is on while you pick
		end
	end
	if state == "listening" or state == "starting" then
		mic.icon:SetAlpha(0.55 + 0.45 * math.abs(math.sin(GetTime() * 3)))
		if state == "listening" then
			local left = MAX_LISTEN - elapsed
			talk.timer:SetText(string.format(left <= 5 and "|cffff6666%d s left|r" or "%d s left", math.ceil(left)))
			if elapsed >= MAX_LISTEN then Actions.Stop() end
		end
	elseif state == "waiting" then
		if elapsed >= REPLY_TIMEOUT then Actions.Review(true) end
	end
end)

mic:SetScript("OnClick", function()
	if state == "draining" then EndDrain() end
	if panel:IsShown() then
		Actions.Close()
		return
	end
	panel:ClearAllPoints()
	panel:SetPoint("BOTTOMLEFT", mic, "TOPLEFT", 0, 6)
	panel:Show()
	ShowChoose()
	Arm()   -- the mic comes on while you pick a channel
end)

------------------------------------------------------------------------------
-- Events and slash command
------------------------------------------------------------------------------

-- Every slash command the game knows (Blizzard's, emotes, addons') goes into
-- the saved variables, where the voice service reads it to match spoken
-- commands. Addon commands are kept apart: the service hints those to the
-- speech model, since made-up names like "bzm" are what it mishears.
local function ExportCommands()
	local all, fromAddons, blocked, seen = {}, {}, {}, {}
	for command in pairs(LUA_COMMANDS) do blocked[#blocked + 1] = command end
	pcall(function()
		for key, value in pairs(_G) do
			if type(key) == "string" and type(value) == "string"
				and (key:find("^SLASH_") or key:find("^EMOTE%d+_CMD%d+$"))
				and value:sub(1, 1) == "/" and not value:find("%s") then
				local name = value:lower()
				if not seen[name] then
					seen[name] = true
					all[#all + 1] = name
					if key:find("^SLASH_") and not issecurevariable(_G, key) then
						fromAddons[#fromAddons + 1] = name
					end
					if IsBlocked(name) then
						blocked[#blocked + 1] = name
					end
				end
			end
		end
	end)
	table.sort(all)
	table.sort(fromAddons)
	ChatterdeckDB.commands = table.concat(all, " ")
	ChatterdeckDB.addonCommands = table.concat(fromAddons, " ")
	ChatterdeckDB.blockedCommands = table.concat(blocked, " ")
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGOUT")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("SCREENSHOT_SUCCEEDED")
events:RegisterEvent("SCREENSHOT_FAILED")
events:RegisterEvent("FRIENDLIST_UPDATE")
events:RegisterEvent("BN_FRIEND_INFO_CHANGED")
for _, e in ipairs({ "RECENT_ALLIES_DATA_READY", "RECENT_ALLIES_CACHE_UPDATE" }) do
	pcall(events.RegisterEvent, events, e)
end
events:SetScript("OnEvent", function(_, event, arg1)
	if event == "ADDON_LOADED" and arg1 == ADDON_NAME then
		ChatterdeckDB = ChatterdeckDB or {}
	elseif event == "PLAYER_LOGIN" then
		PlaceMic()
		Quiet.Off()  -- a reload or crash in the middle of a recording
	elseif event == "PLAYER_LOGOUT" then
		ExportCommands()  -- runs before the saved variables are written
	elseif event == "SCREENSHOT_SUCCEEDED" or event == "SCREENSHOT_FAILED" then
		if Signal.busy then
			Signal.token = nil
			Signal.Finish()
		end
	elseif state == "whisper" then
		-- Friend or recent ally data changed while the list is open.
		if not events.refreshSet then
			events.refreshSet = true
			C_Timer.After(0.3, function()
				events.refreshSet = false
				if state == "whisper" then CD.ShowWhisper() end
			end)
		end
	end
end)

SLASH_CHATTERDECK1 = "/chatterdeck"
SLASH_CHATTERDECK2 = "/chatter"
SlashCmdList.CHATTERDECK = function(msg)
	msg = strtrim((msg or ""):lower())
	if msg == "test" then
		-- Wait a frame: the chat box still holds "/chatter test" right now, and a
		-- chat box that loses focus while it has text stays open ("Say:").
		C_Timer.After(0, function()
			target = { kind = "test", label = "Voice service test" }
			panel:ClearAllPoints()
			panel:SetPoint("BOTTOMLEFT", mic, "TOPLEFT", 0, 6)
			panel:Show()
			StartWaiting("Asking the voice service to answer...", "ping")
		end)
	elseif msg == "show" then
		PlaceMic()
		mic:Show()
	elseif msg:find("^demo") then
		CD.Demo(msg:match("^demo%s*(%S*)"))
	elseif msg == "sound" then
		if ChatterdeckDB.gameSound == "on" then
			ChatterdeckDB.gameSound = nil
			Print("game sound is muted while you speak.")
		else
			ChatterdeckDB.gameSound = "on"
			Print("game sound stays on while you speak.")
		end
	elseif msg == "hide" then
		mic:Hide()
	else
		Print("click the microphone by the chat box to speak a message.")
		Print("/chatter test - check that the voice service on your Deck answers")
		Print("/chatter sound - mute game sound while you speak, or not (muted by default)")
		Print("/chatter hide, /chatter show - hide or show the microphone button")
	end
end

------------------------------------------------------------------------------
-- /chatter demo <page>: the panel with made-up names and text, for screenshots.
-- Nothing is recorded or sent: the buttons only close the panel.
------------------------------------------------------------------------------

function CD.Demo(page)
	local close = function() panel:Hide(); SetState("idle") end
	panel:ClearAllPoints()
	panel:SetPoint("BOTTOMLEFT", mic, "TOPLEFT", 0, 6)
	panel:Show()
	box:ClearFocus()
	talk.words:Hide()
	if page == "whisper" then
		CD.ShowWhisper({
			{ kind = "whisper", name = "Bold-Bear", label = "Bold Bear", detail = "Ironforge" },
			{ kind = "whisper", name = "Mira-Dawn", label = "Mira Dawn", detail = "Wetlands" },
			{ kind = "bnet", id = 0, label = "Sunny", detail = "Kael Swift" },
		}, {
			{ kind = "whisper", name = "Rook-Stone", label = "Rook Stone", detail = "Deadmines" },
			{ kind = "whisper", name = "Tamsin-Vale", label = "Tamsin Vale", detail = "Westfall" },
			{ kind = "whisper", name = "Ivy-Thorn", label = "Ivy Thorn", offline = true },
		})
		-- Out of the "whisper" state, so arriving friend data can't redraw the
		-- list with real names.
		SetState("demo")
		for _, r in ipairs(whisper.rows) do r:SetScript("OnClick", close) end
		whisper.back:SetScript("OnClick", close)
		return
	end
	if page ~= "listen" and page ~= "review" and page ~= "command" then
		ShowChoose()
		for _, b in ipairs(choose.buttons) do b:SetScript("OnClick", close) end
		return
	end
	target = { kind = "chat", chatType = "PARTY", label = PARTY or "Party" }
	SetState("demo")
	if page == "listen" then
		talk.boxFrame:Hide()
		ShowPage("talk", TargetTitle(target), 30 + BUTTON_HEIGHT + 6)
		talk.status:SetText("|cff66ff66Listening|r - speak now")
		talk.timer:SetText("14 s left")
		mic.icon:SetVertexColor(1, 0.25, 0.25)
		TalkButtons({ DONE or "Done", close }, nil, { CANCEL or "Cancel", close })
		return
	end
	local command = page == "command"
	talk.boxFrame:Show()
	box:SetText(command and "/bzm route log" or "Heading to the Deadmines in 5, anyone want to come?")
	ShowPage("talk", TargetTitle(target), 26 + 92 + 8 + BUTTON_HEIGHT + 4)
	talk.timer:SetText("")
	talk.status:SetText(command and "Run this command?" or "Send this?")
	TalkButtons({ command and "Run" or "Send", close }, { "Retry", close }, { CANCEL or "Cancel", close })
end
