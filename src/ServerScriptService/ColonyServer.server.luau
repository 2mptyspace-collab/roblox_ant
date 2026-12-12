-- ServerScriptService/ColonyServer.server.luau
-- v4: 사계절·낮/밤 달력, 예측 불가 자연재해(급류/폭염/겨울눈), 지하 7x5 개미굴 기능방 확장(본인만 열람), 개미 개별 작업상태, 단독 적 굴 잠입 탐험

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local DataStoreService = game:GetService("DataStoreService")

Players.CharacterAutoLoads = false

local Shared = ReplicatedStorage:WaitForChild("AntShared")
local Config = require(Shared:WaitForChild("AntConfig"))
local WorldBuilder = require(script.Parent:WaitForChild("WorldBuilder"))

WorldBuilder.Build()

----------------------------------------------------------------------
-- 리모트 생성
----------------------------------------------------------------------
local remotes = Instance.new("Folder")
remotes.Name = "AntRemotes"

local function makeEvent(name: string): RemoteEvent
	local e = Instance.new("RemoteEvent")
	e.Name = name
	e.Parent = remotes
	return e
end

local R = {
	WorldSnapshot = makeEvent("WorldSnapshot"),     -- S->C 지상 생태계 + 달력/계절 + (본인 전용) 지하 굴
	QueenCommand = makeEvent("QueenCommand"),       -- C->S ("GATHER"|"DEFEND"|"ATTACK"|"EXPAND")
	HatchAnt = makeEvent("HatchAnt"),               -- C->S (antKind)
	ToggleAutoHatch = makeEvent("ToggleAutoHatch"), -- C->S ()
	ScoldAnt = makeEvent("ScoldAnt"),               -- C->S (antId?)
	MigrateQueen = makeEvent("MigrateQueen"),       -- C->S ()
	SetAttackTarget = makeEvent("SetAttackTarget"), -- C->S (targetColonyId)
	DigChamber = makeEvent("DigChamber"),           -- C->S (col, row, chamberKind)
	SendSoloScout = makeEvent("SendSoloScout"),     -- C->S (antId, targetColonyId?)
	CombatFx = makeEvent("CombatFx"),               -- S->C (fxKind, x, z)
	ColonyAlert = makeEvent("ColonyAlert"),         -- S->C (title, desc, color)
}
remotes.Parent = ReplicatedStorage

----------------------------------------------------------------------
-- DataStore 영구 저장
----------------------------------------------------------------------
local store = nil
pcall(function()
	store = DataStoreService:GetDataStore("AntQueenEmpire_v2")
end)

local function loadQueenSave(userId: number)
	local save = { queenLevel = 1, queenExp = 0, bestNestLevel = 1, totalKills = 0, totalScolds = 0, totalMigrations = 0 }
	if store and userId > 0 then
		local ok, res = pcall(function() return store:GetAsync("q_" .. userId) end)
		if ok and type(res) == "table" then
			save.queenLevel = math.max(1, tonumber(res.queenLevel) or 1)
			save.queenExp = math.max(0, tonumber(res.queenExp) or 0)
			save.bestNestLevel = math.clamp(tonumber(res.bestNestLevel) or 1, 1, Config.MAX_NEST_LEVEL)
			save.totalKills = math.max(0, tonumber(res.totalKills) or 0)
			save.totalScolds = math.max(0, tonumber(res.totalScolds) or 0)
			save.totalMigrations = math.max(0, tonumber(res.totalMigrations) or 0)
		end
	end
	return save
end

local function writeQueenSave(userId: number, save)
	if not store or userId <= 0 then return end
	local copy = table.clone(save)
	task.spawn(function()
		pcall(function() store:SetAsync("q_" .. userId, copy) end)
	end)
end

----------------------------------------------------------------------
-- 시뮬레이션 상태 & 달력/사계절
----------------------------------------------------------------------
local colonies = {}
local ants = {}
local foods = {}
local playerColony = {}
local nextColonyId = 1
local nextAntId = 1
local nextFoodId = 1

-- 사계절 + 낮/밤 달력 상태
local calYear = 1
local calSeasonIdx = 1 -- 1:SPRING, 2:SUMMER, 3:AUTUMN, 4:WINTER
local calDay = 1
local calHour = 9.0    -- 오전 9시 시작
local isRaining = false
local rainEndsAt = 0

local function getSeasonId(): string
	return Config.SEASON_ORDER[calSeasonIdx]
end

local function isNight(): boolean
	return calHour < 6.0 or calHour >= 20.0
end

local function dist2D(x1, z1, x2, z2): number
	local dx, dz = x2 - x1, z2 - z1
	return math.sqrt(dx * dx + dz * dz)
end

local function moveToward(x, z, tx, tz, maxStep)
	local dx, dz = tx - x, tz - z
	local d = math.sqrt(dx * dx + dz * dz)
	if d <= maxStep or d < 0.001 then
		return tx, tz, true
	end
	return x + (dx / d) * maxStep, z + (dz / d) * maxStep, false
end

local function notifyColony(col, title: string, desc: string, color: Color3?)
	if col.player and col.player.Parent then
		R.ColonyAlert:FireClient(col.player, title, desc, color or Color3.fromRGB(255, 214, 102))
	end
end

local function grantQueenExp(col, amount: number)
	if not col.save then return end
	col.save.queenExp += amount
	local need = col.save.queenLevel * 60
	if col.save.queenExp >= need then
		col.save.queenExp -= need
		col.save.queenLevel += 1
		notifyColony(col, string.format("👑 여왕개미 Lv.%d 진화!", col.save.queenLevel), "모든 개미의 기본 능력이 영구 +5% 상승합니다!", Color3.fromRGB(255, 212, 72))
	end
	if col.player then
		local ls = col.player:FindFirstChild("leaderstats")
		if ls then
			local qv = ls:FindFirstChild("여왕Lv") :: IntValue?
			local nv = ls:FindFirstChild("굴Lv") :: IntValue?
			if qv then qv.Value = col.save.queenLevel end
			if nv then nv.Value = col.nestLevel end
		end
	end
