-- two real games: the host changes the Classic settings in the ready room, the teammate sees them and must be ready
-- again; then the battle: Hold the left, Woods, Hard. (Run like pairItems.lua: STEPS=sethost and STEPS=setjoin.)
local PORT = 47980
return function(T)
    local M, check, seconds, untilTrue = T.coop, T.check, T.seconds, T.untilTrue
    local net, battle = M.net, M.battle
    T.ORDER[1], T.ORDER[2] = "sethost", "setjoin"

    function T.STEPS.sethost()
        T.toLobby()
        local s = M.profile.settings -- (the last run's are remembered)
        s.classicType, s.classicMap, s.classicDiff = 1, 1, 1
        check(net.hostGame(PORT, false), "hosting")
        untilTrue("the teammate", 60, function() return net.playerCount() == 2 end)
        seconds(1)
        T.clickOn("coopTab_classic")
        T.rested()
        T.clickOn("mnb2SubDeploy1")
        T.rested()
        untilTrue("READY", 20, function() return net.allReady() end)
        T.clickOn("coopSetNext1")
        T.frames(3)
        check(not net.allReady(), "a change takes the READY back")
        T.rested()
        T.clickOn("coopSetNext2")
        T.rested()
        T.clickOn("coopSetNext2")
        T.rested()
        T.clickOn("coopSetNext3")
        T.rested()
        untilTrue("READY again", 20, function() return net.allReady() end)
        T.clickOn("coopRoomStart")
        untilTrue("the battle", 15, function() return player.gameState == 0 end)
        check(not M.defense.on and player.coopClassic.map == 3 and player.coopClassic.diff == 2, "Hold the left, Woods, Hard")
        check(math.abs(M.defense.waveScale() - 1.5 * 1.35) < 0.01, "waves for two players on Hard")
        seconds(1)
        local n = { 0, 0 }
        for _, t in ipairs(player.deployedTroops) do
            local o = t.playerControlled == 1 and M.squad.ownerOf(t)
            if o then n[o] = n[o] + 1 end
        end
        check(n[1] == 3 and n[2] == 3, "three men each (" .. n[1] .. ", " .. n[2] .. ")")
        seconds(5)
        T.shot("left-woods")
        net.leave()
        seconds(1)
    end

    function T.STEPS.setjoin()
        T.toLobby()
        seconds(2)
        net.join("127.0.0.1:" .. PORT)
        untilTrue("in the lobby", 60, function() return net.role == "client" end)
        untilTrue("the ready room", 30, function() return T.find("coopRoomReady") ~= nil end)
        check(net.classic and net.classic.room and net.classic.type == 1, "the host's settings are here")
        check(T.find("coopSetNext1") == nil, "no arrows for me")
        T.clickOn("coopRoomReady")
        untilTrue("the host's changes", 20, function() return net.classic and net.classic.type == 2 and net.classic.map == 3 and net.classic.diff == 2 end)
        T.rested()
        check(not net.myReady(), "I have to be ready again")
        T.move(250, 527)
        T.shot("room-teammate")
        T.clickOn("coopRoomReady")
        untilTrue("watching", 30, function() return battle.viewing end)
        seconds(4)
        T.shot("mirror")
        untilTrue("the host leaves", 40, function() return net.role ~= "client" end)
    end
end
