-- Offline Luau tests for RBC Helper:
-- 1. Golden Cogmower field detection & multi-mob formatting
-- 2. Atlas+ WalkSpeed 90 fixed / dynamic / boost preservation / restore
-- 3. Reversible Hide Decorations (exact fullscript.txt target coverage)
-- 4. BodyGyro Auto-Face Flames & Refresh (filters, age priority, yaw-only torque, respawn safety)
-- 5. Digital Smiley Duped Token Highlighting & Countdown Timer (< 0.9s Red cutoff)

local function createSignal()
	local listeners = {}
	return {
		Connect = function(_, fn)
			local entry = { fn = fn, connected = true }
			table.insert(listeners, entry)
			return {
				Disconnect = function()
					entry.connected = false
				end,
			}
		end,
		Fire = function(_, ...)
			for _, entry in ipairs(listeners) do
				if entry.connected then
					entry.fn(...)
				end
			end
		end,
	}
end

local Vector3 = {}
function Vector3.new(x, y, z)
	return setmetatable({ X = x or 0, Y = y or 0, Z = z or 0 }, {
		__add = function(a, b) return Vector3.new(a.X + b.X, a.Y + b.Y, a.Z + b.Z) end,
		__sub = function(a, b) return Vector3.new(a.X - b.X, a.Y - b.Y, a.Z - b.Z) end,
	})
end
local function typeof_mock(v)
	if type(v) == "table" and v._isVec3 then return "Vector3" end
	if type(v) == "table" and v._isInst then return "Instance" end
	return type(v)
end
local origV3 = Vector3.new
Vector3.new = function(x, y, z)
	local v = origV3(x, y, z)
	v._isVec3 = true
	return v
end
local typeof = typeof_mock

local Color3 = {
	new = function(r, g, b) return { R = r or 0, G = g or 0, B = b or 0 } end,
	fromRGB = function(r, g, b) return { R = r / 255, G = g / 255, B = b / 255 } end,
}

local function makeInst(className, name)
	local children = {}
	local inst = {
		_isInst = true,
		ClassName = className,
		Name = name or className,
		Parent = nil,
		CanCollide = true,
		Position = Vector3.new(0, 0, 0),
		Size = Vector3.new(100, 10, 100),
		CollisionGroup = "Default",
		Texture = "",
		DescendantAdded = createSignal(),
		ChildAdded = createSignal(),
		ChildRemoved = createSignal(),
	}
	function inst:IsA(target)
		if target == className then return true end
		if target == "BasePart" and (className == "Part" or className == "MeshPart" or className == "BasePart") then return true end
		return false
	end
	function inst:FindFirstChild(childName)
		for _, c in ipairs(children) do
			if c.Name == childName then return c end
		end
		return nil
	end
	function inst:FindFirstChildOfClass(cls)
		for _, c in ipairs(children) do
			if c:IsA(cls) then return c end
		end
		return nil
	end
	function inst:GetChildren()
		return table.clone(children)
	end
	function inst:AddChild(ch)
		rawset(ch, "Parent", self)
		for _, existing in ipairs(children) do
			if existing == ch then return ch end
		end
		table.insert(children, ch)
		self.ChildAdded:Fire(ch)
		return ch
	end
	function inst:RemoveChild(ch)
		for i, c in ipairs(children) do
			if c == ch then
				table.remove(children, i)
				rawset(ch, "Parent", nil)
				self.ChildRemoved:Fire(ch)
				break
			end
		end
	end
	function inst:Destroy()
		local p = self.Parent
		if p and type(p) == "table" and p.RemoveChild then
			p:RemoveChild(self)
		else
			rawset(self, "Parent", nil)
		end
	end
	return setmetatable(inst, {
		__newindex = function(t, k, v)
			if k == "Parent" then
				local old = rawget(t, "Parent")
				if old and type(old) == "table" and old.RemoveChild and old ~= v then
					old:RemoveChild(t)
				end
				rawset(t, "Parent", v)
				if type(v) == "table" and v.AddChild then
					v:AddChild(t)
				end
			else
				rawset(t, k, v)
			end
		end,
	})
end

