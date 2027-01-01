--[[
    BUILD AN AI - KAITUN AUTO TAMAT v1.0
    Game   : Build an AI (dog go brrrrr) - Place ID 125668991074299
    Target : Garage -> Loft -> Warehouse -> Big Warehouse -> Desert Hall
             -> Rocket Program -> Space Data Center -> Gen 11 Galaxy Brain
    Executor: Delta (Android) / executor lain yang mendukung firesignal,
              fireproximityprompt, fireclickdetector.

    Cara kerja (state machine, 1 aksi per siklus, urutan prioritas):
      1. Fix fault      : breaker trip, loose cord, glitch, repair
      2. Claim          : daily crate, reward, kontrak
      3. Training       : start / resume / wake up / ship generasi
      4. Build          : buka box, ambil & pasang part, plug kabel, power on,
                          flatten box, deploy solar/radiator
      5. Progresi besar : pindah properti, beli land, hire architect/crew/
                          engineer/technician, start build phase, keputusan
                          arsitek, supplier roket, static fire, launch,
                          core kit / flight
      6. Beli/upgrade   : part Rigstock (prioritas TF per $), electrician,
                          circuit, wiring, liquid loop, chiller
      7. Redeem codes   : sekali per sesi kalau box code ketemu
      8. Rotasi menu    : buka Terminal/Shop/Sites/Crew biar tombolnya muncul

    Keamanan:
      - TIDAK memakai emulasi mouse/keyboard (VirtualUser/SendMouse/SendKey)
        supaya tombol sentuh (analog, lompat, skill) tidak hilang di HP.
      - TIDAK pernah klik tombol Robux/gamepass/premium/sell/delete/reset.
      - Beli hanya kalau harga terbaca dan <= porsi cash yang aman.
      - Supplier roket palsu (nama mirip tapi salah) diblokir.

    Catatan jujur: ini automasi berbasis tombol GUI + prompt asli game.
    Training generasi akhir memang berjam-jam secara desain game, jadi
    "tamat" = kaitun ditinggal jalan sampai Gen 11, bukan instan.
]]

local Players = game:GetService("Players")
local Lighting = game:GetService("Lighting")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local EXPECTED_PLACE_ID = 125668991074299

local Config = {
    Kaitun = true,          -- master switch, langsung jalan saat execute
    AutoFix = true,
    AutoClaim = true,
    AutoTrain = true,
    AutoBuild = true,       -- box, part, kabel, power
    AutoProgress = true,    -- properti, desert, rocket, space
    AutoBuy = true,         -- part + electrician
    AutoCodes = true,
    AntiAFK = true,
    FpsBoost = false,
    CycleDelay = 1.4,       -- detik antar aksi
    MaxPromptDistance = 600 -- stud, batas prompt yang dikejar
}

local CODES = { "80KCCU", "DESERT", "SANDSTORM", "40KCCU", "20KCCU", "GARAGE", "OVERCLOCK" }

local GEN_NAMES = {
    "Galaxy Brain", "Starmind", "Omnimind", "Hivemind", "Frontier",
    "Researcher", "Agent", "Analyst", "Coder", "Study Buddy",
    "Chatterbox", "Autocomplete"
}

local ARCHITECT_CHOICES = {
    "salt white", "warm timber", "ice blue", "modern"
}

----------------------------------------------------------------------
-- Util
----------------------------------------------------------------------

local function lower(s)
    return string.lower(tostring(s or ""))
end

local function containsAny(text, words)
    for _, w in ipairs(words) do
        if string.find(text, w, 1, true) then
            return true
        end
    end
    return false
end

local function parseMoney(text)
    -- Ambil nominal $ terbesar dari teks. Dukung 1,500 / 1.5K / 2M / 3B / 1T.
    local best = nil
    for amount, suffix in string.gmatch(tostring(text or ""), "%$%s*([%d,]+%.?%d*)%s*([KMBTkmbt]?)") do
        local n = tonumber((string.gsub(amount, ",", "")))
        if n then
            local s = string.upper(suffix or "")
            if s == "K" then n = n * 1e3
            elseif s == "M" then n = n * 1e6
            elseif s == "B" then n = n * 1e9
            elseif s == "T" then n = n * 1e12 end
            if not best or n > best then best = n end
        end
    end
    return best
end

local function formatMoney(n)
    if not n then return "?" end
    if n >= 1e12 then return string.format("$%.2fT", n / 1e12) end
    if n >= 1e9 then return string.format("$%.2fB", n / 1e9) end
    if n >= 1e6 then return string.format("$%.2fM", n / 1e6) end
    if n >= 1e3 then return string.format("$%.1fK", n / 1e3) end
    return "$" .. tostring(math.floor(n))
end

local fireSignal = nil
local firePrompt = nil
local fireDetector = nil
pcall(function() fireSignal = firesignal end)
pcall(function() firePrompt = fireproximityprompt end)
pcall(function() fireDetector = fireclickdetector end)
if type(fireSignal) ~= "function" then fireSignal = nil end
if type(firePrompt) ~= "function" then firePrompt = nil end
if type(fireDetector) ~= "function" then fireDetector = nil end

