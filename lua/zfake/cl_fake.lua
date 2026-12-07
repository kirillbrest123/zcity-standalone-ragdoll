local hg = ZFake

local zfake_cshs = CreateClientConVar("zfake_cshs", "0", true, false, "The camera always follows the ragdoll's head", 0, 1)
local zfake_thirdperson = CreateClientConVar("zfake_thirdperson", "0", true, false, "Third-person camera while ragdolled", 0, 1)
local zfake_view_guns = CreateClientConVar("zfake_view_guns", "0", true, false, "In your own view, show the gun in the ragdoll's hand as its first-person model", 0, 1)

local vecUpX, vecUpY, vecUpZ = Vector(1, 0, 0), Vector(0, 1, 0), Vector(0, 0, 1)
local vecFull, vecSmall = Vector(1, 1, 1), Vector(0.01, 0.01, 0.01)
local defaultColor = Vector(62 / 255, 88 / 255, 106 / 255)
local HAND_ITEM_MAX_LOOK = 25

local lply
local follow
local fakeTimer
local deathSeen = false
local deathlerp = 0

local function LerpK(lerp)
	local ft = math.Clamp(1 - math.exp(-0.5 * RealFrameTime() * game.GetTimeScale()), 0, 0.02)
	return math.Clamp(lerp * ft * 150, 0, 1)
end

local function EyesAngle(ent)
	local att = ent:GetAttachment(ent:LookupAttachment("eyes"))
	if att then return att.Ang, att.Pos end

	local head = ent:LookupBone("ValveBiped.Bip01_Head1")
	local matrix = head and ent:GetBoneMatrix(head)
	if matrix then return matrix:GetAngles(), matrix:GetTranslation() end
end

-- ===== Миша =====
-- Працює лише поки камера на тілі, щоб не чіпати звичайну мишу, машини й телефон.
-- Кватерніони дають вільне обертання тілом, зокрема нахил убік, який Z-City зве roll.
hook.Add("InputMouseApply", "ZFake_Mouse", function(cmd, x, y, angle)
	if not IsValid(follow) then
		if not IsValid(lply) or not lply.fakeangles then return end
		lply.fakeangles = nil
		angle.roll = 0
		angle.pitch = math.Clamp(math.NormalizeAngle(angle.pitch), -89, 89)
		cmd:SetViewAngles(angle)
		return true
	end

	-- поки на телефоні ввімкнено курсор, миша належить йому, а камера стоїть
	if ZPH and ZPH.CursorOn and IsValid(ZPH.Phone) then return end

	if not EyesAngle(follow) then return end

	angle.roll = math.NormalizeAngle(angle.roll)

	local huy = follow:GetVelocity():Dot(angle:Right()) / 1500
	local gettingUp = lply.gettingup ~= nil

	-- сам вирівнює нахил, поки гравець не крутить камеру навмисно
	if math.abs(angle.roll) < 60 then
		local level = Angle(angle)
		level.roll = 0
		angle = LerpAngle(LerpK(gettingUp and 0.1 or 0.01), angle, level)
	end

	local q = Quaternion():SetAngle(angle)
	local q_pitch = Quaternion():SetAngleAxis(y / 50, vecUpY)
	local q_yaw = Quaternion():SetAngleAxis(-x / 50, vecUpZ)
	local q_roll = Quaternion():SetAngleAxis(huy + x / 50 * math.abs(angle.pitch / 90), vecUpX)

	q = q * q_pitch * q_yaw * q_roll

	local newAng = q:Angle()
	angle.pitch = newAng.p
	angle.yaw = newAng.y
	angle.roll = newAng.r

	if not lply:Alive() then angle.roll = 0 end

	cmd:SetViewAngles(angle)
	lply.fakeangles = angle

	return true
end)

-- ===== Камера =====
local function RagdollEye(ent, aim)
	local bone = ent:LookupBone("ValveBiped.Bip01_Neck1") or ent:LookupBone("ValveBiped.Bip01_Head1")
	local head = bone and ent:GetBoneMatrix(bone)
	if not head then return end

	local eyeAng = aim:Forward():Angle()
	eyeAng.r = aim.r

	local headAng = head:GetAngles()
	return head:GetTranslation() + eyeAng:Up() * 2 + headAng:Right() * 4 + headAng:Forward() * 4
