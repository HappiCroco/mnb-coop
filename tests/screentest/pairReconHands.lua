-- two real games in Recon, what the teammate does with their own hands (players, 2026-12-27: teammates can't search or
-- knife, and selection boxes stay on screen): a drag box, a knife takedown, a body searched, a click that is only a move.
-- Run like pairRecon.lua (its header), STEPS=handshost / STEPS=handsjoin.
local PORT = 47988
local base = assert(loadfile((os.getenv("COOP_DIR") or "D:/URB Game Systems/Mud and Blood/GitHub/published/mnb-coop") .. "/tests/screentest/pairRecon.lua"))()

return function(T)
    base(T) -- (Recon itself is loaded there; its own steps run only when asked for)
    local M, check, seconds, untilTrue = T.coop, T.check, T.seconds, T.untilTrue
    local net, battle, recon = M.net, M.battle, M.recon
    T.ORDER[#T.ORDER + 1] = "handshost"
    T.ORDER[#T.ORDER + 1] = "handsjoin"
    local function D(name) return recon._.get(name) end
    local function say(...) io.stdout:write("  " .. string.format(...) .. "\n") io.stdout:flush() end
    local function click(x, y, b)
        T.move(x, y)
        love.handlers.mousepressed(x, y, b or 1, false, 1)
        T.frames(2)
        love.handlers.mousereleased(x, y, b or 1, false, 1)
        T.frames(3)
    end
    local function pickLZ(x, y)
        local J, MAP, R = D("JUNGLE"), D("MAP"), D("R")
        local lx, ly = J.findLZ(x, y)
        click(MAP.gx + lx / R.mapW * MAP.size, MAP.gy + ly / R.mapH * MAP.size)
    end
    local function pack()
        local squad = D("squad")
        squad.roster(player)
        local men = squad.deployment(player)
        squad.addItem(men[1], "radio")
        for i = 1, 3 do squad.addItem(men[i], "knife") end
    end
    local function men(seat)
        local out = {}
        for _, t in ipairs(player.deployedTroops) do if t.playerControlled == 1 and t.coopSeat == seat then out[#out + 1] = t end end
        return out
    end
    local function look(x, y)
        x, y = D("ZOOM").clampCam(x - 640, y - 360)
        player.masterScreenx, player.masterScreeny, player.screenx, player.screeny = x, x, y, y
        player.masterScreenx, player.screenx, player.masterScreeny, player.screeny = x, x, y, y
        T.frames(20)
    end
    local function screen(t) return t.x - player.screenx, t.y - player.screeny end
    local function foe(by) -- the living enemy right beside him
        for _, t in ipairs(player.deployedTroops) do
            if t.faction ~= "allied" and (t.dead or 0) == 0 and (t.health or 0) > 0 and by and (t.x - by.x) ^ 2 + (t.y - by.y) ^ 2 < 90 ^ 2 then return t end
        end
    end

    function T.STEPS.handshost()
        T.toLobby()
        check(net.hostGame(PORT, false), "hosting")
        untilTrue("the teammate", 90, function() return net.playerCount() == 2 end)
        T.clickOn("coopRecon")
        T.rested()
        local R, BOARD = D("R"), D("BOARD")
        pack()
        local m = BOARD.get(player).missions[1]
        m.kind, m.goal, m.seed = "wire", 1, 4242 -- (on foot)
        R.selMission, R.objective = m, { kind = m.kind, goal = m.goal, name = m.name, seed = m.seed }
        D("JUNGLE").ensurePlan()
        D("desk").screen = "deploy"
        seconds(1)
        pickLZ(6000, 6000)
        untilTrue("the patrol", 60, function() return D("session") ~= nil and recon.on end)
        seconds(3)
        -- the host's own drags, at both zooms: no box stays behind
        local function drag(label)
            local a = men(1)[1]
            look(a.x, a.y)
            T.move(400, 200)
            love.handlers.mousepressed(400, 200, 1, false, 1)
            for i = 1, 6 do T.move(400 + i * 60, 200 + i * 45) T.frames(2) end
            T.shot("host-box-dragging-" .. label)
            love.handlers.mousereleased(760, 470, 1, false, 1)
            T.frames(5)
            T.move(150, 150)
            T.frames(10)
            T.shot("host-box-after-" .. label)
            say("%s: zoom %s, selecting %s", label, tostring(D("ZOOM").z), tostring(rawget(_G, "selecting")))
            check(not rawget(_G, "selecting"), "host, " .. label .. ": no box left behind")
        end
        drag("plain")
        for _ = 1, 2 do love.handlers.wheelmoved(0, -1) T.frames(5) end
        seconds(1)
        drag("zoomed-out")
        for _ = 1, 4 do love.handlers.wheelmoved(0, 1) T.frames(5) end
        seconds(1)
        drag("zoomed-in")
        for _ = 1, 2 do love.handlers.wheelmoved(0, -1) T.frames(5) end
        seconds(1)
        local hers = men(2)[1]
        for i = #player.deployedTroops, 1, -1 do if player.deployedTroops[i].faction ~= "allied" then table.remove(player.deployedTroops, i) end end
        -- one enemy just ahead of her man, his back to him
        D("squad").VC.spawnGroup(hers.x + 45, hers.y, 1, false, { hers.x + 45, hers.y })
        local e -- (the only one: the others were just taken away, and this one is put in place below)
        for _, t in ipairs(player.deployedTroops) do if t.faction ~= "allied" then e = t end end
        check(e ~= nil and hers.reconKnife, "an enemy, and a knife on her man")
        local ex, ey = hers.x + 45, hers.y
        -- footprints and a building beside her man, both already seen
        local squad = D("squad")
        local track = squad.EnemyTracks.add(player, { x = hers.x, y = hers.y + 40, rotation = 0, trackName = "a test", faction = "axis" })
        track.spotted = true
        local site = squad.STRUCT.addSite(player, squad.STRUCT.KINDS.cache, hers.x - 45, hers.y - 10, 0) -- (within a man's reach of it: 60 px)
        site.spotted = true
        local hx, hy = hers.x, hers.y
        local try = recon.tryClick
        if os.getenv("NOFIX") then try = function() return false end end -- (to see the bug: the host takes it as a walk)
        recon.tryClick = function(o)
            local took = try(o)
            say("her click b%s at %d,%d with %d men: enemy at %d,%d, her man at %d,%d, took %s", tostring(o.button), o.x, o.y, #o.ids, e.x, e.y, hers.x, hers.y, tostring(took))
            return took
        end
        local until_ = love.timer.getTime() + 45
        untilTrue("her knife", 40, function()
            if (e.dead or 0) ~= 0 or (e.health or 0) <= 0 then return true end
            e.x, e.y, e.targetx, e.targety, e.rotation = ex, ey, ex, ey, -math.pi / 2
            if e.vc then e.vc.mode = "idle" end
            local a = recon._.alarm()
            a[1], a[2] = 0, 0
            return love.timer.getTime() > until_
        end)
        check((e.dead or 0) ~= 0 or (e.health or 0) <= 0, "her takedown killed him")
        if (e.dead or 0) == 0 and (e.health or 0) > 0 then -- (so the body is there to search all the same)
            e.health = -1
            death(e)
        end
        untilTrue("her search", 40, function()
            local a = recon._.alarm()
            a[1], a[2] = 0, 0
            for _, b in ipairs(D("squad").STRUCT.bodies or {}) do if b.searched then return true end end
            return false
        end)
        local rep = recon.onClientMessage
        recon.onClientMessage = function(seat, msg)
            if msg.k == "in" then
                local hm = men(2)[1]
                say("host hears %s b%s with %d men, her man %d,%d, job %s", tostring(msg.a), tostring(msg.b), #(msg.ids or {}), hm.x, hm.y, tostring(recon._.bags()[2] and recon._.bags()[2].SPOT and recon._.bags()[2].SPOT.job ~= nil))
            end
            return rep(seat, msg)
        end
        local function searched(what, o)
            untilTrue("her search of " .. what, 40, function()
                local a = recon._.alarm()
                a[1], a[2] = 0, 0
                return o.searched
            end)
            check(o.searched, "she searched " .. what)
        end
        searched("the footprints", track)
        searched("the building", site)
        T.shot("hands-host")
        untilTrue("they are done", 90, function() return net.playerCount() == 1 end)
        D("session").aborted = true
        recon._.set("pendingLeave", true)
        untilTrue("home", 20, function() return D("session") == nil end)
    end

    function T.STEPS.handsjoin()
        T.toLobby()
        pack()
        seconds(2)
        net.join("127.0.0.1:" .. PORT)
        untilTrue("the host's mission", 90, function() return recon.brief ~= nil end)
        seconds(0.5)
        pickLZ(6200, 6000)
        untilTrue("watching", 60, function() return recon.watching end)
        seconds(3)
        local mine = men(2)
        local a = mine[1]
        look(a.x, a.y)
        -- a box dragged round them, then the mouse somewhere else
        local x, y = screen(a)
        T.move(x - 140, y - 140)
        love.handlers.mousepressed(x - 140, y - 140, 1, false, 1)
        for i = 1, 6 do T.move(x - 140 + i * 45, y - 140 + i * 45) T.frames(2) end
        T.shot("hands-box-dragging")
        love.handlers.mousereleased(x + 130, y + 130, 1, false, 1)
        T.frames(5)
        T.move(200, 200)
        T.frames(10)
        T.shot("hands-box-after")
        local n = 0
        for _, t in ipairs(mine) do if t.selected == true or t.selected == 1 then n = n + 1 end end
        check(n > 0, "the box selected my men: " .. n)
        check(not rawget(_G, "selecting"), "no box left on the screen: " .. tostring(rawget(_G, "selecting")))
        -- the knife: a right click on him
        untilTrue("the enemy beside my man", 40, function() return foe(a) ~= nil end)
        seconds(2)
        local e = foe(a)
        for _, t in ipairs(mine) do t.selected = t == a end
        x, y = screen(e)
        T.shot("hands-knife")
        say("right click at %d,%d (my man at %d,%d), prompt %s, covert %s", x, y, screen(a), select(2, screen(a)), tostring(mousePrompt), tostring(D("squad").STEALTH.covert()))
        click(x, y, 2)
        say("reached the co-op: %s", tostring(recon.reached))
        untilTrue("he is dead", 30, function() return foe(a) == nil end)
        -- his body: a left click on it
        local ST = D("squad").STRUCT
        untilTrue("the body", 20, function() return #(ST.bodies or {}) > 0 end)
        seconds(2)
        local body = ST.bodies[1]
        look(a.x, a.y)
        for _, t in ipairs(mine) do t.selected = false end
        click(body.x - player.screenx, body.y - player.screeny, 1)
        T.shot("hands-search")
        untilTrue("searched", 25, function() local b = ST.bodies[1] return b and b.searched end)
        -- then the footprints (a selected man studies them) and the building (nobody needs selecting)
        seconds(2)
        local function track() -- the host's planted one (the patrol's enemies leave their own)
            for _, o in ipairs(D("R").enemyTracks or {}) do if o.unit == "a test" then return o end end
        end
        local function site()
            for _, s in ipairs(D("squad").STRUCT.live or {}) do if s.def and s.def.name == "weapons cache" and math.abs(s.y - a.y) < 100 and math.abs(s.x - a.x) < 200 then return s end end
        end
        untilTrue("the footprints and the building here too", 10, function() return track() and site() end)
        local function dig(what, o, pick)
            if not check(o ~= nil, what .. " is on my window") then return end
            look(a.x, a.y)
            for _, t in ipairs(mine) do t.selected = pick and t == a or false end
            local function state(when)
                local j = D("squad").SPOT.job
                local m = men(2)[1]
                say("%s %s: man %d,%d (first mine %s) thing %d,%d seen %s searched %s job %s reached %s", what, when, m and m.x or -1, m and m.y or -1,
                    tostring(m == a), o.x, o.y, tostring(o.spotted), tostring(o.searched), j and ("elapsed " .. tostring(j.elapsed)) or "none", tostring(recon.reached))
            end
            state("before")
            click(o.x - player.screenx, o.y - player.screeny, 1)
            state("after")
            T.shot("hands-" .. what)
            seconds(3)
            state("3 s on")
            untilTrue(what .. " searched", 25, function() return o.searched end)
        end
        dig("footprints", track(), true)
        dig("building", site(), false)
        -- and a plain click is still a move
        a = men(2)[1]
        local from = a.targetx
        for _, t in ipairs(men(2)) do t.selected = true end
        click(200, 200, 1)
        seconds(2)
        check(math.abs(men(2)[1].targetx - from) > 60, "a click on open ground still moves them")
        T.shot("hands-move")
        battle.stopView("test over")
        net.leave()
        seconds(1)
    end
end