local alive = true
local lastAction = "siap"
local stageText = "scan..."
local cashCache = nil
local buttonCooldown = {}
local promptCooldown = {}
local codesDone = {}
local codesAttempts = 0
local menuIndex = 0
local lastJump = os.clock()
local startedAt = os.clock()

local function getRoot()
    local char = player.Character
    if not char then return nil end
    return char:FindFirstChild("HumanoidRootPart")
end

local function getHumanoid()
    local char = player.Character
    if not char then return nil end
    return char:FindFirstChildOfClass("Humanoid")
end

local function isHoldingPart()
    local char = player.Character
    if not char then return false end
    if char:FindFirstChildOfClass("Tool") then return true end
    for _, obj in ipairs(char:GetChildren()) do
        local n = lower(obj.Name)
        if containsAny(n, { "part", "box", "gpu", "card", "cable", "lead", "crate" }) then
            return true
        end
    end
    return false
end

----------------------------------------------------------------------
-- Baca cash
----------------------------------------------------------------------

local function readCash()
    local stats = player:FindFirstChild("leaderstats")
    if stats then
        for _, v in ipairs(stats:GetChildren()) do
            local n = lower(v.Name)
            if containsAny(n, { "cash", "money", "coin", "dollar", "balance" }) then
                if v:IsA("ValueBase") and type(v.Value) == "number" then
                    return v.Value
                end
            end
        end
    end
    for _, attr in ipairs({ "Cash", "Money", "Balance", "Coins" }) do
        local ok, val = pcall(function() return player:GetAttribute(attr) end)
        if ok and type(val) == "number" then return val end
    end
    -- Fallback: label HUD yang menyebut cash/balance (bukan $/min, bukan harga)
    for _, obj in ipairs(playerGui:GetDescendants()) do
        if obj:IsA("TextLabel") and obj.Visible then
            local t = lower(obj.Text)
            local nm = lower(obj.Name)
            if (containsAny(t, { "cash", "balance", "wallet" }) or containsAny(nm, { "cash", "balance", "wallet", "money" }))
                and not string.find(t, "/min", 1, true) then
                local m = parseMoney(obj.Text)
                if m then return m end
            end
        end
    end
    return cashCache
end

----------------------------------------------------------------------
-- GUI game: kumpulkan tombol, konteks, klik aman
----------------------------------------------------------------------

local OWN_GUI = "BuildAIKaitunUI"

local function isOwnGui(obj)
    local cur = obj
    while cur do
        if cur.Name == OWN_GUI then return true end
        cur = cur.Parent
    end
    return false
end

local function isVisibleChain(obj)
    local cur = obj
    while cur and cur ~= playerGui do
        if cur:IsA("ScreenGui") and not cur.Enabled then return false end
        if cur:IsA("GuiObject") and not cur.Visible then return false end
        cur = cur.Parent
    end
    return true
end

local function buttonText(btn)
    if btn:IsA("TextButton") and btn.Text ~= "" then
        return btn.Text
    end
    for _, d in ipairs(btn:GetDescendants()) do
        if d:IsA("TextLabel") and d.Text ~= "" then
            return d.Text
        end
    end
    return btn.Name
end

local function contextText(btn)
    -- Teks di sekitar tombol (kartu produk / dialog), maks 4 level ke atas.
    local parts = {}
    local cur = btn
    for _ = 1, 4 do
        if not cur or cur == playerGui then break end
        local count = 0
        for _, d in ipairs(cur:GetDescendants()) do
            if (d:IsA("TextLabel") or d:IsA("TextButton")) and d.Text ~= "" then
                table.insert(parts, d.Text)
                count = count + 1
                if count >= 14 then break end
            end
        end
        if #parts >= 10 then break end
        cur = cur.Parent
    end
    return lower(table.concat(parts, " | "))
end

local function clickButton(btn, label)
    local now = os.clock()
    local key = tostring(btn) .. "|" .. lower(label or "")
    if buttonCooldown[key] and now - buttonCooldown[key] < 5 then
        return false
    end
    buttonCooldown[key] = now
    local ok = false
    if fireSignal then
        ok = pcall(function() fireSignal(btn.Activated) end) or ok
        pcall(function() fireSignal(btn.MouseButton1Click) end)
    end
    if not ok then
        -- Tanpa firesignal, GUI game tidak bisa diklik dari script.
        lastAction = "executor tanpa firesignal, tombol GUI tidak bisa diklik"
        return false
    end
    lastAction = "klik: " .. tostring(label)
    print("[BuildAI Kaitun] " .. lastAction)
    return true
end

local BLOCK_WORDS = {
    "robux", "r$", "gamepass", "game pass", "premium", "sell", "delete",
    "reset data", "wipe", "leave game", "kick", "buy robux",
    "orbital material bord", "orbital materials club", "official materials board"
}

