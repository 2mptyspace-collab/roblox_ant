-- StarterPlayer/StarterPlayerScripts/AntClient.client.luau
-- v5: 지형 Raycast 높이 보정(개미 매몰 버그 완전 수정), 좌/우 드래그+군단 클릭 카메라 이동, UIScale 버그 제거 및 절대 안 겹치는 프로급 레이아웃

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")
local Lighting = game:GetService("Lighting")
local StarterGui = game:GetService("StarterGui")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local camera = Workspace.CurrentCamera

local Shared = ReplicatedStorage:WaitForChild("AntShared")
local Config = require(Shared:WaitForChild("AntConfig"))

local remotes = ReplicatedStorage:WaitForChild("AntRemotes")
local R = {
	WorldSnapshot = remotes:WaitForChild("WorldSnapshot") :: RemoteEvent,
	QueenCommand = remotes:WaitForChild("QueenCommand") :: RemoteEvent,
	HatchAnt = remotes:WaitForChild("HatchAnt") :: RemoteEvent,
	ToggleAutoHatch = remotes:WaitForChild("ToggleAutoHatch") :: RemoteEvent,
	ScoldAnt = remotes:WaitForChild("ScoldAnt") :: RemoteEvent,
	MigrateQueen = remotes:WaitForChild("MigrateQueen") :: RemoteEvent,
	SetAttackTarget = remotes:WaitForChild("SetAttackTarget") :: RemoteEvent,
	DigChamber = remotes:WaitForChild("DigChamber") :: RemoteEvent,
	SendSoloScout = remotes:WaitForChild("SendSoloScout") :: RemoteEvent,
	CombatFx = remotes:WaitForChild("CombatFx") :: RemoteEvent,
	ColonyAlert = remotes:WaitForChild("ColonyAlert") :: RemoteEvent,
}

-- 기본 PlayerList·Backpack 숨김 (우측 상단 UI 겹침 원천 차단)
pcall(function()
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Health, false)
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, false)
end)

----------------------------------------------------------------------
-- 디자인 시스템 토큰
----------------------------------------------------------------------
local UI = {
	Surface = Color3.fromRGB(18, 22, 30),
	SurfaceElev = Color3.fromRGB(28, 34, 46),
	Border = Color3.fromRGB(255, 255, 255),
	Text = Color3.fromRGB(244, 247, 252),
	TextMuted = Color3.fromRGB(156, 168, 188),
	Accent = Color3.fromRGB(46, 232, 152),
	FontBold = Enum.Font.GothamBold,
	FontMed = Enum.Font.GothamMedium,
}

local function makeCorner(parent: Instance, r: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, r)
	c.Parent = parent
	return c
end

local function makeBorder(parent: Instance, color: Color3?, thickness: number?, trans: number?)
	local s = Instance.new("UIStroke")
	s.Color = color or UI.Border
	s.Thickness = thickness or 1
	s.Transparency = trans or 0.85
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
end

----------------------------------------------------------------------
-- 1. 3D 렌더 폴더 & 지형 높이 Raycast (개미/굴/먹이가 지형 위에 정확히 서도록!)
----------------------------------------------------------------------
local renderRoot = Instance.new("Folder")
renderRoot.Name = "AntClientRender"
renderRoot.Parent = Workspace

local groundRayParams = RaycastParams.new()
groundRayParams.FilterType = Enum.RaycastFilterType.Exclude
groundRayParams.FilterDescendantsInstances = { renderRoot }

local function getGroundY(x: number, z: number): number
	local hit = Workspace:Raycast(Vector3.new(x, 60, z), Vector3.new(0, -120, 0), groundRayParams)
	if hit then
		return math.max(0.2, hit.Position.Y)
	end
	return 0.5
end

local function makePart(props, parent)
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Material = Enum.Material.SmoothPlastic
	for k, v in pairs(props) do
		(p :: any)[k] = v
	end
	p.Parent = parent
	return p
end

----------------------------------------------------------------------
-- 2. 2.5D 전략 탑뷰 카메라 (좌클릭 빈땅 드래그 + 우클릭 드래그 + WASD + 휠 줌)
----------------------------------------------------------------------
local camFocus = Vector3.new(-92, 0, 82)
local camTargetFocus = Vector3.new(-92, 0, 82)
local camHeight = 58
local camAngleOffset = 0.62
local centeredOnce = false
local myColonyData = nil
local selectedAntId: number? = nil
local latestAntData = {}
local colonyById = {}

local isDragging = false
local dragMoved = false
local dragStartPos = Vector2.zero
local lastDragPos = Vector2.zero

local function panCameraTo(x: number, z: number)
	camTargetFocus = Vector3.new(
		math.clamp(x, -Config.MAP_HALF, Config.MAP_HALF),
		0,
		math.clamp(z, -Config.MAP_HALF, Config.MAP_HALF)
	)
end

local function snapToMyNest()
	if myColonyData then
		panCameraTo(myColonyData.x, myColonyData.z)
	end
end

UserInputService.InputBegan:Connect(function(input: InputObject, gp: boolean)
	if gp then return end
	if input.KeyCode == Enum.KeyCode.Space then
		snapToMyNest()
	elseif input.UserInputType == Enum.UserInputType.MouseButton2 or input.UserInputType == Enum.UserInputType.MouseButton1 then
		isDragging = true
		dragMoved = false
		dragStartPos = Vector2.new(input.Position.X, input.Position.Y)
		lastDragPos = dragStartPos
	end
end)

UserInputService.InputEnded:Connect(function(input: InputObject)
	if input.UserInputType == Enum.UserInputType.MouseButton2 or input.UserInputType == Enum.UserInputType.MouseButton1 then
		isDragging = false
	end
end)

UserInputService.InputChanged:Connect(function(input: InputObject, gp: boolean)
	if input.UserInputType == Enum.UserInputType.MouseMovement and isDragging then
		local cur = Vector2.new(input.Position.X, input.Position.Y)
		if (cur - dragStartPos).Magnitude > 6 then
			dragMoved = true
		end
		local delta = cur - lastDragPos
		lastDragPos = cur
		local panScale = camHeight * 0.0048
		camTargetFocus = Vector3.new(
			math.clamp(camTargetFocus.X - delta.X * panScale, -Config.MAP_HALF, Config.MAP_HALF),
			0,
			math.clamp(camTargetFocus.Z - delta.Y * panScale, -Config.MAP_HALF, Config.MAP_HALF)
		)
	elseif not gp and input.UserInputType == Enum.UserInputType.MouseWheel then
		camHeight = math.clamp(camHeight - input.Position.Z * 7, 24, 140)
	end
end)

----------------------------------------------------------------------
-- 3. 날씨 파티클 & 전투/호통 3D 이펙트
----------------------------------------------------------------------
local weatherEmitterPart = makePart({ Name = "WeatherEmitter", Size = Vector3.new(120, 1, 120), Transparency = 1, Position = Vector3.new(0, 44, 0) }, renderRoot)

local rainParticle = Instance.new("ParticleEmitter")
rainParticle.Color = ColorSequence.new(Color3.fromRGB(170, 215, 255))
rainParticle.Size = NumberSequence.new(0.22)
rainParticle.Squash = NumberSequence.new(3.2)
rainParticle.Lifetime = NumberRange.new(1.0, 1.4)
rainParticle.Speed = NumberRange.new(38, 48)
rainParticle.EmissionDirection = Enum.NormalId.Bottom
rainParticle.Rate = 120
rainParticle.Enabled = false
rainParticle.Parent = weatherEmitterPart

