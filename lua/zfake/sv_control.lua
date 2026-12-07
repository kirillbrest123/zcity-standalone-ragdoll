-- Керування тілом: E - голова і корпус, ЛКМ/ПКМ - руки, Shift/Alt - хапатися лівою/правою,
-- W/S на зачепі - підтягуватися/відштовхуватися, присід - ноги, A/D у вогні - перекочування.
local hg = ZFake

local defaultBones = {
	[0] = "ValveBiped.Bip01_Pelvis",
	[1] = "ValveBiped.Bip01_Spine2",
	[2] = "ValveBiped.Bip01_R_UpperArm",
	[3] = "ValveBiped.Bip01_L_UpperArm",
	[4] = "ValveBiped.Bip01_L_Forearm",
	[5] = "ValveBiped.Bip01_L_Hand",
	[6] = "ValveBiped.Bip01_R_Forearm",
	[7] = "ValveBiped.Bip01_R_Hand",
	[8] = "ValveBiped.Bip01_R_Thigh",
	[9] = "ValveBiped.Bip01_R_Calf",
	[10] = "ValveBiped.Bip01_Head1",
	[11] = "ValveBiped.Bip01_L_Thigh",
	[12] = "ValveBiped.Bip01_L_Calf",
	[13] = "ValveBiped.Bip01_L_Foot",
	[14] = "ValveBiped.Bip01_R_Foot",
}

local function realPhysNum(ragdoll, physNumber)
	local bone = defaultBones[physNumber]
	local model = ragdoll:GetModel()

	if not hg.cachedmodels[model] then hg.cacheModel(ragdoll) end
	return hg.cachedmodels[model] and hg.cachedmodels[model][bone] or 0
end

hg.realPhysNum = realPhysNum

local shadowparams = {}

function hg.ShadowControl(ragdoll, physNumber, ss, ang, maxang, maxangdamp, pos, maxspeed, maxspeeddamp)
	local phys = ragdoll:GetPhysicsObjectNum(realPhysNum(ragdoll, physNumber))
	if not IsValid(phys) then return end

	shadowparams.secondstoarrive = ss
	shadowparams.angle = ang
	shadowparams.maxangular = maxang and maxang * (ragdoll.power or 1)
	shadowparams.maxangulardamp = maxangdamp
	shadowparams.pos = pos
	shadowparams.maxspeed = maxspeed and maxspeed * (ragdoll.power or 1)
	shadowparams.maxspeeddamp = maxspeeddamp
	shadowparams.dampfactor = 0.9

	phys:Wake()
	phys:ComputeShadowControl(shadowparams)
end

local shadowControl = hg.ShadowControl

local zfake_stamina = CreateConVar("zfake_stamina", "1", FCVAR_ARCHIVE + FCVAR_NOTIFY,
	"Holding on and pulling yourself up tires the arms out", 0, 1)

local STAMINA_MAX = 100
local STAMINA_REGEN = 8

local util_TraceLine, util_TraceHull = util.TraceLine, util.TraceHull
local forceArm = 600
local forceArm_dump = 450
-- рука з річчю рухається плавніше за удар рукою: екран має стояти рівно
local HOLD_ARRIVE, HOLD_SPEED, HOLD_DAMP = 0.03, 300, 60
local vector_usehull = Vector(6, 6, 6)
local vector_zero = Vector(0, 0, 0)
local player_GetHumans = player.GetHumans

local function SetFingers(ragdoll, side, ang)
	for i = 1, 4 do
		local bone = ragdoll:LookupBone("ValveBiped.Bip01_" .. side .. "_Finger" .. i .. "1")
		if bone then ragdoll:ManipulateBoneAngles(bone, ang) end
	end
end

-- Рука чіпляє те, чого торкнулась, і заодно натискає кнопки та піднімає зброю поруч
local function HandTouch(ply, ragdoll, phys, sideKey)
	local useKey = "ZFakeNextUse" .. sideKey
	if (ragdoll[useKey] or 0) > CurTime() then return end

	local usetrace = util_TraceHull({
		start = phys:GetPos(),
		endpos = phys:GetPos(),
		maxs = vector_usehull,
		mins = -vector_usehull,
		filter = { ragdoll, game.GetWorld() },
		mask = MASK_SOLID,
	})

	local useent = usetrace.Entity
	if not IsValid(useent) then return end
	ragdoll[useKey] = CurTime() + 0.5

	if not useent:IsVehicle() then
		ply.ZFakeHandUse = true
		if hook.Run("PlayerUse", ply, useent) then useent:Use(ply) end
		ply.ZFakeHandUse = nil
	end

	if IsValid(useent) and useent:IsWeapon() and hook.Run("PlayerCanPickupWeapon", ply, useent) then
		ply:PickupWeapon(useent)
	end
