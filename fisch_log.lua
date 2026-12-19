-- fisch_log.lua
-- รันในเกม Fisch: สรุปสถานะของแอคเคานต์เป็นบรรทัดเดียว แล้วส่งเข้าช่อง Description ในโปรแกรมจัดการ
-- ไม่ต้องใส่คีย์ในสคริปต์ ขอคีย์จากโปรแกรมบนเครื่องเองตอนรัน (GET /api/api-key)
repeat task.wait() until game:IsLoaded()

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local player = Players.LocalPlayer
while not player do
    task.wait(0.5)
    player = Players.LocalPlayer
end

local BASE = "http://127.0.0.1:6970"
local cfg = getgenv().FischConfig or {}
local INTERVAL = cfg.Interval or 5          -- วนลูปทุกกี่วินาที
local RESEND_EVERY = cfg.ResendEvery or 5   -- ส่งซ้ำทุกกี่วินาที แม้ข้อความไม่เปลี่ยน

-- ตั้งสถานะ DONE อัตโนมัติ (ต้องเปิดเองด้วย AutoDone = true)
-- เงื่อนไข: เลเวลถึง DoneLevel และ (ถ้าใส่ DoneRods) มีเบ็ดตามรายการ
--   DoneRodsMode = "all" ต้องมีครบทุกอัน (ค่าเริ่มต้น), "any" มีอันใดอันหนึ่งก็พอ
--   ไม่สนเลเวล ให้ตั้ง DoneLevel = 0
local AUTO_DONE = cfg.AutoDone == true
local DONE_LEVEL = cfg.DoneLevel or 1000
local DONE_ROD_COUNT = tonumber(cfg.DoneRodCount) or 0  -- จำนวนเบ็ดขั้นต่ำ (0 = ไม่เช็ก)
local DONE_RODS = cfg.DoneRods or {}
local DONE_RODS_MODE = (cfg.DoneRodsMode == "any") and "any" or "all"

-- เปิด/ปิดแต่ละช่องข้อมูล (ไม่ตั้ง = ใช้ค่าเริ่มต้นนี้)
local DEFAULT_SHOW = {
    money = true,    -- เงิน C$
    rods = true,     -- จำนวนเบ็ดที่มีจริง (จากข้อมูลผู้เล่นของเกม)
    rodlist = false, -- แสดงชื่อเบ็ดทั้งหมดด้วย (อาจยาว)
    want = true,     -- เบ็ดเป้าหมายใน DoneRods ว่ามีแล้วหรือยัง (✅/❌) โชว์เฉพาะเมื่อใส่ DoneRods
    level = true,    -- เลเวล
    rod = false,     -- เบ็ดที่สวมอยู่
    fish = false,    -- จำนวนปลาที่จับได้ทั้งหมด
    bait = false,   -- เหยื่อ
    bobber = false, -- ทุ่น
    world = false,  -- โลก (Sea 1 / Sea 2)
    time = false,   -- เวลาที่เล่นสะสม (ชั่วโมง)
}
local SHOW = {}
for k, v in pairs(DEFAULT_SHOW) do SHOW[k] = v end
for k, v in pairs(cfg.Show or {}) do SHOW[k] = v end

local req = (syn and syn.request) or request or http_request
if not req then
    warn("[Fisch] executor นี้ไม่มีฟังก์ชัน request")
    return
end

-- ===== อ่านข้อมูลจากเกม =====
-- ตำแหน่งจากผลสแกน: workspace.PlayerStats.<ชื่อ>.T.<โฟลเดอร์ข้อมูล>.Stats
local function dataFolder()
    local ps = workspace:FindFirstChild("PlayerStats")
    local mine = ps and ps:FindFirstChild(player.Name)
    local t = mine and mine:FindFirstChild("T")
    if not t then return nil end
    return t:FindFirstChild(player.Name) or t:GetChildren()[1]
end

local function stat(name)
    local data = dataFolder()
    local stats = data and data:FindFirstChild("Stats")
    local v = stats and stats:FindFirstChild(name)
    if v and v:IsA("ValueBase") then return v.Value end
    return nil
end

