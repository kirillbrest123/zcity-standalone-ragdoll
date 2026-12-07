local hg = ZFake

local zfake_show_controls = CreateClientConVar("zfake_show_controls", "1", true, false, "", 0, 1 )
local zfake_alt_controls = CreateClientConVar("zfake_alt_controls", "0", true, true, "Swap hand grabbing and rolling controls", 0, 1)

local function getKey( binding )
	local key = input.LookupBinding( binding )
	if not key then
		return binding .. " NOT BINDED", false
	end
	local keyCode = input.GetKeyCode( key )
	return string.upper( key ), input.IsButtonDown( keyCode )
end

local color_bg = Color( 0, 0, 0, 200 )

hook.Add( "HUDPaint", "ZFake_DrawFakeHelp", function()
	local ply = LocalPlayer()
	if not hg.IsFaking( ply ) then return end
	if not zfake_show_controls:GetBool() then return end
	local wep = ply:GetActiveWeapon()

	local armed = hg.HoldsWeapon( wep )
	local handItem = hg.IsHandItem( wep )
	local handBusy = armed or handItem

	local aiming = hg.IsAiming( ply )

	local controls = {}

	local attack1, attack1Pressed = getKey( "attack" )
	local attack2, attack2Pressed = getKey( "attack2" )
	local speed, speedPressed = getKey( "speed" )
	local walk, walkPressed = getKey( "walk" )
	local forward, forwardPressed = getKey( "forward" )
	local back, backPressed = getKey( "back" )
	local use, usePressed = getKey( "use" )
	local duck, duckPressed = getKey( "duck" )
	local left, leftPressed = getKey( "moveleft" )
	local right, rightPressed = getKey( "moveright" )
	local jump, jumpPressed = getKey( "jump" )

	local alt = zfake_alt_controls:GetBool()

	local grabLeft = alt and left or speed
	local grabLeftPressed = alt and leftPressed or speedPressed
	local grabRight = alt and right or walk
	local grabRightPressed = alt and rightPressed or walkPressed

	if aiming then
		if armed then
			table.insert( controls, {
				Name = "Fire weapon",
				Active = attack1Pressed,
				Key = attack1
			} )
		end

		table.insert( controls, {
			Name = "Grab with left hand",
			Active = grabLeftPressed,
			Key = grabLeft
		} )
	end

	if not handBusy then
		table.insert( controls, {
			Name = "Extend left hand",
			Active = attack1Pressed,
			Key = attack1
		} )

		if attack1Pressed then
			table.insert( controls, {
				Name = "Grab with left hand",
				Active = grabLeftPressed,
				Key = grabLeft
			} )
		end
	end

	table.insert( controls, {
		Name = armed and "Aim" or "Extend right hand",
		Active = attack2Pressed,
		Key = attack2
	} )

	if aiming then
		if speedPressed then
			table.insert( controls, {
				Name = "Move forward",
				Active = forwardPressed,
				Key = forward
			} )

			table.insert( controls, {
				Name = "Move back",
				Active = backPressed,
				Key = back
			} )
		end
	else
		if attack2Pressed then
			table.insert( controls, {
				Name = "Grab with right hand",
				Active = grabRightPressed,
				Key = grabRight
			} )
		end

		if ( attack1Pressed or attack2Pressed ) and ( speedPressed or walkPressed ) then
			table.insert( controls, {
				Name = "Move forward",
				Active = forwardPressed,
				Key = forward
			} )

			table.insert( controls, {
				Name = "Move back",
				Active = backPressed,
				Key = back
			} )
		end
	end

	table.insert( controls, {
		Name = "Raise body",
		Active = usePressed,
		Key = use
	} )

	table.insert( controls, {
		Name = "Duck",
		Active = duckPressed,
		Key = duck
	} )

	-- table.insert( controls, {
	-- 	Name = "Roll CCW",
	-- 	Active = leftPressed,
	-- 	Key = left
	-- } )

	-- table.insert( controls, {
	-- 	Name = "Roll CW",
	-- 	Active = rightPressed,
	-- 	Key = right
	-- } )

	table.insert( controls, {
		Name = "Get up",
		Active = jumpPressed,
		Key = jump
	} )

	-- if duckPressed then
		-- ??? something happens? test it
		-- your legs flatten, that's what happens
	-- end

	-- draw hud

	surface.SetFont( "ChatFont" )

	local _, lineHeight = surface.GetTextSize( "\n" )

	lineHeight = lineHeight / 2

	local w = ScrW()
	local h = ScrH()
	local numOfControls = #controls

	local wide = 0

	for _, control in ipairs( controls ) do
		local text = control.Key .. " - " .. control.Name
		local size = surface.GetTextSize( text )
		wide = math.max( wide, size )
	end

	local tall = numOfControls * lineHeight

	wide = wide + 32 -- padding
	tall = tall + 32

	draw.RoundedBoxEx( 16, ( w - wide ) / 2, h - tall, wide, tall, color_bg, true, true, false, false )

	local x = ( w - wide ) / 2 + 16
	local y = h - tall + 16

	for _, control in ipairs( controls ) do
		local text = control.Key .. " - " .. control.Name
		surface.SetTextPos( x, y )
		if control.Active then
			surface.SetTextColor( 255, 255, 255, 255 )
		else
			surface.SetTextColor( 180, 180, 180, 255 )
		end
		surface.DrawText( text )
		y = y + lineHeight
	end
end)