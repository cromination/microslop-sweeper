-- SPDX-License-Identifier: GPL-3.0-or-later
-- "Uninstall MicroslopSweeper" - a small app shipped on the disk image.
-- build.sh compiles this with osacompile and puts uninstall.sh inside it.

on run
	set appTitle to "Uninstall MicroslopSweeper"
	try
		set scriptPath to POSIX path of (path to resource "uninstall.sh")
	on error
		display alert appTitle message "This uninstaller is damaged: uninstall.sh is missing. Download MicroslopSweeper again." as critical
		return
	end try

	set iconFile to path to resource "applet.icns"
	display dialog "This removes MicroslopSweeper from this Mac:" & return & return & ¬
		"•  the app" & return & ¬
		"•  its background protection" & return & ¬
		"•  your settings and its log" & return & return & ¬
		"Microsoft AutoUpdate will be turned back on. Microsoft apps it removed won't be reinstalled." ¬
		with title appTitle buttons {"Cancel", "Uninstall"} default button "Cancel" cancel button "Cancel" with icon iconFile

	try
		set output to do shell script "/bin/bash " & quoted form of scriptPath & " --yes" ¬
			with prompt "Enter your password to uninstall MicroslopSweeper." with administrator privileges
	on error errMsg number errNum
		if errNum is -128 then return -- cancelled at the password prompt
		display alert appTitle message "Uninstalling didn't finish:" & return & return & errMsg as critical
		return
	end try

	display dialog "MicroslopSweeper has been uninstalled." & return & return & output ¬
		with title appTitle buttons {"Done"} default button "Done" with icon iconFile
end run
