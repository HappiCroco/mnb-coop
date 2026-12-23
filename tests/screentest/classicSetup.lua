-- The ready room's settings for a Classic battle, in the real game, alone: picks MAP (2-4), DIFF (1-3) and TYPE (1-2)
-- with the arrows, starts, and takes pictures along the fighting ground.
--   STEPS_FILE=<this> STEPS=setup MAP=3 lovec <stage>   (a SLOT each to run several side by side)
return function(T)
    local M, check, seconds = T.coop, T.check, T.seconds
    local function env(name) return tonumber(os.getenv(name)) or 1 end
    T.ORDER[1] = "setup"
    function T.STEPS.setup()
        T.toLobby()
        local s = M.profile.settings -- (the last run's are remembered)
        s.classicType, s.classicMap, s.classicDiff = 1, 1, 1
        T.clickOn("coopTab_classic")
        T.rested()
        T.clickOn("mnb2SubDeploy1")
        T.rested()
        check(menuPage == M.lobby.getRoomPage(), "alone: the ready room opens")
        for k, n in ipairs({ env("TYPE"), env("MAP"), env("DIFF") }) do
            for _ = 2, n do T.clickOn("coopSetNext" .. k) T.rested() end
        end
        T.move(250, 527)
        T.shot("room")
        T.clickOn("coopRoomStart")
        T.untilTrue("the battle", 15, function() return player.gameState == 0 end)
        local c = player.coopClassic
        check(c and c.type == env("TYPE") and c.map == env("MAP") and c.diff == env("DIFF"), "the battle has the pick")
        check(M.defense.on == (env("TYPE") == 1), "defending the middle or not")
        local from, to = env("TYPE") == 1 and 3500 or 700, env("TYPE") == 1 and 9100 or 6300
        local function count(list, what)
            local n = 0
            for _, e in ipairs(list) do if e.x > from and e.x < to and (not what or tostring(e.name):match(what)) then n = n + 1 end end
            return n
        end
        T.say(("trees %d (all %d), houses %d, ruins %d, fences %d, rocks %d"):format(count(player.forest), #player.forest,
            count(player.buildings), count(player.deco, "^ruins%d"), count(player.placeables, "^fence"), count(player.rocks)))
        local foe = 0
        for _, t in ipairs(player.deployedTroops) do if t.faction == "axis" then foe = foe + 1 end end
        T.say("enemies at the start: " .. foe .. ", waves x" .. M.defense.waveScale())
        seconds(2)
        local mid = env("TYPE") == 1 and M.defense.radarX - 640 or 0
        for i, x in ipairs(env("TYPE") == 1 and { mid, mid - 1280, mid + 1280 } or { 0, 1280, 2560 }) do
            player.masterScreenx, player.screenx = x, x
            T.frames(3)
            player.masterScreenx, player.screenx = x, x
            T.shot("ground" .. i)
        end
        -- a wave, and half a minute of it
        local before = #player.deployedTroops
        spawnMNB2Wave()
        T.say("a wave: " .. #player.deployedTroops - before .. " men")
        local fps, t0 = 0, love.timer.getTime()
        while love.timer.getTime() - t0 < 20 do T.frames(1) fps = fps + 1 end
        T.say("frames a second: " .. math.floor(fps / 20))
    end
end