local function isBlocked(text, ctx)
    if containsAny(text, BLOCK_WORDS) then return true end
    if ctx and containsAny(ctx, { "robux", "r$", "gamepass", "game pass" }) then return true end
    return false
end

local function spendRatio()
    local cash = cashCache or 0
    if cash < 1000 then return 0.95 end
    if cash < 25000 then return 0.80 end
    if cash < 750000 then return 0.70 end
    return 0.65
end

local function affordable(price, ratio)
    if not price then return false end
    if not cashCache then return false end
    return price <= cashCache * (ratio or spendRatio())
end

----------------------------------------------------------------------
-- Klasifikasi tombol GUI
-- Return: priority (kecil = duluan), category  atau nil
----------------------------------------------------------------------

local function classifyButton(text, ctx)
    local t = lower(text)
    local c = ctx or ""
    local all = t .. " " .. c

    if isBlocked(t, c) then return nil end
    if containsAny(c, { "locked", "not unlocked", "requires gen", "coming soon" }) then
        -- Tombol terkunci jangan diklik, kecuali tombol fix/claim.
        if not containsAny(t, { "fix", "repair", "claim" }) then return nil end
    end
    if containsAny(t, { "pause" }) then return nil end

    -- 1. Fix fault
    if Config.AutoFix and containsAny(all, {
        "reset breaker", "fix breaker", "breaker", "loose cord", "loose lead",
        "reconnect", "fix glitch", "repair", "fix fault", "fix cable", "fix wire"
    }) then
        return 10, "fix"
    end

    -- 2. Claim / kontrak
    if Config.AutoClaim and containsAny(t, {
        "claim", "daily crate", "collect reward", "accept contract",
        "accept deal", "claim reward", "free crate"
    }) then
        return 20, "claim"
    end

    -- 3. Training
    if Config.AutoTrain and (containsAny(t, {
        "start training", "resume training", "resume", "wake up", "wake",
        "ship it", "ship model", "train next", "start gen"
    }) or (t == "start" and containsAny(c, { "training", "terminal", "model", "gen" }))
        or (t == "train" and containsAny(c, { "model", "gen", "terminal" }))) then
        return 30, "train"
    end

    -- 4. Keputusan arsitek (pilihan yang disarankan game)
    if Config.AutoProgress and containsAny(t, ARCHITECT_CHOICES) then
        return 40, "progress"
    end

    -- 5. Progresi besar
    if Config.AutoProgress and containsAny(all, {
        "move in", "move to", "buy land", "desert land", "launch range",
        "hire architect", "arlo", "hire rhea", "rhea", "start phase",
        "build phase", "start build", "begin construction", "core kit",
        "static fire", "launch rocket", "launch flight", "send flight",
        "order flight", "crew capsule", "buy property", "buy apartment",
        "buy warehouse", "buy hall", "sign supplier", "sign contract",
        "choose supplier", "get quote", "request quote", "careful pace",
        "careful", "incoming inspection", "roll out", "fuel rocket",
        "hire technician", "hire cabler", "hire recycler", "hire engineer",
        "hire astronaut", "hire crew", "max crew", "add worker"
    }) then
        return 45, "progress"
    end

    -- 6. Build / buka / pasang / kabel / power (tombol GUI)
    if Config.AutoBuild and containsAny(t, {
        "open box", "open crate", "open delivery", "unpack", "unbox",
        "flatten", "install", "fit part", "assemble", "plug in", "connect",
        "power on", "switch on", "turn on", "open door", "deploy",
        "unfold", "release wing", "release radiator", "unload dock",
        "open deliveries", "build machine", "build machines", "auto build"
    }) then
        return 50, "build"
    end

    -- 7. Beli / upgrade / electrician
    if Config.AutoBuy and containsAny(t, {
        "order", "buy", "upgrade", "hire electrician", "electrician",
        "add circuit", "extra outlet", "heavy circuit", "third circuit",
        "wiring", "liquid loop", "chiller", "plumb", "fiber"
    }) then
        return 60, "buy"
    end

    -- 8. Confirm dialog (hanya konteks progresi/beli, tanpa Robux)
    if containsAny(t, { "confirm", "yes, move", "yes move", "proceed" })
        and containsAny(c, { "move", "buy", "order", "hire", "build", "launch", "land", "property", "phase" }) then
        return 46, "progress"
    end

    return nil
end