end

-- 지하 개미굴(7x5) 초기화 & 기능 방 집계
local function createInitialChambers()
	local grid = {}
	for r = 1, Config.UG_ROWS do
		grid[r] = {}
		for c = 1, Config.UG_COLS do
			grid[r][c] = { kind = "DIRT", progress = 0 }
		end
	end
	grid[1][4] = { kind = "TUNNEL", progress = 100 }
	grid[2][4] = { kind = "QUEEN", progress = 100 }
	grid[2][3] = { kind = "STORAGE", progress = 100 }
	return grid
end

local function countChambers(col, kind: string): number
	local n = 0
	for r = 1, Config.UG_ROWS do
		for c = 1, Config.UG_COLS do
			local cell = col.chambers[r][c]
			if cell.kind == kind and cell.progress >= 100 then
				n += 1
			end
		end
	end
	return n
end

local function countTotalRooms(col): number
	local n = 0
	for r = 1, Config.UG_ROWS do
		for c = 1, Config.UG_COLS do
			local cell = col.chambers[r][c]
			if cell.kind ~= "DIRT" and cell.progress >= 100 then
				n += 1
			end
		end
	end
	return n
end

local function isAdjacentToDug(col, c: number, r: number): boolean
	for _, off in ipairs({ { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 } }) do
		local nc, nr = c + off[1], r + off[2]
		if nc >= 1 and nc <= Config.UG_COLS and nr >= 1 and nr <= Config.UG_ROWS then
			if col.chambers[nr][nc].kind ~= "DIRT" and col.chambers[nr][nc].progress >= 100 then
				return true
			end
		end
	end
	return false
end

local function getColonyAntCount(colonyId: number): number
	local n = 0
	for _, a in pairs(ants) do
		if a.colonyId == colonyId then n += 1 end
	end
	return n
end

local function getColonyMaxAnts(col): number
	return Config.MAX_ANTS_BASE + (col.nestLevel - 1) * Config.ANTS_PER_NEST_LV + countChambers(col, "NURSERY") * 4
end

