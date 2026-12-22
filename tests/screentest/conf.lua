-- The real game in a real window, with its own save folder (never the player's): see main.lua.
function love.conf(t)
    t.identity = "mnbCoopScreens" .. (os.getenv("SLOT") or "") ..(os.getenv("ROLE") and os.getenv("ROLE") .. (os.getenv("PART") or "classic") or (os.getenv("STEPS") or ""):match("^%w*")) -- (parts run side by side each have a folder)
    t.version = "11.4"
    t.window.title = "Co-op screen test"
    t.window.width, t.window.height = 1280, 720
    t.window.borderless = true
    t.window.vsync = 0
    t.modules.joystick, t.modules.physics, t.modules.thread = false, false, false
end

-- an error ends it at once, with its message (no error screen waiting for Esc)
function love.errorhandler(msg)
    io.write("ERROR " .. tostring(msg) .. "\n" .. debug.traceback("", 2) .. "\n")
    io.flush()
    os.exit(1)
end