local function scanGuiButtons()
    local candidates = {}
    for _, obj in ipairs(playerGui:GetDescendants()) do
        if (obj:IsA("TextButton") or obj:IsA("ImageButton")) and obj.Active
            and not isOwnGui(obj) and isVisibleChain(obj)
            and obj.AbsoluteSize.X > 4 and obj.AbsoluteSize.Y > 4 then
            local text = buttonText(obj)
            local t = lower(text)
            -- Saring cepat pakai teks tombol saja; konteks hanya untuk kandidat.
            local quick = containsAny(t, {
                "fix", "breaker", "repair", "claim", "crate", "train", "resume",
                "wake", "ship", "start", "move", "buy", "order", "upgrade",
                "hire", "launch", "build", "open", "install", "plug", "connect",
                "power", "switch", "confirm", "accept", "contract", "land",
                "phase", "deploy", "unfold", "flatten", "unpack", "electrician",
                "circuit", "outlet", "wiring", "liquid", "chiller", "fiber",
                "quote", "supplier", "careful", "quote", "arlo", "rhea",
                "salt white", "warm timber", "ice blue", "modern", "core kit",
                "static fire", "crew", "worker", "glitch", "loose", "reconnect"
            })
            if quick and not isBlocked(t, nil) then
                local ctx = contextText(obj)
                local prio, cat = classifyButton(text, ctx)
                if prio then
                    table.insert(candidates, {
                        btn = obj, text = text, ctx = ctx,
                        prio = prio, cat = cat, price = parseMoney(ctx)
                    })
                end
            end
        end
    end
    return candidates
end

local function guiAction()
    local candidates = scanGuiButtons()
    if #candidates == 0 then return false end

    -- Pisahkan beli: pilih yang paling masuk akal, bukan asal klik semua.
    local best = nil
    local bestBuy = nil
    local bestBuyScore = -1

    for _, cand in ipairs(candidates) do
        if cand.cat == "buy" or (cand.cat == "progress" and cand.price) then
            local ratio = spendRatio()
            if cand.cat == "progress" then ratio = 1.0 end
            if containsAny(cand.ctx, { "electrician", "circuit", "outlet", "wiring", "liquid loop", "chiller", "plumb" }) then
                ratio = math.max(ratio, 0.85)
            end
            if affordable(cand.price, ratio) then
                local score
                if cand.cat == "progress" then
                    score = 1e18 + cand.price
                else
                    local tf = tonumber(string.match(cand.ctx, "([%d,]+%.?%d*)%s*tf"))
                    if tf then
                        tf = tonumber((string.gsub(tostring(tf), ",", ""))) or 0
                        score = (tf / math.max(cand.price, 1)) * 1e6
                    else
                        score = cand.price
                    end
                    if containsAny(cand.ctx, { "electrician", "circuit", "wiring", "liquid", "chiller", "fiber" }) then
                        score = score + 5e17
                    end
                end
                if score > bestBuyScore then
                    bestBuyScore = score
                    bestBuy = cand
                end
            end
        else
            if not best or cand.prio < best.prio then
                best = cand
            end
        end
    end

    -- Aksi non-beli prioritas tinggi jalan duluan.
    if best and best.prio <= 50 then
        return clickButton(best.btn, best.text)
    end
    if bestBuy then
        local label = bestBuy.text .. " (" .. formatMoney(bestBuy.price) .. ")"
        if clickButton(bestBuy.btn, label) then
            task.wait(0.6)
            return true
        end
        return false
    end
    if best then
        return clickButton(best.btn, best.text)
    end
    return false
end

----------------------------------------------------------------------
-- Prompt & ClickDetector di dunia
----------------------------------------------------------------------

local promptCache = {}
local promptCacheAt = 0

local function refreshPrompts()
    if os.clock() - promptCacheAt < 10 and #promptCache > 0 then return end
    promptCacheAt = os.clock()
    promptCache = {}
    for _, obj in ipairs(Workspace:GetDescendants()) do
        if obj:IsA("ProximityPrompt") and obj.Enabled then
            table.insert(promptCache, obj)
        end
    end
end

local function promptPart(prompt)
    local cur = prompt.Parent
    while cur and cur ~= Workspace do
        if cur:IsA("BasePart") then return cur end
        if cur:IsA("Model") then
            if cur.PrimaryPart then return cur.PrimaryPart end
            local part = cur:FindFirstChildWhichIsA("BasePart", true)
            if part then return part end
        end
        cur = cur.Parent
    end
    return nil
end