local snowParticle = Instance.new("ParticleEmitter")
snowParticle.Color = ColorSequence.new(Color3.fromRGB(245, 250, 255))
snowParticle.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.45), NumberSequenceKeypoint.new(1, 0.25) })
snowParticle.Lifetime = NumberRange.new(3.2, 4.8)
snowParticle.Speed = NumberRange.new(8, 13)
snowParticle.SpreadAngle = Vector2.new(18, 18)
snowParticle.EmissionDirection = Enum.NormalId.Bottom
snowParticle.Rate = 90
snowParticle.LightEmission = 0.35
snowParticle.Enabled = false
snowParticle.Parent = weatherEmitterPart

R.CombatFx.OnClientEvent:Connect(function(kind: string, x: number, z: number)
	local gy = getGroundY(x, z)
	local color = if kind == "SCOLD" then Color3.fromRGB(255, 206, 72) else Color3.fromRGB(255, 84, 96)
	local ring = makePart({
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.25, 2, 2),
		CFrame = CFrame.new(x, gy + 0.8, z) * CFrame.Angles(0, 0, math.rad(90)),
		Color = color, Material = Enum.Material.Neon, Transparency = 0.15,
	}, renderRoot)
	local maxSize = if kind == "SCOLD" then 11 else 6.5
	local tw = TweenService:Create(ring, TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Size = Vector3.new(0.15, maxSize, maxSize), Transparency = 1 })
	tw:Play()
	tw.Completed:Connect(function() ring:Destroy() end)
end)

----------------------------------------------------------------------
-- 4. 아기자기한 3D 개미굴, 개미(지형 위 정확 배치 + 크기 보강), 먹이
----------------------------------------------------------------------
local nestVisuals = {}
local antVisuals = {}
local foodVisuals = {}

local function updateNestVisual(c, isAttackTarget: boolean)
	local entry = nestVisuals[c.id]
	if not entry then
		local model = Instance.new("Model")
		model.Name = "ColonyNest_" .. c.id
		model.Parent = renderRoot

		local mound = makePart({ Shape = Enum.PartType.Ball, Size = Vector3.new(12, 6, 12), Color = Color3.fromRGB(146, 108, 74), Material = Enum.Material.Ground }, model)
		mound:SetAttribute("NestColonyId", c.id)
		local teamRing = makePart({ Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.25, 22, 22), Color = c.color, Material = Enum.Material.Neon, Transparency = 0.42 }, model)
		local door = makePart({ Shape = Enum.PartType.Ball, Size = Vector3.new(3.4, 3.2, 2.4), Color = Color3.fromRGB(38, 26, 20) }, model)
		local queen = makePart({ Shape = Enum.PartType.Ball, Size = Vector3.new(3.6, 2.4, 4.6), Color = c.color }, model)
		queen:SetAttribute("NestColonyId", c.id)
		local wingL = makePart({ Size = Vector3.new(2.8, 0.18, 1.4), Color = Color3.fromRGB(245, 250, 255), Transparency = 0.3 }, model)
		local wingR = makePart({ Size = Vector3.new(2.8, 0.18, 1.4), Color = Color3.fromRGB(245, 250, 255), Transparency = 0.3 }, model)
		local crown = makePart({ Shape = Enum.PartType.Cylinder, Size = Vector3.new(1.0, 2.2, 2.2), Color = Color3.fromRGB(255, 214, 62), Material = Enum.Material.Neon }, model)
		local canopy = makePart({ Shape = Enum.PartType.Ball, Size = Vector3.new(10, 3.2, 10), Color = Color3.fromRGB(238, 92, 98), Transparency = 1 }, model)
		local drainRing = makePart({ Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.28, 21, 21), Color = Color3.fromRGB(92, 192, 255), Transparency = 1 }, model)
		local targetRing = makePart({ Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.28, 26, 26), Color = Color3.fromRGB(255, 68, 76), Material = Enum.Material.Neon, Transparency = 1 }, model)

		local bb = Instance.new("BillboardGui")
		bb.Size = UDim2.fromOffset(118, 28)
		bb.StudsOffset = Vector3.new(0, 7.6, 0)
		bb.AlwaysOnTop = false
		bb.MaxDistance = 180
		bb.Parent = queen

		local bg = Instance.new("Frame")
		bg.Size = UDim2.fromScale(1, 1)
		bg.BackgroundColor3 = UI.Surface
		bg.BackgroundTransparency = 0.18
		bg.Parent = bb
		makeCorner(bg, 7)
		makeBorder(bg, c.color, 1.5, 0.2)

		local title = Instance.new("TextLabel")
		title.Size = UDim2.new(1, -8, 0, 14)
		title.Position = UDim2.fromOffset(4, 3)
		title.BackgroundTransparency = 1
		title.Font = UI.FontBold
		title.TextSize = 10
		title.TextColor3 = UI.Text
		title.TextTruncate = Enum.TextTruncate.AtEnd
		title.Parent = bg

		local hpTrack = Instance.new("Frame")
		hpTrack.Size = UDim2.new(1, -10, 0, 4)
		hpTrack.Position = UDim2.new(0, 5, 1, -7)
		hpTrack.BackgroundColor3 = Color3.fromRGB(52, 58, 72)
		hpTrack.BorderSizePixel = 0
		hpTrack.Parent = bg
		makeCorner(hpTrack, 2)

		local hpFill = Instance.new("Frame")
		hpFill.Size = UDim2.fromScale(1, 1)
		hpFill.BackgroundColor3 = c.color
		hpFill.BorderSizePixel = 0
		hpFill.Parent = hpTrack
		makeCorner(hpFill, 2)

		entry = { model = model, mound = mound, teamRing = teamRing, door = door, queen = queen, wingL = wingL, wingR = wingR, crown = crown, canopy = canopy, drainRing = drainRing, targetRing = targetRing, title = title, hpFill = hpFill }
		nestVisuals[c.id] = entry
	end

	local gy = getGroundY(c.x, c.z)
	local r = Config.NEST_LEVELS[c.nestLevel].radius
	local qY = gy + 3.6 + c.nestLevel * 0.5
	entry.mound.Size = Vector3.new(r * 1.5, 4.4 + c.nestLevel * 1.0, r * 1.5)
	entry.mound.Position = Vector3.new(c.x, gy + 1.2, c.z)
	entry.teamRing.Size = Vector3.new(0.22, r * 1.95, r * 1.95)
	entry.teamRing.CFrame = CFrame.new(c.x, gy + 0.16, c.z) * CFrame.Angles(0, 0, math.rad(90))
	entry.door.Position = Vector3.new(c.x, gy + 1.3, c.z + r * 0.68)
	entry.queen.Position = Vector3.new(c.x, qY, c.z)
	entry.wingL.CFrame = CFrame.new(c.x - 1.7, qY + 0.55, c.z - 0.3) * CFrame.Angles(0, 0, math.rad(18))
	entry.wingR.CFrame = CFrame.new(c.x + 1.7, qY + 0.55, c.z - 0.3) * CFrame.Angles(0, 0, math.rad(-18))
	entry.crown.CFrame = CFrame.new(c.x, qY + 1.6, c.z) * CFrame.Angles(0, 0, math.rad(90))
	entry.canopy.Transparency = if c.nestLevel >= 4 then 0.08 else 1
	entry.canopy.Position = Vector3.new(c.x, qY + 4.5, c.z)
	entry.drainRing.Transparency = if c.drainage >= 1 then 0.38 else 1
	entry.drainRing.Size = Vector3.new(0.28, r * 2.2, r * 2.2)
	entry.drainRing.CFrame = CFrame.new(c.x, gy + 0.18, c.z) * CFrame.Angles(0, 0, math.rad(90))
	entry.targetRing.Transparency = if isAttackTarget then 0.25 else 1
	entry.targetRing.Size = Vector3.new(0.28, r * 2.6, r * 2.6)
	entry.targetRing.CFrame = CFrame.new(c.x, gy + 0.22, c.z) * CFrame.Angles(0, 0, math.rad(90))

	local tagPrefix = if c.ownerUserId == player.UserId then "내 굴" else c.name
	entry.title.Text = string.format("%s · Lv.%d", tagPrefix, c.nestLevel)
	entry.hpFill.Size = UDim2.fromScale(math.clamp(c.nestHp / math.max(1, c.maxNestHp), 0, 1), 1)
