-- [[ INDOMINUS REX CUSTOM CAMOUFLAGE CORE V9.7 + DESYNC INVISIBLE ENGINE (LAG FIX) ]] --
-- Engine Core: DYTON_txt & B-2 Spirit Prop Sync Engine
-- Heavy Modification & Fixes: Josep Bart & Dyton Partner
-- Enhancements: Advanced Dual-Layer Pose Lerping, Smooth State Transitions & Dynamic Flap Engine

if _G.a then
    for _, connection in pairs(_G.a) do
        pcall(function() connection:Disconnect() end)
    end
    _G.a = nil
end

_G.a = {}

local Players = game:GetService("Players")
local LP = Players.LocalPlayer
local RS = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local TS = game:GetService("TweenService")
local CoreGui = game:GetService("CoreGui")
local Camera = workspace.CurrentCamera

local OwnerName = LP.Name
local petMode = false
local flying = false
local noclip = false
local IsInvisible = false 
local isReloading = false
local isMinimized = false
local isBiting = false
local isBitingState = 0
local originalPos = nil

-- [[ FLIGHT & 3D MANEUVER CONFIGURATION ]] --
local flySpeed = 1
local vVect = 0 -- Control Vertikal (-1 Down, 0 Hover, 1 Up)
local currentRoll = 0
local MAX_ROLL = 32          
local ROLL_SPEED = 8.5       
local BASE_RETURN_SPEED = 18 
local smoothedMouseX = 0

-- [[ DYNAMIC FLY GLIDE & WAVE STATES ]] --
local flyWavePhase = 0
local walkWavePhase = 0
local currentFlyStateWeight = 0 -- 0 = IdleFly (Gliding), 1 = Active Flap (Fly1/Fly2)

-- [[ LERP SMOOTHING CONFIGURATION ]] --
local SMOOTH_SPEED = 16       -- Speed factor for world CFrame interpolation
local SMOOTH_POSE_SPEED = 12  -- Speed factor for frame pose blend transitions (Ditingkatkan agar tidak kaku)

-- [[ CONFIGURATION MATRIX - INDEPENDENT OFFSETS ]] --
local Config = {
    Idle = {
        Offset = Vector3.new(41, -15, 355),
        Rotation = Vector3.new(-3, 550, 0.3)
    },
    Walk = {
        Offset = Vector3.new(41, -15, 355),       
        Rotation = Vector3.new(-3, 550, 0.3)    
    },
    Bite = {
        Offset = Vector3.new(41, -15, 355),
        Rotation = Vector3.new(-3, 550, 0.3)
    },
    Fly = {
        Offset = Vector3.new(41, -33, 355),
        Rotation = Vector3.new(-3, 550, 0.3)
    }
}

-- =============================================================================
-- [[ CORE B-2 SPIRIT PROP REPLICATION ENGINE DATA STRUCTURES ]] --
-- =============================================================================
local PropNetworkCache = {}        -- Active Prop Instance Storage
local PERMANENT_PROP_LOCK = {}     -- Instance Slot Locking
local TARGET_CFRAMES = {}          -- Target CFrame array for props
local CURRENT_RENDER_CFRAMES = {}  -- Smoothed Current CFrames for rendering
local CURRENT_POSE_OFFSETS = {}    -- Buffer CFrame Pose untuk transisi antar kelompok frame yang smooth
local propBusy = {}                -- [[ FIX v9.7 ]] ล็อก prop ขณะรอเซิร์ฟตอบ กัน thread ค้างสะสมตอนใช้นาน ๆ
local lastPropSend = {}            -- [[ FIX v9.7 ]] เวลาส่งล่าสุดต่อ prop กัน invoke ถี่เกินต่อตัว
local lastPropScan = 0             -- [[ FIX v9.7 ]] ใช้กับ PROP_SCAN_INTERVAL
local PROP_SCAN_INTERVAL = 1       -- [[ FIX v9.7 ]] สแกนหา prop ใหม่ทุก 1 วิ (เดิมทุก Heartbeat)

local lastNetworkUpdate = 0
local lastColorUpdate = 0
local colorIndex = 1
local estimatedPing = 0.03       

local NETWORK_TICK_RATE = 0.03    -- [[ FIX v9.7 ]] ~33Hz (เดิม 70Hz = invoke ~8,400 ครั้ง/วิ ต้นเหตุหน่วงสะสม) ภาพยังลื่นเพราะ client lerp อยู่แล้ว
local COLOR_TICK_RATE = 0.2      -- [[ FIX v9.7 ]] ~5Hz (เดิม 20Hz เปลือง สีไล่ระดับช้าไม่จำเป็นถี่ขนาดนั้น)

local MAX_PROPS_PER_GROUP = 15     
local TOTAL_MAX_PROPS = 120        
local snapNextFrame = false
local lastPosition = Vector3.zero
local VirtualRootCFrame = CFrame.new()

-- [[ B-2 SPIRIT STYLE DYNAMIC GRADIENT COLOR MATRIX ]] --
local GRADIENT_COLORS = {
    AbyssRed  = Color3.fromRGB(150, 0, 5),   
    DarkAbyss = Color3.fromRGB(35, 2, 2), 
    Void      = Color3.fromRGB(245, 60, 0),
    Accent    = Color3.fromRGB(245, 60, 0),
    DeepRed   = Color3.fromRGB(245, 60, 0)
}

local function GetAbyssGradientColor(t, index)
    local cycle = (t * 0.4 + (index * 0.08)) % 1
    if index == 1 or index == 2 then
        return GRADIENT_COLORS.DeepRed:Lerp(GRADIENT_COLORS.Accent, (math.sin(t * 3) + 1) / 2)
    end
    if cycle < 0.5 then
        return GRADIENT_COLORS.AbyssRed:Lerp(GRADIENT_COLORS.DarkAbyss, cycle * 2)
    else
        return GRADIENT_COLORS.DarkAbyss:Lerp(GRADIENT_COLORS.Void, (cycle - 0.5) * 2)
    end
end

-- =============================================================================
-- [[ LOGIKA DESYNC INVISIBLE ENGINE (NON-VISUAL REAL INVIS) ]] --
-- =============================================================================
local VisibleParts = {}
local function SetupCharacter()
    local char = LP.Character or LP.CharacterAdded:Wait()
    VisibleParts = {}
    for _, d in pairs(char:GetDescendants()) do
        if (d:IsA("BasePart") or d:IsA("Decal")) and d.Name ~= "HumanoidRootPart" then
            table.insert(VisibleParts, d)
        end
    end
end

-- Loop Utama Desync Teleport Void
table.insert(_G.a, RS.Heartbeat:Connect(function()
    local char = LP.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    local hum = char and char:FindFirstChild("Humanoid")

    if IsInvisible and root and hum then
        local OriginalCFrame = root.CFrame
        local OriginalCameraOffset = hum.CameraOffset
        
        -- Memindahkan RootPart jauh ke bawah peta (Void)
        local DownCFrame = OriginalCFrame * CFrame.new(0, -500000, 0)
        root.CFrame = DownCFrame
        
        -- Offset kamera agar pandangan pemain tidak ikut jatuh ke Void
        hum.CameraOffset = DownCFrame:ToObjectSpace(CFrame.new(OriginalCFrame.Position)).Position
        
        RS.RenderStepped:Wait()
        
        -- Mengembalikan CFrame fisik secara instan
        root.CFrame = OriginalCFrame
        hum.CameraOffset = OriginalCameraOffset
    end
end))

