-- two real games: the system messages in the chat, on both windows (joined, missing mods, left the
-- battle, left, lost connection). (Run like pairItems.lua: STEPS=systemhost and STEPS=systemjoin.)
local PORT = 47985
return function(T)
    local M, check, seconds, untilTrue = T.coop, T.check, T.seconds, T.untilTrue
    local net, battle, comms = M.net, M.battle, M.comms
    T.ORDER[1], T.ORDER[2] = "systemhost", "systemjoin"
    local modcheck = package.loaded["includes/mods/mnb_coop/coop_mods"]
    local function mine(list) modcheck.mine = function() return list end end
    local function heard(what)
        for _, l in ipairs(comms._state().chat) do if l.sys and l.text:find(what, 1, true) then return true end end
        return false
    end
    local function key(k) love.keypressed(k, k, false) T.frames(3) love.keyreleased(k, k) end

    function T.STEPS.systemhost()
        mine({ { id = "german-side", n = "German Side", v = "0.23.5", c = true, co = "both" }, { id = "units", n = "New Units", v = "1.2", c = true },
            { id = "msold", n = "Modular Soldiers", v = "0.8.0", c = true }, { id = "art", n = "Art Pack", v = "1", c = false } })
        T.toLobby()
        check(net.hostGame(PORT, false), "hosting")
        untilTrue("the teammate", 60, function() return net.playerCount() == 2 end)
        check(heard("joined your game") and heard("doesn't have these mods of yours: German Side 0.23.5, New Units 1.2")
            and heard("Different mod versions: Modular Soldiers (you 0.8.0, ") and not heard("Art Pack"), "joined, and his mods")
        seconds(1)
        T.shot("system-host-lobby")
        T.clickOn("coopTab_classic")
        T.rested()
        T.clickOn("mnb2SubDeploy1")
        T.rested()
        untilTrue("READY", 20, function() return net.readyToStart() end)
        T.clickOn("coopRoomStart")
        untilTrue("the battle", 15, function() return player.gameState == 0 end)
        untilTrue("he left the battle", 40, function() return heard("left the battle") end)
        seconds(1)
        T.shot("system-host-battle")
        untilTrue("he left the game", 30, function() return heard("left the game") end)
        untilTrue("he is back", 30, function() return net.playerCount() == 2 end)
        untilTrue("his game crashed", 60, function() return heard("lost connection") end)
        key("return")
        seconds(0.5)
        T.shot("system-host-enter")
        key("escape")
        net.leave()
        seconds(1)
    end

    function T.STEPS.systemjoin()
        mine({ { id = "msold", n = "Modular Soldiers", v = "0.7.2", c = true } })
        T.toLobby()
        seconds(2)
        net.join("127.0.0.1:" .. PORT)
        untilTrue("in the lobby", 60, function() return net.role == "client" end)
        check(heard("You don't have these mods of the host's: German Side 0.23.5, New Units 1.2")
            and heard("(host 0.8.0, you 0.7.2)") and not heard("joined"), "what I miss")
        seconds(1)
        T.shot("system-mate-lobby")
        untilTrue("the ready room", 40, function() return T.find("coopRoomReady") ~= nil end)
        T.clickOn("coopRoomReady")
        untilTrue("watching", 30, function() return battle.viewing end)
        seconds(5)
        T.shot("system-mate-battle")
        battle.stopView("you left the battle")
        seconds(4)
        net.leave()
        seconds(2)
        net.join("127.0.0.1:" .. PORT)
        untilTrue("back", 30, function() return net.role == "client" end)
        seconds(2)
        os.exit(T.failed and 1 or 0) -- (the window is simply gone: no goodbye)
    end
end
