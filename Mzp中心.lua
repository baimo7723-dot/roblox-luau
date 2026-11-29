-- Laoba Wanted - standalone local-source build
local makeLootRules = (function()
return function(App)
    local definitions = {}
    local rarityNames = {Common="普通",Uncommon="优良",Rare="稀有",Legendary="传奇",Quest="任务",Event="活动"}
    local colors = {
        Common=Color3.fromRGB(255,255,255),Uncommon=Color3.fromRGB(186,255,156),
        Rare=Color3.fromRGB(255,124,248),Legendary=Color3.fromRGB(255,182,57),
        Quest=Color3.fromRGB(108,59,170),Event=Color3.fromRGB(108,59,170),
    }
    local names = {["Gold Bar"]="金条",["Gold Brick"]="金砖",Diamond="钻石",Ruby="红宝石",Sapphire="蓝宝石",
        Emerald="祖母绿",["Gold Ring"]="金戒指",["Gold Chain"]="金项链",["Silver Chain"]="银项链",
        ["Diamond Ring"]="钻石戒指",["Pearl Necklace"]="珍珠项链",["Ruby Ring"]="红宝石戒指",
        ["Sapphire Ring"]="蓝宝石戒指",["Emerald Ring"]="祖母绿戒指",Rollie="名表"}
    function App:ValuableInfo(g)
        if not g then return nil end
        local kind=g.gizmoType or g.ClassName
        if kind~="Lootable" and kind~="WorldItem" then return nil end
        local properties=g.properties or {}
        local name=kind=="WorldItem" and (properties.itemName or properties.toolName) or g.name
        if type(name)~="string" then return nil end
        local data=definitions[name]
        if data==nil then
            local objects=self.Game and self.Game.Objects
            if not objects then return nil end
            data=objects.GetData(name) or false
            definitions[name]=data
        end
        if not data or data.gizmoType~="Lootable" or type(data.sellValue)~="number"
            or data.sellValue~=data.sellValue or data.sellValue<=0 or data.sellValue==math.huge then return nil end
        local model=g.model
        local rarity=model and model:GetAttribute("rarity") or g.rarity or data.rarity or "Common"
        local native=self.Game.RarityColors or colors
        return {Name=name,Label=names[name] or data.displayName or name,Rarity=rarity,
            RarityLabel=rarityNames[rarity] or tostring(rarity),Color=native[rarity] or colors[rarity] or colors.Common,
            SellValue=data.sellValue}
    end
    function App:ValuableAvailable(g,userId)
        local state=g.gizmoState or {}
        local collected=state.collectedPlayers
        return not (state.disabled or state.isDestroyed or state.robbed or g.isCollected)
            and not (type(collected)=="table" and table.find(collected,userId))
    end
    local kinds={Cash=true,CashBundle=true,Currency=true,CashPallet=true,MainCashPile=true}
    function App:CashKind(g)
        if not g then return nil end
        for _,key in {"ClassName","gizmoType","name"} do
            local value=g[key]
            if kinds[value] then return value end
        end
        return nil
    end
    function App:CashAmount(g)
        local s=g.gizmoState or {}
        for _,value in {s.amount,s.cashLeft,g.cashLeft} do
            if type(value)=="number" and value==value and math.abs(value)<math.huge then return math.max(0,value) end
        end
        return nil
    end
    function App:CashAvailable(g)
        local s=g.gizmoState or {}
        if s.disabled or s.isDestroyed or s.robbed or s.broken or g.isCollected then return false end
        local amount=self:CashAmount(g)
        return amount==nil or amount>0
    end
    function App:CashPickupRange(g,range)
        local kind=self:CashKind(g)
        if kind=="MainCashPile" then return math.min(range,14) end
        if kind=="CashPallet" then return math.min(range,10) end
        return range
    end
    function App:CashReady(g,player)
        if not self:CashAvailable(g) or g.collecting then return false end
        local kind=self:CashKind(g)
        if kind=="MainCashPile" or kind=="CashPallet" then
            if not g.prompt or type(g.prompt.Reset)~="function" then return false end
        end
        if kind=="MainCashPile" and player:GetAttribute("currentTeam")=="police" then return false end
        return true
    end
end

end)()
local makeReliability = (function()
-- Shared retry state, character readiness and reversible module overrides.
return function(App,runState)
    local LP=game:GetService("Players").LocalPlayer
    local recovery=App.RecoveryState or {}
    App.RecoveryState=recovery
    App.ReliabilityStats={Failures=0,Recoveries=0}
    function App:RetryRemaining(scope,now)
        local state=recovery[scope]
        return state and math.max(0,state.Until-(now or os.clock())) or 0
    end
    function App:CanAttempt(scope)
        return self.Alive and self:RetryRemaining(scope)==0
    end
    function App:RecordFailure(scope,reason,base,ceiling)
        local state=recovery[scope] or {Failures=0}
        state.Failures=math.min(10,state.Failures+1)
        local delay=math.min(ceiling or 8,(base or 0.25)*2^(state.Failures-1))
        state.Until=os.clock()+delay
        recovery[scope]=state
        self.ReliabilityStats.Failures+=1
        self:Error(scope,reason)
        return delay
    end
    function App:Recovered(scope)
        if recovery[scope] then
            recovery[scope]=nil
            self.ReliabilityStats.Recoveries+=1
        end
        self.Errors[scope]=nil
    end
    function App:AutomationRoot(expectedCharacter)
        if not self.Alive then return nil end
        local character=LP.Character
        if not character or (expectedCharacter and character~=expectedCharacter) then return nil end
        local root=character.PrimaryPart
        local humanoid=character:FindFirstChildOfClass("Humanoid")
        if not root or not root.Parent or not humanoid or humanoid.Health<=0 then return nil end
        local cp=self:LocalObject()
        if not cp or cp:GetPlayerProperty("knocked") then return nil end
        return root,cp,character
    end
    function App:Override(owner,key,replacement)
        local original=assert(owner[key],"Missing override entry: "..tostring(key))
        self:OnCleanup(function()
            if owner[key]==replacement then owner[key]=original end
        end)
        if runState and type(runState.override)=="function" then runState.override(owner,key,replacement)
        else owner[key]=replacement end
        return original
    end
end

end)()
local createRuntime = (function()
-- Runtime and Wanted adapter, place 14438406081 / version 40156.
return function(makeReliability,runState,makeLootRules)
    local Players = game:GetService("Players")
    local Collection = game:GetService("CollectionService")
    local Http = game:GetService("HttpService")
    local LP = Players.LocalPlayer
    local env = getgenv()
    local previous = env.LaobaWanted
    local snapshot=env.LaobaReloadSnapshot
    local source=previous or snapshot
    local carriedConfig = source and source.Config and table.clone(source.Config)
    local carriedStats = source and source.SilentStats and table.clone(source.SilentStats)
    local previousMinimized = previous and previous.UIWindow and previous.UIWindow.Minimized
    if not previous and snapshot then previousMinimized=snapshot.Minimized end
    if previous and previous.Unload then previous:Unload() end
    env.LaobaReloadSnapshot=nil
    local App: any = {
        Alive = true, Entities = {}, Loot = {}, ATMs = {}, Cleanup = {},
        Errors = {}, Stats = {Teleports = 0, Robbed = 0, PickupAttempts = 0},
        Status = {Message = "正在初始化。", Silent = "尚未加载武器适配。", ATM = "农场未启动。", Performance = "等待测量。"},
    }
    env.LaobaWanted = App
    App.SilentStats=carriedStats
    App.PreviousMinimized=previousMinimized
    App.ATMMemory=source and source.JobId==game.JobId and source.ATMMemory or {}
    App.RequestState=source and source.JobId==game.JobId and source.RequestState
        or {Cash={InFlight=0,Pending=setmetatable({},{__mode="k"}),Recent=setmetatable({},{__mode="k"})}}
    App.RecoveryState=source and source.JobId==game.JobId and source.RecoveryState or {}
    App.JobId=game.JobId
    local defaults = {
        PlayerESP = false, Boxes = true, Names = true, HealthBars = true,
        Skeleton = false, HeldItems = true, Identities = true, PlayerColor = Color3.fromRGB(255,129,148),
        VisibleColor = Color3.fromRGB(255,72,85), OccludedColor = Color3.fromRGB(69,220,140),
        PlayerDistance = 1500, ESPHz = 30, LootCash = false, LootSafe = false,
        LootATM = false, LootValuables = false, LootDistance = 1500, HideEmpty = true,
        CashColor = Color3.fromRGB(112,231,175), SafeColor = Color3.fromRGB(255,204,117),
        ATMColor = Color3.fromRGB(139,174,255), AimEnabled = false, AimMode = "Hold",
        AimKey = "MouseButton2", AimFOV = 140, AimShowFOV = true, AimPart = "Head",
        AimDistance = 1000, AimSmooth = 10, MobileAimMode = "长按开镜", SilentEnabled = false, SilentFOV = 140,
        SilentShowFOV = true, SilentPart = "Head", SilentParts = {Head=true}, SilentPartWeight = 50, SilentDistance = 1000,
        SilentChance = 100, PickupEnabled = false, PickupRange = 18,
        ATMFarmEnabled = false, ATMMinDelay = 6, ATMMaxDelay = 9, ATMDiscover = true, ATMHitInterval = 0.22,
        AutoSafeEnabled = false, AutoSafeRange = 14,
        FlightEnabled = false,
        AimPrediction = true, AimVehicleTargets = true, NightVision = false, NightVisionStrength = 1,
        AimSkipDowned = true, WeaponStability = false,
        UITransparency = 0.35,
        VehicleFOVEnabled = true, VehicleAimFOV = 180, VehicleSilentFOV = 180, VehicleCircleMode = "原生准星",
    }
    local bounds = {
        PlayerDistance={100,5000}, ESPHz={10,60}, LootDistance={100,6000},
        AimFOV={20,600}, AimDistance={50,3000}, AimSmooth={1,30},
        SilentFOV={20,600}, SilentDistance={50,3000}, SilentChance={0,100}, SilentPartWeight={0,100},
        PickupRange={3,100}, ATMMinDelay={6,9}, ATMMaxDelay={6,9}, ATMHitInterval={0.21,0.72}, AutoSafeRange={3,14},
        NightVisionStrength={0.2,2},
        UITransparency={0,0.75},
        VehicleAimFOV={20,600},VehicleSilentFOV={20,600},
    }
    App.Config = table.clone(defaults)
    function App:OnCleanup(fn) table.insert(self.Cleanup, fn) end
    function App:Connect(signal, fn)
        local connection = signal:Connect(fn)
        self:OnCleanup(function() connection:Disconnect() end)
        return connection
    end
    function App:Error(scope, reason)
        local text = scope .. ": " .. tostring(reason)
        if self.Errors[scope] ~= text then warn("[Laoba] " .. text) end
        self.Errors[scope] = text
        self.Status.Message = text
    end
    makeReliability(App,runState)
    makeLootRules(App)
    function App:Unload()
        if not self.Alive then return end
        if env.LaobaWanted==self then
            env.LaobaReloadSnapshot={Config=table.clone(self.Config),
                SilentStats=self.SilentStats and table.clone(self.SilentStats),
                Minimized=self.UIWindow and self.UIWindow.Minimized,ATMMemory=self.ATMMemory,JobId=self.JobId,
                RequestState=self.RequestState,RecoveryState=self.RecoveryState}
        end
        self.Alive = false
        self.Config.ATMFarmEnabled = false
        self.Config.PickupEnabled = false
        self.Config.AutoSafeEnabled = false
        self.Config.FlightEnabled = false
        for i=#self.Cleanup,1,-1 do pcall(self.Cleanup[i]) end
        table.clear(self.Cleanup)
        table.clear(self.Entities)
        table.clear(self.Loot)
        if env.LaobaWanted == self then env.LaobaWanted = nil end
    end
    function App:GetSilentProbability()
        local count=0
        for _,part in {"Head","Torso","Feet"} do
            if self.Config.SilentParts[part] then count+=1 end
        end
        return count==2 and self.Config.SilentPartWeight or self.Config.SilentChance
    end
    function App:Set(key: string, value: any)
        if key=="SilentProbability" then
            if type(value)~="number" or value~=value or math.abs(value)==math.huge then return false end
            value=math.clamp(value,0,100)
            local count=0
            for _,part in {"Head","Torso","Feet"} do
                if self.Config.SilentParts[part] then count+=1 end
            end
            -- Keep the legacy fields as independent memories for the two slider modes.
            self.Config[count==2 and "SilentPartWeight" or "SilentChance"]=value
            return true
        end
        local default = defaults[key]
        if default == nil then return false end
        if key=="SilentParts" then
            if type(value)~="table" then return false end
            local clean,count={},0
            for _,part in {"Head","Torso","Feet"} do
                if value[part]==true then clean[part]=true;count+=1 end
            end
            if count<1 or count>2 then return false end
            self.Config.SilentParts=clean
            return true
        end
        if typeof(default) == "Color3" then
            if typeof(value) ~= "Color3" then return false end
        elseif type(default) ~= type(value) then return false end
        if type(value)=="number" then
            if value~=value or math.abs(value)==math.huge then return false end
            local range=bounds[key]
            if range then value=math.clamp(value,range[1],range[2]) end
        end
        local choices={AimMode={Hold=true,Toggle=true},AimPart={Head=true,Torso=true},SilentPart={Head=true,Torso=true,Feet=true},MobileAimMode={["长按开镜"]=true,["开火触发"]=true}}
        choices.VehicleCircleMode={["原生准星"]=true,["固定中心"]=true}
        if choices[key] and not choices[key][tostring(value)] then return false end
        if key=="AimKey" and value~="MouseButton1" and value~="MouseButton2" then
            local valid,code=pcall(function() return Enum.KeyCode[value] end)
            if not valid or not code or value=="RightShift" or value=="Unknown" then return false end
        end
        if key=="FlightEnabled" and self.SetFlightEnabled then return self:SetFlightEnabled(value) end
        if key=="ATMFarmEnabled" and value and self.StopFlight then self:StopFlight("已切换到 ATM 移动") end
        self.Config[key]=value
        if key=="UITransparency" and self.UpdateUITransparency then self:UpdateUITransparency() end
        if (key=="NightVision" or key=="NightVisionStrength") and self.UpdateNightVision then self:UpdateNightVision() end
        if key=="ATMFarmEnabled" and value and self.CancelWaypointTravel then self:CancelWaypointTravel() end
        if key=="AutoSafeEnabled" and not value and self.CancelSafeSequence then self:CancelSafeSequence() end
        if key=="AimEnabled" and value then self.Config.SilentEnabled=false end
        if key=="SilentEnabled" and value then self.Config.AimEnabled=false end
        if self.Config.ATMMinDelay>self.Config.ATMMaxDelay then
            if key=="ATMMinDelay" then self.Config.ATMMaxDelay=value else self.Config.ATMMinDelay=value end
        end
        return true
    end
    if carriedConfig then
        for key,value in carriedConfig do App:Set(key,value) end
        if not carriedConfig.SilentParts then App:Set("SilentParts",{[carriedConfig.SilentPart or "Head"]=true}) end
    end
    App.Config.FlightEnabled=false
    local configPath="LaobaWanted/settings.json"
    function App:SaveConfig()
        local ok,err=pcall(function()
            local values={}
            for k,v in self.Config do
                values[k]=typeof(v)=="Color3" and {R=v.R,G=v.G,B=v.B} or v
            end
            -- Loading a preset never starts movement or shooting automation.
            values.ATMFarmEnabled=false
            values.PickupEnabled=false
            values.AutoSafeEnabled=false
            values.FlightEnabled=false
            values.AimEnabled=false
            values.SilentEnabled=false
            writefile(configPath,Http:JSONEncode({Version=1,Values=values}))
        end)
        if ok then self.Status.Message="配置已保存。" else self:Error("保存配置",err) end
        return ok
    end
    function App:LoadConfig()
        local ok,err=pcall(function()
            if not isfile(configPath) then error("尚无已保存配置。") end
            local saved=Http:JSONDecode(readfile(configPath))
            assert(saved.Version==1 and type(saved.Values)=="table","配置格式不匹配")
            for k,v in saved.Values do
                if typeof(defaults[k])=="Color3" and type(v)=="table" then
                    if type(v.R)=="number" and type(v.G)=="number" and type(v.B)=="number" then
                        v=Color3.new(math.clamp(v.R,0,1),math.clamp(v.G,0,1),math.clamp(v.B,0,1))
                    end
                end
                if k~="ATMFarmEnabled" and k~="PickupEnabled" and k~="AimEnabled" and k~="SilentEnabled" and k~="AutoSafeEnabled" and k~="FlightEnabled" then self:Set(k,v) end
            end
            if not saved.Values.SilentParts then self:Set("SilentParts",{[saved.Values.SilentPart or "Head"]=true}) end
        end)
        if ok then self.Status.Message="配置已加载。" else self:Error("加载配置",err) end
        return ok
    end
    function App:ResetConfig()
        if self.StopFlight then self:StopFlight("已恢复默认设置") end
        for k,v in defaults do self.Config[k]=type(v)=="table" and table.clone(v) or v end
        if self.CancelWaypointTravel then self:CancelWaypointTravel() end
        if self.CancelSafeSequence then self:CancelSafeSequence() end
        if self.UpdateNightVision then self:UpdateNightVision() end
        if self.UpdateUITransparency then self:UpdateUITransparency() end
        self.Status.Message="已恢复默认配置。"
    end
    assert(game.PlaceId==14438406081,"当前游戏与 Wanted 适配不匹配")
    local runtimeRequire: any = require
    local load=runtimeRequire(assert(game:GetService("ReplicatedStorage"):FindFirstChild("Devv"))).load
    App.Game={}
    for _,name in {"ClientPlayers","ClientParties","ClientGizmos","ClientMarkers","MapMarkers","Tagger","State","TimeUtil","ClientTools","InputHandler","InputButtonsScreen","Objects","UnitUtil","ProjectileUtil","VehicleConstants"} do
        App.Game[name]=load(name)
    end
    pcall(function() App.Game.RarityColors=load("ClientEffects").Rarities.RARITY_COLORS end)
    function App:LocalObject() return self.Game.ClientPlayers.Get() end
    function App:LocalRoot()
        local character=LP.Character
        return character and character.PrimaryPart
    end
    local playerConnections={}
    local function buildCharacter(entity,character)
        entity.MotionPosition=nil;entity.MotionAt=nil;entity.EstimatedVelocity=nil
        entity.Character=character
        entity.Root=character and (character.PrimaryPart or character:FindFirstChild("HumanoidRootPart"))
        entity.Humanoid=character and character:FindFirstChildOfClass("Humanoid")
        entity.Head=character and character:FindFirstChild("Head")
        entity.Parts={}
        if character then
            for _,part in character:GetChildren() do
                if part:IsA("BasePart") then entity.Parts[part.Name]=part end
            end
        end
    end
    local function addPlayer(player)
        if player==LP or App.Entities[player] then return end
        local entity={Player=player,Name=player.DisplayName,Friendly=false,Held="空手",Parts={}}
        App.Entities[player]=entity
        buildCharacter(entity,player.Character)
        playerConnections[player]=player.CharacterAdded:Connect(function(character) buildCharacter(entity,character) end)
    end
    for _,player in Players:GetPlayers() do addPlayer(player) end
    App:Connect(Players.PlayerAdded,addPlayer)
    App:Connect(Players.PlayerRemoving,function(player)
        if playerConnections[player] then playerConnections[player]:Disconnect();playerConnections[player]=nil end
        App.Entities[player]=nil
    end)
    App:OnCleanup(function() for _,c in playerConnections do c:Disconnect() end end)
    local function validTeam(team) return team~=nil and team~="" and team~="none" and team~="neutral" end
    local identityLabels={police="警察",syndicate="辛迪加",none="无阵营",neutral="无阵营"}
    function App.FormatPlayerIdentity(team,stars)
        local identity=type(team)=="string" and team~="" and (identityLabels[team] or team) or "身份未知"
        if type(stars)=="number" and stars==stars and stars>0 and stars<math.huge then
            identity..=" · 通缉 "..tostring(math.floor(stars)).." 星"
        end
        return identity
    end
    local function updateEntities()
        local party=App.Game.ClientParties.GetData()
        local members={}
        for _,id in (party and party.members or {}) do members[id]=true end
        local myTeam=LP:GetAttribute("currentTeam")
        for player,entity in App.Entities do
            local character=player.Character
            if entity.Character~=character or (character and (not entity.Root or not entity.Root.Parent or not entity.Head)) then
                buildCharacter(entity,character)
            end
            local team=player:GetAttribute("currentTeam")
            entity.Identity=App.FormatPlayerIdentity(team,player:GetAttribute("stars"))
            entity.Friendly=members[player.UserId]==true
                or (validTeam(myTeam) and validTeam(team) and team==myTeam)
                or (not LP.Neutral and not player.Neutral and LP.Team~=nil and LP.Team==player.Team)
            local cp=App.Game.ClientPlayers.GetByPlayerId(player.UserId)
            local tool=cp and cp:GetEquippedTool()
            entity.Held=tool and (tool.displayName or tool.name) or "空手"
            if entity.Root and entity.Root.Parent then
                local now=os.clock()
                local position=entity.Root.Position
                if entity.MotionPosition and entity.MotionAt and now-entity.MotionAt>0.05 then
                    local velocity=(position-entity.MotionPosition)/(now-entity.MotionAt)
                    if velocity.Magnitude<250 then
                        local old=entity.EstimatedVelocity
                        if not old or velocity.Magnitude<0.5 or velocity:Dot(old)<0 then entity.EstimatedVelocity=velocity
                        else entity.EstimatedVelocity=old:Lerp(velocity,1-math.exp(-(now-entity.MotionAt)/0.08)) end
                    else entity.EstimatedVelocity=nil end
                end
                entity.MotionPosition=position;entity.MotionAt=now
            end
        end
    end
    local pending={}
    local function classify(g)
        local kind=g.gizmoType or g.ClassName or g.name
        if kind=="ATM" then return "ATM" end
        if kind=="WorldSafe" or kind=="GasStationSafe" or kind=="QuestSafe" then return "Safe" end
        if App:CashKind(g) and type(g.CanCollect)=="function" and type(g.AttemptCollect)=="function" then return "Cash" end
        if App:ValuableInfo(g) then return "Valuable" end
        return nil
    end
    local atmFile="LaobaWanted/atms-"..tostring(game.PlaceVersion)..".json"
    local atmDirty=false
    local nextATMSave=0
    local function atmStatus(g)
        local s=g and g.gizmoState
        if type(s)~="table" then return "unknown" end
        if s.broken==true or g.broken==true or s.robbed==true or g.robbed==true or s.isDestroyed==true
            or (type(s.cashLeft)=="number" and s.cashLeft<=0)
            or (type(s.health)=="number" and s.health<=0)
            or (type(s.resetTime)=="number" and s.resetTime>0) then return "depleted" end
        if s.broken==false and type(s.cashLeft)=="number" and s.cashLeft>0 then return "ready" end
        return "unknown"
    end
    App.GetATMStatus=atmStatus
    local function atmMemoryKey(position)
        return string.format("p:%d:%d:%d",math.round(position.X),math.round(position.Y),math.round(position.Z))
    end
    local function observeATM(entry,g)
        local state=atmStatus(g)
        if state=="unknown" then return state end
        entry.Depleted=state=="depleted"
        entry.Available=not entry.Depleted
        entry.LastState=os.clock()
        entry.Gizmo=g
        local record=App.ATMMemory[entry.Id]
        if not record then record={} end
        record.Depleted=entry.Depleted;record.At=entry.LastState
        App.ATMMemory[entry.Id]=record
        App.ATMMemory[atmMemoryKey(entry.Position)]=record
        return state
    end
    App.ObserveATM=observeATM
    local function rememberATM(id,position,gizmo)
        if not id or typeof(position)~="Vector3" then return end
        local entry=App.ATMs[id]
        if not entry then
            for oldId,oldEntry in App.ATMs do
                if (oldEntry.Position-position).Magnitude<4 then
                    entry=oldEntry
                    App.ATMs[oldId]=nil
                    break
                end
            end
        end
        if not entry then entry={Id=id,NextTry=0};atmDirty=true end
        entry.Id=id
        entry.Position=position
        local remembered=App.ATMMemory[id] or App.ATMMemory[atmMemoryKey(position)]
        if remembered and remembered.Depleted then entry.Depleted=true;entry.Available=false end
        if gizmo then entry.Gizmo=gizmo;entry.ExactPosition=true end
        App.ATMs[id]=entry
        if gizmo then observeATM(entry,gizmo) end
    end
    pcall(function()
        if not isfile(atmFile) then return end
        local cached=Http:JSONDecode(readfile(atmFile))
        for _,v in cached do
            if type(v.Id)=="string" and type(v.X)=="number" and type(v.Y)=="number" and type(v.Z)=="number" then
                rememberATM(v.Id,Vector3.new(v.X,v.Y,v.Z))
                App.ATMs[v.Id].ExactPosition=v.Exact==true
            end
        end
    end)
    local function addLoot(model)
        if App.Loot[model] then return end
        local id=model:GetAttribute("objectId")
        local g=id and App.Game.ClientGizmos.Get(id)
        if not g then pending[model]=pending[model] or os.clock()+5;return end
        local kind=classify(g)
        local part=model:IsA("Model") and model.PrimaryPart or model:IsA("BasePart") and model
        if not kind then pending[model]=nil;return end
        if not part then pending[model]=pending[model] or os.clock()+30;return end
        App.Loot[model]={Instance=model,Part=part,Kind=kind,Gizmo=g,Available=true}
        pending[model]=nil
        if kind=="ATM" then rememberATM(g.objectId,g.position or g.cframe.Position,g) end
    end
    for _,model in Collection:GetTagged("Gizmo") do addLoot(model) end
    App:Connect(Collection:GetInstanceAddedSignal("Gizmo"),addLoot)
    App:Connect(Collection:GetInstanceRemovedSignal("Gizmo"),function(model) App.Loot[model]=nil;pending[model]=nil end)
    function App:RefreshATMs()
        for _,g in self.Game.Tagger.GetCollection("ATMs") or {} do
            rememberATM(g.objectId,g.position or g.cframe.Position,g)
        end
        for key,marker in self.Game.ClientMarkers.GetMarkers() do
            if marker.keyName=="ATM" or marker.displayName=="ATM" then
                local id=string.match(key,"^ATM_(.+)$")
                if id and typeof(marker.position)=="Vector3" then
                    local entry=self.ATMs[id]
                    if not entry or not entry.ExactPosition then rememberATM(id,marker.position-Vector3.new(0,6,0)) end
                end
            end
        end
    end
    local nextLootScan=0
    local function updateLoot()
        local now=os.clock()
        if now>=nextLootScan then
            nextLootScan=now+3
            for _,model in Collection:GetTagged("Gizmo") do if not App.Loot[model] then addLoot(model) end end
        end
        for model,deadline in pending do
            if not model.Parent or now>deadline then pending[model]=nil else addLoot(model) end
        end
        for model,entry in App.Loot do
            local g=entry.Gizmo
            if not model.Parent or not entry.Part.Parent then App.Loot[model]=nil
            else
                local state=g.gizmoState or {}
                entry.Available=not (state.broken or state.robbed or state.isDestroyed or g.isCollected)
                    and not (type(state.cashLeft)=="number" and state.cashLeft<=0)
                if entry.Kind=="Cash" then
                    entry.Available=App:CashAvailable(g)
                    entry.Amount=App:CashAmount(g)
                    entry.Label=App:CashKind(g)=="MainCashPile" and "金库现金堆" or App:CashKind(g)=="CashPallet" and "现金堆" or "现金"
                end
                if entry.Kind=="Valuable" then
                    local info=App:ValuableInfo(g)
                    entry.Available=info~=nil and App:ValuableAvailable(g,LP.UserId)
                    if info then
                        entry.Label=info.Label;entry.Rarity=info.Rarity;entry.RarityLabel=info.RarityLabel
                        entry.Color=info.Color;entry.SellValue=info.SellValue
                    end
                end
                if entry.Kind=="ATM" then
                    entry.Available=atmStatus(g)=="ready"
                    local atm=App.ATMs[g.objectId]
                    if atm then
                        observeATM(atm,g)
                    end
                end
            end
        end
        App:RefreshATMs()
        if atmDirty and now>=nextATMSave then
            nextATMSave=now+10
            local saved={}
            for id,v in App.ATMs do table.insert(saved,{Id=id,X=v.Position.X,Y=v.Position.Y,Z=v.Position.Z,Exact=v.ExactPosition==true}) end
            local ok=pcall(writefile,atmFile,Http:JSONEncode(saved))
            if ok then atmDirty=false end
        end
    end
    local function collectCash(force)
        if App.CollectCash then App:CollectCash(force) end
    end
    function App:Wait(seconds,predicate)
        local untilTime=os.clock()+seconds
        repeat
            if not self.Alive or (predicate and not predicate()) then return false end
            task.wait(math.min(0.1,math.max(0.01,untilTime-os.clock())))
        until os.clock()>=untilTime
        return true
    end
    local lastTeleport=-math.huge
    local rng=Random.new()
    local scanPoints={}
    local scanned={}
    -- Cover the map-marker bounds at a spacing below the 400-stud replication radius.
    local minX,maxX,minZ,maxZ=math.huge,-math.huge,math.huge,-math.huge
    for _,marker in App.Game.MapMarkers do
        local p=type(marker)=="table" and marker.position
        if typeof(p)=="Vector3" and p.Y>-100 and p.Y<500 then
            minX=math.min(minX,p.X);maxX=math.max(maxX,p.X)
            minZ=math.min(minZ,p.Z);maxZ=math.max(maxZ,p.Z)
        end
    end
    if minX<maxX then
        for x=math.floor(minX/500)*500,math.ceil(maxX/500)*500,500 do
            for z=math.floor(minZ/500)*500,math.ceil(maxZ/500)*500,500 do
                table.insert(scanPoints,Vector3.new(x,80,z))
            end
        end
    end
    function App:ResetDiscovery()
        table.clear(scanned)
        self.Status.ATM="分区发现已重置；启用农场后继续。"
    end
    App:OnCleanup(function() App.Status.ATM="已停止。" end)
    local function farmOn() return App.Alive and App.Config.ATMFarmEnabled end
    local function getLiveATM(entry)
        local g=App.Game.ClientGizmos.Get(entry.Id)
        if not g then
            for _,candidate in App.Game.Tagger.GetCollection("ATMs") or {} do
                if candidate.position and (candidate.position-entry.Position).Magnitude<12 then g=candidate;break end
            end
        end
        if g and g.model and g.model.Parent and g.model.PrimaryPart then observeATM(entry,g);return g end
        return nil
    end
    local function available(g)
        return atmStatus(g)=="ready"
    end
    function App:IsATMEligible(entry,now)
        if entry.Depleted or entry.Available==false or now<(entry.NextTry or 0) then return false end
        return true
    end
    local function discoverRegion()
        if not App.Config.ATMDiscover then return false end
        local root=App:LocalRoot()
        local character=LP.Character
        if not root then return false end
        local index,best=nil,math.huge
        for i,p in scanPoints do
            if not scanned[i] then
                local d=(p-root.Position).Magnitude
                if d<best then index,best=i,d end
            end
        end
        if not index then App.Status.ATM="分区采样已完成，等待刷新；未宣称所有 ATM 均已覆盖。";return false end
        local point=scanPoints[index]
        App.Status.ATM=string.format("分区发现 %d/%d，等待地图加载。",index,#scanPoints)
        pcall(function() LP:RequestStreamAroundAsync(point,2) end)
        if not farmOn() or LP.Character~=character then return true end
        local groundParams=RaycastParams.new()
        groundParams.FilterType=Enum.RaycastFilterType.Exclude
        groundParams.FilterDescendantsInstances={LP.Character}
        groundParams.RespectCanCollide=true
        local ground=workspace:Raycast(Vector3.new(point.X,350,point.Z),Vector3.new(0,-550,0),groundParams)
        scanned[index]=true
        if not ground or ground.Material==Enum.Material.Water or ground.Position.Y<0 then return true end
        local waitTime=lastTeleport+rng:NextNumber(App.Config.ATMMinDelay,App.Config.ATMMaxDelay)-os.clock()
        if waitTime>0 and not App:Wait(waitTime,farmOn) then return true end
        root=App:LocalRoot()
        if not root or not farmOn() or LP.Character~=character then return true end
        if not App.TravelTo then App:Wait(0.3,farmOn);return true end
        lastTeleport=os.clock()
        local arrived,reason=App:TravelTo(CFrame.new(ground.Position+Vector3.new(0,3,0))*root.CFrame.Rotation,farmOn)
        if not arrived then App.Status.ATM=tostring(reason);return true end
        lastTeleport=os.clock()
        App.Stats.Teleports+=1
        if not App:Wait(2.5,farmOn) then return true end
        App:RefreshATMs()
        return true
    end
    local function farmStep()
        if not App.TravelTo then App:Wait(0.3,farmOn);return end
        local cooldown=App:RetryRemaining("移动恢复")
        if cooldown>0 then
            App.Status.ATM=string.format("等待移动恢复 · %.1f 秒",cooldown)
            App:Wait(math.min(cooldown,1),farmOn);return
        end
        if App.NavigationBusy or App.MovementStats.Busy then App:Wait(0.25,farmOn);return end
        if LP:GetAttribute("currentTeam")=="police" then
            App.Status.ATM="当前为警察阵营，ATM 掠夺不可用。"
            App.Config.ATMFarmEnabled=false
            return
        end
        local root=App:LocalRoot()
        local cp=App:LocalObject()
        local character=LP.Character
        if not root or not cp or not cp:IsPlayerStanding() then
            App.Status.ATM="等待角色站立与重生。";App:Wait(1,farmOn);return
        end
        App:RefreshATMs()
        local target,best,count=nil,math.huge,0
        local now=os.clock()
        for _,entry in App.ATMs do
            count+=1
            local g=getLiveATM(entry)
            if g and not available(g) then entry.NextTry=math.max(entry.NextTry,now+30) end
            if App:IsATMEligible(entry,now) and (not g or available(g)) then
                local distance=(entry.Position-root.Position).Magnitude
                if distance<best then best=distance;target=entry end
            end
        end
        if not target then
            if discoverRegion() then return end
            App.Status.ATM=string.format("已知 %d 台，等待可用机器或区域复制；全图覆盖未确认。",count)
            App:Wait(2,farmOn);return
        end
        local interval=rng:NextNumber(App.Config.ATMMinDelay,App.Config.ATMMaxDelay)
        local remaining=lastTeleport+interval-os.clock()
        if remaining>0 then
            App.Status.ATM=string.format("等待 %.1f 秒后访问下一台。",remaining)
            if not App:Wait(remaining,farmOn) then return end
        end
        local g=getLiveATM(target)
        if target.Depleted or target.Available==false then return end
        if g and not available(g) then target.NextTry=os.clock()+30;return end
        root=App:LocalRoot()
        if not root or not farmOn() or LP.Character~=character then return end
        -- The original interaction uses Melee; no invented robbery remote is sent.
        local position=target.Position
        local cf=g and g.cframe
        local front=cf and cf.LookVector or (root.Position-position).Unit
        if front~=front then front=Vector3.new(0,0,-1) end
        front=Vector3.new(front.X,0,front.Z)
        if front.Magnitude<0.1 then front=Vector3.new(0,0,-1) else front=front.Unit end
        local stand=position+front*5+Vector3.new(0,2,0)
        local function targetActive()
            if not farmOn() or LP.Character~=character then return false end
            getLiveATM(target)
            return not target.Depleted and target.Available~=false
        end
        lastTeleport=os.clock()
        local arrived,reason=App:TravelTo(CFrame.lookAt(stand,Vector3.new(position.X,stand.Y,position.Z)),targetActive)
        if not arrived then target.NextTry=os.clock()+60;App.Status.ATM=tostring(reason);return end
        lastTeleport=os.clock()
        App.Stats.Teleports+=1
        target.NextTry=os.clock()+20
        App.Status.ATM="正在确认位置与 ATM 状态："..target.Id
        if not App:Wait(0.8,farmOn) then return end
        local current=App:LocalRoot()
        if not current or (current.Position-stand).Magnitude>18 then
            target.NextTry=os.clock()+60
            App.Status.ATM="位置被回滚或角色移动，暂停本轮；未绕过服务端位置校验。"
            return
        end
        local deadline=os.clock()+5
        repeat
            g=getLiveATM(target)
            if g or not App:Wait(0.2,farmOn) then break end
        until os.clock()>=deadline
        if not farmOn() then return end
        if not g then App.Status.ATM="ATM 尚未复制，稍后重试。";return end
        if not available(g) then observeATM(target,g);target.NextTry=os.clock()+45;App.Status.ATM="跳过已损坏、已空或状态未确认的 ATM。";return end
        position=g.cframe.Position
        if (current.Position-position).Magnitude>18 then App.Status.ATM="到达位置不在有效交互范围。";return end
        App.Status.ATM="正在掠夺："..target.Id
        local expires=os.clock()+18
        while farmOn() and LP.Character==character and os.clock()<expires and available(g) do
            cp=App:LocalObject()
            current=App:LocalRoot()
            if not cp or not current or not cp:IsPlayerStanding() or (current.Position-position).Magnitude>20 then break end
            local lastMelee=LP:GetAttribute("lastMelee")
            local waitTime=type(lastMelee)=="number" and math.max(0,lastMelee+App.Config.ATMHitInterval-os.clock()) or 0
            if waitTime>0 and not App:Wait(waitTime,farmOn) then break end
            current,cp=App:AutomationRoot(character)
            if not current or not farmOn() or not available(g) or not cp:IsPlayerStanding()
                or (current.Position-position).Magnitude>20 then break end
            cp:Melee(position)
            if not App:Wait(App.Config.ATMHitInterval,farmOn) then break end
            collectCash(true)
        end
        if atmStatus(g)=="depleted" then
            observeATM(target,g)
            App.Stats.Robbed+=1
            target.NextTry=os.clock()+120
            App.Status.ATM="ATM 已损坏 / 已空，准备下一台。"
            collectCash(true)
        else
            target.NextTry=os.clock()+60
            App.Status.ATM="本次掠夺超时，停止重试并跳过该机器。"
        end
    end
    task.spawn(function()
        while App.Alive do
            if App:CanAttempt("缓存更新") then
                local ok,err=pcall(function() updateEntities();updateLoot() end)
                if ok then App:Recovered("缓存更新") else App:RecordFailure("缓存更新",err) end
            end
            task.wait(0.2)
        end
    end)
    task.spawn(function()
        while App.Alive do
            if App.Config.ATMFarmEnabled and App:CanAttempt("ATM 农场") then
                local ok,err=pcall(farmStep)
                if ok then App:Recovered("ATM 农场")
                else App:RecordFailure("ATM 农场",err,2,16);App.Status.ATM=tostring(err);App:Wait(2,farmOn) end
            else task.wait(0.25) end
        end
    end)
    App.Status.Message="Mzp中心已连接通缉 · 点击悬浮 Z 或 Right Shift 开关菜单。"
    return App
end

end)()
local App = createRuntime(makeReliability, STATE, makeLootRules)
if STATE and STATE.onCleanup then STATE.onCleanup(function() App:Unload() end) end
local ok, reason = xpcall(function()
local Fluent = (function()
-- Fluent 1.1.0, MIT; local source bundle with lifecycle and lightweight UI fixes.
-- Copyright (c) 2023 dawid-scripts. See Fluent-LICENSE.txt.
local nodes, modules, cache = {}, {}, {}
local nodeMethods = {}
function nodeMethods:GetChildren() return table.clone(self._children) end
nodes[""] = setmetatable({Name = "Fluent", _children = {}}, {__index = nodeMethods})
nodes["Icons"] = setmetatable({Name = "Icons", _children = {}}, {__index = nodeMethods})
nodes["Themes"] = setmetatable({Name = "Themes", _children = {}}, {__index = nodeMethods})
nodes["Acrylic"] = setmetatable({Name = "Acrylic", _children = {}}, {__index = nodeMethods})
nodes["Creator"] = setmetatable({Name = "Creator", _children = {}}, {__index = nodeMethods})
nodes["Elements"] = setmetatable({Name = "Elements", _children = {}}, {__index = nodeMethods})
nodes["Packages"] = setmetatable({Name = "Packages", _children = {}}, {__index = nodeMethods})
nodes["Components"] = setmetatable({Name = "Components", _children = {}}, {__index = nodeMethods})
nodes["Themes/Aqua"] = setmetatable({Name = "Aqua", _children = {}}, {__index = nodeMethods})
nodes["Themes/Dark"] = setmetatable({Name = "Dark", _children = {}}, {__index = nodeMethods})
nodes["Themes/Rose"] = setmetatable({Name = "Rose", _children = {}}, {__index = nodeMethods})
nodes["Themes/Light"] = setmetatable({Name = "Light", _children = {}}, {__index = nodeMethods})
nodes["Acrylic/Utils"] = setmetatable({Name = "Utils", _children = {}}, {__index = nodeMethods})
nodes["Themes/Darker"] = setmetatable({Name = "Darker", _children = {}}, {__index = nodeMethods})
nodes["Components/Tab"] = setmetatable({Name = "Tab", _children = {}}, {__index = nodeMethods})
nodes["Elements/Input"] = setmetatable({Name = "Input", _children = {}}, {__index = nodeMethods})
nodes["Elements/Button"] = setmetatable({Name = "Button", _children = {}}, {__index = nodeMethods})
nodes["Elements/Slider"] = setmetatable({Name = "Slider", _children = {}}, {__index = nodeMethods})
nodes["Elements/Toggle"] = setmetatable({Name = "Toggle", _children = {}}, {__index = nodeMethods})
nodes["Themes/Amethyst"] = setmetatable({Name = "Amethyst", _children = {}}, {__index = nodeMethods})
nodes["Themes/Midnight"] = setmetatable({Name = "Midnight", _children = {}}, {__index = nodeMethods})
nodes["Elements/Keybind"] = setmetatable({Name = "Keybind", _children = {}}, {__index = nodeMethods})
nodes["Packages/Flipper"] = setmetatable({Name = "Flipper", _children = {}}, {__index = nodeMethods})
nodes["Components/Assets"] = setmetatable({Name = "Assets", _children = {}}, {__index = nodeMethods})
nodes["Components/Button"] = setmetatable({Name = "Button", _children = {}}, {__index = nodeMethods})
nodes["Components/Dialog"] = setmetatable({Name = "Dialog", _children = {}}, {__index = nodeMethods})
nodes["Components/Window"] = setmetatable({Name = "Window", _children = {}}, {__index = nodeMethods})
nodes["Elements/Dropdown"] = setmetatable({Name = "Dropdown", _children = {}}, {__index = nodeMethods})
nodes["Components/Element"] = setmetatable({Name = "Element", _children = {}}, {__index = nodeMethods})
nodes["Components/Section"] = setmetatable({Name = "Section", _children = {}}, {__index = nodeMethods})
nodes["Components/Textbox"] = setmetatable({Name = "Textbox", _children = {}}, {__index = nodeMethods})
nodes["Elements/Paragraph"] = setmetatable({Name = "Paragraph", _children = {}}, {__index = nodeMethods})
nodes["Acrylic/AcrylicBlur"] = setmetatable({Name = "AcrylicBlur", _children = {}}, {__index = nodeMethods})
nodes["Components/TitleBar"] = setmetatable({Name = "TitleBar", _children = {}}, {__index = nodeMethods})
nodes["Acrylic/AcrylicPaint"] = setmetatable({Name = "AcrylicPaint", _children = {}}, {__index = nodeMethods})
nodes["Elements/Colorpicker"] = setmetatable({Name = "Colorpicker", _children = {}}, {__index = nodeMethods})
nodes["Acrylic/CreateAcrylic"] = setmetatable({Name = "CreateAcrylic", _children = {}}, {__index = nodeMethods})
nodes["Components/Notification"] = setmetatable({Name = "Notification", _children = {}}, {__index = nodeMethods})
nodes["Components/TouchGesture"] = setmetatable({Name = "TouchGesture", _children = {}}, {__index = nodeMethods})
nodes["Packages/Flipper/Linear"] = setmetatable({Name = "Linear", _children = {}}, {__index = nodeMethods})
nodes["Packages/Flipper/Signal"] = setmetatable({Name = "Signal", _children = {}}, {__index = nodeMethods})
nodes["Packages/Flipper/Spring"] = setmetatable({Name = "Spring", _children = {}}, {__index = nodeMethods})
nodes["Packages/Flipper/Instant"] = setmetatable({Name = "Instant", _children = {}}, {__index = nodeMethods})
nodes["Packages/Flipper/isMotor"] = setmetatable({Name = "isMotor", _children = {}}, {__index = nodeMethods})
nodes["Packages/Flipper/BaseMotor"] = setmetatable({Name = "BaseMotor", _children = {}}, {__index = nodeMethods})
nodes["Packages/Flipper/GroupMotor"] = setmetatable({Name = "GroupMotor", _children = {}}, {__index = nodeMethods})
nodes["Packages/Flipper/SingleMotor"] = setmetatable({Name = "SingleMotor", _children = {}}, {__index = nodeMethods})
nodes["Acrylic"].Parent = nodes[""]
nodes[""]["Acrylic"] = nodes["Acrylic"]
table.insert(nodes[""]._children, nodes["Acrylic"])
nodes["Acrylic/AcrylicBlur"].Parent = nodes["Acrylic"]
nodes["Acrylic"]["AcrylicBlur"] = nodes["Acrylic/AcrylicBlur"]
table.insert(nodes["Acrylic"]._children, nodes["Acrylic/AcrylicBlur"])
nodes["Acrylic/AcrylicPaint"].Parent = nodes["Acrylic"]
nodes["Acrylic"]["AcrylicPaint"] = nodes["Acrylic/AcrylicPaint"]
table.insert(nodes["Acrylic"]._children, nodes["Acrylic/AcrylicPaint"])
nodes["Acrylic/CreateAcrylic"].Parent = nodes["Acrylic"]
nodes["Acrylic"]["CreateAcrylic"] = nodes["Acrylic/CreateAcrylic"]
table.insert(nodes["Acrylic"]._children, nodes["Acrylic/CreateAcrylic"])
nodes["Acrylic/Utils"].Parent = nodes["Acrylic"]
nodes["Acrylic"]["Utils"] = nodes["Acrylic/Utils"]
table.insert(nodes["Acrylic"]._children, nodes["Acrylic/Utils"])
nodes["Components"].Parent = nodes[""]
nodes[""]["Components"] = nodes["Components"]
table.insert(nodes[""]._children, nodes["Components"])
nodes["Components/Assets"].Parent = nodes["Components"]
nodes["Components"]["Assets"] = nodes["Components/Assets"]
table.insert(nodes["Components"]._children, nodes["Components/Assets"])
nodes["Components/Button"].Parent = nodes["Components"]
nodes["Components"]["Button"] = nodes["Components/Button"]
table.insert(nodes["Components"]._children, nodes["Components/Button"])
nodes["Components/Dialog"].Parent = nodes["Components"]
nodes["Components"]["Dialog"] = nodes["Components/Dialog"]
table.insert(nodes["Components"]._children, nodes["Components/Dialog"])
nodes["Components/Element"].Parent = nodes["Components"]
nodes["Components"]["Element"] = nodes["Components/Element"]
table.insert(nodes["Components"]._children, nodes["Components/Element"])
nodes["Components/Notification"].Parent = nodes["Components"]
nodes["Components"]["Notification"] = nodes["Components/Notification"]
table.insert(nodes["Components"]._children, nodes["Components/Notification"])
nodes["Components/Section"].Parent = nodes["Components"]
nodes["Components"]["Section"] = nodes["Components/Section"]
table.insert(nodes["Components"]._children, nodes["Components/Section"])
nodes["Components/Tab"].Parent = nodes["Components"]
nodes["Components"]["Tab"] = nodes["Components/Tab"]
table.insert(nodes["Components"]._children, nodes["Components/Tab"])
nodes["Components/Textbox"].Parent = nodes["Components"]
nodes["Components"]["Textbox"] = nodes["Components/Textbox"]
table.insert(nodes["Components"]._children, nodes["Components/Textbox"])
nodes["Components/TitleBar"].Parent = nodes["Components"]
nodes["Components"]["TitleBar"] = nodes["Components/TitleBar"]
table.insert(nodes["Components"]._children, nodes["Components/TitleBar"])
nodes["Components/TouchGesture"].Parent = nodes["Components"]
nodes["Components"]["TouchGesture"] = nodes["Components/TouchGesture"]
table.insert(nodes["Components"]._children, nodes["Components/TouchGesture"])
nodes["Components/Window"].Parent = nodes["Components"]
nodes["Components"]["Window"] = nodes["Components/Window"]
table.insert(nodes["Components"]._children, nodes["Components/Window"])
nodes["Creator"].Parent = nodes[""]
nodes[""]["Creator"] = nodes["Creator"]
table.insert(nodes[""]._children, nodes["Creator"])
nodes["Elements"].Parent = nodes[""]
nodes[""]["Elements"] = nodes["Elements"]
table.insert(nodes[""]._children, nodes["Elements"])
nodes["Elements/Button"].Parent = nodes["Elements"]
nodes["Elements"]["Button"] = nodes["Elements/Button"]
table.insert(nodes["Elements"]._children, nodes["Elements/Button"])
nodes["Elements/Colorpicker"].Parent = nodes["Elements"]
nodes["Elements"]["Colorpicker"] = nodes["Elements/Colorpicker"]
table.insert(nodes["Elements"]._children, nodes["Elements/Colorpicker"])
nodes["Elements/Dropdown"].Parent = nodes["Elements"]
nodes["Elements"]["Dropdown"] = nodes["Elements/Dropdown"]
table.insert(nodes["Elements"]._children, nodes["Elements/Dropdown"])
nodes["Elements/Input"].Parent = nodes["Elements"]
nodes["Elements"]["Input"] = nodes["Elements/Input"]
table.insert(nodes["Elements"]._children, nodes["Elements/Input"])
nodes["Elements/Keybind"].Parent = nodes["Elements"]
nodes["Elements"]["Keybind"] = nodes["Elements/Keybind"]
table.insert(nodes["Elements"]._children, nodes["Elements/Keybind"])
nodes["Elements/Paragraph"].Parent = nodes["Elements"]
nodes["Elements"]["Paragraph"] = nodes["Elements/Paragraph"]
table.insert(nodes["Elements"]._children, nodes["Elements/Paragraph"])
nodes["Elements/Slider"].Parent = nodes["Elements"]
nodes["Elements"]["Slider"] = nodes["Elements/Slider"]
table.insert(nodes["Elements"]._children, nodes["Elements/Slider"])
nodes["Elements/Toggle"].Parent = nodes["Elements"]
nodes["Elements"]["Toggle"] = nodes["Elements/Toggle"]
table.insert(nodes["Elements"]._children, nodes["Elements/Toggle"])
nodes["Icons"].Parent = nodes[""]
nodes[""]["Icons"] = nodes["Icons"]
table.insert(nodes[""]._children, nodes["Icons"])
nodes["Packages"].Parent = nodes[""]
nodes[""]["Packages"] = nodes["Packages"]
table.insert(nodes[""]._children, nodes["Packages"])
nodes["Packages/Flipper"].Parent = nodes["Packages"]
nodes["Packages"]["Flipper"] = nodes["Packages/Flipper"]
table.insert(nodes["Packages"]._children, nodes["Packages/Flipper"])
nodes["Packages/Flipper/BaseMotor"].Parent = nodes["Packages/Flipper"]
nodes["Packages/Flipper"]["BaseMotor"] = nodes["Packages/Flipper/BaseMotor"]
table.insert(nodes["Packages/Flipper"]._children, nodes["Packages/Flipper/BaseMotor"])
nodes["Packages/Flipper/GroupMotor"].Parent = nodes["Packages/Flipper"]
nodes["Packages/Flipper"]["GroupMotor"] = nodes["Packages/Flipper/GroupMotor"]
table.insert(nodes["Packages/Flipper"]._children, nodes["Packages/Flipper/GroupMotor"])
nodes["Packages/Flipper/Instant"].Parent = nodes["Packages/Flipper"]
nodes["Packages/Flipper"]["Instant"] = nodes["Packages/Flipper/Instant"]
table.insert(nodes["Packages/Flipper"]._children, nodes["Packages/Flipper/Instant"])
nodes["Packages/Flipper/Linear"].Parent = nodes["Packages/Flipper"]
nodes["Packages/Flipper"]["Linear"] = nodes["Packages/Flipper/Linear"]
table.insert(nodes["Packages/Flipper"]._children, nodes["Packages/Flipper/Linear"])
nodes["Packages/Flipper/Signal"].Parent = nodes["Packages/Flipper"]
nodes["Packages/Flipper"]["Signal"] = nodes["Packages/Flipper/Signal"]
table.insert(nodes["Packages/Flipper"]._children, nodes["Packages/Flipper/Signal"])
nodes["Packages/Flipper/SingleMotor"].Parent = nodes["Packages/Flipper"]
nodes["Packages/Flipper"]["SingleMotor"] = nodes["Packages/Flipper/SingleMotor"]
table.insert(nodes["Packages/Flipper"]._children, nodes["Packages/Flipper/SingleMotor"])
nodes["Packages/Flipper/Spring"].Parent = nodes["Packages/Flipper"]
nodes["Packages/Flipper"]["Spring"] = nodes["Packages/Flipper/Spring"]
table.insert(nodes["Packages/Flipper"]._children, nodes["Packages/Flipper/Spring"])
nodes["Packages/Flipper/isMotor"].Parent = nodes["Packages/Flipper"]
nodes["Packages/Flipper"]["isMotor"] = nodes["Packages/Flipper/isMotor"]
table.insert(nodes["Packages/Flipper"]._children, nodes["Packages/Flipper/isMotor"])
nodes["Themes"].Parent = nodes[""]
nodes[""]["Themes"] = nodes["Themes"]
table.insert(nodes[""]._children, nodes["Themes"])
nodes["Themes/Amethyst"].Parent = nodes["Themes"]
nodes["Themes"]["Amethyst"] = nodes["Themes/Amethyst"]
table.insert(nodes["Themes"]._children, nodes["Themes/Amethyst"])
nodes["Themes/Aqua"].Parent = nodes["Themes"]
nodes["Themes"]["Aqua"] = nodes["Themes/Aqua"]
table.insert(nodes["Themes"]._children, nodes["Themes/Aqua"])
nodes["Themes/Dark"].Parent = nodes["Themes"]
nodes["Themes"]["Dark"] = nodes["Themes/Dark"]
table.insert(nodes["Themes"]._children, nodes["Themes/Dark"])
nodes["Themes/Darker"].Parent = nodes["Themes"]
nodes["Themes"]["Darker"] = nodes["Themes/Darker"]
table.insert(nodes["Themes"]._children, nodes["Themes/Darker"])
nodes["Themes/Light"].Parent = nodes["Themes"]
nodes["Themes"]["Light"] = nodes["Themes/Light"]
table.insert(nodes["Themes"]._children, nodes["Themes/Light"])
nodes["Themes/Midnight"].Parent = nodes["Themes"]
nodes["Themes"]["Midnight"] = nodes["Themes/Midnight"]
table.insert(nodes["Themes"]._children, nodes["Themes/Midnight"])
nodes["Themes/Rose"].Parent = nodes["Themes"]
nodes["Themes"]["Rose"] = nodes["Themes/Rose"]
table.insert(nodes["Themes"]._children, nodes["Themes/Rose"])
modules[nodes["Acrylic/AcrylicBlur"]] = function(script, require)
local Creator = require(script.Parent.Parent.Creator)
local createAcrylic = require(script.Parent.CreateAcrylic)
local viewportPointToWorld, getOffset = unpack(require(script.Parent.Utils))

local function createAcrylicBlur(distance)
	local cleanups: any = {}

	distance = distance or 0.001
	local positions: any = {
		topLeft = Vector2.new(),
		topRight = Vector2.new(),
		bottomRight = Vector2.new(),
	}
	local model = createAcrylic()
	model.Parent = workspace

	local function updatePositions(size, position)
		positions.topLeft = position
		positions.topRight = position + Vector2.new(size.X, 0)
		positions.bottomRight = position + size
	end

	local function render()
		local res = game:GetService("Workspace").CurrentCamera
		if res then
			res = res.CFrame
		end
		local cond = res
		if not cond then
			cond = CFrame.new()
		end

		local camera = cond
		local topLeft = positions.topLeft
		local topRight = positions.topRight
		local bottomRight = positions.bottomRight

		local topLeft3D = viewportPointToWorld(topLeft, distance)
		local topRight3D = viewportPointToWorld(topRight, distance)
		local bottomRight3D = viewportPointToWorld(bottomRight, distance)

		local width = (topRight3D - topLeft3D).Magnitude
		local height = (topRight3D - bottomRight3D).Magnitude

		model.CFrame =
			CFrame.fromMatrix((topLeft3D + bottomRight3D) / 2, camera.XVector, camera.YVector, camera.ZVector)
		model.Mesh.Scale = Vector3.new(width, height, 0)
	end

	local function onChange(rbx)
		local offset = getOffset()
		local size = rbx.AbsoluteSize - Vector2.new(offset, offset)
		local position = rbx.AbsolutePosition + Vector2.new(offset / 2, offset / 2)

		updatePositions(size, position)
		task.spawn(render)
	end

	local function renderOnChange()
		local camera = game:GetService("Workspace").CurrentCamera
		if not camera then
			return
		end

		table.insert(cleanups, camera:GetPropertyChangedSignal("CFrame"):Connect(render))
		table.insert(cleanups, camera:GetPropertyChangedSignal("ViewportSize"):Connect(render))
		table.insert(cleanups, camera:GetPropertyChangedSignal("FieldOfView"):Connect(render))
		task.spawn(render)
	end

	model.Destroying:Connect(function()
		for _, item in cleanups do
			pcall(function()
				item:Disconnect()
			end)
		end
	end)

	renderOnChange()

	return onChange, model
end

return function(distance)
	local Blur: any = {}
	local onChange, model = createAcrylicBlur(distance)

	local comp = Creator.New("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
	})

	Creator.AddSignal(comp:GetPropertyChangedSignal("AbsolutePosition"), function()
		onChange(comp)
	end)

	Creator.AddSignal(comp:GetPropertyChangedSignal("AbsoluteSize"), function()
		onChange(comp)
	end)

	Blur.AddParent = function(Parent)
		Creator.AddSignal(Parent:GetPropertyChangedSignal("Visible"), function()
			Blur.SetVisibility(Parent.Visible)
		end)
	end

	Blur.SetVisibility = function(Value)
		model.Transparency = Value and 0.98 or 1
	end

	Blur.Frame = comp
	Blur.Model = model

	return Blur
end
end
modules[nodes["Acrylic/AcrylicPaint"]] = function(script, require)
local Creator = require(script.Parent.Parent.Creator)
local AcrylicBlur = require(script.Parent.AcrylicBlur)

local New = Creator.New

return function(props)
	local AcrylicPaint: any = {}

	AcrylicPaint.Frame = New("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 0.9,
		BackgroundColor3 = Color3.fromRGB(255, 255, 255),
		BorderSizePixel = 0,
	}, {
		New("ImageLabel", {
			Image = "rbxassetid://8992230677",
			ScaleType = "Slice",
			SliceCenter = Rect.new(Vector2.new(99, 99), Vector2.new(99, 99)),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.new(1, 120, 1, 116),
			Position = UDim2.new(0.5, 0, 0.5, 0),
			BackgroundTransparency = 1,
			ImageColor3 = Color3.fromRGB(0, 0, 0),
			ImageTransparency = 0.7,
		}),

		New("UICorner", {
			CornerRadius = UDim.new(0, 8),
		}),

		New("Frame", {
			BackgroundTransparency = 0.45,
			Size = UDim2.fromScale(1, 1),
			Name = "Background",
			ThemeTag = {
				BackgroundColor3 = "AcrylicMain",
			},
		}, {
			New("UICorner", {
				CornerRadius = UDim.new(0, 8),
			}),
		}),

		New("Frame", {
			BackgroundColor3 = Color3.fromRGB(255, 255, 255),
			BackgroundTransparency = 0.4,
			Size = UDim2.fromScale(1, 1),
		}, {
			New("UICorner", {
				CornerRadius = UDim.new(0, 8),
			}),

			New("UIGradient", {
				Rotation = 90,
				ThemeTag = {
					Color = "AcrylicGradient",
				},
			}),
		}),

		New("ImageLabel", {
			Image = "rbxassetid://9968344105",
			ImageTransparency = 0.98,
			ScaleType = Enum.ScaleType.Tile,
			TileSize = UDim2.new(0, 128, 0, 128),
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
		}, {
			New("UICorner", {
				CornerRadius = UDim.new(0, 8),
			}),
		}),

		New("ImageLabel", {
			Image = "rbxassetid://9968344227",
			ImageTransparency = 0.9,
			ScaleType = Enum.ScaleType.Tile,
			TileSize = UDim2.new(0, 128, 0, 128),
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			ThemeTag = {
				ImageTransparency = "AcrylicNoise",
			},
		}, {
			New("UICorner", {
				CornerRadius = UDim.new(0, 8),
			}),
		}),

		New("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 1),
			ZIndex = 2,
		}, {
			New("UICorner", {
				CornerRadius = UDim.new(0, 8),
			}),
			New("UIStroke", {
				Transparency = 0.5,
				Thickness = 1,
				ThemeTag = {
					Color = "AcrylicBorder",
				},
			}),
		}),
	})

	local Blur

	if require(script.Parent.Parent).UseAcrylic then
		Blur = AcrylicBlur()
		Blur.Frame.Parent = AcrylicPaint.Frame
		AcrylicPaint.Model = Blur.Model
		AcrylicPaint.AddParent = Blur.AddParent
		AcrylicPaint.SetVisibility = Blur.SetVisibility
	end

	return AcrylicPaint
end
end
modules[nodes["Acrylic/CreateAcrylic"]] = function(script, require)
local Root = script.Parent.Parent
local Creator = require(Root.Creator)

local function createAcrylic()
	local Part = Creator.New("Part", {
		Name = "Body",
		Color = Color3.new(0, 0, 0),
		Material = Enum.Material.Glass,
		Size = Vector3.new(1, 1, 0),
		Anchored = true,
		CanCollide = false,
		Locked = true,
		CastShadow = false,
		Transparency = 0.98,
	}, {
		Creator.New("SpecialMesh", {
			MeshType = Enum.MeshType.Brick,
			Offset = Vector3.new(0, 0, -0.000001),
		}),
	})

	return Part
end

return createAcrylic
end
modules[nodes["Acrylic"]] = function(script, require)
local Acrylic: any = {
	AcrylicBlur = require(script.AcrylicBlur),
	CreateAcrylic = require(script.CreateAcrylic),
	AcrylicPaint = require(script.AcrylicPaint),
}

function Acrylic.init()
	local baseEffect = Instance.new("DepthOfFieldEffect")
	baseEffect.FarIntensity = 0
	baseEffect.InFocusRadius = 0.1
	baseEffect.NearIntensity = 1

	local depthOfFieldDefaults: any = {}

	function Acrylic.Enable()
		for _, effect in pairs(depthOfFieldDefaults) do
			effect.Enabled = false
		end
		baseEffect.Parent = game:GetService("Lighting")
	end

	function Acrylic.Disable()
		for _, effect in pairs(depthOfFieldDefaults) do
			effect.Enabled = effect.enabled
		end
		baseEffect.Parent = nil
	end

	local function registerDefaults()
		local function register(object)
			if object:IsA("DepthOfFieldEffect") then
				depthOfFieldDefaults[object] = { enabled = object.Enabled }
			end
		end

		for _, child in pairs(game:GetService("Lighting"):GetChildren()) do
			register(child)
		end

		if game:GetService("Workspace").CurrentCamera then
			for _, child in pairs(game:GetService("Workspace").CurrentCamera:GetChildren()) do
				register(child)
			end
		end
	end

	registerDefaults()
	Acrylic.Enable()
end

return Acrylic
end
modules[nodes["Acrylic/Utils"]] = function(script, require)
local function map(value, inMin, inMax, outMin, outMax)
	return (value - inMin) * (outMax - outMin) / (inMax - inMin) + outMin
end

local function viewportPointToWorld(location, distance)
	local unitRay = game:GetService("Workspace").CurrentCamera:ScreenPointToRay(location.X, location.Y)
	return unitRay.Origin + unitRay.Direction * distance
end

local function getOffset()
	local viewportSizeY = game:GetService("Workspace").CurrentCamera.ViewportSize.Y
	return map(viewportSizeY, 0, 2560, 8, 56)
end

return { viewportPointToWorld, getOffset }
end
modules[nodes["Components/Assets"]] = function(script, require)
return {
	Close = "rbxassetid://9886659671",
	Min = "rbxassetid://9886659276",
	Max = "rbxassetid://9886659406",
	Restore = "rbxassetid://9886659001",
}
end
modules[nodes["Components/Button"]] = function(script, require)
local Root = script.Parent.Parent
local Flipper = require(Root.Packages.Flipper)
local Creator = require(Root.Creator)
local New = Creator.New

local Spring = Flipper.Spring.new

return function(Theme, Parent, DialogCheck)
	DialogCheck = DialogCheck or false
	local Button: any = {}

	Button.Title = New("TextLabel", {
		FontFace = Font.new("rbxasset://fonts/families/GothamSSm.json"),
		TextColor3 = Color3.fromRGB(200, 200, 200),
		TextSize = 14,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextYAlignment = Enum.TextYAlignment.Center,
		BackgroundColor3 = Color3.fromRGB(255, 255, 255),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ThemeTag = {
			TextColor3 = "Text",
		},
	})

	Button.HoverFrame = New("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		ThemeTag = {
			BackgroundColor3 = "Hover",
		},
	}, {
		New("UICorner", {
			CornerRadius = UDim.new(0, 4),
		}),
	})

	Button.Frame = New("TextButton", {
		Size = UDim2.new(0, 0, 0, 32),
		Parent = Parent,
		ThemeTag = {
			BackgroundColor3 = "DialogButton",
		},
	}, {
		New("UICorner", {
			CornerRadius = UDim.new(0, 4),
		}),
		New("UIStroke", {
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			Transparency = 0.65,
			ThemeTag = {
				Color = "DialogButtonBorder",
			},
		}),
		Button.HoverFrame,
		Button.Title,
	})

	local Motor, SetTransparency = Creator.SpringMotor(1, Button.HoverFrame, "BackgroundTransparency", DialogCheck)
	Creator.AddSignal(Button.Frame.MouseEnter, function()
		SetTransparency(0.97)
	end)
	Creator.AddSignal(Button.Frame.MouseLeave, function()
		SetTransparency(1)
	end)
	Creator.AddSignal(Button.Frame.MouseButton1Down, function()
		SetTransparency(1)
	end)
	Creator.AddSignal(Button.Frame.MouseButton1Up, function()
		SetTransparency(0.97)
	end)

	return Button
end
end
modules[nodes["Components/Dialog"]] = function(script, require)
local UserInputService = game:GetService("UserInputService")
local Mouse = game:GetService("Players").LocalPlayer:GetMouse()
local Camera = game:GetService("Workspace").CurrentCamera

local Root = script.Parent.Parent
local Flipper = require(Root.Packages.Flipper)
local Creator = require(Root.Creator)

local Spring = Flipper.Spring.new
local Instant = Flipper.Instant.new
local New = Creator.New

local Dialog: any = {
	Window = nil,
}

function Dialog:Init(Window)
	Dialog.Window = Window
	return Dialog
end

function Dialog:Create()
	local NewDialog: any = {
		Buttons = 0,
	}

	NewDialog.TintFrame = New("TextButton", {
		Text = "",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(0, 0, 0),
		BackgroundTransparency = 1,
		Parent = Dialog.Window.Root,
	}, {
		New("UICorner", {
			CornerRadius = UDim.new(0, 8),
		}),
	})

	local TintMotor, TintTransparency = Creator.SpringMotor(1, NewDialog.TintFrame, "BackgroundTransparency", true)

	NewDialog.ButtonHolder = New("Frame", {
		Size = UDim2.new(1, -40, 1, -40),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		BackgroundTransparency = 1,
	}, {
		New("UIListLayout", {
			Padding = UDim.new(0, 10),
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})

	NewDialog.ButtonHolderFrame = New("Frame", {
		Size = UDim2.new(1, 0, 0, 70),
		Position = UDim2.new(0, 0, 1, -70),
		ThemeTag = {
			BackgroundColor3 = "DialogHolder",
		},
	}, {
		New("Frame", {
			Size = UDim2.new(1, 0, 0, 1),
			ThemeTag = {
				BackgroundColor3 = "DialogHolderLine",
			},
		}),
		NewDialog.ButtonHolder,
	})

	NewDialog.Title = New("TextLabel", {
		FontFace = Font.new(
			"rbxasset://fonts/families/GothamSSm.json",
			Enum.FontWeight.SemiBold,
			Enum.FontStyle.Normal
		),
		Text = "Dialog",
		TextColor3 = Color3.fromRGB(240, 240, 240),
		TextSize = 22,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, 0, 0, 22),
		Position = UDim2.fromOffset(20, 25),
		BackgroundColor3 = Color3.fromRGB(255, 255, 255),
		BackgroundTransparency = 1,
		ThemeTag = {
			TextColor3 = "Text",
		},
	})

	NewDialog.Scale = New("UIScale", {
		Scale = 1,
	})

	local ScaleMotor, Scale = Creator.SpringMotor(1.1, NewDialog.Scale, "Scale")

	NewDialog.Root = New("CanvasGroup", {
		Size = UDim2.fromOffset(300, 165),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		GroupTransparency = 1,
		Parent = NewDialog.TintFrame,
		ThemeTag = {
			BackgroundColor3 = "Dialog",
		},
	}, {
		New("UICorner", {
			CornerRadius = UDim.new(0, 8),
		}),
		New("UIStroke", {
			Transparency = 0.5,
			ThemeTag = {
				Color = "DialogBorder",
			},
		}),
		NewDialog.Scale,
		NewDialog.Title,
		NewDialog.ButtonHolderFrame,
	})

	local RootMotor, RootTransparency = Creator.SpringMotor(1, NewDialog.Root, "GroupTransparency")

	local fitScale = New("UIScale", {Scale=1,Parent=NewDialog.TintFrame})
	local function fit()
		local available=Dialog.Window.Root.AbsoluteSize
		local natural=NewDialog.Root.Size
		fitScale.Scale=math.min(1,math.max(1,available.X-16)/math.max(1,natural.X.Offset),math.max(1,available.Y-16)/math.max(1,natural.Y.Offset))
		NewDialog.TintFrame.Size=UDim2.fromScale(1/fitScale.Scale,1/fitScale.Scale)
	end
	Creator.AddSignal(Dialog.Window.Root:GetPropertyChangedSignal("AbsoluteSize"),fit)
	function NewDialog:Open()
		require(Root.Components.TouchGesture).Cancel()
		fit()
		require(Root).DialogOpen = true
		NewDialog.Scale.Scale = 1.1
		TintTransparency(0.75)
		RootTransparency(0)
		Scale(1)
	end

	function NewDialog:Close()
		require(Root.Components.TouchGesture).Cancel()
		require(Root).DialogOpen = false
		TintTransparency(1)
		RootTransparency(1)
		Scale(1.1)
		NewDialog.Root.UIStroke:Destroy()
		task.wait(0.15)
		NewDialog.TintFrame:Destroy()
	end

	function NewDialog:Button(Title, Callback)
		NewDialog.Buttons = NewDialog.Buttons + 1
		Title = Title or "Button"
		Callback = Callback or function() end

		local Button = require(Root.Components.Button)("", NewDialog.ButtonHolder, true)
		Button.Title.Text = Title

		for _, Btn in next, NewDialog.ButtonHolder:GetChildren() do
			if Btn:IsA("TextButton") then
				Btn.Size =
					UDim2.new(1 / NewDialog.Buttons, -(((NewDialog.Buttons - 1) * 10) / NewDialog.Buttons), 0, require(Root).TouchLayout and 44 or 32)
			end
		end

		Creator.AddSignal(Button.Frame.Activated, function()
			require(Root):SafeCallback(Callback)
			pcall(function()
				NewDialog:Close()
			end)
		end)

		return Button
	end

	return NewDialog
end

return Dialog
end
modules[nodes["Components/Element"]] = function(script, require)
local Root = script.Parent.Parent
local Flipper = require(Root.Packages.Flipper)
local Creator = require(Root.Creator)
local New = Creator.New

local Spring = Flipper.Spring.new

return function(Title, Desc, Parent, Hover)
	local Element: any = {}

	Element.TitleLabel = New("TextLabel", {
		FontFace = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Medium, Enum.FontStyle.Normal),
		Text = Title,
		TextWrapped = true,
		AutomaticSize = Enum.AutomaticSize.Y,
		TextColor3 = Color3.fromRGB(240, 240, 240),
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, 0, 0, 14),
		BackgroundColor3 = Color3.fromRGB(255, 255, 255),
		BackgroundTransparency = 1,
		ThemeTag = {
			TextColor3 = "Text",
		},
	})

	Element.DescLabel = New("TextLabel", {
		FontFace = Font.new("rbxasset://fonts/families/GothamSSm.json"),
		Text = Desc,
		TextColor3 = Color3.fromRGB(200, 200, 200),
		TextSize = 12,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		BackgroundColor3 = Color3.fromRGB(255, 255, 255),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 14),
		ThemeTag = {
			TextColor3 = "SubText",
		},
	})

	Element.LabelHolder = New("Frame", {
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = Color3.fromRGB(255, 255, 255),
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 0),
		Size = UDim2.new(1, -28, 0, 0),
	}, {
		New("UIListLayout", {
			SortOrder = Enum.SortOrder.LayoutOrder,
			VerticalAlignment = Enum.VerticalAlignment.Center,
		}),
		New("UIPadding", {
			PaddingBottom = UDim.new(0, 13),
			PaddingTop = UDim.new(0, 13),
		}),
		Element.TitleLabel,
		Element.DescLabel,
	})

	Element.Border = New("UIStroke", {
		Transparency = 0.5,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Color = Color3.fromRGB(0, 0, 0),
		ThemeTag = {
			Color = "ElementBorder",
		},
	})

	Element.Frame = New("TextButton", {
		Size = UDim2.new(1, 0, 0, 0),
		BackgroundTransparency = 0.89,
		BackgroundColor3 = Color3.fromRGB(130, 130, 130),
		Parent = Parent,
		AutomaticSize = Enum.AutomaticSize.Y,
		Text = "",
		AutoButtonColor = false,
		LayoutOrder = 7,
		ThemeTag = {
			BackgroundColor3 = "Element",
			BackgroundTransparency = "ElementTransparency",
		},
	}, {
		New("UICorner", {
			CornerRadius = UDim.new(0, 4),
		}),
		Element.Border,
		Element.LabelHolder,
	})

	function Element:SetTitle(Set)
		Element.TitleLabel.Text = Set
	end

	function Element:SetDesc(Set)
		if Set == nil then
			Set = ""
		end
		if Set == "" then
			Element.DescLabel.Visible = false
		else
			Element.DescLabel.Visible = true
		end
		Element.DescLabel.Text = Set
	end

	function Element:Destroy()
		Element.Frame:Destroy()
	end

	Element:SetTitle(Title)
	Element:SetDesc(Desc)

	if Hover then
		local Themes = Root.Themes
		local Motor, SetTransparency = Creator.SpringMotor(
			Creator.GetThemeProperty("ElementTransparency"),
			Element.Frame,
			"BackgroundTransparency",
			false,
			true
		)

		Creator.AddSignal(Element.Frame.MouseEnter, function()
			SetTransparency(Creator.GetThemeProperty("ElementTransparency") - Creator.GetThemeProperty("HoverChange"))
		end)
		Creator.AddSignal(Element.Frame.MouseLeave, function()
			SetTransparency(Creator.GetThemeProperty("ElementTransparency"))
		end)
		Creator.AddSignal(Element.Frame.MouseButton1Down, function()
			SetTransparency(Creator.GetThemeProperty("ElementTransparency") + Creator.GetThemeProperty("HoverChange"))
		end)
		Creator.AddSignal(Element.Frame.MouseButton1Up, function()
			SetTransparency(Creator.GetThemeProperty("ElementTransparency") - Creator.GetThemeProperty("HoverChange"))
		end)
	end

	return Element
end
end
modules[nodes["Components/Notification"]] = function(script, require)
local Root = script.Parent.Parent
local Flipper = require(Root.Packages.Flipper)
local Creator = require(Root.Creator)
local Acrylic = require(Root.Acrylic)

local Spring = Flipper.Spring.new
local Instant = Flipper.Instant.new
local New = Creator.New

local Notification: any = {}

function Notification:Init(GUI)
	Notification.Holder = New("Frame", {
		Position = UDim2.new(1, -30, 1, -30),
		Size = UDim2.new(0, 310, 1, -30),
		AnchorPoint = Vector2.new(1, 1),
		BackgroundTransparency = 1,
		Parent = GUI,
	}, {
		New("UIListLayout", {
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			SortOrder = Enum.SortOrder.LayoutOrder,
			VerticalAlignment = Enum.VerticalAlignment.Bottom,
			Padding = UDim.new(0, 20),
		}),
	})
end

function Notification:New(Config)
	Config.Title = Config.Title or "Title"
	Config.Content = Config.Content or "Content"
	Config.SubContent = Config.SubContent or ""
	Config.Duration = Config.Duration or nil
	Config.Buttons = Config.Buttons or {}
	local NewNotification: any = {
		Closed = false,
	}

	NewNotification.AcrylicPaint = Acrylic.AcrylicPaint()

	NewNotification.Title = New("TextLabel", {
		Position = UDim2.new(0, 14, 0, 17),
		Text = Config.Title,
		RichText = true,
		TextColor3 = Color3.fromRGB(255, 255, 255),
		TextTransparency = 0,
		FontFace = Font.new("rbxasset://fonts/families/GothamSSm.json"),
		TextSize = 13,
		TextXAlignment = "Left",
		TextYAlignment = "Center",
		Size = UDim2.new(1, -12, 0, 12),
		TextWrapped = true,
		BackgroundTransparency = 1,
		ThemeTag = {
			TextColor3 = "Text",
		},
	})

	NewNotification.ContentLabel = New("TextLabel", {
		FontFace = Font.new("rbxasset://fonts/families/GothamSSm.json"),
		Text = Config.Content,
		TextColor3 = Color3.fromRGB(240, 240, 240),
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 14),
		BackgroundColor3 = Color3.fromRGB(255, 255, 255),
		BackgroundTransparency = 1,
		TextWrapped = true,
		ThemeTag = {
			TextColor3 = "Text",
		},
	})

	NewNotification.SubContentLabel = New("TextLabel", {
		FontFace = Font.new("rbxasset://fonts/families/GothamSSm.json"),
		Text = Config.SubContent,
		TextColor3 = Color3.fromRGB(240, 240, 240),
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 14),
		BackgroundColor3 = Color3.fromRGB(255, 255, 255),
		BackgroundTransparency = 1,
		TextWrapped = true,
		ThemeTag = {
			TextColor3 = "SubText",
		},
	})

	NewNotification.LabelHolder = New("Frame", {
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = Color3.fromRGB(255, 255, 255),
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(14, 40),
		Size = UDim2.new(1, -28, 0, 0),
	}, {
		New("UIListLayout", {
			SortOrder = Enum.SortOrder.LayoutOrder,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 3),
		}),
		NewNotification.ContentLabel,
		NewNotification.SubContentLabel,
	})

	NewNotification.CloseButton = New("TextButton", {
		Text = "",
		Position = UDim2.new(1, -14, 0, 13),
		Size = UDim2.fromOffset(20, 20),
		AnchorPoint = Vector2.new(1, 0),
		BackgroundTransparency = 1,
	}, {
		New("ImageLabel", {
			Image = require(script.Parent.Assets).Close,
			Size = UDim2.fromOffset(16, 16),
			Position = UDim2.fromScale(0.5, 0.5),
			AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundTransparency = 1,
			ThemeTag = {
				ImageColor3 = "Text",
			},
		}),
	})

	NewNotification.Root = New("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 1, 0),
		Position = UDim2.fromScale(1, 0),
	}, {
		NewNotification.AcrylicPaint.Frame,
		NewNotification.Title,
		NewNotification.CloseButton,
		NewNotification.LabelHolder,
	})

	if Config.Content == "" then
		NewNotification.ContentLabel.Visible = false
	end

	if Config.SubContent == "" then
		NewNotification.SubContentLabel.Visible = false
	end

	NewNotification.Holder = New("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 200),
		Parent = Notification.Holder,
	}, {
		NewNotification.Root,
	})

	local RootMotor = Flipper.GroupMotor.new({
		Scale = 1,
		Offset = 60,
	})

	RootMotor:onStep(function(Values)
		NewNotification.Root.Position = UDim2.new(Values.Scale, Values.Offset, 0, 0)
	end)

	Creator.AddSignal(NewNotification.CloseButton.MouseButton1Click, function()
		NewNotification:Close()
	end)

	function NewNotification:Open()
		local ContentSize = NewNotification.LabelHolder.AbsoluteSize.Y
		NewNotification.Holder.Size = UDim2.new(1, 0, 0, 58 + ContentSize)

		RootMotor:setGoal({
			Scale = Spring(0, { frequency = 5 }),
			Offset = Spring(0, { frequency = 5 }),
		})
	end

	function NewNotification:Close()
		if require(Root).Unloaded then return end
		if not NewNotification.Closed then
			NewNotification.Closed = true
			task.spawn(function()
				RootMotor:setGoal({
					Scale = Spring(1, { frequency = 5 }),
					Offset = Spring(60, { frequency = 5 }),
				})
				task.wait(0.4)
				if require(Root).Unloaded then return end
				if require(Root).UseAcrylic then
					NewNotification.AcrylicPaint.Model:Destroy()
				end
				NewNotification.Holder:Destroy()
			end)
		end
	end

	NewNotification:Open()
	if Config.Duration then
		task.delay(Config.Duration, function()
			NewNotification:Close()
		end)
	end
	return NewNotification
end

return Notification
end
modules[nodes["Components/Section"]] = function(script, require)
local Root = script.Parent.Parent
local Creator = require(Root.Creator)

local New = Creator.New

return function(Title, Parent)
	local Section: any = {}

	Section.Layout = New("UIListLayout", {
		Padding = UDim.new(0, 5),
	})

	Section.Container = New("Frame", {
		Size = UDim2.new(1, 0, 0, 26),
		Position = UDim2.fromOffset(0, 24),
		BackgroundTransparency = 1,
	}, {
		Section.Layout,
	})

	Section.Root = New("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 26),
		LayoutOrder = 7,
		Parent = Parent,
	}, {
		New("TextLabel", {
			RichText = true,
			Text = Title,
			TextTransparency = 0,
			FontFace = Font.new("rbxassetid://12187365364", Enum.FontWeight.SemiBold, Enum.FontStyle.Normal),
			TextSize = 18,
			TextXAlignment = "Left",
			TextYAlignment = "Center",
			Size = UDim2.new(1, -16, 0, 18),
			Position = UDim2.fromOffset(0, 2),
			ThemeTag = {
				TextColor3 = "Text",
			},
		}),
		Section.Container,
	})

	Creator.AddSignal(Section.Layout:GetPropertyChangedSignal("AbsoluteContentSize"), function()
		Section.Container.Size = UDim2.new(1, 0, 0, Section.Layout.AbsoluteContentSize.Y)
		Section.Root.Size = UDim2.new(1, 0, 0, Section.Layout.AbsoluteContentSize.Y + 25)
	end)
	return Section
end
end
modules[nodes["Components/Tab"]] = function(script, require)
local Root = script.Parent.Parent
local Flipper = require(Root.Packages.Flipper)
local Creator = require(Root.Creator)

local New = Creator.New
local Spring = Flipper.Spring.new
local Instant = Flipper.Instant.new
local Components = Root.Components

local TabModule: any = {
	Window = nil,
	Tabs = {},
	Containers = {},
	SelectedTab = 0,
	TabCount = 0,
}

function TabModule:Init(Window)
	TabModule.Window = Window
	return TabModule
end

function TabModule:GetCurrentTabPos()
	local TabHolderPos = TabModule.Window.TabHolder.AbsolutePosition.Y
	local selected = TabModule.Tabs[TabModule.SelectedTab]
	if not selected then return 0 end
	local TabPos = selected.Frame.AbsolutePosition.Y

	return TabPos - TabHolderPos
end

function TabModule:New(Title, Icon, Parent)
	local Library = require(Root)
	local Window = TabModule.Window
	local Elements = Library.Elements

	TabModule.TabCount = TabModule.TabCount + 1
	local TabIndex = TabModule.TabCount

	local Tab: any = {
		Selected = false,
		Name = Title,
		Type = "Tab",
	}

	if Library:GetIcon(Icon) then
		Icon = Library:GetIcon(Icon)
	end

	if Icon == "" or Icon == nil then
		Icon = nil
	end

	Tab.Frame = New("TextButton", {
		Size = UDim2.new(1, 0, 0, Library.TouchLayout and 44 or 34),
		BackgroundTransparency = 1,
		Parent = Parent,
		ThemeTag = {
			BackgroundColor3 = "Tab",
		},
	}, {
		New("UICorner", {
			CornerRadius = UDim.new(0, 6),
		}),
		New("TextLabel", {
			AnchorPoint = Vector2.new(0, 0.5),
			Position = Icon and UDim2.new(0, 30, 0.5, 0) or UDim2.new(0, 12, 0.5, 0),
			Text = Title,
			RichText = true,
			TextColor3 = Color3.fromRGB(255, 255, 255),
			TextTransparency = 0,
			FontFace = Font.new(
				"rbxasset://fonts/families/GothamSSm.json",
				Enum.FontWeight.Regular,
				Enum.FontStyle.Normal
			),
			TextSize = 12,
			TextXAlignment = "Left",
			TextYAlignment = "Center",
			Size = UDim2.new(1, -12, 1, 0),
			BackgroundTransparency = 1,
			ThemeTag = {
				TextColor3 = "Text",
			},
		}),
		New("ImageLabel", {
			AnchorPoint = Vector2.new(0, 0.5),
			Size = UDim2.fromOffset(16, 16),
			Position = UDim2.new(0, 8, 0.5, 0),
			BackgroundTransparency = 1,
			Image = Icon and Icon or nil,
			ThemeTag = {
				ImageColor3 = "Text",
			},
		}),
	})

	local ContainerLayout = New("UIListLayout", {
		Padding = UDim.new(0, 5),
		SortOrder = Enum.SortOrder.LayoutOrder,
	})

	Tab.ContainerFrame = New("ScrollingFrame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Parent = Window.ContainerHolder,
		Visible = false,
		BottomImage = "rbxassetid://6889812791",
		MidImage = "rbxassetid://6889812721",
		TopImage = "rbxassetid://6276641225",
		ScrollBarImageColor3 = Color3.fromRGB(255, 255, 255),
		ScrollBarImageTransparency = 0.62,
		ScrollBarThickness = 3,
		BorderSizePixel = 0,
		CanvasSize = UDim2.fromScale(0, 0),
		ScrollingDirection = Enum.ScrollingDirection.Y,
		Active = true,
		ScrollingEnabled = true,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ElasticBehavior = Enum.ElasticBehavior.WhenScrollable,
	}, {
		ContainerLayout,
		New("UIPadding", {
			PaddingRight = UDim.new(0, 10),
			PaddingLeft = UDim.new(0, 1),
			PaddingTop = UDim.new(0, 1),
			PaddingBottom = UDim.new(0, 1),
		}),
	})



	Tab.Motor, Tab.SetTransparency = Creator.SpringMotor(1, Tab.Frame, "BackgroundTransparency")

	Creator.AddSignal(Tab.Frame.MouseEnter, function()
		Tab.SetTransparency(Tab.Selected and 0.85 or 0.89)
	end)
	Creator.AddSignal(Tab.Frame.MouseLeave, function()
		Tab.SetTransparency(Tab.Selected and 0.89 or 1)
	end)
	Creator.AddSignal(Tab.Frame.MouseButton1Down, function()
		Tab.SetTransparency(0.92)
	end)
	Creator.AddSignal(Tab.Frame.MouseButton1Up, function()
		Tab.SetTransparency(Tab.Selected and 0.85 or 0.89)
	end)
	Creator.AddSignal(Tab.Frame.Activated, function()
		TabModule:SelectTab(TabIndex)
	end)

	TabModule.Containers[TabIndex] = Tab.ContainerFrame
	TabModule.Tabs[TabIndex] = Tab

	Tab.Container = Tab.ContainerFrame
	Tab.ScrollFrame = Tab.Container

	function Tab:AddSection(SectionTitle)
		local Section: any = { Type = "Section" }

		local SectionFrame = require(Components.Section)(SectionTitle, Tab.Container)
		Section.Container = SectionFrame.Container
		Section.ScrollFrame = Tab.Container

		setmetatable(Section, Elements)
		return Section
	end

	setmetatable(Tab, Elements)
	return Tab
end

function TabModule:SelectTab(Tab)
	local Window = TabModule.Window

	require(Root.Components.TouchGesture).Cancel()
	Window:ClosePopups()
	if Window.Compact then Window:SetNavigationVisible(false) end
	TabModule.SelectedTab = Tab

	for _, TabObject in next, TabModule.Tabs do
		TabObject.SetTransparency(1)
		TabObject.Selected = false
	end
	TabModule.Tabs[Tab].SetTransparency(0.89)
	TabModule.Tabs[Tab].Selected = true

	Window.TabDisplay.Text = TabModule.Tabs[Tab].Name
	Window.SelectorPosMotor:setGoal(Spring(TabModule:GetCurrentTabPos(), { frequency = 6 }))

	task.spawn(function()
		Window.ContainerPosMotor:setGoal(Spring(110, { frequency = 10 }))
		Window.ContainerBackMotor:setGoal(Spring(1, { frequency = 10 }))
		task.wait(0.15)
		if require(Root).Unloaded or TabModule.SelectedTab ~= Tab then return end
		for _, Container in next, TabModule.Containers do
			Container.Visible = false
		end
		TabModule.Containers[Tab].Visible = true
		Window.ContainerPosMotor:setGoal(Spring(94, { frequency = 5 }))
		Window.ContainerBackMotor:setGoal(Spring(0, { frequency = 8 }))
	end)
end

return TabModule
end
modules[nodes["Components/Textbox"]] = function(script, require)
local TextService = game:GetService("TextService")
local Root = script.Parent.Parent
local Flipper = require(Root.Packages.Flipper)
local Creator = require(Root.Creator)
local New = Creator.New

return function(Parent, Acrylic)
	Acrylic = Acrylic or false
	local Textbox: any = {}

	Textbox.Input = New("TextBox", {
		FontFace = Font.new("rbxasset://fonts/families/GothamSSm.json"),
		TextColor3 = Color3.fromRGB(200, 200, 200),
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
		BackgroundColor3 = Color3.fromRGB(255, 255, 255),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Position = UDim2.fromOffset(10, 0),
		ThemeTag = {
			TextColor3 = "Text",
			PlaceholderColor3 = "SubText",
		},
	})

	Textbox.Container = New("Frame", {
		BackgroundTransparency = 1,
		ClipsDescendants = true,
		Position = UDim2.new(0, 6, 0, 0),
		Size = UDim2.new(1, -12, 1, 0),
	}, {
		Textbox.Input,
	})

	Textbox.Indicator = New("Frame", {
		Size = UDim2.new(1, -4, 0, 1),
		Position = UDim2.new(0, 2, 1, 0),
		AnchorPoint = Vector2.new(0, 1),
		BackgroundTransparency = Acrylic and 0.5 or 0,
		ThemeTag = {
			BackgroundColor3 = Acrylic and "InputIndicator" or "DialogInputLine",
		},
	})

	Textbox.Frame = New("Frame", {
		Size = UDim2.new(0, 0, 0, 30),
		BackgroundTransparency = Acrylic and 0.9 or 0,
		Parent = Parent,
		ThemeTag = {
			BackgroundColor3 = Acrylic and "Input" or "DialogInput",
		},
	}, {
		New("UICorner", {
			CornerRadius = UDim.new(0, 4),
		}),
		New("UIStroke", {
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			Transparency = Acrylic and 0.5 or 0.65,
			ThemeTag = {
				Color = Acrylic and "InElementBorder" or "DialogButtonBorder",
			},
		}),
		Textbox.Indicator,
		Textbox.Container,
	})

	local function Update()
		local PADDING = 2
		local Reveal = Textbox.Container.AbsoluteSize.X

		if not Textbox.Input:IsFocused() or Textbox.Input.TextBounds.X <= Reveal - 2 * PADDING then
			Textbox.Input.Position = UDim2.new(0, PADDING, 0, 0)
		else
			local Cursor = Textbox.Input.CursorPosition
			if Cursor ~= -1 then
				local subtext = string.sub(Textbox.Input.Text, 1, Cursor - 1)
				local width = TextService:GetTextSize(
					subtext,
					Textbox.Input.TextSize,
					Textbox.Input.Font,
					Vector2.new(math.huge, math.huge)
				).X

				local CurrentCursorPos = Textbox.Input.Position.X.Offset + width
				if CurrentCursorPos < PADDING then
					Textbox.Input.Position = UDim2.fromOffset(PADDING - width, 0)
				elseif CurrentCursorPos > Reveal - PADDING - 1 then
					Textbox.Input.Position = UDim2.fromOffset(Reveal - width - PADDING - 1, 0)
				end
			end
		end
	end

	task.spawn(Update)

	Creator.AddSignal(Textbox.Input:GetPropertyChangedSignal("Text"), Update)
	Creator.AddSignal(Textbox.Input:GetPropertyChangedSignal("CursorPosition"), Update)

	Creator.AddSignal(Textbox.Input.Focused, function()
		Update()
		Textbox.Indicator.Size = UDim2.new(1, -2, 0, 2)
		Textbox.Indicator.Position = UDim2.new(0, 1, 1, 0)
		Textbox.Indicator.BackgroundTransparency = 0
		Creator.OverrideTag(Textbox.Frame, { BackgroundColor3 = Acrylic and "InputFocused" or "DialogHolder" })
		Creator.OverrideTag(Textbox.Indicator, { BackgroundColor3 = "Accent" })
	end)

	Creator.AddSignal(Textbox.Input.FocusLost, function()
		Update()
		Textbox.Indicator.Size = UDim2.new(1, -4, 0, 1)
		Textbox.Indicator.Position = UDim2.new(0, 2, 1, 0)
		Textbox.Indicator.BackgroundTransparency = 0.5
		Creator.OverrideTag(Textbox.Frame, { BackgroundColor3 = Acrylic and "Input" or "DialogInput" })
		Creator.OverrideTag(Textbox.Indicator, { BackgroundColor3 = Acrylic and "InputIndicator" or "DialogInputLine" })
	end)

	return Textbox
end
end
modules[nodes["Components/TitleBar"]] = function(script, require)
local Root = script.Parent.Parent
local Assets = require(script.Parent.Assets)
local Creator = require(Root.Creator)
local Flipper = require(Root.Packages.Flipper)

local New = Creator.New
local AddSignal = Creator.AddSignal

return function(Config)
	local TitleBar: any = {}

	local Library = require(Root)

	local function BarButton(Icon, Pos, Parent, Callback)
		local Button: any = {
			Callback = Callback or function() end,
		}

		Button.Frame = New("TextButton", {
			Size = UDim2.new(0, 34, 1, -8),
			AnchorPoint = Vector2.new(1, 0),
			BackgroundTransparency = 1,
			Parent = Parent,
			Position = Pos,
			Text = "",
			ThemeTag = {
				BackgroundColor3 = "Text",
			},
		}, {
			New("UICorner", {
				CornerRadius = UDim.new(0, 7),
			}),
			New("ImageLabel", {
				Image = Icon,
				Size = UDim2.fromOffset(16, 16),
				Position = UDim2.fromScale(0.5, 0.5),
				AnchorPoint = Vector2.new(0.5, 0.5),
				BackgroundTransparency = 1,
				Name = "Icon",
				ThemeTag = {
					ImageColor3 = "Text",
				},
			}),
		})

		local Motor, SetTransparency = Creator.SpringMotor(1, Button.Frame, "BackgroundTransparency")

		AddSignal(Button.Frame.MouseEnter, function()
			SetTransparency(0.94)
		end)
		AddSignal(Button.Frame.MouseLeave, function()
			SetTransparency(1, true)
		end)
		AddSignal(Button.Frame.MouseButton1Down, function()
			SetTransparency(0.96)
		end)
		AddSignal(Button.Frame.MouseButton1Up, function()
			SetTransparency(0.94)
		end)
		AddSignal(Button.Frame.Activated, Button.Callback)

		Button.SetCallback = function(Func)
			Button.Callback = Func
		end

		return Button
	end

	TitleBar.Frame = New("Frame", {
		Size = UDim2.new(1, 0, 0, 42),
		BackgroundTransparency = 1,
		Parent = Config.Parent,
	}, {
		New("Frame", {
			Size = UDim2.new(1, -16, 1, 0),
			Position = UDim2.new(0, 16, 0, 0),
			BackgroundTransparency = 1,
		}, {
			New("UIListLayout", {
				Padding = UDim.new(0, 5),
				FillDirection = Enum.FillDirection.Horizontal,
				SortOrder = Enum.SortOrder.LayoutOrder,
			}),
			New("TextLabel", {
				RichText = true,
				Text = Config.Title,
				FontFace = Font.new(
					"rbxasset://fonts/families/GothamSSm.json",
					Enum.FontWeight.Regular,
					Enum.FontStyle.Normal
				),
				TextSize = 12,
				TextXAlignment = "Left",
				TextYAlignment = "Center",
				Size = UDim2.fromScale(0, 1),
				AutomaticSize = Enum.AutomaticSize.X,
				BackgroundTransparency = 1,
				ThemeTag = {
					TextColor3 = "Text",
				},
			}),
			New("TextLabel", {
				RichText = true,
				Text = Config.SubTitle,
				TextTransparency = 0.4,
				FontFace = Font.new(
					"rbxasset://fonts/families/GothamSSm.json",
					Enum.FontWeight.Regular,
					Enum.FontStyle.Normal
				),
				TextSize = 12,
				TextXAlignment = "Left",
				TextYAlignment = "Center",
				Size = UDim2.fromScale(0, 1),
				AutomaticSize = Enum.AutomaticSize.X,
				BackgroundTransparency = 1,
				ThemeTag = {
					TextColor3 = "Text",
				},
			}),
		}),
		New("Frame", {
			BackgroundTransparency = 0.5,
			Size = UDim2.new(1, 0, 0, 1),
			Position = UDim2.new(0, 0, 1, 0),
			ThemeTag = {
				BackgroundColor3 = "TitleBarLine",
			},
		}),
	})

	TitleBar.CloseButton = BarButton(Assets.Close, UDim2.new(1, -4, 0, 4), TitleBar.Frame, function()
		Library.Window:Dialog({
			Title = "卸载界面",
			Content = "卸载后会停止功能、清理绘制和所有监听。",
			Buttons = {
				{
					Title = "卸载",
					Callback = function()
						Library:Destroy()
					end,
				},
				{
					Title = "取消",
				},
			},
		})
	end)
	TitleBar.MaxButton = BarButton(Assets.Max, UDim2.new(1, -40, 0, 4), TitleBar.Frame, function()
		Config.Window.Maximize(not Config.Window.Maximized)
	end)
	TitleBar.MinButton = BarButton(Assets.Min, UDim2.new(1, -80, 0, 4), TitleBar.Frame, function()
		Library.Window:Minimize()
	end)

	return TitleBar
end
end
modules[nodes["Components/TouchGesture"]] = function(script, require)
-- One pointer dispatcher shared by sliders and color controls.
local UIS = game:GetService("UserInputService")
local Root = script.Parent.Parent
local Creator = require(Root.Creator)
local Touch: any = {}
local active

function Touch.ResolveAxis(dx, dy)
	if math.max(math.abs(dx), math.abs(dy)) < 8 then return "Pending" end
	return math.abs(dx) > math.abs(dy) * 1.15 and "Adjust" or "Scroll"
end

local function point(input)
	return Vector2.new(input.Position.X, input.Position.Y)
end

local function visible(control)
	local current = control
	while current do
		if current:IsA("GuiObject") and not current.Visible then return false end
		current = current.Parent
	end
	return control.Parent ~= nil
end

function Touch.Cancel()
	local gesture = active
	active = nil
	if gesture and gesture.Scroll and gesture.Scroll.Parent then
		gesture.Scroll.ScrollingEnabled = gesture.WasScrolling
	end
end

local function owns(input)
	return active and (input == active.Input or (active.Mouse
		and input.UserInputType == Enum.UserInputType.MouseMovement))
end

local function update(input)
	if not owns(input) then return end
	local gesture = active
	if not visible(gesture.Control) then Touch.Cancel(); return end
	local position = point(input)
	local delta = position - gesture.Start
	if gesture.Mode == "Pending" then gesture.Mode = Touch.ResolveAxis(delta.X, delta.Y) end
	if gesture.Mode == "Adjust" then
		gesture.Callback(position)
	elseif gesture.Mode == "Scroll" and gesture.Scroll and gesture.WasScrolling then
		local scroll = gesture.Scroll
		local maximum = math.max(0, scroll.AbsoluteCanvasSize.Y - scroll.AbsoluteWindowSize.Y)
		scroll.CanvasPosition = Vector2.new(gesture.Canvas.X,
			math.clamp(gesture.Canvas.Y - delta.Y, 0, maximum))
	end
end

Creator.AddSignal(UIS.InputChanged, update)
Creator.AddSignal(UIS.InputEnded, function(input)
	if not active then return end
	if input ~= active.Input and not (active.Mouse and input.UserInputType == Enum.UserInputType.MouseButton1) then return end
	local gesture = active
	if input.UserInputState ~= Enum.UserInputState.Cancel and visible(gesture.Control) then
		update(input)
		if gesture.Mode == "Pending" then gesture.Callback(point(input)) end
	end
	Touch.Cancel()
end)
Creator.AddSignal(UIS.WindowFocusReleased, Touch.Cancel)

function Touch.Bind(control, scroll, axis, callback)
	control.Active = true
	Creator.AddSignal(control.InputBegan, function(input)
		if active or not visible(control) then return end
		local mouse = input.UserInputType == Enum.UserInputType.MouseButton1
		if not mouse and input.UserInputType ~= Enum.UserInputType.Touch then return end
		-- Window content must not receive touches through a modal dialog.
		local library = require(Root)
		if library.DialogOpen and scroll then return end
		active = {Input=input, Mouse=mouse, Control=control, Scroll=scroll, Callback=callback,
			Start=point(input), Canvas=scroll and scroll.CanvasPosition,
			WasScrolling=scroll and scroll.ScrollingEnabled,
			Mode=(mouse or axis == "Both") and "Adjust" or "Pending"}
		if scroll then scroll.ScrollingEnabled = false end
		if active.Mode == "Adjust" then callback(point(input)) end
	end)
	Creator.AddSignal(control.Destroying, function()
		if active and active.Control == control then Touch.Cancel() end
	end)
end

return Touch
end
modules[nodes["Components/Window"]] = function(script, require)
-- i will rewrite this someday
local UserInputService = game:GetService("UserInputService")
local Mouse = game:GetService("Players").LocalPlayer:GetMouse()
local Camera = game:GetService("Workspace").CurrentCamera

local Root = script.Parent.Parent
local Flipper = require(Root.Packages.Flipper)
local Creator = require(Root.Creator)
local Acrylic = require(Root.Acrylic)
local Assets = require(script.Parent.Assets)
local Components = script.Parent

local Spring = Flipper.Spring.new
local Instant = Flipper.Instant.new
local New = Creator.New

return function(Config)
	local Library = require(Root)

	local Window: any = {
		Minimized = false,
		Maximized = false,
		Size = Config.Size,
		CurrentPos = 0,
		Position = UDim2.fromOffset(
			Camera.ViewportSize.X / 2 - Config.Size.X.Offset / 2,
			Camera.ViewportSize.Y / 2 - Config.Size.Y.Offset / 2
		),
	}

	local Dragging, DragInput, MousePos, StartPos = false, nil, nil, nil
	local Resizing, ResizePos = false, nil
	local MinimizeNotif = false

	Window.AcrylicPaint = Acrylic.AcrylicPaint()

	local Selector = New("Frame", {
		Size = UDim2.fromOffset(4, 0),
		BackgroundColor3 = Color3.fromRGB(76, 194, 255),
		Position = UDim2.fromOffset(0, 17),
		AnchorPoint = Vector2.new(0, 0.5),
		ThemeTag = {
			BackgroundColor3 = "Accent",
		},
	}, {
		New("UICorner", {
			CornerRadius = UDim.new(0, 2),
		}),
	})

	local ResizeStartFrame = New("Frame", {
		Size = UDim2.fromOffset(20, 20),
		BackgroundTransparency = 1,
		Position = UDim2.new(1, -20, 1, -20),
	})

	Window.TabHolder = New("ScrollingFrame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		ScrollBarImageTransparency = 1,
		ScrollBarThickness = 0,
		BorderSizePixel = 0,
		CanvasSize = UDim2.fromScale(0, 0),
		ScrollingDirection = Enum.ScrollingDirection.Y,
		Active = true,
		ScrollingEnabled = true,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ElasticBehavior = Enum.ElasticBehavior.WhenScrollable,
	}, {
		New("UIListLayout", {
			Padding = UDim.new(0, 4),
		}),
	})

	local TabFrame = New("Frame", {
		Size = UDim2.new(0, Config.TabWidth, 1, -66),
		Position = UDim2.new(0, 12, 0, 54),
		BackgroundTransparency = 1,
		ClipsDescendants = true,
	}, {
		Window.TabHolder,
		Selector,
	})

	Window.TabDisplay = New("TextLabel", {
		RichText = true,
		Text = "Tab",
		TextTransparency = 0,
		FontFace = Font.new("rbxassetid://12187365364", Enum.FontWeight.SemiBold, Enum.FontStyle.Normal),
		TextSize = 25,
		TextXAlignment = "Left",
		TextYAlignment = "Center",
		Size = UDim2.new(1, -16, 0, 28),
		Position = UDim2.fromOffset(Config.TabWidth + 26, 56),
		BackgroundTransparency = 1,
		ThemeTag = {
			TextColor3 = "Text",
		},
	})

	Window.ContainerHolder = New("CanvasGroup", {
		Size = UDim2.new(1, -Config.TabWidth - 32, 1, -102),
		Position = UDim2.fromOffset(Config.TabWidth + 26, 90),
		BackgroundTransparency = 1,
	})

	Window.Root = New("Frame", {
		BackgroundTransparency = 1,
		Size = Window.Size,
		Position = Window.Position,
		Parent = Config.Parent,
		Active = true,
	}, {
		Window.AcrylicPaint.Frame,
		Window.TabDisplay,
		Window.ContainerHolder,
		TabFrame,
		ResizeStartFrame,
	})

	Window.TabFrame = TabFrame
	Window.ResizeHandle = ResizeStartFrame
	Window.TitleBar = require(script.Parent.TitleBar)({
		Title = Config.Title,
		SubTitle = Config.SubTitle,
		Parent = Window.Root,
		Window = Window,
	})

	if Library.UseAcrylic then
		Window.AcrylicPaint.AddParent(Window.Root)
	end

	local SizeMotor = Flipper.GroupMotor.new({
		X = Window.Size.X.Offset,
		Y = Window.Size.Y.Offset,
	})

	local PosMotor = Flipper.GroupMotor.new({
		X = Window.Position.X.Offset,
		Y = Window.Position.Y.Offset,
	})

	Window.SelectorPosMotor = Flipper.SingleMotor.new(17)
	Window.SelectorSizeMotor = Flipper.SingleMotor.new(0)
	Window.ContainerBackMotor = Flipper.SingleMotor.new(0)
	Window.ContainerPosMotor = Flipper.SingleMotor.new(94)

	SizeMotor:onStep(function(values)
		Window.Root.Size = UDim2.new(0, values.X, 0, values.Y)
	end)

	PosMotor:onStep(function(values)
		Window.Root.Position = UDim2.new(0, values.X, 0, values.Y)
	end)

	local LastValue = 0
	local LastTime = 0
	Window.SelectorPosMotor:onStep(function(Value)
		Selector.Position = UDim2.new(0, 0, 0, Value + 17)
		local Now = tick()
		local DeltaTime = math.max(Now - LastTime, 1 / 240)

		if LastValue ~= nil then
			Window.SelectorSizeMotor:setGoal(Spring((math.abs(Value - LastValue) / (DeltaTime * 60)) + 16))
			LastValue = Value
		end
		LastTime = Now
	end)

	Window.SelectorSizeMotor:onStep(function(Value)
		Selector.Size = UDim2.new(0, 4, 0, Value)
	end)

	Window.ContainerBackMotor:onStep(function(Value)
		Window.ContainerHolder.GroupTransparency = Value
	end)

	Window.ContainerPosMotor:onStep(function(Value)
		Window.ContainerHolder.Position = UDim2.fromOffset(Window.ContentX or Config.TabWidth + 26, Value)
	end)


	function Window:ClosePopups()
		for _, option in Library.Options do
			if option.Type == "Dropdown" and option.Opened then option:Close() end
		end
	end
	function Window:SetNavigationVisible(open)
		self.NavigationOpen = self.Compact and open == true
		self.TabFrame.Visible = not self.Compact or self.NavigationOpen
		self.ContainerHolder.Visible = not self.NavigationOpen
	end
	function Window:SetViewportLayout(size, position, tabWidth, compact, touch)
		require(Root.Components.TouchGesture).Cancel()
		self:ClosePopups()
		Dragging = false
		Resizing = false
		self.TouchLayout = touch
		self.Compact = compact
		Config.TabWidth = tabWidth
		self.ContentX = compact and 12 or tabWidth + 26
		self.Size = UDim2.fromOffset(size.X,size.Y)
		self.Position = UDim2.fromOffset(position.X,position.Y)
		SizeMotor:setGoal({X=Instant(size.X),Y=Instant(size.Y)})
		PosMotor:setGoal({X=Instant(position.X),Y=Instant(position.Y)})
		self.Root.Size = self.Size
		self.Root.Position = self.Position
		self.TabFrame.Size = UDim2.new(0,compact and math.min(200,size.X-24) or tabWidth,1,-66)
		self.TabFrame.ZIndex = compact and 12 or 1
		self.TabFrame.BackgroundColor3 = Color3.fromRGB(17,29,48)
		self.TabFrame.BackgroundTransparency = compact and 0.03 or 1
		self.TabFrame.Active = compact
		self.TabDisplay.Position = UDim2.fromOffset(compact and 62 or self.ContentX,56)
		self.TabDisplay.Size = UDim2.new(1,-(compact and 72 or self.ContentX+12),0,28)
		self.ContainerHolder.Size = UDim2.new(1,-self.ContentX-12,1,-106)
		self.ContainerPosMotor:setGoal(Instant(94))
		self.ResizeHandle.Visible = not touch
		self.TitleBar.MaxButton.Frame.Visible = not touch
		self:SetNavigationVisible(false)
	end
	Creator.AddSignal(Window.Root:GetPropertyChangedSignal("Visible"),function()
		if not Window.Root.Visible then
			require(Root.Components.TouchGesture).Cancel()
			Window:ClosePopups()
		end
	end)
	local OldSizeX
	local OldSizeY
	Window.Maximize = function(Value, NoPos, Instant)
		if Window.TouchLayout then return end
		Window.Maximized = Value
		Window.TitleBar.MaxButton.Frame.Icon.Image = Value and Assets.Restore or Assets.Max

		if Value then
			OldSizeX = Window.Size.X.Offset
			OldSizeY = Window.Size.Y.Offset
		end
		local SizeX = Value and Camera.ViewportSize.X or OldSizeX
		local SizeY = Value and Camera.ViewportSize.Y or OldSizeY
		SizeMotor:setGoal({
			X = Flipper[Instant and "Instant" or "Spring"].new(SizeX, { frequency = 6 }),
			Y = Flipper[Instant and "Instant" or "Spring"].new(SizeY, { frequency = 6 }),
		})
		Window.Size = UDim2.fromOffset(SizeX, SizeY)

		if not NoPos then
			PosMotor:setGoal({
				X = Spring(Value and 0 or Window.Position.X.Offset, { frequency = 6 }),
				Y = Spring(Value and 0 or Window.Position.Y.Offset, { frequency = 6 }),
			})
		end
	end

	Creator.AddSignal(Window.TitleBar.Frame.InputBegan, function(Input)
		if Window.TouchLayout then return end
		if
			Input.UserInputType == Enum.UserInputType.MouseButton1
			or Input.UserInputType == Enum.UserInputType.Touch
		then
			Dragging = true
			MousePos = Input.Position
			StartPos = Window.Root.Position

			if Window.Maximized then
				StartPos = UDim2.fromOffset(
					Mouse.X - (Mouse.X * ((OldSizeX - 100) / Window.Root.AbsoluteSize.X)),
					Mouse.Y - (Mouse.Y * (OldSizeY / Window.Root.AbsoluteSize.Y))
				)
			end

			Creator.AddSignal(Input.Changed, function()
				if Input.UserInputState == Enum.UserInputState.End then
					Dragging = false
				end
			end)
		end
	end)

	Creator.AddSignal(Window.TitleBar.Frame.InputChanged, function(Input)
		if
			Input.UserInputType == Enum.UserInputType.MouseMovement
			or Input.UserInputType == Enum.UserInputType.Touch
		then
			DragInput = Input
		end
	end)

	Creator.AddSignal(ResizeStartFrame.InputBegan, function(Input)
		if Window.TouchLayout then return end
		if
			Input.UserInputType == Enum.UserInputType.MouseButton1
			or Input.UserInputType == Enum.UserInputType.Touch
		then
			Resizing = true
			ResizePos = Input.Position
		end
	end)

	Creator.AddSignal(UserInputService.InputChanged, function(Input)
		if Input == DragInput and Dragging then
			local Delta = Input.Position - MousePos
			Window.Position = UDim2.fromOffset(StartPos.X.Offset + Delta.X, StartPos.Y.Offset + Delta.Y)
			PosMotor:setGoal({
				X = Instant(Window.Position.X.Offset),
				Y = Instant(Window.Position.Y.Offset),
			})

			if Window.Maximized then
				Window.Maximize(false, true, true)
			end
		end

		if
			(Input.UserInputType == Enum.UserInputType.MouseMovement or Input.UserInputType == Enum.UserInputType.Touch)
			and Resizing
		then
			local Delta = Input.Position - ResizePos
			local StartSize = Window.Size

			local TargetSize = Vector3.new(StartSize.X.Offset, StartSize.Y.Offset, 0) + Vector3.new(1, 1, 0) * Delta
			local TargetSizeClamped =
				Vector2.new(math.clamp(TargetSize.X, 470, 2048), math.clamp(TargetSize.Y, 380, 2048))

			SizeMotor:setGoal({
				X = Flipper.Instant.new(TargetSizeClamped.X),
				Y = Flipper.Instant.new(TargetSizeClamped.Y),
			})
		end
	end)

	Creator.AddSignal(UserInputService.InputEnded, function(Input)
		if Resizing and (Input.UserInputType == Enum.UserInputType.MouseButton1 or Input.UserInputType == Enum.UserInputType.Touch) then
			Resizing = false
			Window.Size = UDim2.fromOffset(SizeMotor:getValue().X, SizeMotor:getValue().Y)
		end
	end)



	Creator.AddSignal(UserInputService.InputBegan, function(Input)
		if Library.Unloaded then return end
		if
			type(Library.MinimizeKeybind) == "table"
			and Library.MinimizeKeybind.Type == "Keybind"
			and not UserInputService:GetFocusedTextBox()
		then
			if Input.KeyCode.Name == Library.MinimizeKeybind.Value then
				Window:Minimize()
			end
		elseif Input.KeyCode == Library.MinimizeKey and not UserInputService:GetFocusedTextBox() then
			Window:Minimize()
		end
	end)

	function Window:Minimize()
		Window.Minimized = not Window.Minimized
		Window.Root.Visible = not Window.Minimized
		if not MinimizeNotif then
			MinimizeNotif = true
			local Key = Library.MinimizeKeybind and Library.MinimizeKeybind.Value or Library.MinimizeKey.Name
			Library:Notify({
				Title = "Interface",
				Content = "按 " .. Key .. " 显示或隐藏菜单。",
				Duration = 6
			})
		end
	end

	function Window:Destroy()
		if Library.UseAcrylic then
			Window.AcrylicPaint.Model:Destroy()
		end
		Window.Root:Destroy()
	end

	local DialogModule = require(Components.Dialog):Init(Window)
	function Window:Dialog(Config)
		local Dialog = DialogModule:Create()
		Dialog.Title.Text = Config.Title

		local Content = New("TextLabel", {
			FontFace = Font.new("rbxasset://fonts/families/GothamSSm.json"),
			Text = Config.Content,
			TextColor3 = Color3.fromRGB(240, 240, 240),
			TextSize = 14,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
			Size = UDim2.new(1, -40, 1, 0),
			Position = UDim2.fromOffset(20, 60),
			BackgroundTransparency = 1,
			Parent = Dialog.Root,
			ClipsDescendants = false,
			ThemeTag = {
				TextColor3 = "Text",
			},
		})

		New("UISizeConstraint", {
			MinSize = Vector2.new(300, 165),
			MaxSize = Vector2.new(620, math.huge),
			Parent = Dialog.Root,
		})

		Dialog.Root.Size = UDim2.fromOffset(Content.TextBounds.X + 40, 165)
		if Content.TextBounds.X + 40 > Window.Size.X.Offset - 120 then
			Dialog.Root.Size = UDim2.fromOffset(Window.Size.X.Offset - 120, 165)
			Content.TextWrapped = true
			Dialog.Root.Size = UDim2.fromOffset(Window.Size.X.Offset - 120, Content.TextBounds.Y + 150)
		end

		for _, Button in next, Config.Buttons do
			Dialog:Button(Button.Title, Button.Callback)
		end

		Dialog:Open()
	end

	local TabModule = require(Components.Tab):Init(Window)
	function Window:AddTab(TabConfig)
		return TabModule:New(TabConfig.Title, TabConfig.Icon, Window.TabHolder)
	end

	function Window:SelectTab(Tab)
		TabModule:SelectTab(Tab)
	end

	Creator.AddSignal(Window.TabHolder:GetPropertyChangedSignal("CanvasPosition"), function()
		LastValue = TabModule:GetCurrentTabPos() + 16
		LastTime = 0
		Window.SelectorPosMotor:setGoal(Instant(TabModule:GetCurrentTabPos()))
	end)

	return Window
end
end
modules[nodes["Creator"]] = function(script, require)
local Root = script.Parent
local Themes = require(Root.Themes)
local Flipper = require(Root.Packages.Flipper)

local Creator: any = {
	Registry = setmetatable({}, { __mode = "k" }),
	Signals = {},
	TransparencyMotors = {},
	DefaultProperties = {
		ScreenGui = {
			ResetOnSpawn = false,
			ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		},
		Frame = {
			BackgroundColor3 = Color3.new(1, 1, 1),
			BorderColor3 = Color3.new(0, 0, 0),
			BorderSizePixel = 0,
		},
		ScrollingFrame = {
			BackgroundColor3 = Color3.new(1, 1, 1),
			BorderColor3 = Color3.new(0, 0, 0),
			ScrollBarImageColor3 = Color3.new(0, 0, 0),
		},
		TextLabel = {
			BackgroundColor3 = Color3.new(1, 1, 1),
			BorderColor3 = Color3.new(0, 0, 0),
			Font = Enum.Font.SourceSans,
			Text = "",
			TextColor3 = Color3.new(0, 0, 0),
			BackgroundTransparency = 1,
			TextSize = 14,
		},
		TextButton = {
			BackgroundColor3 = Color3.new(1, 1, 1),
			BorderColor3 = Color3.new(0, 0, 0),
			AutoButtonColor = false,
			Font = Enum.Font.SourceSans,
			Text = "",
			TextColor3 = Color3.new(0, 0, 0),
			TextSize = 14,
		},
		TextBox = {
			BackgroundColor3 = Color3.new(1, 1, 1),
			BorderColor3 = Color3.new(0, 0, 0),
			ClearTextOnFocus = false,
			Font = Enum.Font.SourceSans,
			Text = "",
			TextColor3 = Color3.new(0, 0, 0),
			TextSize = 14,
		},
		ImageLabel = {
			BackgroundTransparency = 1,
			BackgroundColor3 = Color3.new(1, 1, 1),
			BorderColor3 = Color3.new(0, 0, 0),
			BorderSizePixel = 0,
		},
		ImageButton = {
			BackgroundColor3 = Color3.new(1, 1, 1),
			BorderColor3 = Color3.new(0, 0, 0),
			AutoButtonColor = false,
		},
		CanvasGroup = {
			BackgroundColor3 = Color3.new(1, 1, 1),
			BorderColor3 = Color3.new(0, 0, 0),
			BorderSizePixel = 0,
		},
	},
}

local function ApplyCustomProps(Object, Props)
	if Props.ThemeTag then
		Creator.AddThemeObject(Object, Props.ThemeTag)
	end
end

function Creator.AddSignal(Signal, Function)
	local connection = Signal:Connect(Function)
	table.insert(Creator.Signals, connection)
	return connection
end

function Creator.Disconnect()
	for Idx = #Creator.Signals, 1, -1 do
		local Connection = table.remove(Creator.Signals, Idx)
		Connection:Disconnect()
	end
	Flipper.stopAll()
	table.clear(Creator.Registry)
	table.clear(Creator.TransparencyMotors)
end

function Creator.GetThemeProperty(Property)
	if Themes[require(Root).Theme][Property] then
		return Themes[require(Root).Theme][Property]
	end
	return Themes["Dark"][Property]
end

function Creator.UpdateTheme()
	for Instance, Object in next, Creator.Registry do
		for Property, ColorIdx in next, Object.Properties do
			Instance[Property] = Creator.GetThemeProperty(ColorIdx)
		end
	end

	for _, Motor in next, Creator.TransparencyMotors do
		Motor:setGoal(Flipper.Instant.new(Creator.GetThemeProperty("ElementTransparency")))
	end
end

function Creator.AddThemeObject(Object, Properties)
	local Idx = #Creator.Registry + 1
	local Data: any = {
		Object = Object,
		Properties = Properties,
		Idx = Idx,
	}

	Creator.Registry[Object] = Data
	for Property, ColorIdx in next, Properties do
		Object[Property] = Creator.GetThemeProperty(ColorIdx)
	end
	return Object
end

function Creator.OverrideTag(Object, Properties)
	Creator.Registry[Object].Properties = Properties
	Creator.UpdateTheme()
end

function Creator.New(Name, Properties, Children)
	local Object = Instance.new(Name)

	-- Default properties
	for Name, Value in next, Creator.DefaultProperties[Name] or {} do
		Object[Name] = Value
	end

	-- Properties
	for Name, Value in next, Properties or {} do
		if Name ~= "ThemeTag" then
			Object[Name] = Value
		end
	end

	-- Children
	for _, Child in next, Children or {} do
		Child.Parent = Object
	end

	ApplyCustomProps(Object, Properties)
	return Object
end

function Creator.SpringMotor(Initial, Instance, Prop, IgnoreDialogCheck, ResetOnThemeChange)
	IgnoreDialogCheck = IgnoreDialogCheck or false
	ResetOnThemeChange = ResetOnThemeChange or false
	local Motor = Flipper.SingleMotor.new(Initial)
	Motor:onStep(function(value)
		Instance[Prop] = value
	end)

	if ResetOnThemeChange then
		table.insert(Creator.TransparencyMotors, Motor)
	end

	local function SetValue(Value, Ignore)
		Ignore = Ignore or false
		if not IgnoreDialogCheck then
			if not Ignore then
				if Prop == "BackgroundTransparency" and require(Root).DialogOpen then
					return
				end
			end
		end
		Motor:setGoal(Flipper.Spring.new(Value, { frequency = 8 }))
	end

	return Motor, SetValue
end

return Creator
end
modules[nodes["Elements/Button"]] = function(script, require)
local Root = script.Parent.Parent
local Creator = require(Root.Creator)

local New = Creator.New
local Components = Root.Components

local Element: any = {}
Element.__index = Element
Element.__type = "Button"

function Element:New(Config)
	assert(Config.Title, "Button - Missing Title")
	Config.Callback = Config.Callback or function() end

	local ButtonFrame = require(Components.Element)(Config.Title, Config.Description, self.Container, true)
	ButtonFrame.TitleLabel.Size = UDim2.new(1, -40, 0, 14)

	local ButtonIco = New("ImageLabel", {
		Image = "rbxassetid://10709791437",
		Size = UDim2.fromOffset(16, 16),
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -10, 0.5, 0),
		BackgroundTransparency = 1,
		Parent = ButtonFrame.Frame,
		ThemeTag = {
			ImageColor3 = "Text",
		},
	})

	Creator.AddSignal(ButtonFrame.Frame.Activated, function()
		self.Library:SafeCallback(Config.Callback)
	end)

	return ButtonFrame
end

return Element
end
modules[nodes["Elements/Colorpicker"]] = function(script, require)
local TouchInputService = game:GetService("TouchInputService")
local Players = game:GetService("Players")

local LocalPlayer = Players.LocalPlayer

local Root = script.Parent.Parent
local Creator = require(Root.Creator)

local New = Creator.New
local Components = Root.Components

local Element: any = {}
Element.__index = Element
Element.__type = "Colorpicker"

function Element:New(Idx, Config)
	local Library = self.Library
	assert(Config.Title, "Colorpicker - Missing Title")
	assert(Config.Default, "AddColorPicker: Missing default value.")

	local Colorpicker: any = {
		Value = Config.Default,
		Transparency = Config.Transparency or 0,
		Type = "Colorpicker",
		Title = type(Config.Title) == "string" and Config.Title or "Colorpicker",
		Callback = Config.Callback or function(Color) end,
	}

	function Colorpicker:SetHSVFromRGB(Color)
		local H, S, V = Color3.toHSV(Color)
		Colorpicker.Hue = H
		Colorpicker.Sat = S
		Colorpicker.Vib = V
	end

	Colorpicker:SetHSVFromRGB(Colorpicker.Value)

	local ColorpickerFrame = require(Components.Element)(Config.Title, Config.Description, self.Container, true)
	ColorpickerFrame.TitleLabel.Size = UDim2.new(1, -60, 0, 14)

	Colorpicker.SetTitle = ColorpickerFrame.SetTitle
	Colorpicker.SetDesc = ColorpickerFrame.SetDesc

	local DisplayFrameColor = New("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Colorpicker.Value,
		Parent = ColorpickerFrame.Frame,
	}, {
		New("UICorner", {
			CornerRadius = UDim.new(0, 4),
		}),
	})

	local DisplayFrame = New("ImageLabel", {
		Size = UDim2.fromOffset(26, 26),
		Position = UDim2.new(1, -10, 0.5, 0),
		AnchorPoint = Vector2.new(1, 0.5),
		Parent = ColorpickerFrame.Frame,
		Image = "http://www.roblox.com/asset/?id=14204231522",
		ImageTransparency = 0.45,
		ScaleType = Enum.ScaleType.Tile,
		TileSize = UDim2.fromOffset(40, 40),
	}, {
		New("UICorner", {
			CornerRadius = UDim.new(0, 4),
		}),
		DisplayFrameColor,
	})

	local function CreateColorDialog()
		local Dialog = require(Components.Dialog):Create()
		Dialog.Title.Text = Colorpicker.Title
		Dialog.Root.Size = UDim2.fromOffset(Config.Transparency and 480 or 430, 330)

		local Hue, Sat, Vib = Colorpicker.Hue, Colorpicker.Sat, Colorpicker.Vib
		local Transparency = Colorpicker.Transparency

		local function CreateInput()
			local Box = require(Components.Textbox)()
			Box.Frame.Parent = Dialog.Root
			Box.Frame.Size = UDim2.new(0, 90, 0, 32)

			return Box
		end

		local function CreateInputLabel(Text, Pos)
			return New("TextLabel", {
				FontFace = Font.new(
					"rbxasset://fonts/families/GothamSSm.json",
					Enum.FontWeight.Medium,
					Enum.FontStyle.Normal
				),
				Text = Text,
				TextColor3 = Color3.fromRGB(240, 240, 240),
				TextSize = 13,
				TextXAlignment = Enum.TextXAlignment.Left,
				Size = UDim2.new(1, 0, 0, 32),
				Position = Pos,
				BackgroundTransparency = 1,
				Parent = Dialog.Root,
				ThemeTag = {
					TextColor3 = "Text",
				},
			})
		end

		local function GetRGB()
			local Value = Color3.fromHSV(Hue, Sat, Vib)
			return { R = math.floor(Value.r * 255), G = math.floor(Value.g * 255), B = math.floor(Value.b * 255) }
		end

		local SatCursor = New("ImageLabel", {
			Size = UDim2.new(0, 18, 0, 18),
			ScaleType = Enum.ScaleType.Fit,
			AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundTransparency = 1,
			Image = "http://www.roblox.com/asset/?id=4805639000",
		})

		local SatVibMap = New("ImageLabel", {
			Size = UDim2.fromOffset(180, 160),
			Position = UDim2.fromOffset(20, 55),
			Image = "rbxassetid://4155801252",
			BackgroundColor3 = Colorpicker.Value,
			BackgroundTransparency = 0,
			Parent = Dialog.Root,
		}, {
			New("UICorner", {
				CornerRadius = UDim.new(0, 4),
			}),
			SatCursor,
		})

		local OldColorFrame = New("Frame", {
			BackgroundColor3 = Colorpicker.Value,
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = Colorpicker.Transparency,
		}, {
			New("UICorner", {
				CornerRadius = UDim.new(0, 4),
			}),
		})

		local OldColorFrameChecker = New("ImageLabel", {
			Image = "http://www.roblox.com/asset/?id=14204231522",
			ImageTransparency = 0.45,
			ScaleType = Enum.ScaleType.Tile,
			TileSize = UDim2.fromOffset(40, 40),
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(112, 220),
			Size = UDim2.fromOffset(88, 24),
			Parent = Dialog.Root,
		}, {
			New("UICorner", {
				CornerRadius = UDim.new(0, 4),
			}),
			New("UIStroke", {
				Thickness = 2,
				Transparency = 0.75,
			}),
			OldColorFrame,
		})

		local DialogDisplayFrame = New("Frame", {
			BackgroundColor3 = Colorpicker.Value,
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 0,
		}, {
			New("UICorner", {
				CornerRadius = UDim.new(0, 4),
			}),
		})

		local DialogDisplayFrameChecker = New("ImageLabel", {
			Image = "http://www.roblox.com/asset/?id=14204231522",
			ImageTransparency = 0.45,
			ScaleType = Enum.ScaleType.Tile,
			TileSize = UDim2.fromOffset(40, 40),
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(20, 220),
			Size = UDim2.fromOffset(88, 24),
			Parent = Dialog.Root,
		}, {
			New("UICorner", {
				CornerRadius = UDim.new(0, 4),
			}),
			New("UIStroke", {
				Thickness = 2,
				Transparency = 0.75,
			}),
			DialogDisplayFrame,
		})

		local SequenceTable: any = {}

		for Color = 0, 1, 0.1 do
			table.insert(SequenceTable, ColorSequenceKeypoint.new(Color, Color3.fromHSV(Color, 1, 1)))
		end

		local HueSliderGradient = New("UIGradient", {
			Color = ColorSequence.new(SequenceTable),
			Rotation = 90,
		})

		local HueDragHolder = New("Frame", {
			Size = UDim2.new(1, 0, 1, -10),
			Position = UDim2.fromOffset(0, 5),
			BackgroundTransparency = 1,
		})

		local HueDrag = New("ImageLabel", {
			Size = UDim2.fromOffset(14, 14),
			Image = "http://www.roblox.com/asset/?id=12266946128",
			Parent = HueDragHolder,
			ThemeTag = {
				ImageColor3 = "DialogInput",
			},
		})

		local HueSlider = New("Frame", {
			Size = UDim2.fromOffset(12, 190),
			Position = UDim2.fromOffset(220, 55),
			Parent = Dialog.Root,
		}, {
			New("UICorner", {
				CornerRadius = UDim.new(1, 0),
			}),
			HueSliderGradient,
			HueDragHolder,
		})

		local HexInput = CreateInput()
		HexInput.Frame.Position = UDim2.fromOffset(Config.Transparency and 314 or 270, 55)
		CreateInputLabel("Hex", UDim2.fromOffset(Config.Transparency and 414 or 370, 55))

		local RedInput = CreateInput()
		RedInput.Frame.Position = UDim2.fromOffset(Config.Transparency and 314 or 270, 95)
		CreateInputLabel("Red", UDim2.fromOffset(Config.Transparency and 414 or 370, 95))

		local GreenInput = CreateInput()
		GreenInput.Frame.Position = UDim2.fromOffset(Config.Transparency and 314 or 270, 135)
		CreateInputLabel("Green", UDim2.fromOffset(Config.Transparency and 414 or 370, 135))

		local BlueInput = CreateInput()
		BlueInput.Frame.Position = UDim2.fromOffset(Config.Transparency and 314 or 270, 175)
		CreateInputLabel("Blue", UDim2.fromOffset(Config.Transparency and 414 or 370, 175))

		local AlphaInput
		if Config.Transparency then
			AlphaInput = CreateInput()
			AlphaInput.Frame.Position = UDim2.fromOffset(314, 215)
			CreateInputLabel("Alpha", UDim2.fromOffset(414, 215))
		end

		local TransparencySlider, TransparencyDrag, TransparencyColor
		if Config.Transparency then
			local TransparencyDragHolder = New("Frame", {
				Size = UDim2.new(1, 0, 1, -10),
				Position = UDim2.fromOffset(0, 5),
				BackgroundTransparency = 1,
			})

			TransparencyDrag = New("ImageLabel", {
				Size = UDim2.fromOffset(14, 14),
				Image = "http://www.roblox.com/asset/?id=12266946128",
				Parent = TransparencyDragHolder,
				ThemeTag = {
					ImageColor3 = "DialogInput",
				},
			})

			TransparencyColor = New("Frame", {
				Size = UDim2.fromScale(1, 1),
			}, {
				New("UIGradient", {
					Transparency = NumberSequence.new({
						NumberSequenceKeypoint.new(0, 0),
						NumberSequenceKeypoint.new(1, 1),
					}),
					Rotation = 270,
				}),
				New("UICorner", {
					CornerRadius = UDim.new(1, 0),
				}),
			})

			TransparencySlider = New("Frame", {
				Size = UDim2.fromOffset(12, 190),
				Position = UDim2.fromOffset(268, 55),
				Parent = Dialog.Root,
				BackgroundTransparency = 1,
			}, {
				New("UICorner", {
					CornerRadius = UDim.new(1, 0),
				}),
				New("ImageLabel", {
					Image = "http://www.roblox.com/asset/?id=14204231522",
					ImageTransparency = 0.45,
					ScaleType = Enum.ScaleType.Tile,
					TileSize = UDim2.fromOffset(40, 40),
					BackgroundTransparency = 1,
					Size = UDim2.fromScale(1, 1),
					Parent = Dialog.Root,
				}, {
					New("UICorner", {
						CornerRadius = UDim.new(1, 0),
					}),
				}),
				TransparencyColor,
				TransparencyDragHolder,
			})
		end

		local function Display()
			SatVibMap.BackgroundColor3 = Color3.fromHSV(Hue, 1, 1)
			HueDrag.Position = UDim2.new(0, -1, Hue, -6)
			SatCursor.Position = UDim2.new(Sat, 0, 1 - Vib, 0)
			DialogDisplayFrame.BackgroundColor3 = Color3.fromHSV(Hue, Sat, Vib)

			HexInput.Input.Text = "#" .. Color3.fromHSV(Hue, Sat, Vib):ToHex()
			RedInput.Input.Text = GetRGB()["R"]
			GreenInput.Input.Text = GetRGB()["G"]
			BlueInput.Input.Text = GetRGB()["B"]

			if Config.Transparency then
				TransparencyColor.BackgroundColor3 = Color3.fromHSV(Hue, Sat, Vib)
				DialogDisplayFrame.BackgroundTransparency = Transparency
				TransparencyDrag.Position = UDim2.new(0, -1, 1 - Transparency, -6)
				AlphaInput.Input.Text = require(Root):Round((1 - Transparency) * 100, 0) .. "%"
			end
		end

		Creator.AddSignal(HexInput.Input.FocusLost, function()
			do
				local Success, Result = pcall(Color3.fromHex, HexInput.Input.Text)
				if Success and typeof(Result) == "Color3" then
					Hue, Sat, Vib = Color3.toHSV(Result)
				end
			end
			Display()
		end)

		Creator.AddSignal(RedInput.Input.FocusLost, function()
			do
				local CurrentColor = GetRGB()
				local Success, Result = pcall(Color3.fromRGB, RedInput.Input.Text, CurrentColor["G"], CurrentColor["B"])
				if Success and typeof(Result) == "Color3" then
					if tonumber(RedInput.Input.Text) <= 255 then
						Hue, Sat, Vib = Color3.toHSV(Result)
					end
				end
			end
			Display()
		end)

		Creator.AddSignal(GreenInput.Input.FocusLost, function()
			do
				local CurrentColor = GetRGB()
				local Success, Result =
					pcall(Color3.fromRGB, CurrentColor["R"], GreenInput.Input.Text, CurrentColor["B"])
				if Success and typeof(Result) == "Color3" then
					if tonumber(GreenInput.Input.Text) <= 255 then
						Hue, Sat, Vib = Color3.toHSV(Result)
					end
				end
			end
			Display()
		end)

		Creator.AddSignal(BlueInput.Input.FocusLost, function()
			do
				local CurrentColor = GetRGB()
				local Success, Result =
					pcall(Color3.fromRGB, CurrentColor["R"], CurrentColor["G"], BlueInput.Input.Text)
				if Success and typeof(Result) == "Color3" then
					if tonumber(BlueInput.Input.Text) <= 255 then
						Hue, Sat, Vib = Color3.toHSV(Result)
					end
				end
			end
			Display()
		end)

		if Config.Transparency then
			Creator.AddSignal(AlphaInput.Input.FocusLost, function()
				do
					pcall(function()
						local Value = tonumber(AlphaInput.Input.Text)
						if Value >= 0 and Value <= 100 then
							Transparency = 1 - Value * 0.01
						end
					end)
				end
				Display()
			end)
		end

		local Touch = require(Root.Components.TouchGesture)
		Touch.Bind(SatVibMap,nil,"Both",function(position)
			Sat=math.clamp((position.X-SatVibMap.AbsolutePosition.X)/math.max(1,SatVibMap.AbsoluteSize.X),0,1)
			Vib=1-math.clamp((position.Y-SatVibMap.AbsolutePosition.Y)/math.max(1,SatVibMap.AbsoluteSize.Y),0,1)
			Display()
		end)
		local function bindStrip(strip,callback)
			local target=New("Frame",{Name="MzpColorTouch",Size=UDim2.new(0,44,1,0),
				AnchorPoint=Vector2.new(0.5,0),Position=UDim2.fromScale(0.5,0),BackgroundTransparency=1,Parent=strip})
			Touch.Bind(target,nil,"Both",function(position)
				callback(math.clamp((position.Y-strip.AbsolutePosition.Y)/math.max(1,strip.AbsoluteSize.Y),0,1))
				Display()
			end)
		end
		bindStrip(HueSlider,function(value) Hue=value end)
		if Config.Transparency then bindStrip(TransparencySlider,function(value) Transparency=1-value end) end

		Display()

		Dialog:Button("确定", function()
			Colorpicker:SetValue({ Hue, Sat, Vib }, Transparency)
		end)
		Dialog:Button("取消")
		Dialog:Open()
	end

	function Colorpicker:Display()
		Colorpicker.Value = Color3.fromHSV(Colorpicker.Hue, Colorpicker.Sat, Colorpicker.Vib)

		DisplayFrameColor.BackgroundColor3 = Colorpicker.Value
		DisplayFrameColor.BackgroundTransparency = Colorpicker.Transparency

		Element.Library:SafeCallback(Colorpicker.Callback, Colorpicker.Value)
		Element.Library:SafeCallback(Colorpicker.Changed, Colorpicker.Value)
	end

	function Colorpicker:SetValue(HSV, Transparency)
		local Color = Color3.fromHSV(HSV[1], HSV[2], HSV[3])

		Colorpicker.Transparency = Transparency or 0
		Colorpicker:SetHSVFromRGB(Color)
		Colorpicker:Display()
	end

	function Colorpicker:SetValueRGB(Color, Transparency)
		Colorpicker.Transparency = Transparency or 0
		Colorpicker:SetHSVFromRGB(Color)
		Colorpicker:Display()
	end

	function Colorpicker:OnChanged(Func)
		Colorpicker.Changed = Func
		Func(Colorpicker.Value)
	end

	function Colorpicker:Destroy()
		ColorpickerFrame:Destroy()
		Library.Options[Idx] = nil
	end

	Creator.AddSignal(ColorpickerFrame.Frame.Activated, function()
		CreateColorDialog()
	end)

	Colorpicker:Display()

	Library.Options[Idx] = Colorpicker
	return Colorpicker
end

return Element
end
modules[nodes["Elements/Dropdown"]] = function(script, require)
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local Workspace = game:GetService("Workspace")

local Root = script.Parent.Parent
local Creator = require(Root.Creator)
local Flipper = require(Root.Packages.Flipper)

local New = Creator.New
local Components = Root.Components

local Element: any = {}
Element.__index = Element
Element.__type = "Dropdown"

function Element:New(Idx, Config)
	local Library = self.Library

	local Dropdown: any = {
		Values = Config.Values,
		Value = Config.Default,
		Multi = Config.Multi,
		Buttons = {},
		Opened = false,
		Type = "Dropdown",
		Callback = Config.Callback or function() end,
	}

	local DropdownFrame = require(Components.Element)(Config.Title, Config.Description, self.Container, false)
	DropdownFrame.DescLabel.Size = UDim2.new(1, -170, 0, 14)

	function Dropdown:Reflow()
		local stacked=Library.TouchLayout or DropdownFrame.Frame.AbsoluteSize.X<500
		local reserve=stacked and 0 or 170
		DropdownFrame.TitleLabel.Size=UDim2.new(1,-reserve,0,14)
		DropdownFrame.DescLabel.Size=UDim2.new(1,-reserve,0,14)
		DropdownFrame.LabelHolder.UIPadding.PaddingBottom=UDim.new(0,stacked and 62 or 13)
	end
	Dropdown.SetTitle = DropdownFrame.SetTitle
	Dropdown.SetDesc = DropdownFrame.SetDesc

	local DropdownDisplay = New("TextLabel", {
		FontFace = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Regular, Enum.FontStyle.Normal),
		Text = "Value",
		TextColor3 = Color3.fromRGB(240, 240, 240),
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, -30, 0, 14),
		Position = UDim2.new(0, 8, 0.5, 0),
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = Color3.fromRGB(255, 255, 255),
		BackgroundTransparency = 1,
		TextTruncate = Enum.TextTruncate.AtEnd,
		ThemeTag = {
			TextColor3 = "Text",
		},
	})

	local DropdownIco = New("ImageLabel", {
		Image = "rbxassetid://10709790948",
		Size = UDim2.fromOffset(16, 16),
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -8, 0.5, 0),
		BackgroundTransparency = 1,
		ThemeTag = {
			ImageColor3 = "SubText",
		},
	})

	local DropdownInner = New("TextButton", {
		Size = UDim2.fromOffset(160, 30),
		Position = UDim2.new(1, -10, 0.5, 0),
		AnchorPoint = Vector2.new(1, 0.5),
		BackgroundTransparency = 0.9,
		Parent = DropdownFrame.Frame,
		ThemeTag = {
			BackgroundColor3 = "DropdownFrame",
		},
	}, {
		New("UICorner", {
			CornerRadius = UDim.new(0, 5),
		}),
		New("UIStroke", {
			Transparency = 0.5,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			ThemeTag = {
				Color = "InElementBorder",
			},
		}),
		DropdownIco,
		DropdownDisplay,
	})

	local baseReflow=Dropdown.Reflow
	function Dropdown:Reflow()
		baseReflow(self)
		local stacked=Library.TouchLayout or DropdownFrame.Frame.AbsoluteSize.X<500
		DropdownInner.Size=stacked and UDim2.new(1,-20,0,44) or UDim2.fromOffset(160,30)
		DropdownInner.Position=stacked and UDim2.new(1,-10,1,-32) or UDim2.new(1,-10,0.5,0)
	end
	Creator.AddSignal(DropdownFrame.Frame:GetPropertyChangedSignal("AbsoluteSize"),function() Dropdown:Reflow() end)
	Dropdown:Reflow()
	local DropdownListLayout = New("UIListLayout", {
		Padding = UDim.new(0, 3),
	})

	local DropdownScrollFrame = New("ScrollingFrame", {
		Size = UDim2.new(1, -5, 1, -10),
		Position = UDim2.fromOffset(5, 5),
		BackgroundTransparency = 1,
		BottomImage = "rbxassetid://6889812791",
		MidImage = "rbxassetid://6889812721",
		TopImage = "rbxassetid://6276641225",
		ScrollBarImageColor3 = Color3.fromRGB(255, 255, 255),
		ScrollBarImageTransparency = 0.95,
		ScrollBarThickness = 6,
		Active = true,
		ScrollingEnabled = true,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		BorderSizePixel = 0,
		CanvasSize = UDim2.fromScale(0, 0),
	}, {
		DropdownListLayout,
	})

	local DropdownHolderFrame = New("Frame", {
		Size = UDim2.fromScale(1, 0.6),
		ThemeTag = {
			BackgroundColor3 = "DropdownHolder",
		},
	}, {
		DropdownScrollFrame,
		New("UICorner", {
			CornerRadius = UDim.new(0, 7),
		}),
		New("UIStroke", {
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			ThemeTag = {
				Color = "DropdownBorder",
			},
		}),
		New("ImageLabel", {
			BackgroundTransparency = 1,
			Image = "http://www.roblox.com/asset/?id=5554236805",
			ScaleType = Enum.ScaleType.Slice,
			SliceCenter = Rect.new(23, 23, 277, 277),
			Size = UDim2.fromScale(1, 1) + UDim2.fromOffset(30, 30),
			Position = UDim2.fromOffset(-15, -15),
			ImageColor3 = Color3.fromRGB(0, 0, 0),
			ImageTransparency = 0.1,
		}),
	})

	local DropdownHolderCanvas = New("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(170, 300),
		Parent = self.Library.GUI,
		ZIndex = 50,
		Visible = false,
	}, {
		DropdownHolderFrame,
		New("UISizeConstraint", {
			MinSize = Vector2.new(100, 0),
		}),
	})
	table.insert(Library.OpenFrames, DropdownHolderCanvas)

	local function RecalculateListPosition()
		local camera = Workspace.CurrentCamera
		if not camera then return end
		local inset, bottom = GuiService:GetGuiInset()
		local origin = Library.GUI.IgnoreGuiInset and Vector2.zero or inset
		local minimum = inset - origin + Vector2.new(8,8)
		local maximum = camera.ViewportSize - bottom - origin - Vector2.new(8,8)
		local anchor = DropdownInner.AbsolutePosition - origin
		local extent = DropdownHolderCanvas.AbsoluteSize
		local x = math.clamp(anchor.X,minimum.X,math.max(minimum.X,maximum.X-extent.X))
		local below = anchor.Y + DropdownInner.AbsoluteSize.Y + 4
		local y = below + extent.Y <= maximum.Y and below or anchor.Y - extent.Y - 4
		DropdownHolderCanvas.Position = UDim2.fromOffset(x,math.clamp(y,minimum.Y,math.max(minimum.Y,maximum.Y-extent.Y)))
	end

	local ListSizeX = 0
	local function RecalculateListSize()
		local camera = Workspace.CurrentCamera
		local viewport = camera and camera.ViewportSize or Vector2.new(800,600)
		local inset,bottom = GuiService:GetGuiInset()
		local width = math.min(math.max(170,ListSizeX,DropdownInner.AbsoluteSize.X),math.max(100,viewport.X-inset.X-bottom.X-16))
		local height = math.min(DropdownListLayout.AbsoluteContentSize.Y+10,Library.TouchLayout and 350 or 392,math.max(80,viewport.Y-inset.Y-bottom.Y-32))
		DropdownHolderCanvas.Size = UDim2.fromOffset(width,height)
		RecalculateListPosition()
	end

	local function RecalculateCanvasSize()
		DropdownScrollFrame.CanvasSize = UDim2.fromOffset(0, DropdownListLayout.AbsoluteContentSize.Y)
	end

	RecalculateListPosition()
	RecalculateListSize()

	Creator.AddSignal(DropdownInner:GetPropertyChangedSignal("AbsolutePosition"), RecalculateListPosition)

	Creator.AddSignal(DropdownInner.Activated, function()
		Dropdown:Open()
	end)

	Creator.AddSignal(UserInputService.InputBegan, function(Input)
		if not Dropdown.Opened then return end
		if Input.UserInputType ~= Enum.UserInputType.MouseButton1 and Input.UserInputType ~= Enum.UserInputType.Touch then return end
		local position = Input.Position
		local function inside(object)
			local p,s=object.AbsolutePosition,object.AbsoluteSize
			return position.X>=p.X and position.X<=p.X+s.X and position.Y>=p.Y and position.Y<=p.Y+s.Y
		end
		if not inside(DropdownHolderCanvas) and not inside(DropdownInner) then Dropdown:Close() end
	end)

	function Dropdown:Open()
		require(Root.Components.TouchGesture).Cancel()
		for _, other in Library.Options do
			if other ~= self and other.Type == "Dropdown" and other.Opened then other:Close() end
		end
		RecalculateListSize()
		Dropdown.Opened = true
		DropdownHolderCanvas.Visible = true
		TweenService:Create(
			DropdownHolderFrame,
			TweenInfo.new(0.2, Enum.EasingStyle.Quart, Enum.EasingDirection.Out),
			{ Size = UDim2.fromScale(1, 1) }
		):Play()
	end

	function Dropdown:Close()
		Dropdown.Opened = false
		DropdownHolderFrame.Size = UDim2.fromScale(1, 0.6)
		DropdownHolderCanvas.Visible = false
	end

	function Dropdown:Display()
		local Values = Dropdown.Values
		local Str = ""

		if Config.Multi then
			for Idx, Value in next, Values do
				if Dropdown.Value[Value] then
					Str = Str .. Value .. ", "
				end
			end
			Str = Str:sub(1, #Str - 2)
		else
			Str = Dropdown.Value or ""
		end

		DropdownDisplay.Text = (Str == "" and "--" or Str)
	end

	function Dropdown:GetActiveValues()
		if Config.Multi then
			local T: any = {}

			for Value, Bool in next, Dropdown.Value do
				table.insert(T, Value)
			end

			return T
		else
			return Dropdown.Value and 1 or 0
		end
	end

	function Dropdown:BuildDropdownList()
		local Values = Dropdown.Values
		local Buttons: any = {}

		for _, Element in next, DropdownScrollFrame:GetChildren() do
			if not Element:IsA("UIListLayout") then
				Element:Destroy()
			end
		end

		local Count = 0

		for Idx, Value in next, Values do
			local Table: any = {}

			Count = Count + 1

			local ButtonSelector = New("Frame", {
				Size = UDim2.fromOffset(4, 14),
				BackgroundColor3 = Color3.fromRGB(76, 194, 255),
				Position = UDim2.fromOffset(-1, 16),
				AnchorPoint = Vector2.new(0, 0.5),
				ThemeTag = {
					BackgroundColor3 = "Accent",
				},
			}, {
				New("UICorner", {
					CornerRadius = UDim.new(0, 2),
				}),
			})

			local ButtonLabel = New("TextLabel", {
				FontFace = Font.new("rbxasset://fonts/families/GothamSSm.json"),
				Text = Value,
				TextColor3 = Color3.fromRGB(200, 200, 200),
				TextSize = 13,
				TextXAlignment = Enum.TextXAlignment.Left,
				BackgroundColor3 = Color3.fromRGB(255, 255, 255),
				AutomaticSize = Enum.AutomaticSize.Y,
				BackgroundTransparency = 1,
				Size = UDim2.fromScale(1, 1),
				Position = UDim2.fromOffset(10, 0),
				Name = "ButtonLabel",
				ThemeTag = {
					TextColor3 = "Text",
				},
			})

			local Button = New("TextButton", {
				Size = UDim2.new(1, -5, 0, Library.TouchLayout and 44 or 32),
				BackgroundTransparency = 1,
				ZIndex = 23,
				Text = "",
				Parent = DropdownScrollFrame,
				ThemeTag = {
					BackgroundColor3 = "DropdownOption",
				},
			}, {
				ButtonSelector,
				ButtonLabel,
				New("UICorner", {
					CornerRadius = UDim.new(0, 6),
				}),
			})

			local Selected

			if Config.Multi then
				Selected = Dropdown.Value[Value]
			else
				Selected = Dropdown.Value == Value
			end

			local BackMotor, SetBackTransparency = Creator.SpringMotor(1, Button, "BackgroundTransparency")
			local SelMotor, SetSelTransparency = Creator.SpringMotor(1, ButtonSelector, "BackgroundTransparency")
			local SelectorSizeMotor = Flipper.SingleMotor.new(6)

			SelectorSizeMotor:onStep(function(value)
				ButtonSelector.Size = UDim2.new(0, 4, 0, value)
			end)

			Creator.AddSignal(Button.MouseEnter, function()
				SetBackTransparency(Selected and 0.85 or 0.89)
			end)
			Creator.AddSignal(Button.MouseLeave, function()
				SetBackTransparency(Selected and 0.89 or 1)
			end)
			Creator.AddSignal(Button.MouseButton1Down, function()
				SetBackTransparency(0.92)
			end)
			Creator.AddSignal(Button.MouseButton1Up, function()
				SetBackTransparency(Selected and 0.85 or 0.89)
			end)

			function Table:UpdateButton()
				if Config.Multi then
					Selected = Dropdown.Value[Value]
					if Selected then
						SetBackTransparency(0.89)
					end
				else
					Selected = Dropdown.Value == Value
					SetBackTransparency(Selected and 0.89 or 1)
				end

				SelectorSizeMotor:setGoal(Flipper.Spring.new(Selected and 14 or 6, { frequency = 6 }))
				SetSelTransparency(Selected and 0 or 1)
			end

			Creator.AddSignal(Button.Activated, function()
				do
					local Try = not Selected

					if Dropdown:GetActiveValues() == 1 and not Try and not Config.AllowNull then
					else
						if Config.Multi then
							Selected = Try
							Dropdown.Value[Value] = Selected and true or nil
						else
							Selected = Try
							Dropdown.Value = Selected and Value or nil

							for _, OtherButton in next, Buttons do
								OtherButton:UpdateButton()
							end
						end

						Table:UpdateButton()
						Dropdown:Display()

						Library:SafeCallback(Dropdown.Callback, Dropdown.Value)
						Library:SafeCallback(Dropdown.Changed, Dropdown.Value)
					end
				end
			end)

			Table:UpdateButton()
			Dropdown:Display()

			Buttons[Button] = Table
		end

		ListSizeX = 0
		for Button, Table in next, Buttons do
			if Button.ButtonLabel then
				if Button.ButtonLabel.TextBounds.X > ListSizeX then
					ListSizeX = Button.ButtonLabel.TextBounds.X
				end
			end
		end
		ListSizeX = ListSizeX + 30

		RecalculateCanvasSize()
		RecalculateListSize()
	end

	function Dropdown:SetValues(NewValues)
		if NewValues then
			Dropdown.Values = NewValues
		end

		Dropdown:BuildDropdownList()
	end

	function Dropdown:OnChanged(Func)
		Dropdown.Changed = Func
		Func(Dropdown.Value)
	end

	function Dropdown:SetValue(Val)
		if Dropdown.Multi then
			local nTable: any = {}

			for Value, Bool in next, Val do
				if table.find(Dropdown.Values, Value) then
					nTable[Value] = true
				end
			end

			Dropdown.Value = nTable
		else
			if not Val then
				Dropdown.Value = nil
			elseif table.find(Dropdown.Values, Val) then
				Dropdown.Value = Val
			end
		end

		Dropdown:BuildDropdownList()

		Library:SafeCallback(Dropdown.Callback, Dropdown.Value)
		Library:SafeCallback(Dropdown.Changed, Dropdown.Value)
	end

	function Dropdown:Destroy()
		DropdownFrame:Destroy()
		Library.Options[Idx] = nil
	end

	Dropdown:BuildDropdownList()
	Dropdown:Display()

	local Defaults: any = {}

	if type(Config.Default) == "string" then
		local Idx = table.find(Dropdown.Values, Config.Default)
		if Idx then
			table.insert(Defaults, Idx)
		end
	elseif type(Config.Default) == "table" then
		for _, Value in next, Config.Default do
			local Idx = table.find(Dropdown.Values, Value)
			if Idx then
				table.insert(Defaults, Idx)
			end
		end
	elseif type(Config.Default) == "number" and Dropdown.Values[Config.Default] ~= nil then
		table.insert(Defaults, Config.Default)
	end

	if next(Defaults) then
		for i = 1, #Defaults do
			local Index = Defaults[i]
			if Config.Multi then
				Dropdown.Value[Dropdown.Values[Index]] = true
			else
				Dropdown.Value = Dropdown.Values[Index]
			end

			if not Config.Multi then
				break
			end
		end

		Dropdown:BuildDropdownList()
		Dropdown:Display()
	end

	Library.Options[Idx] = Dropdown
	return Dropdown
end

return Element
end
modules[nodes["Elements"]] = function(script, require)
local Elements: any = {}

for _, Theme in next, script:GetChildren() do
	table.insert(Elements, require(Theme))
end

return Elements
end
modules[nodes["Elements/Input"]] = function(script, require)
local Root = script.Parent.Parent
local Creator = require(Root.Creator)

local New = Creator.New
local AddSignal = Creator.AddSignal
local Components = Root.Components

local Element: any = {}
Element.__index = Element
Element.__type = "Input"

function Element:New(Idx, Config)
	local Library = self.Library
	assert(Config.Title, "Input - Missing Title")
	Config.Callback = Config.Callback or function() end

	local Input: any = {
		Value = Config.Default or "",
		Numeric = Config.Numeric or false,
		Finished = Config.Finished or false,
		Callback = Config.Callback or function(Value) end,
		Type = "Input",
	}

	local InputFrame = require(Components.Element)(Config.Title, Config.Description, self.Container, false)

	Input.SetTitle = InputFrame.SetTitle
	Input.SetDesc = InputFrame.SetDesc

	local Textbox = require(Components.Textbox)(InputFrame.Frame, true)
	Textbox.Frame.Position = UDim2.new(1, -10, 0.5, 0)
	Textbox.Frame.AnchorPoint = Vector2.new(1, 0.5)
	Textbox.Frame.Size = UDim2.fromOffset(160, 30)
	Textbox.Input.Text = Config.Default or ""
	Textbox.Input.PlaceholderText = Config.Placeholder or ""

	local Box = Textbox.Input

	function Input:SetValue(Text)
		if Config.MaxLength and #Text > Config.MaxLength then
			Text = Text:sub(1, Config.MaxLength)
		end

		if Input.Numeric then
			if (not tonumber(Text)) and Text:len() > 0 then
				Text = Input.Value
			end
		end

		Input.Value = Text
		Box.Text = Text

		Library:SafeCallback(Input.Callback, Input.Value)
		Library:SafeCallback(Input.Changed, Input.Value)
	end

	if Input.Finished then
		AddSignal(Box.FocusLost, function(enter)
			if not enter then
				return
			end
			Input:SetValue(Box.Text)
		end)
	else
		AddSignal(Box:GetPropertyChangedSignal("Text"), function()
			Input:SetValue(Box.Text)
		end)
	end

	function Input:OnChanged(Func)
		Input.Changed = Func
		Func(Input.Value)
	end

	function Input:Destroy()
		InputFrame:Destroy()
		Library.Options[Idx] = nil
	end

	Library.Options[Idx] = Input
	return Input
end

return Element
end
modules[nodes["Elements/Keybind"]] = function(script, require)
local UserInputService = game:GetService("UserInputService")

local Root = script.Parent.Parent
local Creator = require(Root.Creator)

local New = Creator.New
local Components = Root.Components

local Element: any = {}
Element.__index = Element
Element.__type = "Keybind"

function Element:New(Idx, Config)
	local Library = self.Library
	assert(Config.Title, "KeyBind - Missing Title")
	assert(Config.Default, "KeyBind - Missing default value.")

	local Keybind: any = {
		Value = Config.Default,
		Toggled = false,
		Mode = Config.Mode or "Toggle",
		Type = "Keybind",
		Callback = Config.Callback or function(Value) end,
		ChangedCallback = Config.ChangedCallback or function(New) end,
	}

	local Picking = false

	local KeybindFrame = require(Components.Element)(Config.Title, Config.Description, self.Container, true)
	KeybindFrame.TitleLabel.Size = UDim2.new(1, -120, 0, 14)

	Keybind.SetTitle = KeybindFrame.SetTitle
	Keybind.SetDesc = KeybindFrame.SetDesc

	local KeybindDisplayLabel = New("TextLabel", {
		FontFace = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Regular, Enum.FontStyle.Normal),
		Text = Config.Default,
		TextColor3 = Color3.fromRGB(240, 240, 240),
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.new(0, 0, 0, 14),
		Position = UDim2.new(0, 0, 0.5, 0),
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = Color3.fromRGB(255, 255, 255),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundTransparency = 1,
		ThemeTag = {
			TextColor3 = "Text",
		},
	})

	local KeybindDisplayFrame = New("TextButton", {
		Size = UDim2.fromOffset(0, 30),
		Position = UDim2.new(1, -10, 0.5, 0),
		AnchorPoint = Vector2.new(1, 0.5),
		BackgroundTransparency = 0.9,
		Parent = KeybindFrame.Frame,
		AutomaticSize = Enum.AutomaticSize.X,
		ThemeTag = {
			BackgroundColor3 = "Keybind",
		},
	}, {
		New("UICorner", {
			CornerRadius = UDim.new(0, 5),
		}),
		New("UIPadding", {
			PaddingLeft = UDim.new(0, 8),
			PaddingRight = UDim.new(0, 8),
		}),
		New("UIStroke", {
			Transparency = 0.5,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			ThemeTag = {
				Color = "InElementBorder",
			},
		}),
		KeybindDisplayLabel,
	})

	function Keybind:GetState()
		if UserInputService:GetFocusedTextBox() and Keybind.Mode ~= "Always" then
			return false
		end

		if Keybind.Mode == "Always" then
			return true
		elseif Keybind.Mode == "Hold" then
			if Keybind.Value == "None" then
				return false
			end

			local Key = Keybind.Value

			if Key == "MouseLeft" or Key == "MouseRight" then
				return Key == "MouseLeft" and UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1)
					or Key == "MouseRight"
						and UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)
			else
				return UserInputService:IsKeyDown(Enum.KeyCode[Keybind.Value])
			end
		else
			return Keybind.Toggled
		end
	end

	function Keybind:SetValue(Key, Mode)
		Key = Key or Keybind.Value
		Mode = Mode or Keybind.Mode

		KeybindDisplayLabel.Text = Key
		Keybind.Value = Key
		Keybind.Mode = Mode
	end

	function Keybind:OnClick(Callback)
		Keybind.Clicked = Callback
	end

	function Keybind:OnChanged(Callback)
		Keybind.Changed = Callback
		Callback(Keybind.Value)
	end

	function Keybind:DoClick()
		Library:SafeCallback(Keybind.Callback, Keybind.Toggled)
		Library:SafeCallback(Keybind.Clicked, Keybind.Toggled)
	end

	function Keybind:Destroy()
		KeybindFrame:Destroy()
		Library.Options[Idx] = nil
	end

	Creator.AddSignal(KeybindDisplayFrame.InputBegan, function(Input)
		if
			Input.UserInputType == Enum.UserInputType.MouseButton1
			or Input.UserInputType == Enum.UserInputType.Touch
		then
			Picking = true
			KeybindDisplayLabel.Text = "..."

			wait(0.2)

			local Event
			Event = Creator.AddSignal(UserInputService.InputBegan, function(Input)
				local Key

				if Input.UserInputType == Enum.UserInputType.Keyboard then
					Key = Input.KeyCode.Name
				elseif Input.UserInputType == Enum.UserInputType.MouseButton1 then
					Key = "MouseLeft"
				elseif Input.UserInputType == Enum.UserInputType.MouseButton2 then
					Key = "MouseRight"
				end

				local EndedEvent
				EndedEvent = Creator.AddSignal(UserInputService.InputEnded, function(Input)
					if
						Input.KeyCode.Name == Key
						or Key == "MouseLeft" and Input.UserInputType == Enum.UserInputType.MouseButton1
						or Key == "MouseRight" and Input.UserInputType == Enum.UserInputType.MouseButton2
					then
						Picking = false

						KeybindDisplayLabel.Text = Key
						Keybind.Value = Key

						Library:SafeCallback(Keybind.ChangedCallback, Input.KeyCode or Input.UserInputType)
						Library:SafeCallback(Keybind.Changed, Input.KeyCode or Input.UserInputType)

						Event:Disconnect()
						EndedEvent:Disconnect()
					end
				end)
			end)
		end
	end)

	Creator.AddSignal(UserInputService.InputBegan, function(Input)
		if not Picking and not UserInputService:GetFocusedTextBox() then
			if Keybind.Mode == "Toggle" then
				local Key = Keybind.Value

				if Key == "MouseLeft" or Key == "MouseRight" then
					if
						Key == "MouseLeft" and Input.UserInputType == Enum.UserInputType.MouseButton1
						or Key == "MouseRight" and Input.UserInputType == Enum.UserInputType.MouseButton2
					then
						Keybind.Toggled = not Keybind.Toggled
						Keybind:DoClick()
					end
				elseif Input.UserInputType == Enum.UserInputType.Keyboard then
					if Input.KeyCode.Name == Key then
						Keybind.Toggled = not Keybind.Toggled
						Keybind:DoClick()
					end
				end
			end
		end
	end)

	Library.Options[Idx] = Keybind
	return Keybind
end

return Element
end
modules[nodes["Elements/Paragraph"]] = function(script, require)
local Root = script.Parent.Parent
local Components = Root.Components
local Flipper = require(Root.Packages.Flipper)
local Creator = require(Root.Creator)

local Paragraph: any = {}
Paragraph.__index = Paragraph
Paragraph.__type = "Paragraph"

function Paragraph:New(Config)
	assert(Config.Title, "Paragraph - Missing Title")
	Config.Content = Config.Content or ""

	local Paragraph = require(Components.Element)(Config.Title, Config.Content, self.Container, false)
	Paragraph.Frame.BackgroundTransparency = 0.92
	Paragraph.Border.Transparency = 0.6

	return Paragraph
end

return Paragraph
end
modules[nodes["Elements/Slider"]] = function(script, require)
local Root = script.Parent.Parent
local Creator = require(Root.Creator)
local Touch = require(Root.Components.TouchGesture)
local New = Creator.New
local Element: any = {}
Element.__index = Element
Element.__type = "Slider"

function Element:New(Idx, Config)
	local Library = self.Library
	assert(Config.Title and Config.Min and Config.Max and Config.Default ~= nil, "Slider - Missing settings")
	assert(Config.Max > Config.Min, "Slider - Invalid range")
	local Slider: any = {Value=nil, Min=Config.Min, Max=Config.Max, Rounding=Config.Rounding or 0,
		Callback=Config.Callback or function() end, Type="Slider"}
	local card = require(Root.Components.Element)(Config.Title, Config.Description, self.Container, false)
	card.Frame.Name = "MzpSlider_" .. Idx
	Slider.SetTitle = card.SetTitle
	Slider.SetDesc = card.SetDesc
	local dot = New("ImageLabel", {AnchorPoint=Vector2.new(0.5,0.5),
		Position=UDim2.fromScale(0,0.5), Size=UDim2.fromOffset(24,24), BackgroundTransparency=1,
		Image="http://www.roblox.com/asset/?id=12266946128", ThemeTag={ImageColor3="Accent"}})
	local fill = New("Frame", {Size=UDim2.fromScale(0,1), ThemeTag={BackgroundColor3="Accent"}}, {
		New("UICorner", {CornerRadius=UDim.new(1,0)})})
	local track = New("Frame", {Name="MzpSliderTrack", AnchorPoint=Vector2.new(1,0.5),
		Position=UDim2.new(1,-14,0.5,0), Size=UDim2.fromOffset(150,5),
		BackgroundTransparency=0.4, Parent=card.Frame, ThemeTag={BackgroundColor3="SliderRail"}}, {
		New("UICorner", {CornerRadius=UDim.new(1,0)}), fill, dot})
	local hit = New("Frame", {Name="MzpSliderTouch", Active=true, Size=UDim2.new(1,0,0,44),
		AnchorPoint=Vector2.new(0,0.5), Position=UDim2.fromScale(0,0.5),
		BackgroundTransparency=1, ZIndex=3, Parent=track})
	local valueBox = New("TextBox", {Name="MzpSliderValue", Size=UDim2.fromOffset(70,44),
		AnchorPoint=Vector2.new(1,0.5), Position=UDim2.new(1,-178,0.5,0),
		BackgroundTransparency=0.85, ClearTextOnFocus=false, Text="", TextSize=14,
		TextXAlignment=Enum.TextXAlignment.Center, FontFace=Font.new("rbxasset://fonts/families/GothamSSm.json"),
		Parent=card.Frame, ThemeTag={TextColor3="Text", BackgroundColor3="Element"}}, {
		New("UICorner", {CornerRadius=UDim.new(0,6)})})

	function Slider:Reflow()
		local stacked = Library.TouchLayout or card.Frame.AbsoluteSize.X < 500
		local reserve = stacked and 0 or 250
		card.TitleLabel.Size = UDim2.new(1,-reserve,0,14)
		card.DescLabel.Size = UDim2.new(1,-reserve,0,14)
		card.LabelHolder.UIPadding.PaddingBottom = UDim.new(0,stacked and 60 or 13)
		track.Size = stacked and UDim2.new(1,-112,0,5) or UDim2.fromOffset(150,5)
		track.AnchorPoint = Vector2.new(stacked and 0 or 1,0.5)
		track.Position = stacked and UDim2.new(0,18,1,-28) or UDim2.new(1,-14,0.5,0)
		valueBox.Position = stacked and UDim2.new(1,-10,1,-28) or UDim2.new(1,-178,0.5,0)
	end

	function Slider:OnChanged(fn)
		self.Changed=fn
		fn(self.Value)
	end
	function Slider:SetValue(value)
		if type(value)~="number" or value~=value or math.abs(value)==math.huge then return end
		local nextValue=Library:Round(math.clamp(value,self.Min,self.Max),self.Rounding)
		local changed=self.Value~=nextValue
		self.Value=nextValue
		local ratio=(nextValue-self.Min)/(self.Max-self.Min)
		dot.Position=UDim2.fromScale(ratio,0.5)
		fill.Size=UDim2.fromScale(ratio,1)
		if not valueBox:IsFocused() then valueBox.Text=tostring(nextValue) end
		if changed then
			Library:SafeCallback(self.Callback,nextValue)
			Library:SafeCallback(self.Changed,nextValue)
		end
	end
	Touch.Bind(hit,self.ScrollFrame,"X",function(position)
		if track.AbsoluteSize.X<=0 then return end
		local ratio=math.clamp((position.X-track.AbsolutePosition.X)/track.AbsoluteSize.X,0,1)
		Slider:SetValue(Slider.Min+(Slider.Max-Slider.Min)*ratio)
	end)
	Creator.AddSignal(valueBox.FocusLost,function()
		local value=tonumber(valueBox.Text)
		if value then Slider:SetValue(value) end
		valueBox.Text=tostring(Slider.Value)
	end)
	Creator.AddSignal(card.Frame:GetPropertyChangedSignal("AbsoluteSize"),function() Slider:Reflow() end)
	function Slider:Destroy()
		card:Destroy()
		Library.Options[Idx]=nil
	end
	Slider:Reflow()
	Slider:SetValue(Config.Default)
	Library.Options[Idx]=Slider
	return Slider
end
return Element
end
modules[nodes["Elements/Toggle"]] = function(script, require)
local TweenService = game:GetService("TweenService")
local Root = script.Parent.Parent
local Creator = require(Root.Creator)

local New = Creator.New
local Components = Root.Components

local Element: any = {}
Element.__index = Element
Element.__type = "Toggle"

function Element:New(Idx, Config)
	local Library = self.Library
	assert(Config.Title, "Toggle - Missing Title")

	local Toggle: any = {
		Value = Config.Default or false,
		Callback = Config.Callback or function(Value) end,
		Type = "Toggle",
	}

	local ToggleFrame = require(Components.Element)(Config.Title, Config.Description, self.Container, true)
	ToggleFrame.TitleLabel.Size = UDim2.new(1, -54, 0, 14)
	ToggleFrame.DescLabel.Size = UDim2.new(1, -54, 0, 14)

	Toggle.SetTitle = ToggleFrame.SetTitle
	Toggle.SetDesc = ToggleFrame.SetDesc

	local ToggleCircle = New("ImageLabel", {
		AnchorPoint = Vector2.new(0, 0.5),
		Size = UDim2.fromOffset(14, 14),
		Position = UDim2.new(0, 2, 0.5, 0),
		Image = "http://www.roblox.com/asset/?id=12266946128",
		ImageTransparency = 0.5,
		ThemeTag = {
			ImageColor3 = "ToggleSlider",
		},
	})

	local ToggleBorder = New("UIStroke", {
		Transparency = 0.5,
		ThemeTag = {
			Color = "ToggleSlider",
		},
	})

	local ToggleSlider = New("Frame", {
		Size = UDim2.fromOffset(36, 18),
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -10, 0.5, 0),
		Parent = ToggleFrame.Frame,
		BackgroundTransparency = 1,
		ThemeTag = {
			BackgroundColor3 = "Accent",
		},
	}, {
		New("UICorner", {
			CornerRadius = UDim.new(0, 9),
		}),
		ToggleBorder,
		ToggleCircle,
	})

	function Toggle:OnChanged(Func)
		Toggle.Changed = Func
		Func(Toggle.Value)
	end

	function Toggle:SetValue(Value)
		Value = not not Value
		Toggle.Value = Value

		Creator.OverrideTag(ToggleBorder, { Color = Toggle.Value and "Accent" or "ToggleSlider" })
		Creator.OverrideTag(ToggleCircle, { ImageColor3 = Toggle.Value and "ToggleToggled" or "ToggleSlider" })
		TweenService:Create(
			ToggleCircle,
			TweenInfo.new(0.25, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
			{ Position = UDim2.new(0, Toggle.Value and 19 or 2, 0.5, 0) }
		):Play()
		TweenService:Create(
			ToggleSlider,
			TweenInfo.new(0.25, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
			{ BackgroundTransparency = Toggle.Value and 0 or 1 }
		):Play()
		ToggleCircle.ImageTransparency = Toggle.Value and 0 or 0.5

		Library:SafeCallback(Toggle.Callback, Toggle.Value)
		Library:SafeCallback(Toggle.Changed, Toggle.Value)
	end

	function Toggle:Destroy()
		ToggleFrame:Destroy()
		Library.Options[Idx] = nil
	end

	Creator.AddSignal(ToggleFrame.Frame.Activated, function()
		Toggle:SetValue(not Toggle.Value)
	end)

	Toggle:SetValue(Toggle.Value)

	Library.Options[Idx] = Toggle
	return Toggle
end

return Element
end
modules[nodes["Icons"]] = function(script, require)
-- This file was @generated by Tarmac. It is not intended for manual editing.
return {
	assets = {
		["lucide-accessibility"] = "rbxassetid://10709751939",
		["lucide-activity"] = "rbxassetid://10709752035",
		["lucide-air-vent"] = "rbxassetid://10709752131",
		["lucide-airplay"] = "rbxassetid://10709752254",
		["lucide-alarm-check"] = "rbxassetid://10709752405",
		["lucide-alarm-clock"] = "rbxassetid://10709752630",
		["lucide-alarm-clock-off"] = "rbxassetid://10709752508",
		["lucide-alarm-minus"] = "rbxassetid://10709752732",
		["lucide-alarm-plus"] = "rbxassetid://10709752825",
		["lucide-album"] = "rbxassetid://10709752906",
		["lucide-alert-circle"] = "rbxassetid://10709752996",
		["lucide-alert-octagon"] = "rbxassetid://10709753064",
		["lucide-alert-triangle"] = "rbxassetid://10709753149",
		["lucide-align-center"] = "rbxassetid://10709753570",
		["lucide-align-center-horizontal"] = "rbxassetid://10709753272",
		["lucide-align-center-vertical"] = "rbxassetid://10709753421",
		["lucide-align-end-horizontal"] = "rbxassetid://10709753692",
		["lucide-align-end-vertical"] = "rbxassetid://10709753808",
		["lucide-align-horizontal-distribute-center"] = "rbxassetid://10747779791",
		["lucide-align-horizontal-distribute-end"] = "rbxassetid://10747784534",
		["lucide-align-horizontal-distribute-start"] = "rbxassetid://10709754118",
		["lucide-align-horizontal-justify-center"] = "rbxassetid://10709754204",
		["lucide-align-horizontal-justify-end"] = "rbxassetid://10709754317",
		["lucide-align-horizontal-justify-start"] = "rbxassetid://10709754436",
		["lucide-align-horizontal-space-around"] = "rbxassetid://10709754590",
		["lucide-align-horizontal-space-between"] = "rbxassetid://10709754749",
		["lucide-align-justify"] = "rbxassetid://10709759610",
		["lucide-align-left"] = "rbxassetid://10709759764",
		["lucide-align-right"] = "rbxassetid://10709759895",
		["lucide-align-start-horizontal"] = "rbxassetid://10709760051",
		["lucide-align-start-vertical"] = "rbxassetid://10709760244",
		["lucide-align-vertical-distribute-center"] = "rbxassetid://10709760351",
		["lucide-align-vertical-distribute-end"] = "rbxassetid://10709760434",
		["lucide-align-vertical-distribute-start"] = "rbxassetid://10709760612",
		["lucide-align-vertical-justify-center"] = "rbxassetid://10709760814",
		["lucide-align-vertical-justify-end"] = "rbxassetid://10709761003",
		["lucide-align-vertical-justify-start"] = "rbxassetid://10709761176",
		["lucide-align-vertical-space-around"] = "rbxassetid://10709761324",
		["lucide-align-vertical-space-between"] = "rbxassetid://10709761434",
		["lucide-anchor"] = "rbxassetid://10709761530",
		["lucide-angry"] = "rbxassetid://10709761629",
		["lucide-annoyed"] = "rbxassetid://10709761722",
		["lucide-aperture"] = "rbxassetid://10709761813",
		["lucide-apple"] = "rbxassetid://10709761889",
		["lucide-archive"] = "rbxassetid://10709762233",
		["lucide-archive-restore"] = "rbxassetid://10709762058",
		["lucide-armchair"] = "rbxassetid://10709762327",
		["lucide-arrow-big-down"] = "rbxassetid://10747796644",
		["lucide-arrow-big-left"] = "rbxassetid://10709762574",
		["lucide-arrow-big-right"] = "rbxassetid://10709762727",
		["lucide-arrow-big-up"] = "rbxassetid://10709762879",
		["lucide-arrow-down"] = "rbxassetid://10709767827",
		["lucide-arrow-down-circle"] = "rbxassetid://10709763034",
		["lucide-arrow-down-left"] = "rbxassetid://10709767656",
		["lucide-arrow-down-right"] = "rbxassetid://10709767750",
		["lucide-arrow-left"] = "rbxassetid://10709768114",
		["lucide-arrow-left-circle"] = "rbxassetid://10709767936",
		["lucide-arrow-left-right"] = "rbxassetid://10709768019",
		["lucide-arrow-right"] = "rbxassetid://10709768347",
		["lucide-arrow-right-circle"] = "rbxassetid://10709768226",
		["lucide-arrow-up"] = "rbxassetid://10709768939",
		["lucide-arrow-up-circle"] = "rbxassetid://10709768432",
		["lucide-arrow-up-down"] = "rbxassetid://10709768538",
		["lucide-arrow-up-left"] = "rbxassetid://10709768661",
		["lucide-arrow-up-right"] = "rbxassetid://10709768787",
		["lucide-asterisk"] = "rbxassetid://10709769095",
		["lucide-at-sign"] = "rbxassetid://10709769286",
		["lucide-award"] = "rbxassetid://10709769406",
		["lucide-axe"] = "rbxassetid://10709769508",
		["lucide-axis-3d"] = "rbxassetid://10709769598",
		["lucide-baby"] = "rbxassetid://10709769732",
		["lucide-backpack"] = "rbxassetid://10709769841",
		["lucide-baggage-claim"] = "rbxassetid://10709769935",
		["lucide-banana"] = "rbxassetid://10709770005",
		["lucide-banknote"] = "rbxassetid://10709770178",
		["lucide-bar-chart"] = "rbxassetid://10709773755",
		["lucide-bar-chart-2"] = "rbxassetid://10709770317",
		["lucide-bar-chart-3"] = "rbxassetid://10709770431",
		["lucide-bar-chart-4"] = "rbxassetid://10709770560",
		["lucide-bar-chart-horizontal"] = "rbxassetid://10709773669",
		["lucide-barcode"] = "rbxassetid://10747360675",
		["lucide-baseline"] = "rbxassetid://10709773863",
		["lucide-bath"] = "rbxassetid://10709773963",
		["lucide-battery"] = "rbxassetid://10709774640",
		["lucide-battery-charging"] = "rbxassetid://10709774068",
		["lucide-battery-full"] = "rbxassetid://10709774206",
		["lucide-battery-low"] = "rbxassetid://10709774370",
		["lucide-battery-medium"] = "rbxassetid://10709774513",
		["lucide-beaker"] = "rbxassetid://10709774756",
		["lucide-bed"] = "rbxassetid://10709775036",
		["lucide-bed-double"] = "rbxassetid://10709774864",
		["lucide-bed-single"] = "rbxassetid://10709774968",
		["lucide-beer"] = "rbxassetid://10709775167",
		["lucide-bell"] = "rbxassetid://10709775704",
		["lucide-bell-minus"] = "rbxassetid://10709775241",
		["lucide-bell-off"] = "rbxassetid://10709775320",
		["lucide-bell-plus"] = "rbxassetid://10709775448",
		["lucide-bell-ring"] = "rbxassetid://10709775560",
		["lucide-bike"] = "rbxassetid://10709775894",
		["lucide-binary"] = "rbxassetid://10709776050",
		["lucide-bitcoin"] = "rbxassetid://10709776126",
		["lucide-bluetooth"] = "rbxassetid://10709776655",
		["lucide-bluetooth-connected"] = "rbxassetid://10709776240",
		["lucide-bluetooth-off"] = "rbxassetid://10709776344",
		["lucide-bluetooth-searching"] = "rbxassetid://10709776501",
		["lucide-bold"] = "rbxassetid://10747813908",
		["lucide-bomb"] = "rbxassetid://10709781460",
		["lucide-bone"] = "rbxassetid://10709781605",
		["lucide-book"] = "rbxassetid://10709781824",
		["lucide-book-open"] = "rbxassetid://10709781717",
		["lucide-bookmark"] = "rbxassetid://10709782154",
		["lucide-bookmark-minus"] = "rbxassetid://10709781919",
		["lucide-bookmark-plus"] = "rbxassetid://10709782044",
		["lucide-bot"] = "rbxassetid://10709782230",
		["lucide-box"] = "rbxassetid://10709782497",
		["lucide-box-select"] = "rbxassetid://10709782342",
		["lucide-boxes"] = "rbxassetid://10709782582",
		["lucide-briefcase"] = "rbxassetid://10709782662",
		["lucide-brush"] = "rbxassetid://10709782758",
		["lucide-bug"] = "rbxassetid://10709782845",
		["lucide-building"] = "rbxassetid://10709783051",
		["lucide-building-2"] = "rbxassetid://10709782939",
		["lucide-bus"] = "rbxassetid://10709783137",
		["lucide-cake"] = "rbxassetid://10709783217",
		["lucide-calculator"] = "rbxassetid://10709783311",
		["lucide-calendar"] = "rbxassetid://10709789505",
		["lucide-calendar-check"] = "rbxassetid://10709783474",
		["lucide-calendar-check-2"] = "rbxassetid://10709783392",
		["lucide-calendar-clock"] = "rbxassetid://10709783577",
		["lucide-calendar-days"] = "rbxassetid://10709783673",
		["lucide-calendar-heart"] = "rbxassetid://10709783835",
		["lucide-calendar-minus"] = "rbxassetid://10709783959",
		["lucide-calendar-off"] = "rbxassetid://10709788784",
		["lucide-calendar-plus"] = "rbxassetid://10709788937",
		["lucide-calendar-range"] = "rbxassetid://10709789053",
		["lucide-calendar-search"] = "rbxassetid://10709789200",
		["lucide-calendar-x"] = "rbxassetid://10709789407",
		["lucide-calendar-x-2"] = "rbxassetid://10709789329",
		["lucide-camera"] = "rbxassetid://10709789686",
		["lucide-camera-off"] = "rbxassetid://10747822677",
		["lucide-car"] = "rbxassetid://10709789810",
		["lucide-carrot"] = "rbxassetid://10709789960",
		["lucide-cast"] = "rbxassetid://10709790097",
		["lucide-charge"] = "rbxassetid://10709790202",
		["lucide-check"] = "rbxassetid://10709790644",
		["lucide-check-circle"] = "rbxassetid://10709790387",
		["lucide-check-circle-2"] = "rbxassetid://10709790298",
		["lucide-check-square"] = "rbxassetid://10709790537",
		["lucide-chef-hat"] = "rbxassetid://10709790757",
		["lucide-cherry"] = "rbxassetid://10709790875",
		["lucide-chevron-down"] = "rbxassetid://10709790948",
		["lucide-chevron-first"] = "rbxassetid://10709791015",
		["lucide-chevron-last"] = "rbxassetid://10709791130",
		["lucide-chevron-left"] = "rbxassetid://10709791281",
		["lucide-chevron-right"] = "rbxassetid://10709791437",
		["lucide-chevron-up"] = "rbxassetid://10709791523",
		["lucide-chevrons-down"] = "rbxassetid://10709796864",
		["lucide-chevrons-down-up"] = "rbxassetid://10709791632",
		["lucide-chevrons-left"] = "rbxassetid://10709797151",
		["lucide-chevrons-left-right"] = "rbxassetid://10709797006",
		["lucide-chevrons-right"] = "rbxassetid://10709797382",
		["lucide-chevrons-right-left"] = "rbxassetid://10709797274",
		["lucide-chevrons-up"] = "rbxassetid://10709797622",
		["lucide-chevrons-up-down"] = "rbxassetid://10709797508",
		["lucide-chrome"] = "rbxassetid://10709797725",
		["lucide-circle"] = "rbxassetid://10709798174",
		["lucide-circle-dot"] = "rbxassetid://10709797837",
		["lucide-circle-ellipsis"] = "rbxassetid://10709797985",
		["lucide-circle-slashed"] = "rbxassetid://10709798100",
		["lucide-citrus"] = "rbxassetid://10709798276",
		["lucide-clapperboard"] = "rbxassetid://10709798350",
		["lucide-clipboard"] = "rbxassetid://10709799288",
		["lucide-clipboard-check"] = "rbxassetid://10709798443",
		["lucide-clipboard-copy"] = "rbxassetid://10709798574",
		["lucide-clipboard-edit"] = "rbxassetid://10709798682",
		["lucide-clipboard-list"] = "rbxassetid://10709798792",
		["lucide-clipboard-signature"] = "rbxassetid://10709798890",
		["lucide-clipboard-type"] = "rbxassetid://10709798999",
		["lucide-clipboard-x"] = "rbxassetid://10709799124",
		["lucide-clock"] = "rbxassetid://10709805144",
		["lucide-clock-1"] = "rbxassetid://10709799535",
		["lucide-clock-10"] = "rbxassetid://10709799718",
		["lucide-clock-11"] = "rbxassetid://10709799818",
		["lucide-clock-12"] = "rbxassetid://10709799962",
		["lucide-clock-2"] = "rbxassetid://10709803876",
		["lucide-clock-3"] = "rbxassetid://10709803989",
		["lucide-clock-4"] = "rbxassetid://10709804164",
		["lucide-clock-5"] = "rbxassetid://10709804291",
		["lucide-clock-6"] = "rbxassetid://10709804435",
		["lucide-clock-7"] = "rbxassetid://10709804599",
		["lucide-clock-8"] = "rbxassetid://10709804784",
		["lucide-clock-9"] = "rbxassetid://10709804996",
		["lucide-cloud"] = "rbxassetid://10709806740",
		["lucide-cloud-cog"] = "rbxassetid://10709805262",
		["lucide-cloud-drizzle"] = "rbxassetid://10709805371",
		["lucide-cloud-fog"] = "rbxassetid://10709805477",
		["lucide-cloud-hail"] = "rbxassetid://10709805596",
		["lucide-cloud-lightning"] = "rbxassetid://10709805727",
		["lucide-cloud-moon"] = "rbxassetid://10709805942",
		["lucide-cloud-moon-rain"] = "rbxassetid://10709805838",
		["lucide-cloud-off"] = "rbxassetid://10709806060",
		["lucide-cloud-rain"] = "rbxassetid://10709806277",
		["lucide-cloud-rain-wind"] = "rbxassetid://10709806166",
		["lucide-cloud-snow"] = "rbxassetid://10709806374",
		["lucide-cloud-sun"] = "rbxassetid://10709806631",
		["lucide-cloud-sun-rain"] = "rbxassetid://10709806475",
		["lucide-cloudy"] = "rbxassetid://10709806859",
		["lucide-clover"] = "rbxassetid://10709806995",
		["lucide-code"] = "rbxassetid://10709810463",
		["lucide-code-2"] = "rbxassetid://10709807111",
		["lucide-codepen"] = "rbxassetid://10709810534",
		["lucide-codesandbox"] = "rbxassetid://10709810676",
		["lucide-coffee"] = "rbxassetid://10709810814",
		["lucide-cog"] = "rbxassetid://10709810948",
		["lucide-coins"] = "rbxassetid://10709811110",
		["lucide-columns"] = "rbxassetid://10709811261",
		["lucide-command"] = "rbxassetid://10709811365",
		["lucide-compass"] = "rbxassetid://10709811445",
		["lucide-component"] = "rbxassetid://10709811595",
		["lucide-concierge-bell"] = "rbxassetid://10709811706",
		["lucide-connection"] = "rbxassetid://10747361219",
		["lucide-contact"] = "rbxassetid://10709811834",
		["lucide-contrast"] = "rbxassetid://10709811939",
		["lucide-cookie"] = "rbxassetid://10709812067",
		["lucide-copy"] = "rbxassetid://10709812159",
		["lucide-copyleft"] = "rbxassetid://10709812251",
		["lucide-copyright"] = "rbxassetid://10709812311",
		["lucide-corner-down-left"] = "rbxassetid://10709812396",
		["lucide-corner-down-right"] = "rbxassetid://10709812485",
		["lucide-corner-left-down"] = "rbxassetid://10709812632",
		["lucide-corner-left-up"] = "rbxassetid://10709812784",
		["lucide-corner-right-down"] = "rbxassetid://10709812939",
		["lucide-corner-right-up"] = "rbxassetid://10709813094",
		["lucide-corner-up-left"] = "rbxassetid://10709813185",
		["lucide-corner-up-right"] = "rbxassetid://10709813281",
		["lucide-cpu"] = "rbxassetid://10709813383",
		["lucide-croissant"] = "rbxassetid://10709818125",
		["lucide-crop"] = "rbxassetid://10709818245",
		["lucide-cross"] = "rbxassetid://10709818399",
		["lucide-crosshair"] = "rbxassetid://10709818534",
		["lucide-crown"] = "rbxassetid://10709818626",
		["lucide-cup-soda"] = "rbxassetid://10709818763",
		["lucide-curly-braces"] = "rbxassetid://10709818847",
		["lucide-currency"] = "rbxassetid://10709818931",
		["lucide-database"] = "rbxassetid://10709818996",
		["lucide-delete"] = "rbxassetid://10709819059",
		["lucide-diamond"] = "rbxassetid://10709819149",
		["lucide-dice-1"] = "rbxassetid://10709819266",
		["lucide-dice-2"] = "rbxassetid://10709819361",
		["lucide-dice-3"] = "rbxassetid://10709819508",
		["lucide-dice-4"] = "rbxassetid://10709819670",
		["lucide-dice-5"] = "rbxassetid://10709819801",
		["lucide-dice-6"] = "rbxassetid://10709819896",
		["lucide-dices"] = "rbxassetid://10723343321",
		["lucide-diff"] = "rbxassetid://10723343416",
		["lucide-disc"] = "rbxassetid://10723343537",
		["lucide-divide"] = "rbxassetid://10723343805",
		["lucide-divide-circle"] = "rbxassetid://10723343636",
		["lucide-divide-square"] = "rbxassetid://10723343737",
		["lucide-dollar-sign"] = "rbxassetid://10723343958",
		["lucide-download"] = "rbxassetid://10723344270",
		["lucide-download-cloud"] = "rbxassetid://10723344088",
		["lucide-droplet"] = "rbxassetid://10723344432",
		["lucide-droplets"] = "rbxassetid://10734883356",
		["lucide-drumstick"] = "rbxassetid://10723344737",
		["lucide-edit"] = "rbxassetid://10734883598",
		["lucide-edit-2"] = "rbxassetid://10723344885",
		["lucide-edit-3"] = "rbxassetid://10723345088",
		["lucide-egg"] = "rbxassetid://10723345518",
		["lucide-egg-fried"] = "rbxassetid://10723345347",
		["lucide-electricity"] = "rbxassetid://10723345749",
		["lucide-electricity-off"] = "rbxassetid://10723345643",
		["lucide-equal"] = "rbxassetid://10723345990",
		["lucide-equal-not"] = "rbxassetid://10723345866",
		["lucide-eraser"] = "rbxassetid://10723346158",
		["lucide-euro"] = "rbxassetid://10723346372",
		["lucide-expand"] = "rbxassetid://10723346553",
		["lucide-external-link"] = "rbxassetid://10723346684",
		["lucide-eye"] = "rbxassetid://10723346959",
		["lucide-eye-off"] = "rbxassetid://10723346871",
		["lucide-factory"] = "rbxassetid://10723347051",
		["lucide-fan"] = "rbxassetid://10723354359",
		["lucide-fast-forward"] = "rbxassetid://10723354521",
		["lucide-feather"] = "rbxassetid://10723354671",
		["lucide-figma"] = "rbxassetid://10723354801",
		["lucide-file"] = "rbxassetid://10723374641",
		["lucide-file-archive"] = "rbxassetid://10723354921",
		["lucide-file-audio"] = "rbxassetid://10723355148",
		["lucide-file-audio-2"] = "rbxassetid://10723355026",
		["lucide-file-axis-3d"] = "rbxassetid://10723355272",
		["lucide-file-badge"] = "rbxassetid://10723355622",
		["lucide-file-badge-2"] = "rbxassetid://10723355451",
		["lucide-file-bar-chart"] = "rbxassetid://10723355887",
		["lucide-file-bar-chart-2"] = "rbxassetid://10723355746",
		["lucide-file-box"] = "rbxassetid://10723355989",
		["lucide-file-check"] = "rbxassetid://10723356210",
		["lucide-file-check-2"] = "rbxassetid://10723356100",
		["lucide-file-clock"] = "rbxassetid://10723356329",
		["lucide-file-code"] = "rbxassetid://10723356507",
		["lucide-file-cog"] = "rbxassetid://10723356830",
		["lucide-file-cog-2"] = "rbxassetid://10723356676",
		["lucide-file-diff"] = "rbxassetid://10723357039",
		["lucide-file-digit"] = "rbxassetid://10723357151",
		["lucide-file-down"] = "rbxassetid://10723357322",
		["lucide-file-edit"] = "rbxassetid://10723357495",
		["lucide-file-heart"] = "rbxassetid://10723357637",
		["lucide-file-image"] = "rbxassetid://10723357790",
		["lucide-file-input"] = "rbxassetid://10723357933",
		["lucide-file-json"] = "rbxassetid://10723364435",
		["lucide-file-json-2"] = "rbxassetid://10723364361",
		["lucide-file-key"] = "rbxassetid://10723364605",
		["lucide-file-key-2"] = "rbxassetid://10723364515",
		["lucide-file-line-chart"] = "rbxassetid://10723364725",
		["lucide-file-lock"] = "rbxassetid://10723364957",
		["lucide-file-lock-2"] = "rbxassetid://10723364861",
		["lucide-file-minus"] = "rbxassetid://10723365254",
		["lucide-file-minus-2"] = "rbxassetid://10723365086",
		["lucide-file-output"] = "rbxassetid://10723365457",
		["lucide-file-pie-chart"] = "rbxassetid://10723365598",
		["lucide-file-plus"] = "rbxassetid://10723365877",
		["lucide-file-plus-2"] = "rbxassetid://10723365766",
		["lucide-file-question"] = "rbxassetid://10723365987",
		["lucide-file-scan"] = "rbxassetid://10723366167",
		["lucide-file-search"] = "rbxassetid://10723366550",
		["lucide-file-search-2"] = "rbxassetid://10723366340",
		["lucide-file-signature"] = "rbxassetid://10723366741",
		["lucide-file-spreadsheet"] = "rbxassetid://10723366962",
		["lucide-file-symlink"] = "rbxassetid://10723367098",
		["lucide-file-terminal"] = "rbxassetid://10723367244",
		["lucide-file-text"] = "rbxassetid://10723367380",
		["lucide-file-type"] = "rbxassetid://10723367606",
		["lucide-file-type-2"] = "rbxassetid://10723367509",
		["lucide-file-up"] = "rbxassetid://10723367734",
		["lucide-file-video"] = "rbxassetid://10723373884",
		["lucide-file-video-2"] = "rbxassetid://10723367834",
		["lucide-file-volume"] = "rbxassetid://10723374172",
		["lucide-file-volume-2"] = "rbxassetid://10723374030",
		["lucide-file-warning"] = "rbxassetid://10723374276",
		["lucide-file-x"] = "rbxassetid://10723374544",
		["lucide-file-x-2"] = "rbxassetid://10723374378",
		["lucide-files"] = "rbxassetid://10723374759",
		["lucide-film"] = "rbxassetid://10723374981",
		["lucide-filter"] = "rbxassetid://10723375128",
		["lucide-fingerprint"] = "rbxassetid://10723375250",
		["lucide-flag"] = "rbxassetid://10723375890",
		["lucide-flag-off"] = "rbxassetid://10723375443",
		["lucide-flag-triangle-left"] = "rbxassetid://10723375608",
		["lucide-flag-triangle-right"] = "rbxassetid://10723375727",
		["lucide-flame"] = "rbxassetid://10723376114",
		["lucide-flashlight"] = "rbxassetid://10723376471",
		["lucide-flashlight-off"] = "rbxassetid://10723376365",
		["lucide-flask-conical"] = "rbxassetid://10734883986",
		["lucide-flask-round"] = "rbxassetid://10723376614",
		["lucide-flip-horizontal"] = "rbxassetid://10723376884",
		["lucide-flip-horizontal-2"] = "rbxassetid://10723376745",
		["lucide-flip-vertical"] = "rbxassetid://10723377138",
		["lucide-flip-vertical-2"] = "rbxassetid://10723377026",
		["lucide-flower"] = "rbxassetid://10747830374",
		["lucide-flower-2"] = "rbxassetid://10723377305",
		["lucide-focus"] = "rbxassetid://10723377537",
		["lucide-folder"] = "rbxassetid://10723387563",
		["lucide-folder-archive"] = "rbxassetid://10723384478",
		["lucide-folder-check"] = "rbxassetid://10723384605",
		["lucide-folder-clock"] = "rbxassetid://10723384731",
		["lucide-folder-closed"] = "rbxassetid://10723384893",
		["lucide-folder-cog"] = "rbxassetid://10723385213",
		["lucide-folder-cog-2"] = "rbxassetid://10723385036",
		["lucide-folder-down"] = "rbxassetid://10723385338",
		["lucide-folder-edit"] = "rbxassetid://10723385445",
		["lucide-folder-heart"] = "rbxassetid://10723385545",
		["lucide-folder-input"] = "rbxassetid://10723385721",
		["lucide-folder-key"] = "rbxassetid://10723385848",
		["lucide-folder-lock"] = "rbxassetid://10723386005",
		["lucide-folder-minus"] = "rbxassetid://10723386127",
		["lucide-folder-open"] = "rbxassetid://10723386277",
		["lucide-folder-output"] = "rbxassetid://10723386386",
		["lucide-folder-plus"] = "rbxassetid://10723386531",
		["lucide-folder-search"] = "rbxassetid://10723386787",
		["lucide-folder-search-2"] = "rbxassetid://10723386674",
		["lucide-folder-symlink"] = "rbxassetid://10723386930",
		["lucide-folder-tree"] = "rbxassetid://10723387085",
		["lucide-folder-up"] = "rbxassetid://10723387265",
		["lucide-folder-x"] = "rbxassetid://10723387448",
		["lucide-folders"] = "rbxassetid://10723387721",
		["lucide-form-input"] = "rbxassetid://10723387841",
		["lucide-forward"] = "rbxassetid://10723388016",
		["lucide-frame"] = "rbxassetid://10723394389",
		["lucide-framer"] = "rbxassetid://10723394565",
		["lucide-frown"] = "rbxassetid://10723394681",
		["lucide-fuel"] = "rbxassetid://10723394846",
		["lucide-function-square"] = "rbxassetid://10723395041",
		["lucide-gamepad"] = "rbxassetid://10723395457",
		["lucide-gamepad-2"] = "rbxassetid://10723395215",
		["lucide-gauge"] = "rbxassetid://10723395708",
		["lucide-gavel"] = "rbxassetid://10723395896",
		["lucide-gem"] = "rbxassetid://10723396000",
		["lucide-ghost"] = "rbxassetid://10723396107",
		["lucide-gift"] = "rbxassetid://10723396402",
		["lucide-gift-card"] = "rbxassetid://10723396225",
		["lucide-git-branch"] = "rbxassetid://10723396676",
		["lucide-git-branch-plus"] = "rbxassetid://10723396542",
		["lucide-git-commit"] = "rbxassetid://10723396812",
		["lucide-git-compare"] = "rbxassetid://10723396954",
		["lucide-git-fork"] = "rbxassetid://10723397049",
		["lucide-git-merge"] = "rbxassetid://10723397165",
		["lucide-git-pull-request"] = "rbxassetid://10723397431",
		["lucide-git-pull-request-closed"] = "rbxassetid://10723397268",
		["lucide-git-pull-request-draft"] = "rbxassetid://10734884302",
		["lucide-glass"] = "rbxassetid://10723397788",
		["lucide-glass-2"] = "rbxassetid://10723397529",
		["lucide-glass-water"] = "rbxassetid://10723397678",
		["lucide-glasses"] = "rbxassetid://10723397895",
		["lucide-globe"] = "rbxassetid://10723404337",
		["lucide-globe-2"] = "rbxassetid://10723398002",
		["lucide-grab"] = "rbxassetid://10723404472",
		["lucide-graduation-cap"] = "rbxassetid://10723404691",
		["lucide-grape"] = "rbxassetid://10723404822",
		["lucide-grid"] = "rbxassetid://10723404936",
		["lucide-grip-horizontal"] = "rbxassetid://10723405089",
		["lucide-grip-vertical"] = "rbxassetid://10723405236",
		["lucide-hammer"] = "rbxassetid://10723405360",
		["lucide-hand"] = "rbxassetid://10723405649",
		["lucide-hand-metal"] = "rbxassetid://10723405508",
		["lucide-hard-drive"] = "rbxassetid://10723405749",
		["lucide-hard-hat"] = "rbxassetid://10723405859",
		["lucide-hash"] = "rbxassetid://10723405975",
		["lucide-haze"] = "rbxassetid://10723406078",
		["lucide-headphones"] = "rbxassetid://10723406165",
		["lucide-heart"] = "rbxassetid://10723406885",
		["lucide-heart-crack"] = "rbxassetid://10723406299",
		["lucide-heart-handshake"] = "rbxassetid://10723406480",
		["lucide-heart-off"] = "rbxassetid://10723406662",
		["lucide-heart-pulse"] = "rbxassetid://10723406795",
		["lucide-help-circle"] = "rbxassetid://10723406988",
		["lucide-hexagon"] = "rbxassetid://10723407092",
		["lucide-highlighter"] = "rbxassetid://10723407192",
		["lucide-history"] = "rbxassetid://10723407335",
		["lucide-home"] = "rbxassetid://10723407389",
		["lucide-hourglass"] = "rbxassetid://10723407498",
		["lucide-ice-cream"] = "rbxassetid://10723414308",
		["lucide-image"] = "rbxassetid://10723415040",
		["lucide-image-minus"] = "rbxassetid://10723414487",
		["lucide-image-off"] = "rbxassetid://10723414677",
		["lucide-image-plus"] = "rbxassetid://10723414827",
		["lucide-import"] = "rbxassetid://10723415205",
		["lucide-inbox"] = "rbxassetid://10723415335",
		["lucide-indent"] = "rbxassetid://10723415494",
		["lucide-indian-rupee"] = "rbxassetid://10723415642",
		["lucide-infinity"] = "rbxassetid://10723415766",
		["lucide-info"] = "rbxassetid://10723415903",
		["lucide-inspect"] = "rbxassetid://10723416057",
		["lucide-italic"] = "rbxassetid://10723416195",
		["lucide-japanese-yen"] = "rbxassetid://10723416363",
		["lucide-joystick"] = "rbxassetid://10723416527",
		["lucide-key"] = "rbxassetid://10723416652",
		["lucide-keyboard"] = "rbxassetid://10723416765",
		["lucide-lamp"] = "rbxassetid://10723417513",
		["lucide-lamp-ceiling"] = "rbxassetid://10723416922",
		["lucide-lamp-desk"] = "rbxassetid://10723417016",
		["lucide-lamp-floor"] = "rbxassetid://10723417131",
		["lucide-lamp-wall-down"] = "rbxassetid://10723417240",
		["lucide-lamp-wall-up"] = "rbxassetid://10723417356",
		["lucide-landmark"] = "rbxassetid://10723417608",
		["lucide-languages"] = "rbxassetid://10723417703",
		["lucide-laptop"] = "rbxassetid://10723423881",
		["lucide-laptop-2"] = "rbxassetid://10723417797",
		["lucide-lasso"] = "rbxassetid://10723424235",
		["lucide-lasso-select"] = "rbxassetid://10723424058",
		["lucide-laugh"] = "rbxassetid://10723424372",
		["lucide-layers"] = "rbxassetid://10723424505",
		["lucide-layout"] = "rbxassetid://10723425376",
		["lucide-layout-dashboard"] = "rbxassetid://10723424646",
		["lucide-layout-grid"] = "rbxassetid://10723424838",
		["lucide-layout-list"] = "rbxassetid://10723424963",
		["lucide-layout-template"] = "rbxassetid://10723425187",
		["lucide-leaf"] = "rbxassetid://10723425539",
		["lucide-library"] = "rbxassetid://10723425615",
		["lucide-life-buoy"] = "rbxassetid://10723425685",
		["lucide-lightbulb"] = "rbxassetid://10723425852",
		["lucide-lightbulb-off"] = "rbxassetid://10723425762",
		["lucide-line-chart"] = "rbxassetid://10723426393",
		["lucide-link"] = "rbxassetid://10723426722",
		["lucide-link-2"] = "rbxassetid://10723426595",
		["lucide-link-2-off"] = "rbxassetid://10723426513",
		["lucide-list"] = "rbxassetid://10723433811",
		["lucide-list-checks"] = "rbxassetid://10734884548",
		["lucide-list-end"] = "rbxassetid://10723426886",
		["lucide-list-minus"] = "rbxassetid://10723426986",
		["lucide-list-music"] = "rbxassetid://10723427081",
		["lucide-list-ordered"] = "rbxassetid://10723427199",
		["lucide-list-plus"] = "rbxassetid://10723427334",
		["lucide-list-start"] = "rbxassetid://10723427494",
		["lucide-list-video"] = "rbxassetid://10723427619",
		["lucide-list-x"] = "rbxassetid://10723433655",
		["lucide-loader"] = "rbxassetid://10723434070",
		["lucide-loader-2"] = "rbxassetid://10723433935",
		["lucide-locate"] = "rbxassetid://10723434557",
		["lucide-locate-fixed"] = "rbxassetid://10723434236",
		["lucide-locate-off"] = "rbxassetid://10723434379",
		["lucide-lock"] = "rbxassetid://10723434711",
		["lucide-log-in"] = "rbxassetid://10723434830",
		["lucide-log-out"] = "rbxassetid://10723434906",
		["lucide-luggage"] = "rbxassetid://10723434993",
		["lucide-magnet"] = "rbxassetid://10723435069",
		["lucide-mail"] = "rbxassetid://10734885430",
		["lucide-mail-check"] = "rbxassetid://10723435182",
		["lucide-mail-minus"] = "rbxassetid://10723435261",
		["lucide-mail-open"] = "rbxassetid://10723435342",
		["lucide-mail-plus"] = "rbxassetid://10723435443",
		["lucide-mail-question"] = "rbxassetid://10723435515",
		["lucide-mail-search"] = "rbxassetid://10734884739",
		["lucide-mail-warning"] = "rbxassetid://10734885015",
		["lucide-mail-x"] = "rbxassetid://10734885247",
		["lucide-mails"] = "rbxassetid://10734885614",
		["lucide-map"] = "rbxassetid://10734886202",
		["lucide-map-pin"] = "rbxassetid://10734886004",
		["lucide-map-pin-off"] = "rbxassetid://10734885803",
		["lucide-maximize"] = "rbxassetid://10734886735",
		["lucide-maximize-2"] = "rbxassetid://10734886496",
		["lucide-medal"] = "rbxassetid://10734887072",
		["lucide-megaphone"] = "rbxassetid://10734887454",
		["lucide-megaphone-off"] = "rbxassetid://10734887311",
		["lucide-meh"] = "rbxassetid://10734887603",
		["lucide-menu"] = "rbxassetid://10734887784",
		["lucide-message-circle"] = "rbxassetid://10734888000",
		["lucide-message-square"] = "rbxassetid://10734888228",
		["lucide-mic"] = "rbxassetid://10734888864",
		["lucide-mic-2"] = "rbxassetid://10734888430",
		["lucide-mic-off"] = "rbxassetid://10734888646",
		["lucide-microscope"] = "rbxassetid://10734889106",
		["lucide-microwave"] = "rbxassetid://10734895076",
		["lucide-milestone"] = "rbxassetid://10734895310",
		["lucide-minimize"] = "rbxassetid://10734895698",
		["lucide-minimize-2"] = "rbxassetid://10734895530",
		["lucide-minus"] = "rbxassetid://10734896206",
		["lucide-minus-circle"] = "rbxassetid://10734895856",
		["lucide-minus-square"] = "rbxassetid://10734896029",
		["lucide-monitor"] = "rbxassetid://10734896881",
		["lucide-monitor-off"] = "rbxassetid://10734896360",
		["lucide-monitor-speaker"] = "rbxassetid://10734896512",
		["lucide-moon"] = "rbxassetid://10734897102",
		["lucide-more-horizontal"] = "rbxassetid://10734897250",
		["lucide-more-vertical"] = "rbxassetid://10734897387",
		["lucide-mountain"] = "rbxassetid://10734897956",
		["lucide-mountain-snow"] = "rbxassetid://10734897665",
		["lucide-mouse"] = "rbxassetid://10734898592",
		["lucide-mouse-pointer"] = "rbxassetid://10734898476",
		["lucide-mouse-pointer-2"] = "rbxassetid://10734898194",
		["lucide-mouse-pointer-click"] = "rbxassetid://10734898355",
		["lucide-move"] = "rbxassetid://10734900011",
		["lucide-move-3d"] = "rbxassetid://10734898756",
		["lucide-move-diagonal"] = "rbxassetid://10734899164",
		["lucide-move-diagonal-2"] = "rbxassetid://10734898934",
		["lucide-move-horizontal"] = "rbxassetid://10734899414",
		["lucide-move-vertical"] = "rbxassetid://10734899821",
		["lucide-music"] = "rbxassetid://10734905958",
		["lucide-music-2"] = "rbxassetid://10734900215",
		["lucide-music-3"] = "rbxassetid://10734905665",
		["lucide-music-4"] = "rbxassetid://10734905823",
		["lucide-navigation"] = "rbxassetid://10734906744",
		["lucide-navigation-2"] = "rbxassetid://10734906332",
		["lucide-navigation-2-off"] = "rbxassetid://10734906144",
		["lucide-navigation-off"] = "rbxassetid://10734906580",
		["lucide-network"] = "rbxassetid://10734906975",
		["lucide-newspaper"] = "rbxassetid://10734907168",
		["lucide-octagon"] = "rbxassetid://10734907361",
		["lucide-option"] = "rbxassetid://10734907649",
		["lucide-outdent"] = "rbxassetid://10734907933",
		["lucide-package"] = "rbxassetid://10734909540",
		["lucide-package-2"] = "rbxassetid://10734908151",
		["lucide-package-check"] = "rbxassetid://10734908384",
		["lucide-package-minus"] = "rbxassetid://10734908626",
		["lucide-package-open"] = "rbxassetid://10734908793",
		["lucide-package-plus"] = "rbxassetid://10734909016",
		["lucide-package-search"] = "rbxassetid://10734909196",
		["lucide-package-x"] = "rbxassetid://10734909375",
		["lucide-paint-bucket"] = "rbxassetid://10734909847",
		["lucide-paintbrush"] = "rbxassetid://10734910187",
		["lucide-paintbrush-2"] = "rbxassetid://10734910030",
		["lucide-palette"] = "rbxassetid://10734910430",
		["lucide-palmtree"] = "rbxassetid://10734910680",
		["lucide-paperclip"] = "rbxassetid://10734910927",
		["lucide-party-popper"] = "rbxassetid://10734918735",
		["lucide-pause"] = "rbxassetid://10734919336",
		["lucide-pause-circle"] = "rbxassetid://10735024209",
		["lucide-pause-octagon"] = "rbxassetid://10734919143",
		["lucide-pen-tool"] = "rbxassetid://10734919503",
		["lucide-pencil"] = "rbxassetid://10734919691",
		["lucide-percent"] = "rbxassetid://10734919919",
		["lucide-person-standing"] = "rbxassetid://10734920149",
		["lucide-phone"] = "rbxassetid://10734921524",
		["lucide-phone-call"] = "rbxassetid://10734920305",
		["lucide-phone-forwarded"] = "rbxassetid://10734920508",
		["lucide-phone-incoming"] = "rbxassetid://10734920694",
		["lucide-phone-missed"] = "rbxassetid://10734920845",
		["lucide-phone-off"] = "rbxassetid://10734921077",
		["lucide-phone-outgoing"] = "rbxassetid://10734921288",
		["lucide-pie-chart"] = "rbxassetid://10734921727",
		["lucide-piggy-bank"] = "rbxassetid://10734921935",
		["lucide-pin"] = "rbxassetid://10734922324",
		["lucide-pin-off"] = "rbxassetid://10734922180",
		["lucide-pipette"] = "rbxassetid://10734922497",
		["lucide-pizza"] = "rbxassetid://10734922774",
		["lucide-plane"] = "rbxassetid://10734922971",
		["lucide-play"] = "rbxassetid://10734923549",
		["lucide-play-circle"] = "rbxassetid://10734923214",
		["lucide-plus"] = "rbxassetid://10734924532",
		["lucide-plus-circle"] = "rbxassetid://10734923868",
		["lucide-plus-square"] = "rbxassetid://10734924219",
		["lucide-podcast"] = "rbxassetid://10734929553",
		["lucide-pointer"] = "rbxassetid://10734929723",
		["lucide-pound-sterling"] = "rbxassetid://10734929981",
		["lucide-power"] = "rbxassetid://10734930466",
		["lucide-power-off"] = "rbxassetid://10734930257",
		["lucide-printer"] = "rbxassetid://10734930632",
		["lucide-puzzle"] = "rbxassetid://10734930886",
		["lucide-quote"] = "rbxassetid://10734931234",
		["lucide-radio"] = "rbxassetid://10734931596",
		["lucide-radio-receiver"] = "rbxassetid://10734931402",
		["lucide-rectangle-horizontal"] = "rbxassetid://10734931777",
		["lucide-rectangle-vertical"] = "rbxassetid://10734932081",
		["lucide-recycle"] = "rbxassetid://10734932295",
		["lucide-redo"] = "rbxassetid://10734932822",
		["lucide-redo-2"] = "rbxassetid://10734932586",
		["lucide-refresh-ccw"] = "rbxassetid://10734933056",
		["lucide-refresh-cw"] = "rbxassetid://10734933222",
		["lucide-refrigerator"] = "rbxassetid://10734933465",
		["lucide-regex"] = "rbxassetid://10734933655",
		["lucide-repeat"] = "rbxassetid://10734933966",
		["lucide-repeat-1"] = "rbxassetid://10734933826",
		["lucide-reply"] = "rbxassetid://10734934252",
		["lucide-reply-all"] = "rbxassetid://10734934132",
		["lucide-rewind"] = "rbxassetid://10734934347",
		["lucide-rocket"] = "rbxassetid://10734934585",
		["lucide-rocking-chair"] = "rbxassetid://10734939942",
		["lucide-rotate-3d"] = "rbxassetid://10734940107",
		["lucide-rotate-ccw"] = "rbxassetid://10734940376",
		["lucide-rotate-cw"] = "rbxassetid://10734940654",
		["lucide-rss"] = "rbxassetid://10734940825",
		["lucide-ruler"] = "rbxassetid://10734941018",
		["lucide-russian-ruble"] = "rbxassetid://10734941199",
		["lucide-sailboat"] = "rbxassetid://10734941354",
		["lucide-save"] = "rbxassetid://10734941499",
		["lucide-scale"] = "rbxassetid://10734941912",
		["lucide-scale-3d"] = "rbxassetid://10734941739",
		["lucide-scaling"] = "rbxassetid://10734942072",
		["lucide-scan"] = "rbxassetid://10734942565",
		["lucide-scan-face"] = "rbxassetid://10734942198",
		["lucide-scan-line"] = "rbxassetid://10734942351",
		["lucide-scissors"] = "rbxassetid://10734942778",
		["lucide-screen-share"] = "rbxassetid://10734943193",
		["lucide-screen-share-off"] = "rbxassetid://10734942967",
		["lucide-scroll"] = "rbxassetid://10734943448",
		["lucide-search"] = "rbxassetid://10734943674",
		["lucide-send"] = "rbxassetid://10734943902",
		["lucide-separator-horizontal"] = "rbxassetid://10734944115",
		["lucide-separator-vertical"] = "rbxassetid://10734944326",
		["lucide-server"] = "rbxassetid://10734949856",
		["lucide-server-cog"] = "rbxassetid://10734944444",
		["lucide-server-crash"] = "rbxassetid://10734944554",
		["lucide-server-off"] = "rbxassetid://10734944668",
		["lucide-settings"] = "rbxassetid://10734950309",
		["lucide-settings-2"] = "rbxassetid://10734950020",
		["lucide-share"] = "rbxassetid://10734950813",
		["lucide-share-2"] = "rbxassetid://10734950553",
		["lucide-sheet"] = "rbxassetid://10734951038",
		["lucide-shield"] = "rbxassetid://10734951847",
		["lucide-shield-alert"] = "rbxassetid://10734951173",
		["lucide-shield-check"] = "rbxassetid://10734951367",
		["lucide-shield-close"] = "rbxassetid://10734951535",
		["lucide-shield-off"] = "rbxassetid://10734951684",
		["lucide-shirt"] = "rbxassetid://10734952036",
		["lucide-shopping-bag"] = "rbxassetid://10734952273",
		["lucide-shopping-cart"] = "rbxassetid://10734952479",
		["lucide-shovel"] = "rbxassetid://10734952773",
		["lucide-shower-head"] = "rbxassetid://10734952942",
		["lucide-shrink"] = "rbxassetid://10734953073",
		["lucide-shrub"] = "rbxassetid://10734953241",
		["lucide-shuffle"] = "rbxassetid://10734953451",
		["lucide-sidebar"] = "rbxassetid://10734954301",
		["lucide-sidebar-close"] = "rbxassetid://10734953715",
		["lucide-sidebar-open"] = "rbxassetid://10734954000",
		["lucide-sigma"] = "rbxassetid://10734954538",
		["lucide-signal"] = "rbxassetid://10734961133",
		["lucide-signal-high"] = "rbxassetid://10734954807",
		["lucide-signal-low"] = "rbxassetid://10734955080",
		["lucide-signal-medium"] = "rbxassetid://10734955336",
		["lucide-signal-zero"] = "rbxassetid://10734960878",
		["lucide-siren"] = "rbxassetid://10734961284",
		["lucide-skip-back"] = "rbxassetid://10734961526",
		["lucide-skip-forward"] = "rbxassetid://10734961809",
		["lucide-skull"] = "rbxassetid://10734962068",
		["lucide-slack"] = "rbxassetid://10734962339",
		["lucide-slash"] = "rbxassetid://10734962600",
		["lucide-slice"] = "rbxassetid://10734963024",
		["lucide-sliders"] = "rbxassetid://10734963400",
		["lucide-sliders-horizontal"] = "rbxassetid://10734963191",
		["lucide-smartphone"] = "rbxassetid://10734963940",
		["lucide-smartphone-charging"] = "rbxassetid://10734963671",
		["lucide-smile"] = "rbxassetid://10734964441",
		["lucide-smile-plus"] = "rbxassetid://10734964188",
		["lucide-snowflake"] = "rbxassetid://10734964600",
		["lucide-sofa"] = "rbxassetid://10734964852",
		["lucide-sort-asc"] = "rbxassetid://10734965115",
		["lucide-sort-desc"] = "rbxassetid://10734965287",
		["lucide-speaker"] = "rbxassetid://10734965419",
		["lucide-sprout"] = "rbxassetid://10734965572",
		["lucide-square"] = "rbxassetid://10734965702",
		["lucide-star"] = "rbxassetid://10734966248",
		["lucide-star-half"] = "rbxassetid://10734965897",
		["lucide-star-off"] = "rbxassetid://10734966097",
		["lucide-stethoscope"] = "rbxassetid://10734966384",
		["lucide-sticker"] = "rbxassetid://10734972234",
		["lucide-sticky-note"] = "rbxassetid://10734972463",
		["lucide-stop-circle"] = "rbxassetid://10734972621",
		["lucide-stretch-horizontal"] = "rbxassetid://10734972862",
		["lucide-stretch-vertical"] = "rbxassetid://10734973130",
		["lucide-strikethrough"] = "rbxassetid://10734973290",
		["lucide-subscript"] = "rbxassetid://10734973457",
		["lucide-sun"] = "rbxassetid://10734974297",
		["lucide-sun-dim"] = "rbxassetid://10734973645",
		["lucide-sun-medium"] = "rbxassetid://10734973778",
		["lucide-sun-moon"] = "rbxassetid://10734973999",
		["lucide-sun-snow"] = "rbxassetid://10734974130",
		["lucide-sunrise"] = "rbxassetid://10734974522",
		["lucide-sunset"] = "rbxassetid://10734974689",
		["lucide-superscript"] = "rbxassetid://10734974850",
		["lucide-swiss-franc"] = "rbxassetid://10734975024",
		["lucide-switch-camera"] = "rbxassetid://10734975214",
		["lucide-sword"] = "rbxassetid://10734975486",
		["lucide-swords"] = "rbxassetid://10734975692",
		["lucide-syringe"] = "rbxassetid://10734975932",
		["lucide-table"] = "rbxassetid://10734976230",
		["lucide-table-2"] = "rbxassetid://10734976097",
		["lucide-tablet"] = "rbxassetid://10734976394",
		["lucide-tag"] = "rbxassetid://10734976528",
		["lucide-tags"] = "rbxassetid://10734976739",
		["lucide-target"] = "rbxassetid://10734977012",
		["lucide-tent"] = "rbxassetid://10734981750",
		["lucide-terminal"] = "rbxassetid://10734982144",
		["lucide-terminal-square"] = "rbxassetid://10734981995",
		["lucide-text-cursor"] = "rbxassetid://10734982395",
		["lucide-text-cursor-input"] = "rbxassetid://10734982297",
		["lucide-thermometer"] = "rbxassetid://10734983134",
		["lucide-thermometer-snowflake"] = "rbxassetid://10734982571",
		["lucide-thermometer-sun"] = "rbxassetid://10734982771",
		["lucide-thumbs-down"] = "rbxassetid://10734983359",
		["lucide-thumbs-up"] = "rbxassetid://10734983629",
		["lucide-ticket"] = "rbxassetid://10734983868",
		["lucide-timer"] = "rbxassetid://10734984606",
		["lucide-timer-off"] = "rbxassetid://10734984138",
		["lucide-timer-reset"] = "rbxassetid://10734984355",
		["lucide-toggle-left"] = "rbxassetid://10734984834",
		["lucide-toggle-right"] = "rbxassetid://10734985040",
		["lucide-tornado"] = "rbxassetid://10734985247",
		["lucide-toy-brick"] = "rbxassetid://10747361919",
		["lucide-train"] = "rbxassetid://10747362105",
		["lucide-trash"] = "rbxassetid://10747362393",
		["lucide-trash-2"] = "rbxassetid://10747362241",
		["lucide-tree-deciduous"] = "rbxassetid://10747362534",
		["lucide-tree-pine"] = "rbxassetid://10747362748",
		["lucide-trees"] = "rbxassetid://10747363016",
		["lucide-trending-down"] = "rbxassetid://10747363205",
		["lucide-trending-up"] = "rbxassetid://10747363465",
		["lucide-triangle"] = "rbxassetid://10747363621",
		["lucide-trophy"] = "rbxassetid://10747363809",
		["lucide-truck"] = "rbxassetid://10747364031",
		["lucide-tv"] = "rbxassetid://10747364593",
		["lucide-tv-2"] = "rbxassetid://10747364302",
		["lucide-type"] = "rbxassetid://10747364761",
		["lucide-umbrella"] = "rbxassetid://10747364971",
		["lucide-underline"] = "rbxassetid://10747365191",
		["lucide-undo"] = "rbxassetid://10747365484",
		["lucide-undo-2"] = "rbxassetid://10747365359",
		["lucide-unlink"] = "rbxassetid://10747365771",
		["lucide-unlink-2"] = "rbxassetid://10747397871",
		["lucide-unlock"] = "rbxassetid://10747366027",
		["lucide-upload"] = "rbxassetid://10747366434",
		["lucide-upload-cloud"] = "rbxassetid://10747366266",
		["lucide-usb"] = "rbxassetid://10747366606",
		["lucide-user"] = "rbxassetid://10747373176",
		["lucide-user-check"] = "rbxassetid://10747371901",
		["lucide-user-cog"] = "rbxassetid://10747372167",
		["lucide-user-minus"] = "rbxassetid://10747372346",
		["lucide-user-plus"] = "rbxassetid://10747372702",
		["lucide-user-x"] = "rbxassetid://10747372992",
		["lucide-users"] = "rbxassetid://10747373426",
		["lucide-utensils"] = "rbxassetid://10747373821",
		["lucide-utensils-crossed"] = "rbxassetid://10747373629",
		["lucide-venetian-mask"] = "rbxassetid://10747374003",
		["lucide-verified"] = "rbxassetid://10747374131",
		["lucide-vibrate"] = "rbxassetid://10747374489",
		["lucide-vibrate-off"] = "rbxassetid://10747374269",
		["lucide-video"] = "rbxassetid://10747374938",
		["lucide-video-off"] = "rbxassetid://10747374721",
		["lucide-view"] = "rbxassetid://10747375132",
		["lucide-voicemail"] = "rbxassetid://10747375281",
		["lucide-volume"] = "rbxassetid://10747376008",
		["lucide-volume-1"] = "rbxassetid://10747375450",
		["lucide-volume-2"] = "rbxassetid://10747375679",
		["lucide-volume-x"] = "rbxassetid://10747375880",
		["lucide-wallet"] = "rbxassetid://10747376205",
		["lucide-wand"] = "rbxassetid://10747376565",
		["lucide-wand-2"] = "rbxassetid://10747376349",
		["lucide-watch"] = "rbxassetid://10747376722",
		["lucide-waves"] = "rbxassetid://10747376931",
		["lucide-webcam"] = "rbxassetid://10747381992",
		["lucide-wifi"] = "rbxassetid://10747382504",
		["lucide-wifi-off"] = "rbxassetid://10747382268",
		["lucide-wind"] = "rbxassetid://10747382750",
		["lucide-wrap-text"] = "rbxassetid://10747383065",
		["lucide-wrench"] = "rbxassetid://10747383470",
		["lucide-x"] = "rbxassetid://10747384394",
		["lucide-x-circle"] = "rbxassetid://10747383819",
		["lucide-x-octagon"] = "rbxassetid://10747384037",
		["lucide-x-square"] = "rbxassetid://10747384217",
		["lucide-zoom-in"] = "rbxassetid://10747384552",
		["lucide-zoom-out"] = "rbxassetid://10747384679",
	},
}
end
modules[nodes[""]] = function(script, require)
local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")
local LocalPlayer = game:GetService("Players").LocalPlayer
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local Camera = game:GetService("Workspace").CurrentCamera
local Mouse = LocalPlayer:GetMouse()

local Root = script
local Creator = require(Root.Creator)
local ElementsTable = require(Root.Elements)
local Acrylic = require(Root.Acrylic)
local Components = Root.Components
local NotificationModule = require(Components.Notification)

local New = Creator.New

local ProtectGui = function() end
local GUI = New("ScreenGui", {
	Name = "LaobaFluent",
	DisplayOrder = 30,
	Parent = RunService:IsStudio() and LocalPlayer.PlayerGui or (gethui and gethui()) or game:GetService("CoreGui"),
})
ProtectGui(GUI)
NotificationModule:Init(GUI)

local Library: any = {
	Version = "1.1.0-modern",

	OpenFrames = {},
	Options = {},
	Themes = require(Root.Themes).Names,

	Window = nil,
	WindowFrame = nil,
	Unloaded = false,

	Theme = "Dark",
	DialogOpen = false,
	UseAcrylic = false,
	Acrylic = true,
	Transparency = true,
	MinimizeKeybind = nil,
	MinimizeKey = Enum.KeyCode.RightShift,

	GUI = GUI,
}

function Library:SafeCallback(Function, ...)
	if not Function then
		return
	end

	local Success, Event = pcall(Function, ...)
	if not Success then
		local _, i = Event:find(":%d+: ")

		if not i then
			return Library:Notify({
				Title = "Interface",
				Content = "Callback error",
				SubContent = Event,
				Duration = 5,
			})
		end

		return Library:Notify({
			Title = "Interface",
			Content = "Callback error",
			SubContent = Event:sub(i + 1),
			Duration = 5,
		})
	end
end

function Library:Round(Number, Factor)
	if Factor == 0 then
		return math.floor(Number)
	end
	Number = tostring(Number)
	return Number:find("%.") and tonumber(Number:sub(1, Number:find("%.") + Factor)) or Number
end

local Icons = require(Root.Icons).assets
function Library:GetIcon(Name)
	if Name ~= nil and Icons["lucide-" .. Name] then
		return Icons["lucide-" .. Name]
	end
	return nil
end

local Elements: any = {}
Elements.__index = Elements
Elements.__namecall = function(Table, Key, ...)
	return Elements[Key](...)
end

for _, ElementComponent in ipairs(ElementsTable) do
	Elements["Add" .. ElementComponent.__type] = function(self, Idx, Config)
		ElementComponent.Container = self.Container
		ElementComponent.Type = self.Type
		ElementComponent.ScrollFrame = self.ScrollFrame
		ElementComponent.Library = Library

		return ElementComponent:New(Idx, Config)
	end
end

Library.Elements = Elements

function Library:CreateWindow(Config)
	assert(Config.Title, "Toggle - Missing Title")

	Config.SubTitle = Config.SubTitle or ""
	Config.TabWidth = Config.TabWidth or 170
	Config.Size = Config.Size or UDim2.fromOffset(590, 470)
	Config.Acrylic = Config.Acrylic == true
	Config.Theme = Config.Theme or "Dark"
	Config.MinimizeKey = Config.MinimizeKey or Enum.KeyCode.RightShift

	if Library.Window then
		print("You cannot create more than one window.")
		return
	end

	Library.UseAcrylic = Config.Acrylic
	Library.Theme = Config.Theme
	local Window = require(Components.Window)({
		Parent = GUI,
		Size = Config.Size,
		Title = Config.Title,
		SubTitle = Config.SubTitle,
		TabWidth = Config.TabWidth,
	})

	Library.MinimizeKey = Config.MinimizeKey

	Library.UseAcrylic = Config.Acrylic
	if Library.UseAcrylic then
		Acrylic.init()
	end

	Library.Window = Window
	Library:SetTheme(Config.Theme)

	return Window
end

function Library:SetTheme(Value)
	if Library.Window and table.find(Library.Themes, Value) then
		Library.Theme = Value
		Creator.UpdateTheme()
	end
end

function Library:Destroy()
	if Library.Unloaded then return end
	Library.Unloaded = true
	if Library.OnDestroy then Library.OnDestroy() end
	if Library.Window and Library.Window.AcrylicPaint.Model then
		Library.Window.AcrylicPaint.Model:Destroy()
	end
	require(Components.TouchGesture).Cancel()
	Creator.Disconnect()
	Library.GUI:Destroy()
	if getgenv and getgenv().Fluent == Library then getgenv().Fluent = nil end
end

function Library:ToggleAcrylic(Value)
	if Library.Window then
		if Library.UseAcrylic then
			Library.Acrylic = Value
			Library.Window.AcrylicPaint.Model.Transparency = Value and 0.98 or 1
			if Value then
				Acrylic.Enable()
			else
				Acrylic.Disable()
			end
		end
	end
end

function Library:ToggleTransparency(Value)
	if Library.Window then
		Library.Window.AcrylicPaint.Frame.Background.BackgroundTransparency = Value and 0.35 or 0
	end
end

function Library:Notify(Config)
	return NotificationModule:New(Config)
end

if getgenv then
	getgenv().Fluent = Library
end

return Library
end
modules[nodes["Packages/Flipper/BaseMotor"]] = function(script, require)
local RunService = game:GetService("RunService")

local Signal = require(script.Parent.Signal)

local noop = function() end

local BaseMotor: any = {}
BaseMotor.__index = BaseMotor
BaseMotor._motors = setmetatable({}, { __mode = "k" })

function BaseMotor.stopAll()
	for motor in pairs(BaseMotor._motors) do motor:stop() end
end

function BaseMotor.new()
	local motor: any = setmetatable({
		_onStep = Signal.new(),
		_onStart = Signal.new(),
		_onComplete = Signal.new(),
	}, BaseMotor)
	BaseMotor._motors[motor] = true
	return motor
end

function BaseMotor:onStep(handler)
	return self._onStep:connect(handler)
end

function BaseMotor:onStart(handler)
	return self._onStart:connect(handler)
end

function BaseMotor:onComplete(handler)
	return self._onComplete:connect(handler)
end

function BaseMotor:start()
	if not self._connection then
		self._connection = RunService.RenderStepped:Connect(function(deltaTime)
			self:step(deltaTime)
		end)
	end
end

function BaseMotor:stop()
	if self._connection then
		self._connection:Disconnect()
		self._connection = nil
	end
end

BaseMotor.destroy = BaseMotor.stop

BaseMotor.step = noop
BaseMotor.getValue = noop
BaseMotor.setGoal = noop

function BaseMotor:__tostring()
	return "Motor"
end

return BaseMotor
end
modules[nodes["Packages/Flipper/GroupMotor"]] = function(script, require)
local BaseMotor = require(script.Parent.BaseMotor)
local SingleMotor = require(script.Parent.SingleMotor)

local isMotor = require(script.Parent.isMotor)

local GroupMotor: any = setmetatable({}, BaseMotor)
GroupMotor.__index = GroupMotor

local function toMotor(value)
	if isMotor(value) then
		return value
	end

	local valueType = typeof(value)

	if valueType == "number" then
		return SingleMotor.new(value, false)
	elseif valueType == "table" then
		return GroupMotor.new(value, false)
	end

	error(("Unable to convert %q to motor; type %s is unsupported"):format(value, valueType), 2)
end

function GroupMotor.new(initialValues, useImplicitConnections)
	assert(initialValues, "Missing argument #1: initialValues")
	assert(typeof(initialValues) == "table", "initialValues must be a table!")
	assert(
		not initialValues.step,
		'initialValues contains disallowed property "step". Did you mean to put a table of values here?'
	)

	local self: any = setmetatable(BaseMotor.new(), GroupMotor)

	if useImplicitConnections ~= nil then
		self._useImplicitConnections = useImplicitConnections
	else
		self._useImplicitConnections = true
	end

	self._complete = true
	self._motors = {}

	for key, value in pairs(initialValues) do
		self._motors[key] = toMotor(value)
	end

	return self
end

function GroupMotor:step(deltaTime)
	if self._complete then
		return true
	end

	local allMotorsComplete = true

	for _, motor in pairs(self._motors) do
		local complete = motor:step(deltaTime)
		if not complete then
			-- If any of the sub-motors are incomplete, the group motor will not be complete either
			allMotorsComplete = false
		end
	end

	self._onStep:fire(self:getValue())

	if allMotorsComplete then
		if self._useImplicitConnections then
			self:stop()
		end

		self._complete = true
		self._onComplete:fire()
	end

	return allMotorsComplete
end

function GroupMotor:setGoal(goals)
	assert(not goals.step, 'goals contains disallowed property "step". Did you mean to put a table of goals here?')

	self._complete = false
	self._onStart:fire()

	for key, goal in pairs(goals) do
		local motor = assert(self._motors[key], ("Unknown motor for key %s"):format(key))
		motor:setGoal(goal)
	end

	if self._useImplicitConnections then
		self:start()
	end
end

function GroupMotor:getValue()
	local values: any = {}

	for key, motor in pairs(self._motors) do
		values[key] = motor:getValue()
	end

	return values
end

function GroupMotor:__tostring()
	return "Motor(Group)"
end

return GroupMotor
end
modules[nodes["Packages/Flipper"]] = function(script, require)
local Flipper: any = {
	stopAll = require(script.BaseMotor).stopAll,
	SingleMotor = require(script.SingleMotor),
	GroupMotor = require(script.GroupMotor),

	Instant = require(script.Instant),
	Linear = require(script.Linear),
	Spring = require(script.Spring),

	isMotor = require(script.isMotor),
}

return Flipper
end
modules[nodes["Packages/Flipper/Instant"]] = function(script, require)
local Instant: any = {}
Instant.__index = Instant

function Instant.new(targetValue)
	return setmetatable({
		_targetValue = targetValue,
	}, Instant)
end

function Instant:step()
	return {
		complete = true,
		value = self._targetValue,
	}
end

return Instant
end
modules[nodes["Packages/Flipper/isMotor"]] = function(script, require)
local function isMotor(value)
	local motorType = tostring(value):match("^Motor%((.+)%)$")

	if motorType then
		return true, motorType
	else
		return false
	end
end

return isMotor
end
modules[nodes["Packages/Flipper/Linear"]] = function(script, require)
local Linear: any = {}
Linear.__index = Linear

function Linear.new(targetValue, options)
	assert(targetValue, "Missing argument #1: targetValue")

	options = options or {}

	return setmetatable({
		_targetValue = targetValue,
		_velocity = options.velocity or 1,
	}, Linear)
end

function Linear:step(state, dt)
	local position = state.value
	local velocity = self._velocity -- Linear motion ignores the state's velocity
	local goal = self._targetValue

	local dPos = dt * velocity

	local complete = dPos >= math.abs(goal - position)
	position = position + dPos * (goal > position and 1 or -1)
	if complete then
		position = self._targetValue
		velocity = 0
	end

	return {
		complete = complete,
		value = position,
		velocity = velocity,
	}
end

return Linear
end
modules[nodes["Packages/Flipper/Signal"]] = function(script, require)
local Connection: any = {}
Connection.__index = Connection

function Connection.new(signal, handler)
	return setmetatable({
		signal = signal,
		connected = true,
		_handler = handler,
	}, Connection)
end

function Connection:disconnect()
	if self.connected then
		self.connected = false

		for index, connection in pairs(self.signal._connections) do
			if connection == self then
				table.remove(self.signal._connections, index)
				return
			end
		end
	end
end

local Signal: any = {}
Signal.__index = Signal

function Signal.new()
	return setmetatable({
		_connections = {},
		_threads = {},
	}, Signal)
end

function Signal:fire(...)
	for _, connection in pairs(self._connections) do
		connection._handler(...)
	end

	for _, thread in pairs(self._threads) do
		coroutine.resume(thread, ...)
	end

	self._threads = {}
end

function Signal:connect(handler)
	local connection = Connection.new(self, handler)
	table.insert(self._connections, connection)
	return connection
end

function Signal:wait()
	table.insert(self._threads, coroutine.running())
	return coroutine.yield()
end

return Signal
end
modules[nodes["Packages/Flipper/SingleMotor"]] = function(script, require)
local BaseMotor = require(script.Parent.BaseMotor)

local SingleMotor: any = setmetatable({}, BaseMotor)
SingleMotor.__index = SingleMotor

function SingleMotor.new(initialValue, useImplicitConnections)
	assert(initialValue, "Missing argument #1: initialValue")
	assert(typeof(initialValue) == "number", "initialValue must be a number!")

	local self: any = setmetatable(BaseMotor.new(), SingleMotor)

	if useImplicitConnections ~= nil then
		self._useImplicitConnections = useImplicitConnections
	else
		self._useImplicitConnections = true
	end

	self._goal = nil
	self._state = {
		complete = true,
		value = initialValue,
	}

	return self
end

function SingleMotor:step(deltaTime)
	if self._state.complete then
		return true
	end

	local newState = self._goal:step(self._state, deltaTime)

	self._state = newState
	self._onStep:fire(newState.value)

	if newState.complete then
		if self._useImplicitConnections then
			self:stop()
		end

		self._onComplete:fire()
	end

	return newState.complete
end

function SingleMotor:getValue()
	return self._state.value
end

function SingleMotor:setGoal(goal)
	self._state.complete = false
	self._goal = goal

	self._onStart:fire()

	if self._useImplicitConnections then
		self:start()
	end
end

function SingleMotor:__tostring()
	return "Motor(Single)"
end

return SingleMotor
end
modules[nodes["Packages/Flipper/Spring"]] = function(script, require)
local VELOCITY_THRESHOLD = 0.001
local POSITION_THRESHOLD = 0.001

local EPS = 0.0001

local Spring: any = {}
Spring.__index = Spring

function Spring.new(targetValue, options)
	assert(targetValue, "Missing argument #1: targetValue")
	options = options or {}

	return setmetatable({
		_targetValue = targetValue,
		_frequency = options.frequency or 4,
		_dampingRatio = options.dampingRatio or 1,
	}, Spring)
end

function Spring:step(state, dt)
	-- Copyright 2018 Parker Stebbins (parker@fractality.io)
	-- github.com/Fraktality/Spring
	-- Distributed under the MIT license

	local d = self._dampingRatio
	local f = self._frequency * 2 * math.pi
	local g = self._targetValue
	local p0 = state.value
	local v0 = state.velocity or 0

	local offset = p0 - g
	local decay = math.exp(-d * f * dt)

	local p1, v1

	if d == 1 then -- Critically damped
		p1 = (offset * (1 + f * dt) + v0 * dt) * decay + g
		v1 = (v0 * (1 - f * dt) - offset * (f * f * dt)) * decay
	elseif d < 1 then -- Underdamped
		local c = math.sqrt(1 - d * d)

		local i = math.cos(f * c * dt)
		local j = math.sin(f * c * dt)

		-- Damping ratios approaching 1 can cause division by small numbers.
		-- To fix that, group terms around z=j/c and find an approximation for z.
		-- Start with the definition of z:
		--    z = sin(dt*f*c)/c
		-- Substitute a=dt*f:
		--    z = sin(a*c)/c
		-- Take the Maclaurin expansion of z with respect to c:
		--    z = a - (a^3*c^2)/6 + (a^5*c^4)/120 + O(c^6)
		--    z ≈ a - (a^3*c^2)/6 + (a^5*c^4)/120
		-- Rewrite in Horner form:
		--    z ≈ a + ((a*a)*(c*c)*(c*c)/20 - c*c)*(a*a*a)/6

		local z
		if c > EPS then
			z = j / c
		else
			local a = dt * f
			z = a + ((a * a) * (c * c) * (c * c) / 20 - c * c) * (a * a * a) / 6
		end

		-- Frequencies approaching 0 present a similar problem.
		-- We want an approximation for y as f approaches 0, where:
		--    y = sin(dt*f*c)/(f*c)
		-- Substitute b=dt*c:
		--    y = sin(b*c)/b
		-- Now reapply the process from z.

		local y
		if f * c > EPS then
			y = j / (f * c)
		else
			local b = f * c
			y = dt + ((dt * dt) * (b * b) * (b * b) / 20 - b * b) * (dt * dt * dt) / 6
		end

		p1 = (offset * (i + d * z) + v0 * y) * decay + g
		v1 = (v0 * (i - z * d) - offset * (z * f)) * decay
	else -- Overdamped
		local c = math.sqrt(d * d - 1)

		local r1 = -f * (d - c)
		local r2 = -f * (d + c)

		local co2 = (v0 - offset * r1) / (2 * f * c)
		local co1 = offset - co2

		local e1 = co1 * math.exp(r1 * dt)
		local e2 = co2 * math.exp(r2 * dt)

		p1 = e1 + e2 + g
		v1 = e1 * r1 + e2 * r2
	end

	local complete = math.abs(v1) < VELOCITY_THRESHOLD and math.abs(p1 - g) < POSITION_THRESHOLD

	return {
		complete = complete,
		value = complete and g or p1,
		velocity = v1,
	}
end

return Spring
end
modules[nodes["Themes/Amethyst"]] = function(script, require)
return {
	Name = "Amethyst",
	Accent = Color3.fromRGB(97, 62, 167),

	AcrylicMain = Color3.fromRGB(20, 20, 20),
	AcrylicBorder = Color3.fromRGB(110, 90, 130),
	AcrylicGradient = ColorSequence.new(Color3.fromRGB(85, 57, 139), Color3.fromRGB(40, 25, 65)),
	AcrylicNoise = 0.92,

	TitleBarLine = Color3.fromRGB(95, 75, 110),
	Tab = Color3.fromRGB(160, 140, 180),

	Element = Color3.fromRGB(140, 120, 160),
	ElementBorder = Color3.fromRGB(60, 50, 70),
	InElementBorder = Color3.fromRGB(100, 90, 110),
	ElementTransparency = 0.87,

	ToggleSlider = Color3.fromRGB(140, 120, 160),
	ToggleToggled = Color3.fromRGB(0, 0, 0),

	SliderRail = Color3.fromRGB(140, 120, 160),

	DropdownFrame = Color3.fromRGB(170, 160, 200),
	DropdownHolder = Color3.fromRGB(60, 45, 80),
	DropdownBorder = Color3.fromRGB(50, 40, 65),
	DropdownOption = Color3.fromRGB(140, 120, 160),

	Keybind = Color3.fromRGB(140, 120, 160),

	Input = Color3.fromRGB(140, 120, 160),
	InputFocused = Color3.fromRGB(20, 10, 30),
	InputIndicator = Color3.fromRGB(170, 150, 190),

	Dialog = Color3.fromRGB(60, 45, 80),
	DialogHolder = Color3.fromRGB(45, 30, 65),
	DialogHolderLine = Color3.fromRGB(40, 25, 60),
	DialogButton = Color3.fromRGB(60, 45, 80),
	DialogButtonBorder = Color3.fromRGB(95, 80, 110),
	DialogBorder = Color3.fromRGB(85, 70, 100),
	DialogInput = Color3.fromRGB(70, 55, 85),
	DialogInputLine = Color3.fromRGB(175, 160, 190),

	Text = Color3.fromRGB(240, 240, 240),
	SubText = Color3.fromRGB(170, 170, 170),
	Hover = Color3.fromRGB(140, 120, 160),
	HoverChange = 0.04,
}
end
modules[nodes["Themes/Aqua"]] = function(script, require)
return {
	Name = "Aqua",
	Accent = Color3.fromRGB(60, 165, 165),

	AcrylicMain = Color3.fromRGB(20, 20, 20),
	AcrylicBorder = Color3.fromRGB(50, 100, 100),
	AcrylicGradient = ColorSequence.new(Color3.fromRGB(60, 140, 140), Color3.fromRGB(40, 80, 80)),
	AcrylicNoise = 0.92,

	TitleBarLine = Color3.fromRGB(60, 120, 120),
	Tab = Color3.fromRGB(140, 180, 180),

	Element = Color3.fromRGB(110, 160, 160),
	ElementBorder = Color3.fromRGB(40, 70, 70),
	InElementBorder = Color3.fromRGB(80, 110, 110),
	ElementTransparency = 0.84,

	ToggleSlider = Color3.fromRGB(110, 160, 160),
	ToggleToggled = Color3.fromRGB(0, 0, 0),

	SliderRail = Color3.fromRGB(110, 160, 160),

	DropdownFrame = Color3.fromRGB(160, 200, 200),
	DropdownHolder = Color3.fromRGB(40, 80, 80),
	DropdownBorder = Color3.fromRGB(40, 65, 65),
	DropdownOption = Color3.fromRGB(110, 160, 160),

	Keybind = Color3.fromRGB(110, 160, 160),

	Input = Color3.fromRGB(110, 160, 160),
	InputFocused = Color3.fromRGB(20, 10, 30),
	InputIndicator = Color3.fromRGB(130, 170, 170),

	Dialog = Color3.fromRGB(40, 80, 80),
	DialogHolder = Color3.fromRGB(30, 60, 60),
	DialogHolderLine = Color3.fromRGB(25, 50, 50),
	DialogButton = Color3.fromRGB(40, 80, 80),
	DialogButtonBorder = Color3.fromRGB(80, 110, 110),
	DialogBorder = Color3.fromRGB(50, 100, 100),
	DialogInput = Color3.fromRGB(45, 90, 90),
	DialogInputLine = Color3.fromRGB(130, 170, 170),

	Text = Color3.fromRGB(240, 240, 240),
	SubText = Color3.fromRGB(170, 170, 170),
	Hover = Color3.fromRGB(110, 160, 160),
	HoverChange = 0.04,
}
end
modules[nodes["Themes/Dark"]] = function(script, require)
return {
	Name = "Dark",
	Accent = Color3.fromRGB(96, 205, 255),

	AcrylicMain = Color3.fromRGB(60, 60, 60),
	AcrylicBorder = Color3.fromRGB(90, 90, 90),
	AcrylicGradient = ColorSequence.new(Color3.fromRGB(40, 40, 40), Color3.fromRGB(40, 40, 40)),
	AcrylicNoise = 0.9,

	TitleBarLine = Color3.fromRGB(75, 75, 75),
	Tab = Color3.fromRGB(120, 120, 120),

	Element = Color3.fromRGB(120, 120, 120),
	ElementBorder = Color3.fromRGB(35, 35, 35),
	InElementBorder = Color3.fromRGB(90, 90, 90),
	ElementTransparency = 0.87,

	ToggleSlider = Color3.fromRGB(120, 120, 120),
	ToggleToggled = Color3.fromRGB(0, 0, 0),

	SliderRail = Color3.fromRGB(120, 120, 120),

	DropdownFrame = Color3.fromRGB(160, 160, 160),
	DropdownHolder = Color3.fromRGB(45, 45, 45),
	DropdownBorder = Color3.fromRGB(35, 35, 35),
	DropdownOption = Color3.fromRGB(120, 120, 120),

	Keybind = Color3.fromRGB(120, 120, 120),

	Input = Color3.fromRGB(160, 160, 160),
	InputFocused = Color3.fromRGB(10, 10, 10),
	InputIndicator = Color3.fromRGB(150, 150, 150),

	Dialog = Color3.fromRGB(45, 45, 45),
	DialogHolder = Color3.fromRGB(35, 35, 35),
	DialogHolderLine = Color3.fromRGB(30, 30, 30),
	DialogButton = Color3.fromRGB(45, 45, 45),
	DialogButtonBorder = Color3.fromRGB(80, 80, 80),
	DialogBorder = Color3.fromRGB(70, 70, 70),
	DialogInput = Color3.fromRGB(55, 55, 55),
	DialogInputLine = Color3.fromRGB(160, 160, 160),

	Text = Color3.fromRGB(240, 240, 240),
	SubText = Color3.fromRGB(170, 170, 170),
	Hover = Color3.fromRGB(120, 120, 120),
	HoverChange = 0.07,
}
end
modules[nodes["Themes/Darker"]] = function(script, require)
return {
	Name = "Darker",
	Accent = Color3.fromRGB(72, 138, 182),

	AcrylicMain = Color3.fromRGB(30, 30, 30),
	AcrylicBorder = Color3.fromRGB(60, 60, 60),
	AcrylicGradient = ColorSequence.new(Color3.fromRGB(25, 25, 25), Color3.fromRGB(15, 15, 15)),
	AcrylicNoise = 0.94,

	TitleBarLine = Color3.fromRGB(65, 65, 65),
	Tab = Color3.fromRGB(100, 100, 100),

	Element = Color3.fromRGB(70, 70, 70),
	ElementBorder = Color3.fromRGB(25, 25, 25),
	InElementBorder = Color3.fromRGB(55, 55, 55),
	ElementTransparency = 0.82,

	DropdownFrame = Color3.fromRGB(120, 120, 120),
	DropdownHolder = Color3.fromRGB(35, 35, 35),
	DropdownBorder = Color3.fromRGB(25, 25, 25),

	Dialog = Color3.fromRGB(35, 35, 35),
	DialogHolder = Color3.fromRGB(25, 25, 25),
	DialogHolderLine = Color3.fromRGB(20, 20, 20),
	DialogButton = Color3.fromRGB(35, 35, 35),
	DialogButtonBorder = Color3.fromRGB(55, 55, 55),
	DialogBorder = Color3.fromRGB(50, 50, 50),
	DialogInput = Color3.fromRGB(45, 45, 45),
	DialogInputLine = Color3.fromRGB(120, 120, 120),
}
end
modules[nodes["Themes"]] = function(script, require)
local Themes: any = {
	Names = {
		"Midnight",
		"Dark",
		"Darker",
		"Light",
		"Aqua",
		"Amethyst",
		"Rose",
	},
}

for _, Theme in next, script:GetChildren() do
	local Required = require(Theme)
	Themes[Required.Name] = Required
end

return Themes
end
modules[nodes["Themes/Light"]] = function(script, require)
return {
	Name = "Light",
	Accent = Color3.fromRGB(0, 103, 192),

	AcrylicMain = Color3.fromRGB(200, 200, 200),
	AcrylicBorder = Color3.fromRGB(120, 120, 120),
	AcrylicGradient = ColorSequence.new(Color3.fromRGB(255, 255, 255), Color3.fromRGB(255, 255, 255)),
	AcrylicNoise = 0.96,

	TitleBarLine = Color3.fromRGB(160, 160, 160),
	Tab = Color3.fromRGB(90, 90, 90),

	Element = Color3.fromRGB(255, 255, 255),
	ElementBorder = Color3.fromRGB(180, 180, 180),
	InElementBorder = Color3.fromRGB(150, 150, 150),
	ElementTransparency = 0.65,

	ToggleSlider = Color3.fromRGB(40, 40, 40),
	ToggleToggled = Color3.fromRGB(255, 255, 255),

	SliderRail = Color3.fromRGB(40, 40, 40),

	DropdownFrame = Color3.fromRGB(200, 200, 200),
	DropdownHolder = Color3.fromRGB(240, 240, 240),
	DropdownBorder = Color3.fromRGB(200, 200, 200),
	DropdownOption = Color3.fromRGB(150, 150, 150),

	Keybind = Color3.fromRGB(120, 120, 120),

	Input = Color3.fromRGB(200, 200, 200),
	InputFocused = Color3.fromRGB(100, 100, 100),
	InputIndicator = Color3.fromRGB(80, 80, 80),

	Dialog = Color3.fromRGB(255, 255, 255),
	DialogHolder = Color3.fromRGB(240, 240, 240),
	DialogHolderLine = Color3.fromRGB(228, 228, 228),
	DialogButton = Color3.fromRGB(255, 255, 255),
	DialogButtonBorder = Color3.fromRGB(190, 190, 190),
	DialogBorder = Color3.fromRGB(140, 140, 140),
	DialogInput = Color3.fromRGB(250, 250, 250),
	DialogInputLine = Color3.fromRGB(160, 160, 160),

	Text = Color3.fromRGB(0, 0, 0),
	SubText = Color3.fromRGB(40, 40, 40),
	Hover = Color3.fromRGB(50, 50, 50),
	HoverChange = 0.16,
}
end
modules[nodes["Themes/Midnight"]] = function(script, require)
return {
	Name = "Midnight",
	Accent = Color3.fromRGB(139, 155, 255),

	AcrylicMain = Color3.fromRGB(17, 21, 34),
	AcrylicBorder = Color3.fromRGB(62, 73, 105),
	AcrylicGradient = ColorSequence.new(Color3.fromRGB(18, 23, 39), Color3.fromRGB(18, 23, 39)),
	AcrylicNoise = 1,

	TitleBarLine = Color3.fromRGB(51, 62, 88),
	Tab = Color3.fromRGB(138, 155, 255),

	Element = Color3.fromRGB(104, 119, 161),
	ElementBorder = Color3.fromRGB(55, 66, 96),
	InElementBorder = Color3.fromRGB(71, 82, 114),
	ElementTransparency = 0.9,

	ToggleSlider = Color3.fromRGB(120, 120, 120),
	ToggleToggled = Color3.fromRGB(0, 0, 0),

	SliderRail = Color3.fromRGB(120, 120, 120),

	DropdownFrame = Color3.fromRGB(160, 160, 160),
	DropdownHolder = Color3.fromRGB(23, 29, 46),
	DropdownBorder = Color3.fromRGB(35, 35, 35),
	DropdownOption = Color3.fromRGB(120, 120, 120),

	Keybind = Color3.fromRGB(120, 120, 120),

	Input = Color3.fromRGB(160, 160, 160),
	InputFocused = Color3.fromRGB(10, 10, 10),
	InputIndicator = Color3.fromRGB(150, 150, 150),

	Dialog = Color3.fromRGB(45, 45, 45),
	DialogHolder = Color3.fromRGB(35, 35, 35),
	DialogHolderLine = Color3.fromRGB(30, 30, 30),
	DialogButton = Color3.fromRGB(45, 45, 45),
	DialogButtonBorder = Color3.fromRGB(80, 80, 80),
	DialogBorder = Color3.fromRGB(70, 70, 70),
	DialogInput = Color3.fromRGB(55, 55, 55),
	DialogInputLine = Color3.fromRGB(160, 160, 160),

	Text = Color3.fromRGB(235, 240, 255),
	SubText = Color3.fromRGB(154, 167, 198),
	Hover = Color3.fromRGB(120, 120, 120),
	HoverChange = 0.07,
}
end
modules[nodes["Themes/Rose"]] = function(script, require)
return {
	Name = "Rose",
	Accent = Color3.fromRGB(180, 55, 90),

	AcrylicMain = Color3.fromRGB(40, 40, 40),
	AcrylicBorder = Color3.fromRGB(130, 90, 110),
	AcrylicGradient = ColorSequence.new(Color3.fromRGB(190, 60, 135), Color3.fromRGB(165, 50, 70)),
	AcrylicNoise = 0.92,

	TitleBarLine = Color3.fromRGB(140, 85, 105),
	Tab = Color3.fromRGB(180, 140, 160),

	Element = Color3.fromRGB(200, 120, 170),
	ElementBorder = Color3.fromRGB(110, 70, 85),
	InElementBorder = Color3.fromRGB(120, 90, 90),
	ElementTransparency = 0.86,

	ToggleSlider = Color3.fromRGB(200, 120, 170),
	ToggleToggled = Color3.fromRGB(0, 0, 0),

	SliderRail = Color3.fromRGB(200, 120, 170),

	DropdownFrame = Color3.fromRGB(200, 160, 180),
	DropdownHolder = Color3.fromRGB(120, 50, 75),
	DropdownBorder = Color3.fromRGB(90, 40, 55),
	DropdownOption = Color3.fromRGB(200, 120, 170),

	Keybind = Color3.fromRGB(200, 120, 170),

	Input = Color3.fromRGB(200, 120, 170),
	InputFocused = Color3.fromRGB(20, 10, 30),
	InputIndicator = Color3.fromRGB(170, 150, 190),

	Dialog = Color3.fromRGB(120, 50, 75),
	DialogHolder = Color3.fromRGB(95, 40, 60),
	DialogHolderLine = Color3.fromRGB(90, 35, 55),
	DialogButton = Color3.fromRGB(120, 50, 75),
	DialogButtonBorder = Color3.fromRGB(155, 90, 115),
	DialogBorder = Color3.fromRGB(100, 70, 90),
	DialogInput = Color3.fromRGB(135, 55, 80),
	DialogInputLine = Color3.fromRGB(190, 160, 180),

	Text = Color3.fromRGB(240, 240, 240),
	SubText = Color3.fromRGB(170, 170, 170),
	Hover = Color3.fromRGB(200, 120, 170),
	HoverChange = 0.04,
}
end
local function bundledRequire(module)
    if cache[module] ~= nil then return cache[module] end
    local factory = assert(modules[module], "Missing bundled module: " .. tostring(module and module.Name))
    local value = factory(module, bundledRequire)
    cache[module] = value
    return value
end
return bundledRequire(nodes[""])

end)()
local makeMenu = (function()
-- Menu adapter for the locally bundled Fluent 1.1.0 source.
return function(App, Fluent)
    local alive = true
    local synchronizing = false
    local controls = {}
    local refreshSilentProbability
    local function value(key)
        if key=="SilentProbability" then return App:GetSilentProbability() end
        return App.Config[key]
    end
    local function write(key, current)
        if alive and not synchronizing and value(key) ~= current then
            App:Set(key, current)
            if key=="SilentProbability" and refreshSilentProbability then refreshSilentProbability() end
        end
    end
    local camera = workspace.CurrentCamera
    local viewport = camera and camera.ViewportSize or Vector2.new(1280, 720)
    Fluent.TouchLayout=game:GetService("UserInputService").TouchEnabled or viewport.X<600 or viewport.Y<430
    local width = math.min(Fluent.TouchLayout and 920 or 760,math.max(220,viewport.X-24))
    local height = math.min(Fluent.TouchLayout and 720 or 570,math.max(160,viewport.Y-32))
    local window = Fluent:CreateWindow({
        Title = "Mzp中心",
        SubTitle = "控制中心  ·  Right Shift",
        TabWidth = viewport.X<700 and 118 or 148,
        Size = UDim2.fromOffset(width, height),
        Acrylic = false,
        Theme = "Midnight",
        MinimizeKey = Enum.KeyCode.RightShift,
    })
    Fluent:ToggleTransparency(true)
    local palette=ColorSequence.new({
        ColorSequenceKeypoint.new(0,Color3.fromRGB(69,135,255)),
        ColorSequenceKeypoint.new(0.5,Color3.fromRGB(82,221,236)),
        ColorSequenceKeypoint.new(1,Color3.fromRGB(255,136,207)),
    })
    local paint=window.AcrylicPaint.Frame
    local background=paint:FindFirstChild("Background")
    function App:UpdateUITransparency()
        if background and background.Parent then background.BackgroundTransparency=self.Config.UITransparency end
        paint.BackgroundTransparency=1
    end
    App:UpdateUITransparency()
    if background then
        background.BackgroundColor3=Color3.new(1,1,1)
        local gradient=Instance.new("UIGradient")
        gradient.Name="MzpBlueCyanPink"
        gradient.Color=ColorSequence.new({
            ColorSequenceKeypoint.new(0,Color3.fromRGB(13,31,66)),
            ColorSequenceKeypoint.new(0.48,Color3.fromRGB(10,40,52)),
            ColorSequenceKeypoint.new(1,Color3.fromRGB(47,23,54)),
        })
        gradient.Rotation=24;gradient.Parent=background
    end
    for _,child in paint:GetChildren() do
        if child:IsA("Frame") and child~=background and child:FindFirstChildOfClass("UIGradient") then child.BackgroundTransparency=0.92 end
    end
    local border=Instance.new("UIStroke")
    border.Name="MzpGradientBorder";border.ApplyStrokeMode=Enum.ApplyStrokeMode.Border
    border.Thickness=1.2;border.Transparency=0.25;border.Color=Color3.new(1,1,1);border.Parent=window.Root
    local borderGradient=Instance.new("UIGradient")
    borderGradient.Color=palette;borderGradient.Rotation=24;borderGradient.Parent=border
    local stripe=Instance.new("Frame")
    stripe.Name="MzpHeaderAccent";stripe.BorderSizePixel=0;stripe.BackgroundColor3=Color3.new(1,1,1)
    stripe.Size=UDim2.new(1,-30,0,2);stripe.Position=UDim2.fromOffset(15,39);stripe.ZIndex=3;stripe.Parent=window.Root
    local stripeGradient=Instance.new("UIGradient")
    stripeGradient.Color=palette;stripeGradient.Parent=stripe
    for _,object in window.Root:GetDescendants() do
        if object:IsA("ScrollingFrame") then
            object.ScrollBarThickness=4
            object.ScrollBarImageColor3=Color3.fromRGB(99,211,235)
            object.ElasticBehavior=Enum.ElasticBehavior.WhenScrollable
        end
    end
    local tabs = {}
    -- Explicit creation order also fixes the navigation order on narrow screens.
    local pages = {
        {"Home", "总览", "layout-dashboard"},
        {"Visual", "人物绘制", "eye"},
        {"Resources", "物资标记", "package"},
        {"AimPage", "平滑自瞄", "crosshair"},
        {"SilentPage", "静默自瞄", "target"},
        {"Combat", "战斗设置", "sliders"},
        {"Movement", "移动传送", "map-pin"},
        {"Pickup", "现金拾取", "banknote"},
        {"Farm", "ATM 农场", "landmark"},
        {"Safe", "保险箱", "lock"},
        {"Settings", "界面设置", "settings"},
    }
    for _, page in ipairs(pages) do
        tabs[page[1]]=window:AddTab({Title=page[2],Icon=page[3]})
    end
    tabs.Players=tabs.Visual:AddSection("显示开关")
    tabs.PlayerRange=tabs.Visual:AddSection("距离与刷新")
    tabs.PlayerColors=tabs.Visual:AddSection("遮挡与配色")
    tabs.Loot=tabs.Resources:AddSection("标记类型")
    tabs.LootRange=tabs.Resources:AddSection("显示范围与过滤")
    tabs.LootColors=tabs.Resources:AddSection("标记配色")
    tabs.Aim=tabs.AimPage:AddSection("启用与触发")
    tabs.AimTarget=tabs.AimPage:AddSection("目标与平滑")
    tabs.AimRange=tabs.AimPage:AddSection("范围圈")
    tabs.AimStatus=tabs.AimPage:AddSection("当前状态")
    tabs.Silent=tabs.SilentPage:AddSection("启用与部位概率")
    tabs.SilentRange=tabs.SilentPage:AddSection("距离与范围圈")
    tabs.SilentStatus=tabs.SilentPage:AddSection("当前状态")
    tabs.Prediction=tabs.Combat:AddSection("目标过滤与弹道")
    tabs.Stability=tabs.Combat:AddSection("枪械稳定")
    tabs.Vehicle=tabs.Combat:AddSection("车内范围圈")
    tabs.Environment=tabs.Settings:AddSection("环境与夜视")
    tabs.Appearance=tabs.Settings:AddSection("界面外观")
    tabs.Config=tabs.Settings:AddSection("配置管理")
    tabs.Session=tabs.Settings:AddSection("会话操作")
    local function toggle(tab, key, title, description)
        local option = tab:AddToggle(key, {
            Title = title, Description = description, Default = value(key),
            Callback = function(current) write(key, current) end,
        })
        controls[key] = option
        return option
    end
    local function slider(tab, key, title, min, max, rounding, description)
        local option = tab:AddSlider(key, {
            Title = title, Description = description, Default = value(key),
            Min = min, Max = max, Rounding = rounding or 0,
            Callback = function(current) write(key, current) end,
        })
        controls[key] = option
        return option
    end
    local function dropdown(tab, key, title, values, description)
        local option = tab:AddDropdown(key, {
            Title = title, Description = description, Default = table.find(values, value(key)) or 1,
            Values = values, Multi = false,
            Callback = function(current) write(key, current) end,
        })
        controls[key] = option
        return option
    end
    local function color(tab, key, title)
        local option = tab:AddColorpicker(key, {
            Title = title, Default = value(key),
            Callback = function(current) write(key, current) end,
        })
        controls[key] = option
        return option
    end
    local function paragraph(tab, title, content)
        return tab:AddParagraph({Title = title, Content = content})
    end

    paragraph(tabs.Home, "Mzp中心", "点击彩边悬浮“Z”或按右 Shift 开关菜单。窄屏点“分类”切换页面；上下滑动翻页，横拖滑块调值，点数值可输入。距离单位 studs，范围圈单位 px。")
    local inputStatus = paragraph(tabs.AimStatus, "设备与自瞄触发", "正在识别设备。")
    local aimStatus = paragraph(tabs.AimStatus, "平滑自瞄状态", "等待激活。")
    local summary = paragraph(tabs.Home, "运行状态", "正在读取状态…")
    local recoveryStatus=paragraph(tabs.Home,"稳定性恢复","任务异常时退避重试；等待服务器返回的请求不会重复提交。")
    local silentStatus = paragraph(tabs.SilentStatus, "静默射击适配", "等待适配状态。")
    local performance = paragraph(tabs.Home, "绘制性能", "缓存读取，复用绘制对象。")
    paragraph(tabs.Home, "功能约定", "人物 ESP 排除队友和同阵营。两种自瞄互斥，并检查遮挡。功能开关和状态以实时适配结果为准。")

    toggle(tabs.Players, "PlayerESP", "人物 ESP", "显示有效敌人，排除自己、队友、同阵营和死亡人物。")
    local parts = tabs.Players
    toggle(parts, "Boxes", "人物方框")
    toggle(parts, "Names", "名称与距离")
    toggle(parts, "Identities", "身份与通缉", "显示警察、辛迪加或无阵营身份，以及当前通缉星级。")
    toggle(parts, "HealthBars", "血量条")
    toggle(parts, "Skeleton", "人物骨骼")
    toggle(parts, "HeldItems", "当前手持物")
    local playerRange = tabs.PlayerRange
    slider(playerRange, "PlayerDistance", "最大显示距离 · studs", 100, 5000, 0)
    slider(playerRange, "ESPHz", "ESP 读取频率 · Hz", 10, 60, 0, "降低频率可减少读取开销；绘制对象持续复用。")
    color(tabs.PlayerColors, "VisibleColor", "掩体外颜色 · 红色")
    color(tabs.PlayerColors, "OccludedColor", "掩体内颜色 · 绿色")
    paragraph(tabs.PlayerColors, "逐部位遮挡", "头、躯干、手臂、腿脚分别多点检测。任一部位露出为红色，全部遮挡为绿色；车窗不阻挡，车身和建筑仍阻挡。")

    toggle(tabs.Loot, "LootCash", "现金 / 金库现金堆标记","识别零散现金、托盘现金和金库中央现金堆；显示已复制的真实余额。")
    color(tabs.LootColors, "CashColor", "现金颜色")
    toggle(tabs.Loot, "LootSafe", "保险箱标记")
    toggle(tabs.Loot,"LootValuables","变卖物透视 · 金砖 / 珠宝 / 商品","显示可变卖物名称、真实品级、基础售价和距离；不包含掉落武器。")
    paragraph(tabs.LootColors,"变卖物品级色","普通：白色 · 优良：浅绿 · 稀有：粉紫 · 传奇：金橙 · 任务 / 活动：紫色。使用游戏原生色表；售价为物品资料中的基础值。")
    color(tabs.LootColors, "SafeColor", "保险箱颜色")
    toggle(tabs.Loot, "LootATM", "ATM 标记")
    color(tabs.LootColors, "ATMColor", "ATM 颜色")
    slider(tabs.LootRange, "LootDistance", "最大显示距离 · studs", 100, 6000, 0)
    toggle(tabs.LootRange, "HideEmpty", "隐藏已空 / 已损坏物资", "仅使用已识别的真实物资状态。")
    toggle(tabs.Environment,"NightVision","夜视","提高暗处亮度；关闭或卸载时恢复画面设置。")
    slider(tabs.Environment,"NightVisionStrength","夜视强度",0.2,2,1)

    toggle(tabs.Prediction,"AimSkipDowned","倒地不瞄","平滑与静默共用；目标倒地后立即退出筛选，恢复后可重新选中。")
    toggle(tabs.Stability,"WeaponStability","枪械稳定 · 30% 后座减弱 + 20% 防抖","一个开关同时生效：保留 70% 瞄准后座与 80% 开枪镜头抖动；关闭恢复。")
    toggle(tabs.Prediction,"AimPrediction","远距离自动预判","自动匹配枪械弹速、目标速度、下坠和风偏；平滑与静默共用。")
    toggle(tabs.Prediction,"AimVehicleTargets","识别车辆乘员","同时支持步行、奔跑和车辆乘员，保留遮挡判断。")
    local predictionStatus=paragraph(tabs.Prediction,"预判状态","等待持枪目标。")
    dropdown(tabs.Vehicle,"VehicleCircleMode","车内圈心",{"原生准星","固定中心"},"原生准星：按汽车、摩托车和第一人称射击偏移对齐；固定中心：保持屏幕中央。两者都不跟随鼠标。")
    toggle(tabs.Vehicle,"VehicleFOVEnabled","使用车内独立范围","上车自动切换，下车恢复步行半径；显示圈与目标判定共用同一范围。")
    slider(tabs.Vehicle,"VehicleAimFOV","车内平滑圈半径 · px",20,600,0)
    slider(tabs.Vehicle,"VehicleSilentFOV","车内静默圈半径 · px",20,600,0)

    toggle(tabs.Aim, "AimEnabled", "平滑自瞄", "启用时关闭静默自瞄。遮挡或目标失效时释放。")
    dropdown(tabs.Aim, "MobileAimMode", "移动端自瞄触发", {"长按开镜", "开火触发"}, "自动识别设备。长按游戏开镜键触发，松手停止；或检测实际开火触发。")
    dropdown(tabs.Aim, "AimMode", "桌面激活方式", {"Hold", "Toggle"}, "Hold：按住；Toggle：按一次切换。")
    local keyOption
    keyOption = tabs.Aim:AddKeybind("AimActivationKey", {
        Title = "激活按键", Description = "默认鼠标右键；右 Shift 留给菜单。",
        Default = value("AimKey") == "MouseButton2" and "MouseRight" or value("AimKey"),
        Mode = "Hold",
        ChangedCallback = function()
            local name = keyOption.Value
            write("AimKey", name == "MouseRight" and "MouseButton2" or name == "MouseLeft" and "MouseButton1" or name)
        end,
    })
    controls.AimKey = keyOption
    dropdown(tabs.AimTarget, "AimPart", "瞄准部位", {"Head", "Torso"}, "Head：头部；Torso：躯干。")
    slider(tabs.AimRange, "AimFOV", "范围圈半径 · px", 20, 600, 0)
    paragraph(tabs.AimRange, "圈心与判定", "步行固定画面中心；车内由“车内范围圈”设置决定。显示圈与目标判定一致，不跟随鼠标。")
    toggle(tabs.AimRange, "AimShowFOV", "显示范围圈")
    slider(tabs.AimTarget, "AimDistance", "最大目标距离 · studs", 50, 3000, 0)
    slider(tabs.AimTarget, "AimSmooth", "平滑系数", 1, 30, 1, "按时间计算转向，减少不同帧率下的差异。")

    toggle(tabs.Silent, "SilentEnabled", "静默自瞄", "启用时关闭平滑自瞄；适配状态见本页下方。")
    local partNames={Head="头",Torso="身体",Feet="脚"}
    local partCodes={["头"]="Head",["身体"]="Torso",["脚"]="Feet"}
    local regionOption
    local function shownRegions()
        local shown={}
        for key,on in value("SilentParts") do if on then shown[partNames[key]]=true end end
        return shown
    end
    local initialRegions={}
    for label in shownRegions() do table.insert(initialRegions,label) end
    regionOption=tabs.Silent:AddDropdown("SilentRegions",{
        Title="瞄准部位 · 最多两个",Values={"头","身体","脚"},Multi=true,Default=initialRegions,AllowNull=false,
        Callback=function(selected)
            if synchronizing or not alive then return end
            local codes={}
            for label,on in selected do if on and partCodes[label] then codes[partCodes[label]]=true end end
            if not App:Set("SilentParts",codes) and regionOption then
                synchronizing=true;regionOption:SetValue(shownRegions());synchronizing=false
            end
            if refreshSilentProbability then refreshSilentProbability() end
        end,
    })
    local probabilityOption=slider(tabs.Silent,"SilentProbability","静默概率 · %",0,100,0,"单选调节干预概率；双选调节两个部位的比例。")
    local probabilityTitle,probabilityDescription
    refreshSilentProbability=function()
        local ordered={}
        for _,key in {"Head","Torso","Feet"} do
            if value("SilentParts")[key] then table.insert(ordered,partNames[key]) end
        end
        local probability=value("SilentProbability")
        local title,description
        if #ordered==2 then
            title=string.format("%s %d%% ↔ %s %d%%",ordered[1],probability,ordered[2],100-probability)
            description="向右增加前一个部位的比例；居中各占一半。每发只做一次部位抽样，不额外叠加总干预概率。"
        else
            title=string.format("%s · 干预概率 %d%%",ordered[1] or "头",probability)
            description="0% 保持原射击；100% 对有效目标尝试干预。单选和双选分别记忆滑块数值。"
        end
        local wasSynchronizing=synchronizing
        synchronizing=true
        if probabilityOption.Value~=probability then probabilityOption:SetValue(probability) end
        if probabilityTitle~=title then probabilityOption:SetTitle(title);probabilityTitle=title end
        if probabilityDescription~=description then probabilityOption:SetDesc(description);probabilityDescription=description end
        synchronizing=wasSynchronizing
    end
    refreshSilentProbability()
    slider(tabs.SilentRange, "SilentFOV", "范围圈半径 · px", 20, 600, 0)
    toggle(tabs.SilentRange, "SilentShowFOV", "显示范围圈")
    slider(tabs.SilentRange, "SilentDistance", "最大目标距离 · studs", 50, 3000, 0)
    paragraph(tabs.SilentStatus, "射击验证", "客户端干预与服务器命中分别记录；本页展示适配、拦截和失败状态。")

    local pickup = tabs.Pickup:AddSection("现金与金库拾取")
    toggle(pickup, "PickupEnabled", "自动拾取周围现金")
    slider(pickup, "PickupRange", "拾取范围 · studs", 3, 100, 0)
    paragraph(pickup,"拾取范围","每 0.1 秒检查附近现金。金库中央现金堆最多 14 studs、托盘现金最多 10 studs；等待原生收取流程完成后继续。")
    local safe=tabs.Safe:AddSection("保险箱自动解密")
    toggle(safe,"AutoSafeEnabled","自动解密附近保险箱","自动交互并逐位输入数字序列；移动或 ATM 农场运行时暂停。")
    slider(safe,"AutoSafeRange","保险箱交互范围 · studs",3,14,0)
    local safeStatus=paragraph(safe,"解密状态","尚未启动。")
    local atm = tabs.Farm:AddSection("ATM 自动掠夺")
    toggle(atm, "ATMFarmEnabled", "启动 ATM 农场", "遍历可用 ATM，过滤已被掠夺、损坏或无效对象。")
    local atmTiming=tabs.Farm:AddSection("传送与击打间隔")
    slider(atmTiming, "ATMMinDelay", "最短传送间隔 · 秒", 6, 9, 1)
    slider(atmTiming, "ATMMaxDelay", "最长传送间隔 · 秒", 6, 9, 1)
    slider(atmTiming,"ATMHitInterval","击打间隔 · 秒",0.21,0.72,2,"默认 0.22 秒；击打受游戏实际冷却与命中反馈影响。")
    local atmDiscovery=tabs.Farm:AddSection("地图发现与列表")
    toggle(atmDiscovery, "ATMDiscover", "自动发现未加载区域", "无可用机器时按分区移动发现 ATM，坐标持久缓存；扫描遵守 6–9 秒间隔。")
    atmDiscovery:AddButton({Title = "刷新 ATM 列表", Callback = function() App:RefreshATMs() end})
    atmDiscovery:AddButton({Title = "重新扫描分区", Callback = function() App:ResetDiscovery() end})
    local farmStatus=paragraph(tabs.Farm,"当前农场状态","未启动。")
    paragraph(tabs.Farm,"加载说明","尚未复制到客户端的 ATM 需等待地图区域加载。")

    local waypointStatus=paragraph(tabs.Movement,"当前地图标点","请先在游戏地图上设置标点。")
    tabs.Movement:AddButton({Title="传送到地图标点",Description="读取当前标点，停止 ATM 农场后分段前往。",Callback=function()
        local ok,reason=App:StartWaypointTravel()
        if not ok then App.Status.Navigation=reason end
    end})
    tabs.Movement:AddButton({Title="取消标点传送",Callback=function() App:CancelWaypointTravel() end})
    local movementStatus=paragraph(tabs.Movement,"传送状态","尚未启动。")
    local movement=tabs.Movement:AddSection("固定移动速度")
    paragraph(movement,"传送与飞行速度","固定 16 studs/s，不提供调速或穿墙。首次位置回滚立即停止并冷却；游戏服务器的具体检测规则无法从客户端保证。")
    local flight=tabs.Movement:AddSection("同原理飞行")
    toggle(flight,"FlightEnabled","开启飞行","桌面 WASD、空格上升、Ctrl 下降；手机使用屏幕方向键和升降键。开始传送时自动退出。")
    local flightStatus=paragraph(flight,"飞行状态","飞行未开启。")

    paragraph(tabs.Appearance, "界面", "本地 Fluent 源码 · 蓝青粉渐变 · 关闭 Acrylic 模糊\n桌面：Right Shift / 悬浮按钮；触屏：悬浮按钮，支持拖动。")
    slider(tabs.Appearance,"UITransparency","背景透明度",0,0.75,2,"0 为不透明，默认 0.35；只调整背景，文字保持清晰。")
    tabs.Config:AddButton({Title = "保存当前配置", Callback = function() App:SaveConfig() end})
    tabs.Config:AddButton({Title = "加载配置", Callback = function() App:LoadConfig() end})
    tabs.Config:AddButton({Title = "恢复默认设置", Callback = function() App:ResetConfig() end})
    tabs.Session:AddButton({Title = "卸载脚本", Description = "停止功能、移除绘制并断开监听。", Callback = function() App:Unload() end})

    local function refresh()
        if not alive or Fluent.Unloaded then return end
        synchronizing = true
        local currentRegions=shownRegions()
        local same=true
        for _,label in {"头","身体","脚"} do
            if (regionOption.Value[label]==true)~=(currentRegions[label]==true) then same=false end
        end
        if not same then regionOption:SetValue(currentRegions) end
        refreshSilentProbability()
        for key, option in pairs(controls) do
            local current = value(key)
            if key == "AimKey" then
                local shown = current == "MouseButton2" and "MouseRight" or current == "MouseButton1" and "MouseLeft" or current
                if option.Value ~= shown then option:SetValue(shown, "Hold") end
            elseif option.Value ~= current then
                if option.Type == "Colorpicker" then option:SetValueRGB(current)
                else option:SetValue(current) end
            end
        end
        synchronizing = false
        local status = App.Status or {}
        local function update(card, text)
            text = tostring(text or "等待状态。")
            if card.DescLabel.Text ~= text then card:SetDesc(text) end
        end
        update(summary, status.Message)
        local waiting={}
        for scope in App.RecoveryState do
            local remaining=App:RetryRemaining(scope)
            if remaining>0 then table.insert(waiting,string.format("%s · %.1f 秒",scope,remaining)) end
        end
        table.sort(waiting)
        update(recoveryStatus,#waiting>0 and table.concat(waiting,"\n") or "当前没有等待恢复的任务。")
        update(inputStatus, status.Input)
        update(aimStatus, status.Aim)
        update(silentStatus, status.Silent)
        update(farmStatus, status.ATM)
        update(safeStatus,status.Safe)
        update(performance, status.Performance)
        update(movementStatus,status.Navigation)
        update(flightStatus,status.Flight)
        if App.GetMapWaypoint then
            local position,name=App:GetMapWaypoint()
            update(waypointStatus,position and string.format("%s · X %.0f / Y %.0f / Z %.0f",name,position.X,position.Y,position.Z) or name)
        end
        local prediction=App.PredictionStats
        if prediction then
            if not App.Config.AimPrediction then update(predictionStatus,"远距离预判已关闭。")
            elseif not prediction.LastAt or os.clock()-prediction.LastAt>1 then update(predictionStatus,"预判已就绪，等待持枪与有效目标。")
            else update(predictionStatus,string.format("%s · 飞行 %.3f 秒 · 提前 %.1f studs",prediction.Reason,prediction.Time,prediction.Lead)) end
        end
    end
    App.UIWindow = window
    App.UIRefresh = refresh
    Fluent.OnDestroy = function()
        if alive then App:Unload() end
    end
    App:OnCleanup(function()
        alive = false
        Fluent.OnDestroy = nil
        Fluent:Destroy()
        App.UIWindow = nil
        App.UIRefresh = nil
        App.UpdateUITransparency=nil
    end)
    task.spawn(function()
        while alive and not Fluent.Unloaded do
            if App:CanAttempt("菜单刷新") then
                local ok, reason = pcall(refresh)
                synchronizing=false
                if ok then App:Recovered("菜单刷新") else App:RecordFailure("菜单刷新",reason,1,8) end
            end
            task.wait(0.75)
        end
    end)
    window:SelectTab(1)
    return window
end

end)()
local makeVisuals = (function()
-- Cached, bounded-rate Drawing renderer. The application owns discovery and filtering.
return function(App)
    local RunService = game:GetService("RunService")
    local UserInputService = game:GetService("UserInputService")
    local Workspace = game:GetService("Workspace")
    local drawAPI = Drawing
    if not drawAPI or type(drawAPI.new) ~= "function" then
        App.Status.Message = "Drawing API unavailable; ESP is disabled."
        return
    end

    local playerRecords, lootRecords = {}, {}
    local drawingCount, visibleCount = 0, 0
    local stopped = false
    local nextPlayers, nextLootMetadata, nextSweep, nextStats = 0, 0, 0, 0
    local lootCandidates = {}
    local lootConfigStamp = {}
    local lootFrameCount, lootProjectionCount, lootTextWrites = 0, 0, 0
    local renderSum, renderSamples, renderPeak = 0, 0, 0
    local white = Color3.new(1, 1, 1)
    local black = Color3.fromRGB(12, 14, 22)
    local defaultPlayer = Color3.fromRGB(132, 176, 255)
    local defaultCash = Color3.fromRGB(96, 224, 164)
    local defaultSafe = Color3.fromRGB(255, 194, 104)
    local defaultATM = Color3.fromRGB(105, 211, 240)
    local visibleRed = Color3.fromRGB(255,72,85)
    local coveredGreen = Color3.fromRGB(69,220,140)
    local v2 = Vector2.new
    local v3 = Vector3.new
    local clamp = math.clamp
    local r15Segments = {
        {"Head", "UpperTorso"}, {"UpperTorso", "LowerTorso"},
        {"UpperTorso", "LeftUpperArm"}, {"LeftUpperArm", "LeftLowerArm"},
        {"LeftLowerArm", "LeftHand"}, {"UpperTorso", "RightUpperArm"},
        {"RightUpperArm", "RightLowerArm"}, {"RightLowerArm", "RightHand"},
        {"LowerTorso", "LeftUpperLeg"}, {"LeftUpperLeg", "LeftLowerLeg"},
        {"LeftLowerLeg", "LeftFoot"}, {"LowerTorso", "RightUpperLeg"},
        {"RightUpperLeg", "RightLowerLeg"}, {"RightLowerLeg", "RightFoot"},
    }
    local r6Segments = {
        {"Head", "Torso"}, {"Torso", "Left Arm"},
        {"Torso", "Right Arm"}, {"Torso", "Left Leg"},
        {"Torso", "Right Leg"},
    }
    local labels = {Cash = "现金", Safe = "保险箱", ATM = "ATM"}
    local textLayer = Instance.new("ScreenGui")
    textLayer.Name = "MzpESPLabels"
    textLayer.IgnoreGuiInset = true
    textLayer.ResetOnSpawn = false
    textLayer.DisplayOrder = 29
    textLayer.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    textLayer.Parent = (gethui and gethui()) or game:GetService("CoreGui")
    App:OnCleanup(function() textLayer:Destroy() end)

    local function makeNativeText()
        local object = Instance.new("TextLabel")
        object.Name = "ESPText"
        object.Size = UDim2.fromOffset(280, 24)
        object.AnchorPoint = Vector2.new(0.5, 0)
        object.BackgroundTransparency = 1
        object.BorderSizePixel = 0
        object.Font = Enum.Font.SourceSansSemibold
        object.TextSize = 15
        object.TextColor3 = white
        object.TextStrokeColor3 = black
        object.TextStrokeTransparency = 0.2
        object.TextXAlignment = Enum.TextXAlignment.Center
        object.TextYAlignment = Enum.TextYAlignment.Top
        object.RichText = false
        object.Text = ""
        object.Visible = false
        object.Active = false
        object.Parent = textLayer
        drawingCount += 1
        return {Object=object, Native=true, Values={Visible=false}}
    end

    local function make(kind, properties)
        local object = drawAPI.new(kind)
        local handle = {Object = object, Values = {Visible = false}}
        object.Visible = false
        object.Transparency = 1
        for key, value in pairs(properties or {}) do
            object[key] = value
            handle.Values[key] = value
        end
        drawingCount += 1
        return handle
    end

    local function put(handle, key, value)
        if handle and handle.Values[key] ~= value then
            if handle.Native then
                if key == "Position" then handle.Object.Position = UDim2.fromOffset(value.X,value.Y)
                elseif key == "Color" then handle.Object.TextColor3 = value
                else handle.Object[key] = value end
            else handle.Object[key] = value end
            handle.Values[key] = value
            if key == "Visible" then
                visibleCount += value and 1 or -1
            end
        end
    end

    local function remove(handle)
        if not handle then return end
        if handle.Values.Visible then visibleCount -= 1 end
        if handle.Native then handle.Object:Destroy() else handle.Object:Remove() end
        drawingCount -= 1
    end

    local function hideRecord(record)
        if record.Visible then
            for _, handle in pairs(record.Items) do put(handle, "Visible", false) end
            record.Visible = false
        end
    end

    local function removeRecord(record)
        for _, handle in pairs(record.Items) do remove(handle) end
        table.clear(record.Items)
    end

    local function item(record, key, kind, properties)
        local handle = record.Items[key]
        if not handle then
            handle = make(kind, properties)
            record.Items[key] = handle
        end
        return handle
    end

    local function textItem(record, key)
        if not record.Items[key] then record.Items[key] = makeNativeText() end
        return record.Items[key]
    end

    local function goodEntity(entity)
        return entity and not entity.Friendly and entity.Root and entity.Root.Parent
            and entity.Character and entity.Character.Parent
            and entity.Humanoid and entity.Humanoid.Parent and entity.Humanoid.Health > 0
    end

    local function goodLoot(entry, config)
        if not entry or not entry.Instance or not entry.Instance.Parent
            or not entry.Part or not entry.Part.Parent then return false end
        if config.HideEmpty and entry.Available == false then return false end
        local kind = entry.Kind
        return (kind == "Cash" and config.LootCash)
            or (kind == "Safe" and config.LootSafe)
            or (kind == "ATM" and config.LootATM)
            or (kind == "Valuable" and config.LootValuables)
    end

    local aimCircle = make("Circle", {Thickness = 1, Filled = false, Color = defaultPlayer})
    local silentCircle = make("Circle", {
        Thickness = 1, Filled = false, Color = Color3.fromRGB(203, 151, 255),
    })

    local function renderCircles(config)
        local aimCenter,aimRadius=App:GetAimGeometry("Aim")
        local silentCenter,silentRadius=App:GetAimGeometry("Silent")
        local aimVisible = config.AimEnabled and config.AimShowFOV == true
        local silentVisible = config.SilentEnabled and config.SilentShowFOV == true
        put(aimCircle, "Visible", aimVisible == true)
        put(silentCircle, "Visible", silentVisible == true)
        if aimVisible then
            put(aimCircle, "Position", aimCenter)
            put(aimCircle, "Radius", math.max(1,aimRadius))
        end
        if silentVisible then
            put(silentCircle, "Position", silentCenter)
            put(silentCircle, "Radius", math.max(1,silentRadius))
        end
    end

    local function skeleton(record, entity, camera, color)
        local parts = entity.Parts or {}
        local segments = parts.UpperTorso and r15Segments or r6Segments
        local projected = {}
        for index, pair in ipairs(segments) do
            local a, b = parts[pair[1]], parts[pair[2]]
            local key = "Bone" .. index
            if a and a.Parent and b and b.Parent then
                local ap = projected[pair[1]]
                local bp = projected[pair[2]]
                if not ap then
                    ap = camera:WorldToViewportPoint(a.Position)
                    projected[pair[1]] = ap
                end
                if not bp then
                    bp = camera:WorldToViewportPoint(b.Position)
                    projected[pair[2]] = bp
                end
                if ap.Z > 0.05 and bp.Z > 0.05 then
                    local line = item(record, key, "Line", {Thickness = 1})
                    put(line, "From", v2(ap.X, ap.Y))
                    put(line, "To", v2(bp.X, bp.Y))
                    local exposedA=App.PartIsVisible and App:PartIsVisible(entity,pair[1])
                    local exposedB=App.PartIsVisible and App:PartIsVisible(entity,pair[2])
                    local segmentColor=(exposedA==true or exposedB==true) and (App.Config.VisibleColor or visibleRed)
                        or (exposedA==false and exposedB==false) and (App.Config.OccludedColor or coveredGreen) or color
                    put(line, "Color", segmentColor)
                    put(line, "Visible", true)
                else
                    put(record.Items[key], "Visible", false)
                end
            else
                put(record.Items[key], "Visible", false)
            end
        end
        for index = #segments + 1, #r15Segments do
            put(record.Items["Bone" .. index], "Visible", false)
        end
    end

    local function renderPlayers(camera, config)
        local now=os.clock()
        local cameraPosition = camera.CFrame.Position
        local viewport = camera.ViewportSize
        local maxDistance = math.max(0, tonumber(config.PlayerDistance) or 1500)
        local maxDistance2 = maxDistance * maxDistance
        for key, entity in pairs(App.Entities) do
            local record = playerRecords[key]
            if config.PlayerESP and goodEntity(entity) then
                local root = entity.Root
                local offset = root.Position - cameraPosition
                if offset:Dot(offset) <= maxDistance2 then
                    local center = camera:WorldToViewportPoint(root.Position)
                    if center.Z > 0.1 then
                        local head = entity.Head
                        local topWorld = head and head.Parent and (head.Position + v3(0, head.Size.Y * 0.65, 0))
                            or root.Position + v3(0, 3.1, 0)
                        local bottomWorld = root.Position - v3(0,
                            math.max(2.8, entity.Humanoid.HipHeight + root.Size.Y * 0.5), 0)
                        local top = camera:WorldToViewportPoint(topWorld)
                        local bottom = camera:WorldToViewportPoint(bottomWorld)
                        if top.Z > 0.05 and bottom.Z > 0.05 then
                            local height = math.abs(bottom.Y - top.Y)
                            local width = height * 0.52
                            local x, y = center.X - width * 0.5, math.min(top.Y, bottom.Y)
                            if height >= 2 and x + width >= 0 and x <= viewport.X
                                and y + height >= 0 and y <= viewport.Y then
                                if not record then
                                    record = {Items = {}, Visible = false}
                                    playerRecords[key] = record
                                end
                                local color=entity.Occluded==true and (config.OccludedColor or coveredGreen) or (config.VisibleColor or visibleRed)
                                record.LastSeen=now
                                record.Visible = true
                                if config.Boxes then
                                    local outline = item(record, "BoxOutline", "Square", {
                                        Filled = false, Thickness = 3, Color = black,
                                    })
                                    local box = item(record, "Box", "Square", {Filled = false, Thickness = 1})
                                    local position, size = v2(x, y), v2(width, height)
                                    put(outline, "Position", position)
                                    put(outline, "Size", size)
                                    put(outline, "Visible", true)
                                    put(box, "Position", position)
                                    put(box, "Size", size)
                                    put(box, "Color", color)
                                    put(box, "Visible", true)
                                end
                                if config.Names then
                                    local name = textItem(record, "Name")
                                    put(name, "Text", tostring(entity.Name or (entity.Player and entity.Player.DisplayName) or "Player"))
                                    put(name, "Position", v2(center.X, y - 17))
                                    put(name, "Color", color)
                                    put(name, "Visible", true)
                                end
                                if config.HealthBars then
                                    local health = clamp(entity.Humanoid.Health / math.max(1, entity.Humanoid.MaxHealth), 0, 1)
                                    local background = item(record, "HealthBack", "Square", {Filled = true, Color = black})
                                    local bar = item(record, "Health", "Square", {Filled = true})
                                    put(background, "Position", v2(x - 7, y - 1))
                                    put(background, "Size", v2(4, height + 2))
                                    put(background, "Visible", true)
                                    put(bar, "Position", v2(x - 6, y + height * (1 - health)))
                                    put(bar, "Size", v2(2, math.max(1, height * health)))
                                    put(bar, "Color", Color3.fromRGB(244, 92, 99):Lerp(defaultCash, health))
                                    put(bar, "Visible", true)
                                end
                                if config.Identities then
                                    local identity = textItem(record, "Identity")
                                    put(identity, "Text", entity.Identity or "身份未知")
                                    put(identity, "Position", v2(center.X, y + height + 3))
                                    put(identity, "Color", color)
                                    put(identity, "Visible", true)
                                end
                                if config.HeldItems then
                                    local held = entity.Held
                                    local value = typeof(held) == "Instance" and held.Name or tostring(held or "空手")
                                    if value == "" then value = "空手" end
                                    local gear = textItem(record, "Held")
                                    put(gear, "Text", value)
                                    put(gear, "Position", v2(center.X, y + height + 3 + (config.Identities and 18 or 0)))
                                    put(gear, "Color", color)
                                    put(gear, "Visible", true)
                                end
                                if config.Skeleton then skeleton(record, entity, camera, color) end
                            elseif record then hideRecord(record) end
                        elseif record then hideRecord(record) end
                    elseif record then hideRecord(record) end
                elseif record then hideRecord(record) end
            elseif record then hideRecord(record) end
        end
    end

    local function refreshLootMetadata(camera, config, now)
        local cameraPosition = camera.CFrame.Position
        local maxDistance = math.max(0, tonumber(config.LootDistance) or 1200)
        local maxDistance2 = maxDistance * maxDistance
        local nearest = {}
        for key, entry in pairs(App.Loot) do
            local record = lootRecords[key]
            local eligible = false
            if goodLoot(entry, config) then
                local world = entry.Kind == "ATM" and entry.Gizmo and entry.Gizmo.position or entry.Part.Position
                local offset = world - cameraPosition
                local distance2 = offset:Dot(offset)
                if distance2 <= maxDistance2 then
                    if not record then
                        record = {Items = {}, Visible = false, NextText = 0, NativeText = true}
                        lootRecords[key] = record
                    end
                    record.Entry = entry
                    record.World = world
                    record.Distance2 = distance2
                    record.Moving = entry.Kind == "Cash" or entry.Kind == "Valuable" or not entry.Part.Anchored
                    table.insert(nearest, record)
                    eligible = true
                    local kind = entry.Kind
                    local color = kind == "Valuable" and (entry.Color or white)
                        or kind == "Cash" and (config.CashColor or defaultCash)
                        or kind == "Safe" and (config.SafeColor or defaultSafe)
                        or (config.ATMColor or defaultATM)
                    if typeof(color) ~= "Color3" then color = defaultATM end
                    record.Color = color
                    local empty = entry.Available == false
                    if now >= record.NextText or record.Empty ~= empty then
                        record.Empty = empty
                        record.NextText = now + 0.25
                        local label=entry.Label or labels[kind] or kind
                        if kind=="Cash" and type(entry.Amount)=="number" then label..=string.format(" $%.0f",entry.Amount) end
                        if kind=="Valuable" then
                            label..=" ["..tostring(entry.RarityLabel or "普通").."]"
                            if type(entry.SellValue)=="number" then label..=string.format(" $%.0f",entry.SellValue) end
                        end
                        record.Text = string.format("%s · %d st%s", label,
                            math.floor(math.sqrt(distance2) + 0.5), empty and " · 已空" or "")
                    end
                end
            end
            if not eligible and record then hideRecord(record) end
        end
        -- Cap projection cost by distance, rather than unstable table iteration order.
        if #nearest > 300 then
            table.sort(nearest, function(a,b) return a.Distance2 < b.Distance2 end)
            for index = #nearest, 301, -1 do hideRecord(nearest[index]); nearest[index] = nil end
        end
        lootCandidates = nearest
        lootConfigStamp = {
            config.LootCash, config.LootSafe, config.LootATM, config.HideEmpty,
            config.LootDistance, config.CashColor, config.SafeColor, config.ATMColor,
            config.LootValuables,
        }
    end

    local function lootConfigChanged(config)
        return lootConfigStamp[1] ~= config.LootCash or lootConfigStamp[2] ~= config.LootSafe
            or lootConfigStamp[3] ~= config.LootATM or lootConfigStamp[4] ~= config.HideEmpty
            or lootConfigStamp[5] ~= config.LootDistance or lootConfigStamp[6] ~= config.CashColor
            or lootConfigStamp[7] ~= config.SafeColor or lootConfigStamp[8] ~= config.ATMColor
            or lootConfigStamp[9] ~= config.LootValuables
    end

    local function renderLoot(camera, config)
        lootFrameCount += 1
        for _,record in ipairs(lootCandidates) do
            local entry = record.Entry
            if goodLoot(entry, config) then
                -- Static ATM/safe positions are cached; dropped cash may animate or move.
                local world = record.Moving and entry.Part.Position or record.World
                local point, onScreen = camera:WorldToViewportPoint(world)
                lootProjectionCount += 1
                if onScreen and point.Z > 0.1 then
                    local label = textItem(record, "Label")
                    if label.Values.Text ~= record.Text then lootTextWrites += 1 end
                    put(label, "Text", record.Text)
                    put(label, "Color", record.Color)
                    put(label, "Position", v2(point.X, point.Y))
                    put(label, "Visible", true)
                    record.Visible = true
                else hideRecord(record) end
            else hideRecord(record) end
        end
    end

    local function immediateHides(config)
        for key, record in pairs(playerRecords) do
            if record.Visible then
                local entity = App.Entities[key]
                if not config.PlayerESP or not goodEntity(entity) then
                    hideRecord(record)
                else
                    if not config.Boxes then
                        put(record.Items.Box, "Visible", false)
                        put(record.Items.BoxOutline, "Visible", false)
                    end
                    if not config.Names then put(record.Items.Name, "Visible", false) end
                    if not config.Identities then put(record.Items.Identity, "Visible", false) end
                    if not config.HealthBars then
                        put(record.Items.Health, "Visible", false)
                        put(record.Items.HealthBack, "Visible", false)
                    end
                    if not config.HeldItems then put(record.Items.Held, "Visible", false) end
                    if not config.Skeleton then
                        for index = 1, #r15Segments do
                            put(record.Items["Bone" .. index], "Visible", false)
                        end
                    end
                end
            end
        end
    end

    App:OnCleanup(function()
        stopped = true
        for _, record in pairs(playerRecords) do removeRecord(record) end
        for _, record in pairs(lootRecords) do removeRecord(record) end
        table.clear(playerRecords)
        table.clear(lootRecords)
        table.clear(lootCandidates)
        remove(aimCircle)
        remove(silentCircle)
    end)

    local function frame()
        if stopped or not App.Alive then return end
        local started = os.clock()
        local config = App.Config
        local camera = Workspace.CurrentCamera
        immediateHides(config)
        renderCircles(config)
        if not camera then
            for _, record in pairs(playerRecords) do hideRecord(record) end
            for _, record in pairs(lootRecords) do hideRecord(record) end
            return
        end
        if started >= nextPlayers then
            nextPlayers = started + 1 / clamp(tonumber(config.ESPHz) or 45, 10, 120)
            renderPlayers(camera, config)
        end
        if started >= nextLootMetadata or lootConfigChanged(config) then
            nextLootMetadata = started + 0.15
            refreshLootMetadata(camera, config, started)
        end
        renderLoot(camera, config)
        if started >= nextSweep then
            nextSweep = started + 1
            for key, record in pairs(playerRecords) do
                if not App.Entities[key] or (not record.Visible and started-(record.LastSeen or started)>15) then removeRecord(record); playerRecords[key] = nil end
            end
            for key, record in pairs(lootRecords) do
                if not App.Loot[key] then removeRecord(record); lootRecords[key] = nil end
            end
        end
        local elapsed = (os.clock() - started) * 1000
        renderSum += elapsed
        renderSamples += 1
        renderPeak = math.max(renderPeak, elapsed)
        if started >= nextStats then
            nextStats = started + 1
            App.Status.Performance = string.format("ESP %.2f ms avg / %.2f ms peak · %d / %d draws",
                renderSum / math.max(1, renderSamples), renderPeak, visibleCount, drawingCount)
            App.RenderStats = {AverageMs=renderSum/math.max(1,renderSamples),PeakMs=renderPeak,
                Drawings=drawingCount,Visible=visibleCount,LootCandidates=#lootCandidates,
                LootFrames=lootFrameCount,LootProjections=lootProjectionCount,LootTextWrites=lootTextWrites}
            renderSum, renderSamples, renderPeak = 0, 0, 0
            lootFrameCount, lootProjectionCount, lootTextWrites = 0, 0, 0
        end
    end
    App.VisualFrame = frame
    local renderBinding = "LaobaWantedVisuals"
    App:OnCleanup(function() RunService:UnbindFromRenderStep(renderBinding) end)
    RunService:BindToRenderStep(renderBinding, Enum.RenderPriority.Last.Value + 2, function()
        if App.RenderPaused or not App:CanAttempt("ESP 绘制") then return end
        local ok, err = pcall(frame)
        if not ok then
            local message = tostring(err)
            App:RecordFailure("ESP 绘制",message)
            for _, record in pairs(playerRecords) do hideRecord(record) end
            for _, record in pairs(lootRecords) do hideRecord(record) end
        else App:Recovered("ESP 绘制") end
    end)
end

end)()
local makeNativeLoot = (function()
-- Text-only loot ESP for mobile executors without Drawing.
return function(App)
    if Drawing and type(Drawing.new)=="function" then return end
    local RunService=game:GetService("RunService")
    local cameraService=game:GetService("Workspace")
    local layer=Instance.new("ScreenGui")
    layer.Name="MzpNativeLootLabels"
    layer.IgnoreGuiInset=true
    layer.ResetOnSpawn=false
    layer.DisplayOrder=29
    local parent=game:GetService("CoreGui")
    if type(gethui)=="function" then
        local ok,result=pcall(gethui)
        if ok and typeof(result)=="Instance" then parent=result end
    end
    local mounted=pcall(function() layer.Parent=parent end)
    if not mounted then
        layer:Destroy()
        App.Status.Message="手机端物资标记无法挂载界面。"
        return
    end
    local records={}
    local nextUpdate=0
    local names={Cash="现金",Safe="保险箱",ATM="ATM"}
    local function enabled(entry,config)
        if not entry or not entry.Instance or not entry.Instance.Parent
            or not entry.Part or not entry.Part.Parent then return false end
        if config.HideEmpty and entry.Available==false then return false end
        return entry.Kind=="Valuable" and config.LootValuables
            or entry.Kind=="Cash" and config.LootCash
            or entry.Kind=="Safe" and config.LootSafe
            or entry.Kind=="ATM" and config.LootATM
    end
    local function getLabel(key)
        local label=records[key]
        if label then return label end
        label=Instance.new("TextLabel")
        label.Name="MzpLootText"
        label.Size=UDim2.fromOffset(310,24)
        label.AnchorPoint=Vector2.new(0.5,0)
        label.BackgroundTransparency=1
        label.BorderSizePixel=0
        label.Font=Enum.Font.SourceSansSemibold
        label.TextSize=15
        label.TextColor3=Color3.new(1,1,1)
        label.TextStrokeColor3=Color3.fromRGB(12,14,22)
        label.TextStrokeTransparency=0.2
        label.TextXAlignment=Enum.TextXAlignment.Center
        label.TextYAlignment=Enum.TextYAlignment.Top
        label.Visible=false
        label.Parent=layer
        records[key]=label
        return label
    end
    local function render()
        if not App.Alive or os.clock()<nextUpdate then return end
        nextUpdate=os.clock()+1/15
        local camera=cameraService.CurrentCamera
        local config=App.Config
        local maximum=math.max(0,tonumber(config.LootDistance) or 1500)
        for key,entry in pairs(App.Loot) do
            local label=records[key]
            if camera and enabled(entry,config) then
                local world=entry.Kind=="ATM" and entry.Gizmo and entry.Gizmo.position or entry.Part.Position
                if typeof(world)=="Vector3" then
                    local distance=(world-camera.CFrame.Position).Magnitude
                    if distance<=maximum then
                        local point,onScreen=camera:WorldToViewportPoint(world)
                        if onScreen and point.Z>0.1 then
                            label=getLabel(key)
                            local title=entry.Label or names[entry.Kind] or entry.Kind
                            if entry.Kind=="Valuable" then
                                title..=" ["..tostring(entry.RarityLabel or "普通").."]"
                                if type(entry.SellValue)=="number" then
                                    title..=string.format(" $%.0f",entry.SellValue)
                                end
                            elseif entry.Kind=="Cash" and type(entry.Amount)=="number" then
                                title..=string.format(" $%.0f",entry.Amount)
                            end
                            label.Text=string.format("%s · %d st%s",title,math.floor(distance+0.5),
                                entry.Available==false and " · 已空" or "")
                            local color=entry.Kind=="Valuable" and entry.Color
                                or entry.Kind=="Cash" and config.CashColor
                                or entry.Kind=="Safe" and config.SafeColor or config.ATMColor
                            label.TextColor3=typeof(color)=="Color3" and color or Color3.new(1,1,1)
                            label.Position=UDim2.fromOffset(point.X,point.Y)
                            label.Visible=true
                        elseif label then label.Visible=false end
                    elseif label then label.Visible=false end
                elseif label then label.Visible=false end
            elseif label then label.Visible=false end
        end
        for key,label in pairs(records) do
            if not App.Loot[key] then label:Destroy();records[key]=nil end
        end
    end
    local connection
    connection=RunService.RenderStepped:Connect(function()
        local ok,err=pcall(render)
        if not ok then
            connection:Disconnect()
            App:Error("手机物资绘制",err)
        end
    end)
    App:OnCleanup(function()
        connection:Disconnect()
        layer:Destroy()
        table.clear(records)
    end)
    App.Status.Message="已启用手机兼容物资文字透视；人物绘制需要 Drawing。"
end

end)()
local makeAim = (function()
-- Wanted-specific aiming. Only the two ClientGuns entry points are wrapped.
return function(App)
    local Players=game:GetService("Players")
    local UIS=game:GetService("UserInputService")
    local RS=game:GetService("RunService")
    local LP=Players.LocalPlayer
    local rng=Random.new()
    local latched=false
    local currentTarget=nil
    local silentTarget=nil
    local pending={}
    local gunModule=App.Game.ClientTools.ToolModules.ClientGuns
    local originalMake=assert(gunModule.MakeGunProjectiles,"MakeGunProjectiles missing")
    local originalSend=assert(gunModule.SendProjectileBuffer,"SendProjectileBuffer missing")
    local stats=App.SilentStats or {Shots=0,Redirects=0,Sent=0,Errors=0,TargetHealthDrops=0}
    stats.ByPart=stats.ByPart or {Head=0,Torso=0,Feet=0}
    App.SilentStats=stats
    local params=RaycastParams.new()
    params.FilterType=Enum.RaycastFilterType.Exclude
    params.IgnoreWater=true
    params.RespectCanCollide=true
    local nextAcquire=0
    local watched={}
    local diagnostics={Triggered=false,Target=nil,Reason="等待激活",Controller="未运行",Updates=0}
    App.AimDiagnostics=diagnostics
    local function inputMatches(input)
        local key=App.Config.AimKey
        return input.UserInputType.Name==key or input.KeyCode.Name==key
    end
    App:Connect(UIS.InputBegan,function(input,processed)
        if not processed and not UIS:GetFocusedTextBox() and inputMatches(input) then latched=not latched end
    end)
    App:Connect(UIS.WindowFocusReleased,function() latched=false end)
    local function active()
        if not App.Config.AimEnabled then diagnostics.Reason="平滑自瞄未开启";return false end
        if not App:AutomationRoot() then diagnostics.Reason="等待可用角色";return false end
        if UIS:GetFocusedTextBox() then diagnostics.Reason="正在输入文字";return false end
        if App.IsMobileDevice then return App.MobileAimActive and App.MobileAimActive() or false end
        if App.Config.AimMode=="Toggle" then return latched end
        local key=App.Config.AimKey
        if key=="MouseButton1" then return UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) end
        if key=="MouseButton2" then return UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton2) end
        local code=Enum.KeyCode[key]
        return code and UIS:IsKeyDown(code)
    end
    local function refreshParams()
        local ignores={}
        if LP.Character then table.insert(ignores,LP.Character) end
        local camera=workspace.CurrentCamera
        if camera then table.insert(ignores,camera) end
        local cp=App:LocalObject()
        local tool=cp and cp:GetEquippedTool()
        if tool and tool.model then table.insert(ignores,tool.model) end
        local ownVehicle=App.Game.State:Get("vehicleModel")
        if typeof(ownVehicle)=="Instance" then table.insert(ignores,ownVehicle) end
        params.FilterDescendantsInstances=ignores
    end
    local function partOf(entity,partName)
        local parts=entity.Parts or {}
        if partName=="Feet" then
            return parts.LeftFoot or parts.RightFoot or parts["Left Leg"] or parts["Right Leg"]
        end
        return partName=="Head" and entity.Head
            or parts and (parts.UpperTorso or parts.Torso or parts.LowerTorso)
            or entity.Root
    end
    local function visible(origin,point,character)
        local delta=point-origin
        if delta.Magnitude<0.05 then return true end
        local hit=App:RaycastCover(origin,delta,params)
        return hit==nil or hit.Instance:IsDescendantOf(character)
    end
    local function candidate(entity,prefix,origin,partName)
        if not entity or entity.Friendly or entity.Player==LP or not entity.Character
            or not entity.Character.Parent or not entity.Humanoid or entity.Humanoid.Health<=0 then return end
        if App:ShouldSkipAimTarget(entity) then return end
        if not App.Config.AimVehicleTargets and entity.Humanoid.SeatPart then return end
        local part=partOf(entity,partName or App.Config[prefix.."Part"])
        local camera=workspace.CurrentCamera
        if not camera or not part or not part.Parent then return end
        local point=part.Position
        local distance=(point-camera.CFrame.Position).Magnitude
        if distance>App.Config[prefix.."Distance"] then return end
        local projected,onScreen=camera:WorldToViewportPoint(point)
        if not onScreen or projected.Z<=0 then return end
        local cursor,radius=App:GetAimGeometry(prefix)
        local pixels=(Vector2.new(projected.X,projected.Y)-cursor).Magnitude
        if pixels>radius then return end
        if not visible(camera.CFrame.Position,point,entity.Character) then return end
        if origin and not visible(origin,point,entity.Character) then return end
        return point,pixels,part
    end
    local function selectTarget(prefix,origin,existing,partName)
        refreshParams()
        if existing then
            local point,_,part=candidate(existing,prefix,origin,partName)
            if point then return existing,point,part end
        end
        local best,bestPoint,bestPart,bestPixels=nil,nil,nil,math.huge
        -- Projection before raycasts keeps candidate work bounded by the FOV.
        for _,entity in App.Entities do
            local point,pixels,part=candidate(entity,prefix,origin,partName)
            if point and pixels<bestPixels then best,bestPoint,bestPart,bestPixels=entity,point,part,pixels end
        end
        return best,bestPoint,bestPart
    end
    App.SelectTarget=function(self,prefix,origin) return selectTarget(prefix,origin) end
    local function steer(point,dt)
        local camera=workspace.CurrentCamera
        if not camera or (point-camera.CFrame.Position).Magnitude<0.05 then return false end
        local alpha=1-math.exp(-(32/math.max(1,App.Config.AimSmooth))*math.clamp(dt,0,0.1))
        local desired=(point-camera.CFrame.Position).Unit
        local cp=App:LocalObject()
        local tool=cp and cp:GetEquippedTool()
        if tool and tool.loaded and tool.GetComponent and tool:GetComponent("Shooter") and not App.Game.State:Get("vehicleModel") then
            local x=LP:GetAttribute("xAngle")
            local y=LP:GetAttribute("yAngle")
            if type(x)=="number" and type(y)=="number" then
                local yaw=math.deg(math.atan2(-desired.X,-desired.Z))%360
                local pitch=math.deg(math.asin(math.clamp(desired.Y,-1,1)))
                if App.Config.AimPrediction then
                    pitch+=App.GetAimPitchCorrection(tool.aim,cp:GetPlayerProperty("aiming"),LP:GetAttribute("FPS"))
                end
                pitch=math.clamp(pitch,-80,80)
                local delta=(yaw-x+180)%360-180
                x=(x+delta*alpha)%360;y=math.clamp(y+(pitch-y)*alpha,-80,80)
                LP:SetAttribute("xAngle",x)
                LP:SetAttribute("yAngle",y)
                LP:SetAttribute("gamepadPan",Vector2.new(math.rad(x),math.rad(y)))
                diagnostics.Controller="游戏原生角度"
                diagnostics.Updates+=1
                return true
            else
                diagnostics.Controller="相机转向"
            end
        else diagnostics.Controller="相机转向" end
        -- The game's free camera owns CFrame too; native mouse input avoids a second camera writer.
        if not App.IsMobileDevice and mousemoverel and isrbxactive and isrbxactive() then
            local pixel=camera:WorldToViewportPoint(point)
            local center=App:GetAimGeometry("Aim")
            local offset=Vector2.new(pixel.X,pixel.Y)-center
            local move=offset*alpha*0.12
            mousemoverel(math.clamp(move.X,-12,12),math.clamp(move.Y,-12,12))
            diagnostics.Controller="原生鼠标输入"
        else diagnostics.Controller="等待可用相机控制";return false end
        diagnostics.Updates+=1
        return true
    end
    App.SteerAim=steer
    local function weightedPart(selection,weight,roll)
        local parts={}
        for _,name in {"Head","Torso","Feet"} do if selection[name] then table.insert(parts,name) end end
        if #parts==0 then return "Head" end
        if #parts==1 then return parts[1] end
        return roll<weight and parts[1] or parts[2]
    end
    App.ResolveSilentPart=weightedPart
    local function resolveSilentProbability(selection,probability,roll)
        local first,second
        for _,name in {"Head","Torso","Feet"} do
            if selection[name] then
                if first then second=name;break else first=name end
            end
        end
        if not first then return nil end
        if second then return roll<probability and first or second end
        return roll<probability and first or nil
    end
    App.ResolveSilentProbability=resolveSilentProbability
    local predict=assert(App.PredictAimPoint,"Prediction module missing")
    local function makeDecision(frame,muzzle)
        local region=resolveSilentProbability(App.Config.SilentParts,App:GetSilentProbability(),rng:NextNumber(0,100))
        if not region then return frame end
        local entity,point=selectTarget("Silent",muzzle.Position,silentTarget,region)
        silentTarget=entity
        if not entity then return frame end
        point=predict(entity,point,frame.Position,params)
        if (point-frame.Position).Magnitude<0.05 then return frame end
        return CFrame.lookAt(frame.Position,point),entity,region
    end
    local wrappedMake,wrappedSend
    wrappedMake=function(player,toolId,frame,muzzle,shotIndex,count,spread,...)
        if not App.Alive or player~=LP then
            return originalMake(player,toolId,frame,muzzle,shotIndex,count,spread,...)
        end
        stats.Shots+=1
        if App.InputState then App.InputState.LastShot=os.clock() end
        local redirected=frame
        local target=nil
        if App.Config.SilentEnabled and App:CanAttempt("静默判定")
            and typeof(frame)=="CFrame" and typeof(muzzle)=="CFrame" then
            local ok,a,b,region=pcall(makeDecision,frame,muzzle)
            if ok then
                App:Recovered("静默判定")
                redirected,target=a,b
                if target and region then stats.ByPart[region]=(stats.ByPart[region] or 0)+1 end
            else
                stats.Errors+=1
                App:RecordFailure("静默判定",a,0.5,8)
            end
        end
        local key=tostring(shotIndex)
        pending[key]={Frame=redirected,Original=frame,At=os.clock(),Count=count,Spread=spread,Target=target}
        if target then
            stats.Redirects+=1
            local humanoid=target.Humanoid
            if humanoid then watched[target.Player]={Entity=target,Health=humanoid.Health,Until=os.clock()+1.5} end
        end
        return originalMake(player,toolId,redirected,muzzle,shotIndex,count,spread,...)
    end
    wrappedSend=function(frame,shotIndex,count,spread,...)
        if App.Alive then
            local key=tostring(shotIndex)
            local decision=pending[key]
            pending[key]=nil
            if decision and os.clock()-decision.At<0.25 and decision.Count==count and decision.Spread==spread
                and decision.Original==frame then
                frame=decision.Frame
                if decision.Target then stats.Sent+=1 end
            end
        end
        -- Always calls the original serializer, preserving seeds/count/spread and its 22-byte format.
        return originalSend(frame,shotIndex,count,spread,...)
    end
    App:Override(gunModule,"MakeGunProjectiles",wrappedMake)
    App:Override(gunModule,"SendProjectileBuffer",wrappedSend)
    App:OnCleanup(function()
        RS:UnbindFromRenderStep("LaobaWantedAim")
        table.clear(pending)
        table.clear(watched)
    end)
    local nextStatus=0
    local function frame(dt)
        if not App.Alive then return end
        local now=os.clock()
        local triggered=active()==true
        diagnostics.Triggered=triggered
        if triggered then
            if now>=nextAcquire then
                nextAcquire=now+0.05
                currentTarget=selectTarget("Aim",nil,currentTarget)
            end
            if currentTarget then
                refreshParams()
                local point=candidate(currentTarget,"Aim",nil)
                local camera=workspace.CurrentCamera
                if point and camera then
                    point=predict(currentTarget,point,camera.CFrame.Position,params)
                    steer(point,dt)
                    diagnostics.Target=currentTarget.Name
                    diagnostics.Reason="正在跟踪"
                else currentTarget=nil end
            end
            if not currentTarget then diagnostics.Target=nil;diagnostics.Reason="圈内没有满足阵营与遮挡条件的目标" end
        else
            currentTarget=nil;diagnostics.Target=nil
            if App.Config.AimEnabled then diagnostics.Reason=App.IsMobileDevice and App.InputState.Reason or "等待桌面激活键" end
        end
        if now>=nextStatus then
            nextStatus=now+0.5
            if App.UpdateInputStatus then App.UpdateInputStatus() end
            App.Status.Aim=diagnostics.Reason.." · "..diagnostics.Controller
            for key,decision in pending do if now-decision.At>0.5 then pending[key]=nil end end
            for player,watch in watched do
                local humanoid=watch.Entity.Humanoid
                if humanoid and humanoid.Health<watch.Health then
                    stats.TargetHealthDrops+=1
                    watched[player]=nil
                elseif now>watch.Until then watched[player]=nil end
            end
            App.Status.Silent=string.format("接口已适配 · 射击 %d / 干预 %d / 同步发送 %d / 错误 %d\n目标血量下降样本 %d；不代表已证实本人的命中或通过服务端检测。",
                stats.Shots,stats.Redirects,stats.Sent,stats.Errors,stats.TargetHealthDrops)
        end
    end
    App.AimFrame=frame
    RS:BindToRenderStep("LaobaWantedAim",Enum.RenderPriority.Last.Value+1,function(dt)
        if not App:CanAttempt("自瞄更新") then return end
        local ok,err=pcall(frame,dt)
        if ok then App:Recovered("自瞄更新")
        else
            currentTarget=nil;silentTarget=nil
            diagnostics.Target=nil;diagnostics.Reason="更新异常，等待恢复"
            App:RecordFailure("自瞄更新",err)
        end
    end)
end

end)()
local makeMobile = (function()
-- A touch/mouse launcher outside Window.Root stays visible when the menu is minimized.
return function(App,Fluent)
    local UIS=game:GetService("UserInputService")
    local GuiService=game:GetService("GuiService")
    local camera=workspace.CurrentCamera
    local window=App.UIWindow
    local button=Instance.new("TextButton")
    button.Name="LaobaFloatingToggle"
    button.Size=UDim2.fromOffset(48,48)
    button.Position=UDim2.new(0,18,0.42,0)
    button.Text="Z"
    button.TextSize=24
    button.Font=Enum.Font.GothamBold
    button.TextColor3=Color3.fromRGB(235,240,255)
    button.BackgroundColor3=Color3.fromRGB(27,34,56)
    button.BackgroundTransparency=0.08
    button.BorderSizePixel=0
    button.AutoButtonColor=false
    button.Active=true
    button.ZIndex=80
    button.Parent=Fluent.GUI
    local corner=Instance.new("UICorner")
    corner.CornerRadius=UDim.new(0,16)
    corner.Parent=button
    local stroke=Instance.new("UIStroke")
    stroke.Name="MzpColorBorder"
    stroke.ApplyStrokeMode=Enum.ApplyStrokeMode.Border
    stroke.Color=Color3.new(1,1,1)
    stroke.Thickness=2
    stroke.Transparency=0
    stroke.Parent=button
    local rainbow=Instance.new("UIGradient")
    rainbow.Name="MzpRainbowBorder"
    rainbow.Color=ColorSequence.new({
        ColorSequenceKeypoint.new(0,Color3.fromRGB(255,99,132)),
        ColorSequenceKeypoint.new(0.2,Color3.fromRGB(255,201,91)),
        ColorSequenceKeypoint.new(0.4,Color3.fromRGB(93,231,175)),
        ColorSequenceKeypoint.new(0.6,Color3.fromRGB(88,195,255)),
        ColorSequenceKeypoint.new(0.8,Color3.fromRGB(153,125,255)),
        ColorSequenceKeypoint.new(1,Color3.fromRGB(255,113,208)),
    })
    rainbow.Rotation=35
    rainbow.Parent=stroke
    -- Use physical control sizes; never shrink a desktop window for touch.
    local navigation=Instance.new("TextButton")
    navigation.Name="MzpNavigationButton"
    navigation.Size=UDim2.fromOffset(44,44)
    navigation.Position=UDim2.fromOffset(10,48)
    navigation.Text="分类"
    navigation.TextSize=14
    navigation.Font=Enum.Font.SourceSansSemibold
    navigation.TextColor3=Color3.fromRGB(218,248,255)
    navigation.BackgroundColor3=Color3.fromRGB(27,67,89)
    navigation.BorderSizePixel=0
    navigation.ZIndex=15
    navigation.Parent=window.Root
    local navCorner=Instance.new("UICorner")
    navCorner.CornerRadius=UDim.new(0,8)
    navCorner.Parent=navigation

    function App.ComputeMobileLayout(viewport,topLeft,bottomRight,touch)
        local available=Vector2.new(math.max(1,viewport.X-topLeft.X-bottomRight.X),math.max(1,viewport.Y-topLeft.Y-bottomRight.Y))
        local margin=available.X<320 and 6 or 10
        local width=math.min(touch and 920 or 760,math.max(1,available.X-margin*2))
        local height=math.min(touch and 720 or 570,math.max(1,available.Y-margin*2))
        local compact=width<600
        return {Size=Vector2.new(width,height),Offset=(available-Vector2.new(width,height))/2,
            Available=available,Compact=compact,TabWidth=compact and 0 or (touch and 142 or 148),Touch=touch,Scale=1}
    end
    local activeInput,startInput,startPosition
    local moved=false
    local suppressUntil=0
    local lastArea,lastOrigin
    local function screen()
        camera=workspace.CurrentCamera
        local size=camera and camera.ViewportSize or Vector2.new(1280,720)
        local topLeft,bottomRight=GuiService:GetGuiInset()
        local origin=Fluent.GUI.IgnoreGuiInset and topLeft or Vector2.zero
        return size,topLeft,bottomRight,origin
    end
    local function clampButton(position,area,origin)
        return Vector2.new(math.clamp(position.X,origin.X+6,math.max(origin.X+6,origin.X+area.X-54)),
            math.clamp(position.Y,origin.Y+6,math.max(origin.Y+6,origin.Y+area.Y-54)))
    end
    local function fit()
        if not App.Alive or Fluent.Unloaded then return end
        activeInput=nil
        local size,topLeft,bottomRight,origin=screen()
        local touch=UIS.TouchEnabled or App.IsMobileDevice or size.X<600 or size.Y<430
        local effectiveBottom=bottomRight
        if touch and UIS.OnScreenKeyboardVisible then
            effectiveBottom=Vector2.new(bottomRight.X,math.max(bottomRight.Y,size.Y-UIS.OnScreenKeyboardPosition.Y))
        end
        local layout=App.ComputeMobileLayout(size,topLeft,effectiveBottom,touch)
        Fluent.TouchLayout=touch
        window:SetViewportLayout(layout.Size,origin+layout.Offset,layout.TabWidth,layout.Compact,touch)
        navigation.Visible=layout.Compact
        for _,option in Fluent.Options do if option.Reflow then option:Reflow() end end
        for _,tab in window.TabHolder:GetChildren() do
            if tab:IsA("GuiButton") then tab.Size=UDim2.new(1,0,0,touch and 46 or 34) end
        end
        local title=window.TitleBar
        title.Frame.Size=UDim2.new(1,0,0,touch and 48 or 42)
        title.MinButton.Frame.Size=UDim2.fromOffset(touch and 44 or 34,touch and 44 or 34)
        title.CloseButton.Frame.Size=UDim2.fromOffset(touch and 44 or 34,touch and 44 or 34)
        local accent=window.Root:FindFirstChild("MzpHeaderAccent")
        if accent then accent.Position=UDim2.fromOffset(15,touch and 47 or 39) end
        title.MinButton.Frame.Position=UDim2.new(1,touch and -52 or -80,0,4)
        for _,child in title.Frame:GetChildren() do
            if child:IsA("Frame") and child:FindFirstChildOfClass("UIListLayout") then
                child.ClipsDescendants=true
                child.Size=UDim2.new(1,touch and -116 or -140,1,0)
                for _,label in child:GetChildren() do
                    if label:IsA("TextLabel") then label.Visible=label.Text=="Mzp中心" or not touch end
                end
            end
        end
        local area=layout.Available
        local p=Vector2.new(button.Position.X.Scale*area.X+button.Position.X.Offset,
            button.Position.Y.Scale*area.Y+button.Position.Y.Offset)
        if lastArea then
            p=origin+Vector2.new((p.X-lastOrigin.X)/math.max(1,lastArea.X-48)*math.max(1,area.X-48),
                (p.Y-lastOrigin.Y)/math.max(1,lastArea.Y-48)*math.max(1,area.Y-48))
        end
        p=clampButton(p,area,origin)
        button.Position=UDim2.fromOffset(p.X,p.Y)
        lastArea=area;lastOrigin=origin
        App.MobileLayout=layout
        local focused=UIS:GetFocusedTextBox()
        if focused and focused:IsDescendantOf(window.Root) then
            task.defer(function()
                if not App.Alive or not focused.Parent then return end
                local scroll=focused:FindFirstAncestorWhichIsA("ScrollingFrame")
                if scroll then
                    local bottom=focused.AbsolutePosition.Y+focused.AbsoluteSize.Y+8
                    local edge=scroll.AbsolutePosition.Y+scroll.AbsoluteWindowSize.Y
                    local maxY=math.max(0,scroll.AbsoluteCanvasSize.Y-scroll.AbsoluteWindowSize.Y)
                    if bottom>edge then scroll.CanvasPosition=Vector2.new(0,math.clamp(scroll.CanvasPosition.Y+bottom-edge,0,maxY)) end
                end
            end)
        end
    end
    local queued=false
    local function queueFit()
        if queued then return end
        queued=true
        task.defer(function() queued=false;fit() end)
    end
    App:Connect(navigation.Activated,function()
        window:ClosePopups()
        window:SetNavigationVisible(not window.NavigationOpen)
    end)
    App:Connect(button.InputBegan,function(input)
        if activeInput or (input.UserInputType~=Enum.UserInputType.Touch and input.UserInputType~=Enum.UserInputType.MouseButton1) then return end
        activeInput=input;startInput=input.Position
        startPosition=Vector2.new(button.Position.X.Offset,button.Position.Y.Offset)
        moved=false
    end)
    App:Connect(UIS.InputChanged,function(input)
        if not activeInput then return end
        if input~=activeInput and not (activeInput.UserInputType==Enum.UserInputType.MouseButton1 and input.UserInputType==Enum.UserInputType.MouseMovement) then return end
        local delta=input.Position-startInput
        if Vector2.new(delta.X,delta.Y).Magnitude>8 then moved=true end
        if moved then
            suppressUntil=os.clock()+0.25
            local p=clampButton(startPosition+Vector2.new(delta.X,delta.Y),lastArea,lastOrigin)
            button.Position=UDim2.fromOffset(p.X,p.Y)
        end
    end)
    App:Connect(UIS.InputEnded,function(input)
        if input==activeInput or (activeInput and activeInput.UserInputType==Enum.UserInputType.MouseButton1 and input.UserInputType==Enum.UserInputType.MouseButton1) then
            if moved then suppressUntil=os.clock()+0.25 end
            activeInput=nil
        end
    end)
    App:Connect(UIS.WindowFocusReleased,function() activeInput=nil end)
    App:Connect(button.Activated,function()
        if not App.Alive or os.clock()<suppressUntil then return end
        window:Minimize()
        button.BackgroundColor3=window.Minimized and Color3.fromRGB(27,34,56) or Color3.fromRGB(59,65,110)
    end)
    local viewportConnection
    local function bindViewport()
        if viewportConnection then viewportConnection:Disconnect();viewportConnection=nil end
        camera=workspace.CurrentCamera
        if camera then viewportConnection=camera:GetPropertyChangedSignal("ViewportSize"):Connect(queueFit) end
    end
    bindViewport()
    App:Connect(workspace:GetPropertyChangedSignal("CurrentCamera"),function() bindViewport();queueFit() end)
    App:Connect(UIS:GetPropertyChangedSignal("OnScreenKeyboardVisible"),queueFit)
    App:Connect(UIS:GetPropertyChangedSignal("OnScreenKeyboardPosition"),queueFit)
    App:Connect(UIS.TextBoxFocused,queueFit)
    App:Connect(UIS.TextBoxFocusReleased,queueFit)
    App.FloatingButton=button
    App.MobileFit=fit
    App:OnCleanup(function()
        if viewportConnection then viewportConnection:Disconnect();viewportConnection=nil end
        activeInput=nil
        button:Destroy();navigation:Destroy()
        App.FloatingButton=nil;App.MobileFit=nil;App.MobileLayout=nil
    end)
    fit()
end

end)()
local makeInputs = (function()
-- Device routing and raw touch gestures on Wanted's own weapon buttons.
return function(App)
    local UIS=game:GetService("UserInputService")
    local LP=game:GetService("Players").LocalPlayer
    local native=App.Game.InputButtonsScreen
    local handler=App.Game.InputHandler
    local heldADS,heldFire,bound={},{},{}
    local state={Device="Desktop",LastShot=0,ADSBound=0,FireBound=0,ADSHeld=false,Firing=false,TouchBegins=0,Reason="等待输入"}
    App.InputState=state
    local function resolveDevice(touch,keyboard,mouse,gameType,lastType)
        if gameType=="Touch" or lastType=="Touch" then return "Touch" end
        if touch and not keyboard and not mouse then return "Touch" end
        if gameType=="Gamepad" then return "Gamepad" end
        return "Desktop"
    end
    local function resolveTrigger(mode,adsHeld,firing)
        if mode=="开火触发" then return firing==true end
        return adsHeld==true
    end
    App.ResolveInputDevice=resolveDevice
    App.ResolveMobileTrigger=resolveTrigger
    local function clearHolds()
        table.clear(heldADS);table.clear(heldFire)
        state.ADSHeld=false;state.Firing=false
    end
    local function updateDevice()
        local kind=handler.GetInputType()
        local device=resolveDevice(UIS.TouchEnabled,UIS.KeyboardEnabled,UIS.MouseEnabled,kind,UIS:GetLastInputType().Name)
        if state.Device~=device then clearHolds() end
        state.Device=device
        App.IsMobileDevice=device=="Touch"
    end
    local function unbind()
        for _,connections in bound do for _,c in connections do c:Disconnect() end end
        table.clear(bound)
        state.ADSBound=0;state.FireBound=0
        clearHolds()
    end
    local function bindButtons()
        unbind()
        for _,object in native.buttons or {} do
            local action=object.actionName
            if action=="Secondary" or action=="Primary" then
                local frame=object.frame
                local button=frame and frame:FindFirstChild("Button",true)
                if button and button:IsA("GuiButton") then
                    local holds=action=="Secondary" and heldADS or heldFire
                    bound[button]={
                        button.InputBegan:Connect(function(input)
                            if App.Alive and input.UserInputType==Enum.UserInputType.Touch and object.isVisible then
                                updateDevice()
                                state.Device="Touch";App.IsMobileDevice=true
                                holds[input]=os.clock()
                                state.TouchBegins+=1
                            end
                        end),
                        button:GetPropertyChangedSignal("Visible"):Connect(function()
                            if not button.Visible then table.clear(holds) end
                        end),
                    }
                    if action=="Secondary" then state.ADSBound+=1 else state.FireBound+=1 end
                end
            end
        end
    end
    App:Connect(UIS.InputEnded,function(input) heldADS[input]=nil;heldFire[input]=nil end)
    -- Recover touches delivered to a native button's child instead of its Button event.
    App:Connect(UIS.InputBegan,function(input)
        if input.UserInputType~=Enum.UserInputType.Touch then return end
        updateDevice();state.Device="Touch";App.IsMobileDevice=true
        local p=input.Position
        for _,object in native.buttons or {} do
            if object.isVisible and (object.actionName=="Secondary" or object.actionName=="Primary") then
                local button=object.frame and object.frame:FindFirstChild("Button",true)
                if button and button:IsA("GuiObject") and button.Visible and button.Parent then
                    local at,size=button.AbsolutePosition,button.AbsoluteSize
                    if p.X>=at.X and p.X<=at.X+size.X and p.Y>=at.Y and p.Y<=at.Y+size.Y then
                        local holds=object.actionName=="Secondary" and heldADS or heldFire
                        if not holds[input] then holds[input]=os.clock();state.TouchBegins+=1 end
                    end
                end
            end
        end
    end)
    App:Connect(UIS.WindowFocusReleased,clearHolds)
    App:Connect(UIS.LastInputTypeChanged,updateDevice)
    App:Connect(LP:GetAttributeChangedSignal("inputType"),updateDevice)
    App:Connect(LP.CharacterAdded,function() state.LastShot=0;clearHolds() end)
    if handler.OnDeviceChanged then App:Connect(handler.OnDeviceChanged,updateDevice) end
    if native.ProfileChanged then App:Connect(native.ProfileChanged,bindButtons) end
    App:OnCleanup(unbind)
    App.GetAimCursor=function()
        if App.GetAimGeometry then return (App:GetAimGeometry("Aim")) end
        local camera=workspace.CurrentCamera
        return camera and camera.ViewportSize/2 or Vector2.zero
    end
    App.MobileAimActive=function()
        local cp=App:LocalObject()
        local tool=cp and cp:GetEquippedTool()
        local shooter=tool and tool.GetComponent and tool:GetComponent("Shooter")
        local character=LP.Character
        local humanoid=character and character:FindFirstChildOfClass("Humanoid")
        if not tool or not tool.loaded or not shooter or not humanoid or humanoid.Health<=0 or LP:GetAttribute("gunsDisabled") then
            state.Reason="等待可用枪械";return false
        end
        local now=os.clock()
        local ads=false
        for input,started in heldADS do
            if input.UserInputState==Enum.UserInputState.End or input.UserInputState==Enum.UserInputState.Cancel then heldADS[input]=nil
            elseif now-started>=0.12 then ads=true end
        end
        local firing=tool.shooting==true or shooter.autoShoot==true
            or now-math.max(state.LastShot,shooter.lastShot or 0)<0.16
        if cp:GetPlayerProperty("reloading") then firing=false end
        state.ADSHeld=ads;state.Firing=firing
        state.Reason=App.Config.MobileAimMode=="开火触发" and (firing and "开火触发" or "等待开火") or (ads and "开镜长按触发" or "等待长按开镜键")
        return resolveTrigger(App.Config.MobileAimMode,ads,firing)
    end
    App.UpdateInputStatus=function()
        local label=state.Device=="Touch" and "移动端" or state.Device=="Gamepad" and "手柄" or "桌面端"
        App.Status.Input=label.." · "..(state.Device=="Touch" and App.Config.MobileAimMode or "使用桌面激活键")
            ..string.format("\n原生开镜 / 开火按钮绑定：%d / %d",state.ADSBound,state.FireBound)
    end
    updateDevice();bindButtons();App.UpdateInputStatus()
    task.spawn(function()
        while App.Alive do
            local count=0
            for _,object in native.buttons or {} do
                if object.actionName=="Secondary" or object.actionName=="Primary" then count+=1 end
            end
            if count~=state.ADSBound+state.FireBound then bindButtons() end
            task.wait(0.3)
        end
    end)
end

end)()
local makeVisibility = (function()
-- Round-robin, multi-point body visibility; never scan the world on a render callback.
return function(App)
    local RunService=game:GetService("RunService")
    local LP=game:GetService("Players").LocalPlayer
    local params=RaycastParams.new()
    params.FilterType=Enum.RaycastFilterType.Exclude
    params.RespectCanCollide=true
    params.IgnoreWater=true
    local bodyNames={"Head","UpperTorso","LowerTorso","LeftUpperArm","RightUpperArm",
        "LeftLowerArm","RightLowerArm","LeftHand","RightHand","LeftUpperLeg","RightUpperLeg",
        "LeftLowerLeg","RightLowerLeg","LeftFoot","RightFoot","Torso","Left Arm","Right Arm","Left Leg","Right Leg"}
    local queue,index,nextRefresh={},1,0
    local stats={Checks=0,Frames=0,AverageMs=0,PeakMs=0,Queued=0}
    local totalMs,samples,nextStats=0,0,0
    App.VisibilityStats=stats
    local function refresh(now,camera)
        table.clear(queue)
        local ignores={camera}
        if LP.Character then table.insert(ignores,LP.Character) end
        for _,entity in App.Entities do if entity.Character then table.insert(ignores,entity.Character) end end
        params.FilterDescendantsInstances=ignores
        if not App.Config.PlayerESP then return end
        for _,entity in App.Entities do
            local root=entity.Root
            if not entity.Friendly and root and root.Parent and entity.Humanoid and entity.Humanoid.Health>0 then
                local point,onScreen=camera:WorldToViewportPoint(root.Position)
                if onScreen and point.Z>0 and (root.Position-camera.CFrame.Position).Magnitude<=App.Config.PlayerDistance then
                    local cache=entity.Visibility
                    if not cache or cache.Character~=entity.Character then
                        cache={Character=entity.Character,Parts={},Cycle=0,PartIndex=1,SampleIndex=1,Any=false,NextCycle=0}
                        entity.Visibility=cache
                    end
                    local parts={}
                    for _,name in bodyNames do
                        local part=entity.Parts[name]
                        if part and part.Parent then table.insert(parts,part) end
                    end
                    cache.Body=parts
                    if cache.PartIndex>#parts then cache.PartIndex=1;cache.SampleIndex=1 end
                    table.insert(queue,entity)
                end
            end
        end
        if index>#queue then index=1 end
        stats.Queued=#queue
    end
    local function samplePoint(part,sample,camera)
        local half=part.Size*0.42
        local cf=part.CFrame
        if sample==2 then return part.Position+cf.RightVector*half.X end
        if sample==3 then return part.Position-cf.RightVector*half.X end
        if sample==4 then return part.Position+cf.UpVector*half.Y end
        if sample==5 then return part.Position-cf.UpVector*half.Y end
        -- The center catches narrow gaps; edge samples catch a hand/foot peeking out.
        return part.Position
    end
    local function stepEntity(entity,camera,now,budget)
        local cache=entity.Visibility
        if not cache or not cache.Body or #cache.Body==0 or now<cache.NextCycle then return 0 end
        local part=cache.Body[cache.PartIndex]
        if not part or not part.Parent then cache.PartIndex=1;cache.SampleIndex=1;return 0 end
        local record=cache.Parts[part.Name]
        if not record or record.Instance~=part then
            record={Instance=part,Visible=false,At=0}
            cache.Parts[part.Name]=record
        end
        local point=samplePoint(part,cache.SampleIndex,camera)
        local hit,used,complete=App:RaycastCover(camera.CFrame.Position,point-camera.CFrame.Position,params,budget)
        stats.Checks+=used
        if not complete and budget<7 then return used end
        local exposed=hit==nil
        cache.PartExposed=cache.PartExposed or exposed
        if exposed then
            record.Visible=true;record.At=now;cache.Any=true;cache.Visible=true
            entity.Occluded=false
        end
        cache.SampleIndex+=1
        if exposed or cache.SampleIndex>5 then
            record.Visible=cache.PartExposed==true
            record.At=now
            cache.PartIndex+=1;cache.SampleIndex=1;cache.PartExposed=false
            if cache.PartIndex>#cache.Body then
                cache.Visible=cache.Any
                entity.Occluded=not cache.Any
                cache.Any=false;cache.PartIndex=1;cache.Cycle+=1;cache.At=now
                cache.NextCycle=now+0.04
            end
        end
        return used
    end
    App.PartIsVisible=function(self,entity,name)
        local cache=entity.Visibility
        local record=cache and cache.Parts[name]
        if record and os.clock()-record.At<2 then return record.Visible end
        return nil
    end
    local function frame()
        if not App.Alive or App.RenderPaused then return end
        if not App.Config.PlayerESP then
            if #queue>0 then table.clear(queue) end
            stats.Queued=0
            return
        end
        local started=os.clock()
        local camera=workspace.CurrentCamera
        if not camera then return end
        if started>=nextRefresh then nextRefresh=started+0.25;refresh(started,camera) end
        local attempts,rays=0,0
        while #queue>0 and rays<12 and attempts<math.max(12,#queue*2) and os.clock()-started<0.0004 do
            if index>#queue then index=1 end
            local entity=queue[index];index+=1;attempts+=1
            rays+=stepEntity(entity,camera,started,12-rays)
        end
        local ms=(os.clock()-started)*1000
        totalMs+=ms;samples+=1;stats.Frames+=1;stats.PeakMs=math.max(stats.PeakMs,ms)
        if started>=nextStats then
            nextStats=started+1;stats.AverageMs=totalMs/math.max(1,samples);totalMs=0;samples=0
        end
    end
    local binding="MzpPartVisibility"
    RunService:BindToRenderStep(binding,Enum.RenderPriority.Last.Value,function()
        if not App:CanAttempt("遮挡更新") then return end
        local ok,err=pcall(frame)
        if ok then App:Recovered("遮挡更新") else App:RecordFailure("遮挡更新",err) end
    end)
    App:OnCleanup(function() RunService:UnbindFromRenderStep(binding);table.clear(queue) end)
end

end)()
local makeTravel = (function()
-- Frame-paced movement with bounded catch-up and gradual recovery after rollback.
return function(App)
    local LP=game:GetService("Players").LocalPlayer
    local RunService=game:GetService("RunService")
    local SPEED=16
    local MAX_STEP=0.8
    App.MovementSpeed=SPEED
    local stats={Busy=false,Segments=0,Rollbacks=0,Confirmed=0,Speed=0,Remaining=0,ServerVerified=false,Factor=1}
    App.MovementStats=stats
    function App.ComputeTravelStep(distance,speed,dt,limit)
        for _,n in {distance,speed,dt,limit} do
            if type(n)~="number" or n~=n or math.abs(n)==math.huge then return 0 end
        end
        return math.max(0,math.min(distance,limit,speed*math.clamp(dt,0,0.05)))
    end
    local function travel(destination,predicate,statusKey)
        local character=LP.Character
        local root=character and character.PrimaryPart
        local humanoid=character and character:FindFirstChildOfClass("Humanoid")
        if not root or not humanoid or humanoid.Health<=0 or humanoid.SeatPart then return false,"角色尚未就绪或仍在座位中" end
        local goal=destination.Position
        local initial=(goal-root.Position).Magnitude
        local startingServerPosition=LP:GetAttribute("position")
        local expires=os.clock()+math.max(30,initial/math.max(4,humanoid.WalkSpeed)*2+20)
        local function running()
            return App:AutomationRoot(character)~=nil and humanoid.Health>0 and not humanoid.SeatPart and (not predicate or predicate())
        end
        if initial>150 then task.spawn(function()
            if running() then pcall(function() LP:RequestStreamAroundAsync(goal,1.5) end) end
        end) end
        if not running() then return false,"移动已取消" end
        local cast=RaycastParams.new()
        cast.FilterType=Enum.RaycastFilterType.Exclude
        cast.FilterDescendantsInstances={character}
        cast.RespectCanCollide=true
        cast.CollisionGroup=root.CollisionGroup
        local lastFrame=os.clock()
        local expected=root.Position
        local nextStatus=0
        while running() and os.clock()<expires do
            RunService.Heartbeat:Wait()
            if not running() then return false,"移动已取消" end
            local now=os.clock()
            local dt=now-lastFrame
            lastFrame=now
            root=character.PrimaryPart
            if not root then return false,"角色根部件不可用" end
            local errorDistance=(root.Position-expected).Magnitude
            if errorDistance>3 then
                stats.Rollbacks+=1
                App:RecordFailure("移动恢复","传送位置回滚，已停止",300,300)
                return false,"位置回滚，已停止本次移动"
            end
            local speed=SPEED
            local stepLimit=MAX_STEP
            local delta=goal-root.Position
            stats.Remaining=delta.Magnitude
            stats.Speed=speed
            if delta.Magnitude<0.5 then break end
            local distance=App.ComputeTravelStep(delta.Magnitude,speed,dt,stepLimit)
            local target=root.Position+delta.Unit*distance
            local displacement=target-root.Position
            if displacement.Magnitude>0 then
                local hit=workspace:Blockcast(root.CFrame,root.Size*0.8,displacement,cast)
                if hit then return false,"直线路径遇到障碍，已停止" end
            end
            root.AssemblyLinearVelocity=Vector3.zero
            root.AssemblyAngularVelocity=Vector3.zero
            root.CFrame=CFrame.new(target)*destination.Rotation
            expected=target
            stats.Segments+=1
            if now>=nextStatus then
                nextStatus=now+0.25
                App.Status[statusKey]=string.format("连续移动 · 剩余 %.0f studs · 速度 %.1f",stats.Remaining,speed)
            end
        end
        if not running() then return false,"移动已取消" end
        if os.clock()>=expires then return false,"分段移动超时" end
        root=character.PrimaryPart
        if not root then return false,"角色根部件不可用" end
        local finalDelta=goal-root.Position
        if finalDelta.Magnitude>0 then
            local hit=workspace:Blockcast(root.CFrame,root.Size*0.8,finalDelta,cast)
            if hit then return false,"落点路径受阻，已停止" end
        end
        root.CFrame=destination
        local confirmationStart=os.clock()
        local stableUntil=confirmationStart+2
        local confirmedSince=nil
        local initialServerPosition=startingServerPosition
        local fresh=initial<0.5
        local accepted=false
        while running() and os.clock()<stableUntil do
            if not root.Parent or character.PrimaryPart~=root then return false,"角色根部件已变化" end
            if (root.Position-goal).Magnitude>6 then
                stats.Rollbacks+=1;App:RecordFailure("移动恢复","最终落点被回滚",300,300)
                return false,"最终落点被回滚"
            end
            local serverPosition=LP:GetAttribute("position")
            if serverPosition~=initialServerPosition then fresh=true end
            if fresh and typeof(serverPosition)=="Vector3" and (serverPosition-goal).Magnitude<6 then
                confirmedSince=confirmedSince or os.clock()
                if os.clock()-confirmedSince>=0.35 then accepted=true;break end
            else confirmedSince=nil end
            if not App:Wait(0.05,running) then return false,"移动已取消" end
        end
        if not running() then return false,"移动已取消" end
        local finalServerPosition=LP:GetAttribute("position")
        accepted=accepted and typeof(finalServerPosition)=="Vector3" and (finalServerPosition-goal).Magnitude<6
        if not root.Parent or (root.Position-goal).Magnitude>6 then return false,"最终位置未保持稳定" end
        stats.ServerVerified=accepted
        if not accepted then
            App:RecordFailure("移动恢复","未收到服务器落点确认",300,300)
            return false,"未收到服务器落点确认"
        end
        App:Recovered("移动恢复")
        stats.Confirmed+=1;stats.Remaining=0
        stats.ConfirmationSeconds=os.clock()-confirmationStart
        return true,"服务器位置已确认"
    end
    function App:TravelTo(destination,predicate,statusKey)
        if typeof(destination)~="CFrame" then return false,"目标必须为 CFrame" end
        if self.StopFlight then self:StopFlight("已切换到传送") end
        if stats.Busy then return false,"已有移动任务" end
        local cooldown=self:RetryRemaining("移动恢复")
        if cooldown>0 then return false,string.format("等待移动恢复 · %.1f 秒",cooldown) end
        if not self:AutomationRoot() then return false,"等待可移动角色" end
        local p=destination.Position
        if p.X~=p.X or p.Y~=p.Y or p.Z~=p.Z or p.Magnitude==math.huge then return false,"目标坐标无效" end
        stats.Busy=true;stats.ServerVerified=false;stats.LastError=nil
        stats.ConfirmationSeconds=nil
        local started=os.clock()
        local result={pcall(travel,destination,predicate,statusKey or "ATM")}
        App:EndTravelCollision()
        stats.Busy=false
        stats.LastDuration=os.clock()-started
        if not result[1] then stats.LastError=tostring(result[2]);return false,stats.LastError end
        if not result[2] then stats.LastError=result[3] end
        return result[2],result[3]
    end
    App:OnCleanup(function() App:EndTravelCollision();stats.Busy=false end)
end

end)()
local makeFlight = (function()
-- Fixed-speed, collision-respecting flight with touch controls.
return function(App)
    local Players=game:GetService("Players")
    local RunService=game:GetService("RunService")
    local Input=game:GetService("UserInputService")
    local Actions=game:GetService("ContextActionService")
    local GuiService=game:GetService("GuiService")
    local LP=Players.LocalPlayer
    local SPEED=assert(App.MovementSpeed,"Movement speed was not initialized")
    local active
    local focused=true
    local held={}
    local names={Forward="MzpFlyForward",Backward="MzpFlyBackward",Left="MzpFlyLeft",
        Right="MzpFlyRight",Up="MzpFlyUp",Down="MzpFlyDown"}
    local controls={
        {"Forward","前",UDim2.new(0,90,1,-210),Enum.KeyCode.W,Enum.KeyCode.Up},
        {"Backward","后",UDim2.new(0,90,1,-125),Enum.KeyCode.S,Enum.KeyCode.Down},
        {"Left","左",UDim2.new(0,20,1,-165),Enum.KeyCode.A,Enum.KeyCode.Left},
        {"Right","右",UDim2.new(0,160,1,-165),Enum.KeyCode.D,Enum.KeyCode.Right},
        {"Up","升",UDim2.new(1,-165,1,-205),Enum.KeyCode.Space,Enum.KeyCode.E},
        {"Down","降",UDim2.new(1,-165,1,-125),Enum.KeyCode.LeftControl,Enum.KeyCode.Q},
    }
    local stats={Active=false,Speed=0,Distance=0,Rollbacks=0}
    App.FlightStats=stats
    App.Status.Flight="飞行未开启。"

    function App.FlightDirection(forward,right,horizontal,vertical)
        local direction=right*horizontal.X+forward*(-horizontal.Z)+Vector3.yAxis*vertical
        return direction.Magnitude>1 and direction.Unit or direction
    end

    local function inputPaused()
        return not focused or Input:GetFocusedTextBox()~=nil or GuiService.MenuIsOpen
    end
    local function bindControls()
        for _,entry in ipairs(controls) do
            local key,name=entry[1],names[entry[1]]
            Actions:BindActionAtPriority(name,function(_,state)
                if state==Enum.UserInputState.Begin then held[key]=not inputPaused()
                elseif state==Enum.UserInputState.End or state==Enum.UserInputState.Cancel then held[key]=nil end
                return inputPaused() and Enum.ContextActionResult.Pass or Enum.ContextActionResult.Sink
            end,true,3000,entry[4],entry[5])
            Actions:SetTitle(name,entry[2])
            Actions:SetPosition(name,entry[3])
        end
    end
    local function unbindControls()
        for _,name in pairs(names) do Actions:UnbindAction(name) end
        table.clear(held)
    end
    local function directionFor(state)
        if inputPaused() then table.clear(held);return Vector3.zero end
        local camera=workspace.CurrentCamera
        if not camera then return Vector3.zero end
        local forward=Vector3.new(camera.CFrame.LookVector.X,0,camera.CFrame.LookVector.Z)
        if forward.Magnitude<0.01 then
            forward=Vector3.new(state.Root.CFrame.LookVector.X,0,state.Root.CFrame.LookVector.Z)
        end
        if forward.Magnitude<0.01 then return Vector3.zero end
        forward=forward.Unit
        local right=Vector3.new(camera.CFrame.RightVector.X,0,camera.CFrame.RightVector.Z)
        right=right.Magnitude>0.01 and right.Unit or Vector3.new(-forward.Z,0,forward.X)
        local x=(held.Right and 1 or 0)-(held.Left and 1 or 0)
        local z=(held.Forward and 1 or 0)-(held.Backward and 1 or 0)
        local y=(held.Up and 1 or 0)-(held.Down and 1 or 0)
        if x==0 and z==0 and Input.TouchEnabled then
            local move=state.Humanoid.MoveDirection
            if move.Magnitude>0.1 then
                x=move:Dot(right)
                z=move:Dot(forward)
            end
        end
        local direction=right*x+forward*z+Vector3.yAxis*y
        return direction.Magnitude>1 and direction.Unit or direction
    end
    function App:GetFlightDirection()
        return active and directionFor(active) or Vector3.zero
    end

    function App:StopFlight(reason)
        self.Config.FlightEnabled=false
        local old=active
        active=nil
        stats.Active=false;stats.Speed=0
        unbindControls()
        if old then
            if old.Connection then old.Connection:Disconnect() end
            if old.Velocity then old.Velocity:Destroy() end
            if old.Attachment then old.Attachment:Destroy() end
            if old.Root.Parent then old.Root.AssemblyLinearVelocity=Vector3.zero end
            if old.Humanoid.Parent then
                old.Humanoid.AutoRotate=old.AutoRotate
                old.Humanoid.PlatformStand=old.PlatformStand
                if old.Humanoid.Health>0 and not old.PlatformStand then
                    old.Humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
                end
            end
        end
        self.Status.Flight=reason or "飞行已关闭。"
        return true
    end

    function App:SetFlightEnabled(enabled)
        if not enabled then return self:StopFlight() end
        if active then self.Config.FlightEnabled=true;return true end
        if not self.Alive then return false end
        if self.MovementStats.Busy or self.NavigationBusy or self:RetryRemaining("移动恢复")>0 then
            self.Status.Flight="移动任务或恢复冷却尚未结束。";return false
        end
        local root,_,character=self:AutomationRoot()
        local humanoid=character and character:FindFirstChildOfClass("Humanoid")
        if not root or not humanoid or humanoid.SeatPart then
            self.Status.Flight="等待存活角色离开座位。";return false
        end
        self:Set("ATMFarmEnabled",false)
        if self.CancelSafeSequence then self:CancelSafeSequence() end
        local state={Root=root,Character=character,Humanoid=humanoid,AutoRotate=humanoid.AutoRotate,
            PlatformStand=humanoid.PlatformStand,LastPosition=root.Position,LastAt=os.clock(),NextStatus=0}
        active=state
        local ok,err=xpcall(function()
            state.Attachment=Instance.new("Attachment")
            state.Attachment.Name="MzpFlightAttachment"
            state.Attachment.Parent=root
            state.Velocity=Instance.new("LinearVelocity")
            state.Velocity.Name="MzpFlightVelocity"
            state.Velocity.Attachment0=state.Attachment
            state.Velocity.RelativeTo=Enum.ActuatorRelativeTo.World
            state.Velocity.VelocityConstraintMode=Enum.VelocityConstraintMode.Vector
            state.Velocity.VectorVelocity=Vector3.zero
            state.Velocity.ForceLimitsEnabled=false
            state.Velocity.Parent=root
            humanoid.AutoRotate=false
            humanoid.PlatformStand=true
            bindControls()
            stats.Active=true;stats.Distance=0;stats.Rollbacks=0;self.Config.FlightEnabled=true
            state.Connection=RunService.Heartbeat:Connect(function()
                local success,message=pcall(function()
                    if active~=state then return end
                    if not App.Alive or not App.Config.FlightEnabled or LP.Character~=character
                        or character.PrimaryPart~=root or humanoid.Health<=0 or humanoid.SeatPart then
                        App:StopFlight("角色状态改变，飞行已停止。");return
                    end
                    if App.MovementStats.Busy then App:StopFlight("已切换到传送。");return end
                    local now=os.clock()
                    local elapsed=math.clamp(now-state.LastAt,0,0.25)
                    local displacement=(root.Position-state.LastPosition).Magnitude
                    if displacement>SPEED*elapsed+4 then
                        stats.Rollbacks+=1
                        App:RecordFailure("移动恢复","飞行位置回滚，已停止",300,300)
                        App:StopFlight("飞行位置回滚，已停止并进入冷却。");return
                    end
                    stats.Distance+=displacement
                    state.LastPosition=root.Position;state.LastAt=now
                    local direction=directionFor(state)
                    state.Velocity.VectorVelocity=direction*SPEED
                    stats.Speed=direction.Magnitude*SPEED
                    if now>=state.NextStatus then
                        state.NextStatus=now+0.25
                        App.Status.Flight=string.format("飞行中 · 固定 %d studs/s · 触屏方向键 / 升降",SPEED)
                    end
                end)
                if not success then
                    App:StopFlight("飞行异常，角色控制已恢复。")
                    App:Error("飞行",message)
                end
            end)
        end,debug.traceback)
        if not ok then self:StopFlight("飞行初始化失败。");self:Error("飞行",err);return false end
        self.Status.Flight="飞行已开启 · 固定 16 studs/s"
        return true
    end
    App:Connect(Input.WindowFocusReleased,function() focused=false;table.clear(held) end)
    App:Connect(Input.WindowFocused,function() focused=true end)
    App:Connect(LP.CharacterRemoving,function() App:StopFlight("角色已移除，飞行关闭。") end)
    App:OnCleanup(function() App:StopFlight("脚本已卸载。") end)
end

end)()
local makePrediction = (function()
-- Calibrate against the game's native projectile equation; solve only the selected target.
return function(App)
    local util=App.Game.ProjectileUtil
    local function finite(n) return type(n)=="number" and n==n and math.abs(n)<math.huge end
    local function vector(v)
        return typeof(v)=="Vector3" and finite(v.X) and finite(v.Y) and finite(v.Z)
    end
    local stats={Reason="等待持枪目标",Time=0,Lead=0,Solves=0,Rejected=0}
    App.PredictionStats=stats
    local function build(data,modifier,ratio)
        if not data or data.projectileType~="Bullet" or not data.projectile then return nil end
        local p=data.projectile
        local speed=p.muzzleVelocity
        modifier=modifier or 1;ratio=ratio or 1
        if not finite(speed) or speed<=0 or not finite(modifier) or modifier<=0 or not finite(ratio) or ratio<=0 then return nil end
        -- Bullet.new applies the bullet-time ratio twice to currentVelocity.
        speed=App.Game.UnitUtil.StudsFromMeters(speed*modifier*ratio)*ratio
        if not finite(speed) or speed<1 then return nil end
        local life=data.projectileLife or 3
        if not finite(life) or life<=0 then return nil end
        local trajectory={drag=p.dragCoefficient,weightFactor=p.weightFactor}
        local along=Vector3.new(speed,0,0)
        local positive=util.SimulateProjectile(trajectory,1,Vector3.zero,along)
        local negative=util.SimulateProjectile(trajectory,1,Vector3.zero,-along)
        if not vector(positive) or not vector(negative) then return nil end
        local acceleration=(positive+negative)*0.5
        local curve=(positive-negative).X*0.5-speed
        local profile={Speed=speed,Curve=curve,Acceleration=acceleration,Life=math.min(life,2),Trajectory=trajectory}
        local sample=util.SimulateProjectile(trajectory,0.37,Vector3.zero,Vector3.new(0,0,speed))
        local expected=Vector3.new(0,0,speed*0.37+curve*0.37^2)+acceleration*0.37^2
        if not vector(sample) or (sample-expected).Magnitude>0.1 then return nil end
        return profile
    end
    App.BuildAimBallistics=build
    local function solve(relative,velocity,profile)
        if not profile or not vector(relative) or not vector(velocity) or relative.Magnitude<0.05
            or velocity.Magnitude>350 then return nil end
        local limit=profile.Life
        local speed,curve,acceleration=profile.Speed,profile.Curve,profile.Acceleration
        if not finite(limit) or limit<=0 or not finite(speed) or speed<=0 or not finite(curve) or not vector(acceleration) then return nil end
        local low,high=0,nil
        -- Locate the first reachable interval, then refine it without unbounded iteration.
        for i=1,24 do
            local t=limit*i/24
            local travel=speed*t+curve*t*t
            if travel>0 and travel>=(relative+velocity*t-acceleration*t*t).Magnitude then high=t;break end
            low=t
        end
        if not high then return nil end
        for _=1,18 do
            local t=(low+high)*0.5
            if speed*t+curve*t*t>=(relative+velocity*t-acceleration*t*t).Magnitude then high=t else low=t end
        end
        local offset=relative+velocity*high-acceleration*high*high
        if not vector(offset) or offset.Magnitude<0.05 then return nil end
        return offset,high
    end
    App.ResolveAimIntercept=solve
    function App.GetAimPitchCorrection(aim,aiming,firstPerson)
        if type(aim)~="table" then return 0 end
        local offset=aiming and firstPerson and aim.adsOffset or aim.hipOffset
        local zeroing=aim.zeroing
        if not finite(offset) or not finite(zeroing) or zeroing<=0 then return 0 end
        return math.deg(math.tan(offset/App.Game.UnitUtil.StudsFromMeters(zeroing)))
    end
    local cachedTool,cachedName,cachedMuzzle,cachedRatio,cachedProfile
    local nextRefresh=0
    function App:GetAimBallistics()
        local cp=self:LocalObject()
        local tool=cp and cp:GetEquippedTool()
        local replica=cp and cp:GetEquippedReplica()
        local state=replica and replica.toolState
        local name=state and state.name or tool and tool.name
        local attachments=state and state.attachments or tool and tool.attachments
        local muzzle=attachments and attachments.Muzzle
        local rawRatio=workspace:GetAttribute("bulletTime")
        local ratio=type(rawRatio)=="number" and rawRatio/100 or 1
        local now=os.clock()
        if tool==cachedTool and name==cachedName and muzzle==cachedMuzzle and ratio==cachedRatio and now<nextRefresh then return cachedProfile end
        cachedTool=tool;cachedName=name;cachedMuzzle=muzzle;cachedRatio=ratio
        cachedProfile=nil;nextRefresh=now+0.25
        if not name then return nil end
        local data=self.Game.Objects.GetData(name)
        local mod=muzzle and self.Game.Objects.GetData(muzzle)
        local ok,result=pcall(build,data,mod and mod.velocityMod or 1,ratio)
        if ok then cachedProfile=result else stats.Reason="弹道参数不可用" end
        stats.Weapon=name
        return cachedProfile
    end
    local motion=setmetatable({},{__mode="k"})
    local function velocityOf(entity,now)
        local root=entity.Root
        local seat=entity.Humanoid.SeatPart
        local raw=seat and seat.AssemblyLinearVelocity or root.AssemblyLinearVelocity
        if not vector(raw) or raw.Magnitude>350 then motion[entity]=nil;return nil end
        if raw.Magnitude<0.5 and entity.MotionAt and now-entity.MotionAt<0.3 and vector(entity.EstimatedVelocity)
            and entity.EstimatedVelocity.Magnitude>1 and entity.EstimatedVelocity.Magnitude<250 then raw=entity.EstimatedVelocity end
        local last=motion[entity]
        local position=root.Position
        if not last or last.Root~=root or last.Seat~=seat or now-last.At>0.4 then
            motion[entity]={Root=root,Seat=seat,At=now,Position=position,Velocity=raw}
            return raw
        end
        local dt=now-last.At
        if (position-last.Position).Magnitude>math.max(25,350*dt) then motion[entity]=nil;return nil end
        if dt<0.001 then return last.Velocity end
        if raw.Magnitude<0.5 or raw:Dot(last.Velocity)<0 then last.Velocity=raw
        else last.Velocity=last.Velocity:Lerp(raw,1-math.exp(-dt/0.06)) end
        last.At=now;last.Position=position
        return last.Velocity
    end
    App.GetPredictionVelocity=velocityOf
    function App.PredictAimPoint(entity,point,origin,params)
        stats.LastAt=os.clock()
        stats.Time=0;stats.Lead=0
        if not App.Config.AimPrediction then stats.Reason="预判已关闭";return point end
        if not entity.Root or not entity.Root.Parent or not entity.Humanoid then stats.Reason="等待有效目标";return point end
        local profile=App:GetAimBallistics()
        if not profile then stats.Reason="等待支持的枪械";return point end
        local velocity=velocityOf(entity,os.clock())
        if not velocity then stats.Reason="忽略位置或速度跳变";return point end
        local offset,time=solve(point-origin,velocity,profile)
        stats.Solves+=1
        if not offset then stats.Rejected+=1;stats.Reason="目标超出有效弹道范围";return point end
        local direction=offset.Unit
        if params then
            local previous=origin
            for i=1,4 do
                local t=time*i/4
                local nextPoint=origin+direction*(profile.Speed*t+profile.Curve*t*t)+profile.Acceleration*t*t
                local hit=App:RaycastCover(previous,nextPoint-previous,params)
                if hit and not hit.Instance:IsDescendantOf(entity.Character) then
                    stats.Reason="预判路径被遮挡";return point
                end
                previous=nextPoint
            end
        end
        stats.Time=time;stats.Lead=(velocity*time).Magnitude;stats.Reason="自动弹道预判"
        return origin+offset
    end
    App:OnCleanup(function() table.clear(motion);cachedProfile=nil end)
end

end)()
local makeNavigation = (function()
return function(App)
    local LP=game:GetService("Players").LocalPlayer
    local runtimeRequire: any=require
    local load=runtimeRequire(assert(game:GetService("ReplicatedStorage"):FindFirstChild("Devv"))).load
    local map=load("MapScreen")
    local token=0
    local busy=false
    local function finite(n) return type(n)=="number" and n==n and math.abs(n)<1000000 end
    function App:GetMapWaypoint()
        local current=map:GetCurrentWaypoint()
        local marker=current and self.Game.ClientMarkers.GetMarker(current.rawName)
            or self.Game.ClientMarkers.GetMarker("MapWaypoint")
        if not marker then return nil,"请先在游戏地图上设置标点。" end
        local position=marker.position
        if type(position)=="function" then
            local ok,result=pcall(position)
            if not ok then return nil,"标点位置暂不可用。" end
            position=result
        end
        if typeof(position)~="Vector3" or not finite(position.X) or not finite(position.Y) or not finite(position.Z) then
            return nil,"标点坐标无效。"
        end
        return position,tostring(marker.displayName or current and current.name or "地图标点")
    end
    function App:ResolveWaypointLanding(position)
        if typeof(position)~="Vector3" or not finite(position.X) or not finite(position.Y) or not finite(position.Z) then return nil,"标点坐标无效。" end
        local character=LP.Character
        local root=character and character.PrimaryPart
        local humanoid=character and character:FindFirstChildOfClass("Humanoid")
        if not root or not humanoid then return nil,"等待角色就绪。" end
        local params=RaycastParams.new()
        params.FilterType=Enum.RaycastFilterType.Exclude
        local ignore={character}
        if workspace.CurrentCamera then table.insert(ignore,workspace.CurrentCamera) end
        params.FilterDescendantsInstances=ignore
        params.RespectCanCollide=true
        params.IgnoreWater=false
        -- Prefer the marked floor; do not use the player's unrelated current altitude.
        local hit=workspace:Raycast(position+Vector3.new(0,4,0),Vector3.new(0,-24,0),params)
        if not hit then
            hit=workspace:Raycast(position+Vector3.new(0,80,0),Vector3.new(0,-2000,0),params)
        end
        if not hit then return nil,"标点地面尚未加载或无法找到落点。" end
        if hit.Material==Enum.Material.Water or hit.Normal.Y<0.55 then return nil,"标点位于水面或过陡表面。" end
        local height=math.max(3,humanoid.HipHeight+root.Size.Y/2+0.3)
        local ceiling=workspace:Raycast(hit.Position+Vector3.new(0,0.2,0),Vector3.new(0,height+root.Size.Y/2,0),params)
        if ceiling then return nil,"标点上方空间不足，无法站立。" end
        return CFrame.new(hit.Position+Vector3.new(0,height,0))*root.CFrame.Rotation
    end
    function App:CancelWaypointTravel()
        token+=1
        if busy then self.Status.Navigation="正在取消标点传送…" else self.Status.Navigation="当前没有标点传送任务。" end
    end
    function App:StartWaypointTravel()
        if self.StopFlight then self:StopFlight("已切换到标点传送") end
        if busy then return false,"已有标点传送任务。" end
        local cooldown=self:RetryRemaining("移动恢复")
        if cooldown>0 then return false,string.format("等待移动恢复 · %.1f 秒",cooldown) end
        local root,_,character=self:AutomationRoot()
        if not root then return false,"等待可移动角色。" end
        local position,name=self:GetMapWaypoint()
        if not position then self.Status.Navigation=name;return false,name end
        if self.MovementStats.Busy and not self.Config.ATMFarmEnabled then return false,"已有移动任务，请先等待完成。" end
        self:Set("ATMFarmEnabled",false)
        if self.CancelSafeSequence then self:CancelSafeSequence() end
        token+=1
        local request=token
        busy=true
        self.NavigationBusy=true
        self.Status.Navigation="正在准备标点："..name
        local function running() return App.Alive and token==request and LP.Character==character end
        task.spawn(function()
            local ok,err=xpcall(function()
                local expires=os.clock()+4
                while self.MovementStats.Busy and running() and os.clock()<expires do task.wait(0.1) end
                if not running() then return end
                if self.MovementStats.Busy then self.Status.Navigation="前一个移动任务尚未结束。";return end
                local destination,reason=self:ResolveWaypointLanding(position)
                if not destination then
                    pcall(function() LP:RequestStreamAroundAsync(position,1.5) end)
                    if not running() then return end
                    destination,reason=self:ResolveWaypointLanding(position)
                end
                if not destination then self.Status.Navigation=reason;return end
                local arrived,message=self:TravelTo(destination,running,"Navigation")
                if not running() then return end
                self.Status.Navigation=arrived and ("已到达标点："..name) or ("标点传送未完成："..tostring(message))
            end,debug.traceback)
            if not ok and App.Alive then self:Error("标点传送",err);self.Status.Navigation=tostring(err) end
            if App.Alive and token~=request then self.Status.Navigation="标点传送已取消。" end
            busy=false;self.NavigationBusy=false
        end)
        return true
    end
    App.Status.Navigation="先在游戏地图设置标点，再点击传送。"
    App:OnCleanup(function() token+=1 end)
end

end)()
local makeEnvironment = (function()
-- Reversible, event-driven local night vision.
return function(App)
    local Lighting=game:GetService("Lighting")
    local active=false
    local originals,applied={},{}
    local connections={}
    local function desired(key)
        local strength=App.Config.NightVisionStrength
        if key=="Ambient" or key=="OutdoorAmbient" then
            local base=originals[key]
            local level=math.clamp(0.45+strength*0.2,0,1)
            return Color3.new(math.max(base.R,level),math.max(base.G,level),math.max(base.B,level))
        end
        if key=="Brightness" then return math.max(originals[key],1+strength) end
        return math.max(originals[key],strength*0.25)
    end
    local function apply(key)
        if not active then return end
        local target=desired(key)
        applied[key]=target
        if Lighting[key]~=target then Lighting[key]=target end
    end
    local function stop()
        active=false
        for _,connection in connections do connection:Disconnect() end
        table.clear(connections)
        for key,value in originals do
            if Lighting[key]==applied[key] then Lighting[key]=value end
        end
        table.clear(originals);table.clear(applied)
        App.Status.NightVision="夜视已关闭，画面设置已恢复。"
    end
    function App:UpdateNightVision()
        if not self.Config.NightVision then if active then stop() end;return end
        if not active then
            active=true
            for _,key in {"Ambient","OutdoorAmbient","Brightness","ExposureCompensation"} do
                originals[key]=Lighting[key]
                connections[#connections+1]=Lighting:GetPropertyChangedSignal(key):Connect(function()
                    if not active then return end
                    local current=Lighting[key]
                    if current~=applied[key] then originals[key]=current;apply(key) end
                end)
            end
        end
        for key in originals do apply(key) end
        self.Status.NightVision="夜视开启 · 保留原天气和时间"
    end
    App:OnCleanup(stop)
    App:UpdateNightVision()
end

end)()
local makeAutomation = (function()
-- Bounded asynchronous pickup and the game's native safe-keypad sequence.
return function(App)
    local LP=game:GetService("Players").LocalPlayer
    local runtimeRequire:any=require
    local load=runtimeRequire(assert(game.ReplicatedStorage:FindFirstChild("Devv"))).load
    local keypad=load("KeypadScreen")
    local cash=App.RequestState.Cash
    local forceUntil=0
    local pending=cash.Pending
    local pickupStats={Attempts=0,InFlight=cash.InFlight,Returned=0,Errors=0,Skipped=0}
    App.PickupStats=pickupStats
    function App:CollectCash(force)
        if force then forceUntil=math.max(forceUntil,os.clock()+1.5) end
    end
    local function pickupStep(now)
        pickupStats.InFlight=cash.InFlight
        if not App:CanAttempt("现金拾取") then return end
        if not App.Config.PickupEnabled and now>=forceUntil then return end
        if App.NavigationBusy or App.MovementStats.Busy then return end
        local root,_,character=App:AutomationRoot()
        if not root or cash.InFlight>=3 then return end
        local candidates={}
        local range=App.Config.PickupRange
        for _,entry in App.Loot do
            local g=entry.Gizmo
            if entry.Kind=="Cash" and entry.Available and entry.Part and entry.Part.Parent and g and not pending[g]
                and now>=math.max(entry.NextCollect or 0,cash.Recent[g] or 0) and not g.collecting then
                local distance=(entry.Part.Position-root.Position).Magnitude
                if distance<=App:CashPickupRange(g,range) and App:CashReady(g,LP) then table.insert(candidates,{Entry=entry,Distance=distance}) end
            end
        end
        table.sort(candidates,function(a,b) return a.Distance<b.Distance end)
        for _,candidate in candidates do
            if cash.InFlight>=3 or not App:CanAttempt("现金拾取") then break end
            local entry=candidate.Entry
            local g=entry.Gizmo
            local kind=App:CashKind(g)
            local pallet=kind=="CashPallet" or kind=="MainCashPile"
            if pallet and now-(cash.LastPallet or 0)<0.27 then continue end
            if pallet then cash.LastPallet=now end
            entry.NextCollect=now+0.3
            cash.Recent[g]=entry.NextCollect
            local ticket={Character=character}
            pending[g]=ticket;cash.InFlight+=1
            pickupStats.InFlight=cash.InFlight
            task.spawn(function()
                local submitted=false
                local ok,err=pcall(function()
                    local current=App:AutomationRoot(character)
                    if not current or not entry.Part.Parent or App.NavigationBusy or App.MovementStats.Busy
                        or not App:CanAttempt("现金拾取")
                        or (not App.Config.PickupEnabled and os.clock()>=forceUntil)
                        or (entry.Part.Position-current.Position).Magnitude>App:CashPickupRange(g,App.Config.PickupRange)
                        or not App:CashReady(g,LP) then return end
                    if g:CanCollect(LP) then
                        current=App:AutomationRoot(character)
                        if not current or not entry.Part.Parent or App.NavigationBusy or App.MovementStats.Busy
                            or (not App.Config.PickupEnabled and os.clock()>=forceUntil)
                            or (entry.Part.Position-current.Position).Magnitude>App:CashPickupRange(g,App.Config.PickupRange)
                            or not App:CashReady(g,LP) then return end
                        submitted=true
                        pickupStats.Attempts+=1;App.Stats.PickupAttempts+=1
                        g:AttemptCollect(LP)
                    end
                end)
                if pending[g]==ticket then pending[g]=nil;cash.InFlight=math.max(0,cash.InFlight-1) end
                pickupStats.InFlight=cash.InFlight
                if ok and submitted then pickupStats.Returned+=1
                elseif ok then pickupStats.Skipped+=1
                else
                    pickupStats.Errors+=1;entry.NextCollect=os.clock()+1
                    cash.Recent[g]=entry.NextCollect
                    if App.Alive then App:RecordFailure("现金拾取",err,1,16) end
                end
                if ok and submitted and App.Alive and App:CanAttempt("现金拾取") then App:Recovered("现金拾取") end
            end)
        end
    end
    App.PickupStep=pickupStep
    local safeStats={Attempts=0,Keys=0,Opened=0,Timeouts=0}
    App.SafeStats=safeStats
    local function nextKey(sequence,entered)
        if type(sequence)~="string" or #sequence==0 or #sequence>32 or not string.match(sequence,"^[1-9]+$") then return nil,"invalid" end
        if type(entered)~="string" then return nil,"invalid" end
        if string.sub(sequence,1,#entered)~=entered then return nil,"restart" end
        if #entered==#sequence then return nil,"complete" end
        return string.sub(sequence,#entered+1,#entered+1),"input"
    end
    App.NextSafeKey=nextKey
    local target,properties,owned,targetCharacter
    local deadline,nextInput,nextScan=0,0,0
    local function clear(close)
        local closeOwned=close and owned and keypad.properties==properties
        target=nil;properties=nil;owned=false;targetCharacter=nil
        App.SafeBusy=false
        if closeOwned then
            local ok,err=pcall(function() if keypad:IsVisible() then keypad:ToggleVisible(false) end end)
            if not ok and App.Alive then App:Error("保险箱关闭",err) end
        end
    end
    function App:CancelSafeSequence()
        clear(true)
    end
    local function safeStep(now)
        if target and LP.Character~=targetCharacter then clear(true) end
        if not App.Config.AutoSafeEnabled or App.NavigationBusy or App.Config.ATMFarmEnabled or App.MovementStats.Busy then
            if target then clear(true) end
            App.Status.Safe=App.Config.AutoSafeEnabled and "等待移动与农场结束。" or "自动保险箱解密已关闭。"
            return
        end
        local root=App:LocalRoot()
        local cp=App:LocalObject()
        local character=LP.Character
        if not root or not cp or not cp:IsPlayerStanding() or LP:GetAttribute("currentTeam")=="police" then
            clear(true);App.Status.Safe="等待可交互角色。";return
        end
        if not target then
            if now<nextScan then return end
            nextScan=now+0.3
            local best=App.Config.AutoSafeRange
            local selected
            for _,entry in App.Loot do
                local g=entry.Gizmo
                if entry.Kind=="Safe" and entry.Part.Parent and entry.Available and not g.robbed
                    and g.gizmoState and g.gizmoState.robbed~=true and type(g.Interact)=="function"
                    and now>=(entry.NextSafe or 0) then
                    local distance=(entry.Part.Position-root.Position).Magnitude
                    if distance<best then best=distance;selected=entry end
                end
            end
            if not selected then App.Status.Safe="等待附近未开启保险箱。";return end
            local g=selected.Gizmo
            if keypad:IsVisible() then
                local p=keypad.properties
                if not p or typeof(p.position)~="Vector3" or (p.position-(g.position or selected.Part.Position)).Magnitude>3 then return end
                owned=false
            else
                selected.NextSafe=now+3
                g:Interact()
                if not keypad:IsVisible() then return end
                owned=true
            end
            target=selected;properties=keypad.properties;targetCharacter=character;deadline=now+30;nextInput=now
            if not App.Alive or LP.Character~=character then clear(true);return end
            App.SafeBusy=true;safeStats.Attempts+=1
        end
        local g=target.Gizmo
        if g.gizmoState and g.gizmoState.robbed==true then
            target.Available=false;target.NextSafe=now+30
            safeStats.Opened+=1;App.Status.Safe="保险箱已确认开启。"
            App:CollectCash(true);clear(false);return
        end
        if not target.Part.Parent or (target.Part.Position-root.Position).Magnitude>24 then
            clear(true);App.Status.Safe="已离开保险箱，解密停止。";return
        end
        if now>deadline then
            target.NextSafe=now+10;safeStats.Timeouts+=1
            clear(true);App.Status.Safe="解密超时，稍后重试。";return
        end
        if not keypad:IsVisible() or keypad.properties~=properties then
            target.NextSafe=now+3;clear(false);return
        end
        if not keypad.inputActive then App.Status.Safe="等待密码提示或开箱反馈。";return end
        if now<nextInput then return end
        local key,reason=nextKey(keypad.sequence,keypad.entered)
        if reason=="restart" then keypad:_restartAnimation();nextInput=now+0.2;return end
        if reason=="invalid" then App.Status.Safe="当前保险箱没有可读取的数字序列。";return end
        if key then
            nextInput=now+0.08
            keypad:_inputKey(key)
            safeStats.Keys+=1
            App.Status.Safe=string.format("正在解密 · %d / %d",#keypad.entered,#keypad.sequence)
        end
    end
    App.SafeStep=safeStep
    App:OnCleanup(function() forceUntil=0;clear(true) end)
    task.spawn(function()
        while App.Alive do
            if App:CanAttempt("拾取调度") then
                local ok,err=pcall(pickupStep,os.clock())
                if ok then App:Recovered("拾取调度") else App:RecordFailure("拾取调度",err,1,16) end
            end
            task.wait(0.1)
        end
    end)
    task.spawn(function()
        while App.Alive do
            if App:CanAttempt("保险箱解密") then
                local ok,err=pcall(safeStep,os.clock())
                if ok then App:Recovered("保险箱解密")
                else clear(true);App:RecordFailure("保险箱解密",err,2,16);nextScan=os.clock()+2 end
            end
            task.wait(App.Config.AutoSafeEnabled and 0.05 or 0.3)
        end
    end)
end

end)()
local makeCombat = (function()
-- Shared target rules and reversible native gun-camera adjustments.
return function(App)
    local LP=game:GetService("Players").LocalPlayer
    local runtimeRequire: any=require
    local replicated: any=game:GetService("ReplicatedStorage")
    local shooter=runtimeRequire(replicated.Client.Wanted.Objects.ClientTool.Components.Tools.Guns.Shooter)
    local originalRecoil=assert(shooter._cameraRecoil,"Shooter._cameraRecoil missing")
    local originalShake=assert(shooter._doCameraShake,"Shooter._doCameraShake missing")
    local stats={RecoilUpdates=0,ShakeCalls=0}
    App.StabilityStats=stats

    function App:ShouldSkipAimTarget(entity)
        if not self.Config.AimSkipDowned then return false end
        local player=entity and entity.Player
        local cp=player and self.Game.ClientPlayers.GetByPlayerId(player.UserId)
        if not cp or type(cp.GetPlayerProperty)~="function" then return true end
        local ok,knocked=pcall(cp.GetPlayerProperty,cp,"knocked")
        return not ok or knocked==true
    end

    local function applies(component)
        if not App.Alive or not App.Config.WeaponStability then return false end
        local tool=component.tool
        if not tool or type(tool.GetPlayer)~="function" then return false end
        local ok,player=pcall(tool.GetPlayer,tool)
        return ok and player==LP
    end
    local function finite(value)
        return type(value)=="number" and value==value and math.abs(value)<math.huge
    end
    local wrappedRecoil,wrappedShake
    wrappedRecoil=function(component,...)
        if not applies(component) then return originalRecoil(component,...) end
        local beforeX,beforeY=LP:GetAttribute("xAngle"),LP:GetAttribute("yAngle")
        -- The native callback is synchronous and only writes recoil to these angles.
        -- Scale its output delta, leaving accumulation, decay and input motion intact.
        originalRecoil(component,...)
        local afterX,afterY=LP:GetAttribute("xAngle"),LP:GetAttribute("yAngle")
        local changed=false
        if finite(beforeX) and finite(afterX) and beforeX~=afterX then
            LP:SetAttribute("xAngle",beforeX+(afterX-beforeX)*0.7)
            changed=true
        end
        if finite(beforeY) and finite(afterY) and beforeY~=afterY then
            LP:SetAttribute("yAngle",math.clamp(beforeY+(afterY-beforeY)*0.7,-80,80))
            changed=true
        end
        if changed then stats.RecoilUpdates+=1 end
        return
    end
    wrappedShake=function(component,shake,...)
        if not applies(component) or type(shake)~="table" or not finite(shake.magnitude) then
            return originalShake(component,shake,...)
        end
        local adjusted=table.clone(shake)
        adjusted.magnitude=shake.magnitude*0.8
        stats.ShakeCalls+=1
        return originalShake(component,adjusted,...)
    end
    App:Override(shooter,"_cameraRecoil",wrappedRecoil)
    App:Override(shooter,"_doCameraShake",wrappedShake)
end

end)()
local makeCollision = (function()
-- Temporary collision scope, shared by waypoint and ATM travel.
return function(App)
    local RS=game:GetService("RunService")
    local LP=game:GetService("Players").LocalPlayer
    local active
    function App:BeginTravelCollision(character)
        if active then error("Collision scope already active") end
        local root=assert(character.PrimaryPart,"Missing travel root")
        local scope={Closed=false,Parts={},Connections={},LastClear=nil,NextCheck=0}
        active=scope
        local overlap=OverlapParams.new()
        overlap.FilterType=Enum.RaycastFilterType.Exclude
        overlap.FilterDescendantsInstances={character}
        overlap.RespectCanCollide=true
        overlap.MaxParts=1
        function scope:ClearAt(frame)
            overlap.CollisionGroup=root.CollisionGroup
            return #workspace:GetPartBoundsInBox(frame,Vector3.new(root.Size.X+0.3,root.Size.Y+0.6,root.Size.Z+0.3),overlap)==0
        end
        function scope:Checkpoint(now)
            if now<self.NextCheck then return end
            self.NextCheck=now+0.15
            if root.Parent and self:ClearAt(root.CFrame) then self.LastClear=root.CFrame end
        end
        function scope:Close()
            if self.Closed then return end
            self.Closed=true
            for _,connection in self.Connections do connection:Disconnect() end
            if LP.Character==character and root.Parent and self.LastClear then
                local ok,clear=pcall(self.ClearAt,self,root.CFrame)
                if ok and not clear then
                    pcall(function()
                        root.AssemblyLinearVelocity=Vector3.zero
                        root.CFrame=self.LastClear
                    end)
                end
            end
            for part,original in self.Parts do
                pcall(function() part.CanCollide=original end)
            end
            table.clear(self.Parts)
            if active==self then active=nil end
        end
        local function remember(part)
            if part:IsA("BasePart") and scope.Parts[part]==nil then scope.Parts[part]=part.CanCollide end
        end
        local ok,err=pcall(function()
            scope:Checkpoint(os.clock())
            if not scope.LastClear then error("角色当前位于实体内部，请先移到空闲位置") end
            for _,part in character:GetDescendants() do remember(part) end
            table.insert(scope.Connections,character.DescendantAdded:Connect(remember))
            local function disable()
                if scope.Closed then return end
                if not App.Alive or LP.Character~=character then scope:Close();return end
                for part in scope.Parts do
                    if part.Parent and part:IsDescendantOf(character) then part.CanCollide=false end
                end
            end
            disable()
            table.insert(scope.Connections,RS.PreSimulation:Connect(disable))
        end)
        if not ok then scope:Close();error(err,0) end
        return scope
    end
    function App:EndTravelCollision()
        if active then active:Close() end
    end
    App:OnCleanup(function() App:EndTravelCollision() end)
end

end)()
local makeAimGeometry = (function()
return function(App)
    local RS=game:GetService("RunService")
    local LP=game:GetService("Players").LocalPlayer
    local cache={Center=Vector2.zero,Vehicle=false,Offset=0,Mode="固定中心"}
    function App.ComputeVehicleCircle(viewport,fov,zeroDistance,firstPerson,scoped,vehicleType,driving)
        local center=viewport/2
        if scoped or viewport.Y<=0 or zeroDistance<=0 then return center,0 end
        local offset=firstPerson and -1.5 or vehicleType=="Motorcycle" and (driving and -20 or -30) or -15
        local pitch=-math.tan(offset/zeroDistance)
        local focal=viewport.Y/(2*math.tan(math.rad(math.clamp(fov,1,179))/2))
        return Vector2.new(center.X,math.clamp(center.Y-math.tan(pitch)*focal,0,viewport.Y)),pitch
    end
    local function update()
        local camera=workspace.CurrentCamera
        cache.Center=camera and camera.ViewportSize/2 or Vector2.zero
        cache.Vehicle=App.Game.State:Get("vehicleModel")~=nil and App.Game.State:Get("vehicleModel")~=false
        cache.Offset=0;cache.Mode="固定中心"
        if not camera or not cache.Vehicle or App.Config.VehicleCircleMode~="原生准星" then return end
        local cp=App:LocalObject()
        local tool=cp and cp:GetEquippedTool()
        if not tool or not tool.GetComponent or not tool:GetComponent("Shooter") then return end
        local vehicle=App.Game.State:Get("vehicleModel")
        local vehicleType=typeof(vehicle)=="Instance" and vehicle:GetAttribute("vehicleType") or "None"
        local scoped=LP:GetAttribute("scoped") and cp:GetPlayerProperty("aiming")
        local center,pitch=App.ComputeVehicleCircle(camera.ViewportSize,camera.FieldOfView,App.Game.UnitUtil.StudsFromMeters(50),
            LP:GetAttribute("FPS") or App.Game.State:Get("isVehicleFirstPerson"),scoped,vehicleType,App.Game.State:Get("isDriving"))
        local direction=camera.CFrame*CFrame.Angles(pitch,0,0)
        local projected,onScreen=camera:WorldToViewportPoint(direction.Position+direction.LookVector*100)
        if onScreen and projected.Z>0 then center=Vector2.new(projected.X,projected.Y) end
        cache.Offset=center.Y-cache.Center.Y;cache.Center=center;cache.Mode="原生准星"
    end
    function App:GetAimGeometry(prefix)
        local radius=self.Config[prefix.."FOV"]
        if cache.Vehicle and self.Config.VehicleFOVEnabled then radius=self.Config["Vehicle"..prefix.."FOV"] end
        return cache.Center,radius
    end
    App.AimGeometry=cache
    App.UpdateAimGeometry=update
    update()
    local binding="MzpAimGeometry"
    RS:BindToRenderStep(binding,Enum.RenderPriority.Last.Value-1,function()
        if not App:CanAttempt("车内圈心") then return end
        local ok,err=pcall(update)
        if not ok then
            local camera=workspace.CurrentCamera
            cache.Center=camera and camera.ViewportSize/2 or Vector2.zero
            cache.Mode="固定中心";cache.Offset=0
            App:RecordFailure("车内圈心",err)
        else App:Recovered("车内圈心") end
    end)
    App:OnCleanup(function() RS:UnbindFromRenderStep(binding) end)
end

end)()
local makeCover = (function()
-- Skip only native vehicle window parts, with bounded recasts and private filters.
return function(App,castWorld)
    local world=castWorld or workspace
    local collection=game:GetService("CollectionService")
    local names={}
    for _,name in App.Game.VehicleConstants.VALID_WINDOWS do names[name]=true end
    local scratch=setmetatable({},{__mode="k"})
    function App:IsVehicleWindow(part)
        if not part or not part:IsA("BasePart") or not names[part.Name] then return false end
        local ancestor=part.Parent
        while ancestor and ancestor~=workspace do
            if ancestor:IsA("Model") and (collection:HasTag(ancestor,"Vehicle")
                or collection:HasTag(ancestor,"ServerVehicle")) then return true end
            ancestor=ancestor.Parent
        end
        return false
    end
    function App:RaycastCover(origin,direction,params,budget)
        local limit=math.clamp(math.floor(budget or 7),1,7)
        local hit=world:Raycast(origin,direction,params)
        local count=1
        if not hit or not self:IsVehicleWindow(hit.Instance)
            or params.FilterType~=Enum.RaycastFilterType.Exclude then return hit,count,true end
        local private=scratch[params]
        if not private then private=RaycastParams.new();scratch[params]=private end
        private.FilterType=Enum.RaycastFilterType.Exclude
        private.IgnoreWater=params.IgnoreWater
        private.RespectCanCollide=params.RespectCanCollide
        private.CollisionGroup=params.CollisionGroup
        local ignores=params.FilterDescendantsInstances
        while hit and self:IsVehicleWindow(hit.Instance) and count<limit do
            table.insert(ignores,hit.Instance)
            private.FilterDescendantsInstances=ignores
            hit=world:Raycast(origin,direction,private)
            count+=1
        end
        private.FilterDescendantsInstances={}
        -- Budget exhaustion remains blocked; ESP can retry this sample next frame.
        return hit,count,not (hit and self:IsVehicleWindow(hit.Instance))
    end
    App:OnCleanup(function() table.clear(scratch) end)
end

end)()
App:OnCleanup(function() if not Fluent.Unloaded then Fluent:Destroy() end end)
makeMenu(App, Fluent)
makeInputs(App)
makeCollision(App)
makeTravel(App)
makeFlight(App)
makeCover(App)
makePrediction(App)
makeNavigation(App)
makeEnvironment(App)
makeAutomation(App)
makeMobile(App, Fluent)
makeVisibility(App)
makeAimGeometry(App)
makeVisuals(App)
makeNativeLoot(App)
makeCombat(App)
makeAim(App)
if App.PreviousMinimized ~= nil and App.UIWindow.Minimized ~= App.PreviousMinimized then App.UIWindow:Minimize() end
App.Fluent = Fluent
print("[Laoba] Loaded. Right Shift toggles the menu.")
end, debug.traceback)
if not ok then App:Unload(); error(reason, 0) end
