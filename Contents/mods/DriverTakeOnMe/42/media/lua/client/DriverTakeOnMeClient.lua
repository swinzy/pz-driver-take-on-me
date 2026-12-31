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

-- Smaller differences do no harm and are left alone, until the drift is known.
local MIN_DIFFERENCE = 50
-- From here on vehicles are about to stand still, or do already, so it is corrected quickly.
local URGENT_DIFFERENCE = 200
local STEP_INTERVAL = 100
local QUICK_STEP = 10 -- 100 ms per second
local SLOW_STEP = 1 -- 10 ms per second: a moving vehicle seems 1% faster or slower, which nobody sees

-- Computer clocks run a little too fast or too slow, but steadily. The measurements since joining then lie on a straight line,
-- and once it is known, the clock follows it between the measurements too.
local LEARN_SPAN = 20 * 60000
local LEARN_COUNT = 5
local MAX_HISTORY = 30
local LINE_TOLERANCE = 40 -- further away from the line than this, something else has happened to the clock
local MAX_DRIFT = 0.0005 -- ms per ms
-- A measurement with a longer round trip than the shortest one so far is less exact: too much of it, and it teaches nothing.
local MAX_EXTRA_RTT = 50

local nextMeasurement -- when the next one starts; nil while one is running
local samples -- the running measurement
local goodInARow = 0 -- measurements without a difference since joining, or since the last one with a difference
local previous -- the measurement before, if it found a difference that has to be confirmed
local sampleId = 0
local bestRtt = math.huge
local corrected = 0 -- what was corrected since joining
local isQuick = false -- a correction that began quickly also ends quickly
local isCorrecting = false -- a large correction that has begun is finished, and nothing is measured meanwhile
local baseShift -- the game's shift before the first correction, in nanoseconds
local lastStep = 0
local wasLogging = false

-- What the clock would be off without corrections: the measurements, and what is expected from them.
local history = {}
local expected = { time = 0, value = 0, drift = 0, isLearned = false }

local function clock()
    return GameTime.getServerTime() / NS_PER_MS
end

local function osName()
    if isSystemWindows() then return "windows" end
    if isSystemMacOS() then return "macos" end
    return "linux"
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

-- What is still to be corrected.
local function remaining(now)
    return expected.value + (now - expected.time) * expected.drift - corrected
end

local function correct(now)
    if now - lastStep < STEP_INTERVAL and now >= lastStep then return end
    lastStep = now
    local rest = remaining(now)
    if math.abs(rest) >= MIN_DIFFERENCE then isCorrecting = true end
    if math.abs(rest) >= URGENT_DIFFERENCE then isQuick = true end
    if math.abs(rest) >= 1 then
        local size = isQuick and QUICK_STEP or SLOW_STEP
        shiftClock(-math.max(-size, math.min(size, rest)))
    elseif isCorrecting then
        isCorrecting, isQuick = false, false
        -- Shows in the log how well it went.
        nextMeasurement = now + CONFIRM_DELAY
    end
end

-- The straight line through the measurements: its value at the last one, its slope, and the largest distance from it.
local function fitLine()
    local count, last = #history, history[#history].time
    local meanTime, meanValue = 0, 0
    for _, point in ipairs(history) do
        meanTime = meanTime + (point.time - last) / count
        meanValue = meanValue + point.value / count
    end
    local square, product = 0, 0
    for _, point in ipairs(history) do
        local distance = point.time - last - meanTime
        square = square + distance * distance
        product = product + distance * (point.value - meanValue)
    end
    local slope = square > 0 and product / square or 0
    local value, worst = meanValue - slope * meanTime, 0
    for _, point in ipairs(history) do
        worst = math.max(worst, math.abs(point.value - value - slope * (point.time - last)))
    end
    return value, slope, worst
end

local function learn(point)
    table.insert(history, point)
    if #history > MAX_HISTORY then table.remove(history, 1) end
    local value, slope, worst = fitLine()
    if worst > LINE_TOLERANCE then
        -- The clock was moved. How fast it runs has probably not changed, so the known drift stays until there is a new line.
        history = { point }
        return
    end
    if #history >= LEARN_COUNT and point.time - history[1].time >= LEARN_SPAN and math.abs(slope) <= MAX_DRIFT then
        expected = { time = point.time, value = value, drift = slope, isLearned = true }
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

    local point = { time = now, value = best.difference + corrected }
    if SandboxVars.DriverTakeOnMe.Log then
        sendClientCommand(MOD_ID, "report", {
            clock = best.difference, uncorrected = point.value, rtt = best.rtt, samples = count,
            drift = expected.isLearned and expected.drift * 3600000 or nil, fps = getAverageFPS(), os = osName(),
        })
    end

    bestRtt = math.min(bestRtt, best.rtt)
    local extraRtt = best.rtt - bestRtt
    local isOff = math.abs(best.difference) > MIN_DIFFERENCE + extraRtt / 2
    goodInARow = isOff and 0 or goodInARow + 1
    nextMeasurement = now + interval()
    if not isOff then
        previous = nil
        if extraRtt <= MAX_EXTRA_RTT then learn(point) end
    elseif previous and math.abs(previous.value - point.value) <= CONFIRM_TOLERANCE then
        learn(previous)
        previous = nil
        -- Unless learn() finds a line, the measured difference counts.
        expected = { time = now, value = point.value, drift = expected.drift, isLearned = expected.isLearned }
        learn(point)
    else
        previous = point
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

