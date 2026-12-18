-- blockspin_log.lua
-- รันในเกม BlockSpin: ส่ง "เลเวล • เงิน • ของในกระเป๋า • ของในตู้เซฟ" เข้าช่อง Description ของแอคเคานต์นี้ในโปรแกรมจัดการ
-- อ่านข้อมูลอย่างเดียว (Attribute ของผู้เล่น + ข้อความบนหน้าจอ) ไม่แก้อะไรในเกม ไม่ใส่คีย์ในสคริปต์
repeat task.wait() until game:IsLoaded()

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local player = Players.LocalPlayer
while not player do
    task.wait(0.5)
    player = Players.LocalPlayer
end

local BASE = "http://127.0.0.1:6970"
local cfg = getgenv().BlockConfig or {}
local INTERVAL = cfg.Interval or 5
local RESEND_EVERY = cfg.ResendEvery or 5

-- เลือกว่าจะโชว์อะไรใน Description
local DEFAULT_SHOW = { level = true, money = true, items = true, safe = true, itemlist = false, safelist = false }
local SHOW = {}
for k, v in pairs(DEFAULT_SHOW) do SHOW[k] = v end
for k, v in pairs(cfg.Show or {}) do SHOW[k] = v end

-- ตั้ง DONE อัตโนมัติ: ต้องตั้ง AutoDone = true และใส่เงื่อนไขอย่างน้อย 1 ข้อ (ใส่หลายข้อ = ต้องครบทุกข้อ)
local AUTO_DONE = cfg.AutoDone == true
local DONE_LEVEL = cfg.DoneLevel   -- เลเวลขั้นต่ำ
local DONE_MONEY = cfg.DoneMoney   -- เงินขั้นต่ำ (เงินที่โชว์มุมขวาบน)

local req = (syn and syn.request) or request or http_request
if not req then
    warn("[Block] executor นี้ไม่มีฟังก์ชัน request")
    return
end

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

-- ===== อ่านข้อมูลจากเกม =====
-- หา Instance ตามเส้นทาง เช่น find(pg, "TopRightHud", "Holder", "Frame") คืน nil ถ้าไม่เจอ
local function find(root, ...)
    local cur = root
    for _, name in ipairs({ ... }) do
        if not cur then return nil end
        cur = cur:FindFirstChild(name)
    end
    return cur
end

-- "$1,234" -> 1234, "$1.5K" -> 1500
local function parseMoney(txt)
    if type(txt) ~= "string" then return nil end
    local s = txt:gsub("[%$,%s]", "")
    local num, suf = s:match("^([%d%.]+)([kKmMbB]?)$")
    num = tonumber(num)
    if not num then return nil end
    local mult = ({ k = 1e3, m = 1e6, b = 1e9 })[suf:lower()] or 1
    return num * mult
end

-- "4/17" -> 4, 17
local function parseSlots(label)
    if not label or not label:IsA("TextLabel") then return nil end
    local a, b = label.Text:match("(%d+)%s*/%s*(%d+)")
    return tonumber(a), tonumber(b)
end