end

local function InThirdPerson(ply)
	return zfake_thirdperson:GetBool() or hg.RagdollCombatInUse(ply) or (fakeTimer and fakeTimer > CurTime())
end

hook.Add("CalcView", "ZFake_View", function(ply, origin, angles, fov)
	if not IsValid(follow) or GetViewEntity() ~= ply then return end

	if not ply:Alive() then
		fakeTimer = fakeTimer or CurTime() + 30
		if fakeTimer < CurTime() or ply:KeyPressed(IN_RELOAD) or ply:KeyPressed(IN_ATTACK) or ply:KeyPressed(IN_ATTACK2) then
			follow = nil
			return
		end
	end

	local attAng = EyesAngle(follow)
	if not attAng then return end
	attAng = Angle(attAng)
	attAng:Normalize()

	local oldangles = Angle(angles)
	local angEye = hg.ClampViewToHead(angles, attAng)
	angEye[3] = ply.fakeangles and ply.fakeangles[3] or 0

	-- без E чи прицілу камера повертається слідом за головою; швидке падіння теж забирає керування
	-- телефон теж тримає камеру: інакше екран гойдався б разом із головою
	local steady = ply:KeyDown(IN_USE) or hg.IsAiming(ply) or hg.IsHandItem(ply:GetActiveWeapon())
	local followHead = zfake_cshs:GetBool() or not steady or follow:GetVelocity():Length() > 350
	deathlerp = Lerp(LerpK(0.1), deathlerp, (followHead and not ply.gettingup) and 1 or 0)

	local pos = RagdollEye(follow, attAng) or origin

	local view = {
		fov = fov,
		znear = 1,
		drawviewer = false,
		angles = LerpAngle(deathlerp, angEye, attAng),
		origin = pos,
	}

	if InThirdPerson(ply) then
		local eye = ply:EyeAngles()
		local offset = eye:Forward() * -60 + eye:Right() * 15
		local tr = util.TraceLine({
			start = pos,
			endpos = pos + offset,
			filter = { ply, follow },
			mask = MASK_SOLID,
		})
		view.origin = tr.HitPos - offset:GetNormalized() * 5
		view.angles = eye
	end

	view.angles:Add(ply:GetViewPunchAngles() * 0.2)

	-- телефон у руці тіла не зникає з кадру: рука може не дотягтися туди, куди дивишся
	if steady and not InThirdPerson(ply) and hg.IsHandItem(ply:GetActiveWeapon()) then
		local bone = follow:LookupBone("ValveBiped.Bip01_R_Hand")
		local hand = bone and follow:GetBoneMatrix(bone)
		if hand then
			local toHand = (hand:GetTranslation() - view.origin):GetNormalized()
			local forward = view.angles:Forward()
			local off = math.deg(math.acos(math.Clamp(forward:Dot(toHand), -1, 1)))
			if off > HAND_ITEM_MAX_LOOK then
				view.angles:RotateAroundAxis(forward:Cross(toHand):GetNormalized(), off - HAND_ITEM_MAX_LOOK)
			end
		end
	end

	-- наприкінці підйому камера повертається до звичайного напрямку
	if ply.gettingup and (ply.gettingup + 1 - CurTime()) > 0 then
		local k = 1 - (ply.gettingup + 1 - CurTime())
		view.angles = LerpAngle(math.max(k - 0.5, 0) * 2, view.angles, oldangles)
	end

	return view
end)

-- Приціл на екрані збігається зі зброєю лише тоді, коли камера дивиться туди ж, куди й вона
hook.Add("HUDShouldDraw", "ZFake_Crosshair", function(name)
	if name == "CHudCrosshair" and IsValid(lply) and hg.IsFaking(lply) and not hg.IsAiming(lply) then
		return false
	end
end)