local function classifyPrompt(prompt)
    local text = lower((prompt.ActionText or "") .. " " .. (prompt.ObjectText or "")
        .. " " .. (prompt.Parent and prompt.Parent.Name or ""))
    if containsAny(text, { "sell", "delete", "robux", "gamepass" }) then return nil end
    if containsAny(text, { "recycle" }) and not containsAny(text, { "box", "cardboard", "carton" }) then
        return nil
    end

    if Config.AutoFix and containsAny(text, {
        "breaker", "reset power", "fix", "repair", "loose", "reconnect", "glitch"
    }) then return 10 end

    if Config.AutoClaim and containsAny(text, { "claim", "daily", "collect", "reward" }) then
        return 20
    end

    if Config.AutoProgress and containsAny(text, {
        "hire", "architect", "arlo", "rhea", "build phase", "start build",
        "launch", "static fire", "crew capsule", "drawing table", "site office"
    }) then return 35 end

    if Config.AutoBuild then
        if containsAny(text, { "open box", "open crate", "unpack", "unbox", "open delivery", "open package" }) then
            return 40
        end
        if containsAny(text, { "install", "fit", "slot", "place part", "mount", "insert" }) then
            return 42
        end
        if containsAny(text, { "plug", "connect cable", "connect lead", "connect power", "connect network", "lay fiber", "coolant" }) then
            return 44
        end
        if containsAny(text, { "power on", "switch on", "turn on", "boot", "start machine" }) then
            return 46
        end
        if containsAny(text, { "deploy", "unfold", "release", "open solar", "open radiator" }) then
            return 47
        end
        if containsAny(text, { "flatten", "recycle box", "cardboard" }) then
            return 55
        end
        if containsAny(text, { "pick up", "pickup", "carry", "take part", "grab" }) then
            if isHoldingPart() then return nil end
            return 58
        end
        if containsAny(text, { "open door", "open garage", "open balcony", "open dock" }) then
            return 60
        end
    end

    if containsAny(text, { "use computer", "computer", "terminal" }) then
        return 80
    end
    return nil
end

local function promptAction(maxPrio)
    refreshPrompts()
    local root = getRoot()
    if not root then return false end

    local best, bestPrio, bestDist = nil, 999, 1e9
    local now = os.clock()
    for _, prompt in ipairs(promptCache) do
        if prompt.Parent and prompt.Enabled then
            local prio = classifyPrompt(prompt)
            if prio and prio <= (maxPrio or 999) then
                local cd = promptCooldown[prompt]
                local cdTime = (prio >= 58) and 20 or 6
                if not cd or now - cd >= cdTime then
                    local part = promptPart(prompt)
                    if part then
                        local dist = (part.Position - root.Position).Magnitude
                        if dist <= Config.MaxPromptDistance then
                            if prio < bestPrio or (prio == bestPrio and dist < bestDist) then
                                best, bestPrio, bestDist = prompt, prio, dist
                            end
                        end
                    end
                end
            end
        end
    end
    if not best then return false end

    local part = promptPart(best)
    if not part then return false end
    promptCooldown[best] = now

    if bestDist > math.max(best.MaxActivationDistance, 10) then
        local target = part.Position + part.CFrame.LookVector * 5 + Vector3.new(0, 3, 0)
        root.CFrame = CFrame.new(target, part.Position)
        task.wait(0.4)
    end

    local label = (best.ActionText ~= "" and best.ActionText) or best.ObjectText or "prompt"
    if firePrompt then
        local ok = pcall(function() firePrompt(best) end)
        if ok then
            lastAction = "prompt: " .. label
            print("[BuildAI Kaitun] " .. lastAction)
            return true
        end
    end
    local ok = pcall(function()
        best:InputHoldBegin()
        task.wait(math.min(best.HoldDuration or 0, 2) + 0.15)
        best:InputHoldEnd()
    end)
    if ok then
        lastAction = "prompt: " .. label
        print("[BuildAI Kaitun] " .. lastAction)
        return true
    end
    return false
end

local detectorCache = {}
local detectorCacheAt = 0

local function detectorAction()
    if not fireDetector then return false end
    local root = getRoot()
    if not root then return false end
    if os.clock() - detectorCacheAt >= 10 or #detectorCache == 0 then
        detectorCacheAt = os.clock()
        detectorCache = {}
        for _, obj in ipairs(Workspace:GetDescendants()) do
            if obj:IsA("ClickDetector") then
                table.insert(detectorCache, obj)
            end
        end
    end
    local now = os.clock()
    local best, bestDist = nil, 1e9
    for _, obj in ipairs(detectorCache) do
        if obj.Parent and obj.Parent:IsA("BasePart") then
            local name = lower(obj.Parent.Name .. " " .. (obj.Parent.Parent and obj.Parent.Parent.Name or ""))
            if containsAny(name, {
                "box", "crate", "part", "cable", "lead", "breaker", "door",
                "machine", "rack", "node", "gpu", "card", "delivery"
            }) and not containsAny(name, { "sell", "delete" }) then
                local cd = promptCooldown[obj]
                if not cd or now - cd >= 8 then
                    local dist = (obj.Parent.Position - root.Position).Magnitude
                    if dist <= Config.MaxPromptDistance and dist < bestDist then
                        best, bestDist = obj, dist
                    end
                end
            end
        end
    end
    if not best then return false end
    promptCooldown[best] = now
    if bestDist > math.max(best.MaxActivationDistance, 10) then
        local part = best.Parent
        root.CFrame = CFrame.new(part.Position + Vector3.new(0, 3, 6), part.Position)
        task.wait(0.4)
    end
    local ok = pcall(function() fireDetector(best) end)
    if ok then
        lastAction = "klik objek: " .. best.Parent.Name
        print("[BuildAI Kaitun] " .. lastAction)
        return true
    end
    return false
