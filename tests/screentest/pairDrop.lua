-- two real games with German Side: the host's Fallschirmjäger jump on a Paradrop, the teammate's Wehrmacht come
-- on foot from behind the Americans; the field is cleared and the mission is won.
-- (Run like pairGerman.lua: STEPS=drophost and STEPS=dropjoin.)
local PORT = 47985
return function(T)
    local M, check, seconds, untilTrue = T.coop, T.check, T.seconds, T.untilTrue
    local net, battle, campaign = M.net, M.battle, M.campaign
    T.ORDER[1], T.ORDER[2] = "drophost", "dropjoin"

    local function squad()
        local down, up = 0, 0
        for _, t in ipairs(player.deployedTroops) do
            if t.playerControlled == 1 and t.coopSeat then
                if t.y > 2000 then up = up + 1 else down = down + 1 end
            end
        end
        return down, up
    end

    function T.STEPS.drophost()
        T.toLobby()
        check(net.hostGame(PORT, false), "hosting")
        untilTrue("the teammate", 60, function() return net.playerCount() == 2 end)
        T.clickOn("coopSide_german")
        T.rested()
        T.clickOn("coopTab_campaign")
        T.rested()
        check(T.find("coopWarTake1") ~= nil and T.find("coopDeploy") == nil, "three missions, no map")
        T.clickOn("coopTab_unit")
        T.rested()
        T.clickOn("coopUnitPick_fj")
        T.rested()
        T.clickOn("coopUnitJoin")
        T.rested()
        T.clickOn("coopTab_campaign")
        T.rested()
        T.shot("map-paradrop")
        seconds(3) -- (the teammate's roster)
        campaign.profile.gsWar.offers[1] = germanSide.war.offer("drop", campaign.profile.gsWar)
        T.clickOn("coopWarTake1")
        untilTrue("READY", 30, function() return net.allReady() end)
        T.shot("room-paradrop")
        T.clickOn("coopRoomStart")
        untilTrue("the battle", 20, function() return player.gameState == 0 end)
        seconds(5)
        local _, up = squad()
        check(type(player.gsSpecial) == "table" and up >= 4, "the Fallschirmjäger in the air: " .. up)
        T.shot("drop-host-air")
        untilTrue("everyone down", 30, function() return player.gsSpecial.air == nil end)
        local down = squad()
        check(down == 8, "eight men on the field: " .. down)
        -- the Wehrmacht came on foot, behind every American on their side
        local zone, walked, side, last = player.gsSpecial.zone, 0, 0, 0
        for _, t in ipairs(player.deployedTroops) do
            if t.coopSeat == 2 and t.playerControlled == 1 then side = t.x > zone and 1 or -1 end
        end
        for _, t in ipairs(player.deployedTroops) do
            if t.faction == "axis" then last = math.max(last, (t.x - zone) * side) end
        end
        for _, t in ipairs(player.deployedTroops) do
            if t.playerControlled == 1 then
                local away = (t.x - zone) * side
                if t.coopSeat == 2 and away > last and t.y > -60 and t.y < 720 then walked = walked + 1
                elseif t.coopSeat == 1 and math.abs(away) > 400 then walked = -99 end
            end
        end
        check(walked == 4, ("the Fallschirmjäger on the zone, four men behind the last American: %d"):format(walked))
        T.shot("drop-host-ground")
        seconds(8)
        for _, d in ipairs(player.deployedTroops) do if d.faction == "axis" then d.health, d.dead = 0, 1 end end
        untilTrue("won", 20, function() return player.gameState ~= 0 end)
        check(menuPage == 4, "the mission report")
        seconds(3)
        net.leave()
        seconds(1)
    end

    function T.STEPS.dropjoin()
        T.toLobby()
        seconds(2)
        net.join("127.0.0.1:" .. PORT)
        untilTrue("in the lobby", 60, function() return net.role == "client" end)
        untilTrue("the ready room", 60, function() return T.find("coopRoomReady") ~= nil end)
        T.rested()
        T.shot("room-teammate-paradrop")
        T.clickOn("coopRoomReady")
        untilTrue("watching", 30, function() return battle.viewing end)
        seconds(5)
        T.shot("drop-teammate-air")
        untilTrue("everyone down", 30, function() local _, up = squad() return up == 0 end)
        seconds(1)
        local seen = 0
        for _, t in ipairs(player.deployedTroops) do
            if t.coopSeat == 2 and t.playerControlled == 1 and math.abs(t.x - player.screenx - 640) < 640 then seen = seen + 1 end
        end
        check(seen == 4, "my window looks at my own four: " .. seen)
        if rawget(_G, "PerfKit") then -- (a run with PerfKit in MODS: it draws the layers on this window too)
            check(QM.Draw.taken("particles") and QM.Draw.taken("decals"), "PerfKit draws the particles and decals")
            io.stdout:write("  PerfKit draws: " .. tostring(QM.Draw.taken("particles")) .. ", " .. tostring(QM.Draw.taken("decals"))
                .. ", hooked " .. tostring(QM.Draw.hooked and QM.Draw.hooked("particles")) .. ", " .. love.timer.getFPS() .. " fps\n")
        end
        T.shot("drop-teammate-ground")
        untilTrue("the report", 40, function() return battle.inDebrief() end)
        T.shot("drop-teammate-won")
        untilTrue("the host leaves", 40, function() return net.role ~= "client" end)
    end
end
