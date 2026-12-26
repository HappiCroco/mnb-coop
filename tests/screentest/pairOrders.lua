-- two real games with German Side: a teammate presses the command menu's two orders (german-side script_orders.lua): "Stellung beziehen!" (1 TP)
-- sends his men into the trench and leaves the host's alone, "Waffenausgabe" (10 TP) changes only his men's rifles; his TP pay.
-- (Run like pairOfficers.lua: STEPS=ordhost and STEPS=ordjoin, without ROLE, MODS with german-side, both with the same PAIR_PORT.)
local PORT = tonumber(os.getenv("PAIR_PORT")) or 47977
return function(T)
    local M, check, seconds, untilTrue = T.coop, T.check, T.seconds, T.untilTrue
    local net, battle, squad = M.net, M.battle, M.squad
    T.ORDER[1], T.ORDER[2] = "ordhost", "ordjoin"
    local function men(seat)
        local list = {}
        for _, d in ipairs(player.deployedTroops) do
            if d.faction == "allied" and d.playerControlled == 1 and d.dead == 0 and squad.ownerOf(d) == seat then list[#list + 1] = d end
        end
        return list
    end
    local function inTrench(list)
        local n = 0
        for _, d in ipairs(list) do if underCover({ x = d.targetx, y = d.targety }) then n = n + 1 end end
        return n
    end
    local function plain(list)
        local n = 0
        for _, d in ipairs(list) do if germanSide.ARMORY.plain[d.weapon.tag] then n = n + 1 end end
        return n
    end

    function T.STEPS.ordhost()
        M.profile.settings.classicType = 2
        T.toLobby()
        check(net.hostGame(PORT, false), "hosting")
        untilTrue("the teammate", 60, function() return net.playerCount() == 2 end)
        seconds(1)
        T.clickOn("coopSide_german")
        T.rested()
        T.clickOn("coopTab_classic")
        T.rested()
        T.clickOn("mnb2SubDeploy1")
        T.rested()
        untilTrue("READY", 30, function() return net.readyToStart() end)
        T.clickOn("coopRoomStart")
        untilTrue("the battle", 20, function() return player.gameState == 0 end)
        seconds(5)
        local ox, w = player.screenx, mnbCoop.wallet
        for i = #player.deployedTroops, 1, -1 do if player.deployedTroops[i].faction == "axis" then table.remove(player.deployedTroops, i) end end
        player.forest, player.rocks, player.lootables, player.buildings, player.groundType = {}, {}, {}, {}, {}
        createSuperTrench2(ox + 700)
        local mine, his = men(1), men(2)
        T.say(("the host has %d men, the teammate %d"):format(#mine, #his))
        check(#mine > 0 and #his > 1, "both have men")
        for k, list in ipairs({ mine, his }) do
            for i, d in ipairs(list) do
                d.x, d.y = ox + 440 + k * 30, 80 + k * 40 + i * 90
                d.targetx, d.targety, d.speed, d.spec, d.health, d.maxHealth = d.x, d.y, 0, "", 500, 500
                weaponCreator(d.weapon, "k98")
            end
        end
        local chance = germanSide.armoryOdds
        germanSide.armoryOdds = function(rank) local _, a, b, c = chance(rank) return 100, a, b, c end -- (every one of his gets a gun)
        w.with(2, function() player.tp = 15 end)
        local host = w.get(1)
        -- what each pays, order by order (meanwhile both may earn a TP: only what is taken counts)
        local paid, spend = {}, germanSide.spendTP
        germanSide.spendTP = function(n)
            local before = w.get(w.seat())
            spend(n)
            paid[#paid + 1] = w.seat() .. ":" .. before - w.get(w.seat())
        end
        local function quiet() player.deployTimer, player.mnb2Miss = 999, 0 end
        untilTrue("his men into the trench", 60, function() quiet() return #paid >= 1 end)
        seconds(0.3)
        T.say(("Stellung beziehen!: %d of his %d in the trench, %d of the host's %d; paid (seat:TP) %s"):format(inTrench(his), #his,
            inTrench(mine), #mine, table.concat(paid, ", ")))
        check(inTrench(his) == #his and inTrench(mine) == 0 and paid[1] == "2:1" and w.get(1) >= host, "his men, his TP")
        T.shot("host-positions")
        untilTrue("his guns", 60, function() quiet() return #paid >= 2 end)
        seconds(0.3)
        T.say(("Waffenausgabe: %d plain rifles left of his %d, %d of the host's %d; paid (seat:TP) %s"):format(plain(his), #his, plain(mine), #mine,
            table.concat(paid, ", ")))
        check(plain(his) == 0 and plain(mine) == #mine and paid[2] == "2:10" and #paid == 2 and w.get(1) >= host, "his men's guns, his TP")
        T.shot("host-guns")
        seconds(3)
        net.leave()
        seconds(1)
    end

    function T.STEPS.ordjoin()
        T.toLobby()
        seconds(2)
        net.join("127.0.0.1:" .. PORT)
        untilTrue("in the lobby", 60, function() return net.role == "client" end)
        untilTrue("the ready room", 40, function() return T.find("coopRoomReady") ~= nil end)
        T.rested()
        T.clickOn("coopRoomReady")
        untilTrue("watching", 40, function() return battle.viewing end)
        untilTrue("15 TP", 60, function() return player.tp >= 15 end)
        seconds(1)
        for _, order in ipairs({ "gsOrder_positions", "gsOrder_armory" }) do
            local before = player.tp
            T.clickOn("mnb2Command")
            untilTrue("the command menu", 10, function() return T.find(order) ~= nil end)
            T.frames(5)
            T.shot("mate-menu")
            T.clickOn(order)
            untilTrue(order .. " paid", 20, function() return player.tp < before end)
            seconds(1.5)
            T.shot("mate-" .. order)
        end
        untilTrue("the host leaves", 40, function() return net.role ~= "client" end)
    end
end
