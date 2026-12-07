local hg = ZFake
local PLAYER = FindMetaTable("Player")

util.AddNetworkString("ZFake_Up")

hg.ragdollFake = hg.ragdollFake or {}
hg.queue_ragdolls = hg.queue_ragdolls or {}
hg.humans_cached = hg.humans_cached or {}
hg.cachedmodels = hg.cachedmodels or {}

local zfake_fall_damage = CreateConVar("zfake_fall_damage", "1", FCVAR_ARCHIVE + FCVAR_NOTIFY,
	"Ragdolled players get hurt when they hit something hard", 0, 1)
local zfake_enabled = CreateConVar("zfake_enabled", "1", FCVAR_ARCHIVE + FCVAR_NOTIFY,
	"Players can fall into a ragdoll with the fake command. Those already lying can still get up", 0, 1)

local IdealMassPlayer = hg.IdealMassPlayer
local vecZero = Vector(0, 0, 0)

-- ===== Стандартна смерть =====
-- Звичайна смерть лишається грі та іншим аддонам (Fedhoria теж міняє CreateRagdoll),
-- тому обгортка ставиться після завантаження всіх аддонів і спрацьовує лише для того, хто вже лежить.
hook.Add("Initialize", "ZFake_WrapCreateRagdoll", function()
	if hg.CreateRagdollOrig then return end
	hg.CreateRagdollOrig = PLAYER.CreateRagdoll
	function PLAYER:CreateRagdoll()
		if IsValid(self.FakeRagdoll) then return end
		return hg.CreateRagdollOrig(self)
	end
end)

-- ===== Кістки =====
local function cacheModel(ragdoll)
	local model = ragdoll:GetModel()
	if hg.cachedmodels[model] then return end

	local bones = {}
	for i = 0, ragdoll:GetPhysicsObjectCount() - 1 do
		bones[ragdoll:GetBoneName(ragdoll:TranslatePhysBoneToBone(i))] = i
	end
	hg.cachedmodels[model] = bones
end

hg.cacheModel = cacheModel

-- без підказки про підняту зброю при кожному падінні
function hg.GiveHands(ply)
	if ply:HasWeapon(hg.HANDS) then return end
	ply:SetSuppressPickupNotices(true)
	ply:Give(hg.HANDS)
	ply:SetSuppressPickupNotices(false)
end

-- ===== Стан гравця на час рагдола =====
local function SaveState(ply)
	local mins, maxs = ply:GetHull()
	local duckMins, duckMaxs = ply:GetHullDuck()
	local wep = ply:GetActiveWeapon()

	ply.ZFakeState = {
		mins = mins, maxs = maxs,
		duckMins = duckMins, duckMaxs = duckMaxs,
		view = ply:GetViewOffset(),
		viewDuck = ply:GetViewOffsetDucked(),
		group = ply:GetCollisionGroup(),
		weapon = IsValid(wep) and wep:GetClass() ~= hg.HANDS and wep:GetClass() or nil,
		flashlight = ply:CanUseFlashlight(),
	}
end

-- Z-City робив тут ply:Spawn(), але це запускало б спавн-хуки всіх аддонів, тому стан повертається вручну
local function RestoreState(ply)
	local state = ply.ZFakeState
	if not state then return end
	ply.ZFakeState = nil

	ply:SetHull(state.mins, state.maxs)
	ply:SetHullDuck(state.duckMins, state.duckMaxs)
	ply:SetViewOffset(state.view)
	ply:SetViewOffsetDucked(state.viewDuck)
	ply:SetCollisionGroup(state.group)
	ply:AllowFlashlight(state.flashlight)

	-- зброя з рук нікуди не дівалась; повертати треба лише те, що ховалося, наприклад телефон
	local wep = ply:GetActiveWeapon()
	local handsActive = not IsValid(wep) or wep:GetClass() == hg.HANDS
	if ply:Alive() and handsActive and state.weapon and ply:HasWeapon(state.weapon) then
		ply:SelectWeapon(state.weapon)
	end
	if ply:HasWeapon(hg.HANDS) then
		ply:StripWeapon(hg.HANDS)
	end
