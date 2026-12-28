-- two real games, only the host has German Side: the switch stays on the U.S. Army and says why; once he plays the Germans
-- (the teammate gone), the teammate isn't let in again.
-- (Run like pairItems.lua: STEPS=nomodhost with MODS=mnb-coop,german-side and STEPS=nomodjoin with MODS=mnb-coop, each with its own
-- QM_DUMP from build.py.)
local PORT = 47984
return function(T)
    local M, check, untilTrue = T.coop, T.check, T.untilTrue
    local net, lobby = M.net, M.lobby
    T.ORDER[1], T.ORDER[2] = "nomodhost", "nomodjoin"

    function T.STEPS.nomodhost()
        T.toLobby()
        check(net.hostGame(PORT, false), "hosting")
        untilTrue("the teammate", 60, function() return net.playerCount() == 2 end)
        T.rested()
        T.clickOn("coopSide_german")
        T.seconds(0.4)
        T.shot("nomod-blocked")
        check(lobby.side() == "us", "still the Americans: " .. tostring(lobby.sideBlock()))
        T.move(959, 695)
        T.seconds(0.4)
        T.shot("nomod-tooltip")
        untilTrue("the teammate leaves", 40, function() return net.playerCount() == 1 end)
        T.rested()
        T.clickOn("coopSide_german")
        T.rested()
        check(lobby.side() == "german" and net.side == "german", "alone: the Germans")
        T.seconds(12)
        check(net.playerCount() == 1, "nobody let in without the mod")
        T.shot("nomod-refused-host")
    end

    function T.STEPS.nomodjoin()
        T.toLobby()
        T.seconds(3)
        net.join("127.0.0.1:" .. PORT)
        untilTrue("in", 60, function() return net.role == "client" end)
        T.seconds(8)
        net.leave()
        T.seconds(6)
        net.join("127.0.0.1:" .. PORT)
        T.seconds(4)
        check(net.role == "offline" and net.status:find("German Side mod", 1, true), "refused: " .. net.status)
        T.shot("nomod-refused")
    end
end