end

local function updateAntVisual(a, colonyColor: Color3)
	local entry = antVisuals[a.id]
	local spec = Config.ANT_TYPES[a.k]
	if not spec then return end

	local gy = getGroundY(a.x, a.z)

	if not entry then
		local model = Instance.new("Model")
		model.Name = "Ant_" .. a.id
		model.Parent = renderRoot

		-- 탑뷰에서 아주 또렷하고 귀엽게 보이도록 1.45배 스케일 보강
		local sc = spec.scale * 1.45
		local root = makePart({ Shape = Enum.PartType.Ball, Size = Vector3.new(1.1 * sc, 0.85 * sc, 1.4 * sc), Color = Color3.fromRGB(36, 32, 34) }, model)
		root:SetAttribute("AntId", a.id)
		local head = makePart({ Shape = Enum.PartType.Ball, Size = Vector3.new(0.95 * sc, 0.8 * sc, 0.95 * sc), Color = colonyColor }, model)
		head:SetAttribute("AntId", a.id)
		local abdomen = makePart({ Shape = Enum.PartType.Ball, Size = Vector3.new(1.45 * sc, 1.1 * sc, 1.7 * sc), Color = colonyColor }, model)
		abdomen:SetAttribute("AntId", a.id)
		local teamDisc = makePart({ Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.18, 3.2 * sc, 3.2 * sc), Color = colonyColor, Material = Enum.Material.Neon, Transparency = 0.48 }, model)
		teamDisc:SetAttribute("AntId", a.id)
		local hat = makePart({
			Shape = if a.k == "Soldier" then Enum.PartType.Block else Enum.PartType.Ball,
			Size = if a.k == "Soldier" then Vector3.new(1.3 * sc, 0.38 * sc, 0.95 * sc)
				elseif a.k == "Engineer" then Vector3.new(1.15 * sc, 0.65 * sc, 1.15 * sc)
				elseif a.k == "Nurse" then Vector3.new(0.8 * sc, 0.8 * sc, 0.8 * sc)
				else Vector3.new(0.45 * sc, 0.45 * sc, 0.45 * sc),
			Color = spec.accent,
			Transparency = if a.k == "Worker" then 1 else 0,
		}, model)
		hat:SetAttribute("AntId", a.id)
		local crumb = makePart({ Shape = Enum.PartType.Ball, Size = Vector3.new(1.1, 1.1, 1.1), Color = Color3.fromRGB(255, 240, 140), Material = Enum.Material.Neon, Transparency = 1 }, model)
		local slackRing = makePart({ Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.2, 6.2, 6.2), Color = Color3.fromRGB(110, 195, 255), Material = Enum.Material.Neon, Transparency = 1 }, model)
		slackRing:SetAttribute("AntId", a.id)

		local bb = Instance.new("BillboardGui")
		bb.Size = UDim2.fromOffset(36, 22)
		bb.StudsOffset = Vector3.new(0, 2.8, 0)
		bb.AlwaysOnTop = false
		bb.MaxDistance = 80
		bb.Parent = root

		local tag = Instance.new("TextLabel")
		tag.Size = UDim2.fromScale(1, 1)
		tag.BackgroundTransparency = 1
		tag.Font = UI.FontBold
		tag.TextSize = 16
		tag.Text = ""
		tag.Parent = bb

		local initPos = Vector3.new(a.x, gy + 1.0, a.z)
		entry = { model = model, root = root, head = head, abdomen = abdomen, teamDisc = teamDisc, hat = hat, crumb = crumb, slackRing = slackRing, tag = tag, kind = a.k, curPos = initPos, targetPos = initPos, groundY = gy, facing = 0, scale = sc, jumpBoost = 0, wasScolded = false }
		antVisuals[a.id] = entry
	end

	entry.groundY = gy
	entry.targetPos = Vector3.new(a.x, gy + 1.0, a.z)
	entry.crumb.Transparency = if a.car then 0 else 1
	entry.slackRing.Transparency = if a.sl then 0.22 else 1
	if a.sc and not entry.wasScolded then entry.jumpBoost = 1.0 end
	entry.wasScolded = a.sc

	local lvScale = entry.scale * (1 + (a.lv - 1) * 0.14)
	entry.abdomen.Size = Vector3.new(1.45 * lvScale, 1.1 * lvScale, 1.7 * lvScale)

	if a.sl then entry.tag.Text = "💤"
	elseif a.sc then entry.tag.Text = "🔥"
	elseif a.lv >= 3 then entry.tag.Text = "★★"; entry.tag.TextColor3 = Color3.fromRGB(255, 220, 62)
	elseif a.lv == 2 then entry.tag.Text = "★"; entry.tag.TextColor3 = Color3.fromRGB(255, 236, 130)
	else entry.tag.Text = "" end
end

local function updateFoodVisual(f)
	local p = foodVisuals[f.id]
	if not p then
		local gy = getGroundY(f.x, f.z)
		local isGold = f.k == "GOLDEN"
		local isBerry = f.k == "BERRY"
		p = makePart({
			Shape = if isGold or isBerry then Enum.PartType.Ball else Enum.PartType.Block,
			Size = Vector3.new(2.8, 2.4, 2.8),
			Position = Vector3.new(f.x, gy + 1.3, f.z),
			Color = if isGold then Color3.fromRGB(255, 214, 52) elseif isBerry then Color3.fromRGB(238, 72, 96) else Color3.fromRGB(252, 250, 244),
			Material = if isGold then Enum.Material.Neon else Enum.Material.SmoothPlastic,
		}, renderRoot)
		foodVisuals[f.id] = p
	end
	local ratio = math.clamp(f.a / 40, 0.55, 1.35)
	p.Size = Vector3.new(2.8 * ratio, 2.4 * ratio, 2.8 * ratio)
end

----------------------------------------------------------------------
-- 5. 절대 안 겹치는 프로급 레이아웃 (UIScale 버그 완전 제거, 화면 4변 정확 앵커)
----------------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "AntQueenHUD"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = playerGui