local function leader(name)
    local ls = player:FindFirstChild("leaderstats")
    local v = ls and ls:FindFirstChild(name)
    if v and v:IsA("ValueBase") then return v.Value end
    return nil
end

-- ===== จัดรูปแบบตัวเลข =====
local function short(n)
    n = tonumber(n)
    if not n then return "?" end
    if n >= 1e9 then return ("%.2fB"):format(n / 1e9) end
    if n >= 1e6 then return ("%.2fM"):format(n / 1e6) end
    if n >= 1e3 then return ("%.1fk"):format(n / 1e3) end
    return tostring(math.floor(n))
end

local function commas(n)
    n = tonumber(n)
    if not n then return "?" end
    local s = tostring(math.floor(n))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end

local function nonEmpty(v)
    if v == nil or v == "" then return "-" end
    return tostring(v)
end

-- นับเบ็ดที่มีจริง
-- ที่มาหลัก (จากผลสแกน): ข้อมูลผู้เล่นที่เกมโหลดไว้ในเครื่อง
--   ReplicatedStorage.client.legacyControllers.DataController -> PlayerDataReplicator.Data.Rods
--   เป็นตารางที่ key คือชื่อเบ็ดที่เรามี
-- ถ้าอ่านไม่ได้ (เกมอัปเดตเปลี่ยนที่) จะถอยไปนับ Tool ในกระเป๋าแบบเดิม ซึ่งได้แค่เบ็ดที่สวมอยู่
local RS = game:GetService("ReplicatedStorage")
local dataCtrl, rodLibrary

local function ownedRodTable()
    if not dataCtrl then
        local ok, mod = pcall(function()
            return require(RS.client.legacyControllers.DataController)
        end)
        if ok and type(mod) == "table" then dataCtrl = mod end
    end
    local rep = dataCtrl and dataCtrl.PlayerDataReplicator
    local data = type(rep) == "table" and rep.Data
    local rods = type(data) == "table" and data.Rods
    if type(rods) == "table" then return rods end
    return nil
end

local function isRodName(name)
    if rodLibrary == nil then
        local ok, lib = pcall(function() return require(RS.shared.modules.library.rods) end)
        rodLibrary = (ok and type(lib) == "table") and lib or false
    end
    if not rodLibrary then return true end -- เปิดคลังเบ็ดไม่ได้ ก็เชื่อข้อมูลผู้เล่นไปเลย
    return rodLibrary[name] ~= nil
end

local warnedFallback = false
-- คืน จำนวน, รายชื่อ, ที่มา ("data" หรือ "tool")
local function countRods()
    local names = {}
    local owned = ownedRodTable()
    if owned then
        for name in pairs(owned) do
            if type(name) == "string" and isRodName(name) then
                table.insert(names, name)
            end
        end
        table.sort(names)
        return #names, names, "data"
    end

    if not warnedFallback then
        warnedFallback = true
        warn("[Fisch] อ่านรายการเบ็ดจากข้อมูลผู้เล่นไม่ได้ จะนับเฉพาะเบ็ดในกระเป๋า (อาจได้แค่ 1)")
    end
    local seen = {}
    local function scan(container)
        if not container then return end
        for _, item in ipairs(container:GetChildren()) do
            if item:IsA("Tool") and item.Name:lower():find("rod", 1, true) and not seen[item.Name] then
                seen[item.Name] = true
                table.insert(names, item.Name)
            end
        end
    end
    scan(player:FindFirstChildOfClass("Backpack"))
    scan(player.Character)
    table.sort(names)
    return #names, names, "tool"
end

-- เทียบชื่อแบบไม่สนช่องว่างและตัวพิมพ์ ("carrot rod" = "Carrot Rod")
local function norm(s)
    return (tostring(s):gsub("%s", ""):lower())
end

-- เช็กเบ็ดเป้าหมาย: คืน (ผ่านเงื่อนไขไหม, ตาราง have[ชื่อใน DoneRods] = true/false, ที่มา)
local function rodStatus()
    local _, names, src = countRods()
    local owned = {}
    for _, n in ipairs(names) do owned[norm(n)] = true end
    local have, got = {}, 0
    for _, want in ipairs(DONE_RODS) do
        have[want] = owned[norm(want)] == true
        if have[want] then got += 1 end
    end
    local ok
    if #DONE_RODS == 0 then ok = true
    elseif DONE_RODS_MODE == "any" then ok = got > 0
    else ok = got == #DONE_RODS end
    return ok, have, src