-- =============================================================================
-- [[ B-2 SPIRIT PROP REGISTRATION & STEP ENGINE ]] --
-- =============================================================================
local function RegisterProps(rawProps, maxCapacity)
    for id, storedProp in pairs(PERMANENT_PROP_LOCK) do
        if not storedProp or not storedProp.Parent then 
            PERMANENT_PROP_LOCK[id] = nil 
            CURRENT_RENDER_CFRAMES[id] = nil
            CURRENT_POSE_OFFSETS[id] = nil
            propBusy[storedProp] = nil
            lastPropSend[storedProp] = nil
        end
    end

    for _, prop in ipairs(rawProps) do
        local alreadyRegistered = false
        for id, storedProp in pairs(PERMANENT_PROP_LOCK) do
            if storedProp == prop then 
                alreadyRegistered = true 
                break 
            end
        end
        
        if not alreadyRegistered then
            for id = 1, maxCapacity do
                if not PERMANENT_PROP_LOCK[id] then
                    PERMANENT_PROP_LOCK[id] = prop
                    break
                end
            end
        end
    end

    PropNetworkCache = {}
    for id = 1, maxCapacity do
        if PERMANENT_PROP_LOCK[id] and PERMANENT_PROP_LOCK[id].Parent then
            table.insert(PropNetworkCache, PERMANENT_PROP_LOCK[id])
        end
    end
end

local function StepPropEngine(dt, targetCFramesArray, optionalColorFunction)
    local totalProps = #PropNetworkCache
    if totalProps < 1 then return end

    local t = tick()

    if t - lastNetworkUpdate > NETWORK_TICK_RATE then
        local canUpdateColor = (t - lastColorUpdate > COLOR_TICK_RATE)
        
        for i = 1, totalProps do
            local prop = PropNetworkCache[i]
            local targetCFrame = targetCFramesArray[i]
            
            if prop and targetCFrame and not propBusy[prop]
                and (t - (lastPropSend[prop] or 0) > NETWORK_TICK_RATE) then
                propBusy[prop] = true
                lastPropSend[prop] = t
                task.spawn(function()
                    local cfRemote = prop:FindFirstChild("SetCurrentCFrame")
                    if cfRemote then 
                        local startSend = os.clock()
                        pcall(function() 
                            cfRemote:InvokeServer(targetCFrame) 
                            if i == 1 then
                                estimatedPing = (estimatedPing * 0.85) + ((os.clock() - startSend) * 0.15)
                            end
                        end) 
                    end
                    
                    if canUpdateColor and i == colorIndex and optionalColorFunction then
                        local colorRemote = prop:FindFirstChild("ChangePropColor")
                        if colorRemote then 
                            pcall(function() 
                                colorRemote:InvokeServer(optionalColorFunction(t, i)) 
                            end) 
                        end
                    end
                    propBusy[prop] = nil
                end)
                task.delay(0.6, function() propBusy[prop] = nil end) -- ประกัน กันค้างถ้าเซิร์ฟไม่ตอบสักที
            end
        end
        
        if canUpdateColor then
            colorIndex = (colorIndex % totalProps) + 1
            lastColorUpdate = t
        end
        
        lastNetworkUpdate = t
    end
end

local function UpdateAndValidateRodanProps()
    local targetFolder = workspace:FindFirstChild("WorkspaceCom") and workspace.WorkspaceCom:FindFirstChild("001_TrafficCones")
    if not targetFolder then return false end

    local targetPropName = "Prop" .. OwnerName 
    if OwnerName == "terasiremik" then targetPropName = "Propterasiremik" end

    local children = targetFolder:GetChildren()
    table.sort(children, function(a, b) return a:GetDebugId() < b:GetDebugId() end)

    local foundProps = {}
    for _, child in ipairs(children) do 
        if child.Name == targetPropName then
            table.insert(foundProps, child)
        end
    end

    RegisterProps(foundProps, TOTAL_MAX_PROPS)
    return true
end

local function getBombCount()
    local count = 0
    local bp = LP:FindFirstChild("Backpack")
    local char = LP.Character
    if bp then for _, item in pairs(bp:GetChildren()) do if item.Name == "Bomb" then count = count + 1 end end end
    if char then for _, item in pairs(char:GetChildren()) do if item.Name == "Bomb" then count = count + 1 end end end
    return count
end

-- [[ UTILITY: RESET PHYSICS & COLLISION ]] --
local function resetPhysics(char)
    if not char then return end
    local hum = char:FindFirstChild("Humanoid")
    local root = char:FindFirstChild("HumanoidRootPart")
    
    if hum then 
        hum.PlatformStand = false 
        hum:ChangeState(Enum.HumanoidStateType.Running) 
    end
    
    if root then
        local bv = root:FindFirstChild("CodeVel")
        local bg = root:FindFirstChild("CodeGyro")
        if bv then bv:Destroy() end
        if bg then bg:Destroy() end
        root.AssemblyLinearVelocity = Vector3.zero
        root.AssemblyAngularVelocity = Vector3.zero
    end
    
    for _, v in pairs(char:GetDescendants()) do
        if v:IsA("BasePart") then
            local name = v.Name:lower()
            v.CanCollide = (name:find("torso") or name:find("root") or name:find("leg") or name:find("head")) and not noclip
        end
    end
end

-- [[ CFRAME HELPER & ANIMATION POOL DEFINITION ]] --
local baseRef = CFrame.new()
local function getOff(base, targetCF)
    return base:Inverse() * targetCF
end