-- [상단 중앙] 단일 통합 바 (날짜·계절 + 식량 + 개미 + 굴Lv — 겹침 0%)
local topBar = Instance.new("Frame")
topBar.AnchorPoint = Vector2.new(0.5, 0)
topBar.Position = UDim2.new(0.5, 0, 0, 12)
topBar.Size = UDim2.fromOffset(0, 36)
topBar.AutomaticSize = Enum.AutomaticSize.X
topBar.BackgroundColor3 = UI.Surface
topBar.BackgroundTransparency = 0.14
topBar.Parent = gui
makeCorner(topBar, 18)
local topBorder = makeBorder(topBar, Color3.fromRGB(255, 168, 202), 1.2, 0.45)

local topPad = Instance.new("UIPadding", topBar)
topPad.PaddingLeft = UDim.new(0, 16)
topPad.PaddingRight = UDim.new(0, 16)
local topLayout = Instance.new("UIListLayout", topBar)
topLayout.FillDirection = Enum.FillDirection.Horizontal
topLayout.VerticalAlignment = Enum.VerticalAlignment.Center
topLayout.Padding = UDim.new(0, 14)

local function addTopItem(initText: string, font: Enum.Font)
	local l = Instance.new("TextLabel")
	l.Size = UDim2.fromOffset(0, 24)
	l.AutomaticSize = Enum.AutomaticSize.X
	l.BackgroundTransparency = 1
	l.Font = font
	l.TextSize = 13
	l.TextColor3 = UI.Text
	l.Text = initText
	l.Parent = topBar
	return l
end

local calLbl = addTopItem("1년차 🌸 봄 1일 · ☀️ 09:00", UI.FontMed)
local foodMetric = addTopItem("🍎 80", UI.FontBold)
local popMetric = addTopItem("🐜 5/14", UI.FontBold)
local nestMetric = addTopItem("🏰 Lv.1", UI.FontBold)

-- 슬림 1줄 토스트 알림 (상단 바 바로 아래)
local toast = Instance.new("TextLabel")
toast.AnchorPoint = Vector2.new(0.5, 0)
toast.Position = UDim2.new(0.5, 0, 0, -40)
toast.Size = UDim2.fromOffset(0, 28)
toast.AutomaticSize = Enum.AutomaticSize.X
toast.BackgroundColor3 = UI.SurfaceElev
toast.BackgroundTransparency = 0.08
toast.Font = UI.FontMed
toast.TextSize = 12
toast.TextColor3 = UI.Text
toast.Visible = false
toast.Parent = gui
makeCorner(toast, 14)
local toastBorder = makeBorder(toast, UI.Accent, 1.2, 0.35)
local toastPad = Instance.new("UIPadding", toast)
toastPad.PaddingLeft = UDim.new(0, 14)
toastPad.PaddingRight = UDim.new(0, 14)

local toastToken = 0
R.ColonyAlert.OnClientEvent:Connect(function(title: string, desc: string, color: Color3?)
	toastToken += 1
	local my = toastToken
	toast.Text = if desc and #desc > 0 then (title .. " · " .. desc) else title
	toastBorder.Color = color or UI.Accent
	toast.Visible = true
	toast.Position = UDim2.new(0.5, 0, 0, -40)
	TweenService:Create(toast, TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Position = UDim2.new(0.5, 0, 0, 56) }):Play()
	task.delay(2.8, function()
		if toastToken == my then
			local hide = TweenService:Create(toast, TweenInfo.new(0.18), { Position = UDim2.new(0.5, 0, 0, -40) })
			hide:Play()
			hide.Completed:Connect(function() if toastToken == my then toast.Visible = false end end)
		end
	end)
end)

-- [우측 상단] 깔끔한 유틸리티 바 (PlayerList 꺼둠 -> 절대 안 겹침!)
local utilRow = Instance.new("Frame")
utilRow.AnchorPoint = Vector2.new(1, 0)
utilRow.Position = UDim2.new(1, -16, 0, 12)
utilRow.Size = UDim2.fromOffset(0, 36)
utilRow.AutomaticSize = Enum.AutomaticSize.X
utilRow.BackgroundTransparency = 1
utilRow.Parent = gui
local utilLayout = Instance.new("UIListLayout", utilRow)
utilLayout.FillDirection = Enum.FillDirection.Horizontal
utilLayout.Padding = UDim.new(0, 6)

local function makeUtilBtn(txt: string, onClick)
	local b = Instance.new("TextButton")
	b.Size = UDim2.fromOffset(0, 36)
	b.AutomaticSize = Enum.AutomaticSize.X
	b.BackgroundColor3 = UI.Surface
	b.BackgroundTransparency = 0.14
	b.Font = UI.FontBold
	b.TextSize = 12
	b.TextColor3 = UI.Text
	b.Text = txt
	b.Parent = utilRow
	makeCorner(b, 10)
	makeBorder(b)
	local p = Instance.new("UIPadding", b)
	p.PaddingLeft = UDim.new(0, 10)
	p.PaddingRight = UDim.new(0, 10)
	b.MouseButton1Click:Connect(onClick)
	return b
end

-- 군단 목록 드롭다운 (클릭하면 해당 군단 굴로 카메라 즉시 이동!)
local rankDropdown = Instance.new("Frame")
rankDropdown.AnchorPoint = Vector2.new(1, 0)
rankDropdown.Position = UDim2.new(1, -16, 0, 54)
rankDropdown.Size = UDim2.fromOffset(220, 124)
rankDropdown.BackgroundColor3 = UI.Surface
rankDropdown.BackgroundTransparency = 0.08
rankDropdown.Visible = false
rankDropdown.Parent = gui
makeCorner(rankDropdown, 12)
makeBorder(rankDropdown)
local rankList = Instance.new("Frame")
rankList.Size = UDim2.new(1, -12, 1, -12)
rankList.Position = UDim2.fromOffset(6, 6)
rankList.BackgroundTransparency = 1
rankList.Parent = rankDropdown
Instance.new("UIListLayout", rankList).Padding = UDim.new(0, 5)

-- 지하 개미굴 단면도 팝업 (좌측 중앙에 깔끔 배치)
local ugModal = Instance.new("Frame")
ugModal.AnchorPoint = Vector2.new(0, 0.5)
ugModal.Position = UDim2.new(0, 16, 0.5, 0)
ugModal.Size = UDim2.fromOffset(428, 382)
ugModal.BackgroundColor3 = UI.Surface
ugModal.BackgroundTransparency = 0.05
ugModal.Visible = false
ugModal.Parent = gui
makeCorner(ugModal, 16)
makeBorder(ugModal, Color3.fromRGB(246, 186, 66), 1.5, 0.45)

local ugHeader = Instance.new("TextLabel")
ugHeader.Position = UDim2.fromOffset(14, 10)
ugHeader.Size = UDim2.new(1, -54, 0, 22)
ugHeader.BackgroundTransparency = 1
ugHeader.Font = UI.FontBold
ugHeader.TextSize = 14
ugHeader.TextXAlignment = Enum.TextXAlignment.Left
ugHeader.TextColor3 = UI.Text
ugHeader.Text = "🕳️ 내 땅속 개미굴"
ugHeader.Parent = ugModal

