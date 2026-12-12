-- ServerScriptService/WorldBuilder.luau
-- 로블록스 네이티브 Terrain(지형) + 맑은 시냇물 + 나무 다리 3개 + 아기자기한 숲속 정원 계곡 생성

local Workspace = game:GetService("Workspace")
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local AntConfig = require(ReplicatedStorage:WaitForChild("AntShared"):WaitForChild("AntConfig"))

local WorldBuilder = {}

local function part(props, parent)
	local p = Instance.new("Part")
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for k, v in pairs(props) do
		(p :: any)[k] = v
	end
	p.Parent = parent
	return p
end

-- 아기자기한 다층 소나무 / 벚나무
local function buildTree(parent: Instance, pos: Vector3, scale: number, leafColor: Color3)
	local m = Instance.new("Model")
	m.Name = "StylizedTree"
	m.Parent = parent

	part({
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(7 * scale, 2.2 * scale, 2.2 * scale),
		CFrame = CFrame.new(pos + Vector3.new(0, 3.5 * scale, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		Material = Enum.Material.Wood,
		Color = Color3.fromRGB(122, 86, 58),
	}, m)

	local tiers = {
		{ y = 7.5, r = 6.2 },
		{ y = 11.0, r = 4.6 },
		{ y = 13.8, r = 3.0 },
	}
	for _, t in ipairs(tiers) do
		part({
			Shape = Enum.PartType.Ball,
			Size = Vector3.new(t.r * 2 * scale, t.r * 1.15 * scale, t.r * 2 * scale),
			Position = pos + Vector3.new(0, t.y * scale, 0),
			Material = Enum.Material.SmoothPlastic,
			Color = leafColor,
		}, m)
	end
end

-- 아기자기한 나무 다리 (시냇물을 건너는 전략 길목)
local function buildBridge(parent: Instance, center: Vector3, length: number, width: number, rotY: number)
	local m = Instance.new("Model")
	m.Name = "WoodenBridge"
	m.Parent = parent

	local cf = CFrame.new(center) * CFrame.Angles(0, math.rad(rotY), 0)
	part({
		Size = Vector3.new(width, 1.0, length),
		CFrame = cf * CFrame.new(0, 0.5, 0),
		Material = Enum.Material.WoodPlanks,
		Color = Color3.fromRGB(168, 122, 82),
	}, m)

	-- 좌우 난간
	for _, side in ipairs({ -width * 0.46, width * 0.46 }) do
		part({
			Size = Vector3.new(0.8, 1.8, length),
			CFrame = cf * CFrame.new(side, 1.7, 0),
			Material = Enum.Material.Wood,
			Color = Color3.fromRGB(132, 92, 58),
		}, m)
	end
end

-- 귀여운 점박이 버섯
local function buildMushroom(parent: Instance, pos: Vector3, scale: number, capColor: Color3)
	local m = Instance.new("Model")
	m.Name = "Mushroom"
	m.Parent = parent

	part({
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(3.4 * scale, 1.4 * scale, 1.4 * scale),
		CFrame = CFrame.new(pos + Vector3.new(0, 1.7 * scale, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		Material = Enum.Material.SmoothPlastic,
		Color = Color3.fromRGB(248, 238, 222),
	}, m)

	part({
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(4.6 * scale, 2.5 * scale, 4.6 * scale),
		Position = pos + Vector3.new(0, 3.4 * scale, 0),
		Material = Enum.Material.SmoothPlastic,
		Color = capColor,
	}, m)
end

-- 조명 & 대기 (따뜻한 미니어처 동화 숲 느낌)
local function setupAtmosphere()
	Lighting.ClockTime = 14.6
	Lighting.Brightness = 2.2
	Lighting.Ambient = Color3.fromRGB(108, 126, 118)
	Lighting.OutdoorAmbient = Color3.fromRGB(128, 146, 142)
	Lighting.GlobalShadows = true
	Lighting.EnvironmentDiffuseScale = 0.7
	Lighting.EnvironmentSpecularScale = 0.5

	for _, ch in ipairs(Lighting:GetChildren()) do
		if ch:IsA("Atmosphere") or ch:IsA("SunRaysEffect") or ch:IsA("ColorCorrectionEffect") then
			ch:Destroy()
		end
	end

	local atmo = Instance.new("Atmosphere")
	atmo.Density = 0.24
	atmo.Offset = 0.35
	atmo.Color = Color3.fromRGB(218, 236, 250)
	atmo.Decay = Color3.fromRGB(154, 186, 210)
	atmo.Glare = 0.15
	atmo.Haze = 1.2
	atmo.Parent = Lighting

	local sun = Instance.new("SunRaysEffect")
	sun.Intensity = 0.08
	sun.Spread = 0.6
	sun.Parent = Lighting

	local cc = Instance.new("ColorCorrectionEffect")
	cc.Contrast = 0.08
	cc.Saturation = 0.14
	cc.Parent = Lighting
end

function WorldBuilder.Build()
	setupAtmosphere()

	local terrain = Workspace.Terrain
	terrain:Clear()
	terrain.WaterColor = Color3.fromRGB(82, 188, 238)
	terrain.WaterTransparency = 0.35
	terrain.WaterWaveSize = 0.12
	terrain.WaterWaveSpeed = 6

	local half = AntConfig.MAP_HALF

	-- 1) 기본 넓은 초원 Terrain 생성 (Y = -12 ~ 0)
	terrain:FillBlock(
		CFrame.new(0, -6, 0),
		Vector3.new(half * 2 + 80, 12, half * 2 + 80),
		Enum.Material.Grass
	)

	-- 2) 외곽을 둘러싼 아기자기한 자연 언덕 테두리 (판떼기 느낌 완전 제거!)
	for i = 1, 24 do
		local ang = (i / 24) * math.pi * 2
		local r = half + 26 + (i % 3) * 8
		local hx, hz = math.cos(ang) * r, math.sin(ang) * r
		local hRadius = 24 + (i % 4) * 5
		terrain:FillBall(Vector3.new(hx, 6 + (i % 3) * 4, hz), hRadius, Enum.Material.Grass)
		if i % 3 == 0 then
			terrain:FillBall(Vector3.new(hx * 0.96, 12, hz * 0.96), 14, Enum.Material.Rock)
		end
	end

	-- 3) 계곡을 가로지르는 S자 시냇물 + 모래 둑
	for step = -150, 150, 12 do
		local riverZ = math.sin(step * 0.022) * 26
		-- 중앙 꿀 섬(반경 28)은 물이 비켜가도록
		if math.sqrt(step * step + riverZ * riverZ) > 30 then
			terrain:FillBlock(CFrame.new(step, -2.5, riverZ), Vector3.new(18, 6, 18), Enum.Material.Air)
			terrain:FillBlock(CFrame.new(step, -4.5, riverZ), Vector3.new(18, 3.2, 18), Enum.Material.Water)
		end
	end

	-- 4) 중앙 황금 꿀 섬 (쟁탈전 핫스팟, 살짝 도드라진 초원 + 꽃길)
	terrain:FillCylinder(CFrame.new(0, -1.5, 0), 4, 28, Enum.Material.LeafyGrass)

	-- 5) 6개 개미굴 후보 터를 부드러운 흙 터로 조성
	for _, slot in ipairs(AntConfig.NEST_SLOTS) do
		terrain:FillCylinder(CFrame.new(slot.X, -1.8, slot.Z), 4, 15, Enum.Material.Ground)
	end

	-- 6) 장식 오브젝트 폴더
	local old = Workspace:FindFirstChild("AntGardenWorld")
	if old then old:Destroy() end
	local world = Instance.new("Folder")
	world.Name = "AntGardenWorld"
	world.Parent = Workspace

	-- 시냇물을 건너는 아기자기한 나무 다리 3개
	buildBridge(world, Vector3.new(-72, 0.2, math.sin(-72 * 0.022) * 26), 24, 11, 0)
	buildBridge(world, Vector3.new(72, 0.2, math.sin(72 * 0.022) * 26), 24, 11, 0)
	buildBridge(world, Vector3.new(0, 0.2, 34), 16, 10, 0)

	-- 외곽 숲 나무 (소나무 + 벚꽃나무 혼합)
	local leafPalette = {
		Color3.fromRGB(76, 168, 92),
		Color3.fromRGB(98, 192, 106),
		Color3.fromRGB(255, 178, 206), -- 벚꽃나무 포인트!
		Color3.fromRGB(122, 198, 94),
	}
	for i = 1, 36 do
		local ang = (i / 36) * math.pi * 2
		local r = half - 6 + (i % 3) * 8
		local tx, tz = math.cos(ang) * r, math.sin(ang) * r
		buildTree(world, Vector3.new(tx, 0, tz), 0.95 + (i % 3) * 0.28, leafPalette[(i % #leafPalette) + 1])
	end

	-- 정원 곳곳에 아기자기한 버섯 & 이끼 바위
	local mushrooms = {
		{ Vector3.new(-46, 0, 52), 1.3, Color3.fromRGB(238, 86, 94) },
		{ Vector3.new(-40, 0, 57), 0.85, Color3.fromRGB(248, 156, 86) },
		{ Vector3.new(48, 0, -48), 1.4, Color3.fromRGB(238, 86, 94) },
		{ Vector3.new(54, 0, 44), 1.15, Color3.fromRGB(186, 122, 242) },
		{ Vector3.new(-52, 0, -42), 1.25, Color3.fromRGB(246, 186, 72) },
		{ Vector3.new(18, 0, -18), 0.9, Color3.fromRGB(238, 86, 94) },
	}
	for _, ms in ipairs(mushrooms) do
		buildMushroom(world, ms[1], ms[2], ms[3])
	end

	-- 꽃밭 포인트
	local flowerColors = {
		Color3.fromRGB(255, 142, 182),
		Color3.fromRGB(255, 226, 96),
		Color3.fromRGB(142, 206, 255),
		Color3.fromRGB(255, 252, 244),
	}
	for i = 1, 32 do
		local ang = (i / 32) * math.pi * 2
		local rad = 24 + (i % 4) * 26
		local fx, fz = math.cos(ang) * rad, math.sin(ang) * rad
		part({
			Shape = Enum.PartType.Ball,
			Size = Vector3.new(1.8, 1.0, 1.8),
			Position = Vector3.new(fx, 0.5, fz),
			Material = Enum.Material.SmoothPlastic,
			Color = flowerColors[(i % #flowerColors) + 1],
			CanCollide = false,
		}, world)
	end

	return world
end

return WorldBuilder
