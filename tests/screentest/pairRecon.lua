-- two real games with cheeki's Recon (coop_recon.lua): the host picks a patrol, both pick a landing zone, two Hueys
-- fly in, the teammate uses his radio, everyone is flown out and both read a report of their own.
-- Recon is not ours: it is read from QuarterMaster's library (RECON_DIR), never copied here.
--   MODS=mnb-coop,happi-fixes,nono-lens  QM_DUMP=<built with recon's folder too>  STEPS=reconhost / STEPS=reconjoin
local PORT = 47987
local DIR = os.getenv("RECON_DIR") or "D:/Games/QuarterMaster/qm-data/workspace/library/recon/0.70.0"
local list = io.popen('dir /b /s "' .. DIR:gsub("/", "\\") .. '\\assets"')
for line in list:lines() do
    local path = line:gsub("\r", "")
    local name, ext = path:match("([^\\]+)%.(%w+)$")
    if name and (ext == "png" or ext == "wav" or ext == "mp3") and rawget(_G, name) == nil then
        local f = io.open(path, "rb")
        local data = love.filesystem.newFileData(f:read("*a"), name .. "." .. ext)
        f:close()
        local ok, v = pcall(function()
            return ext == "png" and love.graphics.newImage(data) or love.audio.newSource(data, "static")
        end)
        if ok then _G[name] = v end
    end
end
list:close()
assert(loadfile(DIR .. "/recon.lua"))("recon_qm")