-- Усе видно в руці тіла, тому вид від першої особи не малюється, поки тіло не зникне.
-- DrawViewModel на сервері не годиться: зміна зброї знову вмикає показ.
hook.Add("PreDrawViewModel", "ZFake_NoViewModel", function(_, ply)
	if IsValid(ply) and IsValid(ply.FakeRagdoll) then return true end
end)

hook.Add("PreDrawPlayerHands", "ZFake_NoViewHands", function(_, _, ply)
	if IsValid(ply) and IsValid(ply.FakeRagdoll) then return true end
end)

-- ===== Плавний підйом =====
local function SmoothUnfake(ent, ply)
	if not ply.gettingup or (ply.gettingup + 1 - CurTime()) <= 0 then return end

	ply:SetupBones()
	local k = math.Clamp(1 - (ply.gettingup + 0.8 - CurTime()) / 0.8, 0, 1)

	for i = 0, ent:GetBoneCount() - 1 do
		local m1 = ent:GetBoneMatrix(i)
		local m2 = ply:GetBoneMatrix(i)

		if m1 and m2 then
			local q1 = Quaternion()
			q1:SetMatrix(m1)
			local q2 = Quaternion()
			q2:SetMatrix(m2)

			local newmat = Matrix()
			newmat:SetTranslation(LerpVector(k, m1:GetTranslation(), m2:GetTranslation()))
			newmat:SetAngles(q1:SLerp(q2, k):Angle())
			newmat:SetScale(m1:GetScale())

			ent:SetBoneMatrix(i, newmat)
		end
	end
end

-- ===== Вигляд тіла =====
-- Outfitter міняє модель лише на клієнтах, а сервер робить тіло зі своєю моделлю,
-- тому поверх кісток рагдола малюється та модель, яку клієнт бачить на гравці.
local function OutfitModel(ply)
	local mdl = ply.enforce_model or ply:GetModel()
	if isstring(mdl) and mdl ~= "" and util.IsValidModel(mdl) then return mdl end
end

local function RemoveLook(rag)
	if IsValid(rag.ZFakeLook) then rag.ZFakeLook:Remove() end
	rag.ZFakeLook = nil
end

local function SetupLook(rag, ply)
	local mdl = OutfitModel(ply)
	if not mdl or mdl == rag:GetModel() then return end

	local look = ClientsideModel(mdl, RENDERGROUP_OPAQUE)
	if not IsValid(look) then return end

	look:SetNoDraw(true)
	look:SetSkin(ply:GetSkin())
	for _, bg in ipairs(ply:GetBodyGroups()) do
		look:SetBodygroup(bg.id, ply:GetBodygroup(bg.id))
	end
	look.GetPlayerColor = function()
		return IsValid(rag) and rag:GetNWVector("PlayerColor", defaultColor) or defaultColor
	end
	look:SetParent(rag)
	look:AddEffects(EF_BONEMERGE)
	look:AddEffects(EF_BONEMERGE_FASTCULL)

	rag.ZFakeLook = look
	rag:CallOnRemove("ZFakeLook", RemoveLook)
end

hook.Add( "Think", "ZFake_FixLookUnparent", function()
	for _, ply in player.Iterator() do
		local rag = ply.ZFakeRag
		if not IsValid( rag ) then
			rag = ply:GetNWEntity( "RagdollDeath" )
		end
		if not IsValid( rag ) then continue end
		local look = rag.ZFakeLook
		if not IsValid( look ) then continue end
		if look:GetParent() == rag then continue end
		look:SetParent( rag )
	end
end)

-- ===== Зброя в руці тіла =====
-- Сама зброя прив'язана до гравця, який у цей час невидимий, тому в руці тіла малюються її копії.
-- Модель від першої особи не повна: у ній немає граней, яких гравець ніколи не бачить, і збоку чи знизу
-- вона рветься. Тому вона лише для власних очей, а всі інші види бачать цілу модель для світу.
local HAND_BONE = "ValveBiped.Bip01_R_Hand"
local LEFT_HAND_BONE = "ValveBiped.Bip01_L_Hand"
local MUZZLE_NAMES = { "muzzle", "1" }
local BAKED_ARM_BONE = { "arm", "hand", "finger", "clavicle", "wrist", "ulna" }
-- нижче цього в просторі моделі від першої особи кістка вже за межами кадру
local HIDDEN_BONE_Z = -15
-- у стандартних гвинтівках кисть приблизно на такій відстані від дула
local GRIP_BEHIND_MUZZLE = 26
local mirror = Matrix()
mirror:Scale(Vector(1, -1, 1))

