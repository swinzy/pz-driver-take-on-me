-- Answers the clients' time requests and writes what they measured to a log. The format is described in docs/log.md.
if not isServer() then return end

local MOD_ID = "DriverTakeOnMe"
-- A client reports once per measurement. More often than this is ignored.
local MIN_REPORT_INTERVAL_MS = 2000
local OS_NAMES = { windows = true, linux = true, macos = true }

local joinedAt, reportedAt = {}, {}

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

local function log(player, args)
    local id, now = player:getOnlineID(), getTimestampMs()
    if reportedAt[id] and now - reportedAt[id] < MIN_REPORT_INTERVAL_MS then return end
    reportedAt[id] = now
    local name = string.gsub(player:getUsername(), '[%c"]', "?")
    writeLog(MOD_ID, string.format('"%s" minutes=%s clock=%s uncorrected=%s rtt=%s samples=%s fps=%s os=%s seat=%s correction=%s',
        name, number((now - (joinedAt[id] or now)) / 60000, 1e6), number(args.clock, 1e12), number(args.uncorrected, 1e12),
        number(args.rtt, 1e6), number(args.samples, 100), number(args.fps, 10000), OS_NAMES[args.os] and args.os or "?", seat(player),
        SandboxVars.DriverTakeOnMe.Correct and "on" or "off"))
end

local handlers = {}

function handlers.hello(player)
    joinedAt[player:getOnlineID()] = getTimestampMs()
    reportedAt[player:getOnlineID()] = nil
end

function handlers.ping(player, args)
    if type(args.id) ~= "number" then return end
    sendServerCommand(player, MOD_ID, "pong", { id = args.id, time = GameTime.getServerTime() / 1000000 })
end

function handlers.report(player, args)
    log(player, args)
end

Events.OnClientCommand.Add(function(module, command, player, args)
    if module ~= MOD_ID or not handlers[command] then return end
    handlers[command](player, args or {})
end)
