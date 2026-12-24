-- two real games landing on Omaha: how long the way in takes until the boats go, what each window shows meanwhile,
-- and each player's own scroll speed and roof fade.   STEPS=omahahost / STEPS=omahajoin (see pairItems.lua)
local PORT = 47981
return function(T)
    local M, check, seconds, untilTrue = T.coop, T.check, T.seconds, T.untilTrue
    local net, battle, campaign = M.net, M.battle, M.campaign
    T.ORDER[1], T.ORDER[2] = "omahahost", "omahajoin"
    local function say(...) io.stdout:write("  " .. string.format(...) .. "\n") end

    function T.STEPS.omahahost()
        player.scrollSpeed, player.fadeTimer = 120, 300
        T.toLobby()
        check(net.hostGame(PORT, false), "hosting")
        untilTrue("the teammate", 60, function() return net.playerCount() == 2 end)
        T.clickOn("coopTab_campaign")
        T.rested()
        seconds(3) -- (the teammate's roster)
        check(player.scrollSpeed == 120 and player.fadeTimer == 300, "my scroll speed and roof fade in the co-op campaign")
        T.clickOn("coopDeploy")
        T.rested()
        untilTrue("READY", 30, function() return net.allReady() end)
        check(not net.op.hardcore, "Hardcore D-Day is off")
        T.shot("omaha-room-off")
        local hard = os.getenv("HARDCORE") ~= "0"
        if hard then
            T.clickOn("coopHardcore")
            T.frames(3)
            check(net.op.hardcore and not net.allReady(), "on, and the READY is taken back")
            T.shot("omaha-room-on")
            untilTrue("READY again", 30, function() return net.allReady() end)
        end
        T.rested()
        T.clickOn("coopRoomStart")
        untilTrue("the battle", 20, function() return player.gameState == 0 end)
        check(player.gainz == 1 and player.landed == 0 and player.hardcoreDDay == (hard and 1 or 0), "Omaha, from the sea")
        local start, last, seen = love.timer.getTime(), nil, {}
        untilTrue("Troops ready?", 60, function()
            local step = player.beachFade
            if step ~= last then
                last, seen[step] = step, true
                say("step %d at %.1f s", step, love.timer.getTime() - start)
            end
            return step == -7
        end)
        check(not seen[-2] and not seen[-4] and not seen[-5] and not seen[-6], "neither question, nor the wait after it")
        check(love.timer.getTime() - start < 11, "right after the title card")
        seconds(6)
        check(player.beachFade == -7, "and it waits there: " .. player.beachFade)
        -- the game's brief, and back to the question by itself
        T.clickOn("diffSelect5")
        T.frames(3)
        check(player.beachFade == -8, "the brief")
        untilTrue("back from it", 25, function() return player.beachFade == -7 end)
        check(player.learning == 0 and player.shuffleMaps == 0, "war, in order")
        T.frames(3)
        T.shot("omaha-ready-host")
        seconds(2)
        T.clickOn("diffSelect6")
        T.frames(3)
        check(player.beachFade == -9, "to the front of the boats")
        seconds(3)
        check(player.beachFade == -9, "nothing left over from the questions moves it on: " .. player.beachFade)
        T.shot("omaha-front-host")
        for _, t in ipairs(player.deployedTroops) do
            if t.playerControlled == 1 then t.x, t.targetx = t.x + 260, t.x + 260 end
        end
        untilTrue("the boats go", 20, function() return player.beachFade <= -11 end)
        seconds(8)
        T.shot("omaha-in-host")
        untilTrue("ashore", 90, function() return player.landed == 1 end)
        seconds(3)
        local n, skill = 0, 0
        for _, t in ipairs(player.deployedTroops) do if t.faction == "axis" and t.dead ~= 1 then n, skill = n + 1, skill + t.skill end end
        say("ashore: %d Germans, skill %.1f on average, %d vehicles", n, skill / math.max(1, n), #player.deployedVehicles)
        T.shot("omaha-ashore-host")
        seconds(25)
        local alive = 0
        for _, t in ipairs(player.deployedTroops) do if t.playerControlled == 1 and t.dead ~= 1 then alive = alive + 1 end end
        say("25 s later: %d of ours alive, fps %d", alive, love.timer.getFPS())
        T.shot("omaha-later-host")
        net.leave()
        seconds(1)
    end

    function T.STEPS.omahajoin()
        player.scrollSpeed, player.fadeTimer = 80, 30
        T.toLobby()
        seconds(2)
        net.join("127.0.0.1:" .. PORT)
        untilTrue("in the lobby", 60, function() return net.role == "client" end)
        untilTrue("the ready room", 60, function() return T.find("coopRoomReady") ~= nil end)
        T.rested()
        T.clickOn("coopRoomReady")
        if os.getenv("HARDCORE") ~= "0" then
            untilTrue("Hardcore D-Day, turned on by the host", 30, function() return net.op and net.op.hardcore end)
            T.rested()
            check(T.find("coopHardcore") == nil and not net.myReady(), "not mine to turn off, and I have to be ready again")
            T.move(190, 600)
            T.shot("omaha-room-mate")
            T.clickOn("coopRoomReady")
        end
        untilTrue("watching", 40, function() return battle.viewing end)
        check(player.scrollSpeed == 80 and player.fadeTimer == 30, "my own scroll speed and roof fade, not the host's: "
            .. tostring(player.scrollSpeed) .. " " .. tostring(player.fadeTimer))
        untilTrue("Troops ready?", 60, function() return player.beachFade == -7 end)
        T.frames(3)
        T.shot("omaha-ready-mate")
        seconds(1)
        check(player.scrollSpeed == 80 and player.fadeTimer == 30, "still mine")
        untilTrue("the host leaves", 180, function() return net.role ~= "client" end)
        seconds(1)
        check(player.scrollSpeed == 80, "and mine at home")
    end
end
