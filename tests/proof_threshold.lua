-- Does a wrong clock make a driven vehicle stand still for others? No mod is involved.
-- client1 drives with the cruise control, client2 is the passenger. Each phase sets one clock wrong on purpose
-- and records how the vehicle moves on the passenger's screen.
local X, Y = 10592, 9900 -- the main road of Muldraugh
local SPEED = 5 -- the car pulls to the right, so it must not get far
local PHASE_MS = 5000
local SETTLE_MS = 1500

local function findVehicle(t)
	return getVehicleById(t.results["make the car"].id)
end

local function moveTo(x, y)
	local player = getPlayer()
	player:setX(x) player:setY(y) player:setZ(0)
	player:setLastX(x) player:setLastY(y) player:setLastZ(0)
end

local function sit(t, seat)
	local vehicle, player = findVehicle(t), getPlayer()
	vehicle:enter(seat, player)
	vehicle:setCharacterPosition(player, seat, "inside")
	vehicle:transmitCharacterPosition(seat, "inside")
	vehicle:playPassengerAnim(seat, "idle")
	triggerEvent("OnEnterVehicle", player)
end

local function place(name, on, offset)
	return { on = on, name = name, timeout = 60,
		run = function() moveTo(X + offset, Y) end,
		wait = function() return getPlayer():getCurrentSquare() ~= nil end }
end

local function clock(name, on, delta)
	return { on = on, name = name, run = function()
		local before = GameTime.getServerTime()
		GameTime.setServerTimeShift(0)
		local nano = GameTime.getServerTime()
		-- The first call remembers the clock that the game had set by itself.
		ClockProofShift = ClockProofShift or before - nano
		GameTime.setServerTimeShift(ClockProofShift + delta * 1000000)
		local after = GameTime.getServerTime()
		return { shiftMs = math.floor((after - nano) / 1000000), changedMs = math.floor((after - before) / 1000000) }
	end }
end

local function serverPosition(name)
	return { on = "server", name = name, run = function(t)
		local vehicle = findVehicle(t)
		return { x = vehicle:getX(), y = vehicle:getY(), speed = vehicle:getCurrentSpeedKmHour() }
	end }
end

local function watch(name)
	return { on = "client2", name = name, timeout = 40,
		wait = function(t)
			local now, vehicle, data = getTimestampMs(), getPlayer():getVehicle(), t.data
			if not vehicle then return false end
			data.start = data.start or now
			if now - data.start < SETTLE_MS then return false end
			local x, y = vehicle:getX(), vehicle:getY()
			if not data.x then
				data.x, data.y, data.moved, data.still, data.longest, data.jump, data.frames, data.first = x, y, now, 0, 0, 0, 0, y
				data.firstX = x
				data.last = now
				return false
			end
			local step = math.sqrt((x - data.x) ^ 2 + (y - data.y) ^ 2)
			data.frames = data.frames + 1
			if step > 0.005 then
				data.moved = now
			else
				data.still = data.still + now - data.last
			end
			data.longest = math.max(data.longest, now - data.moved)
			data.jump = math.max(data.jump, step)
			data.x, data.y, data.last = x, y, now
			return now - data.start > SETTLE_MS + PHASE_MS
		end,
		check = function(t)
			local data = t.data
			return { travelled = math.sqrt((data.x - data.firstX) ^ 2 + (data.y - data.first) ^ 2), stillMs = data.still, longestStillMs = data.longest,
				biggestStep = data.jump, frames = data.frames }
		end }
end

local steps = {
	{ on = "client1", name = "client1 in place", timeout = 60, run = function() moveTo(X + 3, Y) end,
		wait = function() return getPlayer():getCurrentSquare() ~= nil end },
	{ on = "client2", name = "client2 in place", timeout = 60, run = function() moveTo(X - 3, Y) end,
		wait = function() return getPlayer():getCurrentSquare() ~= nil end },
	{ on = "server", name = "square loaded", timeout = 60, wait = function() return getCell():getGridSquare(X, Y, 0) ~= nil end },
	{ on = "server", name = "make the car", run = function()
		local vehicle = addVehicleDebug("Base.CarNormal", IsoDirections.N, nil, getCell():getGridSquare(X, Y, 0))
		local id = vehicle:getId()
		-- Keeps the road free: a crash looks like a wrong clock.
		local ticks = 0
		Events.OnTick.Add(function()
			ticks = ticks + 1
			if ticks % 5 ~= 0 then return end
			for other = 0, 1000 do
				local found = other ~= id and getVehicleById(other)
				if found then found:permanentlyRemove() end
			end
			local zombies = getCell():getZombieList()
			for i = zombies:size() - 1, 0, -1 do
				local zombie = zombies:get(i)
				zombie:removeFromWorld()
				zombie:removeFromSquare()
			end
		end)
		vehicle:repair()
		vehicle:cheatHotwire(true, false)
		return { id = vehicle:getId() }
	end },
	{ on = "client1", name = "driver sees the car", wait = function(t) return findVehicle(t) ~= nil end },
	{ on = "client2", name = "passenger sees the car", wait = function(t) return findVehicle(t) ~= nil end },
	{ on = "client1", name = "driver gets in", run = function(t) sit(t, 0) end, wait = function() return getPlayer():getVehicle() ~= nil end },
	{ on = "client2", name = "passenger gets in", run = function(t) sit(t, 1) end, wait = function() return getPlayer():getVehicle() ~= nil end },
	{ on = "server", name = "engine", run = function(t) findVehicle(t):engineDoRunning() end, wait = function(t) return findVehicle(t):isEngineRunning() end },
	{ on = "client1", name = "drive", timeout = 40,
		wait = function(t)
			local vehicle = getPlayer():getVehicle()
			if not vehicle or not vehicle:isEngineRunning() then return false end
			vehicle:setRegulator(true)
			vehicle:setRegulatorSpeed(SPEED)
			return vehicle:getCurrentSpeedKmHour() > SPEED - 2
		end },
}

local phases = {
	{ "passenger +300", "client2", 300 },
	{ "passenger +400", "client2", 400 },
	{ "passenger +500", "client2", 500 },
	{ "passenger -600", "client2", -600 },
}
for _, phase in ipairs(phases) do
	if phase[2] then steps[#steps + 1] = clock("set: " .. phase[1], phase[2], phase[3]) end
	steps[#steps + 1] = serverPosition("server before: " .. phase[1])
	steps[#steps + 1] = watch(phase[1])
	steps[#steps + 1] = serverPosition("server after: " .. phase[1])
end

return { clients = 2, steps = steps }
