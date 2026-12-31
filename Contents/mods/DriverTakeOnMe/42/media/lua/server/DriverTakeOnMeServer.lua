-- Answers the clients' time requests, and writes to a log what they measured, and whether players saw vehicles where they
-- are. The format is described in docs/log.md.
if not isServer() then return end

local MOD_ID = "DriverTakeOnMe"
-- A client reports once per measurement. More often than this is ignored.
local MIN_REPORT_INTERVAL_MS = 2000
local OS_NAMES = { windows = true, linux = true, macos = true }

-- How often the game of somebody in a vehicle is told where the vehicle is.
local RIDE_INTERVAL_MS = 1000
-- Shorter rides are not logged.
local MIN_TILES = 5
-- How long the player's game has to answer after the ride.
local RIDE_ANSWER_MS = 3000

-- The rules of the game's anti-cheat (AntiCheatSpeed and AntiCheatVehicleEnter), which nobody but the game can ask.
local SPEED_INTERVAL_MS = 1000
local SPEED_GRACE_MS = 15000 -- after joining
local MAX_SPEED_ON_FOOT = 20 -- tiles per second
local MAX_ENTER_DISTANCE = 7

local joinedAt, reportedAt = {}, {}
local clocks = {} -- the last measurement of each player
local rides, endedRides = {}, {} -- by the player's online ID, and by the ride's own
local rideId, lastRideCheck = 0, 0
local lastSeen = {} -- where each player was

-- Values come from the client, so nothing but a number of a sensible size gets into the log.
local function number(value, limit)
    if type(value) ~= "number" or value ~= value then return "?" end
    return string.format("%.0f", math.max(-limit, math.min(limit, value)))
end

local function seat(player)
    local vehicle = player:getVehicle()
    if not vehicle then return "none" end
    return vehicle:isDriver(player) and "driver" or "passenger"
end

local function playerName(player)
    return (string.gsub(player:getUsername(), '[%c"]', "?"))
end

local function log(player, args)
    local id, now = player:getOnlineID(), getTimestampMs()
    if reportedAt[id] and now - reportedAt[id] < MIN_REPORT_INTERVAL_MS then return end
    reportedAt[id] = now
    clocks[id] = number(args.clock, 1e12)
    writeLog(MOD_ID, string.format('"%s" minutes=%s clock=%s uncorrected=%s rtt=%s samples=%s drift=%s fps=%s os=%s seat=%s correction=%s',
        playerName(player), number((now - (joinedAt[id] or now)) / 60000, 1e6), number(args.clock, 1e12), number(args.uncorrected, 1e12),
        number(args.rtt, 1e6), number(args.samples, 100), number(args.drift, 1e6), number(args.fps, 10000), OS_NAMES[args.os] and args.os or "?", seat(player),
        SandboxVars.DriverTakeOnMe.Correct and "on" or "off"))
end

-- Rides: what the games of the people in a vehicle see is compared with where it is on the server. Only for the log.
local function clocksOf(id, driverId)
    return string.format("clock=%s driverClock=%s", clocks[id] or "?", clocks[driverId] or "?")
end

local function rideText(ride)
    return string.format('player="%s" driver="%s"', ride.name, ride.driverName)
end

local function logRide(ride, args)
    endedRides[ride.id] = nil
    writeLog(MOD_ID, string.format("ride %s seconds=%s tiles=%s seenTiles=%s stuck=%s gap=%s behind=%s exit=%s %s", rideText(ride),
        number((ride.endedAt - ride.startedAt) / 1000, 1e6), number(ride.tiles, 1e6), number(args.tiles, 1e6),
        number(args.stuck and args.stuck / 1000, 1e6), number(args.gap, 1e6), number(args.behind, 1e7), number(ride.exit, 1e6),
        clocksOf(ride.playerId, ride.driverId)))
end

local function distance(x1, y1, x2, y2)
    return math.sqrt((x1 - x2) ^ 2 + (y1 - y2) ^ 2)
end

local function endRide(ride, player, now)
    rides[ride.playerId] = nil
    ride.endedAt = now
    -- Somebody whose game had the vehicle elsewhere gets out far away from it.
    if player and not player:getVehicle() then
        ride.exit = distance(player:getX(), player:getY(), ride.vehicle:getX(), ride.vehicle:getY())
    end
    endedRides[ride.id] = ride
    if player then sendServerCommand(player, MOD_ID, "rideEnd", { ride = ride.id }) end
end

local function startRide(player, driver, vehicle, now)
    rideId = rideId + 1
    return { id = rideId, vehicle = vehicle, vehicleId = vehicle:getId(), tiles = 0, startedAt = now, x = vehicle:getX(), y = vehicle:getY(),
        playerId = player:getOnlineID(), name = playerName(player), driverId = driver:getOnlineID(), driverName = playerName(driver) }
end

