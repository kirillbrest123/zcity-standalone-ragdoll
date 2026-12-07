local hg = ZFake

hg.HANDS = "zfake_hands"

hg.IdealMassPlayer = {
	["ValveBiped.Bip01_Pelvis"] = 12.775918006897,
	["ValveBiped.Bip01_Spine1"] = 24.36336517334,
	["ValveBiped.Bip01_Spine2"] = 24.36336517334,
	["ValveBiped.Bip01_R_UpperArm"] = 3.4941370487213,
	["ValveBiped.Bip01_L_UpperArm"] = 3.441034078598,
	["ValveBiped.Bip01_L_Forearm"] = 1.7655730247498,
	["ValveBiped.Bip01_L_Hand"] = 1.0779889822006,
	["ValveBiped.Bip01_R_Forearm"] = 1.7567429542542,
	["ValveBiped.Bip01_R_Hand"] = 1.0214320421219,
	["ValveBiped.Bip01_R_Thigh"] = 10.212161064148,
	["ValveBiped.Bip01_R_Calf"] = 4.9580898284912,
	["ValveBiped.Bip01_Head1"] = 5.169750213623,
	["ValveBiped.Bip01_L_Thigh"] = 10.213202476501,
	["ValveBiped.Bip01_L_Calf"] = 4.9809679985046,
	["ValveBiped.Bip01_L_Foot"] = 2.3848159313202,
	["ValveBiped.Bip01_R_Foot"] = 2.3848159313202,
}

local zfake_combat = CreateConVar("zfake_combat", "0", { FCVAR_ARCHIVE, FCVAR_NOTIFY, FCVAR_REPLICATED },
	"Ragdoll combat mode: walking and running while ragdolled", 0, 1)

-- Гравець лежить. Під час підйому (ще 1 с після fake) уже ні: тоді він знову ходить і міняє зброю.
function hg.IsFaking(ply)
	if not IsValid(ply.FakeRagdoll) then return false end
	return SERVER or not ply.gettingup
end

function hg.RagdollCombatInUse(ply)
	return zfake_combat:GetBool() and IsValid(ply.FakeRagdoll)
end

-- Лежачи погляд не відвертається від голови більше ніж на 90 градусів. Це рахують і камера,
-- і рука з телефоном, щоб він не зникав із кадру, коли голова вже не може повернутися далі.
function hg.ClampViewToHead(ang, headAng)
	local head = Angle(headAng)
	head:Normalize()
	local view = Angle(ang)
	view:Normalize()

	local _, relative = WorldToLocal(vector_origin, view, vector_origin, head)
	relative:Normalize()
	relative[1] = math.Clamp(relative[1], -90, 90)
	relative[2] = math.Clamp(relative[2], -90, 90)

	local _, clamped = LocalToWorld(vector_origin, relative, vector_origin, head)
	clamped:Normalize()
	return clamped
end

function hg.GetCurrentCharacter(ply)
	if not IsValid(ply) then return end
	return IsValid(ply.FakeRagdoll) and ply.FakeRagdoll or ply
end

-- Тіло гравця лежить у рагдолі, тому шматок для ходьби порожній: інакше noclip тягнув би камеру,
-- а клавіші все одно лишаються видимими для KeyDown.
hook.Add("StartCommand", "ZFake_Keys", function(ply, cmd)
	if not hg.IsFaking(ply) then
		ply.ZFakeAim = nil
		ply.ZFakeReachLeft = nil
		return
	end

	if not zfake_combat:GetBool() then
		cmd:ClearMovement()
	end

	local wep = ply:GetActiveWeapon()

	-- Зі зброєю ПКМ означає приціл. До самої зброї вона не доходить: рушій дає їй перевагу
	-- над пострілом, і пістолет за затиснутої ПКМ мовчить.
	-- Просто прибрати клавішу не можна: на клієнті цей хук виконується до відправки команди,
	-- і сервер її вже не побачив би. Тому вона їде на сервер у вільному біті IN_BULLRUSH.
	if hg.HoldsWeapon(wep) then
		if cmd:KeyDown(IN_ATTACK2) then
			cmd:RemoveKey(IN_ATTACK2)
			cmd:AddKey(IN_BULLRUSH)
		end
		ply.ZFakeAim = cmd:KeyDown(IN_BULLRUSH)
	else
		ply.ZFakeAim = nil
	end

	-- Річ у руці сама вирішує, чи ЛКМ зараз її (на телефоні натискання на екран). Якщо ні, клавіша
	-- їде на сервер у вільному біті IN_GRENADE1 і тягне ліву руку, а саму річ не чіпає.
	if hg.IsHandItem(wep) then
		if CLIENT and wep.ZFakeLeftHandFree and wep:ZFakeLeftHandFree() and cmd:KeyDown(IN_ATTACK) then
			cmd:RemoveKey(IN_ATTACK)
			cmd:AddKey(IN_GRENADE1)
		end
		ply.ZFakeReachLeft = cmd:KeyDown(IN_GRENADE1)
	else
		ply.ZFakeReachLeft = nil
	end
end)

