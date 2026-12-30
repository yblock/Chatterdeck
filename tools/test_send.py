"""Runs the addon in a stand-in for the game and checks how messages are sent
(pip install lupa). Like the game, the stand-in refuses SendChatMessage outside
a real key press or tap, and runs OnTextChanged after the key press is over.

    python tools/test_send.py [Chatterdeck.lua]
"""
import sys
from pathlib import Path

from lupa import lua51

ROOT = Path(__file__).resolve().parents[1]
source = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "Chatterdeck" / "Chatterdeck.lua"

STUB = r"""
sent, refused, hardware, now, deferred, watchers = {}, 0, false, 100, {}, {}
local any
any = setmetatable({}, { __index = function() return any end, __call = function() return any end })

local function Frame(name)
	local f = { scripts = {}, events = {}, text = "", shown = true }
	setmetatable(f, { __index = function(_, k)
		-- Methods are capitalized; plain fields the addon hasn't set are nil.
		if type(k) == "string" and k:find("^%u") then return function() end end
	end })
	function f:SetScript(k, fn) self.scripts[k] = fn end
	function f:RegisterEvent(e) self.events[e] = true end
	function f:CreateTexture() return Frame() end
	function f:CreateFontString() return Frame() end
	function f:Show() self.shown = true end
	function f:Hide() self.shown = false end
	function f:SetShown(s) self.shown = s and true or false end
	function f:IsShown() return self.shown end
	function f:GetText() return self.text end
	function f:SetText(t)
		if t == self.text then return end
		self.text = t
		if self.scripts.OnTextChanged then
			deferred[#deferred + 1] = function() self.scripts.OnTextChanged(self) end
		end
	end
	watchers[#watchers + 1] = f
	if name then _G[name] = f end
	return f
end
function CreateFrame(_, name) return Frame(name) end
function Fire(event, ...)
	for _, f in ipairs(watchers) do
		if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
	end
end
function Flush()   -- the next frame: no key or tap is being handled any more
	while #deferred > 0 do table.remove(deferred, 1)() end
end
function Tap(button) hardware = true; button.scripts.OnClick(button); hardware = false; Flush() end
function PressEnter(box)
	hardware = true
	if box.scripts.OnEnterPressed then box.scripts.OnEnterPressed(box) else box:SetText(box.text .. "\n") end
	hardware = false
	Flush()
end
UIParent, DEFAULT_CHAT_FRAME = Frame(), Frame()
C_Texture = { GetAtlasInfo = function() return true end }
PixelUtil = { GetPixelToUIUnitFactor = function() return 1 end }
C_Timer = { After = function() end }
C_ChatInfo = { SendChatMessage = function(text, chatType)
	if not hardware or alwaysRefuse then
		refused = refused + 1
		Fire("ADDON_ACTION_BLOCKED", "Chatterdeck", "UNKNOWN()")
		return
	end
	sent[#sent + 1] = chatType .. ":" .. text
end }
GetTime = function() return now end
Screenshot = function() end
GetCVar = function() return "1" end
SetCVar = function() end
IsInGroup, IsInRaid = function() end, function() end
IsInGuild = function() return true end
IsSecureCmd = function() return false end
strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
SlashCmdList = {}

local function upvalue(fn, name)
	for i = 1, 60 do
		local n, v = debug.getupvalue(fn, i)
		if not n then return nil end
		if n == name then return v end
	end
end
function Load(src)
	assert(loadstring(src, "@Chatterdeck.lua"))("Chatterdeck")
	Fire("ADDON_LOADED", "Chatterdeck")
end
-- Speak to Guild and get as far as "Send this?".
function ToReview(text)
	Tap(ChatterdeckButton)
	local guild
	for _, f in ipairs(watchers) do
		if f.shown and f.text:find("Guild", 1, true) and f.scripts.OnClick then guild = f end
	end
	Tap(guild)
	Tap(Button("Done"))
	ChatterdeckEditBox:SetText(text .. "~")
	Flush()
end
function Button(label)
	for _, f in ipairs(watchers) do
		if f.shown and f.text == label and f.scripts.OnClick then return f end
	end
end
"""

failed = False


def check(name, ok, detail=""):
    global failed
    print(("ok     " if ok else "FAILED ") + name + ("" if ok else f"  {detail}"))
    failed = failed or not ok


def game():
    lua = lua51.LuaRuntime()
    lua.execute(STUB)
    lua.globals().Load(source.read_text(encoding="utf-8"))
    lua.globals().ToReview("Mage over 50 LFG")
    return lua, lua.globals()


lua, g = game()
g.Tap(g.Button("Send"))
check("tapping Send sends", list(g.sent.values()) == ["GUILD:Mage over 50 LFG"], list(g.sent.values()))
check("and closes the panel", not g.ChatterdeckPanel.shown)

lua, g = game()
g.PressEnter(g.ChatterdeckEditBox)
check("Enter sends, once", list(g.sent.values()) == ["GUILD:Mage over 50 LFG"], list(g.sent.values()))
check("Enter is not blocked", g.refused == 0, f"{g.refused} blocked")

lua, g = game()
g.alwaysRefuse = True
g.Tap(g.Button("Send"))
check("a refused message keeps the panel open", g.ChatterdeckPanel.shown)
check("and keeps the text", g.ChatterdeckEditBox.text == "Mage over 50 LFG", g.ChatterdeckEditBox.text)
g.alwaysRefuse = False
g.Tap(g.Button("Send"))
check("and Send then works", list(g.sent.values()) == ["GUILD:Mage over 50 LFG"], list(g.sent.values()))

sys.exit(1 if failed else 0)
