-- Targeted sources for pack mapping omitted by the first diagnostic's 10-source cap.
local env = getfenv()
local players = game:GetService("Players")
local player = players.LocalPlayer
assert(player, "请先进入游戏")
local replicated = game:GetService("ReplicatedStorage")
local scripts = player:WaitForChild("PlayerScripts", 15)
local http = game:GetService("HttpService")
local report = {schema = "city-agent-targeted/1", placeId = game.PlaceId, placeVersion = game.PlaceVersion,
    timestamp = os.time(), sources = {}, errors = {}, localOnly = true}
local requested = {
    {parent = scripts, name = "AgentPreviewClient"}, {parent = scripts, name = "AgentTrackerClient"},
    {parent = replicated, name = "SecretFX"}, {parent = replicated, name = "LimitedPacks"},
    {parent = replicated, name = "KillMessages"}, {parent = replicated, name = "KillEffects"},
    {parent = replicated, name = "DossierKillScreen"},
    {parent = replicated:FindFirstChild("Weapons"), name = "ModCatalog"},
}
local decoder = env.decompile
local total = 0
for index, request in ipairs(requested) do
    local object = request.parent and request.parent:FindFirstChild(request.name)
    local row = {name = request.name, path = object and object:GetFullName() or "<not replicated>"}
    if object then
        local ok, source = pcall(function() return object.Source end)
        if not ok or type(source) ~= "string" or source == "" then
            if type(decoder) == "function" then ok, source = pcall(decoder, object)
            else ok, source = false, "执行器不支持 decompile" end
        end
        if ok and type(source) == "string" then
            local allowed = math.min(240000, math.max(0, 1400000 - total))
            local last = math.min(#source, allowed)
            while last > 0 and last < #source do
                local byte = source:byte(last + 1)
                if not byte or byte < 128 or byte >= 192 then break end
                last -= 1
            end
            row.originalBytes, row.truncated = #source, last < #source
            source = source:sub(1, last)
            local valid, length = pcall(utf8.len, source)
            if not valid or not length then source = source:gsub("[\128-\255]", "?"); row.encodingRepaired = true end
            row.source = source
            total += #source
        else row.error = tostring(source):sub(1, 400) end
    else row.error = "当前客户端未找到" end
    report.sources[#report.sources + 1] = row
    print(string.format("[Agent诊断] %d/%d %s", index, #requested, request.name))
    task.wait(0.1)
end
report.sourceBytes = total
local content = http:JSONEncode(report)
local filename = "agent-targeted-" .. tostring(os.time()) .. ".json"
local write = env.writefile
local destination
if type(write) == "function" then
    local mkdir = env.makefolder
    if type(mkdir) == "function" then pcall(mkdir, "Download") end
    for _, candidate in ipairs({"Download/" .. filename, filename}) do
        local ok, result = pcall(write, candidate, content)
        if ok and result ~= false then destination = candidate; break end
    end
end
local message
if destination then message = "Agent 精准补采已保存执行器目录：" .. destination
else
    local clipboard = env.setclipboard or env.toclipboard
    assert(type(clipboard) == "function", "文件写入与剪贴板均不可用")
    local ok, result = pcall(clipboard, content)
    assert(ok and result ~= false, "剪贴板写入失败")
    message = "Agent 精准补采已复制到剪贴板，请保存为 JSON"
end
print(message)
pcall(function() game:GetService("StarterGui"):SetCore("SendNotification", {Title = "Agent 诊断", Text = message, Duration = 10}) end)
