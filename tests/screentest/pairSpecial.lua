-- two real games with German Side: the page of a German war, a mission from it, watched for a while on both windows.
-- (Run like pairGerman.lua: STEPS=spechost and STEPS=specjoin. UNIT=volks: the host's unit, the teammate stays with the
-- Wehrmacht; KIND=rearguard: another mission than the unit's own; WIN=1: over the end line, and the page after it; PAIR=2: a port of its own, for a second pair at the same time; LOOK=20,45: seconds to take pictures at.)
local PORT = 47987 + (tonumber(os.getenv("PAIR")) or 0)
return function(T)
    local M, check, seconds, untilTrue = T.coop, T.check, T.seconds, T.untilTrue
    local net, battle, campaign = M.net, M.battle, M.campaign
    T.ORDER[1], T.ORDER[2] = "spechost", "specjoin"
    local unit = os.getenv("UNIT") or "volks"
    local kind = os.getenv("KIND") or germanSide.war.UNIT[unit].spec[1]
    local looks = {}
    for n in (os.getenv("LOOK") or "20,45"):gmatch("%d+") do looks[#looks + 1] = tonumber(n) end

    -- how much of the battle is on the field, for comparing the two windows
    local function count()
        local axis, friends, squad, vehicles = 0, 0, 0, 0
        for _, t in ipairs(player.deployedTroops) do
            if t.dead ~= 1 and (t.health or 0) > 0 then
                if t.faction == "axis" then axis = axis + 1
                elseif t.playerControlled == 1 then squad = squad + 1 else friends = friends + 1 end
            end
        end
        for _, v in ipairs(player.deployedVehicles) do if v.dead ~= 1 and (v.health or 0) > 0 then vehicles = vehicles + 1 end end
        return ("%d Americans, %d of ours, %d friends, %d vehicles, %d buildings, %d fps"):format(axis, squad, friends, vehicles,
            #player.buildings, love.timer.getFPS())
    end
    local function watch(who)
        local at = 0
        for _, s in ipairs(looks) do
            untilTrue("second " .. s, s - at + 30, function() return (tonumber(player.missionTime) or 0) >= s or player.gameState ~= 0 end)
            at = s
            io.stdout:write(("  %s at %d s: %s\n"):format(who, s, count()))
            T.shot(unit .. "-" .. who .. "-" .. s)
        end
    end

    function T.STEPS.spechost()
        T.toLobby()
        check(net.hostGame(PORT, false), "hosting")
        untilTrue("the teammate", 60, function() return net.playerCount() == 2 end)
        T.clickOn("coopSide_german")
        T.rested()
        if unit ~= "wehr" then
            T.clickOn("coopTab_unit")
            T.rested()
            T.clickOn("coopUnitPick_" .. unit)
            T.rested()
            T.shot(unit .. "-unit")
            T.clickOn("coopUnitJoin")
            T.rested()
        end
        T.clickOn("coopTab_campaign")
        T.rested()
        T.move(640, 125)
        seconds(5) -- (the teammate's roster; and our notice is gone)
        T.shot(unit .. "-missions")
        T.clickOn("coopStartOver")
        T.rested()
        T.shot(unit .. "-startover")
        T.clickOn("coopStartOver")
        T.rested()
        T.clickOn("coopWarWait")
        T.rested()
        local war = campaign.profile.gsWar
        check(war.day >= 2 and war.day <= 4 and war.front == 10 + 5 * (war.day - 1), "ASK FOR OTHERS: day " .. war.day .. ", the front at " .. war.front)
        war.day, war.wins = 2, tonumber(os.getenv("WINS")) -- (WINS=6: so many in a row)
        war.offers[1] = germanSide.war.offer(kind, war)
        if os.getenv("MAIN") then -- (MAIN=british: a place whose dice bring them; a card on the network can't be told whose it is)
            local o, C = war.offers[1], germanSide.coopWar
            for map = 20, 320 do
                o.map = map
                if (map < 214 or map > 232) and germanSide.war.force(C.scaled(o, 2)).main == os.getenv("MAIN") then break end
            end
            check(germanSide.war.force(C.scaled(o, 2)).main == os.getenv("MAIN"), "whose mission: " .. os.getenv("MAIN"))
        end
        T.shot(unit .. "-missions-2")
        T.clickOn("coopWarTake1")
        untilTrue("READY", 30, function() return net.allReady() end)
        T.shot(unit .. "-room-host")
        T.clickOn("coopRoomStart")
        untilTrue("the battle", 20, function() return player.gameState == 0 end)
        check(type(player.gsSpecial) == "table" and player.gsSpecial.type == kind, "the mission: " .. kind)
        seconds(4)
        T.shot(unit .. "-host-start")
        watch("host")
        seconds(2)
        if os.getenv("WIN") then -- (over the far side, and back on the page: the front has moved)
            for _, t in ipairs(player.deployedTroops) do
                if t.playerControlled == 1 then t.x, t.targetx, t.health = player.endLine + 90, player.endLine + 90, 100 end
            end
            untilTrue("won", 20, function() return player.gameState ~= 0 end)
            seconds(3)
            T.shot(unit .. "-won")
            T.clickOn("menu_back")
            T.rested()
            if not T.find("coopWarTake1") then T.clickOn("coopTab_campaign") T.rested() end
            T.move(640, 125)
            check(war.day == 3 or campaign.profile.gsWar.day == 3, "the next day: " .. campaign.profile.gsWar.day)
            T.shot(unit .. "-missions-3")
            seconds(6)
        end
        net.leave()
        seconds(1)
    end

    function T.STEPS.specjoin()
        T.toLobby()
        seconds(2)
        net.join("127.0.0.1:" .. PORT)
        untilTrue("in the lobby", 60, function() return net.role == "client" end)
        untilTrue("the Germans", 60, function() return net.side == "german" end)
        T.clickOn("coopTab_campaign") -- (his own war: not his pick)
        T.rested()
        T.move(640, 125)
        seconds(1)
        T.shot(unit .. "-mate-missions")
        untilTrue("the ready room", 60, function() return T.find("coopRoomReady") ~= nil end)
        T.rested()
        T.shot(unit .. "-room")
        T.clickOn("coopRoomReady")
        untilTrue("watching", 30, function() return battle.viewing end)
        seconds(4)
        local seen = 0
        for _, t in ipairs(player.deployedTroops) do
            if t.coopSeat == 2 and t.playerControlled == 1 and math.abs(t.x - player.screenx - 640) < 640 then seen = seen + 1 end
        end
        check(seen == 4, "my window looks at my own four: " .. seen)
        T.shot(unit .. "-mate-start")
        watch("mate")
        if os.getenv("WIN") then
            untilTrue("the report", 40, function() return battle.inDebrief() end)
            seconds(3)
            local mine
            campaign.withProfile(function(p) mine = p.gsWar end)
            check(mine.day == 2, "my own war's next day: " .. mine.day .. ", the front at " .. mine.front)
        end
        untilTrue("the host leaves", 40, function() return net.role ~= "client" end)
    end
end