end

-- ===== แต่ละช่องข้อมูล (เรียงตามลำดับที่แสดง) =====
local fields = {
    { "level", function()
        return "เลเวล " .. tostring(leader("Level") or stat("level") or "?")
    end },
    { "money", function()
        return "💰 " .. short(leader("C$") or stat("coins")) .. " C$"
    end },
    { "rods", function()
        local n, _, src = countRods()
        -- ใส่ * ท้ายตัวเลข ถ้านับได้แค่จากกระเป๋า (ตัวเลขไม่ครบ)
        local goal = DONE_ROD_COUNT > 0 and ("/" .. DONE_ROD_COUNT) or ""
        return "🎣 เบ็ด " .. n .. (src == "tool" and "*" or "") .. goal .. " อัน"
    end },
    { "rodlist", function()
        local _, names = countRods()
        return #names > 0 and ("(" .. table.concat(names, ", ") .. ")") or "(ไม่มี)"
    end },
    { "want", function()
        if #DONE_RODS == 0 then return nil end
        local _, have = rodStatus()
        local parts = {}
        for _, name in ipairs(DONE_RODS) do
            table.insert(parts, name .. (have[name] and " ✅" or " ❌"))
        end
        return "🎯 " .. table.concat(parts, ", ")
    end },
    { "rod", function()
        return "🎣 สวม " .. nonEmpty(stat("rod"))
    end },
    { "fish", function()
        return "🐟 จับแล้ว " .. commas(stat("tracker_fishcaught"))
    end },
    { "bait", function()
        return "🪱 " .. nonEmpty(stat("bait"))
    end },
    { "bobber", function()
        return "🔴 " .. nonEmpty(stat("bobber"))
    end },
    { "world", function()
        local data = dataFolder()
        local cache = data and data:FindFirstChild("Cache")
        local w = cache and cache:FindFirstChild("CurrentWorld")
        return "🌊 " .. nonEmpty(w and w.Value)
    end },
    { "time", function()
        local sec = tonumber(stat("tracker_timeplayed"))
        return "⏱ " .. (sec and ("%.1fh"):format(sec / 3600) or "?")
    end },
}

local function buildLine()
    local parts = {}
    for _, f in ipairs(fields) do
        if SHOW[f[1]] then
            local ok, text = pcall(f[2])
            if ok and text then table.insert(parts, text) end
        end
    end
    return table.concat(parts, " • ")
end

-- ===== ส่งเข้าโปรแกรมจัดการ =====
local apiKey

local function fetchKey()
    local ok, res = pcall(req, { Url = BASE .. "/api/api-key", Method = "GET" })
    if ok and res and res.StatusCode == 200 then
        local okJson, data = pcall(HttpService.JSONDecode, HttpService, res.Body)
        if okJson and data and data.key then
            apiKey = data.key
            return true
        end
    end
    return false
end

local function sendDescription(text)
    if not apiKey and not fetchKey() then
        warn("[Fisch] ขอคีย์จากโปรแกรมไม่ได้ (เปิดโปรแกรมและ External API อยู่หรือเปล่า)")
        return false
    end
    local ok, res = pcall(req, {
        Url = BASE .. "/api/accounts/" .. HttpService:UrlEncode(player.Name),
        Method = "PATCH",
        Headers = { ["Content-Type"] = "application/json", ["X-API-Key"] = apiKey },
        Body = HttpService:JSONEncode({ description = text }),
    })
    if not ok or not res then
        warn("[Fisch] ส่งไม่สำเร็จ:", tostring(res))
        return false
    end
    if res.StatusCode == 401 then -- คีย์เปลี่ยน ให้ขอใหม่รอบหน้า
        apiKey = nil
        return false
    end
    if res.StatusCode ~= 200 then
        warn("[Fisch] HTTP", res.StatusCode, tostring(res.Body):sub(1, 120))
        return false
    end
    return true
end

-- ===== ตั้งสถานะ DONE เมื่อเลเวลถึงเป้า =====
local doneFinished = false
local lastDoneTry = -math.huge