local ugSub = Instance.new("TextLabel")
ugSub.Position = UDim2.fromOffset(14, 32)
ugSub.Size = UDim2.new(1, -28, 0, 14)
ugSub.BackgroundTransparency = 1
ugSub.Font = UI.FontMed
ugSub.TextSize = 11
ugSub.TextXAlignment = Enum.TextXAlignment.Left
ugSub.TextColor3 = UI.TextMuted
ugSub.Text = "방 종류를 고르고 + 칸을 클릭하면 공병개미가 굴을 확장합니다"
ugSub.Parent = ugModal

local ugClose = Instance.new("TextButton")
ugClose.AnchorPoint = Vector2.new(1, 0)
ugClose.Position = UDim2.new(1, -10, 0, 10)
ugClose.Size = UDim2.fromOffset(26, 26)
ugClose.BackgroundColor3 = UI.SurfaceElev
ugClose.Font = UI.FontBold
ugClose.TextSize = 14
ugClose.TextColor3 = UI.TextMuted
ugClose.Text = "×"
ugClose.Parent = ugModal
makeCorner(ugClose, 8)
ugClose.MouseButton1Click:Connect(function() ugModal.Visible = false end)

local ugGridFrame = Instance.new("Frame")
ugGridFrame.Position = UDim2.fromOffset(14, 54)
ugGridFrame.Size = UDim2.fromOffset(400, 250)
ugGridFrame.BackgroundColor3 = Color3.fromRGB(58, 40, 28)
ugGridFrame.Parent = ugModal
makeCorner(ugGridFrame, 12)

local grassStrip = Instance.new("Frame")
grassStrip.Size = UDim2.new(1, 0, 0, 7)
grassStrip.BackgroundColor3 = Color3.fromRGB(86, 178, 92)
grassStrip.BorderSizePixel = 0
grassStrip.Parent = ugGridFrame
makeCorner(grassStrip, 4)

local selectedBuildKind = "STORAGE"
local ugCells = {}
local cellW, cellH, gap = 51, 41, 5
for r = 1, Config.UG_ROWS do
	ugCells[r] = {}
	for c = 1, Config.UG_COLS do
		local b = Instance.new("TextButton")
		b.Position = UDim2.fromOffset(7 + (c - 1) * (cellW + gap), 15 + (r - 1) * (cellH + gap))
		b.Size = UDim2.fromOffset(cellW, cellH)
		b.BackgroundColor3 = Color3.fromRGB(86, 60, 42)
		b.Font = UI.FontBold
		b.TextSize = 15
		b.TextColor3 = UI.Text
		b.Text = ""
		b.Parent = ugGridFrame
		makeCorner(b, 8)
		local st = makeBorder(b, Color3.fromRGB(255, 255, 255), 1, 0.9)

		local sub = Instance.new("TextLabel")
		sub.AnchorPoint = Vector2.new(0.5, 1)
		sub.Position = UDim2.new(0.5, 0, 1, -2)
		sub.Size = UDim2.new(1, -4, 0, 11)
		sub.BackgroundTransparency = 1
		sub.Font = UI.FontMed
		sub.TextSize = 9
		sub.TextColor3 = UI.TextMuted
		sub.Text = ""
		sub.Parent = b

		b.MouseButton1Click:Connect(function() R.DigChamber:FireServer(c, r, selectedBuildKind) end)
		ugCells[r][c] = { btn = b, stroke = st, sub = sub }
	end
end

local buildPalette = Instance.new("Frame")
buildPalette.Position = UDim2.fromOffset(14, 314)
buildPalette.Size = UDim2.fromOffset(400, 54)
buildPalette.BackgroundTransparency = 1
buildPalette.Parent = ugModal
local bpLayout = Instance.new("UIListLayout", buildPalette)
bpLayout.FillDirection = Enum.FillDirection.Horizontal
bpLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
bpLayout.Padding = UDim.new(0, 6)

local buildBtns = {}
for _, chKind in ipairs(Config.CHAMBER_BUILD_ORDER) do
	local sp = Config.CHAMBERS[chKind]
	local b = Instance.new("TextButton")
	b.Size = UDim2.fromOffset(74, 50)
	b.BackgroundColor3 = UI.SurfaceElev
	b.Font = UI.FontBold
	b.TextSize = 11
	b.TextColor3 = UI.Text
	b.Text = string.format("%s %s\n🍎%d", sp.icon, sp.name:gsub(" ", ""), sp.cost)
	b.Parent = buildPalette
	makeCorner(b, 10)
	local st = makeBorder(b, sp.color, 1.5, 0.75)
	b.MouseButton1Click:Connect(function()
		selectedBuildKind = chKind
		for k, info in pairs(buildBtns) do
			info.stroke.Transparency = if k == chKind then 0 else 0.8
			info.btn.BackgroundColor3 = if k == chKind then Color3.fromRGB(44, 54, 72) else UI.SurfaceElev
		end
	end)
	buildBtns[chKind] = { btn = b, stroke = st }
end
buildBtns[selectedBuildKind].stroke.Transparency = 0
buildBtns[selectedBuildKind].btn.BackgroundColor3 = Color3.fromRGB(44, 54, 72)

makeUtilBtn("🕳️ 땅속 굴", function() ugModal.Visible = not ugModal.Visible end)
makeUtilBtn("🗺️ 군단", function() rankDropdown.Visible = not rankDropdown.Visible end)
makeUtilBtn("🏠", snapToMyNest)
makeUtilBtn("🏃", function() R.MigrateQueen:FireServer() end)

-- [하단 중앙] 4대 명령 세그먼트 바 (단일 1줄)
local cmdBar = Instance.new("Frame")
cmdBar.AnchorPoint = Vector2.new(0.5, 1)
cmdBar.Position = UDim2.new(0.5, 0, 1, -16)
cmdBar.Size = UDim2.fromOffset(332, 44)
cmdBar.BackgroundColor3 = UI.Surface
cmdBar.BackgroundTransparency = 0.12
cmdBar.Parent = gui
makeCorner(cmdBar, 14)
makeBorder(cmdBar)
local cmdLayout = Instance.new("UIListLayout", cmdBar)
cmdLayout.FillDirection = Enum.FillDirection.Horizontal
cmdLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
cmdLayout.VerticalAlignment = Enum.VerticalAlignment.Center
cmdLayout.Padding = UDim.new(0, 5)

local cmdButtons = {}
for _, spec in ipairs(Config.COMMANDS) do
	local b = Instance.new("TextButton")
	b.Size = UDim2.fromOffset(76, 34)
	b.BackgroundColor3 = UI.SurfaceElev
	b.BackgroundTransparency = 0.65
	b.Font = UI.FontBold
	b.TextSize = 12
	b.TextColor3 = UI.TextMuted
	b.Text = spec.icon .. " " .. spec.label
	b.AutoButtonColor = false
	b.Parent = cmdBar
	makeCorner(b, 9)
	b.MouseButton1Click:Connect(function() R.QueenCommand:FireServer(spec.id) end)
	cmdButtons[spec.id] = { btn = b, color = spec.color }
end

