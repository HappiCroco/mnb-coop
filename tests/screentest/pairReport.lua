-- two real games: the report of a won German mission with eight men (1.19.1). Back is free, SOLDIERS 7-8 works on both windows, and Esc leaves it.
-- (Run like pairItems.lua: STEPS=rephost and STEPS=repjoin, MODS with german-side.)
local PORT = 47987
return function(T)
    local M, check, seconds, untilTrue = T.coop, T.check, T.seconds, T.untilTrue
    local net, battle, campaign, lobby = M.net, M.battle, M.campaign, M.lobby
    T.ORDER[1], T.ORDER[2] = "rephost", "repjoin"
    local function esc() love.keypressed("escape", "escape", false) T.frames(4) end

    function T.STEPS.rephost()
        T.toLobby()
        check(net.hostGame(PORT, false), "hosting")
        untilTrue("the teammate", 60, function() return net.playerCount() == 2 end)
        T.clickOn("coopSide_german")
        T.rested()
        T.clickOn("coopTab_campaign")
        T.rested()
        untilTrue("the teammate's men", 40, function() local fr = campaign.friendRosters[2] return fr and fr.soldiers[1] end)
        seconds(2)
        T.clickOn("coopWarTake2")
        untilTrue("READY", 30, function() return net.allReady() end)
        T.clickOn("coopRoomStart")
        untilTrue("the battle", 20, function() return player.gameState == 0 end)
        seconds(3)
        for i = 1, 8 do local d = player.deployedTroops[i] d.patrols, d.awards, d.health, d.dead = 25, {}, d.maxHealth, 0 end
        player.gsSpecial.won = true
        untilTrue("the report", 10, function() return menuPage == 4 end)
        seconds(5)
        T.shot("report-host")
        local page, back
        for _, b in ipairs(buttons) do if b.label == "coopSquadPage" then page = b elseif b.label == "menu_back" then back = b end end
        check(page and back and (page.X >= back.X + back.width or page.X + page.width <= back.X), "the button doesn't lie on Back")
        T.clickOn("coopSquadPage")
        T.frames(5)
        check(campaign.page == 2, "SOLDIERS 7-8")
        T.shot("report-host-2")
        seconds(9)
        check(menuPage == 4, "still on the report")
        esc()
        check(menuPage ~= 4, "Esc leaves it: page " .. tostring(menuPage))
        T.shot("after-host")
        seconds(3)
        net.leave()
        seconds(1)
    end

    function T.STEPS.repjoin()
        T.toLobby()
        seconds(2)
        net.join("127.0.0.1:" .. PORT)
        untilTrue("in the lobby", 60, function() return net.role == "client" end)
        untilTrue("the ready room", 60, function() return T.find("coopRoomReady") ~= nil end)
        T.rested()
        T.clickOn("coopRoomReady")
        untilTrue("watching", 30, function() return battle.viewing end)
        untilTrue("the report", 40, function() return battle.viewing and menuPage == 4 end)
        seconds(6) -- (the awards come after 4.5)
        T.shot("report-teammate")
        local first = player.deployedTroops[1].name
        local other = player.deployedTroops[7].name
        T.click(394, 698)
        T.frames(6)
        check(campaign.viewPage == 2 and player.deployedTroops[1].name == first, "the second page, and only drawn so")
        T.shot("report-teammate-2")
        check(M.squad.reportHoverText(680, 260) == other, "the names under the mouse go with it: " .. tostring(M.squad.reportHoverText(680, 260)) .. ", " .. tostring(other))
        esc()
        check(not battle.viewing, "Esc leaves it here too")
        T.shot("after-teammate")
        untilTrue("the host leaves", 40, function() return net.role ~= "client" end)
    end
end