end

local function ShowPlayer(ply)
	ply:SetRenderMode(RENDERMODE_NORMAL)
	ply:DrawWorldModel(true)
	ply:DrawShadow(true)
end

local function ReleaseHands(ragdoll)
	if IsValid(ragdoll.ConsLH) then ragdoll.ConsLH:Remove() end
	if IsValid(ragdoll.ConsRH) then ragdoll.ConsRH:Remove() end
	ragdoll.ConsLH, ragdoll.ConsRH = nil, nil
end

-- ===== Створення =====
local function NotifyBullseye(npc, bull, ply)
	if IsValid(npc) and npc.AddEntityRelationship and IsValid(bull) and IsValid(ply) then
		npc:AddEntityRelationship(bull, npc:Disposition(ply))
	end
end

-- NPC не бачать гравця в рагдолі, тому цілитимуться в цю мішень; шкода від неї йде на тіло
local function CreateBullseye(ragdoll, ply)
	local bull = ents.Create("npc_bullseye")
	if not IsValid(bull) then return end

	bull.ply = ply
	bull.rag = ragdoll
	bull:SetPos(ragdoll:GetPos())
	bull:SetAngles(ragdoll:GetAngles())
	bull:SetMoveType(MOVETYPE_OBSERVER)
	bull:SetKeyValue("targetname", "Bullseye")
	bull:SetKeyValue("health", "9999")
	bull:SetKeyValue("spawnflags", "256")
	bull:Spawn()
	bull:Activate()
	bull:SetNotSolid(true)
	ragdoll.bull = bull

	for _, npc in ipairs(ents.FindByClass("npc_*")) do
		NotifyBullseye(npc, bull, ply)
	end
	for _, npc in ipairs(ents.FindByClass("terminator_*")) do
		NotifyBullseye(npc, bull, ply)
	end
end

hook.Add("OnEntityCreated", "ZFake_NewNPCs", function(ent)
	if next(hg.ragdollFake) == nil or not ent:IsNPC() or ent:GetClass() == "npc_bullseye" then return end
	timer.Simple(0, function()
		if not IsValid(ent) then return end
		for ply, ragdoll in pairs(hg.ragdollFake) do
			if IsValid(ragdoll) and IsValid(ragdoll.bull) then
				NotifyBullseye(ent, ragdoll.bull, ply)
			end
		end
	end)
end)

local function collisionBlood( rag, data )
	local pos = data.HitPos
	local dir = data.HitNormal

	util.Decal( "Blood", pos, pos + dir * 5, rag )
end

local function RagdollCollide(ragdoll, data)
	if not IsValid(ragdoll) then return end
	local hit = data.HitEntity
	if hit == ragdoll then return end

	local now = CurTime()
	if hit:IsWorld() and data.OurOldVelocity:LengthSqr() > 165000 and (ragdoll.ZFakeNextSound or 0) < now then
		ragdoll.ZFakeNextSound = now + 0.3
		ragdoll:EmitSound("physics/body/body_medium_impact_hard" .. math.random(6) .. ".wav", 60, math.random(95, 115), 1, CHAN_AUTO)
		if math.random(3) == 2 then
			ragdoll:EmitSound("physics/flesh/flesh_impact_hard" .. math.random(6) .. ".wav", 55, math.random(85, 105), 1, CHAN_AUTO)
		end
	end

	if not zfake_fall_damage:GetBool() or hit:IsPlayerHolding() then return end
	if (ragdoll.ZFakeNextHit or 0) > now then return end

	-- ті самі пороги, що в грі: від 650 боляче, а близько 1150 смертельно
	-- local speed = (data.OurOldVelocity - data.TheirOldVelocity):Length()
	local speed = data.HitSpeed:Length()
	if speed < 650 then return end
	ragdoll.ZFakeNextHit = now + 0.5
	-- print( data.HitSpeed:Length(), (data.OurOldVelocity - data.TheirOldVelocity):Length(), data.HitSpeed, data.OurOldVelocity, data.TheirOldVelocity, data.HitNormal )

	local theirMass = data.HitEntity:IsWorld() and 100 or data.HitObject:GetMass()

	collisionBlood( ragdoll, data )

	local ply = ragdoll.ply
	local damage = (speed - 650) * 0.2 * theirMass * 0.01
	if damage < 5 then return end
	timer.Simple(0, function()
		if not IsValid(ply) or not ply:Alive() or ply.FakeRagdoll ~= ragdoll then return end
		local info = DamageInfo()
		info:SetDamage(damage)
		info:SetDamageType(DMG_FALL)
		info:SetAttacker(IsValid(hit) and hit or game.GetWorld())
		info:SetInflictor(game.GetWorld())
		ply:TakeDamageInfo(info)
	end)