return function(T)
    local M, check, seconds, untilTrue = T.coop, T.check, T.seconds, T.untilTrue
    local net, battle, recon = M.net, M.battle, M.recon
    for i, name in ipairs({ "reconhost", "reconjoin", "latehost", "latejoin" }) do T.ORDER[i] = name end
    local function D(name) return recon._.get(name) end
    local function say(...) io.stdout:write("  " .. string.format(...) .. "\n") end

    -- a click the way the window gives it: through love.handlers
    local function clickAt(x, y)
        T.move(x, y)
        love.handlers.mousepressed(x, y, 1, false, 1)
        T.frames(2)
        love.handlers.mousereleased(x, y, 1, false, 1)
        T.frames(2)
    end
    local function key(k)
        love.handlers.keypressed(k, k, false)
        T.frames(2)
    end
    -- the clearing nearest to a place, clicked on the mission's map
    local function pickLZ(x, y)
        local J, MAP, R = D("JUNGLE"), D("MAP"), D("R")
        local lx, ly = J.findLZ(x, y)
        clickAt(MAP.gx + lx / R.mapW * MAP.size, MAP.gy + ly / R.mapH * MAP.size)
        return lx, ly
    end
    -- three Rangers, one with a radio (Recon asks for it)
    local function pack()
        local squad = D("squad")
        squad.roster(player)
        squad.addItem(squad.deployment(player)[1], "radio")
    end
    local function men(seat)
        local out = {}
        for _, t in ipairs(player.deployedTroops) do if t.playerControlled == 1 and t.coopSeat == seat then out[#out + 1] = t end end
        return out
    end
    local function look(x, y)
        x, y = D("ZOOM").clampCam(x - 640, y - 360)
        player.masterScreenx, player.masterScreeny, player.screenx, player.screeny = x, y, x, y
        T.frames(20)
    end
    local function heli(seat)
        if seat == 1 and not recon._.bags()[2] then return D("HELI") end
        local home = recon._.seat()
        recon._.use(seat)
        local h = {}
        for k, v in pairs(D("HELI")) do if type(v) ~= "function" then h[k] = v end end
        recon._.use(home)
        return h
    end
    local function complaints()
        local n = 0
        for _, l in ipairs(T.log) do
            l = tostring(l)
            if l:find("%.lua:%d+:") or l:find("[Recon]", 1, true) and l:lower():find("error") then
                n = n + 1
                if n <= 12 then say("said: %s", l:sub(1, 260)) end
            end
        end
        check(n == 0, "no errors in the log: " .. n)
    end

    function T.STEPS.reconhost()
        T.toLobby()
        check(recon.ready() == true, "Recon is found and supported")
        T.shot("recon-lobby")
        check(net.hostGame(PORT, false), "hosting")
        untilTrue("the teammate", 60, function() return net.playerCount() == 2 end)
        T.clickOn("coopRecon")
        T.rested()
        check(menuPage == 1, "RECON opens Recon's table")
        T.shot("recon-table-host")
        local desk, R, BOARD = D("desk"), D("R"), D("BOARD")
        pack()
        local m = BOARD.get(player).missions[1]
        m.kind, m.goal, m.seed = "recon", 1, 77
        R.selMission, R.objective = m, { kind = m.kind, goal = m.goal, name = m.name, seed = m.seed }
        D("JUNGLE").ensurePlan()
        desk.screen = "deploy"
        seconds(1)
        T.shot("recon-pick-host")
        local ax, ay = pickLZ(4000, 6000)
        seconds(0.5)
        T.shot("recon-waiting-host")
        untilTrue("the patrol", 60, function() return D("session") ~= nil end)
        seconds(3)
        check(recon.on and #recon._.seats() == 2, "a patrol of two players")
        check(#men(1) == 3 and #men(2) == 3, ("three Rangers each: %d and %d"):format(#men(1), #men(2)))
        check(heli(1).active and heli(2).active and #heli(1).troops == 3 and #heli(2).troops == 3, "two Hueys, three men in each")
        T.shot("recon-host-air")
        untilTrue("both landed", 60, function() return #heli(1).troops == 0 and #heli(2).troops == 0 end)
        seconds(1)
        local a, b = men(1)[1], men(2)[1]
        check(math.abs(a.x - ax) < 500 and math.abs(b.x - 9000) < 1600, ("each at his own landing zone: %d and %d"):format(a.x, b.x))
        local alarm = recon._.alarm()
        check((alarm[1] or 0) > 0 and (alarm[2] or 0) > 0, "each Huey was heard where it landed")
        look(a.x, a.y)
        T.shot("recon-host-ground")
        untilTrue("his radio is open here", 60, function() recon._.use(2) local o = D("RADIO").open recon._.use(1) return o end)
        check(not D("RADIO").open, "mine is closed")
        untilTrue("his men walk where he said", 30, function()
            local t = men(2)[1]
            return t and math.abs(t.targetx - t.x) + math.abs(t.targety - t.y) > 60 or recon.testWalked
        end)
        -- quiet for him, loud for me
        alarm[1], alarm[2] = 0, 0
        D("squad").QRF.explosion(a.x, a.y)
        check(alarm[1] > 0 and alarm[2] == 0, "a blast next to me doesn't give him away")
        seconds(4)
        say("fps %d, state %d bytes last", love.timer.getFPS(), recon.lastBytes or 0)
        -- home: both call their Hueys
        untilTrue("the sky is empty", 60, function() return not heli(1).active and not heli(2).active end)
        for k = 1, 2 do
            recon._.use(k)
            D("HELI").call(player, "extract")
        end
        recon._.use(1)
        for k = 1, 2 do
            recon._.use(k)
            local lz = D("R").mainLZ
            recon._.use(1)
            for _, t in ipairs(men(k)) do t.x, t.y, t.targetx, t.targety, t.health = lz.x, lz.y, lz.x, lz.y, 100 end
        end
        seconds(12)
        T.shot("recon-host-pickup")
        untilTrue("the patrol is over", 150, function() return D("session") == nil end)
        seconds(2)
        T.shot("recon-host-report")
        check(D("desk").screen == "report" and D("REPORT").cur.success == true, "my report: a success")
        seconds(5)

        -- a second patrol, on foot: a fight, trees falling, and the teammate leaves half way
        desk.screen = nil
        seconds(1)
        m = BOARD.get(player).missions[1]
        m.kind, m.goal, m.seed = "wire", 1, 4242
        R.selMission, R.objective = m, { kind = m.kind, goal = m.goal, name = m.name, seed = m.seed }
        D("JUNGLE").ensurePlan()
        desk.screen = "deploy"
        seconds(1)
        pickLZ(6000, 6000)
        untilTrue("the second patrol", 60, function() return D("session") ~= nil and recon.on end)
        seconds(3)
        check(#men(1) == 3 and #men(2) == 3 and not heli(2).active, "six men on foot")
        a = men(1)[1]
        check(math.abs(a.x - men(2)[1].x) + math.abs(a.y - men(2)[1].y) < 600, "side by side")
        look(a.x, a.y)
        T.shot("recon-foot-host")
        local squad, J = D("squad"), D("JUNGLE")
        squad.VC.spawnGroup(a.x + 350, a.y - 250, 4, false, { a.x, a.y })
        local before = 0
        for _, o in ipairs(J.canopy) do if o.dead then before = before + 1 end end
        local near = {}
        for _, o in ipairs(J.canopy) do
            local d = (o.x - a.x) ^ 2 + (o.y - a.y) ^ 2
            if not o.dead and d < 450 ^ 2 and d > 280 ^ 2 and o.x < a.x then near[#near + 1] = o end
        end
        for i = 1, 4 do createExplosion("artyExplosion", near[i].x + 5, near[i].y + 5) end
        untilTrue("his radio is on", 30, function() recon._.use(2) local on = D("RADIO").mode recon._.use(1) return on ~= 1 end)
        seconds(6)
        local fell, foes = -before, 0
        for _, o in ipairs(J.canopy) do if o.dead then fell = fell + 1 end end
        for _, t in ipairs(player.deployedTroops) do if t.faction ~= "allied" then foes = foes + 1 end end
        say("trees felled %d, enemies %d, fps %d, state %d bytes last", fell, foes, love.timer.getFPS(), recon.lastBytes or 0)
        T.shot("recon-fight-host")
        untilTrue("he left the patrol", 60, function() return recon.gone[2] end)
        check(net.playerCount() == 2 and #men(2) == 0 and #men(1) > 3, "still in the lobby, his men are mine: " .. #men(1))
        T.shot("recon-left-host")
        untilTrue("he left", 60, function() return net.playerCount() == 1 end)
        seconds(2)
        check(#men(2) == 0 and D("session") ~= nil, "his men are mine now, the patrol goes on")
        D("session").aborted = true
        recon._.set("pendingLeave", true)
        untilTrue("home", 20, function() return D("session") == nil end)
        seconds(2)
        check(player.gameState ~= 0 and rawget(D("R"), "tension") ~= nil, "Recon is itself again")
        complaints()
        net.leave()
        seconds(1)
    end

    -- STEPS=latehost / latejoin: the host is on a patrol of his own when the teammate connects; then he ends it from
    -- Recon's own question, which stops its clock
    function T.STEPS.latehost()
        T.toLobby()
        check(net.hostGame(PORT + 1, false), "hosting")
        T.clickOn("coopRecon")
        T.rested()
        local R, BOARD = D("R"), D("BOARD")
        pack()
        local m = BOARD.get(player).missions[1]
        m.kind, m.goal, m.seed = "recon", 1, 99
        R.selMission, R.objective = m, { kind = m.kind, goal = m.goal, name = m.name, seed = m.seed }
        D("JUNGLE").ensurePlan()
        D("desk").screen = "deploy"
        seconds(0.5)
        pickLZ(6000, 6000)
        untilTrue("the patrol", 20, function() return D("session") ~= nil end)
        check(not recon.on and #player.deployedTroops >= 4, "alone: Recon as it is, four men")
        untilTrue("the teammate", 90, function() return net.playerCount() == 2 end)
        untilTrue("open to all", 5, function() return recon.on end)
        seconds(12)
        -- (these steps stand still with Recon's clock: the answer comes from the drawing)
        local draw, t, heard = love.draw, love.timer.getTime(), 0
        love.draw = function(...)
            draw(...)
            if t and love.timer.getTime() - t > 4 then
                t = nil
                heard = net.playerCount()
                R.leaveDecision("leave")
                pause = 0
            end
        end
        D("session").confirmLeave = true
        pause = 1
        T.frames(2)
        check(heard == 2, "still connected behind the question")
        untilTrue("home", 20, function() return D("session") == nil end)
        complaints()
        seconds(4)
        net.leave()
        seconds(1)
    end

    function T.STEPS.latejoin()
        T.toLobby()
        pack()
        local real, days = player, player.reconDays
        seconds(25)
        net.join("127.0.0.1:" .. PORT + 1)
        untilTrue("watching", 60, function() return recon.watching end)
        seconds(2)
        check(#men(1) == 4 and #men(2) == 0, "the host's four men, none of mine")
        look(men(1)[1].x, men(1)[1].y)
        T.shot("recon-late-mate")
        untilTrue("over", 60, function() return not battle.viewing end)
        seconds(1)
        check(player == real and player.reconDays == days and D("session") == nil, "nothing of mine changed")
        complaints()
    end

    function T.STEPS.reconjoin()
        T.toLobby()
        check(recon.ready() == true, "Recon is found and supported")
        pack()
        local days = player.reconDays
        seconds(2)
        net.join("127.0.0.1:" .. PORT)
        untilTrue("in the lobby", 60, function() return net.role == "client" end)
        untilTrue("the host's mission", 60, function() return recon.brief ~= nil end)
        seconds(0.5)
        check(D("desk").screen == "deploy", "his mission's map is open")
        T.shot("recon-pick-mate")
        local real = player
        pickLZ(9000, 6000)
        untilTrue("watching", 60, function() return recon.watching end)
        seconds(2)
        T.shot("recon-mate-air")
        untilTrue("my Huey unloads", 60, function() return D("HELI").phase == "unload" or D("HELI").phase == "dustoff" end)
        seconds(3)
        local mine = men(2)
        check(#mine == 3 and D("RADIO").open == false, "my three men, my own radio")
        check(math.abs(mine[1].x - 9000) < 1600, "at my own landing zone: " .. math.floor(mine[1].x))
        look(mine[1].x, mine[1].y)
        T.shot("recon-mate-ground")
        key("m")
        T.shot("recon-mate-map")
        key("m")
        -- an order: everyone selected, a click on the ground
        for _, t in ipairs(mine) do t.selected = true end
        clickAt(900, 300)
        seconds(1.5)
        key("r")
        untilTrue("my radio opens", 5, function() return D("RADIO").open end)
        seconds(0.5)
        T.shot("recon-mate-radio")
        seconds(6)
        key("r")
        untilTrue("and closes", 5, function() return not D("RADIO").open end)
        say("fps %d", love.timer.getFPS())
        untilTrue("my Huey is back", 60, function() return D("HELI").active and D("HELI").mission == "extract" end)
        seconds(10)
        look(D("HELI").x, D("HELI").y)
        T.shot("recon-mate-pickup")
        untilTrue("the patrol is over", 150, function() return not battle.viewing end)
        check(player == real, "my own profile again")
        check(player.reconDays == days - 1, ("a day passed: %s to %s"):format(tostring(days), tostring(player.reconDays)))
        seconds(2)
        T.shot("recon-mate-report")
        check(D("desk").screen == "report" and D("REPORT").cur.success == true, "my own report: a success")
        check(#(D("squad").deployment(player)) == 3, "my three Rangers are home")

        D("desk").screen = nil
        untilTrue("the second mission", 60, function() return recon.brief ~= nil end)
        seconds(0.5)
        local kit = D("squad").deployment(player)[1]
        if D("squad").kitCount(kit, "radio") == 0 then D("squad").addItem(kit, "radio") end
        pickLZ(6000, 6000)
        untilTrue("watching again", 60, function() return recon.watching end)
        seconds(4)
        mine = men(2)
        look(mine[1].x, mine[1].y)
        T.shot("recon-foot-mate")
        key("r")
        untilTrue("my radio opens", 5, function() return D("RADIO").open end)
        -- its right switch, by a click of mine
        local RADIO = D("RADIO")
        local hit = RADIO.HIT.mode
        local x, y = RADIO.rp(hit[1] + hit[3] / 2, hit[2] + hit[4] / 2)
        clickAt(x, y)
        untilTrue("switched on", 5, function() return D("RADIO").mode == 2 end)
        seconds(3)
        T.shot("recon-fight-mate")
        local fell = 0
        for _, i in pairs(recon._.come().meta.dead or {}) do if i then fell = fell + 1 end end
        check(fell > 0, "the trees that fell are down here too: " .. fell)
        seconds(4)
        local roster, day, pass = D("squad").deployment(real), real.reconDays, D("squad").passDay
        D("squad").passDay = function(...) io.stdout:write(debug.traceback("a day passed here") .. "\n") return pass(...) end
        battle.stopView("you left the battle; you'll join the host's next one") -- (the Esc menu's own)
        seconds(3)
        check(net.role == "client" and not battle.viewing and D("session") == nil, "back in the lobby, still connected")
        net.leave()
        seconds(2)
        local home = 0
        for _, d in ipairs(roster) do if (d.dead or 0) == 0 and not d.reconMIA then home = home + 1 end end
        check(player == real and D("session") == nil and home == 3 and player.reconDays == day,
            ("left: my Rangers are at base, no day passed: %d men, day %s to %s"):format(home, tostring(day), tostring(player.reconDays)))
        T.shot("recon-left")
        complaints()
    end
end