local AnimationPool = {
    Idle    = {
        [1] = getOff(baseRef, CFrame.new(-21.374, 56.613, 375.175) * CFrame.Angles(math.rad(3.17), math.rad(87.94), math.rad(-145.06))),
        [2] = getOff(baseRef, CFrame.new(-21.225, 52.703, 371.517) * CFrame.Angles(math.rad(-131.91), math.rad(-87.66), math.rad(-179.84))),
        [3] = getOff(baseRef, CFrame.new(-21.465, 49.950, 374.562) * CFrame.Angles(math.rad(-109.96), math.rad(-87.34), math.rad(-151.50))),
        [4] = getOff(baseRef, CFrame.new(-21.268, 48.500, 359.269) * CFrame.Angles(math.rad(-137.57), math.rad(-84.97), math.rad(-174.75))),
        [5] = getOff(baseRef, CFrame.new(-20.550, 43.218, 345.964) * CFrame.Angles(math.rad(-111.44), math.rad(1.40), math.rad(177.31))),
        [6] = getOff(baseRef, CFrame.new(-32.121, 34.766, 360.125) * CFrame.Angles(math.rad(-148.39), math.rad(-2.28), math.rad(-178.73))),
        [7] = getOff(baseRef, CFrame.new(-9.174, 35.030, 363.475) * CFrame.Angles(math.rad(-145.03), math.rad(7.45), math.rad(-177.90))),
        [8] = getOff(baseRef, CFrame.new(-28.605, 43.332, 356.451) * CFrame.Angles(math.rad(78.93), math.rad(-43.70), math.rad(51.56))),
        [9] = getOff(baseRef, CFrame.new(-13.118, 43.834, 357.968) * CFrame.Angles(math.rad(-114.80), math.rad(-48.58), math.rad(-143.51))),
        [10] = getOff(baseRef, CFrame.new(-32.619, 42.441, 352.617) * CFrame.Angles(math.rad(-140.53), math.rad(1.00), math.rad(138.25))),
        [11] = getOff(baseRef, CFrame.new(-7.414, 42.794, 354.711) * CFrame.Angles(math.rad(34.19), math.rad(-5.46), math.rad(-29.65))),
        [12] = getOff(baseRef, CFrame.new(-31.097, 50.980, 341.214) * CFrame.Angles(math.rad(136.98), math.rad(-48.48), math.rad(106.32))),
        [13] = getOff(baseRef, CFrame.new(-7.545, 51.285, 342.992) * CFrame.Angles(math.rad(137.82), math.rad(58.93), math.rad(70.68))),
        [14] = getOff(baseRef, CFrame.new(-23.008, 37.565, 351.223) * CFrame.Angles(math.rad(88.88), math.rad(-8.34), math.rad(-85.90))),
        [15] = getOff(baseRef, CFrame.new(-19.491, 37.448, 351.604) * CFrame.Angles(math.rad(87.41), math.rad(7.03), math.rad(-85.90))),
    },
    Walk1   = {
        [1] = getOff(baseRef, CFrame.new(-21.870, 55.023, 377.432) * CFrame.Angles(math.rad(10.49), math.rad(85.63), math.rad(-160.61))),
        [2] = getOff(baseRef, CFrame.new(-21.641, 50.026, 373.351) * CFrame.Angles(math.rad(-152.70), math.rad(-84.81), math.rad(152.24))),
        [3] = getOff(baseRef, CFrame.new(-22.059, 46.921, 376.015) * CFrame.Angles(math.rad(-141.74), math.rad(-85.07), math.rad(169.57))),
        [4] = getOff(baseRef, CFrame.new(-21.276, 48.388, 359.323) * CFrame.Angles(math.rad(-133.78), math.rad(-84.82), math.rad(174.31))),
        [5] = getOff(baseRef, CFrame.new(-20.550, 43.218, 345.964) * CFrame.Angles(math.rad(-111.44), math.rad(1.40), math.rad(177.31))),
        [6] = getOff(baseRef, CFrame.new(-29.673, 34.034, 370.953) * CFrame.Angles(math.rad(-146.88), math.rad(1.49), math.rad(175.23))),
        [7] = getOff(baseRef, CFrame.new(-10.316, 34.778, 350.504) * CFrame.Angles(math.rad(-114.64), math.rad(-14.94), math.rad(-148.11))),
        [8] = getOff(baseRef, CFrame.new(-27.637, 43.696, 362.027) * CFrame.Angles(math.rad(41.41), math.rad(-20.75), math.rad(2.30))),
        [9] = getOff(baseRef, CFrame.new(-14.998, 44.613, 352.683) * CFrame.Angles(math.rad(-48.89), math.rad(-40.30), math.rad(-91.84))),
        [10] = getOff(baseRef, CFrame.new(-33.155, 42.716, 362.472) * CFrame.Angles(math.rad(-139.99), math.rad(-34.47), math.rad(170.68))),
        [11] = getOff(baseRef, CFrame.new(-12.507, 45.747, 346.622) * CFrame.Angles(math.rad(65.69), math.rad(17.05), math.rad(-59.44))),
        [12] = getOff(baseRef, CFrame.new(-40.628, 49.586, 352.362) * CFrame.Angles(math.rad(57.06), math.rad(-58.66), math.rad(24.06))),
        [13] = getOff(baseRef, CFrame.new(-17.768, 58.455, 342.120) * CFrame.Angles(math.rad(177.11), math.rad(23.59), math.rad(54.94))),
        [14] = getOff(baseRef, CFrame.new(-22.754, 37.780, 348.499) * CFrame.Angles(math.rad(111.58), math.rad(-6.32), math.rad(-82.49))),
        [15] = getOff(baseRef, CFrame.new(-19.990, 38.295, 354.829) * CFrame.Angles(math.rad(59.02), math.rad(2.74), math.rad(-82.95))),
    },
    Walk2   = {
        [1] = getOff(baseRef, CFrame.new(-22.918, 52.067, 378.833) * CFrame.Angles(math.rad(7.41), math.rad(81.55), math.rad(-157.22))),
        [2] = getOff(baseRef, CFrame.new(-22.472, 47.890, 375.655) * CFrame.Angles(math.rad(-154.80), math.rad(-81.92), math.rad(162.80))),
        [3] = getOff(baseRef, CFrame.new(-23.111, 45.460, 378.910) * CFrame.Angles(math.rad(-147.68), math.rad(-82.03), math.rad(176.25))),
        [4] = getOff(baseRef, CFrame.new(-21.299, 48.352, 359.517) * CFrame.Angles(math.rad(-143.84), math.rad(-83.97), math.rad(150.89))),
        [5] = getOff(baseRef, CFrame.new(-20.550, 43.218, 345.964) * CFrame.Angles(math.rad(-111.44), math.rad(1.40), math.rad(177.31))),
        [6] = getOff(baseRef, CFrame.new(-28.212, 35.254, 348.682) * CFrame.Angles(math.rad(-112.28), math.rad(17.91), math.rad(151.08))),
        [7] = getOff(baseRef, CFrame.new(-12.937, 36.109, 368.959) * CFrame.Angles(math.rad(-134.65), math.rad(8.75), math.rad(-171.88))),
        [8] = getOff(baseRef, CFrame.new(-25.750, 44.305, 351.865) * CFrame.Angles(math.rad(136.02), math.rad(-25.63), math.rad(86.63))),
        [9] = getOff(baseRef, CFrame.new(-14.478, 46.501, 361.256) * CFrame.Angles(math.rad(-138.22), math.rad(-33.05), math.rad(169.85))),
        [10] = getOff(baseRef, CFrame.new(-27.027, 45.995, 346.657) * CFrame.Angles(math.rad(-100.56), math.rad(11.04), math.rad(105.92))),
        [11] = getOff(baseRef, CFrame.new(-7.876, 46.664, 362.039) * CFrame.Angles(math.rad(52.01), math.rad(-26.63), math.rad(3.27))),
        [12] = getOff(baseRef, CFrame.new(-22.896, 59.503, 344.266) * CFrame.Angles(math.rad(176.95), math.rad(-15.25), math.rad(112.68))),
        [13] = getOff(baseRef, CFrame.new(-2.772, 57.053, 353.353) * CFrame.Angles(math.rad(44.02), math.rad(74.92), math.rad(176.88))),
        [14] = getOff(baseRef, CFrame.new(-23.262, 38.271, 352.953) * CFrame.Angles(math.rad(46.36), math.rad(-9.47), math.rad(-92.54))),
        [15] = getOff(baseRef, CFrame.new(-19.424, 37.312, 347.560) * CFrame.Angles(math.rad(111.92), math.rad(7.28), math.rad(-87.93))),
    },
    Bite1   = {
        [1] = getOff(baseRef, CFrame.new(-21.721, 56.987, 378.031) * CFrame.Angles(math.rad(108.70), math.rad(58.47), math.rad(93.42))),
        [2] = getOff(baseRef, CFrame.new(-25.585, 51.693, 374.057) * CFrame.Angles(math.rad(-73.69), math.rad(-57.80), math.rad(-142.06))),
        [3] = getOff(baseRef, CFrame.new(-27.230, 48.520, 376.091) * CFrame.Angles(math.rad(-72.40), math.rad(-57.08), math.rad(-134.55))),
        [4] = getOff(baseRef, CFrame.new(-22.094, 48.630, 360.038) * CFrame.Angles(math.rad(-149.09), math.rad(-85.09), math.rad(157.18))),
        [5] = getOff(baseRef, CFrame.new(-21.319, 44.029, 346.055) * CFrame.Angles(math.rad(-108.48), math.rad(0.56), math.rad(177.22))),
        [6] = getOff(baseRef, CFrame.new(-32.510, 34.641, 357.715) * CFrame.Angles(math.rad(-136.86), math.rad(-3.26), math.rad(178.06))),
        [7] = getOff(baseRef, CFrame.new(-9.128, 34.611, 359.290) * CFrame.Angles(math.rad(-137.67), math.rad(5.50), math.rad(-177.82))),
        [8] = getOff(baseRef, CFrame.new(-29.199, 45.048, 355.066) * CFrame.Angles(math.rad(108.01), math.rad(-41.15), math.rad(52.13))),
        [9] = getOff(baseRef, CFrame.new(-13.749, 45.380, 356.957) * CFrame.Angles(math.rad(-87.35), math.rad(-50.94), math.rad(-145.13))),
        [10] = getOff(baseRef, CFrame.new(-35.062, 42.945, 350.812) * CFrame.Angles(math.rad(-146.42), math.rad(-34.44), math.rad(128.53))),
        [11] = getOff(baseRef, CFrame.new(-6.041, 44.741, 352.625) * CFrame.Angles(math.rad(32.49), math.rad(-35.17), math.rad(-47.25))),
        [12] = getOff(baseRef, CFrame.new(-41.998, 49.515, 340.135) * CFrame.Angles(math.rad(102.74), math.rad(-34.05), math.rad(60.63))),
        [13] = getOff(baseRef, CFrame.new(1.180, 52.198, 342.541) * CFrame.Angles(math.rad(106.58), math.rad(40.39), math.rad(116.21))),
        [14] = getOff(baseRef, CFrame.new(-23.676, 38.078, 351.023) * CFrame.Angles(math.rad(91.80), math.rad(-7.53), math.rad(-86.10))),
        [15] = getOff(baseRef, CFrame.new(-20.157, 37.992, 351.387) * CFrame.Angles(math.rad(90.39), math.rad(7.85), math.rad(-86.08))),
    },
    Bite2   = {
        [1] = getOff(baseRef, CFrame.new(-22.257, 39.373, 378.935) * CFrame.Angles(math.rad(139.76), math.rad(61.50), math.rad(90.28))),
        [2] = getOff(baseRef, CFrame.new(-25.061, 36.231, 375.450) * CFrame.Angles(math.rad(-41.56), math.rad(-54.07), math.rad(-95.34))),
        [3] = getOff(baseRef, CFrame.new(-25.063, 32.585, 377.600) * CFrame.Angles(math.rad(-46.02), math.rad(-70.77), math.rad(-96.17))),
        [4] = getOff(baseRef, CFrame.new(-22.004, 48.104, 359.125) * CFrame.Angles(math.rad(-166.43), math.rad(-85.60), math.rad(83.72))),
        [5] = getOff(baseRef, CFrame.new(-21.522, 43.223, 346.595) * CFrame.Angles(math.rad(-108.48), math.rad(0.56), math.rad(177.22))),
        [6] = getOff(baseRef, CFrame.new(-37.722, 49.168, 359.798) * CFrame.Angles(math.rad(149.72), math.rad(39.28), math.rad(-155.18))),
        [7] = getOff(baseRef, CFrame.new(-7.893, 49.853, 363.418) * CFrame.Angles(math.rad(156.81), math.rad(-22.35), math.rad(-155.09))),
        [8] = getOff(baseRef, CFrame.new(-30.091, 47.779, 356.608) * CFrame.Angles(math.rad(-80.73), math.rad(-73.40), math.rad(-56.30))),
        [9] = getOff(baseRef, CFrame.new(-13.679, 48.436, 358.335) * CFrame.Angles(math.rad(125.69), math.rad(-66.43), math.rad(150.31))),
        [10] = getOff(baseRef, CFrame.new(-40.976, 50.707, 352.073) * CFrame.Angles(math.rad(-166.34), math.rad(-43.19), math.rad(-142.03))),
        [11] = getOff(baseRef, CFrame.new(-2.612, 51.950, 357.039) * CFrame.Angles(math.rad(22.11), math.rad(-56.64), math.rad(46.10))),
        [12] = getOff(baseRef, CFrame.new(-51.040, 51.762, 341.931) * CFrame.Angles(math.rad(-38.57), math.rad(-38.28), math.rad(-25.28))),
        [13] = getOff(baseRef, CFrame.new(8.966, 53.926, 348.584) * CFrame.Angles(math.rad(-33.82), math.rad(33.40), math.rad(-162.67))),
        [14] = getOff(baseRef, CFrame.new(-25.568, 37.073, 347.098) * CFrame.Angles(math.rad(117.17), math.rad(-22.80), math.rad(-82.93))),
        [15] = getOff(baseRef, CFrame.new(-19.480, 36.038, 346.508) * CFrame.Angles(math.rad(116.17), math.rad(16.09), math.rad(-93.37))),
    },
    Fly1    = {
        [1] = getOff(baseRef, CFrame.new(-21.621, 48.065, 381.052) * CFrame.Angles(math.rad(-67.41), math.rad(87.44), math.rad(-112.61))),
        [2] = getOff(baseRef, CFrame.new(-21.434, 41.841, 379.765) * CFrame.Angles(math.rad(157.37), math.rad(-87.41), math.rad(139.23))),
        [3] = getOff(baseRef, CFrame.new(-21.660, 40.959, 383.775) * CFrame.Angles(math.rad(179.62), math.rad(-87.78), math.rad(167.87))),
        [4] = getOff(baseRef, CFrame.new(-21.288, 47.908, 359.372) * CFrame.Angles(math.rad(-81.98), math.rad(-0.07), math.rad(179.70))),
        [5] = getOff(baseRef, CFrame.new(-21.374, 48.045, 344.839) * CFrame.Angles(math.rad(-89.15), math.rad(-0.01), math.rad(179.67))),
        [6] = getOff(baseRef, CFrame.new(-27.320, 52.607, 362.904) * CFrame.Angles(math.rad(125.71), math.rad(42.50), math.rad(158.92))),
        [7] = getOff(baseRef, CFrame.new(-14.839, 53.312, 363.473) * CFrame.Angles(math.rad(-51.80), math.rad(38.32), math.rad(-27.47))),
        [8] = getOff(baseRef, CFrame.new(-27.682, 52.930, 357.882) * CFrame.Angles(math.rad(-67.74), math.rad(-43.66), math.rad(-77.46))),
        [9] = getOff(baseRef, CFrame.new(-38.530, 60.009, 357.855) * CFrame.Angles(math.rad(-127.03), math.rad(-64.53), math.rad(-131.85))),
        [10] = getOff(baseRef, CFrame.new(-14.499, 53.111, 358.116) * CFrame.Angles(math.rad(112.05), math.rad(-44.20), math.rad(108.51))),
        [11] = getOff(baseRef, CFrame.new(-3.550, 59.241, 358.451) * CFrame.Angles(math.rad(39.71), math.rad(-69.57), math.rad(42.13))),
        [12] = getOff(baseRef, CFrame.new(-51.681, 63.664, 353.503) * CFrame.Angles(math.rad(-0.10), math.rad(-20.44), math.rad(-10.15))),
        [13] = getOff(baseRef, CFrame.new(9.621, 61.986, 353.120) * CFrame.Angles(math.rad(-6.18), math.rad(26.62), math.rad(-175.57))),
        [14] = getOff(baseRef, CFrame.new(-24.777, 51.342, 347.882) * CFrame.Angles(math.rad(-171.50), math.rad(-7.15), math.rad(35.61))),
        [15] = getOff(baseRef, CFrame.new(-17.277, 49.881, 348.254) * CFrame.Angles(math.rad(-172.98), math.rad(12.75), math.rad(145.25))),
    },
    Fly2    = {
        [1] = getOff(baseRef, CFrame.new(-21.867, 48.045, 381.090) * CFrame.Angles(math.rad(-60.14), math.rad(87.23), math.rad(-119.23))),
        [2] = getOff(baseRef, CFrame.new(-21.602, 42.345, 380.494) * CFrame.Angles(math.rad(174.15), math.rad(-88.65), math.rad(167.10))),
        [3] = getOff(baseRef, CFrame.new(-21.772, 42.255, 384.602) * CFrame.Angles(math.rad(-148.46), math.rad(-88.38), math.rad(-149.12))),
        [4] = getOff(baseRef, CFrame.new(-21.398, 48.132, 359.413) * CFrame.Angles(math.rad(-81.33), math.rad(-0.16), math.rad(179.34))),
        [5] = getOff(baseRef, CFrame.new(-21.393, 48.434, 344.882) * CFrame.Angles(math.rad(-88.49), math.rad(-0.07), math.rad(179.31))),
        [6] = getOff(baseRef, CFrame.new(-26.696, 44.403, 363.288) * CFrame.Angles(math.rad(-123.88), math.rad(27.27), math.rad(5.85))),
        [7] = getOff(baseRef, CFrame.new(-17.563, 43.264, 363.801) * CFrame.Angles(math.rad(53.59), math.rad(24.46), math.rad(-164.59))),
        [8] = getOff(baseRef, CFrame.new(-25.984, 43.065, 358.476) * CFrame.Angles(math.rad(67.06), math.rad(-29.50), math.rad(90.01))),
        [9] = getOff(baseRef, CFrame.new(-33.274, 31.356, 361.424) * CFrame.Angles(math.rad(87.01), math.rad(-34.32), math.rad(101.06))),
        [10] = getOff(baseRef, CFrame.new(-17.686, 42.687, 358.461) * CFrame.Angles(math.rad(-111.66), math.rad(-26.50), math.rad(-97.29))),
        [11] = getOff(baseRef, CFrame.new(-10.506, 30.335, 362.539) * CFrame.Angles(math.rad(-104.59), math.rad(-31.24), math.rad(-92.95))),
        [12] = getOff(baseRef, CFrame.new(-41.581, 19.280, 361.451) * CFrame.Angles(math.rad(-5.43), math.rad(-11.71), math.rad(55.88))),
        [13] = getOff(baseRef, CFrame.new(-2.153, 18.873, 364.444) * CFrame.Angles(math.rad(-3.78), math.rad(1.86), math.rad(121.20))),
        [14] = getOff(baseRef, CFrame.new(-24.112, 45.161, 347.436) * CFrame.Angles(math.rad(169.43), math.rad(-1.67), math.rad(-60.66))),
        [15] = getOff(baseRef, CFrame.new(-19.361, 44.952, 348.312) * CFrame.Angles(math.rad(164.14), math.rad(7.68), math.rad(-121.16))),
    },
    IdleFly = {
        [1] = getOff(baseRef, CFrame.new(-21.621, 48.065, 381.052) * CFrame.Angles(math.rad(-67.41), math.rad(87.44), math.rad(-112.61))),
        [2] = getOff(baseRef, CFrame.new(-21.363, 42.359, 380.518) * CFrame.Angles(math.rad(173.33), math.rad(-89.00), math.rad(166.92))),
        [3] = getOff(baseRef, CFrame.new(-21.507, 42.316, 384.628) * CFrame.Angles(math.rad(-139.71), math.rad(-88.65), math.rad(-139.71))),
        [4] = getOff(baseRef, CFrame.new(-21.288, 47.908, 359.372) * CFrame.Angles(math.rad(-81.98), math.rad(-0.06), math.rad(179.69))),
        [5] = getOff(baseRef, CFrame.new(-21.374, 48.045, 344.839) * CFrame.Angles(math.rad(-89.15), math.rad(-0.01), math.rad(179.66))),
        [6] = getOff(baseRef, CFrame.new(-28.998, 48.807, 362.945) * CFrame.Angles(math.rad(165.98), math.rad(63.68), math.rad(108.27))),
        [7] = getOff(baseRef, CFrame.new(-13.691, 48.788, 363.808) * CFrame.Angles(math.rad(-16.41), math.rad(56.56), math.rad(-71.00))),
        [8] = getOff(baseRef, CFrame.new(-29.499, 48.693, 357.926) * CFrame.Angles(math.rad(-29.01), math.rad(-71.84), math.rad(-31.54))),
        [9] = getOff(baseRef, CFrame.new(-43.371, 49.317, 360.056) * CFrame.Angles(math.rad(74.80), math.rad(-86.69), math.rad(73.54))),
        [10] = getOff(baseRef, CFrame.new(-13.270, 48.564, 358.457) * CFrame.Angles(math.rad(153.50), math.rad(-69.26), math.rad(153.69))),
        [11] = getOff(baseRef, CFrame.new(0.833, 49.258, 362.552) * CFrame.Angles(math.rad(-166.71), math.rad(-76.00), math.rad(-167.40))),
        [12] = getOff(baseRef, CFrame.new(-57.849, 48.476, 359.675) * CFrame.Angles(math.rad(1.49), math.rad(-3.65), math.rad(3.19))),
        [13] = getOff(baseRef, CFrame.new(14.954, 49.554, 364.852) * CFrame.Angles(math.rad(1.96), math.rad(-3.52), math.rad(177.00))),
        [14] = getOff(baseRef, CFrame.new(-26.035, 48.361, 347.911) * CFrame.Angles(math.rad(-179.16), math.rad(-10.95), math.rad(-0.28))),
        [15] = getOff(baseRef, CFrame.new(-16.997, 47.436, 348.386) * CFrame.Angles(math.rad(-180.00), math.rad(17.13), math.rad(-180.00))),
    }
}