end

function hg.Ragdoll_Create(ply)
	local data = duplicator.CopyEntTable(ply)
	local ragdoll = ents.Create("prop_ragdoll")
	if not IsValid(ragdoll) then return end
	duplicator.DoGeneric(ragdoll, data)

	ragdoll:SetPos(ply:GetPos())
	ragdoll:SetAngles(ply:GetAngles())
	ragdoll:SetModel(ply:GetModel())
	ragdoll:SetCollisionGroup(COLLISION_GROUP_WEAPON)
	ragdoll:Spawn()
	ragdoll:Activate()

	ragdoll.ZFake = true

	-- моделі без фізики рагдола або без звичайного скелета лежати не можуть
	if ragdoll:GetPhysicsObjectCount() < 2
		or not ragdoll:LookupBone("ValveBiped.Bip01_Pelvis")
		or not ragdoll:LookupBone("ValveBiped.Bip01_Head1") then
		ragdoll:Remove()
		return
	end

	ragdoll:AddEFlags(EFL_NO_DAMAGE_FORCES + EFL_DONTBLOCKLOS)
	hg.queue_ragdolls[ragdoll] = {}

	CreateBullseye(ragdoll, ply)

	ragdoll:CallOnRemove("ZFakeCleanup", function()
		hg.queue_ragdolls[ragdoll] = nil
		if IsValid(ragdoll.bull) then ragdoll.bull:Remove() end
	end)
	ragdoll:AddCallback("PhysicsCollide", function(_, collision) RagdollCollide(ragdoll, collision) end)

	cacheModel(ragdoll)

	-- поза копіюється зі стоячого гравця, а таз ставиться трохи над ногами
	local rootBone = ply:GetBoneMatrix(0)
	local offset = rootBone and (ply:GetPos() - rootBone:GetTranslation() + vector_up * 36) or vector_up * 36
	local velocity = ply:GetVelocity()

	for physNum = 0, ragdoll:GetPhysicsObjectCount() - 1 do
		local phys = ragdoll:GetPhysicsObjectNum(physNum)
		local bone = ragdoll:TranslatePhysBoneToBone(physNum)
		local matrix = bone >= 0 and ply:GetBoneMatrix(bone)
		if IsValid(phys) and matrix then
			local name = ragdoll:GetBoneName(bone)
			phys:SetMass(IdealMassPlayer[name] or 4)
			phys:SetVelocity(velocity)
			phys:SetPos(matrix:GetTranslation() + offset)
			phys:SetAngles(matrix:GetAngles())
			if name == "ValveBiped.Bip01_Head1" then
				local _, ang = LocalToWorld(vecZero, Angle(-80, 0, 90), vecZero, ply:EyeAngles())
				phys:SetAngles(ang)
			end
			phys:Wake()
		end
	end

	ragdoll:SetNWString("PlayerName", ply:Name())
	ragdoll:SetNWVector("PlayerColor", ply:GetPlayerColor())
	ragdoll:SetNWEntity("ply", ply)
	ragdoll.ply = ply

	if CPPI then
		ragdoll:CPPISetOwner( ply )
	end

	return ragdoll