end

----------------------------------------------------------------------
-- Redeem codes (sekali per sesi, hanya kalau box-nya ketemu)
----------------------------------------------------------------------

local function codesAction()
    if not Config.AutoCodes then return false end
    local remaining = {}
    for _, code in ipairs(CODES) do
        if not codesDone[code] then table.insert(remaining, code) end
    end
    if #remaining == 0 then return false end
    if os.clock() - startedAt < 15 then return false end
    if codesAttempts >= 4 then return false end

    local codeBox, redeemBtn, settingsBtn, gameTabBtn = nil, nil, nil, nil
    for _, obj in ipairs(playerGui:GetDescendants()) do
        if not isOwnGui(obj) and isVisibleChain(obj) then
            if obj:IsA("TextBox") then
                local hint = lower((obj.PlaceholderText or "") .. " " .. obj.Name)
                if containsAny(hint, { "code", "redeem" }) then codeBox = obj end
            elseif obj:IsA("TextButton") or obj:IsA("ImageButton") then
                local t = lower(buttonText(obj))
                local nm = lower(obj.Name)
                if t == "redeem" then redeemBtn = obj end
                if containsAny(t, { "settings" }) or containsAny(nm, { "setting", "gear" }) then
                    settingsBtn = obj
                end
                if t == "game" then gameTabBtn = obj end
            end
        end
    end

    if codeBox and redeemBtn then
        for _, code in ipairs(remaining) do
            codeBox.Text = code
            task.wait(0.3)
            clickButton(redeemBtn, "REDEEM " .. code)
            codesDone[code] = true
            task.wait(0.8)
        end
        lastAction = "redeem codes selesai"
        return true
    end

    codesAttempts = codesAttempts + 1
    if gameTabBtn and not codeBox then
        return clickButton(gameTabBtn, "tab GAME (codes)")
    end
    if settingsBtn then
        return clickButton(settingsBtn, "Settings (codes)")
    end
    return false
end

----------------------------------------------------------------------
-- Rotasi menu: buka Terminal / Shop / Sites / Crew bergantian
----------------------------------------------------------------------

local MENU_WORDS = {
    "terminal", "training", "shop", "browser", "rigstock", "sites",
    "crew", "properties", "lintel", "electrician", "deliveries",
    "contracts", "rocket", "flights", "home"
}

local function menuAction()
    local menus = {}
    for _, obj in ipairs(playerGui:GetDescendants()) do
        if (obj:IsA("TextButton") or obj:IsA("ImageButton")) and obj.Active
            and not isOwnGui(obj) and isVisibleChain(obj) then
            local t = lower(buttonText(obj))
            for _, word in ipairs(MENU_WORDS) do
                if t == word or string.find(t, word, 1, true) then
                    if not containsAny(t, { "sell", "robux", "premium" }) then
                        table.insert(menus, { btn = obj, text = buttonText(obj), word = word })
                    end
                    break
                end
            end
        end
    end
    if #menus == 0 then return false end
    menuIndex = menuIndex + 1
    local pick = menus[((menuIndex - 1) % #menus) + 1]
    return clickButton(pick.btn, "menu: " .. pick.text)
end

----------------------------------------------------------------------
-- Deteksi stage / tamat
----------------------------------------------------------------------

local function detectStage()
    local foundGen, foundPlace, shipped = nil, nil, false
    for _, obj in ipairs(playerGui:GetDescendants()) do
        if obj:IsA("TextLabel") and obj.Visible and not isOwnGui(obj) then
            local t = obj.Text
            local lt = lower(t)
            if not foundGen then
                for _, gen in ipairs(GEN_NAMES) do
                    if string.find(t, gen, 1, true) then
                        foundGen = gen
                        if containsAny(lt, { "shipped", "complete", "completed", "grade" }) then
                            shipped = true
                        end
                        break
                    end
                end
            end
            if not foundPlace then
                if containsAny(lt, { "space data", "station", "orbit" }) then foundPlace = "Space"
                elseif containsAny(lt, { "desert hall", "desert" }) then foundPlace = "Desert"
                elseif containsAny(lt, { "big warehouse", "data hall", "hall 9" }) then foundPlace = "Big Warehouse"
                elseif containsAny(lt, { "small warehouse", "brick warehouse" }) then foundPlace = "Warehouse"
                elseif containsAny(lt, { "apartment", "city loft", "loft" }) then foundPlace = "Loft"
                elseif containsAny(lt, { "garage" }) then foundPlace = "Garage" end
            end
        end
    end
    stageText = (foundPlace or "?") .. " | " .. (foundGen or "Gen ?")
        .. " | " .. formatMoney(cashCache)
    if foundGen == "Galaxy Brain" and shipped then
        return true
    end
    return false
end

----------------------------------------------------------------------
-- UI
----------------------------------------------------------------------

local guiParent = playerGui
pcall(function()
    if type(gethui) == "function" then guiParent = gethui() end
end)
local old = guiParent:FindFirstChild(OWN_GUI)
if old then old:Destroy() end
local old2 = playerGui:FindFirstChild(OWN_GUI)
if old2 then old2:Destroy() end

local gui = Instance.new("ScreenGui")
gui.Name = OWN_GUI
gui.ResetOnSpawn = false
gui.Parent = guiParent

local frame = Instance.new("Frame")
frame.Size = UDim2.new(0, 248, 0, 392)
frame.Position = UDim2.new(0, 12, 0.5, -196)
frame.BackgroundColor3 = Color3.fromRGB(18, 20, 28)
frame.BorderSizePixel = 0
frame.Parent = gui

local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(0, 10)
corner.Parent = frame

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -64, 0, 34)
title.Position = UDim2.new(0, 10, 0, 0)
title.BackgroundTransparency = 1
title.Text = "BUILD AI KAITUN"
title.TextColor3 = Color3.fromRGB(120, 220, 255)
title.Font = Enum.Font.GothamBold
title.TextSize = 15
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = frame

local status = Instance.new("TextLabel")
status.Size = UDim2.new(1, -16, 0, 44)
status.Position = UDim2.new(0, 8, 0, 34)
status.BackgroundTransparency = 1
status.Text = "scan..."
status.TextColor3 = Color3.fromRGB(220, 225, 235)
status.Font = Enum.Font.Gotham
status.TextSize = 12
status.TextWrapped = true
status.TextXAlignment = Enum.TextXAlignment.Left
status.TextYAlignment = Enum.TextYAlignment.Top
status.Parent = frame

local body = Instance.new("Frame")
body.Size = UDim2.new(1, -16, 0, 300)
body.Position = UDim2.new(0, 8, 0, 84)
body.BackgroundTransparency = 1
body.Parent = frame

local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 5)
layout.Parent = body

