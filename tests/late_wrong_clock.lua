-- A stable clock is measured less often. When it then goes wrong, it is still found and corrected, and measured often again.
local QUICK, STABLE = 4, 24 -- seconds

local function settings(on)
	return { on = on, name = "settings " .. on, run = function()
		SandboxVars.DriverTakeOnMe.IntervalSeconds = QUICK
		SandboxVars.DriverTakeOnMe.StableIntervalSeconds = STABLE
		SandboxVars.DriverTakeOnMe.Correct = true
		SandboxVars.DriverTakeOnMe.Log = true -- the reports are counted
	end }
end

-- What each player's game sends: each one is a line in the server's cmd.txt.
local function count(name, seconds, check)
	return { on = "server", name = name, timeout = seconds + 10,
		run = function() LateClockCounts = {} end,
		wait = function(t)
			t.data.start = t.data.start or getTimestampMs()
			return getTimestampMs() - t.data.start > seconds * 1000
		end,
		check = function(t)
			local result = {}
			for player, commands in pairs(LateClockCounts) do
				for command, number in pairs(commands) do result[player .. " " .. command] = number end
			end
			check(t, function(player, command) return LateClockCounts[player] and LateClockCounts[player][command] or 0 end)
			return result
		end }
end

local function setClock(delta)
	local before = GameTime.getServerTime()
	GameTime.setServerTimeShift(0)
	LateClockShift = LateClockShift or before - GameTime.getServerTime()
	GameTime.setServerTimeShift(LateClockShift + delta * 1000000)
end

local function readClock()
	local before = GameTime.getServerTime()
	GameTime.setServerTimeShift(0)
	local shift = before - GameTime.getServerTime()
	GameTime.setServerTimeShift(shift)
	return (shift - LateClockShift) / 1000000
end

return { clients = 2, mods = { "../Contents/mods/DriverTakeOnMe" }, steps = {
	settings("client1"), settings("client2"), settings("server"),
	{ on = "server", name = "count commands", run = function()
		LateClockCounts = {}
		Events.OnClientCommand.Add(function(module, command, player)
			if module ~= "DriverTakeOnMe" then return end
			local name = player:getUsername()
			LateClockCounts[name] = LateClockCounts[name] or {}
			LateClockCounts[name][command] = (LateClockCounts[name][command] or 0) + 1
		end)
	end },
	{ on = "client2", name = "own name", run = function() return { name = getPlayer():getUsername() } end },
	-- The fifth good measurement comes after about 30 seconds.
	{ on = "server", name = "becomes stable", timeout = 60, wait = function(t)
		t.data.start = t.data.start or getTimestampMs()
		return getTimestampMs() - t.data.start > 45000
	end },
	count("stable: few measurements", 50, function(t, get)
		local reports = get(t.results["own name"].name, "report")
		t.ok(reports >= 1 and reports <= 3, "reports " .. reports)
	end),
	{ on = "client2", name = "set +600", run = function() setClock(600) return readClock() end },
	{ on = "client2", name = "corrected", timeout = STABLE + 30,
		wait = function(t)
			local now = getTimestampMs()
			t.data.start = t.data.start or now
			if now - (t.data.read or 0) < 500 then return false end
			t.data.read = now
			t.data.clock = readClock()
			return math.abs(t.data.clock) < 40
		end,
		check = function(t) return { clock = t.data.clock, seconds = (getTimestampMs() - t.data.start) / 1000 } end },
	count("just corrected: often again", 16, function(t, get)
		local reports = get(t.results["own name"].name, "report")
		t.ok(reports >= 3, "reports " .. reports)
	end),
} }
