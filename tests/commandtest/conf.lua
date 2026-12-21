function love.conf(t)
    t.window.width, t.window.height = 1280, 720
    t.window.title = "commandtest"
end

-- an error ends the test at once, with its message (no error screen waiting for Esc)
function love.errorhandler(msg)
    io.write("ERROR " .. tostring(msg) .. "\n" .. debug.traceback("", 2) .. "\n")
    io.flush()
    os.exit(1)
end