local function checkRides(players, now)
    if now - lastRideCheck < RIDE_INTERVAL_MS and now >= lastRideCheck then return end
    lastRideCheck = now

    local drivers = {}
    for _, player in pairs(players) do
        local vehicle = player:getVehicle()
        if vehicle and vehicle:isDriver(player) then drivers[vehicle:getId()] = player end
    end
    for id, ride in pairs(rides) do
        local vehicle = players[id] and players[id]:getVehicle()
        local driver = vehicle and drivers[vehicle:getId()]
        if not driver or vehicle:getId() ~= ride.vehicleId or driver:getOnlineID() ~= ride.driverId then endRide(ride, players[id], now) end
    end
    for id, player in pairs(players) do
        local vehicle = player:getVehicle()
        local driver = vehicle and drivers[vehicle:getId()]
        if driver then
            local ride = rides[id] or startRide(player, driver, vehicle, now)
            rides[id] = ride
            local x, y = vehicle:getX(), vehicle:getY()
            ride.tiles, ride.x, ride.y = ride.tiles + distance(x, y, ride.x, ride.y), x, y
            -- Also while it stands still: the driver's game may see it move.
            sendServerCommand(player, MOD_ID, "car", { ride = ride.id, x = x, y = y, time = now })
        end
    end
    for id, ride in pairs(endedRides) do
        if now - ride.endedAt > RIDE_ANSWER_MS then
            -- A game that saw no ride does not answer. Neither does one that has left the server.
            if ride.tiles >= MIN_TILES then logRide(ride, {}) else endedRides[id] = nil end
        end
    end
end

-- The two rules of the anti-cheat that a wrong clock breaks, worked out from where the players are at each tick.
local function isExempt(player)
    local role = player:getRole()
    return role and (role:hasCapability(Capability.TeleportToPlayer) or role:hasCapability(Capability.TeleportToCoordinates)
        or role:hasCapability(Capability.TeleportPlayerToAnotherPlayer) or role:hasCapability(Capability.UseFastMoveCheat))
end

local function logRule(rule, player, value, limit)
    writeLog(MOD_ID, string.format('rule=%s player="%s" value=%s limit=%s clock=%s', rule, playerName(player), number(value, 1e6),
        number(limit, 1e6), clocks[player:getOnlineID()] or "?"))
end

local function checkRules(players, now)
    for id, player in pairs(players) do
        local x, y, vehicle, last = player:getX(), player:getY(), player:getVehicle(), lastSeen[id]
        if not last then
            last = { since = now, time = now, x = x, y = y, footX = x, footY = y }
            lastSeen[id] = last
        end
        if vehicle and not last.isInVehicle then
            local entered = distance(last.footX, last.footY, vehicle:getX(), vehicle:getY())
            if entered > MAX_ENTER_DISTANCE then logRule("enter", player, entered, MAX_ENTER_DISTANCE) end
        end
        last.isInVehicle = vehicle ~= nil
        if not vehicle then last.footX, last.footY = x, y end
        if now - last.time >= SPEED_INTERVAL_MS or now < last.time then
            local speed = now > last.time and distance(x, y, last.x, last.y) / (now - last.time) * 1000 or 0
            local limit = vehicle and getServerOptions():getOptionByName("SpeedLimit"):getValue() or MAX_SPEED_ON_FOOT
            last.time, last.x, last.y = now, x, y
            if speed > limit and now - last.since > SPEED_GRACE_MS and not isExempt(player) then logRule("speed", player, speed, limit) end
        end
    end
    for id in pairs(lastSeen) do
        if not players[id] then lastSeen[id] = nil end
    end
end

local function onTick()
    if not SandboxVars.DriverTakeOnMe.Log then
        rides, endedRides, lastSeen = {}, {}, {}
        return
    end
    local online, players, now = getOnlinePlayers(), {}, getTimestampMs()
    for i = 0, online:size() - 1 do
        local player = online:get(i)
        players[player:getOnlineID()] = player
    end
    checkRides(players, now)
    checkRules(players, now)
end

local handlers = {}

function handlers.hello(player)
    joinedAt[player:getOnlineID()] = getTimestampMs()
    reportedAt[player:getOnlineID()] = nil
    clocks[player:getOnlineID()] = nil
end

function handlers.ping(player, args)
    if type(args.id) ~= "number" then return end
    sendServerCommand(player, MOD_ID, "pong", { id = args.id, time = GameTime.getServerTime() / 1000000 })
end

function handlers.report(player, args)
    log(player, args)
end

function handlers.stuck(player, args)
    local ride = rides[player:getOnlineID()]
    if not ride or ride.id ~= args.ride or ride.isStuckLogged then return end
    ride.isStuckLogged = true
    writeLog(MOD_ID, string.format("stuck %s seconds=%s tiles=%s gap=%s %s", rideText(ride),
        number((getTimestampMs() - ride.startedAt) / 1000, 1e6), number(ride.tiles, 1e6), number(args.gap, 1e6),
        clocksOf(ride.playerId, ride.driverId)))
end

function handlers.ride(player, args)
    local ride = type(args.ride) == "number" and endedRides[args.ride]
    if ride and ride.playerId == player:getOnlineID() then logRide(ride, args) end
end

local logCommands = { report = true, stuck = true, ride = true }

Events.OnTick.Add(onTick)
Events.OnClientCommand.Add(function(module, command, player, args)
    if module ~= MOD_ID or not handlers[command] then return end
    if logCommands[command] and not SandboxVars.DriverTakeOnMe.Log then return end
    handlers[command](player, args or {})
end)
