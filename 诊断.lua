-- City mobile diagnostics v1. No external libraries or uploads.
local environment = getfenv()
local function executorFunction(name)
    local value = environment[name]
    if type(value) == "function" then return value end
    return nil
end
local getEnvironment = executorFunction("getgenv")
local shared = environment
if getEnvironment then
    local ok, value = pcall(getEnvironment)
    if ok and type(value) == "table" then shared = value end
end
if shared.CityMobileDiagnostics and type(shared.CityMobileDiagnostics.stop) == "function" then
    pcall(shared.CityMobileDiagnostics.stop)
end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Http = game:GetService("HttpService")
local Input = game:GetService("UserInputService")
local Logs = game:GetService("LogService")
local Collection = game:GetService("CollectionService")
local Content = game:GetService("ContentProvider")
local LocalPlayer = Players.LocalPlayer
assert(LocalPlayer, "Run this script from a client after joining a game")
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui", 15)
assert(PlayerGui, "PlayerGui not ready")

local limits = {nodes = 40000, scripts = 900, resources = 1800, folders = 350,
    remotes = 600, controls = 240, functions = 700, gcItems = 25000,
    sources = 10, sourceChars = 14000, sourceTotal = 110000,
    logs = 300, traffic = 180, bytes = 2500000, sampleSeconds = 12}
local api, capabilities = {}, {}
for _, name in ipairs({"writefile", "readfile", "makefolder", "isfolder", "setclipboard",
    "toclipboard", "identifyexecutor", "getexecutorname", "getscripts", "getloadedmodules",
    "getgc", "getscriptclosure", "getscriptbytecode", "decompile", "islclosure",
    "isexecutorclosure", "checkclosure", "hookmetamethod", "getnamecallmethod",
    "getrawmetatable", "newcclosure"}) do
    api[name] = executorFunction(name)
    capabilities[name] = api[name] ~= nil
end
local state: any = {stopped = false, busy = false, scanning = false, report = nil, phase = "准备中", generation = 0,
    connections = {}, savePath = nil, traceCleanup = nil, sampleCleanup = nil}
shared.CityMobileDiagnostics = state
local scriptObjects, remoteObjects, scriptSeen = {}, {}, {}
local gui, statusLabel, detailLabel, exportBox
local setStatus, saveReport
local function clip(value, count)
    local text = value == nil and "" or tostring(value)
    count = count or 400
    local truncated = #text > count
    -- Do not split a UTF-8 character before JSONEncode.
    if truncated then
        local last = count
        while last > 0 do
            local byte = text:byte(last + 1)
            if not byte or byte < 128 or byte >= 192 then break end
            last -= 1
        end
        text = text:sub(1, last)
    end
    local valid, length = pcall(utf8.len, text)
    if not valid or not length then text = text:gsub("[\128-\255]", "?") end
    return text .. (truncated and " [truncated]" or "")
end
local function path(instance)
    local ok, value = pcall(function() return instance:GetFullName() end)
    return ok and clip(value, 650) or "<removed>"
end
local function property(instance, key)
    local ok, value = pcall(function() return instance[key] end)
    if ok then return value end
    return nil
end
local function plain(value)
    local kind = typeof(value)
    if kind == "string" then return clip(value, 400) end
    if kind == "number" then
        if value == value and math.abs(value) < math.huge then return value end
        return tostring(value)
    end
    if kind == "boolean" then return value end
    if kind == "Vector2" then return {x = value.X, y = value.Y} end
    if kind == "Vector3" then return {x = value.X, y = value.Y, z = value.Z} end
    if kind == "CFrame" then return {components = {value:GetComponents()}} end
    if kind == "Color3" then return {r = value.R, g = value.G, b = value.B} end
    if kind == "NumberRange" then return {min = value.Min, max = value.Max} end
    if kind == "ColorSequence" or kind == "NumberSequence" then
        local points = {}
        for i, keypoint in ipairs(value.Keypoints) do
            if i > 20 then break end
            if kind == "ColorSequence" then
                points[i] = {time = keypoint.Time, color = plain(keypoint.Value)}
            else
                points[i] = {time = keypoint.Time, value = keypoint.Value, envelope = keypoint.Envelope}
            end
        end
        return points
    end
    if kind == "Instance" then return {class = value.ClassName, path = path(value)} end
    if kind == "EnumItem" then return tostring(value) end
    return "<" .. kind .. ">"
end
local lastYield = os.clock()
local function budget()
    if state.stopped then error("COLLECTOR_STOPPED", 0) end
    if os.clock() - lastYield >= 0.003 then task.wait(); lastYield = os.clock() end