local function RemoveGun(rag)
	if IsValid(rag.ZFakeGun) then rag.ZFakeGun:Remove() end
	if IsValid(rag.ZFakeViewGun) then rag.ZFakeViewGun:Remove() end
	rag.ZFakeGun, rag.ZFakeViewGun = nil, nil
end

-- Модель зі старих наборів зброї містить руки в собі, а c_ моделі та SWEP.UseHands їх не мають
local function HideBakedArms(gun, mdl, wep)
	if wep.UseHands or string.GetFileFromFilename(mdl):sub(1, 2) == "c_" then return end

	for bone = 0, gun:GetBoneCount() - 1 do
		local name = string.lower(gun:GetBoneName(bone) or "")
		for _, part in ipairs(BAKED_ARM_BONE) do
			if name:find(part, 1, true) then
				gun:ManipulateBoneScale(bone, vector_origin)
				break
			end
		end
	end
end

-- Дуло в просторі моделі. Вид від першої особи дивиться вздовж +X, тож точка, що дивиться
-- кудись інде, дулом не є.
local function ModelMuzzle(gun)
	for _, name in ipairs(MUZZLE_NAMES) do
		local id = gun:LookupAttachment(name)
		local att = id > 0 and gun:GetAttachment(id)
		if att and att.Ang:Forward().x > 0.7 then return att end
	end
end

-- Кисть моделі в її просторі. Дзеркальну модель гра показує відбитою, тому і кисть відбиваємо.
local function GunHand(gun)
	local m = gun:GetBoneMatrix(gun.ZFakeHand)
	if not m then return end

	local pos, ang = m:GetTranslation(), m:GetAngles()
	if gun.ZFakeFlip then
		local f, u = ang:Forward(), ang:Up()
		f.y, u.y, pos.y = -f.y, -u.y, -pos.y
		ang = f:AngleEx(u)
	end
	return pos, ang
end

-- Як модель у спокої лежить відносно кисті тіла. Ствол дивиться туди, куди летять кулі (hg.Muzzle).
local function AlignGun(gun, rag)
	gun:SetPos(vector_origin)
	gun:SetAngles(angle_zero)
	gun:SetupBones()

	local handPos, handAng = GunHand(gun)
	local bone = rag:LookupBone(HAND_BONE)
	local bodyHand = bone and rag:GetBoneMatrix(bone)
	local grip = rag:GetAttachment(rag:LookupAttachment("anim_attachment_RH"))
	if not (handPos and bodyHand and grip) then return false end

	local _, gripAng = WorldToLocal(grip.Pos, grip.Ang, bodyHand:GetTranslation(), bodyHand:GetAngles())
	local muzzle = ModelMuzzle(gun)
	local pos, ang

	if gun.ZFakeFlip or gun.ZFakeNoHand then
		-- Опора дає лише місце хвату, а поворот задають ствол і верх моделі. У дзеркальної моделі
		-- руку, що тримає зброю, анімовано як ліву, і її осі не збігаються з правою.
		local f = muzzle and muzzle.Ang:Forward() or Vector(1, 0, 0)
		if gun.ZFakeFlip then f.y = -f.y end

		-- Головна кістка часто лежить на самому краю зброї, тому хват відраховуємо від дула
		local anchor = handPos
		if gun.ZFakeNoHand and muzzle then
			local tip = Vector(muzzle.Pos)
			if gun.ZFakeFlip then tip.y = -tip.y end
			anchor = tip - f * GRIP_BEHIND_MUZZLE
		end

		pos, ang = WorldToLocal(vector_origin, angle_zero, anchor, f:AngleEx(vector_up))
		pos, ang = LocalToWorld(pos, ang, vector_origin, gripAng)
	else
		pos, ang = WorldToLocal(vector_origin, angle_zero, handPos, handAng)
		if muzzle then
			local _, barrelLocal = WorldToLocal(vector_origin, muzzle.Ang, handPos, handAng)
			local from, to = barrelLocal:Forward(), gripAng:Forward()
			local dot = from:Dot(to)
			if dot > 0.7 and dot < 0.9999 then
				local fix = Angle(0, 0, 0)
				fix:RotateAroundAxis(from:Cross(to):GetNormalized(), math.deg(math.acos(dot)))
				pos, ang = LocalToWorld(pos, ang, vector_origin, fix)
			end
		end
	end

	gun.ZFakeIdlePos, gun.ZFakeIdleAng = handPos, handAng
	gun.ZFakeAlignPos, gun.ZFakeAlignAng = pos, ang
	return true