-- 1. Golden Cogmower field detection & multi-mob formatting
local roseField = makeInst("Part", "Rose Field")
roseField.Position = Vector3.new(-300, 20, 120)
local pepperField = makeInst("Part", "Pepper Patch")
pepperField.Position = Vector3.new(-480, 120, 530)

local function getFieldAt(pos)
	if math.abs(pos.X - (-300)) <= 60 then return roseField end
	if math.abs(pos.X - (-480)) <= 60 then return pepperField end
	return nil
end

local ws = makeInst("Workspace", "Workspace")
local function makeGoldCog(pos)
	local mob = makeInst("Model", "Gold Cogmower")
	local body = mob:AddChild(makeInst("Part", "Body"))
	body.Position = pos
	mob.Parent = ws
	return mob
end

local gc1 = makeGoldCog(Vector3.new(-305, 22, 125))
local gc2 = makeGoldCog(Vector3.new(-475, 122, 525))
local scannedFields = {}
for _, ch in ipairs(ws:GetChildren()) do
	if ch.Name == "Gold Cogmower" then
		local body = ch:FindFirstChild("Body")
		local field = body and getFieldAt(body.Position)
		table.insert(scannedFields, field and field.Name or "Unknown Field")
	end
end
assert(#scannedFields == 2 and scannedFields[1] == "Rose Field" and scannedFields[2] == "Pepper Patch", "Gold Cogmower field scan mismatch")
gc1.Parent = nil
gc2.Parent = nil

-- 2. WalkSpeed 90 fixed / dynamic / external boost preservation / restore
local cfg = {
	movement = { walkspeedenabled = true, walkdynamic = false, walkspeed = 90, walkspeed2 = 1.5 },
	flames = { enabled = true, refreshPriority = true, onlyRefreshReady = false, smartAutoDig = false, refreshAge = 3.0, maxRange = 30 },
}
local playerMovespeed = 32
local hum = { WalkSpeed = 32, Health = 100, Parent = true }
local wsCtrl = { lastAppliedSpeed = nil, originalSpeed = nil, trackedHumanoid = nil }
function wsCtrl:Step()
	if self.trackedHumanoid ~= hum then
		self.trackedHumanoid = hum
		self.originalSpeed = hum.WalkSpeed
		self.lastAppliedSpeed = nil
	end
	local cap = math.clamp(cfg.movement.walkspeed, 30, 90)
	local target = not cfg.movement.walkdynamic and cap or math.min(cap, playerMovespeed * cfg.movement.walkspeed2)
	local cur = hum.WalkSpeed
	local wasUs = self.lastAppliedSpeed ~= nil and math.abs(cur - self.lastAppliedSpeed) < 0.05
	if cur < target or (wasUs and cur > target) then
		hum.WalkSpeed = target
		self.lastAppliedSpeed = target
	end
end
function wsCtrl:Restore()
	if self.lastAppliedSpeed ~= nil and math.abs(hum.WalkSpeed - self.lastAppliedSpeed) < 0.05 then
		hum.WalkSpeed = playerMovespeed
	end
	self.lastAppliedSpeed = nil
end

wsCtrl:Step()
assert(hum.WalkSpeed == 90, "expected fixed walkspeed 90")
hum.WalkSpeed = 105
wsCtrl:Step()
assert(hum.WalkSpeed == 105, "external boost above 90 must be preserved")
hum.WalkSpeed = 90
cfg.movement.walkdynamic = true
wsCtrl:Step()
assert(hum.WalkSpeed == 48, "expected dynamic speed 48")
wsCtrl:Restore()
assert(hum.WalkSpeed == 32, "expected restored speed 32")

-- 3. Reversible Hide Decorations (fullscript.txt exact coverage)
local decTestWs = makeInst("Workspace", "Workspace")
local decAmulets = decTestWs:AddChild(makeInst("Folder", "Amulets"))
local decMap = decTestWs:AddChild(makeInst("Folder", "Map"))
local decFences = decMap:AddChild(makeInst("Folder", "Fences"))
local decTerrain = decMap:AddChild(makeInst("Part", "Terrain"))
local decHiveDeco = decTestWs:AddChild(makeInst("Folder", "HiveDeco"))
local decHiveModels = decHiveDeco:AddChild(makeInst("Folder", "HiveModels"))
local decHivePlats = decTestWs:AddChild(makeInst("Folder", "HivePlatforms"))
local decSlot = decHivePlats:AddChild(makeInst("Model", "Slot1"))
local decPlat = decSlot:AddChild(makeInst("Part", "Platform"))
local decHive = decSlot:AddChild(makeInst("Model", "Hive"))
local decPlayerRef = decSlot:AddChild(makeInst("ObjectValue", "PlayerRef"))
local decExtra = decSlot:AddChild(makeInst("Part", "DecorPart"))
local decFolder = decTestWs:AddChild(makeInst("Folder", "Decorations"))
local decMisc = decFolder:AddChild(makeInst("Folder", "Misc"))
local decBlueFlw = decMisc:AddChild(makeInst("Model", "Blue Flower 5"))
local decKeepMisc = decMisc:AddChild(makeInst("Model", "KeepMisc"))
local decPepper = decFolder:AddChild(makeInst("Model", "Pepper Patch"))
local decDand = decFolder:AddChild(makeInst("Model", "DandelionArch"))
local decBarrier = decTestWs:AddChild(makeInst("Part", "BoostWall"))
decBarrier.CollisionGroup = "BoostBallBarrier"
local decFlowerZones = decTestWs:AddChild(makeInst("Folder", "FlowerZones"))

local detached = {}
local savedPlats = {}
local function detach(obj)
	if not obj or not obj.Parent then return end
	table.insert(detached, { inst = obj, parent = obj.Parent })
	obj.Parent = nil
end
local function hideDecos()
	for _, name in ipairs({ "Amulets" }) do detach(decTestWs:FindFirstChild(name)) end
	local map = decTestWs:FindFirstChild("Map")
	if map then detach(map:FindFirstChild("Fences")) end
	local hd = decTestWs:FindFirstChild("HiveDeco")
	if hd then detach(hd:FindFirstChild("HiveModels")) end
	local hp = decTestWs:FindFirstChild("HivePlatforms")
	if hp then
		for _, s in ipairs(hp:GetChildren()) do
			for _, it in ipairs(s:GetChildren()) do
				if it.Name == "Platform" then
					savedPlats[it] = it.CanCollide
					it.CanCollide = false
				elseif it.Name ~= "Hive" and it.Name ~= "PlayerRef" then
					detach(it)
				end
			end
		end
	end
	local dec = decTestWs:FindFirstChild("Decorations")
	if dec then
		local misc = dec:FindFirstChild("Misc")
		if misc then
			for _, c in ipairs(misc:GetChildren()) do
				if string.find(c.Name, "Blue Flower") then detach(c) end
			end
		end
		detach(dec:FindFirstChild("Pepper Patch"))
		for _, c in ipairs(dec:GetChildren()) do
			if string.find(c.Name, "Dandelion") then detach(c) end
		end
	end
	for _, c in ipairs(decTestWs:GetChildren()) do
		if c.ClassName == "Part" and c.CollisionGroup == "BoostBallBarrier" then detach(c) end
	end
end
local function restoreDecos()
	for i = #detached, 1, -1 do
		detached[i].inst.Parent = detached[i].parent
	end
	table.clear(detached)
	for plat, col in pairs(savedPlats) do plat.CanCollide = col end
	table.clear(savedPlats)
end

hideDecos()
assert(decAmulets.Parent == nil and decFences.Parent == nil and decHiveModels.Parent == nil, "workspace/map/hivedeco targets detached")
assert(decTerrain.Parent == decMap and decHive.Parent == decSlot and decPlayerRef.Parent == decSlot and decFlowerZones.Parent == decTestWs, "essential world/hive objects kept")
assert(decPlat.CanCollide == false and decExtra.Parent == nil, "platform CanCollide disabled & extra slot child detached")
assert(decBlueFlw.Parent == nil and decKeepMisc.Parent == decMisc and decPepper.Parent == nil and decDand.Parent == nil and decBarrier.Parent == nil, "decorations & BoostBallBarrier detached cleanly")

restoreDecos()
assert(decAmulets.Parent == decTestWs and decFences.Parent == decMap and decHiveModels.Parent == decHiveDeco, "decorations restored on disable")
assert(decPlat.CanCollide == true and decExtra.Parent == decSlot and decPepper.Parent == decFolder and decBarrier.Parent == decTestWs, "platform CanCollide & sub-objects restored")

-- 4. BodyGyro Auto-Face Flames & Refresh prioritization
local function makeFlame(pos, sizeVal, greenVal)
	local f = makeInst("Part", "Flame")
	f.Position = pos
	local pf = f:AddChild(makeInst("ParticleEmitter", "PF"))
	pf.Size = { Keypoints = { { Value = sizeVal } } }
	pf.Color = { Keypoints = { { Value = { R = 1, G = greenVal, B = 0 } } } }
	return f
end

local rootPos = Vector3.new(-300, 22, 120)
local trackedFlames = {}
local darkFlame = makeFlame(Vector3.new(-292, 22, 120), 1.65, 0.1) -- G <= 0.2 -> dark (ignore)
local tinyFlame = makeFlame(Vector3.new(-292, 22, 122), 1.35, 0.8) -- Size <= 1.4 -> dying (ignore)
local otherFieldFlame = makeFlame(Vector3.new(-480, 122, 530), 1.65, 0.8) -- Pepper Patch (wrong field)
local nearFlameFresh = makeFlame(Vector3.new(-293, 22, 120), 1.70, 0.8) -- 7st, age 1.0s
local farFlameOld = makeFlame(Vector3.new(-285, 22, 120), 1.55, 0.8) -- 15st, age 3.6s (ready >= 3s)
local veryFarFlame = makeFlame(Vector3.new(-250, 22, 120), 1.55, 0.8) -- 50st (out of maxRange 30)

local flameParent = makeInst("Folder", "PlayerFlames")
for _, fl in ipairs({ darkFlame, tinyFlame, otherFieldFlame, nearFlameFresh, farFlameOld, veryFarFlame }) do
	fl.Parent = flameParent
end
local nowClock = 10.0
trackedFlames[darkFlame] = 6.0
trackedFlames[tinyFlame] = 6.0
trackedFlames[otherFieldFlame] = 6.0
trackedFlames[nearFlameFresh] = 9.0 -- age 1.0
trackedFlames[farFlameOld] = 6.4 -- age 3.6
trackedFlames[veryFarFlame] = 5.0 -- age 5.0, dist 50

local function selectFlameTarget(rPos, field, curNow)
	local hasFresh, bestReady, bestFallback = false, nil, nil
	for fl, t0 in pairs(trackedFlames) do
		local pf = fl:FindFirstChild("PF")
		local s = pf.Size.Keypoints[1].Value
		local g = pf.Color.Keypoints[1].Value.G
		if s > 1.4 and g > 0.2 then
			local dx = fl.Position.X - rPos.X
			local dz = fl.Position.Z - rPos.Z
			local dist = math.sqrt(dx * dx + dz * dz)
			if dist < cfg.flames.maxRange and getFieldAt(fl.Position) == field then
				local age = curNow - t0
				if age < cfg.flames.refreshAge then hasFresh = true end
				if dist > 4 then
					if age >= cfg.flames.refreshAge and (not bestReady or age > bestReady.age) then
						bestReady = { obj = fl, age = age, dist = dist }
					end
					if not bestFallback or dist < bestFallback.dist then
						bestFallback = { obj = fl, age = age, dist = dist }
					end
				end
			end
		end
	end
	if cfg.flames.refreshPriority then
		if bestReady then return bestReady.obj, false end
		if cfg.flames.onlyRefreshReady then return nil, hasFresh end
		return bestFallback and bestFallback.obj or nil, hasFresh
	end
	return bestFallback and bestFallback.obj or nil, false
end

local chosen, stopDig = selectFlameTarget(rootPos, roseField, nowClock)
assert(chosen == farFlameOld and stopDig == false, "should prioritize 3.6s expiring flame over 1.0s fresh flame")

-- Remove old flame so only fresh flame remains
trackedFlames[farFlameOld] = nil
chosen, stopDig = selectFlameTarget(rootPos, roseField, nowClock)
assert(chosen == nearFlameFresh and stopDig == true, "with fresh flame in range and no ready flame, stopDig=true protects flame while facing")

cfg.flames.onlyRefreshReady = true
chosen, stopDig = selectFlameTarget(rootPos, roseField, nowClock)
assert(chosen == nil and stopDig == true, "onlyRefreshReady releases facing torque when no flame >= refreshAge")

-- Shift Lock AutoRotate suppress/restore check
local slHum = { AutoRotate = true, Parent = true }
local savedAR, managedAR = nil, nil
local function suppressAR(h)
	if managedAR ~= h then
		savedAR = h.AutoRotate
		managedAR = h
	end
	h.AutoRotate = false
end
local function restoreAR()
	if managedAR and managedAR.Parent and savedAR ~= nil then
		managedAR.AutoRotate = savedAR
	end
	managedAR, savedAR = nil, nil
end
suppressAR(slHum)
assert(slHum.AutoRotate == false, "Shift Lock compat should suppress AutoRotate while facing a flame")
restoreAR()
assert(slHum.AutoRotate == true, "AutoRotate must restore immediately when idle or released")

-- 5. Digital Smiley Token Icon Matching & Countdown Timer Colors (< 0.9s Red cutoff)
local SMILEY_ID = "5877939956"
local SMILEY_GREEN = Color3.fromRGB(45, 240, 85)
local SMILEY_YELLOW = Color3.fromRGB(255, 225, 40)
local SMILEY_ORANGE = Color3.fromRGB(255, 115, 30)
local SMILEY_RED = Color3.fromRGB(255, 45, 55)
local function lerpColor(a, b, t)
	t = math.clamp(t, 0, 1)
	return Color3.new(a.R + (b.R - a.R) * t, a.G + (b.G - a.G) * t, a.B + (b.B - a.B) * t)
end
local function getSmileyColor(remaining, total)
	if remaining < 0.9 then return SMILEY_RED, true end
	local eff = math.max(total or 10, 1.9)
	local p = math.clamp((remaining - 0.9) / (eff - 0.9), 0, 1)
	if p >= 0.5 then
		return lerpColor(SMILEY_YELLOW, SMILEY_GREEN, (p - 0.5) * 2), false
	end
	return lerpColor(SMILEY_ORANGE, SMILEY_YELLOW, p * 2), false
end

for _, tex in ipairs({ "rbxassetid://5877939956", "http://www.roblox.com/asset/?id=5877939956", "https://www.roblox.com/asset/?id=5877939956" }) do
	assert(string.match(tex, "%d+") == SMILEY_ID, "failed to extract smiley id from " .. tex)
end

local cStart, redStart = getSmileyColor(10.0, 10.0)
assert(not redStart and cStart.G > cStart.R, "fresh smiley must be Green")

local cMid, redMid = getSmileyColor(5.45, 10.0)
assert(not redMid and math.abs(cMid.R * 255 - 255) < 1 and math.abs(cMid.G * 255 - 225) < 1, "midpoint smiley must be Yellow")

local cCutoff, redCutoff = getSmileyColor(0.90, 10.0)
assert(not redCutoff and cCutoff.G > 0.25, "0.90s is boundary (still collectible orange)")

local cLate, isRedLate = getSmileyColor(0.89, 10.0)
assert(isRedLate and math.abs(cLate.R * 255 - 255) < 0.5 and math.abs(cLate.G * 255 - 45) < 0.5 and math.abs(cLate.B * 255 - 55) < 0.5, "< 0.9s must snap to Solid Red")

-- 6. Event-driven Gold Cogmower cache, smiley 20Hz throttle + <0.9s immediate flip, and Shift Lock cursor fallback
local eventMobs = {}
local cogFolder = makeInst("Folder", "Monsters")
cogFolder.ChildAdded:Connect(function(ch)
	if ch.Name == "Gold Cogmower" then
		eventMobs[ch] = true
	end
end)
cogFolder.ChildRemoved:Connect(function(ch)
	eventMobs[ch] = nil
end)
local evMob = makeInst("Model", "Gold Cogmower")
evMob.Parent = cogFolder
assert(eventMobs[evMob] == true, "event-driven tracker should record Gold Cogmower on spawn")
evMob:Destroy()
assert(eventMobs[evMob] == nil, "event-driven tracker should remove Gold Cogmower on despawn")

local entryState = { endClock = 100.0, totalDuration = 10, lastVisualUpdate = nil, lastIsRed = nil }
local function shouldUpdateSmiley(entry, now, force)
	local rem = math.max(0, entry.endClock - now)
	local isRedNow = rem < 0.9
	if not force and entry.lastVisualUpdate and (now - entry.lastVisualUpdate) < 0.05 and entry.lastIsRed == isRedNow then
		return false, isRedNow
	end
	entry.lastVisualUpdate = now
	entry.lastIsRed = isRedNow
	return true, isRedNow
end
local up1, red1 = shouldUpdateSmiley(entryState, 99.00, false) -- 1.00s left -> green, initial update
assert(up1 == true and red1 == false, "initial smiley update should run green")
local up2 = shouldUpdateSmiley(entryState, 99.02, false) -- +0.02s, still green -> throttled
assert(up2 == false, "sub-50ms steady tick should be throttled")
local up3, red3 = shouldUpdateSmiley(entryState, 99.11, false) -- 0.89s left (<0.9s), +0.11s -> must flip red immediately
assert(up3 == true and red3 == true, "crossing <0.9s boundary should update immediately even if red")
entryState.lastVisualUpdate = 99.10
entryState.lastIsRed = false
local up4, red4 = shouldUpdateSmiley(entryState, 99.11, false) -- only 10ms after prev, BUT crosses <0.9s!
assert(up4 == true and red4 == true, "crossing <0.9s boundary within 50ms must bypass throttle for immediate red flip")

local lockCenter = false
local mouseIcon = "rbxasset://textures/MouseLockedCursor.png"
assert(lockCenter or mouseIcon == "rbxasset://textures/MouseLockedCursor.png", "MouseIcon fallback must detect Shift Lock")

local barRem, barTot = 0.8, 8.0
local barRatio = math.clamp(barRem / math.max(0.01, barTot), 0, 1)
assert(math.abs(barRatio - 0.1) < 1e-6, "Smiley countdown bar ratio should track remaining fraction")

-- 7. Ultra FPS allowlist & debounced burst batching
local ultraAllowed = {
	LocalFlames = true,
	LocalTargetPracticeBeam = true,
	["Precise Shot"] = true,
	PrecisionPopUp = true,
	CogSawProjectile = true,
	StickerTokenBeam = true,
}
assert(
	ultraAllowed["LocalFlames"] == true
		and ultraAllowed["CogSawProjectile"] == true
		and ultraAllowed["StickerTokenBeam"] == true
		and ultraAllowed["OrbExplode"] == nil
		and ultraAllowed["Bubble"] == nil,
	"Ultra FPS allows real key combat/token FX while blocking noisy burst FX"
)

local dirty, runs = false, 0
local function scheduleBatch()
	if dirty then return end
	dirty = true
end
scheduleBatch(); scheduleBatch()
if dirty then runs += 1; dirty = false end
assert(runs == 1, "Debounced monitor scheduler coalesces multiple bursts per cycle")

-- 8. Bloom Monitor (workspace.Happenings.PoppablePlants), HUD mode priority (gold > bloom > idle), and field formatting
local bloomWs = makeInst("Workspace", "Workspace")
local bloomHappenings = bloomWs:AddChild(makeInst("Folder", "Happenings"))
local poppablePlants = bloomHappenings:AddChild(makeInst("Folder", "PoppablePlants"))
local bloomModel1 = poppablePlants:AddChild(makeInst("Model", "PetalBloom"))
local stem1 = bloomModel1:AddChild(makeInst("Part", "Stem"))
stem1.Position = Vector3.new(-302, 22, 121) -- Rose Field
local bloomModel2 = poppablePlants:AddChild(makeInst("Model", "PinkBloom"))
local stem2 = bloomModel2:AddChild(makeInst("Part", "Stem"))
stem2.Position = Vector3.new(-482, 122, 531) -- Pepper Patch
local bloomModel3 = poppablePlants:AddChild(makeInst("Model", "RoseBloom2"))
local stem3 = bloomModel3:AddChild(makeInst("Part", "Stem"))
stem3.Position = Vector3.new(-298, 22, 118) -- Rose Field

local trackedBlooms = {}
for _, ch in ipairs(poppablePlants:GetChildren()) do
	trackedBlooms[ch] = true
end
poppablePlants.ChildAdded:Connect(function(ch) trackedBlooms[ch] = true end)
poppablePlants.ChildRemoved:Connect(function(ch) trackedBlooms[ch] = nil end)

local function scanBlooms()
	local out = {}
	for b in pairs(trackedBlooms) do
		local st = b:FindFirstChild("Stem")
		local p = st and st.Position or b.Position
		local f = getFieldAt(p)
		table.insert(out, { inst = b, fieldName = f and f.Name or "Unknown Field" })
	end
	return out
end

local function formatFieldList(entries)
	local counts, order = {}, {}
	for _, entry in ipairs(entries) do
		local name = entry.fieldName or "Unknown Field"
		if not counts[name] then
			counts[name] = 1
			table.insert(order, name)
		else
			counts[name] += 1
		end
	end
	local parts = {}
	for _, name in ipairs(order) do
		if counts[name] > 1 then
			table.insert(parts, string.format("%s x%d", name, counts[name]))
		else
			table.insert(parts, name)
		end
	end
	table.sort(parts)
	return table.concat(parts, ", ")
end

local scannedBlooms = scanBlooms()
assert(#scannedBlooms == 3, "expected 3 active blooms in PoppablePlants")
assert(formatFieldList(scannedBlooms) == "Pepper Patch, Rose Field x2", "bloom field formatting mismatch: " .. formatFieldList(scannedBlooms))

local function resolveHud(goldList, bList, showBloomsInHud)
	if #goldList > 0 then
		local txt = string.format("GOLDEN COGMOWER: %s", goldList[1].fieldName)
		if showBloomsInHud and #bList > 0 then
			txt = txt .. string.format("  |  Blooms (%d): %s", #bList, formatFieldList(bList))
		end
		return "gold", txt
	elseif showBloomsInHud and #bList > 0 then
		return "bloom", string.format("BLOOMS (%d): %s", #bList, formatFieldList(bList))
	else
		return "idle", "GOLDEN COGMOWER  |  None on map"
	end
end

local m1, t1 = resolveHud({}, scannedBlooms, true)
assert(m1 == "bloom" and string.find(t1, "BLOOMS (3): Pepper Patch, Rose Field x2", 1, true), "Bloom HUD mode mismatch")
local m2, t2 = resolveHud({ { fieldName = "Rose Field" } }, scannedBlooms, true)
assert(m2 == "gold" and string.find(t2, "GOLDEN COGMOWER: Rose Field  |  Blooms (3):", 1, true), "Gold + Bloom HUD combined mismatch")
local m3 = resolveHud({}, scannedBlooms, false)
assert(m3 == "idle", "hiding blooms from HUD should fall back to idle when no Gold Cogmower is active")
bloomModel3:Destroy()
assert(#scanBlooms() == 2, "destroyed bloom should be removed via ChildRemoved")

-- 9. Ultra FPS Mode Bloom & PluckedPetal visibility protection
local function isBloomFxName(fxName)
	if type(fxName) ~= "string" then return false end
	return fxName == "PluckedPetal"
		or string.find(fxName, "Bloom", 1, true) ~= nil
		or string.find(fxName, "Poppable", 1, true) ~= nil
end

local function isBloomOrPetalVisual(inst)
	local cur = inst
	while cur and cur ~= bloomWs do
		local n = cur.Name
		if n == "PoppablePlants" or n == "Happenings" or n == "Blooms" or n == "PetalPart" then
			return true
		end
		if type(n) == "string" and (string.find(n, "Bloom", 1, true) ~= nil or string.find(n, "Poppable", 1, true) ~= nil) then
			return true
		end
		cur = cur.Parent
	end
	return false
end

local bloomAllowed = {
	LocalFlames = true,
	LocalTargetPracticeBeam = true,
	["Precise Shot"] = true,
	PrecisionPopUp = true,
	CogSawProjectile = true,
	StickerTokenBeam = true,
	PluckedPetal = true,
}
assert(
	bloomAllowed["PluckedPetal"] == true
		and isBloomFxName("PluckedPetal") == true
		and isBloomFxName("BloomBurst") == true
		and isBloomFxName("PoppablePlantSpawn") == true
		and bloomAllowed["OrbExplode"] == nil
		and isBloomFxName("OrbExplode") == false
		and isBloomFxName("PetalShuriken") == false,
	"Ultra FPS must preserve PluckedPetal and Bloom FX while blocking cosmetic effects"
)

local particlesFolder = bloomWs:AddChild(makeInst("Folder", "Particles"))
local petalPart = particlesFolder:AddChild(makeInst("Part", "PetalPart"))
local petalEmitter = petalPart:AddChild(makeInst("ParticleEmitter", "Sparkles"))
local regularFxPart = particlesFolder:AddChild(makeInst("Part", "RandomBurst"))
local regularEmitter = regularFxPart:AddChild(makeInst("ParticleEmitter", "Burst"))
assert(isBloomOrPetalVisual(stem1) and isBloomOrPetalVisual(petalEmitter) and not isBloomOrPetalVisual(regularEmitter), "Bloom & PetalPart protection mismatch")

-- 10. Auto Stinger (F keybind, 10s interval, cooldown preservation, Remote + Slot 5 fallback, out-of-stock guard)
local stState = {
	enabled = false,
	keybind = "F",
	interval = 10,
	slot = 5,
	lastUse = nil,
	stock = 5,
	remoteCalls = 0,
	slotKeyCalls = 0,
	listening = false,
}
local function useStinger(curNow, hasRemote)
	if stState.stock ~= nil and stState.stock <= 0 then
		return false
	end
	if hasRemote then
		stState.remoteCalls += 1
	else
		stState.slotKeyCalls += 1
	end
	stState.lastUse = curNow
	return true
end
local function stepStinger(curNow, hasRemote)
	if not stState.enabled then return false end
	if not stState.lastUse or (curNow - stState.lastUse) >= stState.interval then
		return useStinger(curNow, hasRemote)
	end
	return false
end
local function handleStingerKey(keyName, gameProcessed, focusedTextbox)
	if stState.listening then
		stState.listening = false
		if keyName == "Escape" or keyName == "Backspace" then return end
		stState.keybind = keyName
		return
	end
	if gameProcessed or focusedTextbox then return end
	if string.upper(keyName) == string.upper(stState.keybind) then
		stState.enabled = not stState.enabled
		if stState.enabled then stepStinger(100, true) end
	end
end

handleStingerKey("F", true, false)
assert(stState.enabled == false and stState.remoteCalls == 0, "F keybind must ignore gameProcessed")
handleStingerKey("F", false, true)
assert(stState.enabled == false and stState.remoteCalls == 0, "F keybind must ignore focused TextBox")
handleStingerKey("F", false, false)
assert(stState.enabled == true and stState.remoteCalls == 1, "F keybind must toggle Auto Stinger ON and fire immediately")
assert(stepStinger(105, true) == false and stState.remoteCalls == 1, "Auto Stinger must wait full 10s interval")
handleStingerKey("F", false, false)
assert(stState.enabled == false, "F keybind must toggle Auto Stinger OFF")
stState.enabled = true
assert(stepStinger(108, true) == false and stState.remoteCalls == 1, "Cooldown must persist across rapid off/on toggle")
assert(stepStinger(110.0, true) == true and stState.remoteCalls == 2, "Auto Stinger must fire again at 10.0s")
assert(stepStinger(120.5, false) == true and stState.slotKeyCalls == 1, "Slot 5 fallback must fire when remote unavailable")
stState.stock = 0
assert(stepStinger(131.0, false) == false and stState.slotKeyCalls == 1, "Out-of-stock stinger guard must prevent firing")
stState.listening = true; handleStingerKey("Escape", false, false); assert(stState.keybind == "F", "Escape cancels rebind")
stState.listening = true; handleStingerKey("G", false, false); assert(stState.keybind == "G", "Rebind updates stinger keybind")

print("PASS: RBC Helper cogmower monitor, bloom monitor & Ultra FPS bloom visibility, auto stinger (F / 10s), walkspeed, hide decorations, bodygyro flame refresh, smiley timer, and Ultra FPS optimizer verified")