hook.Add("PlayerFootstep", "ZFake_Silent", function(ply)
	if IsValid(ply.FakeRagdoll) then return true end
end)

hook.Add("PlayerNoClip", "ZFake_NoNoclip", function(ply)
	if hg.IsFaking(ply) then return false end
end)

-- ===== Зброя в руці тіла =====
-- Усе інше лишається в руці. Цьому потрібен вид від першої особи або це просто порожні руки.
hg.NoHold = {
	[hg.HANDS] = true,
	weapon_fists = true,
	gmod_camera = true,
	none = true,
}

-- Річ, а не зброя (SWEP.ZFakeInHand, наприклад телефон): лишається в руці тіла й працює далі,
-- а ЛКМ і ПКМ належать їй самій. Сама малює себе в руці (DrawWorldModel) і може підказати,
-- де тримати кисть (ZFakeHandTarget).
function hg.IsHandItem(wep)
	return IsValid(wep) and wep.ZFakeInHand == true
end

function hg.HoldsWeapon(wep)
	return IsValid(wep) and not hg.NoHold[wep:GetClass()] and wep.ZFakeInHand ~= true
end

local rifleHolds = {
	ar2 = true, smg = true, shotgun = true, crossbow = true, rpg = true, physgun = true,
}

function hg.IsRifleHold(wep)
	return rifleHolds[wep:GetHoldType()] == true
end

-- ПКМ або E підводять руки в приціл
function hg.IsAiming(ply)
	return hg.HoldsWeapon(ply:GetActiveWeapon()) and (ply.ZFakeAim or ply:KeyDown(IN_USE))
end

hook.Add("PlayerSwitchWeapon", "ZFake_Weapons", function(ply, oldWep, newWep)
	if not hg.IsFaking(ply) or not IsValid(newWep) then return end
	local class = newWep:GetClass()
	if class ~= hg.HANDS and hg.NoHold[class] then return true end
end)

hook.Add("PhysgunPickup", "ZFake_OwnBody", function(ply, ent)
	if ent == ply.FakeRagdoll then return false end
end)

-- Звідки й куди летить куля: без прицілу туди, куди дивиться ствол, у прицілі - туди, куди дивишся
function hg.Muzzle(ply, ragdoll)
	local att = ragdoll:GetAttachment(ragdoll:LookupAttachment("anim_attachment_RH"))
	if not att then return end

	local barrel = att.Ang:Forward()
	local muzzle = util.TraceLine({
		start = att.Pos,
		endpos = att.Pos + barrel * 12,
		filter = { ply, ragdoll },
		mask = MASK_SOLID,
	}).HitPos

	if not hg.IsAiming(ply) then return muzzle, barrel end

	local head = ragdoll:LookupBone("ValveBiped.Bip01_Head1")
	local matrix = head and ragdoll:GetBoneMatrix(head)
	local eye = matrix and matrix:GetTranslation() or att.Pos
	local target = util.TraceLine({
		start = eye,
		endpos = eye + ply:GetAimVector() * 16384,
		filter = { ply, ragdoll },
		mask = MASK_SHOT,
	}).HitPos

	return muzzle, (target - muzzle):GetNormalized()
end

hook.Add("EntityFireBullets", "ZFake_Muzzle", function(ent, data)
	local ply = ent:IsPlayer() and ent or (ent:IsWeapon() and ent:GetOwner())
	if not IsValid(ply) or not ply:IsPlayer() or not hg.IsFaking(ply) then return end

	local ragdoll = ply.FakeRagdoll
	local src, dir = hg.Muzzle(ply, ragdoll)
	if not src then return end

	data.Src = src
	data.Dir = dir
	data.IgnoreEntity = ragdoll
	return true
end)

if game.SinglePlayer() or CLIENT then
	local zfake_input_fake = CreateConVar( "zfake_input_fake", "0", FCVAR_ARCHIVE, "The key to ragdoll" )

	hook.Add( "PlayerButtonDown", "ZFake_FakeBind", function( ply, button )
		if button == zfake_input_fake:GetInt() then
			ply:ConCommand( "fake" )
		end
	end)
end