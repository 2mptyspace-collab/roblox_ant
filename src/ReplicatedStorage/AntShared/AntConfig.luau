-- ReplicatedStorage/AntShared/AntConfig.luau
-- v4: 사계절, 낮/밤 달력, 지하 개미굴 기능별 방(7x5 단면), 개미 5종, 단독 정찰 탐험

local AntConfig = {}

AntConfig.MAP_HALF = 160
AntConfig.TICK_RATE = 0.2
AntConfig.MAX_ANTS_BASE = 14
AntConfig.ANTS_PER_NEST_LV = 8
AntConfig.MAX_NEST_LEVEL = 5

-- 시간 & 사계절 설정 (게임 내 1일 = 현실 48초, 계절당 3일)
AntConfig.DAY_REAL_SECONDS = 48
AntConfig.DAYS_PER_SEASON = 3

AntConfig.SEASON_ORDER = { "SPRING", "SUMMER", "AUTUMN", "WINTER" }
AntConfig.SEASONS = {
	SPRING = {
		name = "봄",
		icon = "🌸",
		color = Color3.fromRGB(255, 168, 202),
		foodMult = 1.2,
		upkeepMult = 1.0,
		rainChance = 0.32,
		desc = "먹이가 피어나지만 가끔 급류가 쏟아집니다",
	},
	SUMMER = {
		name = "여름",
		icon = "☀️",
		color = Color3.fromRGB(255, 196, 72),
		foodMult = 1.0,
		upkeepMult = 1.25,
		rainChance = 0.25,
		desc = "폭염으로 야외 개미들이 쉽게 지칩니다",
	},
	AUTUMN = {
		name = "가을",
		icon = "🍂",
		color = Color3.fromRGB(238, 146, 82),
		foodMult = 1.6,
		upkeepMult = 0.95,
		rainChance = 0.15,
		desc = "겨울을 대비해 식량을 비축할 풍년입니다",
	},
	WINTER = {
		name = "겨울",
		icon = "❄️",
		color = Color3.fromRGB(146, 212, 255),
		foodMult = 0.05,
		upkeepMult = 1.5,
		rainChance = 0.0,
		desc = "눈이 내려 야외 채집 불가! 일개미들이 굴 안을 보온합니다",
	},
}

-- 지하 개미굴 단면도 (7열 x 5행) 및 기능별 방 정의
AntConfig.UG_COLS = 7
AntConfig.UG_ROWS = 5

AntConfig.CHAMBERS = {
	QUEEN = { name = "여왕의 방", icon = "👑", cost = 0, color = Color3.fromRGB(246, 198, 76), desc = "여왕이 알을 낳는 중심 방" },
	STORAGE = { name = "식량 창고", icon = "🍯", cost = 35, color = Color3.fromRGB(238, 176, 82), desc = "겨울 대비 식량 보존 & 소모 -12%" },
	NURSERY = { name = "육아실", icon = "🥚", cost = 40, color = Color3.fromRGB(246, 142, 196), desc = "알 부화 속도 +25% & 수용량 +4" },
	BARRACKS = { name = "병영", icon = "⚔️", cost = 45, color = Color3.fromRGB(232, 92, 98), desc = "병정개미 공격력·체력 +15%" },
	DRAINAGE = { name = "배수로", icon = "🌊", cost = 35, color = Color3.fromRGB(92, 178, 248), desc = "폭우 시 개미 휩쓸림·침수 방어" },
	HEATER = { name = "보온실", icon = "🔥", cost = 45, color = Color3.fromRGB(255, 128, 72), desc = "겨울 동사 방지 & 한파 유지비 감소" },
}
AntConfig.CHAMBER_BUILD_ORDER = { "STORAGE", "NURSERY", "BARRACKS", "DRAINAGE", "HEATER" }

