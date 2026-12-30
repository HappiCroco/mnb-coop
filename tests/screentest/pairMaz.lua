-- two real games in a co-op Mazocore run (coop_mazocore.lua): the lobby's tile, the game's page, the ready room, the boat, the beach,
-- a field command and Take Charge by the teammate, night and rain on both windows, and the way back to the lobby.
-- (Run like pairItems.lua: STEPS=mazhost and STEPS=mazjoin, without ROLE (that plays the Classic pair first), MODS=mnb-coop.)
local PORT = 47985
return function(T)
    local M, check, seconds, untilTrue = T.coop, T.check, T.seconds, T.untilTrue
    local net, battle, lobby, maz = M.net, M.battle, M.lobby, M.mazocore
    T.ORDER[1], T.ORDER[2] = "mazhost", "mazjoin"

    local function safe() -- nobody of ours falls while the pictures are taken
        for i = 1, player.coopMaz and player.coopMaz.target or 0 do
            local t = player.deployedTroops[i]
            if not t.fallen then t.maxHealth, t.health, t.dead, t.onFire, t.pinned = 5000, 5000, 0, 0, 0 end
        end
    end
    local function hold(s) -- seconds, with everybody kept alive
        local t0 = love.timer.getTime()
        while love.timer.getTime() - t0 < s do safe() T.frames(1) end
    end

    function T.STEPS.mazhost()
        T.toLobby()
        check(net.hostGame(PORT, false), "hosting")
        untilTrue("the teammate", 60, function() return net.playerCount() == 2 end)
        T.rested()
        T.shot("maz-lobby")
        T.clickOn("coopMazocore")
        T.rested()
        check(menuPage == Mazocore.page, "the game's Mazocore page")
        T.shot("maz-page")
        Mazocore.start(false)
        T.rested()
        untilTrue("READY", 30, function() return net.allReady() end)
        T.shot("maz-room")
        T.clickOn("coopRoomStart")
        untilTrue("the run", 30, function() return player.gameState == 0 and maz.active() end)
        hold(3)
        T.shot("maz-boat")
        if player.landed ~= 1 then pcall(bgSlide) end
        local t0 = love.timer.getTime()
        while player.landed ~= 1 and love.timer.getTime() - t0 < 60 do hold(0.5) end
        check(player.landed == 1, "landed")
        for i = 1, 8 do local t = player.deployedTroops[i] t.targetx, t.targety = 1500 + (i % 4) * 60, 130 + i * 55 end
        hold(12)
        player.masterScreenx, player.screenx = 1000, 1000
        for _, t in ipairs(player.deployedTroops) do if t.faction == "axis" then t.detectRange = 0 end end
        Mazocore.addCommand(player, 29, 1)
        Mazocore.addCommand(player, 5, 2)
        Mazocore.addCommand(player, 14, 1)
        local gone = player.deployedTroops[6]
        gone.fallen, gone.health, gone.dead = true, 0, 1
        createGI(player.deployedTroops[5].x + 60, player.deployedTroops[5].y + 20, "")
        local gi = player.deployedTroops[#player.deployedTroops]
        gi.patrolTimer, gi.health, gi.maxHealth = 60, 500, 500
        hold(1)
        T.shot("maz-battle-host")
        untilTrue("Ann's recruit", 40, function() safe() return player.deployedTroops[6] == gi end)
        check(gi.coopSeat == 2 and player.mazocore.commands[29] == 0, "she took charge of him")
        untilTrue("her mortars", 40, function() safe() return player.mazocore.commands[5] == 1 end)
        -- Scrounger on a gun on the ground (a host's crash, 2026-12-29: the gun had no size, and this window draws it)
        player.deco[#player.deco + 1] = { name = "side_k98", x = 1700, y = 500, size = 5.5, rotation = 0 }
        Mazocore.addCommand(player, 34, 1)
        untilTrue("her Scrounger", 40, function() safe() return player.mazocore.commands[34] == 0 end)
        local gun
        for _, l in ipairs(player.lootables) do if l.name == "side_k98" and l.x == 1700 then gun = l end end
        check(gun and gun.size == 8 and gun.life, "the gun is there to pick up, whole")
        hold(1)
        T.shot("maz-scrounger-host")
        -- night, and rain
        player.mazocore.dayNightTime = Mazocore.DayNight.daySeconds + Mazocore.DayNight.fadeSeconds + 5
        local w = player.mazocore.weather
        w.active, w.intensity, w.snowMix, w.snowRoll, w.nextStop, w.wetTime = true, 1, 0, 100, 9999, 0
        hold(3)
        T.shot("maz-night-host")
        hold(6)
        Mazocore.leave()
        T.rested()
        check(menuPage == lobby.getPage() and maz.saved() ~= nil, "saved, back in the lobby")
        T.shot("maz-lobby-saved")
        seconds(3)
    end

    function T.STEPS.mazjoin()
        T.toLobby()
        seconds(2)
        net.join("127.0.0.1:" .. PORT)
        untilTrue("in the lobby", 60, function() return net.role == "client" end)
        untilTrue("the ready room", 60, function() return T.find("coopRoomReady") ~= nil end)
        T.rested()
        T.shot("maz-room-teammate")
        T.clickOn("coopRoomReady")
        untilTrue("watching", 60, function() return battle.viewing and maz.active() end)
        seconds(3)
        T.shot("maz-boat-teammate")
        untilTrue("the stash", 120, function() return player.mazocore and (player.mazocore.commands[29] or 0) > 0 end)
        check(#M.squad.slotsOf(2) >= 3, "my men: " .. #M.squad.slotsOf(2))
        player.masterScreenx, player.screenx = 1000, 1000
        seconds(2)
        T.shot("maz-battle-teammate")
        -- the tray, by the mouse: Take Charge is the last of three
        T.move(1190 - 3 * 52 + 2 * 52 + 20, 695)
        T.frames(3)
        T.shot("maz-tray-teammate")
        M.squad.clientMousepressed(1190 - 52 + 20, 695, 1)
        M.squad.clientMousereleased(1190 - 52 + 20, 695, 1)
        untilTrue("Take Charge in my hand", 10, function() return player.mazocore.recruiting == true end)
        local gi
        for i, t in ipairs(player.deployedTroops) do if Mazocore.recruitSlot(player, i) then gi = t end end
        if check(gi, "somebody to recruit") then
            local x, y = gi.x - player.screenx, gi.y - player.screeny
            T.move(x, y)
            T.frames(4)
            T.shot("maz-recruit-teammate")
            M.squad.clientMousepressed(x, y, 1)
            M.squad.clientMousereleased(x, y, 1)
        end
        untilTrue("he is mine", 10, function() return not player.mazocore.recruiting and #M.squad.slotsOf(2) == 4 end)
        -- the mortars: the first in the tray
        seconds(1)
        M.squad.clientMousepressed(1190 - 2 * 52 + 20, 695, 1)
        M.squad.clientMousereleased(1190 - 2 * 52 + 20, 695, 1)
        untilTrue("aiming", 10, function() return (tonumber(mousePrompt) or 0) > 0 end)
        T.move(1000, 300)
        T.frames(4)
        T.shot("maz-aim-teammate")
        M.squad.clientMousepressed(1000, 300, 1)
        M.squad.clientMousereleased(1000, 300, 1)
        -- Scrounger: the last in the tray by now (5, 14, 34)
        untilTrue("a Scrounger in the stash", 40, function() return (player.mazocore.commands[34] or 0) > 0 and (tonumber(mousePrompt) or 0) == 0 end)
        seconds(1)
        M.squad.clientMousepressed(1190 - 52 + 20, 695, 1)
        M.squad.clientMousereleased(1190 - 52 + 20, 695, 1)
        untilTrue("aiming it", 10, function() return mousePrompt == 102 end)
        local gx, gy = 1700 - player.screenx, 500 - player.screeny
        T.move(gx, gy)
        T.frames(4)
        M.squad.clientMousepressed(gx, gy, 1)
        M.squad.clientMousereleased(gx, gy, 1)
        untilTrue("night", 40, function() return Mazocore.DayNight.darkness(player) > 0.9 end)
        seconds(2)
        T.shot("maz-night-teammate")
        untilTrue("the lobby again", 40, function() return not battle.viewing end)
        T.rested()
        T.shot("maz-back-teammate")
    end
end