end
local function issue(section, message)
    local report = state.report
    if report and #report.errors < 60 then
        report.errors[#report.errors + 1] = {section = section, message = clip(message, 500)}
    end
end
local function countRecord(name)
    local stats = state.report.stats
    stats[name] = (stats[name] or 0) + 1
end
local function newReport()
    local executor = "unknown"
    local identifier = api.identifyexecutor or api.getexecutorname
    if identifier then
        local ok, name, version = pcall(identifier)
        if ok then executor = clip(tostring(name) .. " " .. tostring(version or ""), 120) end
    end
    local camera = workspace.CurrentCamera
    local now = os.time()
    return {schema = "city-mobile-diagnostics/1", timestamp = now, complete = false,
        context = {placeId = game.PlaceId, placeVersion = game.PlaceVersion,
            gameId = game.GameId, streamingEnabled = workspace.StreamingEnabled,
            executor = executor, touch = Input.TouchEnabled, mouse = Input.MouseEnabled,
            keyboard = Input.KeyboardEnabled, viewport = camera and plain(camera.ViewportSize),
            cameraFov = camera and camera.FieldOfView, rootScope = "client-visible DataModel"},
        limitations = {"Server-only functions, ServerScriptService contents, server logs and DataStores are not available from a client.",
            "Streaming, scan caps and current replication limit coverage. Missing rows do not prove absence.",
            "No modules are required and no remotes are fired by the scanner.",
            "writefile paths may be remapped by an executor; Android Download placement cannot be independently confirmed."},
        limits = limits, capabilities = capabilities, stats = {}, errors = {}, services = {},
        scripts = {}, remotes = {}, resources = {}, catalogs = {}, controls = {},
        functions = {}, sources = {}, logs = {}, traffic = {}, tags = {}, performance = {},
        export = {status = "not exported"}}
end
local resourceProperties = {
    MeshPart = {"MeshId", "TextureID"}, SpecialMesh = {"MeshId", "TextureId", "MeshType", "Scale", "Offset"},
    Attachment = {"CFrame", "Axis", "SecondaryAxis"}, Bone = {"CFrame", "Transform"},
    Motor6D = {"Part0", "Part1", "C0", "C1", "Transform"}, Weld = {"Part0", "Part1", "C0", "C1"},
    Decal = {"Texture", "Color3", "Transparency", "Face"}, Texture = {"Texture", "Color3", "Transparency"},
    SurfaceAppearance = {"ColorMap", "NormalMap", "RoughnessMap", "MetalnessMap", "AlphaMode"},
    MaterialVariant = {"ColorMap", "NormalMap", "RoughnessMap", "MetalnessMap", "BaseMaterial"},
    Shirt = {"ShirtTemplate"}, Pants = {"PantsTemplate"}, ShirtGraphic = {"Graphic"},
    Sound = {"SoundId", "Volume", "PlaybackSpeed", "Looped", "IsLoaded"}, Animation = {"AnimationId"},
    ParticleEmitter = {"Texture", "Enabled", "Rate", "Lifetime", "Speed", "LightEmission", "Color", "Size"},
    Beam = {"Texture", "Enabled", "Width0", "Width1", "Color"}, Trail = {"Texture", "Enabled", "Lifetime", "Color"},
    ImageLabel = {"Image", "ImageColor3", "ImageTransparency"}, ImageButton = {"Image", "ImageColor3", "ImageTransparency"},
    Sky = {"SkyboxBk", "SkyboxDn", "SkyboxFt", "SkyboxLf", "SkyboxRt", "SkyboxUp", "SunTextureId", "MoonTextureId"},
    VideoFrame = {"Video"}, WrapLayer = {"CageMeshId", "ReferenceMeshId"}, WrapTarget = {"CageMeshId"},
    HumanoidDescription = {"Shirt", "Pants", "Face", "Head", "Torso", "LeftArm", "RightArm", "LeftLeg", "RightLeg",
        "HatAccessory", "HairAccessory", "FaceAccessory", "BackAccessory", "FrontAccessory"},
}
local cosmeticWords = {"skin", "costume", "cosmetic", "skeleton", "sun", "moon", "vitrine", "outfit",
    "weapon", "tracer", "kill", "particle", "effect", "animation", "texture", "material", "catalog", "accessor"}
local function relevantName(name)
    name = name:lower()
    for _, word in ipairs(cosmeticWords) do
        if name:find(word, 1, true) then return true end
    end
    return false
end
local function resourceRecord(object)
    local keys = resourceProperties[object.ClassName]
    local basePart = object:IsA("BasePart")
    local relevantPart = basePart and (object:IsA("MeshPart") or relevantName(path(object)))
    if not keys and not relevantPart then return end
    countRecord("resourceObjectsFound")
    local classes = state.report.stats.resourceClassesFound
    if not classes then classes = {}; state.report.stats.resourceClassesFound = classes end
    classes[object.ClassName] = (classes[object.ClassName] or 0) + 1
    if #state.report.resources >= limits.resources then return end
    local row = {path = path(object), name = clip(object.Name, 160), class = object.ClassName, properties = {}}
    for _, key in ipairs(keys or {}) do
        local value = property(object, key)
        if value ~= nil then row.properties[key] = plain(value) end
    end
    if relevantPart then
        for _, key in ipairs({"Color", "Material", "MaterialVariant", "Size", "Transparency", "Anchored", "CFrame"}) do
            local value = property(object, key)
            if value ~= nil then row.properties[key] = plain(value) end
        end
    end
    state.report.resources[#state.report.resources + 1] = row
end
local function scriptRecord(object, discoveredBy)
    if scriptSeen[object] then return end
    scriptSeen[object] = true
    countRecord("scriptObjectsFound")
    if #state.report.scripts >= limits.scripts then return end
    local row = {path = path(object), name = clip(object.Name, 180), class = object.ClassName,
        discoveredBy = discoveredBy, enabled = property(object, "Enabled"), runContext = plain(property(object, "RunContext"))}
    state.report.scripts[#state.report.scripts + 1] = row
    scriptObjects[#scriptObjects + 1] = {object = object, row = row}
end
local function inspect(object)
    local report = state.report
    if object:IsA("LuaSourceContainer") then scriptRecord(object, "hierarchy") end
    if object:IsA("RemoteEvent") or object:IsA("RemoteFunction") or object:IsA("UnreliableRemoteEvent") then
        countRecord("remoteObjectsFound")
        if #report.remotes < limits.remotes then
            local row = {path = path(object), name = clip(object.Name, 180), class = object.ClassName}
            local ok, tags = pcall(Collection.GetTags, Collection, object)
            if ok then row.tags = {}; for i = 1, math.min(#tags, 12) do row.tags[i] = clip(tags[i], 120) end end
            report.remotes[#report.remotes + 1] = row
            remoteObjects[#remoteObjects + 1] = object
        end
    end
    resourceRecord(object)
    if (object:IsA("Folder") or object:IsA("Model") or object:IsA("Tool") or object:IsA("Accessory"))
        and relevantName(object.Name) then
        countRecord("catalogObjectsFound")
        if #report.catalogs < limits.folders then
            local children = object:GetChildren()
            local row = {path = path(object), class = object.ClassName, childCount = #children, children = {}}
            if object:IsA("Model") then
                row.primaryPart = plain(property(object, "PrimaryPart"))
                local ok, pivot = pcall(object.GetPivot, object)
                if ok then row.pivot = plain(pivot) end
            end
            for i = 1, math.min(#children, 36) do
                row.children[i] = {name = clip(children[i].Name, 120), class = children[i].ClassName}
            end
            report.catalogs[#report.catalogs + 1] = row
        end
    end
    if object:IsA("GuiButton") and object:IsDescendantOf(PlayerGui) and #report.controls < limits.controls then
        local row = {path = path(object), class = object.ClassName, name = clip(object.Name, 120),
            text = object:IsA("TextButton") and clip(object.Text, 200) or nil,
            position = plain(object.AbsolutePosition), size = plain(object.AbsoluteSize),
            visible = object.Visible, active = object.Active}
        local node, effective = object.Parent, object.Visible
        while node and node ~= PlayerGui do
            if node:IsA("GuiObject") and not node.Visible then effective = false end
            if node:IsA("ScreenGui") and not node.Enabled then effective = false end
            node = node.Parent
        end
        row.effectivelyVisible = effective
        report.controls[#report.controls + 1] = row
    end
end
local function scanHierarchy()
    local roots = {}
    for _, name in ipairs({"ReplicatedStorage", "ReplicatedFirst", "MaterialService", "SoundService", "Lighting", "StarterPlayer", "StarterGui"}) do
        local ok, service = pcall(game.GetService, game, name)
        if ok then roots[#roots + 1] = service end
    end
    local scripts = LocalPlayer:FindFirstChild("PlayerScripts")
    if scripts then roots[#roots + 1] = scripts end
    roots[#roots + 1] = PlayerGui
    roots[#roots + 1] = workspace
    local visited, total = {}, 0
    for _, root in ipairs(roots) do
        local queue, cursor, rootCount, objectErrors = {root}, 1, 0, 0
        while cursor <= #queue and total < limits.nodes do
            budget()
            local object = queue[cursor]
            queue[cursor] = false
            cursor += 1
            if object and not visited[object] and object ~= gui then
                visited[object] = true
                total += 1; rootCount += 1
                local ok, err = pcall(inspect, object)
                if not ok then objectErrors += 1; if objectErrors < 4 then issue("scan", err) end end
                if total % 250 == 0 then setStatus("扫描资源与脚本", tostring(total) .. " 个对象 / " .. #state.report.resources .. " 项资源") end
                local childOk, children = pcall(object.GetChildren, object)
                if childOk then
                    for _, child in ipairs(children) do
                        if #queue >= limits.nodes + limits.folders then
                            state.report.stats.queueLimited = true
                            break
                        end
                        queue[#queue + 1] = child
                    end
                end
            end
        end
        state.report.services[#state.report.services + 1] = {path = path(root), visited = rootCount,
            queued = #queue, complete = cursor > #queue, objectErrors = objectErrors}
        if total >= limits.nodes then break end
    end
    state.report.stats.nodesVisited = total
    state.report.stats.nodeLimitReached = total >= limits.nodes
end
local function scanScriptLists()
    for _, name in ipairs({"getscripts", "getloadedmodules"}) do
        if api[name] then
            local ok, objects = pcall(api[name])
            if ok and type(objects) == "table" then
                local count = 0
                for _, object in pairs(objects) do
                    budget(); count += 1
                    if count > limits.scripts * 4 then break end
                    if typeof(object) == "Instance" and object:IsA("LuaSourceContainer") then scriptRecord(object, name) end
                end
                state.report.stats[name .. "Inspected"] = count
            else issue(name, ok and "Unsupported result" or objects) end
        end
    end
    local ok, tags = pcall(Collection.GetAllTags, Collection)
    if ok then
        for i = 1, math.min(#tags, 150) do
            budget()
            local tag = tags[i]
            local valid, objects = pcall(Collection.GetTagged, Collection, tag)
            local row = {name = clip(tag, 150), count = valid and #objects or nil, examples = {}}
            if valid then for j = 1, math.min(#objects, 5) do row.examples[j] = path(objects[j]) end end
            state.report.tags[#state.report.tags + 1] = row
        end
    end
end

local debugLibrary: any = debug
local function functionInfo(callback, origin)
    local row = {origin = origin}
    if debugLibrary and type(debugLibrary.info) == "function" then
        local ok, source, name, line = pcall(debugLibrary.info, callback, "snl")
        if ok then row.source, row.name, row.line = clip(source, 350), clip(name, 180), line end
        local argsOk, count, vararg = pcall(debugLibrary.info, callback, "a")
        if argsOk then row.parameters, row.vararg = count, vararg end
    elseif debugLibrary and type(debugLibrary.getinfo) == "function" then
        local ok, info = pcall(debugLibrary.getinfo, callback)
        if ok and type(info) == "table" then
            row.source, row.name = clip(info.source or info.short_src, 350), clip(info.name, 180)
            row.line, row.what = info.linedefined, info.what
        end
    end
    if api.islclosure then
        local ok, value = pcall(api.islclosure, callback)
        if ok then row.luaClosure = value == true end
    end
    local checkExecutor = api.isexecutorclosure or api.checkclosure
    if checkExecutor then
        local ok, value = pcall(checkExecutor, callback)
        if ok then row.executorClosure = value == true end
    end
    return row
end
local function scanFunctions()
    if not api.getgc then issue("functions", "getgc unavailable; script closure metadata only") end
    local seen, inspected = {}, 0
    local function add(callback, origin)
        if type(callback) ~= "function" or seen[callback] or #state.report.functions >= limits.functions then return end
        seen[callback] = true
        local row = functionInfo(callback, origin)
        if row.executorClosure ~= true then state.report.functions[#state.report.functions + 1] = row end
    end
    if api.getscriptclosure then
        for _, entry in ipairs(scriptObjects) do
            budget()
            if #state.report.functions >= limits.functions then break end
            local ok, callback = pcall(api.getscriptclosure, entry.object)
            if ok then add(callback, entry.row.path) end
        end
    end
    if api.getgc then
        setStatus("读取客户端函数", "读取函数列表可能短暂停顿")
        task.wait()
        local ok, objects = pcall(api.getgc, false)
        if ok and type(objects) == "table" then
            for _, value in pairs(objects) do
                budget(); inspected += 1
                if inspected > limits.gcItems or #state.report.functions >= limits.functions then break end
                add(value, "getgc")
            end
        else issue("getgc", ok and "Unsupported result" or objects) end
    end
    state.report.stats.gcItemsInspected = inspected
    state.report.stats.functionLimitReached = #state.report.functions >= limits.functions
end
local function sourceScore(entry)
    local name = entry.row.path:lower()
    local score = 0
    for _, word in ipairs({"weapon", "control", "camera", "client", "anti", "detect", "skin", "catalog", "costume"}) do
        if name:find(word, 1, true) then score += 2 end
    end
    if name:find("playerscripts", 1, true) then score += 3 end
    return score
end
local function scanSources()
    local candidates = {}
    for _, entry in ipairs(scriptObjects) do candidates[#candidates + 1] = {entry = entry, score = sourceScore(entry)} end
    table.sort(candidates, function(a, b)
        if a.score == b.score then return a.entry.row.path < b.entry.row.path end
        return a.score > b.score
    end)
    local total, attempts = 0, 0
    for _, candidate in ipairs(candidates) do
        budget()
        if #state.report.sources >= limits.sources or total >= limits.sourceTotal or attempts >= limits.sources * 2 then break end
        local entry = candidate.entry
        attempts += 1
        setStatus("采集限量客户端源码", tostring(attempts) .. " / 最多 " .. tostring(limits.sources * 2) .. " 次尝试")
        task.wait()
        local text, method = property(entry.object, "Source"), "Source"
        if type(text) ~= "string" or text == "" then
            text = nil
            if api.decompile then
                local ok, value = pcall(api.decompile, entry.object)
                if ok and type(value) == "string" then text, method = value, "decompile" end
            end
        end
        if text then
            local maximum = math.min(limits.sourceChars, limits.sourceTotal - total)
            local excerpt = clip(text, maximum)
            state.report.sources[#state.report.sources + 1] = {path = entry.row.path, method = method,
                originalBytes = #text, truncated = #text > maximum, source = excerpt}
            total += #excerpt
        end
    end
    state.report.stats.sourceAttempts, state.report.stats.sourceBytes = attempts, total
    if #state.report.sources == 0 then issue("sources", "No readable source; this executor may not support decompile") end
end
local function appendLog(message, kind, timestamp)
    local report = state.report
    if not report then return end
    if #report.logs >= limits.logs then
        table.remove(report.logs, 1)
        report.stats.logRowsDropped = (report.stats.logRowsDropped or 0) + 1
    end
    report.logs[#report.logs + 1] = {time = timestamp or os.clock(), type = tostring(kind), message = clip(message, 900)}
end
local function logHistory()
    local ok, history = pcall(Logs.GetLogHistory, Logs)
    if not ok then issue("logHistory", history); return end
    for i = math.max(1, #history - 149), #history do
        local entry = history[i]
        appendLog(entry.message, entry.messageType, entry.timestamp)
    end
end
local function sample(seconds)
    local sums, frames, low, high, slow = 0, 0, math.huge, 0, 0
    local finished = false
    local logConnection = Logs.MessageOut:Connect(function(message, kind) appendLog(message, kind) end)
    local frameConnection = RunService.Heartbeat:Connect(function(dt)
        if dt > 0 then
            sums += dt; frames += 1
            low, high = math.min(low, dt), math.max(high, dt)
            if dt > 1 / 30 then slow += 1 end
        end
    end)
    local function cleanup()
        if finished then return end
        finished = true
        logConnection:Disconnect(); frameConnection:Disconnect()
    end
    state.sampleCleanup = cleanup
    local start = os.clock()
    while os.clock() - start < seconds and not state.stopped do
        setStatus("采集客户端日志与帧时间", tostring(math.max(0, math.ceil(seconds - os.clock() + start))) .. " 秒后自动导出")
        task.wait(0.25)
    end
    cleanup(); state.sampleCleanup = nil
    if state.stopped then error("COLLECTOR_STOPPED", 0) end
    state.report.performance = {seconds = sums, frames = frames, averageFps = sums > 0 and frames / sums or 0,
        minFrameMs = frames > 0 and low * 1000 or 0, maxFrameMs = high * 1000, framesAbove33ms = slow,
        luaMemoryKB = gcinfo(), requestQueueSize = property(Content, "RequestQueueSize"),
        note = "Heartbeat interval sample; not GPU timing or device-wide telemetry"}
    local ok, stats = pcall(game.GetService, game, "Stats")
    if ok then
        local memoryOk, memory = pcall(stats.GetTotalMemoryUsageMb, stats)
        if memoryOk then state.report.performance.clientMemoryMB = memory end
    end
end
-- Traffic capture is optional, bounded, and leaves remote return values untouched.
local function traceTraffic()
    local report = state.report
    report.traffic = {}
    report.trafficCapture = {seconds = 10, incoming = false, outgoing = false, argumentBodies = false}
    local active, signalConnections, wrapper, original = true, {}, nil, nil
    local remotePaths = {}
    for _, remote in ipairs(remoteObjects) do remotePaths[remote] = path(remote) end
    local function record(direction, remote, method, ...)
        if not active or state.stopped or #report.traffic >= limits.traffic then return end
        local args, types = table.pack(...), {}
        for i = 1, math.min(args.n, 12) do types[i] = typeof(args[i]) end
        report.traffic[#report.traffic + 1] = {time = os.clock(), direction = direction,
            remote = remotePaths[remote] or "<not indexed>", method = method, argumentCount = args.n, argumentTypes = types}
    end
    local installed = false
    local function cleanup()
        active = false
        for _, connection in ipairs(signalConnections) do connection:Disconnect() end
        table.clear(signalConnections)
        if installed and wrapper and original then
            local ok, current = pcall(function() return api.getrawmetatable(game).__namecall end)
            if ok and current == wrapper then
                local restored, err = pcall(api.hookmetamethod, game, "__namecall", original)
                report.trafficCapture.hookRestored = restored
                if not restored then issue("traceCleanup", err) end
            else
                report.trafficCapture.hookRestored = false
                issue("traceCleanup", "Another hook replaced this one; recorder disabled without overwriting that hook")
            end
            installed = false
        end
    end
    state.traceCleanup = cleanup
    for _, remote in ipairs(remoteObjects) do
        budget()
        if #signalConnections >= 40 then break end
        if remote:IsA("RemoteEvent") or remote:IsA("UnreliableRemoteEvent") then
            local ok, connection = pcall(function()
                return remote.OnClientEvent:Connect(function(...) pcall(record, "in", remote, "OnClientEvent", ...) end)
            end)
            if ok then signalConnections[#signalConnections + 1] = connection end
        end
    end
    report.trafficCapture.incoming = #signalConnections > 0
    report.trafficCapture.incomingSubscriptions = #signalConnections
    if api.hookmetamethod and api.getnamecallmethod and api.getrawmetatable then
        local priorOk, prior = pcall(function() return api.getrawmetatable(game).__namecall end)
        if not priorOk or type(prior) ~= "function" then
            issue("traceOutgoing", "Original namecall unavailable; incoming events only")
        else
        original = prior
        local callback = function(self, ...)
            if active and #report.traffic < limits.traffic and remotePaths[self] then
                pcall(function(...)
                    local method = api.getnamecallmethod()
                    if method == "FireServer" or method == "InvokeServer" then
                        record("out", self, method, ...)
                    end
                end, ...)
            end
            return original(self, ...)
        end
        wrapper = callback
        if api.newcclosure then
            local ok, closure = pcall(api.newcclosure, callback)
            if ok then wrapper = closure end
        end
        local ok, value = pcall(api.hookmetamethod, game, "__namecall", wrapper)
        if ok then
            if type(value) == "function" then original = value end
            installed = true
            report.trafficCapture.outgoing = true
        else issue("traceOutgoing", value) end
        end
    else issue("traceOutgoing", "Outgoing hook APIs unavailable; incoming events only") end
    local start = os.clock()
    while os.clock() - start < 10 and not state.stopped do
        setStatus("记录通信：请在游戏中操作", tostring(#report.traffic) .. " 条 / 剩余 " .. math.ceil(10 - os.clock() + start) .. " 秒")
        task.wait(0.25)
    end
    cleanup(); state.traceCleanup = nil
    report.trafficCapture.eventLimitReached = #report.traffic >= limits.traffic
end

local function encodeReport()
    local report = assert(state.report, "请先扫描")
    report.updatedAt = os.time()
    local ok, text = pcall(Http.JSONEncode, Http, report)
    if not ok then error("JSON 编码失败: " .. clip(text, 200), 0) end
    -- Preserve explicit coverage limits rather than silently writing a partial JSON string.
    if #text > limits.bytes then
        report.export.sizeReduced = true
        while #text > limits.bytes do
            local list
            if #report.sources > 0 then list = report.sources
            elseif #report.resources > 300 then list = report.resources
            elseif #report.functions > 100 then list = report.functions
            elseif #report.logs > 60 then list = report.logs
            else error("报告过大，请调低脚本开头 limits 后重扫", 0) end
            local dropped = math.max(1, math.floor(#list * 0.15))
            for _ = 1, dropped do table.remove(list) end
            report.stats.exportRowsDropped = (report.stats.exportRowsDropped or 0) + dropped
            text = Http:JSONEncode(report)
        end
    end
    return text
end
local function summary()
    local r = state.report
    if not r then return "尚未扫描" end
    return string.format("资源 %d · 脚本 %d · 接口 %d · 函数 %d\n扫描 %d 个对象；详细限制见报告。",
        #r.resources, #r.scripts, #r.remotes, #r.functions, r.stats.nodesVisited or 0)
end
local function refreshManualExport()
    state.encoded = encodeReport()
    state.chunkPosition = 1
    state.chunkNumber = 0
end
local function nextChunk()
    if not state.encoded then refreshManualExport() end
    local text = state.encoded
    local first = state.chunkPosition or 1
    if first > #text then first = 1; state.chunkNumber = 0 end
    local last = math.min(#text, first + 15999)
    while last < #text do
        local byte = text:byte(last + 1)
        if not byte or byte < 128 or byte >= 192 then break end
        last -= 1
    end
    state.chunkPosition, state.chunkNumber = last + 1, (state.chunkNumber or 0) + 1
    exportBox.Visible = true
    exportBox.Text = text:sub(first, last)
    setStatus("手动复制报告第 " .. state.chunkNumber .. " 段", "依次复制并拼接；" .. last .. " / " .. #text .. " 字节，最后一段后重新循环")
end
saveReport = function()
    local report = assert(state.report, "请先扫描")
    state.encoded = nil
    state.savePath = nil
    if not api.writefile then
        report.export.status = "writefile unavailable"
        refreshManualExport()
        setStatus("执行器不支持文件写入", "用“复制完整报告”或“显示下一段”导出；系统 Download 需手动转存。")
        return false
    end
    local filename = string.format("city-report-%s-%s-%d.json", tostring(game.PlaceId), tostring(os.time()), state.generation)
    local candidates = {
        {directory = "/storage/emulated/0/Download", absolute = true},
        {directory = "/sdcard/Download", absolute = true},
        {directory = "Download", absolute = false},
        {directory = "CityDiagnostics", absolute = false},
        {directory = "", absolute = false},
    }
    local attempts = {}
    for _, candidate in ipairs(candidates) do
        budget()
        if candidate.directory ~= "" and not candidate.absolute and api.makefolder then
            local exists = false
            if api.isfolder then
                local ok, result = pcall(api.isfolder, candidate.directory)
                exists = ok and result == true
            end
            if not exists then pcall(api.makefolder, candidate.directory) end
        end
        local destination = (candidate.directory == "" and "" or candidate.directory .. "/") .. filename
        report.export = {status = "write requested", requestedPath = destination,
            absolutePathRequested = candidate.absolute, physicalLocationConfirmed = false,
            note = "Executor may remap paths. Confirm location with its file manager or the phone Files app.",
            priorAttempts = attempts, sizeReduced = report.export.sizeReduced}
        local text = encodeReport()
        local ok, result = pcall(api.writefile, destination, text)
        if ok and result ~= false then
            local verified = false
            if api.readfile then
                local readOk, written = pcall(api.readfile, destination)
                verified = readOk and written == text
                if readOk and written ~= text then
                    attempts[#attempts + 1] = {path = destination, error = "Readback did not match"}
                    continue
                end
            end
            report.export.status = verified and "executor readback matched" or "executor accepted write; readback unavailable"
            report.export.readbackMatched = verified
            report.export.readbackStage = "first snapshot; final write verified separately when supported"
            local finalText = encodeReport()
            local finalOk, finalResult = pcall(api.writefile, destination, finalText)
            if not finalOk or finalResult == false then
                attempts[#attempts + 1] = {path = destination, error = "Final report write failed"}
                continue
            end
            if api.readfile then
                local checkOk, saved = pcall(api.readfile, destination)
                if checkOk and saved ~= finalText then
                    attempts[#attempts + 1] = {path = destination, error = "Final readback did not match"}
                    continue
                end
            end
            state.savePath, state.encoded = destination, finalText
            state.chunkPosition, state.chunkNumber = 1, 0
            local label = candidate.absolute and "已请求写入 Download，请核对系统文件夹" or "已保存到执行器目录，请转存 Download"
            setStatus(label, destination .. "\n" .. (verified and "初次写入回读一致。" or "执行器未提供回读确认。"))
            print("[CityDiagnostics] " .. destination)
            return true
        end
        attempts[#attempts + 1] = {path = destination, error = clip(ok and "writefile returned false" or result, 240)}
    end
    report.export = {status = "all write attempts failed", attempts = attempts}
    refreshManualExport()
    setStatus("文件写入失败", "用“复制完整报告”或“显示下一段”；报告仍保留在内存中。")
    return false
end

local function connect(signal, callback)
    local connection = signal:Connect(callback)
    state.connections[#state.connections + 1] = connection
    return connection
end
local buttons = {}
local function setBusy(value)
    state.busy = value
    for _, item in ipairs(buttons) do
        item.Active = not value
        item.BackgroundColor3 = value and Color3.fromRGB(47, 54, 65) or Color3.fromRGB(43, 78, 88)
    end
end
local function runTask(name, callback)
    if state.stopped or state.busy then return end
    setBusy(true)
    task.spawn(function()
        local ok, err = pcall(callback)
        if state.traceCleanup then pcall(state.traceCleanup); state.traceCleanup = nil end
        if state.sampleCleanup then pcall(state.sampleCleanup); state.sampleCleanup = nil end
        if not state.stopped then
            if state.scanning then
                state.scanning = false
                if state.report then state.report.stats.partialScan = true end
            end
            setBusy(false)
            if not ok then
                issue(name, err)
                setStatus(name .. "未完成", clip(err, 280) .. "\n可以尝试导出已采集的部分报告。")
            end
        end
    end)
end
local function needReport()
    assert(state.report and not state.scanning, "请先完成基础扫描")
end
function state.stop()
    if state.stopped then return end
    state.stopped = true
    if state.traceCleanup then pcall(state.traceCleanup) end
    if state.sampleCleanup then pcall(state.sampleCleanup) end
    for _, connection in ipairs(state.connections) do connection:Disconnect() end
    table.clear(state.connections)
    if gui then gui:Destroy() end
    if shared.CityMobileDiagnostics == state then shared.CityMobileDiagnostics = nil end
end

-- Small native diagnostic panel; no external UI dependencies.
gui = Instance.new("ScreenGui")
gui.Name, gui.ResetOnSpawn, gui.IgnoreGuiInset = "CityMobileDiagnostics", false, true
gui.DisplayOrder, gui.ZIndexBehavior = 120, Enum.ZIndexBehavior.Sibling
gui.Parent = PlayerGui
local panel = Instance.new("Frame")
panel.Name, panel.AnchorPoint, panel.Position = "Panel", Vector2.new(0.5, 0.5), UDim2.fromScale(0.5, 0.5)
panel.BackgroundColor3, panel.BorderSizePixel = Color3.fromRGB(21, 27, 36), 0
panel.Parent = gui
local corner = Instance.new("UICorner")
corner.CornerRadius, corner.Parent = UDim.new(0, 12), panel
local function textLabel(parent, text, size)
    local label = Instance.new("TextLabel")
    label.BackgroundTransparency, label.TextColor3, label.Font = 1, Color3.fromRGB(226, 239, 244), Enum.Font.Gotham
    label.Text, label.TextSize, label.TextWrapped = text, size or 13, true
    label.TextXAlignment, label.TextYAlignment, label.Parent = Enum.TextXAlignment.Left, Enum.TextYAlignment.Top, parent
    return label
end
local heading = textLabel(panel, "CITY · 手机资源与客户端诊断", 16)
heading.Position, heading.Size = UDim2.fromOffset(14, 14), UDim2.new(1, -95, 0, 42)
statusLabel = textLabel(panel, "准备中", 13)
statusLabel.Position, statusLabel.Size = UDim2.fromOffset(14, 58), UDim2.new(1, -28, 0, 40)
detailLabel = textLabel(panel, "", 12)
detailLabel.TextColor3 = Color3.fromRGB(156, 191, 201)
detailLabel.Position, detailLabel.Size = UDim2.fromOffset(14, 101), UDim2.new(1, -28, 0, 70)
setStatus = function(phase, detail)
    state.phase = phase
    if state.stopped then return end
    statusLabel.Text, detailLabel.Text = phase, clip(detail or summary(), 500)
end
local scroll = Instance.new("ScrollingFrame")
scroll.BackgroundTransparency, scroll.BorderSizePixel = 1, 0
scroll.Position, scroll.Size = UDim2.fromOffset(12, 178), UDim2.new(1, -24, 1, -190)
scroll.ScrollBarThickness, scroll.CanvasSize = 4, UDim2.new()
scroll.AutomaticCanvasSize, scroll.ScrollingDirection = Enum.AutomaticSize.Y, Enum.ScrollingDirection.Y
scroll.Parent = panel
local list = Instance.new("UIListLayout")
list.Padding, list.SortOrder, list.Parent = UDim.new(0, 8), Enum.SortOrder.LayoutOrder, scroll
local sequence = 0
local function button(text, callback)
    sequence += 1
    local item = Instance.new("TextButton")
    item.Text, item.TextSize, item.Font = text, 13, Enum.Font.Gotham
    item.TextColor3, item.BackgroundColor3 = Color3.fromRGB(232, 247, 248), Color3.fromRGB(43, 78, 88)
    item.BorderSizePixel, item.Size, item.LayoutOrder = 0, UDim2.new(1, -8, 0, 40), sequence
    item.Parent = scroll
    local rounding = Instance.new("UICorner")
    rounding.CornerRadius, rounding.Parent = UDim.new(0, 7), item
    buttons[#buttons + 1] = item
    connect(item.Activated, function() runTask(text, callback) end)
    return item
end
local function basicScan()
    state.generation += 1
    state.scanning, state.savePath, state.encoded = true, nil, nil
    state.report = newReport()
    table.clear(scriptObjects); table.clear(remoteObjects); table.clear(scriptSeen)
    setStatus("分批扫描客户端", "包含皮肤、材质、贴图、粒子、音效、动画与控制按钮。")
    logHistory()
    scanHierarchy()
    scanScriptLists()
    state.scanning = false
    setStatus("基础扫描完成", summary())
    sample(limits.sampleSeconds)
    state.report.complete = true
    saveReport()
end
button("重新扫描资源与客户端 + 12 秒日志", basicScan)
button("追加函数元信息（可能短暂停顿）", function()
    needReport(); state.report.functions = {}; scanFunctions(); saveReport()
end)
button("追加少量客户端源码（可选、较耗时）", function()
    needReport(); state.report.sources = {}; scanSources(); saveReport()
end)
button("记录 10 秒接口通信（可选）", function()
    needReport(); traceTraffic(); saveReport()
end)
button("重新采集 12 秒日志与帧率", function()
    needReport(); sample(limits.sampleSeconds); saveReport()
end)
button("导出当前报告", function() needReport(); saveReport() end)
button("复制完整报告", function()
    needReport()
    local clipboard = api.setclipboard or api.toclipboard
    if not clipboard then
        refreshManualExport(); nextChunk()
        return
    end
    local text = encodeReport()
    local ok, result = pcall(clipboard, text)
    if not ok or result == false then error("剪贴板写入失败，改用分段显示", 0) end
    setStatus("已交给执行器剪贴板接口", "请粘贴并保存为 JSON 文件，或把文件转存到 Download 后发送。")
end)
button("显示下一段报告（手动长按复制）", function() needReport(); nextChunk() end)
exportBox = Instance.new("TextBox")
exportBox.Name, exportBox.MultiLine, exportBox.ClearTextOnFocus = "ManualExport", true, false
exportBox.TextEditable, exportBox.TextWrapped = false, true
exportBox.Text, exportBox.TextSize, exportBox.Font = "", 11, Enum.Font.Code
exportBox.TextXAlignment, exportBox.TextYAlignment = Enum.TextXAlignment.Left, Enum.TextYAlignment.Top
exportBox.TextColor3, exportBox.BackgroundColor3 = Color3.fromRGB(216, 235, 240), Color3.fromRGB(14, 19, 26)
exportBox.Size, exportBox.BorderSizePixel, exportBox.LayoutOrder = UDim2.new(1, -8, 0, 170), 0, 100
exportBox.Visible, exportBox.Parent = false, scroll
local help = textLabel(scroll, "扫描结束后先收起面板，再操作游戏复现问题。追加采集完成会自动重新导出。\n服务器私有函数与日志不在客户端报告中。\nDownload 写入可能被执行器重定向，请核对实际文件位置。", 12)
help.Size, help.LayoutOrder = UDim2.new(1, -8, 0, 110), 101
local collapse = Instance.new("TextButton")
collapse.Text, collapse.TextSize, collapse.Font = "收起", 12, Enum.Font.Gotham
collapse.Size, collapse.Position = UDim2.fromOffset(48, 30), UDim2.new(1, -86, 0, 10)
collapse.BackgroundColor3, collapse.TextColor3 = Color3.fromRGB(43, 78, 88), Color3.new(1, 1, 1)
collapse.BorderSizePixel, collapse.Parent = 0, panel
local close = Instance.new("TextButton")
close.Text, close.TextSize, close.Font = "×", 22, Enum.Font.Gotham
close.Size, close.Position = UDim2.fromOffset(28, 30), UDim2.new(1, -34, 0, 10)
close.BackgroundColor3, close.TextColor3 = Color3.fromRGB(72, 44, 49), Color3.new(1, 1, 1)
close.BorderSizePixel, close.Parent = 0, panel
local floating = Instance.new("TextButton")
floating.Text, floating.TextSize, floating.Font = "诊断", 13, Enum.Font.Gotham
floating.Size, floating.Position = UDim2.fromOffset(68, 36), UDim2.new(0, 12, 0, 46)
floating.BackgroundColor3, floating.TextColor3 = Color3.fromRGB(43, 78, 88), Color3.new(1, 1, 1)
floating.BorderSizePixel, floating.Visible, floating.Parent = 0, false, gui
connect(collapse.Activated, function() panel.Visible = false; floating.Visible = true end)
connect(floating.Activated, function() panel.Visible = true; floating.Visible = false end)
connect(close.Activated, state.stop)
local cameraConnection
local function fit()
    local camera = workspace.CurrentCamera
    local view = camera and camera.ViewportSize or Vector2.new(400, 700)
    panel.Size = UDim2.fromOffset(math.min(530, math.max(220, view.X - 20)), math.min(630, math.max(260, view.Y - 32)))
end
local function watchCamera()
    if cameraConnection then cameraConnection:Disconnect(); cameraConnection = nil end
    local camera = workspace.CurrentCamera
    if camera then cameraConnection = connect(camera:GetPropertyChangedSignal("ViewportSize"), fit) end
    fit()
end
connect(workspace:GetPropertyChangedSignal("CurrentCamera"), watchCamera)
watchCamera()
state.export = function() runTask("导出", function() needReport(); saveReport() end) end
state.rescan = function() runTask("重扫", basicScan) end
state.mark = function(message)
    if state.report then appendLog("MANUAL: " .. clip(message, 500), "Marker") end
end
runTask("首次扫描", basicScan)