-- 여왕개미 4대 명령
AntConfig.COMMANDS = {
	{ id = "GATHER", icon = "🍎", label = "채집", desc = "먹이를 모아 여왕에게 바칩니다", color = Color3.fromRGB(46, 213, 138) },
	{ id = "DEFEND", icon = "🛡️", label = "방어", desc = "개미굴 주변을 지키며 침입자를 막습니다", color = Color3.fromRGB(75, 148, 255) },
	{ id = "ATTACK", icon = "⚔️", label = "침공", desc = "병정개미들이 적 개미굴로 진격합니다", color = Color3.fromRGB(255, 84, 96) },
	{ id = "EXPAND", icon = "⛏️", label = "확장", desc = "공병개미가 지하 방과 지상 굴을 집중 확장합니다", color = Color3.fromRGB(246, 186, 66) },
}

-- 개미 5종 직업 스탯
AntConfig.ANT_TYPES = {
	Worker = {
		name = "일개미", role = "채집·겨울보온", icon = "🐜", cost = 12,
		hp = 38, atk = 5, speed = 17, carry = 11, lifespan = 145,
		accent = Color3.fromRGB(245, 232, 200), scale = 1.0, xpToLevel = 3,
	},
	Soldier = {
		name = "병정개미", role = "전투·수비", icon = "⚔️", cost = 22,
		hp = 92, atk = 17, speed = 16, carry = 4, lifespan = 160,
		accent = Color3.fromRGB(230, 236, 245), scale = 1.32, xpToLevel = 2,
	},
	Engineer = {
		name = "공병개미", role = "땅굴·방건설", icon = "⛏️", cost = 20,
		hp = 58, atk = 7, speed = 15, carry = 6, lifespan = 155,
		accent = Color3.fromRGB(255, 216, 64), scale = 1.12, xpToLevel = 3,
	},
	Scout = {
		name = "정찰개미", role = "잠입·탐험", icon = "🔍", cost = 15,
		hp = 36, atk = 7, speed = 26, carry = 8, lifespan = 120,
		accent = Color3.fromRGB(110, 236, 255), scale = 0.94, xpToLevel = 3,
	},
	Nurse = {
		name = "유모개미", role = "산란·치유", icon = "💗", cost = 18,
		hp = 44, atk = 3, speed = 14, carry = 5, lifespan = 170,
		accent = Color3.fromRGB(255, 148, 210), scale = 0.98, xpToLevel = 4,
	},
}
AntConfig.ANT_ORDER = { "Worker", "Soldier", "Engineer", "Scout", "Nurse" }

AntConfig.QUIRKS = {
	SLACKER = { tag = "농땡이", color = Color3.fromRGB(140, 190, 255) },
	GLUTTON = { tag = "먹보", color = Color3.fromRGB(255, 178, 110) },
	BRAVE = { tag = "열혈", color = Color3.fromRGB(255, 224, 82) },
}

AntConfig.NEST_LEVELS = {
	[1] = { name = "작은 흙굴", hp = 260, upgradeCost = 0, radius = 8 },
	[2] = { name = "식량 창고굴", hp = 420, upgradeCost = 90, radius = 10 },
	[3] = { name = "육아실 요새", hp = 640, upgradeCost = 180, radius = 12 },
	[4] = { name = "버섯 대개미굴", hp = 920, upgradeCost = 320, radius = 14 },
	[5] = { name = "황금 여왕 궁전", hp = 1300, upgradeCost = 520, radius = 16 },
}

AntConfig.NEST_SLOTS = {
	Vector3.new(-92, 0, 82),
	Vector3.new(92, 0, -82),
	Vector3.new(-92, 0, -82),
	Vector3.new(92, 0, 82),
	Vector3.new(0, 0, 118),
	Vector3.new(0, 0, -118),
}

AntConfig.COLONY_COLORS = {
	Color3.fromRGB(46, 232, 152),  -- 내 군단 (민트그린)
	Color3.fromRGB(255, 76, 88),   -- AI 1 (크림슨 레드)
	Color3.fromRGB(68, 146, 255),  -- AI 2 (코발트 블루)
	Color3.fromRGB(255, 198, 56),
	Color3.fromRGB(192, 114, 255),
	Color3.fromRGB(255, 132, 64),
}

return AntConfig