local function currentLevel()
    return tonumber(leader("Level") or stat("level"))
end

local function checkDone()
    if not AUTO_DONE or doneFinished then return end
    if os.clock() - lastDoneTry < 30 then return end -- ลองซ้ำไม่ถี่เกินไป
    local level = currentLevel()
    if not level or level < DONE_LEVEL then return end
    local rodCount = nil
    if DONE_ROD_COUNT > 0 or #DONE_RODS > 0 then
        local n, _, src = countRods()
        -- ถ้านับได้แค่จากกระเป๋า ข้อมูลไม่ครบ อย่าเพิ่งตั้ง DONE
        if src ~= "data" then return end
        if n < DONE_ROD_COUNT then return end
        rodCount = n
        if #DONE_RODS > 0 then
            local rodsOk = rodStatus()
            if not rodsOk then return end
        end
    end
    lastDoneTry = os.clock()

    if not apiKey and not fetchKey() then return end
    local url = BASE .. "/api/accounts/" .. HttpService:UrlEncode(player.Name)

    -- เช็กสถานะปัจจุบันก่อน ถ้าเป็น DONE แล้วไม่ต้องทำซ้ำ
    local okGet, resGet = pcall(req, { Url = url, Method = "GET", Headers = { ["X-API-Key"] = apiKey } })
    if okGet and resGet and resGet.StatusCode == 200 then
        local okJson, data = pcall(HttpService.JSONDecode, HttpService, resGet.Body)
        local current = okJson and data and data.account and data.account.account_status
        if current == "DONE" then
            doneFinished = true
            print("[Fisch] บัญชีนี้เป็น DONE อยู่แล้ว")
            return
        end
    elseif okGet and resGet and resGet.StatusCode == 401 then
        apiKey = nil
        return
    end

    local okPatch, res = pcall(req, {
        Url = url .. "/status",
        Method = "PATCH",
        Headers = { ["Content-Type"] = "application/json", ["X-API-Key"] = apiKey },
        Body = HttpService:JSONEncode({ status = "DONE" }),
    })
    if not okPatch or not res then
        warn("[Fisch] ตั้ง DONE ไม่สำเร็จ:", tostring(res))
        return
    end
    if res.StatusCode == 200 then
        doneFinished = true
        local why = "เลเวล " .. level .. " ถึงเป้า " .. DONE_LEVEL
        if DONE_ROD_COUNT > 0 then
            why = why .. " และมีเบ็ด " .. tostring(rodCount) .. " อัน (ขั้นต่ำ " .. DONE_ROD_COUNT .. ")"
        end
        if #DONE_RODS > 0 then
            why = why .. " และมีเบ็ด (" .. DONE_RODS_MODE .. "): " .. table.concat(DONE_RODS, ", ")
        end
        print("[Fisch] " .. why .. " -> ตั้งสถานะ DONE แล้ว")
    elseif res.StatusCode == 401 then
        apiKey = nil
    elseif tostring(res.Body):find("feature_not_licensed") then
        doneFinished = true -- ลองซ้ำก็ไม่ได้ ไม่ต้องยิงต่อ
        warn("[Fisch] ตั้ง DONE ไม่ได้: แพ็กเกจ/ไลเซนส์ของโปรแกรมไม่รองรับสถานะ DONE")
    else
        warn("[Fisch] DONE HTTP", res.StatusCode, tostring(res.Body):sub(1, 120))
    end
end

-- ===== ลูปหลัก =====
local lastText, lastSent = nil, 0
while true do
    local text = buildLine()
    if text ~= "" and (text ~= lastText or (os.clock() - lastSent) >= RESEND_EVERY) then
        if sendDescription(text) then
            if text ~= lastText then
                print("[Fisch] อัปเดต:", text) -- พิมพ์เฉพาะตอนข้อความเปลี่ยน
            end
            lastText = text
            lastSent = os.clock()
        end
    end

    -- ตั้ง DONE หลังจาก Description ล่าสุดส่งสำเร็จแล้วเท่านั้น
    if text ~= "" and lastText == text then
        checkDone()
    end

    task.wait(INTERVAL)
end