local toggleButtons = {}

local function refreshToggles()
    for key, btn in pairs(toggleButtons) do
        local on = Config[key]
        btn.Text = (on and "ON  " or "OFF ") .. btn:GetAttribute("Label")
        btn.BackgroundColor3 = on and Color3.fromRGB(24, 110, 70) or Color3.fromRGB(52, 56, 68)
    end
end

local function makeToggle(key, label, height)
    local btn = Instance.new("TextButton")
    btn.Size = UDim2.new(1, 0, 0, height or 28)
    btn.BorderSizePixel = 0
    btn.TextColor3 = Color3.fromRGB(255, 255, 255)
    btn.Font = Enum.Font.GothamBold
    btn.TextSize = height and 14 or 12
    btn:SetAttribute("Label", label)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, 7)
    c.Parent = btn
    btn.Activated:Connect(function()
        Config[key] = not Config[key]
        if key == "FpsBoost" then
            pcall(function()
                Lighting.GlobalShadows = not Config.FpsBoost
                settings().Rendering.QualityLevel = Config.FpsBoost
                    and Enum.QualityLevel.Level01 or Enum.QualityLevel.Automatic
            end)
        end
        refreshToggles()
    end)
    btn.Parent = body
    toggleButtons[key] = btn
    return btn
end

makeToggle("Kaitun", "KAITUN AUTO TAMAT", 38)
makeToggle("AutoTrain", "Auto Train / Resume")
makeToggle("AutoFix", "Auto Fix Breaker / Loose")
makeToggle("AutoBuild", "Auto Box / Rakit / Kabel")
makeToggle("AutoBuy", "Auto Buy Part / Electrician")
makeToggle("AutoProgress", "Auto Properti / Desert / Rocket")
makeToggle("AutoClaim", "Auto Claim / Kontrak")
makeToggle("AutoCodes", "Auto Redeem Codes")
makeToggle("AntiAFK", "Anti-AFK")