local slackerPill = Instance.new("TextButton")
slackerPill.AnchorPoint = Vector2.new(0.5, 1)
slackerPill.Position = UDim2.new(0.5, 0, 1, -68)
slackerPill.Size = UDim2.fromOffset(180, 32)
slackerPill.BackgroundColor3 = Color3.fromRGB(235, 92, 98)
slackerPill.Font = UI.FontBold
slackerPill.TextSize = 12
slackerPill.TextColor3 = Color3.new(1, 1, 1)
slackerPill.Text = "💤 농땡이 발견 · 단속"
slackerPill.Visible = false
slackerPill.Parent = gui
makeCorner(slackerPill, 16)
slackerPill.MouseButton1Click:Connect(function() R.ScoldAnt:FireServer(nil) end)

-- [우측 하단] + 알 낳기 버튼 & 드로어
local hatchFab = Instance.new("TextButton")
hatchFab.AnchorPoint = Vector2.new(1, 1)
hatchFab.Position = UDim2.new(1, -16, 1, -16)
hatchFab.Size = UDim2.fromOffset(112, 44)
hatchFab.BackgroundColor3 = UI.Accent
hatchFab.Font = UI.FontBold
hatchFab.TextSize = 13
hatchFab.TextColor3 = Color3.fromRGB(16, 28, 22)
hatchFab.Text = "+ 알 낳기"
hatchFab.Parent = gui
makeCorner(hatchFab, 14)

local hatchDrawer = Instance.new("Frame")
hatchDrawer.AnchorPoint = Vector2.new(1, 1)
hatchDrawer.Position = UDim2.new(1, -16, 1, -68)
hatchDrawer.Size = UDim2.fromOffset(232, 260)
hatchDrawer.BackgroundColor3 = UI.Surface
hatchDrawer.BackgroundTransparency = 0.08
hatchDrawer.Visible = false
hatchDrawer.Parent = gui
makeCorner(hatchDrawer, 16)
makeBorder(hatchDrawer)
local hdList = Instance.new("Frame")
hdList.Size = UDim2.new(1, -14, 1, -14)
hdList.Position = UDim2.fromOffset(7, 7)
hdList.BackgroundTransparency = 1
hdList.Parent = hatchDrawer
Instance.new("UIListLayout", hdList).Padding = UDim.new(0, 5)

for _, kind in ipairs(Config.ANT_ORDER) do
	local spec = Config.ANT_TYPES[kind]
	local row = Instance.new("TextButton")
	row.Size = UDim2.new(1, 0, 0, 39)
	row.BackgroundColor3 = UI.SurfaceElev
	row.Text = ""
	row.Parent = hdList
	makeCorner(row, 10)
	makeBorder(row, UI.Border, 1, 0.9)

	local left = Instance.new("TextLabel")
	left.Size = UDim2.new(0.68, 0, 0, 18)
	left.Position = UDim2.fromOffset(10, 4)
	left.BackgroundTransparency = 1
	left.Font = UI.FontBold
	left.TextSize = 12
	left.TextXAlignment = Enum.TextXAlignment.Left
	left.TextColor3 = UI.Text
	left.Text = string.format("%s  %s", spec.icon, spec.name)
	left.Parent = row

	local roleTag = Instance.new("TextLabel")
	roleTag.Size = UDim2.new(0.68, 0, 0, 13)
	roleTag.Position = UDim2.fromOffset(30, 22)
	roleTag.BackgroundTransparency = 1
	roleTag.Font = UI.FontMed
	roleTag.TextSize = 10
	roleTag.TextXAlignment = Enum.TextXAlignment.Left
	roleTag.TextColor3 = UI.TextMuted
	roleTag.Text = spec.role
	roleTag.Parent = row

	local costPill = Instance.new("TextLabel")
	costPill.AnchorPoint = Vector2.new(1, 0.5)
	costPill.Position = UDim2.new(1, -8, 0.5, 0)
	costPill.Size = UDim2.fromOffset(52, 22)
	costPill.BackgroundColor3 = Color3.fromRGB(40, 48, 62)
	costPill.Font = UI.FontBold
	costPill.TextSize = 11
	costPill.TextColor3 = Color3.fromRGB(255, 218, 112)
	costPill.Text = "🍎 " .. spec.cost
	costPill.Parent = row
	makeCorner(costPill, 7)

	row.MouseButton1Click:Connect(function() R.HatchAnt:FireServer(kind) end)
end

local autoToggle = Instance.new("TextButton")
autoToggle.Size = UDim2.new(1, 0, 0, 30)
autoToggle.BackgroundColor3 = Color3.fromRGB(32, 56, 46)
autoToggle.Font = UI.FontBold
autoToggle.TextSize = 11
autoToggle.TextColor3 = UI.Accent
autoToggle.Text = "자동 산란  ·  ON"
autoToggle.Parent = hdList
makeCorner(autoToggle, 9)
autoToggle.MouseButton1Click:Connect(function() R.ToggleAutoHatch:FireServer() end)

hatchFab.MouseButton1Click:Connect(function()
	hatchDrawer.Visible = not hatchDrawer.Visible
	hatchFab.Text = if hatchDrawer.Visible then "× 닫기" else "+ 알 낳기"
end)

-- [좌측 하단] 상세 개미 프로필 카드
local inspCard = Instance.new("Frame")
inspCard.AnchorPoint = Vector2.new(0, 1)
inspCard.Position = UDim2.new(0, 16, 1, -16)
inspCard.Size = UDim2.fromOffset(258, 114)
inspCard.BackgroundColor3 = UI.Surface
inspCard.BackgroundTransparency = 0.08
inspCard.Visible = false
inspCard.Parent = gui
makeCorner(inspCard, 14)
local inspBorder = makeBorder(inspCard)

local inspTitle = Instance.new("TextLabel")
inspTitle.Position = UDim2.fromOffset(12, 8)
inspTitle.Size = UDim2.new(1, -24, 0, 18)
inspTitle.BackgroundTransparency = 1
inspTitle.Font = UI.FontBold
inspTitle.TextSize = 13
inspTitle.TextXAlignment = Enum.TextXAlignment.Left
inspTitle.TextColor3 = UI.Text
inspTitle.Parent = inspCard

local inspAge = Instance.new("TextLabel")
inspAge.Position = UDim2.fromOffset(12, 28)
inspAge.Size = UDim2.new(1, -24, 0, 15)
inspAge.BackgroundTransparency = 1
inspAge.Font = UI.FontMed
inspAge.TextSize = 11
inspAge.TextXAlignment = Enum.TextXAlignment.Left
inspAge.TextColor3 = UI.TextMuted
inspAge.Parent = inspCard

local inspTask = Instance.new("TextLabel")
inspTask.Position = UDim2.fromOffset(12, 47)
inspTask.Size = UDim2.new(1, -24, 0, 17)
inspTask.BackgroundTransparency = 1
inspTask.Font = UI.FontBold
inspTask.TextSize = 11
inspTask.TextXAlignment = Enum.TextXAlignment.Left
inspTask.TextColor3 = Color3.fromRGB(142, 232, 255)
inspTask.TextTruncate = Enum.TextTruncate.AtEnd
inspTask.Parent = inspCard

local inspBtnRow = Instance.new("Frame")
inspBtnRow.Position = UDim2.fromOffset(12, 72)
inspBtnRow.Size = UDim2.new(1, -24, 0, 30)
inspBtnRow.BackgroundTransparency = 1
inspBtnRow.Parent = inspCard
local ibLayout = Instance.new("UIListLayout", inspBtnRow)
ibLayout.FillDirection = Enum.FillDirection.Horizontal
ibLayout.Padding = UDim.new(0, 8)