local function pickFreeSlot(excludeSlot: number?): number
	local used = {}
	for _, c in pairs(colonies) do used[c.slotIndex] = true end
	local candidates = {}
	for i = 1, #Config.NEST_SLOTS do
		if not used[i] and i ~= excludeSlot then table.insert(candidates, i) end
	end
	if #candidates > 0 then return candidates[math.random(1, #candidates)] end
	return ((excludeSlot or 0) % #Config.NEST_SLOTS) + 1
end

----------------------------------------------------------------------
-- 먹이 생성
----------------------------------------------------------------------
local function spawnFood(kind: string?, nearX: number?, nearZ: number?)
	local count = 0
	for _ in pairs(foods) do count += 1 end
	if count >= 46 then return end

	local fKind = kind
	if not fKind then
		local r = math.random()
		if getSeasonId() == "AUTUMN" and r < 0.35 then fKind = "GOLDEN"
		elseif r < 0.14 then fKind = "GOLDEN"
		elseif r < 0.50 then fKind = "BERRY"
		else fKind = "SUGAR" end
	end

	local x, z
	if nearX and nearZ then
		x = math.clamp(nearX + math.random(-14, 14), -Config.MAP_HALF + 12, Config.MAP_HALF - 12)
		z = math.clamp(nearZ + math.random(-14, 14), -Config.MAP_HALF + 12, Config.MAP_HALF - 12)
	elseif math.random() < 0.45 then
		local ang = math.random() * math.pi * 2
		local rad = math.random(4, 34)
		x, z = math.cos(ang) * rad, math.sin(ang) * rad
	else
		x = math.random(-Config.MAP_HALF + 16, Config.MAP_HALF - 16)
		z = math.random(-Config.MAP_HALF + 16, Config.MAP_HALF - 16)
	end

	local amount = if fKind == "GOLDEN" then 65 elseif fKind == "BERRY" then 34 else 20
	local id = nextFoodId
	nextFoodId += 1
	foods[id] = { id = id, x = x, z = z, amount = amount, maxAmount = amount, kind = fKind }
end

for _ = 1, 26 do spawnFood(nil, nil, nil) end

----------------------------------------------------------------------
-- 개미 생성 & 레벨업
----------------------------------------------------------------------
local function spawnAnt(col, kind: string)
	local spec = Config.ANT_TYPES[kind]
	if not spec or getColonyAntCount(col.id) >= getColonyMaxAnts(col) then return nil end

	local geneMult = 1 + ((col.save and col.save.queenLevel or 1) - 1) * 0.05
	local barracksBonus = if kind == "Soldier" then (1 + countChambers(col, "BARRACKS") * 0.15) else 1.0

	local quirk = "NONE"
	local roll = math.random()
	if (kind == "Worker" or kind == "Engineer") and roll < 0.14 then quirk = "SLACKER"
	elseif kind == "Worker" and roll < 0.20 then quirk = "GLUTTON"
	elseif roll < 0.28 then quirk = "BRAVE" end

	local maxHp = math.floor(spec.hp * geneMult * barracksBonus)
	local atk = math.floor(spec.atk * geneMult * barracksBonus * (if quirk == "BRAVE" then 1.25 else 1.0))

	local id = nextAntId
	nextAntId += 1
	local ang = math.random() * math.pi * 2
	local ant = {
		id = id,
		colonyId = col.id,
		kind = kind,
		x = col.x + math.cos(ang) * 4,
		z = col.z + math.sin(ang) * 4,
		hp = maxHp,
		maxHp = maxHp,
		atk = atk,
		level = 1,
		xp = 0,
		age = 0,
		maxAge = spec.lifespan * (0.85 + math.random() * 0.3),
		carrying = 0,
		quirk = quirk,
		isSlacking = false,
		slackUntil = 0,
		scoldedUntil = 0,
		atkCd = 0,
		task = "출동 준비 중",
		soloTargetId = nil,      -- 단독 잠입 탐험 대상 굴
		soloReturning = false,   -- 탐험 후 귀환 중
		targetX = col.x,
		targetZ = col.z,
	}
	ants[id] = ant
	return ant
end

local function giveAntXP(ant, col, amount: number)
	if ant.level >= 3 then return end
	local spec = Config.ANT_TYPES[ant.kind]
	ant.xp += amount
	if ant.xp >= spec.xpToLevel * ant.level then
		ant.xp = 0
		ant.level += 1
		ant.maxHp = math.floor(ant.maxHp * 1.35)
		ant.hp = ant.maxHp
		ant.atk = math.floor(ant.atk * 1.35)
		grantQueenExp(col, 8)
	end
end

----------------------------------------------------------------------
-- 군단 생성 & 이주
----------------------------------------------------------------------
local function populateStarterAnts(col)
	spawnAnt(col, "Worker")
	spawnAnt(col, "Worker")
	spawnAnt(col, "Engineer")
	spawnAnt(col, "Soldier")
	spawnAnt(col, "Nurse")
end

local function createColony(name: string, isAI: boolean, player: Player?, colorIdx: number)
	local slotIndex = pickFreeSlot(nil)
	local pos = Config.NEST_SLOTS[slotIndex]
	local id = nextColonyId
	nextColonyId += 1

	local save = if player then loadQueenSave(player.UserId) else {
		queenLevel = 1, queenExp = 0, bestNestLevel = 1, totalKills = 0, totalScolds = 0, totalMigrations = 0,
	}

	local col = {
		id = id,
		name = name,
		isAI = isAI,
		player = player,
		ownerUserId = if player then player.UserId else 0,
		color = Config.COLONY_COLORS[((colorIdx - 1) % #Config.COLONY_COLORS) + 1],
		slotIndex = slotIndex,
		x = pos.X,
		z = pos.Z,
		nestLevel = 1,
		nestHp = Config.NEST_LEVELS[1].hp,
		maxNestHp = Config.NEST_LEVELS[1].hp,
		food = 80,
		wallLevel = 0,
		chambers = createInitialChambers(),
		command = "GATHER",
		attackTargetId = nil,
		autoHatch = true,
		hatchTimer = 0,
		aiDecisionTimer = 0,
		save = save,
	}
	colonies[id] = col
	populateStarterAnts(col)
	spawnFood("SUGAR", col.x + 16, col.z - 12)
	spawnFood("BERRY", col.x - 16, col.z + 10)
	spawnFood("SUGAR", col.x + 12, col.z + 16)
	return col
end

local function migrateColony(col, reason: string)
	for id, a in pairs(ants) do
		if a.colonyId == col.id then ants[id] = nil end
	end
	local newSlot = pickFreeSlot(col.slotIndex)
	local newPos = Config.NEST_SLOTS[newSlot]
	col.slotIndex = newSlot
	col.x = newPos.X
	col.z = newPos.Z
	col.nestLevel = 1
	col.maxNestHp = Config.NEST_LEVELS[1].hp
	col.nestHp = col.maxNestHp
	col.food = 75
	col.wallLevel = 0
	col.chambers = createInitialChambers()
	col.command = "GATHER"
	col.save.totalMigrations += 1
	populateStarterAnts(col)
	if col.player then
		writeQueenSave(col.player.UserId, col.save)
		notifyColony(col, "🏃 여왕 이주 완료!", reason, Color3.fromRGB(255, 168, 92))
	end
end

-- AI 라이벌 2곳
createColony("붉은 불개미", true, nil, 2)
createColony("푸른 숲개미", true, nil, 3)

local function chooseBalancedAntKind(col): string
	local counts = { Worker = 0, Soldier = 0, Engineer = 0, Scout = 0, Nurse = 0 }
	for _, a in pairs(ants) do
		if a.colonyId == col.id then counts[a.kind] = (counts[a.kind] or 0) + 1 end
	end
	if counts.Worker < 3 then return "Worker" end
	if counts.Engineer < 2 then return "Engineer" end
	if counts.Nurse < 1 then return "Nurse" end
	if col.command == "ATTACK" or col.command == "DEFEND" then
		if counts.Soldier < counts.Worker + 2 then return "Soldier" end
	end
	if counts.Scout < 2 then return "Scout" end
	if counts.Soldier < counts.Worker then return "Soldier" end
	return "Worker"
end

local function tryHatch(col, kind: string): boolean
	local spec = Config.ANT_TYPES[kind]
	if not spec or col.food < spec.cost or getColonyAntCount(col.id) >= getColonyMaxAnts(col) then
		return false
	end
	col.food -= spec.cost
	spawnAnt(col, kind)
	return true
end

-- 지하 방 자동 확장(공병이 예약된 방을 우선 파고, EXPAND면 알아서 새 방도 개척)
local function findNextDigTask(col)
	for r = 1, Config.UG_ROWS do
		for c = 1, Config.UG_COLS do
			local cell = col.chambers[r][c]
			if cell.kind ~= "DIRT" and cell.progress < 100 then
				return r, c, cell
			end
		end
	end
	return nil, nil, nil
end

----------------------------------------------------------------------
-- 메인 시뮬레이션 루프 (0.2초 틱)
----------------------------------------------------------------------
local foodSpawnAcc = 0
local upkeepAcc = 0

task.spawn(function()
	while true do
		local dt = Config.TICK_RATE
		task.wait(dt)
		local now = os.clock()

		-- 1) 낮/밤 & 사계절 달력 진행
		calHour += (24 / Config.DAY_REAL_SECONDS) * dt
		if calHour >= 24 then
			calHour -= 24
			calDay += 1
			if calDay > Config.DAYS_PER_SEASON then
				calDay = 1
				calSeasonIdx = (calSeasonIdx % #Config.SEASON_ORDER) + 1
				if calSeasonIdx == 1 then calYear += 1 end
				local sSpec = Config.SEASONS[getSeasonId()]
				isRaining = false
				for _, col in pairs(colonies) do
					notifyColony(col, string.format("%s %d년차 %s이 왔습니다", sSpec.icon, calYear, sSpec.name), sSpec.desc, sSpec.color)
				end
			end
		end

		local seasonId = getSeasonId()
		local seasonSpec = Config.SEASONS[seasonId]
		local isWinter = (seasonId == "WINTER")
		local isSummerHeat = (seasonId == "SUMMER" and calHour >= 11 and calHour <= 16)

		-- 예측 불가 갑작스런 비 (봄/여름/가을)
		if isRaining and now >= rainEndsAt then
			isRaining = false
		elseif not isRaining and not isWinter and math.random() < (seasonSpec.rainChance * dt * 0.04) then
			isRaining = true
			rainEndsAt = now + math.random(16, 26)
			for _, col in pairs(colonies) do
				notifyColony(col, "🌧️ 갑작스런 폭우!", "배수로가 없으면 야외 개미가 빗물에 휩쓸릴 수 있습니다!", Color3.fromRGB(102, 178, 255))
			end
		end

		-- 2) 먹이 리스폰 (겨울에는 거의 안 생김)
		foodSpawnAcc += dt * seasonSpec.foodMult
		if foodSpawnAcc >= 2.2 then
			foodSpawnAcc = 0
			spawnFood(nil, nil, nil)
		end

		-- 3) 군단별 유지비·부화·날씨 피해·지하 굴 성장
		upkeepAcc += dt
		local doUpkeep = upkeepAcc >= 2.0
		if doUpkeep then upkeepAcc = 0 end

		for _, col in pairs(colonies) do
			local antCount = getColonyAntCount(col.id)
			local nurseCount = 0
			for _, a in pairs(ants) do
				if a.colonyId == col.id and a.kind == "Nurse" then nurseCount += 1 end
			end
			local storageCount = countChambers(col, "STORAGE")
			local nurseryCount = countChambers(col, "NURSERY")
			local drainageCount = countChambers(col, "DRAINAGE")
			local heaterCount = countChambers(col, "HEATER")

			-- 굴 레벨은 완성된 지하 방 개수에 따라 자연스럽게 상승!
			local rooms = countTotalRooms(col)
			local targetNestLv = math.clamp(1 + math.floor((rooms - 2) / 2), 1, Config.MAX_NEST_LEVEL)
			if targetNestLv > col.nestLevel then
				col.nestLevel = targetNestLv
				col.maxNestHp = Config.NEST_LEVELS[targetNestLv].hp
				col.nestHp = col.maxNestHp
				if col.nestLevel > col.save.bestNestLevel then col.save.bestNestLevel = col.nestLevel end
				grantQueenExp(col, 25)
				notifyColony(col, string.format("🏰 개미굴 Lv.%d 성장!", col.nestLevel), Config.NEST_LEVELS[col.nestLevel].name .. " 완성!", Color3.fromRGB(255, 214, 72))
			end

			if doUpkeep and antCount > 0 then
				local storageSave = math.max(0.55, 1 - storageCount * 0.12)
				local winterSave = if isWinter then math.max(0.5, 1 - heaterCount * 0.22) else 1.0
				local upkeep = antCount * 0.42 * seasonSpec.upkeepMult * storageSave * winterSave
				col.food = math.max(0, col.food - upkeep)
				if col.food <= 0 then
					for _, a in pairs(ants) do
						if a.colonyId == col.id then a.hp -= 3.5 end
					end
				end

				-- 겨울 보온실 부족 시 한파 피해
				if isWinter and heaterCount == 0 then
					for _, a in pairs(ants) do
						if a.colonyId == col.id and dist2D(a.x, a.z, col.x, col.z) > 16 then
							a.hp -= 3
						end
					end
				end

				-- 폭우 시 배수로 부족 -> 굴 침수 + 야외 개미 급류 휩쓸림(예측 불가 즉사!)
				if isRaining then
					local risk = math.max(0, 2 - drainageCount)
					if risk > 0 then
						col.nestHp = math.max(10, col.nestHp - risk * 3)
						for _, a in pairs(ants) do
							if a.colonyId == col.id and dist2D(a.x, a.z, col.x, col.z) > 18 then
								if math.random() < (0.035 * risk) then
									a.hp = 0
									notifyColony(col, "🌊 빗물 급류 사고!", Config.ANT_TYPES[a.kind].name .. " 1마리가 빗물에 휩쓸렸습니다!", Color3.fromRGB(110, 182, 255))
								end
							end
						end
					end
				end
			end

			-- 여왕 자연 산란
			if col.autoHatch then
				local boost = 1 + nurseCount * 0.25 + nurseryCount * 0.25
				col.hatchTimer += dt * boost
				if col.hatchTimer >= 3.2 then
					col.hatchTimer = 0
					if col.food >= 28 then tryHatch(col, chooseBalancedAntKind(col)) end
				end
			end

			-- AI 여왕 전략
			if col.isAI then
				col.aiDecisionTimer += dt
				if col.aiDecisionTimer >= 8 then
					col.aiDecisionTimer = 0
					if isWinter then col.command = "EXPAND"
					elseif col.nestHp < col.maxNestHp * 0.7 then col.command = "DEFEND"
					elseif antCount >= 12 and col.food > 80 and math.random() < 0.45 then col.command = "ATTACK"
					else col.command = "GATHER" end
				end
			end

			if col.nestHp <= 0 or (antCount == 0 and col.food < 12) then
				migrateColony(col, "개미굴이 함락되어 새 터로 이주했습니다!")
			end
		end

		-- 4) 개미 개체별 자율 AI
		local deadIds = {}
		for id, ant in pairs(ants) do
			local col = colonies[ant.colonyId]
			if not col then table.insert(deadIds, id); continue end

			ant.age += dt
			if ant.hp <= 0 or ant.age >= ant.maxAge then
				table.insert(deadIds, id)
				continue
			end

			local spec = Config.ANT_TYPES[ant.kind]
			local isScolded = now < ant.scoldedUntil
			local dHome = dist2D(ant.x, ant.z, col.x, col.z)

			-- 여름 폭염 패널티 (야외에서 느려짐)
			local heatMult = if (isSummerHeat and dHome > 16) then 0.72 else 1.0
			local speedMult = (1 + (ant.level - 1) * 0.12) * (if isScolded then 1.9 else 1.0) * (if ant.quirk == "BRAVE" then 1.15 else 1.0) * heatMult
			local step = spec.speed * speedMult * dt

			-- 농땡이 체크
			if ant.quirk == "SLACKER" and not isScolded and not ant.soloTargetId then
				if ant.isSlacking then
					if now >= ant.slackUntil then
						ant.isSlacking = false
					else
						ant.task = "굴 구석에서 농땡이 중 💤"
						ant.x += math.cos(now * 2 + ant.id) * 0.35
						ant.z += math.sin(now * 2 + ant.id) * 0.35
						continue
					end
				elseif math.random() < 0.007 then
					ant.isSlacking = true
					ant.slackUntil = now + 18
					ant.task = "굴 구석에서 농땡이 중 💤"
					if col.player then
						notifyColony(col, "💤 농땡이 개미 발견!", spec.name .. " 한 마리가 딴짓 중입니다!", Config.QUIRKS.SLACKER.color)
					end
					continue
				end
			end

			-- [특수 임무] 단독 적 개미굴 잠입 탐험!
			if ant.soloTargetId then
				local targetCol = colonies[ant.soloTargetId]
				if not targetCol then
					ant.soloTargetId = nil
					ant.soloReturning = false
				elseif not ant.soloReturning then
					ant.task = targetCol.name .. " 굴로 단독 잠입 중!"
					local nx, nz, arrived = moveToward(ant.x, ant.z, targetCol.x, targetCol.z, step * 1.15)
					ant.x, ant.z = nx, nz
					if arrived then
						-- 적 병정 수 / 밤낮 / 정찰개미 여부로 [무시당하고 탐험 성공 vs 들켜서 사망/도주] 분기!
						local enemySoldiers = 0
						for _, o in pairs(ants) do
							if o.colonyId == targetCol.id and o.kind == "Soldier" then enemySoldiers += 1 end
						end
						local sneakChance = 0.52
							+ (if ant.kind == "Scout" then 0.25 else 0)
							+ (if isNight() then 0.20 else 0)
							+ (ant.level - 1) * 0.1
							- enemySoldiers * 0.06
						local roll = math.random()
						if roll < math.clamp(sneakChance, 0.2, 0.92) then
							-- 상대가 거들떠도 안 봄! 탐험 & 식량 약탈 성공!
							ant.soloReturning = true
							ant.carrying = math.min(20, math.floor(targetCol.food * 0.2))
							targetCol.food = math.max(0, targetCol.food - ant.carrying)
							giveAntXP(ant, col, 2)
							grantQueenExp(col, 12)
							notifyColony(
								col,
								"🕵️ 적 굴 단독 탐험 성공!",
								string.format("%s: 식량 %d, 개미 %d마리 확인! 몰래 %d 훔쳐 귀환 중!", targetCol.name, math.floor(targetCol.food), getColonyAntCount(targetCol.id), ant.carrying),
								Color3.fromRGB(110, 236, 255)
							)
						elseif roll < 0.85 then
							-- 들켜서 부상 입고 도주!
							ant.hp = math.max(5, math.floor(ant.hp * 0.45))
							ant.soloReturning = true
							R.CombatFx:FireAllClients("HIT", ant.x, ant.z)
							notifyColony(col, "⚠️ 잠입 발각! 긴급 도주!", targetCol.name .. "에게 들켜 부상을 입고 도망쳐 옵니다!", Color3.fromRGB(255, 180, 82))
						else
							-- 발각되어 전사!
							ant.hp = 0
							R.CombatFx:FireAllClients("HIT", ant.x, ant.z)
							notifyColony(col, "💀 정찰 개미 전사...", targetCol.name .. " 굴에 들어갔다가 적 병정에게 당했습니다.", Color3.fromRGB(255, 86, 94))
						end
					end
				else
					ant.task = "탐험 마치고 여왕에게 귀환 중!"
					local nx, nz, arrived = moveToward(ant.x, ant.z, col.x, col.z, step * 1.2)
					ant.x, ant.z = nx, nz
					if arrived then
						col.food += ant.carrying
						ant.carrying = 0
						ant.soloTargetId = nil
						ant.soloReturning = false
						ant.task = "임무 완료!"
					end
				end
				continue
			end

			-- 주변 적 탐색
			local nearestEnemy = nil
			local nearestEnemyDist = 18
			for _, other in pairs(ants) do
				if other.colonyId ~= ant.colonyId and other.hp > 0 and not other.soloTargetId then
					local d = dist2D(ant.x, ant.z, other.x, other.z)
					if d < nearestEnemyDist then
						nearestEnemyDist = d
						nearestEnemy = other
					end
				end
			end

			-- [직업별 자율 AI]
			if ant.kind == "Soldier" then
				if nearestEnemy then
					ant.task = "적 개미와 치열하게 교전 중!"
					ant.x, ant.z = moveToward(ant.x, ant.z, nearestEnemy.x, nearestEnemy.z, step)
					if nearestEnemyDist <= 4.5 and now >= ant.atkCd then
						ant.atkCd = now + 0.7
						nearestEnemy.hp -= ant.atk
						R.CombatFx:FireAllClients("HIT", nearestEnemy.x, nearestEnemy.z)
						if nearestEnemy.hp <= 0 then
							giveAntXP(ant, col, 1)
							col.save.totalKills += 1
							grantQueenExp(col, 6)
							col.food += 8
						end
					end
				elseif col.command == "ATTACK" then
					local targetCol = if col.attackTargetId and colonies[col.attackTargetId] and col.attackTargetId ~= col.id then colonies[col.attackTargetId] else nil
					if not targetCol then
						local bestD = math.huge
						for _, oc in pairs(colonies) do
							if oc.id ~= col.id then
								local d = dist2D(col.x, col.z, oc.x, oc.z)
								if d < bestD then bestD = d; targetCol = oc end
							end
						end
					end
					if targetCol then
						ant.task = targetCol.name .. " 굴 침공 중!"
						local d = dist2D(ant.x, ant.z, targetCol.x, targetCol.z)
						if d > 10 then
							ant.x, ant.z = moveToward(ant.x, ant.z, targetCol.x, targetCol.z, step)
						elseif now >= ant.atkCd then
							ant.atkCd = now + 0.8
							targetCol.nestHp -= ant.atk * (1 - col.wallLevel * 0.14)
							R.CombatFx:FireAllClients("HIT", targetCol.x, targetCol.z)
							giveAntXP(ant, col, 1)
						end
					end
				else
					ant.task = "개미굴 입구 경계 순찰 중"
					local ang = now * 0.7 + ant.id * 1.3
					local pr = Config.NEST_LEVELS[col.nestLevel].radius + 6
					ant.x, ant.z = moveToward(ant.x, ant.z, col.x + math.cos(ang) * pr, col.z + math.sin(ang) * pr, step)
				end

			elseif ant.kind == "Engineer" then
				local ang = now * 1.1 + ant.id
				ant.x, ant.z = moveToward(ant.x, ant.z, col.x + math.cos(ang) * 7, col.z + math.sin(ang) * 7, step)
				if dHome <= 15 then
					local power = (if col.command == "EXPAND" then 2.2 else 1.0) * (1 + (ant.level - 1) * 0.35) * (if isScolded then 1.8 else 1.0)
					local dr, dc, digCell = findNextDigTask(col)
					if digCell then
						ant.task = "지하 " .. Config.CHAMBERS[digCell.kind].name .. " 굴착 중!"
						digCell.progress = math.min(100, digCell.progress + 11 * power * dt)
						if digCell.progress >= 100 then
							giveAntXP(ant, col, 2)
							grantQueenExp(col, 10)
							notifyColony(col, "⛏️ 지하 방 완성!", Config.CHAMBERS[digCell.kind].icon .. " " .. Config.CHAMBERS[digCell.kind].name .. " 완공!", Config.CHAMBERS[digCell.kind].color)
						end
					elseif col.nestHp < col.maxNestHp and col.food >= 2 then
						ant.task = "손상된 개미굴 보수 중"
						col.nestHp = math.min(col.maxNestHp, col.nestHp + 5 * power * dt)
						col.food -= 0.4 * dt
					else
						ant.task = "개미굴 벽면 보강 중"
					end
				else
					ant.task = "개미굴로 복귀 중"
				end

			elseif ant.kind == "Nurse" then
				ant.task = "여왕 보필 및 유충 돌보는 중"
				local ang = -now * 0.9 + ant.id
				ant.x, ant.z = moveToward(ant.x, ant.z, col.x + math.cos(ang) * 4.5, col.z + math.sin(ang) * 4.5, step)
				for _, ally in pairs(ants) do
					if ally.colonyId == col.id and ally.hp < ally.maxHp and dist2D(ant.x, ant.z, ally.x, ally.z) <= 14 then
						ally.hp = math.min(ally.maxHp, ally.hp + 4 * dt)
					end
				end
				if math.random() < 0.015 then giveAntXP(ant, col, 1) end

			elseif ant.kind == "Scout" then
				if ant.carrying > 0 then
					ant.task = "발견한 꿀방울 운반 중"
					local nx, nz, arr = moveToward(ant.x, ant.z, col.x, col.z, step)
					ant.x, ant.z = nx, nz
					if arr then col.food += ant.carrying; ant.carrying = 0; giveAntXP(ant, col, 1) end
				else
					ant.task = "정원 구석구석 정찰 중"
					if dist2D(ant.x, ant.z, ant.targetX, ant.targetZ) < 5 then
						if not isWinter and math.random() < 0.28 then
							spawnFood("GOLDEN", ant.x, ant.z)
							ant.carrying = 12
							giveAntXP(ant, col, 1)
						else
							ant.targetX = math.random(-Config.MAP_HALF + 16, Config.MAP_HALF - 16)
							ant.targetZ = math.random(-Config.MAP_HALF + 16, Config.MAP_HALF - 16)
						end
					else
						ant.x, ant.z = moveToward(ant.x, ant.z, ant.targetX, ant.targetZ, step)
					end
				end

			else
				-- 일개미: 겨울에는 야외 채집 대신 땅속 보온·보수 작업으로 전환!
				if isWinter then
					ant.task = "겨울이라 땅속 굴 보온·정리 중 🔥"
					local ang = now * 0.8 + ant.id
					ant.x, ant.z = moveToward(ant.x, ant.z, col.x + math.cos(ang) * 5.5, col.z + math.sin(ang) * 5.5, step)
					if dHome <= 12 then
						col.nestHp = math.min(col.maxNestHp, col.nestHp + 1.2 * dt)
					end
				elseif ant.carrying > 0 then
					ant.task = if isSummerHeat then "폭염 속 먹이 운반 중 🥵" else "여왕에게 먹이 운반 중"
					local nx, nz, arr = moveToward(ant.x, ant.z, col.x, col.z, step)
					ant.x, ant.z = nx, nz
					if arr then
						local deliv = ant.carrying
						if ant.quirk == "GLUTTON" and deliv > 4 then deliv -= 3 end
						col.food += deliv
						ant.carrying = 0
						giveAntXP(ant, col, 1)
						grantQueenExp(col, 1)
					end
				else
					local bestF, bestD = nil, math.huge
					for _, f in pairs(foods) do
						local d = dist2D(ant.x, ant.z, f.x, f.z)
						if d < bestD then bestD = d; bestF = f end
					end
					if bestF then
						ant.task = "먹이 채집하러 이동 중"
						local nx, nz, arr = moveToward(ant.x, ant.z, bestF.x, bestF.z, step)
						ant.x, ant.z = nx, nz
						if arr then
							local take = math.min(bestF.amount, math.floor(spec.carry * (1 + (ant.level - 1) * 0.3)))
							bestF.amount -= take
							ant.carrying = take
							if bestF.amount <= 0 then foods[bestF.id] = nil end
						end
					else
						ant.task = "굴 주변 대기 중"
						ant.x, ant.z = moveToward(ant.x, ant.z, col.x, col.z, step)
					end
				end
			end
		end

		for _, did in ipairs(deadIds) do ants[did] = nil end

		-- 5) 공용 지상 스냅샷 + 플레이어별 비밀 지하 굴 전송 (상대방 지하 굴은 절대 안 보임!)
		local colPayload = {}
		for _, c in pairs(colonies) do
			table.insert(colPayload, {
				id = c.id, name = c.name, isAI = c.isAI, ownerUserId = c.ownerUserId,
				color = c.color, x = c.x, z = c.z, nestLevel = c.nestLevel,
				nestHp = math.floor(c.nestHp), maxNestHp = c.maxNestHp,
				food = math.floor(c.food),
				drainage = countChambers(c, "DRAINAGE"),
				heater = countChambers(c, "HEATER"),
				wallLevel = c.wallLevel,
				command = c.command, attackTargetId = c.attackTargetId, autoHatch = c.autoHatch,
				antCount = getColonyAntCount(c.id), maxAnts = getColonyMaxAnts(c),
				queenLevel = c.save.queenLevel,
			})
		end

		local antPayload = {}
		for _, a in pairs(ants) do
			table.insert(antPayload, {
				id = a.id, c = a.colonyId, k = a.kind,
				x = math.floor(a.x * 10) / 10, z = math.floor(a.z * 10) / 10,
				lv = a.level, hp = math.floor(a.hp), mhp = a.maxHp,
				age = math.floor(a.age), maxAge = math.floor(a.maxAge),
				life = math.clamp(1 - (a.age / a.maxAge), 0, 1),
				car = a.carrying > 0, q = a.quirk, sl = a.isSlacking, sc = now < a.scoldedUntil,
				task = a.task,
			})
		end

		local foodPayload = {}
		for _, f in pairs(foods) do
			table.insert(foodPayload, { id = f.id, x = f.x, z = f.z, k = f.kind, a = f.amount })
		end

		for _, p in ipairs(Players:GetPlayers()) do
			local cid = playerColony[p]
			local myCol = if cid then colonies[cid] else nil
			R.WorldSnapshot:FireClient(p, {
				year = calYear,
				season = seasonId,
				day = calDay,
				hour = calHour,
				isRaining = isRaining,
				isWinter = isWinter,
				colonies = colPayload,
				ants = antPayload,
				foods = foodPayload,
				myChambers = if myCol then myCol.chambers else nil, -- 오직 내 땅속 굴만!
			})
		end
	end