end

local function HandGrab(ply, ragdoll, phys, handNum, side, consKey, cooldownKey, staminaKey, choking, chokinghead)
	local time = CurTime()
	if (ragdoll[cooldownKey] or 0) >= time or IsValid(ragdoll[consKey]) then return end

	if CPPI then
		local ent = phys:GetEntity()

		if not ent:CPPICanTool( ply, "weld" ) then return end
	end

	HandTouch(ply, ragdoll, phys, side)

	local trace
	for i = 1, 3 do
		if not (trace and trace.Hit and not trace.HitSky) then
			trace = util_TraceLine({
				start = phys:GetPos(),
				endpos = phys:GetPos() + phys:GetAngles():Right() * 6 + phys:GetAngles():Up() * (i - 2) * 3,
				filter = ragdoll,
				mask = MASK_SOLID,
			})
		end
	end

	if not (IsValid(choking) or (trace.Hit and not trace.HitSky)) then return end

	local ent = IsValid(choking) and choking or trace.Entity
	ragdoll[staminaKey] = 1.5 - trace.HitNormal.z

	if IsValid(choking) and chokinghead then
		phys:SetPos(chokinghead:GetPos(), true)
	end

	local otherBone = IsValid(choking) and realPhysNum(choking, 10) or trace.PhysicsBone
	local cons = constraint.Weld(ragdoll, ent, realPhysNum(ragdoll, handNum), otherBone, ent:IsWorld() and 10000 or 0, false, false)
	if not IsValid(cons) then return end

	ragdoll[cooldownKey] = time + 0.5
	ragdoll[consKey] = cons
	cons.choking = choking

	cons:CallOnRemove("fingersback", function()
		if IsValid(ragdoll) and not (side == "R" and ragdoll.ZFakeGrip) then
			SetFingers(ragdoll, side, angle_zero)
		end
	end)

	ragdoll:EmitSound("physics/body/body_medium_impact_soft" .. math.random(1, 7) .. ".wav", 50, math.random(95, 105))
	SetFingers(ragdoll, side, Angle(0, -45, 0))
end

local function HandRelease(ragdoll, side, consKey)
	if IsValid(ragdoll[consKey]) then
		ragdoll[consKey]:Remove()
		ragdoll[consKey] = nil
		SetFingers(ragdoll, side, angle_zero)
	end
end

local function PullBody(ragdoll, hand, angles2, forward)
	local torso = ragdoll:GetPhysicsObjectNum(realPhysNum(ragdoll, 1))
	local dir = angles2:Forward()
	dir:Normalize()

	local force
	if forward then
		force = dir * 2000 * math.max((hand:GetPos() - torso:GetPos()):GetNormalized():Dot(angles2:Forward()) + 0.1, 0) * ragdoll.dtime / 0.015 * ragdoll.power
		force = force * 1 / math.max(torso:GetVelocity():Dot(angles2:Forward()) / 25, 1)
	else
		force = -dir * 1200 * math.min(10 / (hand:GetPos() - torso:GetPos()):Length(), 1) * ragdoll.dtime / 0.015 * ragdoll.power
	end

	hand:ApplyForceCenter(-force)
	torso:ApplyForceCenter(force)
end

-- Витрата лишилась із Z-City, а сам запас простіший: там він рахувався в системі органів
local function UpdateStamina(ply, ragdoll, drain)
	local stamina = ply.ZFakeStamina or STAMINA_MAX
	if zfake_stamina:GetBool() and drain > 0 then
		stamina = stamina - drain
	else
		stamina = stamina + STAMINA_REGEN * ragdoll.dtime
	end
	stamina = math.Clamp(stamina, 0, STAMINA_MAX)
	ply.ZFakeStamina = stamina

	if stamina < 2 then
		ply.HandsStun = CurTime() + 2
	end

	if stamina < 25 and (IsValid(ragdoll.ConsRH) or IsValid(ragdoll.ConsLH)) and (ply.ZFakeNextWarn or 0) < CurTime() then
		ply.ZFakeNextWarn = CurTime() + 3
		ply:PrintMessage(HUD_PRINTCENTER, math.random(2) == 1 and "I'm at my limits here!" or "I can't hold much longer...")
	end