local soloScoutBtn = Instance.new("TextButton")
soloScoutBtn.Size = UDim2.fromOffset(140, 28)
soloScoutBtn.BackgroundColor3 = Color3.fromRGB(48, 86, 138)
soloScoutBtn.Font = UI.FontBold
soloScoutBtn.TextSize = 11
soloScoutBtn.TextColor3 = UI.Text
soloScoutBtn.Text = "🕵️ 적 굴 단독 탐험"
soloScoutBtn.Parent = inspBtnRow
makeCorner(soloScoutBtn, 8)
soloScoutBtn.MouseButton1Click:Connect(function()
	if selectedAntId then R.SendSoloScout:FireServer(selectedAntId, nil) end
end)

local inspScoldBtn = Instance.new("TextButton")
inspScoldBtn.Size = UDim2.fromOffset(84, 28)
inspScoldBtn.BackgroundColor3 = Color3.fromRGB(162, 68, 78)
inspScoldBtn.Font = UI.FontBold
inspScoldBtn.TextSize = 11
inspScoldBtn.TextColor3 = UI.Text
inspScoldBtn.Text = "💢 호통"
inspScoldBtn.Parent = inspBtnRow
makeCorner(inspScoldBtn, 8)
inspScoldBtn.MouseButton1Click:Connect(function()
	if selectedAntId then R.ScoldAnt:FireServer(selectedAntId) end
end)

-- 3D 클릭 선택 (드래그가 아닌 순수 클릭일 때만 반응!)
local mouse = player:GetMouse()
mouse.Button1Up:Connect(function()
	if dragMoved then return end
	local target = mouse.Target
	if not target then
		selectedAntId = nil
		inspCard.Visible = false
		return
	end
	local antId = target:GetAttribute("AntId")
	if antId then
		selectedAntId = antId
		return
	end
	local nestColId = target:GetAttribute("NestColonyId")
	if nestColId and myColonyData and nestColId ~= myColonyData.id then
		R.SetAttackTarget:FireServer(nestColId)
	end
end)

----------------------------------------------------------------------
-- 6. 스냅샷 동기화
----------------------------------------------------------------------
local function refreshUnderground(chambers)
	if not chambers or not ugModal.Visible then return end
	local function isAdj(c, r)
		for _, off in ipairs({ { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 } }) do
			local nc, nr = c + off[1], r + off[2]
			if nc >= 1 and nc <= Config.UG_COLS and nr >= 1 and nr <= Config.UG_ROWS then
				if chambers[nr][nc].kind ~= "DIRT" and chambers[nr][nc].progress >= 100 then return true end
			end
		end
		return false
	end

	for r = 1, Config.UG_ROWS do
		for c = 1, Config.UG_COLS do
			local cell = chambers[r][c]
			local ui = ugCells[r][c]
			if cell.kind == "DIRT" then
				if isAdj(c, r) then
					ui.btn.BackgroundColor3 = Color3.fromRGB(108, 76, 52)
					ui.btn.Text = "+"
					ui.btn.TextColor3 = Color3.fromRGB(220, 200, 165)
					ui.sub.Text = "확장"
					ui.stroke.Transparency = 0.55
				else
					ui.btn.BackgroundColor3 = Color3.fromRGB(68, 48, 34)
					ui.btn.Text = ""
					ui.sub.Text = ""
					ui.stroke.Transparency = 0.92
				end
			elseif cell.kind == "TUNNEL" then
				ui.btn.BackgroundColor3 = Color3.fromRGB(36, 26, 20)
				ui.btn.Text = "↕"
				ui.btn.TextColor3 = UI.TextMuted
				ui.sub.Text = "입구"
				ui.stroke.Transparency = 0.8
			else
				local sp = Config.CHAMBERS[cell.kind]
				ui.btn.BackgroundColor3 = Color3.fromRGB(38, 30, 26)
				ui.btn.Text = sp and sp.icon or "🏠"
				ui.btn.TextColor3 = UI.Text
				ui.sub.Text = if cell.progress < 100 then string.format("%d%%", math.floor(cell.progress)) else (sp and sp.name:sub(1, 6) or "")
				ui.stroke.Color = if sp then sp.color else UI.Accent
				ui.stroke.Transparency = if cell.progress < 100 then 0.5 else 0.15
			end
		end
	end
end