end

-- Тіло прибрали зовні (Remover, очищення мапи): гравець просто встає, а не помирає.
-- Лише розчинення (куля Combine) вбиває.
local function RemoveRag(ragdoll, ply)
	if ragdoll.override then return end
	if not IsValid(ply) or ply.FakeRagdoll ~= ragdoll then return end

	if bit.band(ragdoll:GetFlags(), FL_DISSOLVING) == FL_DISSOLVING and ply:Alive() then
		ply:Kill()
		return
	end

	local pos = ragdoll:GetPos()
	ply.FakeRagdoll = nil
	hg.ragdollFake[ply] = nil
	ply:SetNWEntity("FakeRagdoll", NULL)

	if ply:Alive() then
		RestoreState(ply)
		ply:SetMoveType(MOVETYPE_WALK)
		ShowPlayer(ply)
		ply:SetPos(hg.GetUpPos(ply, pos, 50, 50))
		ply.fakecd = CurTime() + 1
	end
end

-- ===== Лягти =====
function hg.SetFreemove(ply, set)
	if IsValid(ply.OldRagdoll) then return end
	if set then
		ply.lastFakeTime = 9999
		ply.lastFake = CurTime() + ply.lastFakeTime
		ply:SetMoveType(MOVETYPE_WALK)
		local hull = Vector(5, 5, 5)
		ply:SetHull(-Vector(hull.x, hull.y, 0), Vector(hull.x, hull.y, 72))
		ply:SetHullDuck(-Vector(hull.x, hull.y, 0), Vector(hull.x, hull.y, 36))
		ply:SetViewOffset(Vector(0, 0, 64))
		ply:SetViewOffsetDucked(Vector(0, 0, 34))
	else
		ply.lastFake = 0
		ply.lastFakeTime = 0
		ply:SetMoveType(MOVETYPE_NOCLIP)
		local hull = Vector(1, 1, 1)
		local hull2 = Vector(1, 1, 0)
		ply:SetHull(-hull2, hull)
		ply:SetHullDuck(-hull2, hull)
		ply:SetViewOffset(vector_up)
		ply:SetViewOffsetDucked(vector_up)
	end
end

function hg.Fake(ply)
	if not IsValid(ply) or not ply:Alive() then return end
	if ply:GetMoveType() == MOVETYPE_NONE or ply:InVehicle() then return end
	if IsValid(ply.FakeRagdoll) then return end
	if hook.Run( "ZFake_CanRagdoll", ply ) == false then return end

	local ragdoll = hg.Ragdoll_Create(ply)
	if not IsValid(ragdoll) then
		ply:ChatPrint("This player model can't ragdoll")
		ply.fakecd = CurTime() + 2
		return
	end

	timer.Remove("ZFakeUp" .. ply:EntIndex())
	if IsValid(ply.FakeRagdollOld) then
		ply.FakeRagdollOld:Remove()
	end
	ply.FakeRagdollOld = nil
	ply.OldRagdoll = nil

	SaveState(ply)

	ragdoll:CallOnRemove("ZFake", RemoveRag, ply)
	ply.fakecd = CurTime() + 1
	ply.FakeRagdoll = ragdoll
	hg.ragdollFake[ply] = ragdoll
	ragdoll.cooldownLH = 0
	ragdoll.cooldownRH = 0
	ply.ZFakeStamina = nil
	ply.HandsStun = nil
	ply:SetNWEntity("FakeRagdoll", ragdoll)

	ply:DropObject()
	-- руки видаються завжди: на них можна перемкнутися, щоб звільнити праву руку для зачепу
	hg.GiveHands(ply)
	local held = ply:GetActiveWeapon()
	if not hg.HoldsWeapon(held) and not hg.IsHandItem(held) then
		ply:SelectWeapon(hg.HANDS)
	end

	ply:DrawWorldModel(false)
	ply:DrawShadow(false)
	ply:SetCollisionGroup(COLLISION_GROUP_IN_VEHICLE)
	ply:SetNoDraw(false)
	ply:SetRenderMode(RENDERMODE_NONE)
	hg.SetFreemove(ply, false)

	if ply:FlashlightIsOn() then ply:Flashlight(false) end
	ply:AllowFlashlight(false)

	if ply:IsOnFire() then
		ply:Extinguish()
		ragdoll:Ignite(8)
	end