for i = 1, MAX_PROPS_PER_GROUP do
    if not AnimationPool.IdleFly[i] and AnimationPool.Fly1[i] and AnimationPool.Fly2[i] then
        AnimationPool.IdleFly[i] = AnimationPool.Fly1[i]:Lerp(AnimationPool.Fly2[i], 0.5)
    end
end

-- [[ UI CONTEXT CREATION - HYBRID HUB ]] --
local gethui = gethui or function() return CoreGui end
local sg = Instance.new("ScreenGui")
sg.Name = "Indominus_B2_Hybrid_Hub"
pcall(function() sg.Parent = gethui() end)
if not sg.Parent then sg.Parent = LP:FindFirstChildOfClass("PlayerGui") end

local main = Instance.new("Frame", sg)
main.Size = UDim2.new(0, 220, 0, 420) 
main.Position = UDim2.new(0.05, 0, 0.15, 0)
main.BackgroundColor3 = Color3.fromRGB(12, 5, 20) 
main.BorderSizePixel = 0
main.ClipsDescendants = true

local titleBar = Instance.new("Frame", main)
titleBar.Size = UDim2.new(1, 0, 0, 30)
titleBar.BackgroundColor3 = GRADIENT_COLORS.DarkAbyss
titleBar.BorderSizePixel = 0