end

-- Кістка, за яку модель тримають. У дробовика, арбалета, RPG і гравіпушки зброю тримає ліва рука,
-- а права висить нижче кадру, тому їх тримаємо за головну кістку самої зброї.
local function HoldingBone(gun)
	gun:SetPos(vector_origin)
	gun:SetAngles(angle_zero)
	gun:SetupBones()

	local hand = gun:LookupBone(gun.ZFakeFlip and LEFT_HAND_BONE or HAND_BONE)
	local m = hand and gun:GetBoneMatrix(hand)
	if m and m:GetTranslation().z > HIDDEN_BONE_Z then return hand, false end

	for bone = 0, gun:GetBoneCount() - 1 do
		m = gun:GetBoneMatrix(bone)
		if m and m:GetTranslation().z > HIDDEN_BONE_Z and not (gun:GetBoneName(bone) or ""):find("Bip01", 1, true) then
			return bone, true
		end
	end
end

local function CreateViewGun(wep, rag)
	local mdl = wep:GetWeaponViewModel()
	if not isstring(mdl) or mdl == "" then mdl = wep.ViewModel end
	if not isstring(mdl) or mdl == "" then return end

	local gun = ClientsideModel(mdl, RENDERGROUP_OPAQUE)
	if not IsValid(gun) then return end

	gun:SetNoDraw(true)
	gun.ZFakeFlip = wep.ViewModelFlip == true
	local idle = gun:SelectWeightedSequence(ACT_VM_IDLE)
	gun.ZFakeIdle = (idle and idle >= 0) and idle or 0
	gun:SetSequence(gun.ZFakeIdle)
	gun:SetCycle(0)
	gun.ZFakeHand, gun.ZFakeNoHand = HoldingBone(gun)

	if not gun.ZFakeHand or not AlignGun(gun, rag) then
		gun:Remove()
		return
	end

	HideBakedArms(gun, mdl, wep)
	return gun
end

local function CreateWorldGun(wep, rag)
	local mdl = wep:GetWeaponWorldModel()
	if not isstring(mdl) or mdl == "" then mdl = wep.WorldModel end
	if not isstring(mdl) or mdl == "" then return end

	local gun = ClientsideModel(mdl, RENDERGROUP_OPAQUE)
	if not IsValid(gun) then return end

	gun:SetNoDraw(true)
	if gun:LookupBone(HAND_BONE) then
		gun:SetParent(rag)
		gun:AddEffects(EF_BONEMERGE)
		gun:AddEffects(EF_BONEMERGE_FASTCULL)
	else
		-- у моделі немає кістки руки: кріпиться до точки хвату
		gun:SetParent(rag, rag:LookupAttachment("anim_attachment_RH"))
		gun:SetLocalPos(vector_origin)
		gun:SetLocalAngles(angle_zero)
	end
	gun:SetSkin(wep:GetSkin())
	return gun
end

-- Зброя Z-City (аддон zcity_weapons) малює свою справжню модель сама, у кисті тіла
local function OwnGun(wep)
	return IsValid(wep) and wep.ishgweapon == true and ZCW and ZCW.DrawInRagdoll ~= nil
end

local function UpdateGun(rag, ply)
	local wep = ply:GetActiveWeapon()
	-- телефон малює себе сам
	if not hg.HoldsWeapon(wep) or OwnGun(wep) then wep = nil end
	if rag.ZFakeGunWep == wep then return end

	RemoveGun(rag)
	rag.ZFakeGunWep = wep
	if not wep then return end

	rag.ZFakeGun = CreateWorldGun(wep, rag)
	rag:CallOnRemove("ZFakeGun", RemoveGun)
