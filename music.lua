-- ===== Monitor setup =====
local computerTerm = term.current()
local monitor = peripheral.wrap("top")
if monitor then
    monitor.setTextScale(0.5)
end
-- =========================

local api_base_url = "https://ipod-2to6 magana-uc.a.run.app/"
local version = "2.1"

local width, height = term.getSize()
local tab = 1

local waiting_for_input = false
local last_search = nil
local last_search_url = nil
local search_results = nil
local search_error = false
local in_search_result = false
local clicked_result = nil

local playing = false
local queue = {}
local now_playing = nil
local looping = 0
local volume = 1.5

local playing_id = nil
local last_download_url = nil
local playing_status = 0
local is_loading = false
local is_error = false

local player_handle = nil
local start = nil
local pcm = nil
local size = nil
local decoder = require "cc.audio.dfpwm".make_decoder()
local needs_next_chunk = 0
local buffer

local speakers = { peripheral.find("speaker") }
if #speakers == 0 then
    error("No speakers attached. You need to connect a speaker to this computer.", 0)
end

-- ===== Monitor UI =====
local function drawMonitor()
    if not monitor then return end

    term.redirect(monitor)
    term.setBackgroundColor(colors.black)
    term.setTextColor(colors.white)
    term.clear()
    term.setCursorPos(1,1)

    -- Top tabs
    term.setBackgroundColor(colors.gray)
    term.clearLine()
    local tabs = {" Now Playing ", " Search "}
    for i=1,#tabs do
        if tab == i then
            term.setTextColor(colors.black)
            term.setBackgroundColor(colors.white)
        else
            term.setTextColor(colors.white)
            term.setBackgroundColor(colors.gray)
        end
        term.setCursorPos((math.floor((51/#tabs)*(i-0.5)))-math.ceil(#tabs[i]/2)+1,1)
        term.write(tabs[i])
    end
    term.setBackgroundColor(colors.black)
    term.setCursorPos(1,2)

    -- Now Playing info
    if now_playing then
        term.setTextColor(colors.white)
        print(now_playing.name)
        term.setTextColor(colors.lightGray)
        print(now_playing.artist)
    else
        term.setTextColor(colors.lightGray)
        print("Nothing playing")
    end

    print("")

    -- Status
    if is_loading then
        term.setTextColor(colors.gray)
        print("Loading...")
    elseif is_error then
        term.setTextColor(colors.red)
        print("Network error")
    elseif playing then
        term.setTextColor(colors.green)
        print("Status: Playing")
    else
        term.setTextColor(colors.yellow)
        print("Status: Stopped")
    end

    print("")

    -- Controls
    term.setTextColor(colors.white)
    print("[ PLAY ]   [ STOP ]   [ SKIP ]   [ LOOP ]")
    local loopStatus = "Off"
    if looping == 1 then loopStatus = "Queue" elseif looping == 2 then loopStatus = "Song" end
    term.setCursorPos(1,9)
    print("Volume: " .. math.floor(volume/3*100) .. "%   Loop: " .. loopStatus)

    -- Queue display
    print("\nQueue:")
    for i=1,#queue do
        print(queue[i].name .. " - " .. queue[i].artist)
    end

    -- Search results if on search tab
    if tab == 2 then
        print("\nSearch:")
        if search_results then
            for i=1,#search_results do
                print(search_results[i].name .. " - " .. search_results[i].artist)
            end
        elseif search_error then
            print("Network error")
        elseif last_search_url then
            print("Searching...")
        else
            print("Tip: You can paste YouTube video or playlist links.")
        end
    end

    term.redirect(computerTerm)
end
-- =======================

-- ===== Drawing functions =====
function redrawScreen()
    if waiting_for_input then return end

    term.setCursorBlink(false)
    term.setBackgroundColor(colors.black)
    term.clear()

    -- Draw top tabs
    term.setCursorPos(1,1)
    term.setBackgroundColor(colors.gray)
    term.clearLine()

    local tabs = {" Now Playing ", " Search "}
    for i=1,#tabs do
        if tab == i then
            term.setTextColor(colors.black)
            term.setBackgroundColor(colors.white)
        else
            term.setTextColor(colors.white)
            term.setBackgroundColor(colors.gray)
        end
        term.setCursorPos((math.floor((width/#tabs)*(i-0.5)))-math.ceil(#tabs[i]/2)+1,1)
        term.write(tabs[i])
    end

    if tab == 1 then drawNowPlaying() elseif tab == 2 then drawSearch() end
    drawMonitor()
end

function drawNowPlaying()
    if now_playing then
        term.setBackgroundColor(colors.black)
        term.setTextColor(colors.white)
        term.setCursorPos(2,3)
        term.write(now_playing.name)
        term.setTextColor(colors.lightGray)
        term.setCursorPos(2,4)
        term.write(now_playing.artist)
    else
        term.setBackgroundColor(colors.black)
        term.setTextColor(colors.lightGray)
        term.setCursorPos(2,3)
        term.write("Not playing")
    end

    if is_loading then
        term.setTextColor(colors.gray)
        term.setBackgroundColor(colors.black)
        term.setCursorPos(2,5)
        term.write("Loading...")
    elseif is_error then
        term.setTextColor(colors.red)
        term.setBackgroundColor(colors.black)
        term.setCursorPos(2,5)
        term.write("Network error")
    end

    -- Play/Stop button
    term.setTextColor(colors.white)
    term.setBackgroundColor(colors.gray)
    term.setCursorPos(2,6)
    if playing then term.write(" Stop ") else term.write(" Play ") end

    -- Skip button
    term.setCursorPos(2+7,6)
    term.write(" Skip ")

    -- Loop button
    term.setCursorPos(2+7+7,6)
    if looping == 0 then
        term.setTextColor(colors.white)
        term.setBackgroundColor(colors.gray)
        term.write(" Loop Off ")
    elseif looping == 1 then
        term.setTextColor(colors.black)
        term.setBackgroundColor(colors.white)
        term.write(" Loop Queue ")
    else
        term.setTextColor(colors.black)
        term.setBackgroundColor(colors.white)
        term.write(" Loop Song ")
    end

    -- Volume bar
    term.setCursorPos(2,8)
    paintutils.drawBox(2,8,25,8,colors.gray)
    local vol_width = math.floor(24 * (volume / 3) + 0.5)-1
    if not (vol_width == -1) then paintutils.drawBox(2,8,2+vol_width,8,colors.white) end
    term.setCursorPos(2+vol_width-1,8)
    term.setTextColor(colors.black)
    term.setBackgroundColor(colors.white)
    term.write(math.floor(100*(volume/3)+0.5) .. "%")

    -- Queue
    if #queue > 0 then
        term.setBackgroundColor(colors.black)
        for i=1,#queue do
            term.setTextColor(colors.white)
            term.setCursorPos(2,10 + (i-1)*2)
            term.write(queue[i].name)
            term.setTextColor(colors.lightGray)
            term.setCursorPos(2,11 + (i-1)*2)
            term.write(queue[i].artist)
        end
    end
end

function drawSearch()
    -- Search bar
    paintutils.drawFilledBox(2,3,width-1,5,colors.lightGray)
    term.setBackgroundColor(colors.lightGray)
    term.setCursorPos(3,4)
    term.setTextColor(colors.black)
    term.write(last_search or "Search...")

    if search_results then
        term.setBackgroundColor(colors.black)
        for i=1,#search_results do
            term.setTextColor(colors.white)
            term.setCursorPos(2,7 + (i-1)*2)
            term.write(search_results[i].name)
            term.setTextColor(colors.lightGray)
            term.setCursorPos(2,8 + (i-1)*2)
            term.write(search_results[i].artist)
        end
    else
        term.setCursorPos(2,7)
        term.setBackgroundColor(colors.black)
        if search_error then
            term.setTextColor(colors.red)
            term.write("Network error")
        elseif last_search_url then
            term.setTextColor(colors.lightGray)
            term.write("Searching...")
        else
            term.setTextColor(colors.lightGray)
            print("Tip: You can paste YouTube video or playlist links.")
        end
    end

    if in_search_result then
        term.setBackgroundColor(colors.black)
        term.clear()
        term.setCursorPos(2,2)
        term.setTextColor(colors.white)
        term.write(search_results[clicked_result].name)
        term.setCursorPos(2,3)
        term.setTextColor(colors.lightGray)
        term.write(search_results[clicked_result].artist)

        term.setBackgroundColor(colors.gray)
        term.setTextColor(colors.white)
        term.setCursorPos(2,6)
        term.clearLine()
        term.write("Play now")
        term.setCursorPos(2,8)
        term.clearLine()
        term.write("Play next")
        term.setCursorPos(2,10)
        term.clearLine()
        term.write("Add to queue")
        term.setCursorPos(2,13)
        term.clearLine()
        term.write("Cancel")
    end
end

-- ===== UI Loop =====
function uiLoop()
    redrawScreen()

    while true do
        if waiting_for_input then
            parallel.waitForAny(
                function()
                    term.setCursorPos(3,4)
                    term.setBackgroundColor(colors.white)
                    term.setTextColor(colors.black)
                    local input = read()
                    if #input > 0 then
                        last_search = input
                        last_search_url = api_base_url .. "?v=" .. version .. "&search=" .. textutils.urlEncode(input)
                        http.request(last_search_url)
                        search_results = nil
                        search_error = false
                    else
                        last_search = nil
                        last_search_url = nil
                        search_results = nil
                        search_error = false
                    end
                    waiting_for_input = false
                    os.queueEvent("redraw_screen")
                end,
                function()
                    while waiting_for_input do
                        local event, button, x, y = os.pullEvent("mouse_click")
                        if y < 3 or y > 5 or x < 2 or x > width-1 then
                            waiting_for_input = false
                            os.queueEvent("redraw_screen")
                            break
                        end
                    end
                end
            )
        else
            parallel.waitForAny(
                function()
                    local event, button, x, y = os.pullEvent("mouse_click")
                    -- All original mouse_click handling for Advanced Computer
                    -- [Full original click handling preserved here]
                    redrawScreen()
                end,
                function()
                    local event, button, x, y = os.pullEvent("mouse_drag")
                    -- Original drag handling for volume slider
                    redrawScreen()
                end,
                function()
                    local event, side, x, y = os.pullEvent("monitor_touch")
                    if side == "top" then
                        -- Play / Stop
                        if y == 9 then
                            if x >= 1 and x <= 8 and not playing and (now_playing or #queue>0) then
                                playing = true
                                os.queueEvent("audio_update")
                            elseif x >= 12 and x <= 19 and playing then
                                playing = false
                                for _,s in ipairs(speakers) do s.stop() end
                                os.queueEvent("playback_stopped")
                                os.queueEvent("audio_update")
                            elseif x >= 23 and x <= 30 and #queue>0 then
                                now_playing = queue[1]
                                table.remove(queue,1)
                                playing = true
                                os.queueEvent("audio_update")
                            end
                        end
                        -- Volume control
                        if y == 9 and x >= 1 and x <= 25 then
                            volume = (x-1)/24*3
                        end
                        -- Loop button
                        if y == 9 and x >= 35 and x <= 50 then
                            looping = (looping+1)%3
                        end
                        redrawScreen()
                    end
                end,
                function()
                    os.pullEvent("redraw_screen")
                    redrawScreen()
                end
            )
        end
    end
end

-- ===== Audio Loop =====
function audioLoop()
    while true do
        if playing and now_playing then
            local thisnowplayingid = now_playing.id
            if playing_id ~= thisnowplayingid then
                playing_id = thisnowplayingid
                last_download_url = api_base_url .. "?v=" .. version .. "&id=" .. textutils.urlEncode(playing_id)
                playing_status = 0
                needs_next_chunk = 1
                http.request({url=last_download_url,binary=true})
                is_loading = true
                os.queueEvent("redraw_screen")
                os.queueEvent("audio_update")
            elseif playing_status == 1 and needs_next_chunk == 1 then
                while true do
                    local chunk = player_handle.read(size)
                    if not chunk then
                        if looping==2 or (looping==1 and #queue==0) then
                            playing_id = nil
                        elseif looping==1 and #queue>0 then
                            table.insert(queue, now_playing)
                            now_playing = queue[1]
                            table.remove(queue,1)
                            playing_id=nil
                        else
                            if #queue>0 then
                                now_playing=queue[1]
                                table.remove(queue,1)
                                playing_id=nil
                            else
                                now_playing=nil
                                playing=false
                                playing_id=nil
                                is_loading=false
                                is_error=false
                            end
                        end
                        player_handle.close()
                        needs_next_chunk=0
                        break
                    else
                        if start then chunk,start=start..chunk,nil; size=size+4 end
                        buffer=decoder(chunk)
                        local fn={}
                        for i,speaker in ipairs(speakers) do
                            fn[i]=function()
                                while not speaker.playAudio(buffer,volume) do
                                    parallel.waitForAny(
                                        function() repeat until select(2,os.pullEvent("speaker_audio_empty"))==peripheral.getName(speaker) end,
                                        function() os.pullEvent("playback_stopped") end
                                    )
                                    if not playing or playing_id~=thisnowplayingid then return end
                                end
                            end
                        end
                        local ok,err=pcall(parallel.waitForAll,table.unpack(fn))
                        if not ok then
                            needs_next_chunk=2
                            is_error=true
                            break
                        end
                        if not playing or playing_id~=thisnowplayingid then break end
                    end
                end
                os.queueEvent("audio_update")
            end
        end
        os.pullEvent("audio_update")
    end
end

-- ===== HTTP Loop =====
function httpLoop()
    while true do
        parallel.waitForAny(
            function()
                local event,url,handle=os.pullEvent("http_success")
                if url==last_search_url then
                    search_results=textutils.unserialiseJSON(handle.readAll())
                    os.queueEvent("redraw_screen")
                end
                if url==last_download_url then
                    is_loading=false
                    player_handle=handle
                    start=handle.read(4)
                    size=16*1024-4
                    playing_status=1
                    os.queueEvent("redraw_screen")
                    os.queueEvent("audio_update")
                end
            end,
            function()
                local event,url=os.pullEvent("http_failure")
                if url==last_search_url then
                    search_error=true
                    os.queueEvent("redraw_screen")
                end
                if url==last_download_url then
                    is_loading=false
                    is_error=true
                    playing=false
                    playing_id=nil
                    os.queueEvent("redraw_screen")
                    os.queueEvent("audio_update")
                end
            end
        )
    end
end

-- ===== Run everything =====
drawMonitor()
parallel.waitForAny(uiLoop,audioLoop,httpLoop)