local scanBtn = Instance.new("TextButton")
scanBtn.Size = UDim2.new(1, 0, 0, 28)
scanBtn.BorderSizePixel = 0
scanBtn.BackgroundColor3 = Color3.fromRGB(70, 60, 140)
scanBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
scanBtn.Font = Enum.Font.GothamBold
scanBtn.TextSize = 12
scanBtn.Text = "SCAN + COPY REPORT"
local sc = Instance.new("UICorner")
sc.CornerRadius = UDim.new(0, 7)
sc.Parent = scanBtn
scanBtn.Parent = body
scanBtn.Activated:Connect(function()
    local lines = {}
    table.insert(lines, "PlaceId=" .. tostring(game.PlaceId) .. " cash=" .. formatMoney(readCash()))
    local seenBtn, seenPrompt = {}, {}
    local btnList, promptList = {}, {}
    for _, obj in ipairs(playerGui:GetDescendants()) do
        if (obj:IsA("TextButton") or obj:IsA("ImageButton")) and not isOwnGui(obj) and isVisibleChain(obj) then
            local t = buttonText(obj)
            if t ~= "" and not seenBtn[t] then
                seenBtn[t] = true
                table.insert(btnList, t)
            end
        end
    end
    refreshPrompts()
    for _, p in ipairs(promptCache) do
        local t = (p.ActionText or "") .. " / " .. (p.ObjectText or "")
        if not seenPrompt[t] then
            seenPrompt[t] = true
            table.insert(promptList, t)
        end
    end
    table.insert(lines, "BUTTONS(" .. #btnList .. "): " .. table.concat(btnList, " ;; "))
    table.insert(lines, "PROMPTS(" .. #promptList .. "): " .. table.concat(promptList, " ;; "))
    local report = table.concat(lines, "\n")
    print("[BuildAI Kaitun] SCAN REPORT\n" .. report)
    pcall(function()
        if type(setclipboard) == "function" then setclipboard(report) end
    end)
    lastAction = "scan: " .. #btnList .. " tombol, " .. #promptList .. " prompt (report di-copy)"
end)

local minBtn = Instance.new("TextButton")
minBtn.Size = UDim2.new(0, 28, 0, 28)
minBtn.Position = UDim2.new(1, -62, 0, 4)
minBtn.BackgroundColor3 = Color3.fromRGB(52, 56, 68)
minBtn.BorderSizePixel = 0
minBtn.Text = "-"
minBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
minBtn.Font = Enum.Font.GothamBold
minBtn.TextSize = 16
minBtn.Parent = frame
local minimized = false
minBtn.Activated:Connect(function()
    minimized = not minimized
    body.Visible = not minimized
    status.Visible = not minimized
    frame.Size = UDim2.new(0, 248, 0, minimized and 38 or 392)
end)

local closeBtn = Instance.new("TextButton")
closeBtn.Size = UDim2.new(0, 28, 0, 28)
closeBtn.Position = UDim2.new(1, -30, 0, 4)
closeBtn.BackgroundColor3 = Color3.fromRGB(150, 45, 45)
closeBtn.BorderSizePixel = 0
closeBtn.Text = "X"
closeBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
closeBtn.Font = Enum.Font.GothamBold
closeBtn.TextSize = 14
closeBtn.Parent = frame
closeBtn.Activated:Connect(function()
    alive = false
    gui:Destroy()
end)

-- Drag (sentuh + mouse, hanya UI sendiri, tanpa emulasi input)
local dragging, dragStart, frameStart = false, nil, nil
title.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.Touch
        or input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging = true
        dragStart = input.Position
        frameStart = frame.Position
    end
end)
title.InputChanged:Connect(function(input)
    if dragging and (input.UserInputType == Enum.UserInputType.Touch
        or input.UserInputType == Enum.UserInputType.MouseMovement) then
        local delta = input.Position - dragStart
        frame.Position = UDim2.new(
            frameStart.X.Scale, frameStart.X.Offset + delta.X,
            frameStart.Y.Scale, frameStart.Y.Offset + delta.Y)
    end
end)
title.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.Touch
        or input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging = false
    end
end)

refreshToggles()

if game.PlaceId ~= EXPECTED_PLACE_ID then
    lastAction = "PERINGATAN PlaceId beda (" .. tostring(game.PlaceId)
        .. "), ini bukan Build an AI dog go brrrrr?"
    print("[BuildAI Kaitun] " .. lastAction)
end

----------------------------------------------------------------------
-- Loop utama
----------------------------------------------------------------------

task.spawn(function()
    while alive do
        local ok, err = pcall(function()
            cashCache = readCash() or cashCache
            local done = detectStage()
            status.Text = stageText .. "\n" .. lastAction

            if done then
                Config.Kaitun = false
                refreshToggles()
                lastAction = "TAMAT: Gen 11 Galaxy Brain shipped. Kaitun berhenti."
                status.Text = stageText .. "\n" .. lastAction
                print("[BuildAI Kaitun] " .. lastAction)
                return
            end

            if not Config.Kaitun then return end

            if Config.AntiAFK and os.clock() - lastJump > 720 then
                lastJump = os.clock()
                local hum = getHumanoid()
                if hum then hum.Jump = true end
            end

            -- Urutan: prompt penting (fix/build/power) dulu, lalu tombol
            -- GUI (training/beli/progresi), baru prompt sisa & objek klik.
            -- 1 aksi per siklus biar tidak kacau.
            if promptAction(47) then return end
            if guiAction() then return end
            if promptAction(999) then return end
            if detectorAction() then return end
            if codesAction() then return end
            if menuAction() then return end
            lastAction = "nunggu (training jalan / cash ngumpul / menu rotasi)"
        end)
        if not ok then
            lastAction = "error siklus: " .. tostring(err)
            print("[BuildAI Kaitun] " .. lastAction)
        end
        task.wait(Config.CycleDelay)
    end
end)

print("[BuildAI Kaitun] v1.0 jalan. Kaitun=" .. tostring(Config.Kaitun)
    .. " PlaceId=" .. tostring(game.PlaceId))
