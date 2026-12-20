-- Local Dictation: one click to start the dictation server (if needed) and show the page.
-- If a dictation window is already open in Chrome, it is brought to the front instead of
-- opening another one.

property appURL : "http://127.0.0.1:8765/"
property py : "__PYTHON__"

on serverUp()
	try
		do shell script "curl -s -o /dev/null --max-time 2 " & quoted form of appURL
		return true
	on error
		return false
	end try
end serverUp

on focusExisting()
	if application "Google Chrome" is not running then return false
	tell application "Google Chrome"
		repeat with w in windows
			set i to 0
			repeat with t in tabs of w
				set i to i + 1
				if URL of t starts with appURL then
					-- Chrome brings forward whichever window was last in front when it is
					-- activated, so put the dictation window on top before and after.
					-- hold on to the window by its id: "w" points at a position in the
					-- window list, which changes as soon as windows are reordered
					set dw to window id (id of w)
					if minimized of dw then set minimized of dw to false
					set active tab index of dw to i
					-- a working page ends in #live and has the app's title; a locked page or
					-- one that failed to load doesn't, so reload it
					if not (URL of t ends with "#live" and title of t contains "Local Dictation") then
						tell active tab of dw to reload
					end if
					set index of dw to 1
					activate
					delay 0.3
					set index of dw to 1
					return true
				end if
			end repeat
		end repeat
	end tell
	return false
end focusExisting

on run
	set appPath to POSIX path of (path to me)
	set folderPath to do shell script "dirname " & quoted form of appPath
	if not serverUp() then
		display notification "Loading the speech model. This takes a few seconds." with title "Local Dictation"
		-- the braces matter: without them the shell that waits on the server keeps this
		-- script's output open, and "do shell script" hangs until the server quits
		do shell script "cd " & quoted form of folderPath & " && { nohup " & quoted form of py & " server.py > server.log 2>&1 < /dev/null & }"
		set ready to false
		repeat 90 times
			delay 1
			if serverUp() then
				set ready to true
				exit repeat
			end if
		end repeat
		if not ready then
			display dialog "The dictation server didn't start. Details are in " & folderPath & "/server.log" buttons {"OK"} default button 1 with title "Local Dictation"
			return
		end if
	end if
	if not focusExisting() then
		do shell script "open -na 'Google Chrome' --args --app=" & quoted form of appURL
	end if
end run