local handlers = {}

function handlers.pong(args)
    if not samples then return end
    local received, sent = clock(), samples.waiting[args.id]
    if not sent then return end
    samples.waiting[args.id] = nil
    samples.count = samples.count + 1
    table.insert(samples.answered, { rtt = received - sent, difference = (sent + received) / 2 - args.time })
end

-- Rides: the server says every second where the vehicle is, and this compares it with where it is seen here. Only for the log,
-- nothing is changed. The server sends, because each command of a client is a line in the server's cmd.txt.
local MIN_RIDE_STEP = 500
local MIN_TILES = 5 -- shorter rides are not reported
local MIN_SPEED = 1 -- tiles per second
local STILL_SHARE = 0.1 -- a vehicle that moves less than this share of the way counts as standing still
local STUCK_AFTER = 2000 -- a vehicle is always seen a little late, so it may stand still for a moment when it starts
local ride

local function distance(x1, y1, x2, y2)
    return math.sqrt((x1 - x2) ^ 2 + (y1 - y2) ^ 2)
end

function handlers.car(args)
    local vehicle, now = getPlayer():getVehicle(), getTimestampMs()
    if not vehicle then return end
    if not ride or ride.id ~= args.ride then ride = { id = args.ride, tiles = 0, gap = 0, behind = 0, stuck = 0, still = 0 } end
    local x, y, last = vehicle:getX(), vehicle:getY(), ride.last
    -- Messages that were held up arrive together. They say nothing about how the vehicle moves here.
    if last and now - last.now < MIN_RIDE_STEP then return end
    ride.last = { now = now, x = x, y = y, args = args }
    if not last or args.time <= last.args.time then return end

    local gap = distance(x, y, args.x, args.y)
    local here, there = distance(x, y, last.x, last.y), distance(args.x, args.y, last.args.x, last.args.y)
    local speed = there / (args.time - last.args.time) * 1000
    ride.tiles = ride.tiles + here
    ride.gap = math.max(ride.gap, gap)
    if speed >= MIN_SPEED then ride.behind = math.max(ride.behind, gap / speed * 1000) end
    -- It stands still here but not on the server: the usual case for a passenger. The other way round: the server ignores the driver.
    local isStill = speed >= MIN_SPEED and here < there * STILL_SHARE
        or here / (now - last.now) * 1000 >= MIN_SPEED and there < here * STILL_SHARE
    if not isStill then
        ride.still = 0
        return
    end
    local before = ride.still
    ride.still = before + now - last.now
    if ride.still < STUCK_AFTER then return end
    ride.stuck = ride.stuck + (before < STUCK_AFTER and ride.still or now - last.now)
    if not ride.isReported then
        ride.isReported = true
        sendClientCommand(MOD_ID, "stuck", { ride = ride.id, gap = gap })
    end
end

function handlers.rideEnd(args)
    if not ride or ride.id ~= args.ride then return end
    if ride.tiles >= MIN_TILES or ride.gap >= MIN_TILES then
        sendClientCommand(MOD_ID, "ride", { ride = ride.id, tiles = ride.tiles, gap = ride.gap, behind = ride.behind, stuck = ride.stuck })
    end
    ride = nil
end

local function onServerCommand(module, command, args)
    if module == MOD_ID and handlers[command] and getPlayer() then handlers[command](args) end
end

local function onTick()
    if not isClient() or not getPlayer() or not GameTime.getServerTimeShiftIsSet() then return end
    local now = getTimestampMs()
    if not nextMeasurement and not samples then
        sendClientCommand(MOD_ID, "hello", {})
        nextMeasurement = now + FIRST_DELAY
        expected.time = now
    end
    if samples then
        measure(now)
        return
    end
    local options = SandboxVars.DriverTakeOnMe
    -- The options can change while the game is running. A log that was just switched on begins with a measurement.
    if options.Log and not wasLogging then nextMeasurement = math.min(nextMeasurement, now + FIRST_DELAY) end
    wasLogging = options.Log
    if options.Correct then correct(now) else isCorrecting, isQuick = false, false end
    if not isCorrecting and now >= nextMeasurement and (options.Correct or options.Log) then
        samples = { sent = 0, count = 0, nextSend = now, deadline = 0, waiting = {}, answered = {} }
        nextMeasurement = nil
    end
end

Events.OnTick.Add(onTick)
Events.OnServerCommand.Add(onServerCommand)