R.WorldSnapshot.OnClientEvent:Connect(function(snap)
	local sSpec = Config.SEASONS[snap.season] or Config.SEASONS.SPRING
	local hr = math.floor(snap.hour or 12)
	local mn = math.floor(((snap.hour or 12) - hr) * 60)
	local timeIcon = if snap.isRaining then "🌧️" elseif snap.isWinter then "❄️" elseif (hr < 6 or hr >= 20) then "🌙" else "☀️"

	calLbl.Text = string.format("%d년차 %s %s %d일 · %s %02d:%02d", snap.year or 1, sSpec.icon, sSpec.name, snap.day or 1, timeIcon, hr, mn)
	topBorder.Color = sSpec.color

	Lighting.ClockTime = snap.hour or 14
	rainParticle.Enabled = snap.isRaining == true
	snowParticle.Enabled = snap.isWinter == true

	local seenCol = {}
	local colColors = {}
	colonyById = {}
	myColonyData = nil
	for _, c in ipairs(snap.colonies) do
		colonyById[c.id] = c
		if c.ownerUserId == player.UserId then myColonyData = c end
	end

	for _, c in ipairs(snap.colonies) do
		seenCol[c.id] = true
		colColors[c.id] = c.color
		local isTarget = (myColonyData ~= nil and myColonyData.attackTargetId == c.id and myColonyData.command == "ATTACK")
		updateNestVisual(c, isTarget)
	end
	for cid, entry in pairs(nestVisuals) do
		if not seenCol[cid] then entry.model:Destroy(); nestVisuals[cid] = nil end
	end

	if myColonyData then
		if not centeredOnce then
			centeredOnce = true
			snapToMyNest()
			camFocus = camTargetFocus
		end
		foodMetric.Text = "🍎 " .. myColonyData.food
		popMetric.Text = string.format("🐜 %d/%d", myColonyData.antCount, myColonyData.maxAnts)
		nestMetric.Text = "🏰 Lv." .. myColonyData.nestLevel

		for cmdId, info in pairs(cmdButtons) do
			if myColonyData.command == cmdId then
				info.btn.BackgroundColor3 = info.color
				info.btn.BackgroundTransparency = 0
				info.btn.TextColor3 = Color3.fromRGB(16, 20, 26)
			else
				info.btn.BackgroundColor3 = UI.SurfaceElev
				info.btn.BackgroundTransparency = 0.65
				info.btn.TextColor3 = UI.TextMuted
			end
		end

		autoToggle.Text = if myColonyData.autoHatch then "자동 산란  ·  ON" else "자동 산란  ·  OFF"
		autoToggle.TextColor3 = if myColonyData.autoHatch then UI.Accent else UI.TextMuted
	end

	refreshUnderground(snap.myChambers)

	-- 군단 목록 (각 행을 클릭하면 그 군단으로 카메라 즉시 이동!)
	if rankDropdown.Visible then
		for _, ch in ipairs(rankList:GetChildren()) do if ch:IsA("TextButton") then ch:Destroy() end end
		for _, c in ipairs(snap.colonies) do
			local row = Instance.new("TextButton")
			row.Size = UDim2.new(1, 0, 0, 28)
			row.BackgroundColor3 = UI.SurfaceElev
			row.Text = ""
			row.Parent = rankList
			makeCorner(row, 8)
			local dot = Instance.new("Frame")
			dot.Position = UDim2.fromOffset(8, 9); dot.Size = UDim2.fromOffset(10, 10); dot.BackgroundColor3 = c.color; dot.Parent = row
			makeCorner(dot, 5)
			local lbl = Instance.new("TextLabel")
			lbl.Position = UDim2.fromOffset(24, 0); lbl.Size = UDim2.new(1, -28, 1, 0)
			lbl.BackgroundTransparency = 1; lbl.Font = UI.FontMed; lbl.TextSize = 11; lbl.TextColor3 = UI.Text
			lbl.TextXAlignment = Enum.TextXAlignment.Left; lbl.TextTruncate = Enum.TextTruncate.AtEnd
			lbl.Text = string.format("%s · Lv.%d · 🐜%d", c.name, c.nestLevel, c.antCount)
			lbl.Parent = row
			row.MouseButton1Click:Connect(function()
				panCameraTo(c.x, c.z)
			end)
		end
	end

	local seenAnt = {}
	latestAntData = {}
	local slackerFound = false
	for _, a in ipairs(snap.ants) do
		seenAnt[a.id] = true
		latestAntData[a.id] = a
		updateAntVisual(a, colColors[a.c] or Color3.new(1, 1, 1))
		if myColonyData and a.c == myColonyData.id and a.sl then slackerFound = true end
	end
	slackerPill.Visible = slackerFound

	for aid, entry in pairs(antVisuals) do
		if not seenAnt[aid] then entry.model:Destroy(); antVisuals[aid] = nil end
	end

	local sel = if selectedAntId then latestAntData[selectedAntId] else nil
	if sel then
		local spec = Config.ANT_TYPES[sel.k]
		local ownerCol = colonyById[sel.c]
		local isMine = myColonyData ~= nil and sel.c == myColonyData.id
		local qName = if sel.q == "SLACKER" then "농땡이" elseif sel.q == "GLUTTON" then "먹보" elseif sel.q == "BRAVE" then "열혈" else "성실"
		inspTitle.Text = string.format("%s %s Lv.%d  (%s)", spec.icon, spec.name, sel.lv, if isMine then "내 개미" else (ownerCol and ownerCol.name or "외부"))
		inspAge.Text = string.format("생후 %d초 / 예상 %d초  ·  성격: %s  ·  HP %d/%d", sel.age or 0, sel.maxAge or 120, qName, sel.hp, sel.mhp)
		inspTask.Text = "작업: " .. (sel.task or "이동 중")
		inspBorder.Color = if ownerCol then ownerCol.color else UI.Accent
		inspBtnRow.Visible = isMine
		inspCard.Size = if isMine then UDim2.fromOffset(258, 114) else UDim2.fromOffset(258, 74)
		inspCard.Visible = true
	else
		inspCard.Visible = false
	end

	local seenFood = {}
	for _, f in ipairs(snap.foods) do seenFood[f.id] = true; updateFoodVisual(f) end
	for fid, p in pairs(foodVisuals) do
		if not seenFood[fid] then p:Destroy(); foodVisuals[fid] = nil end
	end
end)

----------------------------------------------------------------------
-- 7. 매 프레임 루프
----------------------------------------------------------------------
RunService.RenderStepped:Connect(function(dt: number)
	local moveSpeed = camHeight * 1.35
	local dx, dz = 0, 0
	if UserInputService:IsKeyDown(Enum.KeyCode.W) or UserInputService:IsKeyDown(Enum.KeyCode.Up) then dz -= 1 end
	if UserInputService:IsKeyDown(Enum.KeyCode.S) or UserInputService:IsKeyDown(Enum.KeyCode.Down) then dz += 1 end
	if UserInputService:IsKeyDown(Enum.KeyCode.A) or UserInputService:IsKeyDown(Enum.KeyCode.Left) then dx -= 1 end
	if UserInputService:IsKeyDown(Enum.KeyCode.D) or UserInputService:IsKeyDown(Enum.KeyCode.Right) then dx += 1 end

	if dx ~= 0 or dz ~= 0 then
		local v = Vector3.new(dx, 0, dz).Unit * moveSpeed * dt
		panCameraTo(camTargetFocus.X + v.X, camTargetFocus.Z + v.Z)
	end

	camFocus = camFocus:Lerp(camTargetFocus, math.min(1, dt * 10))
	camera.CameraType = Enum.CameraType.Scriptable
	local camPos = camFocus + Vector3.new(0, camHeight, camHeight * camAngleOffset)
	camera.CFrame = CFrame.lookAt(camPos, camFocus)
	weatherEmitterPart.Position = camFocus + Vector3.new(0, 40, 0)

	local alpha = math.min(1, dt * 9)
	local t = os.clock()
	for id, entry in pairs(antVisuals) do
		local diff = entry.targetPos - entry.curPos
		if diff.Magnitude > 0.05 then entry.facing = math.atan2(diff.X, diff.Z) end
		entry.curPos = entry.curPos:Lerp(entry.targetPos, alpha)

		local jumpY = 0
		if entry.jumpBoost > 0 then
			entry.jumpBoost = math.max(0, entry.jumpBoost - dt * 2.4)
			jumpY = math.sin(entry.jumpBoost * math.pi) * 3.2
		end

		local wobble = math.sin(t * 14 + id) * 0.08
		local baseCF = CFrame.new(entry.curPos + Vector3.new(0, jumpY, 0)) * CFrame.Angles(0, entry.facing, wobble)
		local sc = entry.scale
		entry.root.CFrame = baseCF
		entry.head.CFrame = baseCF * CFrame.new(0, 0.05, 0.95 * sc)
		entry.abdomen.CFrame = baseCF * CFrame.new(0, 0.1, -1.05 * sc)
		entry.crumb.CFrame = baseCF * CFrame.new(0, 0.3, 1.5 * sc)
		entry.teamDisc.CFrame = CFrame.new(entry.curPos.X, entry.groundY + 0.18, entry.curPos.Z) * CFrame.Angles(0, 0, math.rad(90))
		entry.slackRing.CFrame = CFrame.new(entry.curPos.X, entry.groundY + 0.22, entry.curPos.Z) * CFrame.Angles(0, 0, math.rad(90))

		if entry.kind == "Soldier" then entry.hat.CFrame = baseCF * CFrame.new(0, 0.05, 1.55 * sc)
		elseif entry.kind == "Engineer" then entry.hat.CFrame = baseCF * CFrame.new(0, 0.55 * sc, 0.95 * sc)
		elseif entry.kind == "Nurse" then entry.hat.CFrame = baseCF * CFrame.new(0, 0.65 * sc, 0)
		else entry.hat.CFrame = baseCF * CFrame.new(0, 0.5 * sc, 1.25 * sc) end
	end
end)