end

-- ===== Встати =====
local function CanGetUp(ply)
	local ragdoll = ply.FakeRagdoll
	if not IsValid(ragdoll) or not ply:Alive() then return false end
	if ragdoll:GetVelocity():Length() > 200 then return false end
	if bit.band(ragdoll:GetFlags(), FL_DISSOLVING) == FL_DISSOLVING then return false end
	return true
end

function hg.GetUpPos(target, pos, tries)
	local hull = 10
	local mins, maxs = -Vector(hull, hull, 0), Vector(hull, hull, 36)
	local filter = { target, target.FakeRagdoll }
	local best, bestDist

	for i = 1, tries do
		local newpos = i == 1 and pos or pos + VectorRand(-32, 32)

		local line = util.TraceLine({
			start = pos, endpos = newpos, filter = filter,
			collisiongroup = COLLISION_GROUP_PLAYER,
		})

		if not line.Hit then
			local box = util.TraceHull({
				start = newpos, endpos = newpos, mins = mins, maxs = maxs, filter = filter,
				collisiongroup = COLLISION_GROUP_PLAYER,
			})
			if not box.Hit then
				local dist = newpos:DistToSqr(pos)
				if not best or dist < bestDist then
					best, bestDist = newpos, dist
				end
			end
		end
	end

	local start = best or target:GetPos()
	return util.TraceHull({
		start = start, endpos = start - vector_up * 128, mins = mins, maxs = maxs, filter = filter,
		collisiongroup = COLLISION_GROUP_PLAYER,
	}).HitPos
end

local function FinishGetUp(ply, ragdoll)
	if IsValid(ragdoll) then ragdoll:Remove() end
	if not IsValid(ply) then return end

	timer.Remove("ZFakeUp" .. ply:EntIndex())

	hg.ragdollFake[ply] = nil
	ply.FakeRagdollOld = nil
	ply.OldRagdoll = nil
	ply:SetNWEntity("FakeRagdoll", NULL)
	-- if ply:Alive() then ShowPlayer(ply) end
	ShowPlayer( ply )
end

function hg.FakeUp(ply, forced, instant)
	local ragdoll = ply.FakeRagdoll
	if not IsValid(ragdoll) then return end
	if not forced and not CanGetUp(ply) then return false end

	ply.fakecd = CurTime() + 2

	local pelvis = ragdoll:GetBoneMatrix(ragdoll:LookupBone("ValveBiped.Bip01_Pelvis"))
	local pos = hg.GetUpPos(ply, pelvis and pelvis:GetTranslation() or ragdoll:GetPos(), 50)

	if ragdoll:IsOnFire() then
		ragdoll:Extinguish()
		ply:Ignite(5)
	end

	ReleaseHands(ragdoll)
	ragdoll.override = true
	if IsValid(ragdoll.bull) then ragdoll.bull:Remove() end

	ply.FakeRagdollOld = ragdoll
	ply.OldRagdoll = ragdoll
	ply.FakeRagdoll = nil

	local ang = ply:EyeAngles()
	ang.r = 0
	local phys = ragdoll:GetPhysicsObject()

	RestoreState(ply)
	ply:SetMoveType(MOVETYPE_WALK)
	ply:SetPos(pos)
	ply:SetEyeAngles(ang)
	ply:SetVelocity(-ply:GetVelocity() + (IsValid(phys) and phys:GetVelocity() or vecZero))

	-- встає присівши, поки не буде певності, що вгорі є місце
	ply:ConCommand("+duck")
	timer.Simple(0.5, function()
		if IsValid(ply) then ply:ConCommand("-duck") end
	end)

	net.Start("ZFake_Up")
	net.WriteEntity(ply)
	net.Broadcast()

	-- ще секунду тіло тягнеться до пози гравця (sv_control), а клієнт плавно переходить у неї
	if instant then
		FinishGetUp(ply, ragdoll)
	else
		timer.Create("ZFakeUp" .. ply:EntIndex(), 1, 1, function() FinishGetUp(ply, ragdoll) end)
	end

	return true