end)

----------------------------------------------------------------------
-- 클라이언트 명령 수신
----------------------------------------------------------------------
local function getPlayerColony(player: Player)
	local cid = playerColony[player]
	return if cid then colonies[cid] else nil
end

R.QueenCommand.OnServerEvent:Connect(function(player: Player, cmd: string)
	local col = getPlayerColony(player)
	if not col then return end
	for _, spec in ipairs(Config.COMMANDS) do
		if spec.id == cmd then
			col.command = cmd
			notifyColony(col, spec.icon .. " " .. spec.label .. " 명령", spec.desc, spec.color)
			return
		end
	end
end)

R.HatchAnt.OnServerEvent:Connect(function(player: Player, kind: string)
	local col = getPlayerColony(player)
	if not col then return end
	if not tryHatch(col, kind) then
		notifyColony(col, "알 부화 불가", "식량이 부족하거나 육아실(수용량)이 가득 찼습니다", Color3.fromRGB(235, 110, 110))
	end
end)

R.ToggleAutoHatch.OnServerEvent:Connect(function(player: Player)
	local col = getPlayerColony(player)
	if col then col.autoHatch = not col.autoHatch end
end)

R.ScoldAnt.OnServerEvent:Connect(function(player: Player, antId: number?)
	local col = getPlayerColony(player)
	if not col then return end
	local target = if antId then ants[antId] else nil
	if not target or target.colonyId ~= col.id then
		for _, a in pairs(ants) do
			if a.colonyId == col.id and a.isSlacking then target = a; break end
		end
	end
	if target and target.colonyId == col.id then
		local was = target.isSlacking
		target.isSlacking = false
		target.scoldedUntil = os.clock() + 15
		col.save.totalScolds += 1
		grantQueenExp(col, if was then 10 else 3)
		R.CombatFx:FireAllClients("SCOLD", target.x, target.z)
		notifyColony(col, if was then "💢 농땡이 단속!" else "🔥 여왕의 격려!", "15초간 2배 속도로 일합니다!", Color3.fromRGB(255, 196, 72))
	end
end)

