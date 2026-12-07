-- Система рагдола із Z-City (uzelezz123/Z-City) окремим аддоном: вмикається лише командою fake.
-- Органи, поранення, TPIK і зброя Z-City сюди не входять.

-- Повний Z-City має власну копію цієї системи, а дві копії сперечалися б за ті самі хуки
if file.Exists("homigrad/fake/sh_render.lua", "LUA") then
	print("[ZFake] Z-City is installed, its own fake system stays in charge")
	return
end

ZFake = ZFake or {}
ZFake.Version = "1.6"

local function Shared(name)
	if SERVER then AddCSLuaFile(name) end
	include(name)
end

local function Server(name)
	if SERVER then include(name) end
end

local function Client(name)
	if SERVER then AddCSLuaFile(name) else include(name) end
end

Shared("zfake/sh_quaternions.lua")
Shared("zfake/sh_core.lua")
Server("zfake/sv_ragdoll.lua")
Server("zfake/sv_control.lua")
Client("zfake/cl_fake.lua")
Client("zfake/cl_hud.lua")