local titleLabel = Instance.new("TextLabel", titleBar)
titleLabel.Size = UDim2.new(1, -40, 1, 0)
titleLabel.Position = UDim2.new(0, 8, 0, 0)
titleLabel.BackgroundTransparency = 1
titleLabel.Text = "QUETZALCOATLUS  BY DYTON"
titleLabel.TextColor3 = Color3.new(1, 1, 1)
titleLabel.Font = Enum.Font.SourceSansBold
titleLabel.TextSize = 12
titleLabel.TextXAlignment = Enum.TextXAlignment.Left

local MinBtn = Instance.new("TextButton", titleBar)
MinBtn.Size = UDim2.new(0, 22, 0, 22)
MinBtn.Position = UDim2.new(1, -26, 0, 4)
MinBtn.BackgroundColor3 = GRADIENT_COLORS.Void
MinBtn.BorderSizePixel = 1
MinBtn.BorderColor3 = GRADIENT_COLORS.DarkAbyss
MinBtn.Text = "▲"
MinBtn.TextColor3 = Color3.new(1, 1, 1)
MinBtn.Font = Enum.Font.SourceSansBold
MinBtn.TextSize = 12
local btnCorner = Instance.new("UICorner", MinBtn)
btnCorner.CornerRadius = UDim.new(0, 4)