R.MigrateQueen.OnServerEvent:Connect(function(player: Player)
	local col = getPlayerColony(player)
	if col then migrateColony(col, "여왕의 결정으로 새 지역으로 이주했습니다!") end
end)

R.SetAttackTarget.OnServerEvent:Connect(function(player: Player, targetColId: number)
	local col = getPlayerColony(player)
	if not col then return end
	local t = colonies[targetColId]
	if t and t.id ~= col.id then
		col.attackTargetId = t.id
		col.command = "ATTACK"
		notifyColony(col, "🎯 침공 목표: " .. t.name, "병정개미들이 진격합니다!", Color3.fromRGB(255, 86, 94))
	end
end)

-- 지하 개미굴 새 방 굴착 예약
R.DigChamber.OnServerEvent:Connect(function(player: Player, colIdx: number, rowIdx: number, chamberKind: string)
	local col = getPlayerColony(player)
	if not col then return end
	local spec = Config.CHAMBERS[chamberKind]
	if not spec or chamberKind == "QUEEN" then return end
	if colIdx < 1 or colIdx > Config.UG_COLS or rowIdx < 1 or rowIdx > Config.UG_ROWS then return end
	if col.chambers[rowIdx][colIdx].kind ~= "DIRT" then return end
	if not isAdjacentToDug(col, colIdx, rowIdx) then
		notifyColony(col, "굴착 불가", "기존 땅굴과 연결된 옆 흙 칸만 팔 수 있습니다!", Color3.fromRGB(235, 110, 110))
		return
	end
	if col.food < spec.cost then
		notifyColony(col, "식량 부족", spec.name .. " 굴착에는 식량 " .. spec.cost .. "이 필요합니다", Color3.fromRGB(235, 110, 110))
		return
	end
	col.food -= spec.cost
	col.chambers[rowIdx][colIdx] = { kind = chamberKind, progress = 5 }
	notifyColony(col, "⛏️ 굴착 시작: " .. spec.name, "공병개미가 새 방을 파기 시작합니다!", spec.color)
end)