end

-- пальці стискають зброю, як у Z-City: вказівний лишається на спуску
local function SetGrip(ragdoll, armed)
	if ragdoll.ZFakeGrip == armed then return end
	ragdoll.ZFakeGrip = armed

	local ang = armed and Angle(0, -90, 0) or angle_zero
	for i = 2, 4 do
		local bone = ragdoll:LookupBone("ValveBiped.Bip01_R_Finger" .. i .. "1")
		if bone then ragdoll:ManipulateBoneAngles(bone, ang) end
	end
end

local function ControlRagdoll(ply, ragdoll)
	local wep = ply:GetActiveWeapon()
	local armed = hg.HoldsWeapon(wep)
	local handItem = hg.IsHandItem(wep)
	local handBusy = armed or handItem

	local altControls = tobool( ply:GetInfoNum( "zfake_alt_controls", 0 ) )

	local rollLeftKey = altControls and IN_SPEED or IN_MOVELEFT
	local rollRightKey = altControls and IN_WALK or IN_MOVERIGHT
	local grabLeftKey = altControls and IN_MOVELEFT or IN_SPEED
	local grabRightKey = altControls and IN_MOVERIGHT or IN_WALK

	local torsoBone = ragdoll:LookupBone("ValveBiped.Bip01_Spine2")
	if torsoBone and IsValid(ragdoll.bull) and (ragdoll.bull.lastposset or 0) < CurTime() then
		local torsopos = ragdoll:GetBonePosition(torsoBone)
		ragdoll.bull.lastposset = CurTime() + 0.5
		ragdoll.bull:SetPos(torsopos + vector_up * 5)
	end

	ragdoll.dtime = (SysTime() - (ragdoll.lastCallTime or SysTime())) * game.GetTimeScale()
	ragdoll.lastCallTime = SysTime()

	local vellen = ragdoll:GetPhysicsObject():GetVelocity():Length()

	-- у Z-City силу зменшували біль і крововтрата; тут лишилося здоров'я
	ragdoll.power = ply:Health() < ply:GetMaxHealth() * 0.25 and 0.5 or 1

	local inmove = false
	local ragdollcombat = hg.RagdollCombatInUse(ply)
	if not ragdollcombat and ragdoll == ply.FakeRagdoll then
		hg.SetFreemove(ply, false)
	end

	local tracehuy = util_TraceLine({
		start = ply:GetPos(),
		endpos = ply:GetPos() - vector_up * 10,
		filter = { ply, ragdoll },
	})

	local gettingUp = ply.FakeRagdoll ~= ragdoll
	if (tracehuy.Hit or gettingUp) and ((ply.lastFake and ply.lastFake > CurTime()) or gettingUp) and not ply.jumpedfake then
		-- тіло тягнеться до пози гравця: так виглядає підйом і ходьба в режимі combat
		inmove = true

		for i = 0, ragdoll:GetPhysicsObjectCount() - 1 do
			local bone = ragdoll:TranslatePhysBoneToBone(i)
			local bonepos, boneang = ply:GetBonePosition(bone)
			local physobj = ragdoll:GetPhysicsObjectNum(i)
			if bonepos and boneang and IsValid(physobj) then
				local mass = physobj:GetMass() / 5
				local mul = ragdollcombat and 1 or 0.25
				local damp = ragdollcombat and 1 or 0.75

				physobj:Wake()

				if ragdollcombat and ply:KeyDown(IN_JUMP) then
					if not ply.jumpedfake then
						ply.jumpedfake = true
						physobj:ApplyForceCenter(vector_up * 15000)
					end
				else
					ply.jumpedfake = nil
					physobj:ComputeShadowControl({
						secondstoarrive = 0.01,
						pos = bonepos,
						angle = boneang,
						maxangular = 250 * mul * mass,
						maxangulardamp = 100 * damp * mass,
						maxspeed = 250 * mul * mass,
						maxspeeddamp = 100 * damp * mass,
						teleportdistance = 0,
					})
				end
			end
		end

		if gettingUp then return end
	elseif ply:Alive() then
		local headMatrix = ragdoll:GetBoneMatrix(ragdoll:LookupBone("ValveBiped.Bip01_Head1"))

		if not ply:KeyDown(IN_JUMP) then
			ply.jumpedfake = nil
		end

		if ragdollcombat then
			hg.SetFreemove(ply, true)
		end

		if not ragdollcombat and ply:KeyDown( IN_JUMP ) then
			hg.FakeUp( ply, false, false )
		end

		if headMatrix then
			local pos = headMatrix:GetTranslation()

			-- очі виносяться за межі власної голови, бо інакше удари та інструменти влучали б у своє тіло
			if armed then
				pos = util_TraceLine({
					start = pos,
					endpos = pos + ply:GetAimVector() * 10,
					filter = { ply, ragdoll },
					mask = MASK_SOLID,
				}).HitPos
			end

			ply:SetPos(pos)
		end
	end

	-- те, що не може лишитися в руці, могло відмовитись ховатися (наприклад, під час анімації)
	if (ply.ZFakeNextHands or 0) < CurTime() then
		ply.ZFakeNextHands = CurTime() + 0.5
		if not handBusy and (not IsValid(wep) or wep:GetClass() ~= hg.HANDS) then
			hg.GiveHands(ply)
			ply:SelectWeapon(hg.HANDS)
		end
	end

	local aiming = armed and ply.ZFakeAim
	local rifle = armed and hg.IsRifleHold(wep)
	local angles = ply:EyeAngles()

	-- очі дивляться туди, куди гравець
	local att = ragdoll:GetAttachment(ragdoll:LookupAttachment("eyes"))
	if att then
		local _, localAng = WorldToLocal(angles:Forward() * 10000, angles, att.Pos, att.Ang)
		localAng[1] = math.Clamp(localAng[1], -30, 30)
		localAng[2] = math.Clamp(localAng[2], -30, 30)
		ragdoll:SetEyeTarget(localAng:Forward() * 10000)
	end

	-- з телефоном голова дивиться на нього, а тіло лежить вільно: корпус рухає лише E
	if ply:KeyDown(IN_USE) or aiming or ragdollcombat or handItem then
		-- довгу зброю тримають боком, тому корпус розвертається
		local bodyAng = Angle(angles)
		if rifle then
			bodyAng:RotateAroundAxis(bodyAng:Up(), 30)
		end

		if (not handItem or ply:KeyDown(IN_USE)) and not ((ply:KeyDown(rollLeftKey) or ply:KeyDown(rollRightKey))) then
			local angl = Angle(bodyAng)
			if ply:KeyDown(IN_DUCK) then
				angl:RotateAroundAxis(angl:Right(), 30)
			end
			angl:RotateAroundAxis(angl:Forward(), 90)
			angl:RotateAroundAxis(angl:Up(), 90)
			angl:RotateAroundAxis(angl:Forward(), rifle and 120 or 180)
			shadowControl(ragdoll, 1, 0.1, angl, 80, 20)
		end

		local angl = Angle(bodyAng)
		if ply:KeyDown(IN_DUCK) then
			angl:RotateAroundAxis(angl:Right(), -90)
		end
		angl:RotateAroundAxis(angl:Forward(), 90)
		angl:RotateAroundAxis(angl:Up(), 90)
		shadowControl(ragdoll, 10, 0.1, angl, 100, 60)
	end

	local spine = ragdoll:GetPhysicsObjectNum(realPhysNum(ragdoll, 1))
	local rhand = ragdoll:GetPhysicsObjectNum(realPhysNum(ragdoll, 7))
	local lhand = ragdoll:GetPhysicsObjectNum(realPhysNum(ragdoll, 5))

	local angles2 = Angle(angles)
	angles2:RotateAroundAxis(angles2:Right(), 30)

	local forward = ply:KeyDown(IN_FORWARD)
	local back = ply:KeyDown(IN_BACK)
	local staminaDrain = 0

	-- ліва рука тягнеться туди, куди дивишся; зі зброєю ЛКМ стріляє, а рука йде в приціл
	-- з річчю в руці (телефон): ЛКМ тягне ліву руку, лише коли річ її відпустила (ZFakeLeftHandFree),
	-- а ПКМ завжди тягне праву разом із річчю, яка в ній лишається; схопити цією рукою нічого не можна
	local aimArms = armed and (ply:KeyDown(IN_USE) or aiming)
	local reachRight = handItem and ply:KeyDown(IN_ATTACK2)
	if not IsValid(ragdoll.ConsLH) and (aimArms or ply.ZFakeReachLeft or (not handBusy and ply:KeyDown(IN_ATTACK))) then
		local ang2 = Angle(angles)
		ang2:RotateAroundAxis(angles:Right(), aimArms and -20 or 0)
		ang2:RotateAroundAxis(angles:Up(), aimArms and 20 or 10)
		ang2:RotateAroundAxis(angles:Forward(), -45)

		shadowControl(ragdoll, 3, 0.002, ang2, forceArm, forceArm_dump)
		shadowControl(ragdoll, 4, 0.002, ang2, forceArm, forceArm_dump)
		ang2:RotateAroundAxis(ang2:Forward(), 135)
		ang2:RotateAroundAxis(ang2:Up(), 20)
		shadowControl(ragdoll, 5, 0.001, ang2, forceArm * 2, forceArm_dump, lhand:GetPos() + ang2:Forward() * 15 + ((vellen > 150 and ragdoll:GetPhysicsObject():GetVelocity() / 224) or vector_zero), 500, 50)
		if ply:WaterLevel() == 1 then shadowControl(ragdoll, 1, 0.001, nil, nil, nil, lhand:GetPos(), 5, 0) end
	end

	local on_ground = util_TraceLine({
		start = spine:GetPos(),
		endpos = spine:GetPos() - vector_up * 58,
		filter = { ply, ragdoll },
		mask = MASK_SOLID,
	}).Hit

	if forward or back then
		if IsValid(ragdoll.ConsRH) then
			PullBody(ragdoll, ragdoll:GetPhysicsObjectNum(ragdoll.ConsRH.Bone1), angles2, forward)
			if forward then
				staminaDrain = staminaDrain + 0.05 * (ragdoll.staminaRightModifyer or 0.5) * (on_ground and 0.25 or 1)
			end
		end

		if IsValid(ragdoll.ConsLH) then
			PullBody(ragdoll, ragdoll:GetPhysicsObjectNum(ragdoll.ConsLH.Bone1), angles2, forward)
			if forward then
				staminaDrain = staminaDrain + 0.05 * (ragdoll.staminaLeftModifyer or 0.5) * (on_ground and 0.25 or 1)
			end
		end
	end

	-- річ у руці (телефон) тіло тримає перед обличчям, а положення кисті підказує сам SWEP
	if handItem and wep.ZFakeHandTarget and not reachRight then
		local headMatrix = ragdoll:GetBoneMatrix(ragdoll:LookupBone("ValveBiped.Bip01_Head1"))
		if headMatrix then
			local viewAng = angles
			if att then
				viewAng = hg.ClampViewToHead(angles, att.Ang)
				viewAng[3] = angles[3]
			end

			local handPos, handAng = wep:ZFakeHandTarget(headMatrix:GetTranslation(), viewAng)
			shadowControl(ragdoll, 7, HOLD_ARRIVE, handAng, forceArm * 2, forceArm_dump, handPos, HOLD_SPEED, HOLD_DAMP)
			-- передпліччя в одну лінію з кистю: лікоть іде вниз, і зап'ястку не доводиться викручуватись
			shadowControl(ragdoll, 6, HOLD_ARRIVE, handAng, forceArm, forceArm_dump)
		end
	end

	-- права рука; зброю вона наводить у приціл
	if not IsValid(ragdoll.ConsRH) and ((not handBusy and ply:KeyDown(IN_ATTACK2)) or aimArms or reachRight) then
		local ang2 = Angle(angles)
		ang2:RotateAroundAxis(angles:Up(), armed and -10 or 0)
		ang2:RotateAroundAxis(angles:Right(), armed and 10 or 0)
		ang2:RotateAroundAxis(angles:Forward(), -90)

		shadowControl(ragdoll, 2, 0.001, ang2, forceArm, forceArm_dump)
		shadowControl(ragdoll, 6, 0.001, ang2, forceArm, forceArm_dump)

		ang2:RotateAroundAxis(ang2:Forward(), 135)
		ang2:RotateAroundAxis(ang2:Up(), armed and 1 or 20)
		ang2:RotateAroundAxis(ang2:Forward(), armed and 120 or 0)
		shadowControl(ragdoll, 7, 0.001, ang2, forceArm * 2, forceArm_dump, rhand:GetPos() + ang2:Forward() * 15 + ((vellen > 150 and ragdoll:GetPhysicsObject():GetVelocity() / 224) or vector_zero), 500, 50)
		if ply:WaterLevel() == 1 then shadowControl(ragdoll, 1, 0.001, nil, nil, nil, rhand:GetPos(), 5, 0) end
	end

	-- Shift + Alt: обидві руки на голові іншого рагдола
	local choking = (IsValid(ragdoll.ConsRH) and IsValid(ragdoll.ConsRH.choking) and ragdoll.ConsRH.choking)
		or (IsValid(ragdoll.ConsLH) and IsValid(ragdoll.ConsLH.choking) and ragdoll.ConsLH.choking)
	local chokinghead = false

	if not handBusy and ply:KeyDown(grabLeftKey) and ply:KeyDown(grabRightKey) then
		local trace = util_TraceLine({
			start = lhand:GetPos() + lhand:GetAngles():Forward() * 5,
			endpos = rhand:GetPos() + lhand:GetAngles():Forward() * 5,
			filter = ragdoll,
		})
		local ent = trace.Entity

		if IsValid(ent) and ent:IsRagdoll() and trace.PhysicsBone == realPhysNum(ent, 10) then
			choking = ent
			local head = ent:GetPhysicsObjectNum(realPhysNum(ent, 10))
			chokinghead = head

			if IsValid(ragdoll.ConsRH) and not IsValid(ragdoll.ConsRH.choking) then
				rhand:SetPos(head:GetPos())
				ragdoll.cooldownLH = nil
				ragdoll.ConsRH:Remove()
				ragdoll.ConsRH = nil
			end

			if IsValid(ragdoll.ConsLH) and not IsValid(ragdoll.ConsLH.choking) then
				lhand:SetPos(head:GetPos())
				ragdoll.cooldownRH = nil
				ragdoll.ConsLH:Remove()
				ragdoll.ConsLH = nil
			end
		end
	end

	local handsFree = not ply.HandsStun or ply.HandsStun < CurTime()

	-- Shift: ліва рука хапається
	if ply:KeyDown(grabLeftKey) and handsFree then
		if IsValid(ragdoll.ConsLH) then
			staminaDrain = staminaDrain + 0.06 * (ragdoll.staminaLeftModifyer or 0.5) * (IsValid(ragdoll.ConsRH) and 0.35 or 1.25) * (on_ground and 0.25 or 1)
		end
		HandGrab(ply, ragdoll, lhand, 5, "L", "ConsLH", "cooldownLH", "staminaLeftModifyer", choking, chokinghead)
	else
		HandRelease(ragdoll, "L", "ConsLH")
	end

	-- Alt: права рука хапається, якщо в ній нічого немає
	if ply:KeyDown(grabRightKey) and handsFree and not handBusy then
		if IsValid(ragdoll.ConsRH) then
			staminaDrain = staminaDrain + 0.06 * (ragdoll.staminaRightModifyer or 1) * (IsValid(ragdoll.ConsLH) and 0.35 or 1.25) * (on_ground and 0.25 or 1)
		end
		HandGrab(ply, ragdoll, rhand, 7, "R", "ConsRH", "cooldownRH", "staminaRightModifyer", choking, chokinghead)
	else
		HandRelease(ragdoll, "R", "ConsRH")
	end

	SetGrip(ragdoll, handBusy)
	UpdateStamina(ply, ragdoll, staminaDrain)

	if IsValid(ragdoll.ConsLH) and IsValid(ragdoll.ConsRH) and IsValid(ragdoll.ConsLH.choking) and ragdoll.ConsLH.choking == ragdoll.ConsRH.choking then
		if not ragdoll.chokingSound then
			ragdoll:EmitSound("physics/flesh/flesh_impact_hard" .. math.random(3, 6) .. ".wav", 65, math.random(95, 105), 0.7)
			ragdoll.chokingSound = true
		end
	else
		ragdoll.chokingSound = false
	end

	-- у вогні можна перекочуватися, і тоді він поступово згасне
	if not inmove and (ply:KeyDown(rollLeftKey) or ply:KeyDown(rollRightKey)) then
		local angle = spine:GetAngles()
		angle[3] = angle[3] + (ply:KeyDown(rollLeftKey) and 17 or -17)
		shadowControl(ragdoll, 1, 0.001, angle, 490, 90)

		if math.random(100) == 1 then
			ragdoll:Extinguish()
		end
	end

	-- присід: ноги підтягуються, а з вільними руками ще й відповідають на ЛКМ/ПКМ
	if ply:KeyDown(IN_DUCK) then
		local lmb = not handBusy and ply:KeyDown(IN_ATTACK)
		local rmb = not handBusy and ply:KeyDown(IN_ATTACK2)
		local angle = Angle(angles2)
		angle:RotateAroundAxis(angle:Forward(), -90)

		if rmb then
			angle:RotateAroundAxis(angle:Up(), 30)
		end

		angle:RotateAroundAxis(angle:Right(), -15)
		shadowControl(ragdoll, 8, 0.001, angle, 120, 30)

		if rmb then
			angle:RotateAroundAxis(angle:Up(), -30)
		end

		if lmb then
			angle:RotateAroundAxis(angle:Up(), 30)
		end

		angle:RotateAroundAxis(angle:Right(), 30)
		shadowControl(ragdoll, 11, 0.001, angle, 120, 30)

		if lmb then
			angle:RotateAroundAxis(angle:Up(), -30)
		end

		if not rmb then
			angle:RotateAroundAxis(angle:Up(), 90)
		end
		shadowControl(ragdoll, 9, 0.001, angle, 120, 30)
		if not rmb then
			angle:RotateAroundAxis(angle:Up(), -90)
		end
		if not lmb then
			angle:RotateAroundAxis(angle:Up(), 90)
		end
		shadowControl(ragdoll, 12, 0.001, angle, 120, 30)
	end

	-- на великій швидкості тіло безпорадно махає руками й ногами
	local speed = ragdoll:GetVelocity():Length()
	if speed > 350 then
		local mul = (speed - 350) / 750
		local maxangdamp = 500 * mul
		local maxangspeed = 950 * mul
		local rand = 360 * mul
		shadowControl(ragdoll, 2, 0.001, AngleRand(-rand, rand), maxangspeed, maxangdamp)
		shadowControl(ragdoll, 3, 0.001, AngleRand(-rand, rand), maxangspeed, maxangdamp)
		shadowControl(ragdoll, 4, 0.001, AngleRand(-rand, rand), maxangspeed * 2, maxangdamp)
		shadowControl(ragdoll, 5, 0.001, AngleRand(-rand, rand), maxangspeed * 2, maxangdamp)
		shadowControl(ragdoll, 6, 0.001, AngleRand(-rand, rand), maxangspeed * 2, maxangdamp)
		shadowControl(ragdoll, 7, 0.001, AngleRand(-rand, rand), maxangspeed * 2, maxangdamp)
		shadowControl(ragdoll, 8, 0.001, AngleRand(-rand, rand), maxangspeed, maxangdamp)
		shadowControl(ragdoll, 9, 0.001, AngleRand(-rand, rand), maxangspeed, maxangdamp)
		shadowControl(ragdoll, 10, 0.001, AngleRand(-rand, rand), maxangspeed / 4, maxangdamp)
		shadowControl(ragdoll, 11, 0.001, AngleRand(-rand, rand), maxangspeed, maxangdamp)
		shadowControl(ragdoll, 12, 0.001, AngleRand(-rand, rand), maxangspeed, maxangdamp)
	end
end

hook.Add("Think", "ZFake_Control", function()
	hg.humans_cached = player_GetHumans()

	for ply, ragdoll in pairs(hg.ragdollFake) do
		if IsValid(ply) and IsValid(ragdoll) then
			ControlRagdoll(ply, ragdoll)
		else
			hg.ragdollFake[ply] = nil
		end
	end
end)
