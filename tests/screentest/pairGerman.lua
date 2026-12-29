-- two real games with German Side: the host turns the lobby to the Germans and joins the SS, the teammate's
-- own German career opens by itself and he joins the Fallschirmjäger; then a campaign mission with both.
-- (Run like pairItems.lua: STEPS=gerhost and STEPS=gerjoin, MODS with german-side.)
local PORT = 47983
return function(T)
    local M, check, seconds, untilTrue = T.coop, T.check, T.seconds, T.untilTrue
    local net, battle, campaign, lobby = M.net, M.battle, M.campaign, M.lobby
    T.ORDER[1], T.ORDER[2] = "gerhost", "gerjoin"

    local function join(unit)
        T.clickOn("coopTab_unit")
        T.rested()
        T.clickOn("coopUnitPick_" .. unit)
        T.rested()
        T.shot("unit-" .. unit)
        T.clickOn("coopUnitJoin")
        T.rested()
        check(campaign.unit() == unit, "joined " .. unit)
    end
    local function units()
        local n = {}
        for _, t in ipairs(player.deployedTroops) do
            if t.playerControlled == 1 and t.coopSeat then
                local k = t.coopSeat .. (t.gsGroup or "wehr")
                n[k] = (n[k] or 0) + 1
            end
        end
        return n
    end

    function T.STEPS.gerhost()
        T.toLobby()
        check(net.hostGame(PORT, false), "hosting")
        untilTrue("the teammate", 60, function() return net.playerCount() == 2 end)
        T.clickOn("coopSide_german")
        T.rested()
        T.shot("lobby-german")
        join("ss")
        T.clickOn("coopTab_squad")
        T.rested()
        T.shot("squad-ss")
        T.clickOn("coopTab_campaign")
        T.rested()
        T.shot("map-german")
        untilTrue("the teammate's Fallschirmjäger", 40, function()
            local fr = campaign.friendRosters[2]
            return fr and fr.soldiers[1] and fr.soldiers[1].soldier.gsGroup == "fj"
        end)
        T.clickOn("coopWarTake2")
        untilTrue("READY", 30, function() return net.allReady() end)
        T.shot("room-german")
        T.clickOn("coopRoomStart")
        untilTrue("the battle", 20, function() return player.gameState == 0 end)
        seconds(3)
        local n = units()
        check(n["1ss"] == 4 and n["2fj"] == 4, "four SS and four Fallschirmjäger")
        T.shot("battle-host")
        seconds(12)
        net.leave()
        seconds(1)
    end

    function T.STEPS.gerjoin()
        T.toLobby()
        seconds(2)
        net.join("127.0.0.1:" .. PORT)
        untilTrue("in the lobby", 60, function() return net.role == "client" end)
        untilTrue("the host's switch", 30, function() return lobby.side() == "german" end)
        T.rested()
        T.shot("lobby-teammate")
        join("fj")
        untilTrue("the ready room", 40, function() return T.find("coopRoomReady") ~= nil end)
        T.rested()
        T.clickOn("coopRoomReady")
        T.shot("room-teammate-german")
        untilTrue("watching", 30, function() return battle.viewing end)
        seconds(4)
        local n = units()
        check(n["1ss"] == 4 and n["2fj"] == 4, "the same men on my window")
        check(germanSide.active(), "German looks")
        T.shot("battle-teammate")
        -- one of mine to promote: only his unit's roles
        for _, t in ipairs(player.deployedTroops) do
            if t.coopSeat == 2 and t.gsGroup == "fj" then t.promo, t.spec = 1, "" iconClick(t.id) break end
        end
        T.frames(6)
        local W = germanSide.war
        check(W.roleAllowed("commando") and W.roleAllowed("intel") and not W.roleAllowed("sniper"), "a Fallschirmjäger can be a commando, not a sniper")
        -- the column has no holes, and what he clicks is what he sees (German Side W.fitTeammatePanel)
        local tops, commando = {}, nil
        for _, b in ipairs(M.squad.panelButtons()) do
            tops[#tops + 1] = b[3]
            check(W.roleAllowed(b[1]:match("_(%a+)$")), b[1] .. " is one of his")
            if b[1] == "specking_commando" then commando = b end
        end
        table.sort(tops)
        check(#tops == 8 and tops[8] == 617 and tops[1] == 617 - 7 * 50, "eight roles (the scout too since 2026-12-28), no hole: " .. table.concat(tops, " "))
        T.move(commando[2] + 15, commando[3] + 15)
        T.frames(4)
        T.shot("roles-teammate")
        for step = 0, 2 do -- his gun upgrades, on his own window
            local t = player.deployedTroops[M.squad.indexOfId and M.squad.indexOfId(specID) or convertedId(specID)]
            if t then
                specDisplay, skillDisplay = 0, 1
                local function offered() for _, b in ipairs(M.squad.panelButtons()) do if b[1] == "weaponSelect" then return true end end return false end
                t.promo, t.spec, t.weaponUpgrade = 1, "rifle", step
                weaponCreator(t.weapon, "fg42")
                check(not offered() and weaponTextSelector() == "", "with the best gun of his path there is no button for one")
                weaponCreator(t.weapon, "k98")
                check(offered(), "with a plain rifle there is")
                check(weaponTextSelector() == "weaponText_" .. ({ "svt40", "g43", "fg42" })[step + 1], "gun " .. step + 1 .. ": " .. weaponTextSelector())
                T.frames(2)
                T.shot("upgrade-teammate-" .. step + 1)
            end
        end
        untilTrue("the host leaves", 40, function() return net.role ~= "client" end)
    end
end