end

-- Той самий кадр анімації, що в справжньої зброї: постріл і перезарядка видно в руці тіла
local function AnimateGun(gun, ply)
	local vm = ply:GetViewModel()
	if IsValid(vm) and vm:GetModel() == gun:GetModel() then
		gun:SetSequence(vm:GetSequence())
		gun:SetCycle(vm:GetCycle())
	else
		gun:SetSequence(gun.ZFakeIdle)
		gun:SetCycle(0)
	end
end

local function DrawViewGun(rag, ply, gun)
	local bone = rag:LookupBone(HAND_BONE)
	local bodyHand = bone and rag:GetBoneMatrix(bone)
	if not bodyHand then return end

	-- Спершу модель у початку координат, щоб дізнатися, де в цьому кадрі анімації її кисть,
	-- а потім кисть моделі ставимо в кисть тіла. Відбиття заважало б це прочитати.
	AnimateGun(gun, ply)
	if gun.ZFakeFlip then gun:DisableMatrix("RenderMultiply") end
	gun:SetPos(vector_origin)
	gun:SetAngles(angle_zero)
	gun:InvalidateBoneCache()
	gun:SetupBones()

	local handPos, handAng = GunHand(gun)
	if not handPos then return end

	local pos, ang = WorldToLocal(vector_origin, angle_zero, handPos, handAng)
	pos, ang = LocalToWorld(pos, ang, gun.ZFakeIdlePos, gun.ZFakeIdleAng)
	pos, ang = LocalToWorld(pos, ang, gun.ZFakeAlignPos, gun.ZFakeAlignAng)
	pos, ang = LocalToWorld(pos, ang, bodyHand:GetTranslation(), bodyHand:GetAngles())

	gun:SetPos(pos)
	gun:SetAngles(ang)
	if gun.ZFakeFlip then
		gun:EnableMatrix("RenderMultiply", mirror)
		render.CullMode(MATERIAL_CULLMODE_CW)
	end
	gun:InvalidateBoneCache()
	gun:SetupBones()
	gun:DrawModel()
	if gun.ZFakeFlip then render.CullMode(MATERIAL_CULLMODE_CCW) end
end

local function DrawGun(rag, ply, ownEyes)
	rag:SetupBones()

	-- Модель від першої особи вмикається в налаштуваннях (zfake_view_guns) і створюється лише тоді.
	-- false: ця зброя її не має, і пробувати знову не варто.
	if ownEyes and ply == lply and zfake_view_guns:GetBool() and IsValid(rag.ZFakeGunWep) then
		if rag.ZFakeViewGun == nil then rag.ZFakeViewGun = CreateViewGun(rag.ZFakeGunWep, rag) or false end
		if rag.ZFakeViewGun then
			DrawViewGun(rag, ply, rag.ZFakeViewGun)
			return
		end
	end

	if IsValid(rag.ZFakeGun) then
		rag.ZFakeGun:DrawModel()
	end
end

-- ===== Голова =====
-- Камера від першої особи сидить у голові, яка закривала б огляд. Ховаємо голову лише на час цього
-- малювання і лише коли камера справді в ній: у всіх інших видах (тінь, дзеркало, чужа камера,
-- аддон третьої особи, селфі з телефона) вона на місці.
local HEAD_BONE = "ValveBiped.Bip01_Head1"
local HEAD_HIDE_DIST = 10

local function CameraInHead(rag)
	if ZPH and ZPH.CameraRendering then return false end
	local bone = rag:LookupBone(HEAD_BONE)
	local head = bone and rag:GetBoneMatrix(bone)
	if not head then return false end
	return EyePos():DistToSqr(head:GetTranslation()) < HEAD_HIDE_DIST * HEAD_HIDE_DIST
end