local contentContainer = Instance.new("Frame", main)
contentContainer.Size = UDim2.new(1, 0, 1, -30)
contentContainer.Position = UDim2.new(0, 0, 0, 30)
contentContainer.BackgroundTransparency = 1
contentContainer.ClipsDescendants = true

local dragging, dragStart, startPos
titleBar.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        dragging, dragStart, startPos = true, input.Position, main.Position
    end
end)
UIS.InputChanged:Connect(function(input)
    if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
        local delta = input.Position - dragStart
        main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
    end
end)
UIS.InputEnded:Connect(function(input) if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then dragging = false end end)

local function styleBtn(b)
    b.BackgroundColor3, b.BorderSizePixel, b.BorderColor3 = GRADIENT_COLORS.Void, 1, GRADIENT_COLORS.DarkAbyss
    b.TextColor3, b.Font, b.TextSize = Color3.new(0.85, 0.85, 0.95), Enum.Font.SourceSansBold, 11
    b.MouseEnter:Connect(function() b.BorderColor3 = GRADIENT_COLORS.Accent b.TextColor3 = Color3.new(1,1,1) end)
    b.MouseLeave:Connect(function() b.BorderColor3 = GRADIENT_COLORS.DarkAbyss b.TextColor3 = Color3.new(0.85,0.85,0.95) end)
end

local function createBtn(txt, pos, size, parent)
    local b = Instance.new("TextButton", parent or contentContainer)
    b.Text, b.Position, b.Size = txt, pos, size styleBtn(b)
    return b
end

local mainFrame = Instance.new("Frame", contentContainer)
mainFrame.Size = UDim2.new(1, -10, 0, 140)
mainFrame.Position = UDim2.new(0, 5, 0, 5)
mainFrame.BackgroundTransparency = 1

local SummonBtn  = createBtn("SUMMON QUETZALCOATLUS", UDim2.new(0,0,0,0), UDim2.new(1,0,0.2,0), mainFrame)
local fBtn       = createBtn("Fly Mode: OFF", UDim2.new(0,0,0.24,0), UDim2.new(0.5,-2,0.2,0), mainFrame)
local cBtn       = createBtn("Noclip: OFF", UDim2.new(0.5,2,0.24,0), UDim2.new(0.5,-2,0.2,0), mainFrame)
local sNum       = createBtn("SPD: 1", UDim2.new(0,0,0.48,0), UDim2.new(1,0,0.2,0), mainFrame)

local upBtn      = createBtn("FLY UP", UDim2.new(0,0,0.72,0), UDim2.new(0.25,-2,0.2,0), mainFrame)
local dnBtn      = createBtn("FLY DN", UDim2.new(0.25,0,0.72,0), UDim2.new(0.25,-2,0.2,0), mainFrame)
local plusBtn    = createBtn("SPD +", UDim2.new(0.5,2,0.72,0), UDim2.new(0.25,-2,0.2,0), mainFrame)
local minusBtn   = createBtn("SPD -", UDim2.new(0.75,2,0.72,0), UDim2.new(0.25,-2,0.2,0), mainFrame)

local line = Instance.new("Frame", contentContainer)
line.Size = UDim2.new(1, -10, 0, 1)
line.Position = UDim2.new(0, 5, 0, 150)
line.BackgroundColor3 = GRADIENT_COLORS.DarkAbyss
line.BorderSizePixel = 0

local bombFrame = Instance.new("Frame", contentContainer)
bombFrame.Size = UDim2.new(1, -10, 0, 220)
bombFrame.Position = UDim2.new(0, 5, 0, 155) 
bombFrame.BackgroundTransparency = 1

local Counter = Instance.new("TextLabel", bombFrame)
Counter.Size = UDim2.new(1, 0, 0, 18)
Counter.Position = UDim2.new(0, 0, 0, 0)
Counter.Text = "BOMBS COUNTER: 0"
Counter.TextColor3 = Color3.fromRGB(255, 255, 255)
Counter.Font = Enum.Font.SourceSansBold
Counter.TextSize = 12
Counter.BackgroundTransparency = 1

local bReload   = createBtn("SKILL TP + DUPE BOMB", UDim2.new(0, 0, 0, 22), UDim2.new(1, 0, 0, 24), bombFrame)
local bEquip    = createBtn("EQUIP ALL BOMBS", UDim2.new(0, 0, 0, 50), UDim2.new(1, 0, 0, 24), bombFrame)
local bBlast    = createBtn("PLACE ALL BOMBS", UDim2.new(0, 0, 0, 78), UDim2.new(1, 0, 0, 24), bombFrame)
bBlast.BackgroundColor3 = Color3.fromRGB(15, 40, 100) 

local bDetonate = createBtn("DETONATE ALL BOMBS", UDim2.new(0, 0, 0, 106), UDim2.new(1, 0, 0, 24), bombFrame)
bDetonate.BackgroundColor3 = Color3.fromRGB(60, 10, 40)

local bBite     = createBtn("I am Hungry! (BITE)", UDim2.new(0, 0, 0, 134), UDim2.new(1, 0, 0, 24), bombFrame)
bBite.BackgroundColor3 = Color3.fromRGB(90, 20, 20)

local invBtn    = createBtn("INVISIBLE: OFF", UDim2.new(0, 0, 0, 162), UDim2.new(1, 0, 0, 24), bombFrame)

local creditLabel = Instance.new("TextLabel", contentContainer)
creditLabel.Size = UDim2.new(1, 0, 0, 15)
creditLabel.Position = UDim2.new(0, 0, 1, -15)
creditLabel.BackgroundTransparency = 1
creditLabel.Text = "Engine: DYTON_txt | Mod: Josep Bart"
creditLabel.TextColor3 = GRADIENT_COLORS.Accent
creditLabel.Font = Enum.Font.Code
creditLabel.TextSize = 9

