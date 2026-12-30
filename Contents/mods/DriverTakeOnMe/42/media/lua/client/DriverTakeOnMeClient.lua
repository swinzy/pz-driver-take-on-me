-- Measures how far this game's idea of the server's clock is off, and corrects it.
--
-- The game sets it once, when joining (GameTime.syncServerTime). If it is wrong or drifts, the positions of vehicles that
-- others drive look too old, and the vehicles stand still. All times here are in milliseconds. A positive difference
-- means that the clock of this game is ahead of the server's.

local MOD_ID = "DriverTakeOnMe"
local NS_PER_MS = 1000000

-- The server's game writes a line to its cmd.txt for each request and each report, so there are few of them.
local SAMPLES = 3
local SAMPLE_INTERVAL = 250
local ANSWER_TIMEOUT = 3000
-- The first measurement comes soon after joining, to tell a bad start from drift.
local FIRST_DELAY = 5000
-- A difference is corrected only if a second measurement finds it too.
local CONFIRM_DELAY = 5000
local CONFIRM_TOLERANCE = 50
-- After so many measurements in a row without a difference the clock counts as stable and is measured less often.
local STABLE_COUNT = 5

-- Smaller differences do no harm and are left alone.
local MIN_DIFFERENCE = 50
-- From here on vehicles are about to stand still, or do already, so the correction does not wait until none is moving.
local URGENT_DIFFERENCE = 200
-- The correction goes in small steps: 100 ms per second.
local STEP = 10
local STEP_INTERVAL = 100
local MOVING_KMH = 1

local nextMeasurement -- when the next one starts; nil while one is running
local samples -- the running measurement
local goodInARow = 0 -- measurements without a difference since joining, or since the last one with a difference
local previous -- the difference found last, if it has to be confirmed
local sampleId = 0
local remaining = 0 -- what is still to be corrected
local isCorrecting = false -- a correction that has begun is finished, and nothing is measured meanwhile
local corrected = 0 -- what was corrected since joining
local baseShift -- the game's shift before the first correction, in nanoseconds
local lastStep = 0

local function clock()
    return GameTime.getServerTime() / NS_PER_MS
end

local function osName()
    if isSystemWindows() then return "windows" end
    if isSystemMacOS() then return "macos" end
    return "linux"
end

local function isAnyVehicleMoving()
    local players = getOnlinePlayers()
    for i = 0, players:size() - 1 do
        local vehicle = players:get(i):getVehicle()
        if vehicle and math.abs(vehicle:getCurrentSpeedKmHour()) > MOVING_KMH then return true end
    end
    return false
end

-- Moves the clock. GameTime.setServerTimeShift is the game's own function. It takes the whole difference to
-- System.nanoTime(), which Lua cannot read otherwise than with a shift of 0.
local function shiftClock(change)
    if not baseShift then
        local before = GameTime.getServerTime()
        GameTime.setServerTimeShift(0)
        baseShift = before - GameTime.getServerTime()
    end
    corrected = corrected - change
    GameTime.setServerTimeShift(math.floor(baseShift - corrected * NS_PER_MS))
end

local function correct(now)
    if now - lastStep < STEP_INTERVAL and now >= lastStep then return end
    if not isCorrecting and math.abs(remaining) < URGENT_DIFFERENCE and isAnyVehicleMoving() then return end
    isCorrecting = true
    lastStep = now
    local step = math.max(-STEP, math.min(STEP, remaining))
    shiftClock(-step)
    remaining = remaining - step
    if remaining == 0 then
        isCorrecting = false
        -- Shows in the log how well it went.
        nextMeasurement = now + CONFIRM_DELAY
    end
end

local function interval()
    local options = SandboxVars.DriverTakeOnMe
    if goodInARow < STABLE_COUNT then return options.IntervalSeconds * 1000 end
    return math.max(options.IntervalSeconds, options.StableIntervalSeconds) * 1000
end

local function finishMeasurement(now)
    local best
    for _, sample in pairs(samples.answered) do
        if not best or sample.rtt < best.rtt then best = sample end
    end
    local count = samples.count
    samples = nil
    nextMeasurement = now + interval()
    if not best then return end

    sendClientCommand(MOD_ID, "report", {
        clock = best.difference, uncorrected = best.difference + corrected, rtt = best.rtt, samples = count,
        fps = getAverageFPS(), os = osName(),
    })

    -- The real difference is within half a round trip of the measured one.
    local isOff = math.abs(best.difference) > MIN_DIFFERENCE + best.rtt / 2
    goodInARow = isOff and 0 or goodInARow + 1
    nextMeasurement = now + interval()
    if not SandboxVars.DriverTakeOnMe.Correct or not isOff then
        previous = nil
    elseif previous and math.abs(previous - best.difference) <= CONFIRM_TOLERANCE then
        previous = nil
        remaining = best.difference
    else
        previous = best.difference
        nextMeasurement = now + CONFIRM_DELAY
    end
end

local function measure(now)
    if samples.sent < SAMPLES then
        if now < samples.nextSend then return end
        sampleId = sampleId + 1
        samples.sent = samples.sent + 1
        samples.nextSend = now + SAMPLE_INTERVAL
        samples.deadline = now + ANSWER_TIMEOUT
        samples.waiting[sampleId] = clock()
        sendClientCommand(MOD_ID, "ping", { id = sampleId })
    elseif samples.count == SAMPLES or now > samples.deadline then
        finishMeasurement(now)
    end
end

local function onServerCommand(module, command, args)
    if module ~= MOD_ID or command ~= "pong" or not samples then return end
    local received, sent = clock(), samples.waiting[args.id]
    if not sent then return end
    samples.waiting[args.id] = nil
    samples.count = samples.count + 1
    table.insert(samples.answered, { rtt = received - sent, difference = (sent + received) / 2 - args.time })
end

local function onTick()
    if not isClient() or not getPlayer() or not GameTime.getServerTimeShiftIsSet() then return end
    local now = getTimestampMs()
    if not nextMeasurement and not samples then
        sendClientCommand(MOD_ID, "hello", {})
        nextMeasurement = now + FIRST_DELAY
    end
    if not SandboxVars.DriverTakeOnMe.Correct then remaining, isCorrecting = 0, false end
    if remaining ~= 0 and not samples then correct(now) end
    if isCorrecting then return end
    if samples then
        measure(now)
    elseif now >= nextMeasurement then
        samples = { sent = 0, count = 0, nextSend = now, deadline = 0, waiting = {}, answered = {} }
        nextMeasurement = nil
    end
end

Events.OnTick.Add(onTick)
Events.OnServerCommand.Add(onServerCommand)