local function SetHeadScale(rag, scale)
	rag:InvalidateBoneCache()
	local bone = rag:LookupBone(HEAD_BONE)
	if bone then rag:ManipulateBoneScale(bone, scale) end

	local look = rag.ZFakeLook
	if IsValid(look) then
		-- копія кешує кістки окремо від тіла: без цього лишалась би голова з попереднього кадру
		look:InvalidateBoneCache()
		bone = look:LookupBone(HEAD_BONE)
		if bone then look:ManipulateBoneScale(bone, scale) end
	end
end

local function DrawRagdoll(rag, flags)
	local ply = rag.ZFakeOwner
	local hideHead = CameraInHead(rag)
	if hideHead then SetHeadScale(rag, vecSmall) end

	if IsValid(ply) then
		UpdateGun(rag, ply)
		if ply.gettingup then
			rag:SetupBones()
			SmoothUnfake(rag, ply)
		end
	end

	local look = rag.ZFakeLook
	if IsValid(look) then
		rag:SetupBones()
		look:DrawModel()
	else
		rag:DrawModel(flags)
	end

	if IsValid(ply) then
		DrawGun(rag, ply, hideHead)

		-- сам гравець невидимий, тому річ у руці тіла малюємо звідси
		local wep = ply:GetActiveWeapon()
		if ZCW and ZCW.DrawInRagdoll then
			rag:SetupBones()
			ZCW.DrawInRagdoll(rag, ply, wep)
		end
		if hg.IsHandItem(wep) and wep.DrawWorldModel then
			rag:SetupBones()
			wep:DrawWorldModel()
		end
	end

	-- кістки відновлюємо вже після зброї: новий розрахунок втратив би плавний підйом (SmoothUnfake)
	if hideHead then SetHeadScale(rag, vecFull) end
end

local function SetupRagdoll(rag, ply)
	if rag.ZFakeOwner == ply then return end
	rag.ZFakeOwner = ply
	rag.ply = ply

	-- матеріали PlayerColor беруть колір звідси
	rag.GetPlayerColor = function(self) return self:GetNWVector("PlayerColor", defaultColor) end

	SetupLook(rag, ply)
	rag.RenderOverride = DrawRagdoll

	-- сліди від куль і крові переходять на тіло та назад
	if not rag.DecalTransferDone then
		rag:SnatchModelInstance(ply)
		rag.DecalTransferDone = true
	end
end

-- ===== Відстеження стану =====
net.Receive("ZFake_Up", function()
	local ply = net.ReadEntity()
	if IsValid(ply) then ply.gettingup = CurTime() end
end)

hook.Add("EntityRemoved", "ZFake_DecalsBack", function(ent)
	local ply = ent.ZFakeOwner
	if IsValid(ply) and ent.DecalTransferDone then
		ply:SnatchModelInstance(ent)
	end
end)

local function TrackPlayer(ply)
	local rag = ply:GetNWEntity("FakeRagdoll")
	rag = IsValid(rag) and rag or nil

	if ply.ZFakeRag == rag then return end
	ply.ZFakeRag = rag

	if rag then
		ply.FakeRagdoll = rag
		ply.gettingup = nil
		SetupRagdoll(rag, ply)
		if ply == lply then
			follow = rag
			fakeTimer = nil
		end
	else
		ply.FakeRagdoll = nil
		ply.gettingup = nil
		if ply == lply and ply:Alive() then
			follow = nil
		end
	end
end

-- Z-City робив це через SetNWVarProxy, але опитування не губить гравців, що зайшли пізніше
hook.Add("Think", "ZFake_Track", function()
	lply = LocalPlayer()
	if not IsValid(lply) then return end

	for _, ply in player.Iterator() do
		TrackPlayer(ply)
	end

	-- смерть у рагдолі: 5 секунд камера лишається збоку від тіла
	if lply:Alive() then
		deathSeen = false
		fakeTimer = nil
		if IsValid(follow) and follow ~= lply.FakeRagdoll then follow = nil end
	elseif not deathSeen then
		local corpse = lply:GetNWEntity("RagdollDeath")
		if IsValid(corpse) then
			deathSeen = true
			follow = corpse
			fakeTimer = CurTime() + 5
			SetupRagdoll(corpse, lply)
		end
	end
end)