end

-- unties a ragdoll from its player, restoring the player's state, and letting you do anything with the remaining ragdoll
function hg.UntieRagdollFromPlayer( rag )
	local ply = rag.ply
	if not IsValid( ply ) or ply.FakeRagdoll != rag then return end

	rag.override = true
	ReleaseHands(rag)
	if IsValid(rag.bull) then rag.bull:Remove() end
	ply.FakeRagdoll = nil
	hg.ragdollFake[ply] = nil
	ply.fakecd = 0
	ply:SetNWEntity("FakeRagdoll", NULL)
	RestoreState(ply)
	ShowPlayer(ply)

	rag.ply = nil
end

local function damageEffect( rag, dmginfo )
	local pos = dmginfo:GetDamagePosition()
	local dir = dmginfo:GetDamageForce()
	dir:Normalize()

	local ef = EffectData()
	ef:SetOrigin( pos )
	ef:SetNormal( dir )
	util.Effect( "BloodImpact", ef )

	util.Decal( "Blood", pos, pos + dir * 32, rag )
end

-- ===== Шкода =====
hook.Add("EntityTakeDamage", "ZFake_Damage", function(ent, dmg)
	if ent:GetClass() == "npc_bullseye" and ent.rag then
		if IsValid(ent.rag) then ent.rag:TakeDamageInfo(dmg) end
		return true
	end

	local ply = ent.ply
	if not ent:IsRagdoll() or not IsValid(ply) or ply.FakeRagdoll ~= ent then return end

	-- удари об світ рахує RagdollCollide, а вибух сам зачіпає і гравця, і тіло
	if dmg:IsDamageType(DMG_CRUSH) or dmg:IsExplosionDamage() then return true end

	-- зброя в руці не повинна ранити власне тіло
	if dmg:GetAttacker() == ply then return true end

	damageEffect( ent, dmg )

	ply:TakeDamageInfo(dmg)
	return true
end)


-- ===== Смерть =====

-- local function postDeath( ply )
-- 	ply.FakeRagdoll = nil
-- 	hg.ragdollFake[ply] = nil
-- 	ply.fakecd = 0
-- 	ply:SetNWEntity("FakeRagdoll", NULL)
-- 	RestoreState(ply)
-- 	ShowPlayer(ply)
-- end

hook.Add("PlayerDeath", "ZFake_Death", function(ply)
	local oldRag = ply.OldRagdoll
	if IsValid( oldRag ) then
		FinishGetUp(ply, oldRag)
	end
	local ragdoll = ply.FakeRagdoll
	if not IsValid(ragdoll) then return end

	hg.UntieRagdollFromPlayer( ragdoll )

	-- ragdoll.override = true
	-- ReleaseHands(ragdoll)
	-- if IsValid(ragdoll.bull) then ragdoll.bull:Remove() end
	-- postDeath( ply )

	ply.RagdollDeath = ragdoll
	ply:SetNWEntity("RagdollDeath", ragdoll)
end)

hook.Add("PlayerSilentDeath", "ZFake_Death", function(ply)
	local oldRag = ply.OldRagdoll
	if IsValid( oldRag ) then
		FinishGetUp(ply, oldRag)
	end
	local ragdoll = ply.FakeRagdoll
	if not IsValid(ragdoll) then return end

	hg.UntieRagdollFromPlayer( ragdoll )
	-- hg.UntieRagdollFromPlayer( ragdoll )
	ragdoll:Remove()

	-- postDeath( ply )
end)