-- [[ TOGGLE INVISIBLE EXECUTION ]] --
local function ToggleInvis()
    IsInvisible = not IsInvisible
    invBtn.Text = IsInvisible and "INVISIBLE: ON" or "INVISIBLE: OFF"
    invBtn.TextColor3 = IsInvisible and GRADIENT_COLORS.Accent or Color3.new(0.8, 0.8, 0.8)
    
    local char = LP.Character
    local hum = char and char:FindFirstChild("Humanoid")
    
    if not IsInvisible and hum then
        hum.CameraOffset = Vector3.zero
    end

    local targetTransparency = IsInvisible and 1 or 0
    for _, part in pairs(VisibleParts) do
        if part and part.Parent then 
            pcall(function() part.Transparency = targetTransparency end) 
        end
    end
end

local function setFlyMode(state)
    flying = (state ~= nil) and state or not flying
    fBtn.Text = flying and "Fly Mode: ON" or "Fly Mode: OFF" 
    fBtn.TextColor3 = flying and GRADIENT_COLORS.Accent or Color3.new(0.85,0.85,0.95)

    if not flying then 
        resetPhysics(LP.Character) 
    end
end

bBite.MouseButton1Click:Connect(function()
    if isBiting then return end
    isBiting = true
    bBite.Text = "BITING..."
    
    task.spawn(function()
        isBitingState = 1
        task.wait(0.35)
        isBitingState = 2
        task.wait(0.35)
        
        isBitingState = 0
        isBiting = false
        bBite.Text = "I am Hungry! (BITE)"
    end)
end)

SummonBtn.MouseButton1Click:Connect(function()
    petMode = not petMode
    if petMode then
        SetupCharacter()
        noclip, snapNextFrame = true, true
        cBtn.Text, SummonBtn.TextColor3 = "Noclip: ON", GRADIENT_COLORS.Accent
        UpdateAndValidateRodanProps()
        
        local char = LP.Character
        if char and char:FindFirstChild("HumanoidRootPart") then
            lastPosition = char.HumanoidRootPart.Position
        end
    else
        if IsInvisible then ToggleInvis() end
        setFlyMode(false)
        noclip = false
        cBtn.Text, SummonBtn.TextColor3 = "Noclip: OFF", Color3.new(0.8,0.8,0.8)
        resetPhysics(LP.Character)
        table.clear(TARGET_CFRAMES)
        table.clear(CURRENT_RENDER_CFRAMES)
        table.clear(CURRENT_POSE_OFFSETS)
        table.clear(propBusy)
        table.clear(lastPropSend)
    end
end)

fBtn.MouseButton1Click:Connect(function() 
    setFlyMode(not flying)
end)

cBtn.MouseButton1Click:Connect(function() 
    noclip = not noclip 
    cBtn.Text = noclip and "Noclip: ON" or "Noclip: OFF" 
    resetPhysics(LP.Character) 
end)

invBtn.MouseButton1Click:Connect(ToggleInvis)

plusBtn.MouseButton1Click:Connect(function() 
    flySpeed = flySpeed + 1 
    sNum.Text = "SPD: "..tostring(flySpeed) 
end)
minusBtn.MouseButton1Click:Connect(function() 
    flySpeed = math.max(1, flySpeed - 1) 
    sNum.Text = "SPD: "..tostring(flySpeed) 
end)

upBtn.MouseButton1Down:Connect(function() 
    if not flying then setFlyMode(true) end
    vVect = 1 
end) 
upBtn.MouseButton1Up:Connect(function() vVect = 0 end)

dnBtn.MouseButton1Down:Connect(function() 
    if not flying then setFlyMode(true) end
    vVect = -1 
end) 
dnBtn.MouseButton1Up:Connect(function() vVect = 0 end)

bReload.MouseButton1Click:Connect(function()
    isReloading = not isReloading
    local char = LP.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    
    local workspaceCom = workspace:FindFirstChild("WorkspaceCom")
    local crimWeapons = workspaceCom and workspaceCom:FindFirstChild("001_CriminalWeapons")
    local giveTools = crimWeapons and crimWeapons:FindFirstChild("GiveTools")
    local bombItem = giveTools and giveTools:FindFirstChild("Bomb")
    local detectorPath = bombItem and bombItem:FindFirstChild("ClickDetector")

    if isReloading then
        bReload.Text = "STOP & TP BACK"
        bReload.BackgroundColor3 = Color3.fromRGB(150, 0, 0)
        bReload.TextColor3 = Color3.new(1, 1, 1)
        if root and detectorPath and detectorPath.Parent then 
            originalPos = root.CFrame 
            root.CFrame = detectorPath.Parent.CFrame 
        end
        task.spawn(function()
            while isReloading do
                if detectorPath then
                    pcall(function() fireclickdetector(detectorPath) end)
                end
                task.wait(0.05)
            end
        end)
    else
        bReload.Text = "SKILL TP + DUPE BOMB"
        bReload.BackgroundColor3 = GRADIENT_COLORS.Void
        bReload.TextColor3 = Color3.new(0.85,0.95,1)
        if root and originalPos then root.CFrame = originalPos originalPos = nil end
    end
end)

bEquip.MouseButton1Click:Connect(function() for _, v in pairs(LP.Backpack:GetChildren()) do if v.Name == "Bomb" then v.Parent = LP.Character end end end)

bBlast.MouseButton1Click:Connect(function()
    local char = LP.Character
    if not char then return end
    local bombs = {}
    for _, v in pairs(LP.Backpack:GetChildren()) do if v.Name == "Bomb" then table.insert(bombs, v) end end
    for _, v in pairs(char:GetChildren()) do if v.Name == "Bomb" then table.insert(bombs, v) end end
    if #bombs == 0 then return end
    for i, bomb in ipairs(bombs) do
        task.spawn(function() pcall(function() bomb.Parent = char task.wait() bomb:Activate() end) end)
        if i % 20 == 0 then RS.Heartbeat:Wait() end
    end
end)

bDetonate.MouseButton1Click:Connect(function()
    local args = { "Bomb" .. OwnerName }
    local re = game:GetService("ReplicatedStorage"):FindFirstChild("RE")
    local remote = re and re:FindFirstChild("1Blo1wBomb1sServe1r")
    if remote then
        pcall(function() remote:FireServer(unpack(args)) end)
    end
end)