-- 개미 1마리만 적 개미굴로 단독 정찰/탐험 파견!
R.SendSoloScout.OnServerEvent:Connect(function(player: Player, antId: number, targetColId: number?)
	local col = getPlayerColony(player)
	if not col then return end
	local ant = ants[antId]
	if not ant or ant.colonyId ~= col.id then return end

	local target = if targetColId and colonies[targetColId] and targetColId ~= col.id then colonies[targetColId] else nil
	if not target then
		local bestD = math.huge
		for _, oc in pairs(colonies) do
			if oc.id ~= col.id then
				local d = dist2D(col.x, col.z, oc.x, oc.z)
				if d < bestD then bestD = d; target = oc end
			end
		end
	end
	if target then
		ant.soloTargetId = target.id
		ant.soloReturning = false
		ant.isSlacking = false
		notifyColony(col, "🕵️ 단독 잠입 파견!", Config.ANT_TYPES[ant.kind].name .. " 1마리가 " .. target.name .. " 굴로 향합니다!", Color3.fromRGB(110, 236, 255))
	end
end)

----------------------------------------------------------------------
-- 플레이어 접속 / 퇴장
----------------------------------------------------------------------
local playerColorSlots = { 1, 4, 5, 6 }
local playerColorIdx = 0

local function onPlayerAdded(player: Player)
	local ls = Instance.new("Folder")
	ls.Name = "leaderstats"
	local qlv = Instance.new("IntValue"); qlv.Name = "여왕Lv"; qlv.Value = 1; qlv.Parent = ls
	local nlv = Instance.new("IntValue"); nlv.Name = "굴Lv"; nlv.Value = 1; nlv.Parent = ls
	ls.Parent = player

	playerColorIdx += 1
	local cIdx = playerColorSlots[((playerColorIdx - 1) % #playerColorSlots) + 1]
	local col = createColony(player.DisplayName, false, player, cIdx)
	playerColony[player] = col.id
	qlv.Value = col.save.queenLevel
	nlv.Value = col.nestLevel
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, p in ipairs(Players:GetPlayers()) do task.spawn(onPlayerAdded, p) end

Players.PlayerRemoving:Connect(function(player: Player)
	local cid = playerColony[player]
	if cid and colonies[cid] then
		writeQueenSave(player.UserId, colonies[cid].save)
		for aid, a in pairs(ants) do
			if a.colonyId == cid then ants[aid] = nil end
		end
		colonies[cid] = nil
	end
	playerColony[player] = nil
end)

game:BindToClose(function()
	for p, cid in pairs(playerColony) do
		if colonies[cid] then writeQueenSave(p.UserId, colonies[cid].save) end
	end
end)