-- hook.Add("PostPlayerDeath", "ZFake_Death", function(ply)
-- 	if not IsValid(ply.RagdollDeath) or ply.FakeRagdoll ~= ply.RagdollDeath then return end

-- 	ply.FakeRagdoll = nil
-- 	hg.ragdollFake[ply] = nil
-- 	ply.fakecd = 0
-- 	ply:SetNWEntity("FakeRagdoll", NULL)
-- 	RestoreState(ply)
-- 	ShowPlayer(ply)
-- end)

hook.Add("PlayerSpawn", "ZFake_RemoveCorpse", function(ply)
	if IsValid(ply.RagdollDeath) then ply.RagdollDeath:Remove() end
	ply.RagdollDeath = nil
	ply:SetNWEntity("RagdollDeath", NULL)
end)

hook.Add("PlayerDisconnected", "ZFake_Cleanup", function(ply)
	hg.ragdollFake[ply] = nil
	timer.Remove("ZFakeUp" .. ply:EntIndex())
	if IsValid(ply.FakeRagdoll) then
		ply.FakeRagdoll.override = true
		ply.FakeRagdoll:Remove()
	end
	if IsValid(ply.FakeRagdollOld) then ply.FakeRagdollOld:Remove() end
	if IsValid(ply.RagdollDeath) then ply.RagdollDeath:Remove() end
end)

hook.Add("PreCleanupMap", "ZFake_Cleanup", function()
	for _, ply in player.Iterator() do
		hg.FakeUp(ply, true, true)
	end
end)

-- ===== Обмеження, поки гравець лежить =====
hook.Add("CanPlayerEnterVehicle", "ZFake_NoVehicle", function(ply)
	if IsValid(ply.FakeRagdoll) then return false end
end)

hook.Add("PlayerUse", "ZFake_NoUse", function(ply)
	if IsValid(ply.FakeRagdoll) and not ply.ZFakeHandUse then return false end
end)

hook.Add( "PlayerSwitchWeapon", "ZFake_HideWeapon", function( ply, old, new )
	if not IsValid( ply.FakeRagdoll ) then return end

	timer.Simple( 0, function()
		if not IsValid( new ) then return end
		new:SetNoDraw( true )
	end)
end)

-- ===== Видимість =====
-- кожен клієнт має хоч раз побачити нове тіло, щоб отримати його, навіть якщо воно далеко
hook.Add("SetupPlayerVisibility", "ZFake_FirstSeen", function(ply)
	local queue = hg.queue_ragdolls
	for ent, seen in pairs(queue) do
		if not IsValid(ent) or seen.count == #hg.humans_cached then
			queue[ent] = nil
		elseif not seen[ply] then
			AddOriginToPVS(ent:GetPos())
			seen[ply] = true
			seen.count = (seen.count or 0) + 1
		end
	end
end)

hook.Add("SetupPlayerVisibility", "ZFake_OwnBody", function(ply)
	local ent = hg.ragdollFake[ply]
	if IsValid(ent) and not ent:TestPVS(ply) then
		AddOriginToPVS(ent:GetPos())
	end
end)

local function fake( ply )
	if not IsValid(ply) or not ply:Alive() then return end
	if ply.fakecd and ply.fakecd > CurTime() then return end
	if ply:IsFlagSet(FL_FROZEN) then return end

	if IsValid(ply.FakeRagdoll) then
		hg.FakeUp(ply)
	elseif zfake_enabled:GetBool() then
		hg.Fake(ply)
	end
end

-- ===== Команди =====
concommand.Add("fake", fake)

concommand.Add("force_fake", function(ply, _, args)
	if IsValid(ply) and not ply:IsAdmin() then return end
	local target = Player(tonumber(args[1]) or -1)
	if not IsValid(target) then return end

	if IsValid(target.FakeRagdoll) then
		hg.FakeUp(target, true)
	elseif zfake_enabled:GetBool() then
		hg.Fake(target)
	end
end)