MinBtn.MouseButton1Click:Connect(function()
    isMinimized = not isMinimized
    local targetSize = isMinimized and UDim2.new(0, 220, 0, 30) or UDim2.new(0, 220, 0, 420)
    MinBtn.Text = isMinimized and "▼" or "▲"
    TS:Create(main, TweenInfo.new(0.4, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {Size = targetSize}):Play()
    contentContainer.Visible = not isMinimized
end)

task.spawn(function() while true do Counter.Text = "BOMBS COUNTER: " .. getBombCount() task.wait(0.4) end end)

-- [[ KEYBOARD SHORTCUTS ]] --
table.insert(_G.a, UIS.InputBegan:Connect(function(input, gameProcessed) 
    if gameProcessed then return end
    
    if input.KeyCode == Enum.KeyCode.G then 
        ToggleInvis() 
    elseif input.KeyCode == Enum.KeyCode.F then
        setFlyMode(not flying)
    end
end))

-- =============================================================================
-- [[ CORE PHYSICAL FLY LOOP & RESTORED 3D MANEUVER ROLL ENGINE ]] --
-- =============================================================================
table.insert(_G.a, RS.RenderStepped:Connect(function(dt)
    local char = LP.Character
    if flying and char and char:FindFirstChild("HumanoidRootPart") then
        local root = char.HumanoidRootPart
        local hum = char:FindFirstChildOfClass("Humanoid")
        local cam = workspace.CurrentCamera
        
        local bv = root:FindFirstChild("CodeVel") or Instance.new("BodyVelocity", root)
        local bg = root:FindFirstChild("CodeGyro") or Instance.new("BodyGyro", root)
        
        bv.Name, bg.Name = "CodeVel", "CodeGyro"
        bv.MaxForce = Vector3.new(1e8, 1e8, 1e8)
        bg.MaxTorque = Vector3.new(1e8, 1e8, 1e8)
        bg.P, bg.D = 48000, 520
        
        if hum then hum.PlatformStand = true end
        
        local deltaMouse = UIS:GetMouseDelta()
        smoothedMouseX = smoothedMouseX + (deltaMouse.X - smoothedMouseX) * math.clamp(dt * 12, 0, 1)
        
        local rel = hum and cam.CFrame:VectorToObjectSpace(hum.MoveDirection) or Vector3.zero
        local rawVel = ((cam.CFrame.LookVector * -rel.Z) + (cam.CFrame.RightVector * rel.X) + (Vector3.new(0, 1, 0) * vVect))
        
        bv.Velocity = (rawVel.Magnitude > 0) and (rawVel.Unit * (flySpeed * 25)) or Vector3.zero
        
        local targetRoll = 0
        if rel.X ~= 0 then
            targetRoll = -rel.X * MAX_ROLL
        else
            targetRoll = math.clamp(-smoothedMouseX * 1.5, -MAX_ROLL, MAX_ROLL)
        end

        if math.abs(targetRoll) > 0.1 then
            currentRoll = currentRoll + (targetRoll - currentRoll) * math.clamp(dt * ROLL_SPEED, 0, 1)
        else
            currentRoll = currentRoll + (0 - currentRoll) * math.clamp(dt * BASE_RETURN_SPEED, 0, 1)
        end

        local baseOrientation = (bv.Velocity.Magnitude > 0) and CFrame.new(Vector3.zero, bv.Velocity) or cam.CFrame
        bg.CFrame = baseOrientation * CFrame.Angles(0, 0, math.rad(currentRoll))
    end
end))

-- =============================================================================
-- [[ MAIN HEARTBEAT REPLICATION & ADVANCED SMOOTH POSE BLEND ENGINE ]] --
-- =============================================================================
table.insert(_G.a, RS.Heartbeat:Connect(function(dt)
    if not petMode then return end
    
    -- [[ FIX v9.7 ]] สแกนหา prop ใหม่ทุก 1 วิพอ (เดิมทุก Heartbeat = GetChildren + sort 120 ช่องทุกเฟรม)
    local scanT = tick()
    if scanT - lastPropScan > PROP_SCAN_INTERVAL then
        lastPropScan = scanT
        UpdateAndValidateRodanProps()
    end
    
    local char = LP.Character
    if not char or not char:FindFirstChild("HumanoidRootPart") then return end
    local root = char.HumanoidRootPart
    
    local modeConfig = flying and Config.Fly or Config.Idle
    VirtualRootCFrame = root.CFrame * CFrame.new(modeConfig.Offset) * CFrame.Angles(
        math.rad(modeConfig.Rotation.X),
        math.rad(modeConfig.Rotation.Y),
        math.rad(modeConfig.Rotation.Z)
    )

    local rawTargetPose = AnimationPool.Idle
    
    if isBitingState == 1 then
        rawTargetPose = AnimationPool.Bite1
    elseif isBitingState == 2 then
        rawTargetPose = AnimationPool.Bite2
    elseif flying then
        local currentVel = root.AssemblyLinearVelocity
        local horizVel = Vector3.new(currentVel.X, 0, currentVel.Z).Magnitude
        local vertVel = currentVel.Y

        local isMovingDown = (vVect < -0.1) or (vertVel < -2 and horizVel > 1)
        local isMovingUp = (vVect > 0.1) or (vertVel > 2)

        local targetStateWeight = 1
        if isMovingDown then
            targetStateWeight = 0.3
        elseif isMovingUp then
            targetStateWeight = 1.3
        else
            targetStateWeight = (horizVel > 1) and 1 or 0.85
        end

        currentFlyStateWeight = currentFlyStateWeight + (targetStateWeight - currentFlyStateWeight) * math.clamp(dt * SMOOTH_POSE_SPEED, 0, 1)

        local flapSpeedMult = math.clamp(1 + (horizVel / 60), 1, 5.5)
        flyWavePhase = (flyWavePhase + dt * 4.5 * flapSpeedMult) % (math.pi * 2)
        local waveVal = (math.sin(flyWavePhase) + 1) / 2

        rawTargetPose = {}
        for i = 1, MAX_PROPS_PER_GROUP do
            local p1 = AnimationPool.Fly1[i] or CFrame.new()
            local p2 = AnimationPool.Fly2[i] or CFrame.new()
            local idleGlide = AnimationPool.IdleFly[i] or p1:Lerp(p2, 0.5)

            local activeFlapPose = p1:Lerp(p2, waveVal)
            rawTargetPose[i] = idleGlide:Lerp(activeFlapPose, currentFlyStateWeight)
        end
    else
        local moveVel = root.AssemblyLinearVelocity * Vector3.new(1, 0, 1)
        if moveVel.Magnitude > 2 then
            walkWavePhase = (walkWavePhase + dt * 6.5) % (math.pi * 2)
            local walkVal = (math.sin(walkWavePhase) + 1) / 2
            
            rawTargetPose = {}
            for i = 1, MAX_PROPS_PER_GROUP do
                local w1 = AnimationPool.Walk1[i] or CFrame.new()
                local w2 = AnimationPool.Walk2[i] or CFrame.new()
                rawTargetPose[i] = w1:Lerp(w2, walkVal)
            end
        end
    end

    local totalRegisteredProps = #PropNetworkCache
    local poseLerpFactor = math.clamp(dt * SMOOTH_POSE_SPEED, 0, 1)
    local worldLerpFactor = math.clamp(dt * SMOOTH_SPEED, 0, 1)

    for i = 1, totalRegisteredProps do
        local poseIndex = ((i - 1) % MAX_PROPS_PER_GROUP) + 1
        local rawPose = rawTargetPose[poseIndex] or CFrame.new()

        if snapNextFrame or not CURRENT_POSE_OFFSETS[i] then
            CURRENT_POSE_OFFSETS[i] = rawPose
        else
            CURRENT_POSE_OFFSETS[i] = CURRENT_POSE_OFFSETS[i]:Lerp(rawPose, poseLerpFactor)
        end

        local calculatedTarget = VirtualRootCFrame * CURRENT_POSE_OFFSETS[i]

        if snapNextFrame or not CURRENT_RENDER_CFRAMES[i] then
            CURRENT_RENDER_CFRAMES[i] = calculatedTarget
        else
            CURRENT_RENDER_CFRAMES[i] = CURRENT_RENDER_CFRAMES[i]:Lerp(calculatedTarget, worldLerpFactor)
        end
        
        TARGET_CFRAMES[i] = CURRENT_RENDER_CFRAMES[i]
    end

    snapNextFrame = false
    StepPropEngine(dt, TARGET_CFRAMES, GetAbyssGradientColor)
end))

LP.CharacterAdded:Connect(function()
    task.wait(1)
    IsInvisible, isReloading, flying, isBiting, camouflageActive = false, false, false, false, false
end)