-- รายชื่อของในกรอบ (ข้ามแม่แบบและปุ่มซื้อช่องเพิ่ม)
local function listItems(frame)
    local names = {}
    if not frame then return names end
    for _, c in ipairs(frame:GetChildren()) do
        if c:IsA("GuiObject") and c.Name ~= "ItemTemplate" and c.Name ~= "BuyExtraSafeSlot" and c.Name:sub(1, 1) == "{" then
            local nameLabel = c:FindFirstChild("ItemName", true)
            local countLabel = c:FindFirstChild("ItemCount", true)
            local name = nameLabel and nameLabel:IsA("TextLabel") and nameLabel.Text or "?"
            local count = countLabel and countLabel:IsA("TextLabel") and countLabel.Text or ""
            if count ~= "" and count ~= "x1" then
                name = name .. " " .. count
            end
            names[#names + 1] = name
        end
    end
    return names
end

-- คืนตาราง stats หรือ nil ถ้าข้อมูลยังไม่มา
local function readStats()
    if player:GetAttribute("data_loaded") ~= true then return nil end
    local level = player:GetAttribute("level")
    if level == nil then return nil end

    local pg = player:FindFirstChildOfClass("PlayerGui")
    local moneyLabel = find(pg, "TopRightHud", "Holder", "Frame", "MoneyTextLabel")
    local money = moneyLabel and moneyLabel:IsA("TextLabel") and parseMoney(moneyLabel.Text)

    local holder = find(pg, "Items", "ItemsHolder")
    local items, itemsMax = parseSlots(find(holder, "ItemsCloseButton", "DefaultItemsMaxItems"))
    local safe, safeMax = parseSlots(find(holder, "Safe", "TransferSafeMaxItems"))

    return {
        level = level,
        money = money,
        items = items, itemsMax = itemsMax,
        safe = safe, safeMax = safeMax,
        itemlist = listItems(find(holder, "ItemsScrollingFrame")),
        safelist = listItems(find(holder, "Safe", "SafeSide", "SafeScrollingFrame")),
    }
end

local function short(n)
    n = tonumber(n) or 0
    local function f(x, s)
        local str = ("%.2f"):format(x):gsub("%.?0+$", "")
        return str .. s
    end
    if n >= 1e9 then return f(n / 1e9, "B") end
    if n >= 1e6 then return f(n / 1e6, "M") end
    if n >= 1e3 then return f(n / 1e3, "k") end
    return tostring(math.floor(n))
end

local function buildLine(s)
    local parts = {}
    if SHOW.level then parts[#parts + 1] = "เลเวล " .. tostring(s.level) end
    if SHOW.money then parts[#parts + 1] = "💵 $" .. (s.money and short(s.money) or "?") end
    if SHOW.items then
        parts[#parts + 1] = "🎒 " .. (s.items and (s.items .. "/" .. s.itemsMax) or "?")
    end
    if SHOW.safe then
        parts[#parts + 1] = "🔒 เซฟ " .. (s.safe and (s.safe .. "/" .. s.safeMax) or "?")
    end
    if SHOW.itemlist and #s.itemlist > 0 then
        parts[#parts + 1] = "กระเป๋า: " .. table.concat(s.itemlist, ", ")
    end
    if SHOW.safelist and #s.safelist > 0 then
        parts[#parts + 1] = "เซฟ: " .. table.concat(s.safelist, ", ")
    end
    return table.concat(parts, " • ")
end

-- ===== ส่ง Description =====
local function sendDescription(text)
    if not apiKey and not fetchKey() then
        warn("[Block] ขอคีย์จากโปรแกรมไม่ได้ (เปิดโปรแกรมและ External API อยู่หรือเปล่า)")
        return false
    end
    local ok, res = pcall(req, {
        Url = BASE .. "/api/accounts/" .. HttpService:UrlEncode(player.Name),
        Method = "PATCH",
        Headers = { ["Content-Type"] = "application/json", ["X-API-Key"] = apiKey },
        Body = HttpService:JSONEncode({ description = text }),
    })
    if not ok or not res then
        warn("[Block] ส่งไม่สำเร็จ:", tostring(res))
        return false
    end
    if res.StatusCode == 401 then
        apiKey = nil
        return false
    end
    if res.StatusCode ~= 200 then
        warn("[Block] HTTP", res.StatusCode, tostring(res.Body):sub(1, 120))
        return false
    end
    print("[Block] อัปเดตแล้ว:", text)
    return true
end

-- ===== ตั้งสถานะ DONE =====
local function matchesTarget(s)
    if DONE_LEVEL == nil and DONE_MONEY == nil then return false end
    if DONE_LEVEL ~= nil and (tonumber(s.level) or 0) < DONE_LEVEL then return false end
    if DONE_MONEY ~= nil and (s.money == nil or s.money < DONE_MONEY) then return false end
    return true
end

local doneFinished = false
local lastDoneTry = -math.huge

local function checkDone(s)
    if not AUTO_DONE or doneFinished then return end
    if os.clock() - lastDoneTry < 30 then return end
    if not matchesTarget(s) then return end
    lastDoneTry = os.clock()

    if not apiKey and not fetchKey() then return end
    local url = BASE .. "/api/accounts/" .. HttpService:UrlEncode(player.Name)

    local okGet, resGet = pcall(req, { Url = url, Method = "GET", Headers = { ["X-API-Key"] = apiKey } })
    if okGet and resGet and resGet.StatusCode == 200 then
        local okJson, data = pcall(HttpService.JSONDecode, HttpService, resGet.Body)
        local current = okJson and data and data.account and data.account.account_status
        if current == "DONE" then
            doneFinished = true
            print("[Done] บัญชีนี้เป็น DONE อยู่แล้ว")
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
        warn("[Done] ส่งไม่สำเร็จ:", tostring(res))
        return
    end
    if res.StatusCode == 200 then
        doneFinished = true
        print("[Done] ตั้งสถานะ DONE แล้ว | เลเวล " .. tostring(s.level) .. " | $" .. short(s.money))
    elseif res.StatusCode == 401 then
        apiKey = nil
    elseif tostring(res.Body):find("feature_not_licensed") then
        doneFinished = true
        warn("[Done] ตั้ง DONE ไม่ได้: แพ็กเกจ/ไลเซนส์ของโปรแกรมไม่รองรับสถานะ DONE")
    else
        warn("[Done] HTTP", res.StatusCode, tostring(res.Body):sub(1, 120))
    end
end

-- ===== ลูปหลัก =====
local lastText, lastSent = nil, 0
local warnedNil = false
while true do
    local ok, stats = pcall(readStats)
    if not ok or not stats then
        if not warnedNil then
            warnedNil = true
            warn("[Block] ยังอ่านข้อมูลผู้เล่นไม่ได้ รอข้อมูลอยู่ (อยู่ในเกมหลักแล้วหรือยัง?)", ok and "" or tostring(stats))
        end
    else
        warnedNil = false
        local text = buildLine(stats)
        if text ~= lastText or (os.clock() - lastSent) >= RESEND_EVERY then
            if sendDescription(text) then
                lastText = text
                lastSent = os.clock()
            end
        end
        -- ตั้ง DONE หลังจาก Description ล่าสุดส่งสำเร็จแล้วเท่านั้น
        if lastText == text then
            checkDone(stats)
        end
    end
    task.wait(INTERVAL)
end
