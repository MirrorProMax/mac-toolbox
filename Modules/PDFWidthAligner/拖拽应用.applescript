property toolName : "pdf_width_align.py"
property reportFlag : "--report-ok-paths"
property okPrefix : "OK_SOURCE:"

on getResourcesDir()
	set selfPath to POSIX path of (path to me)
	if selfPath ends with "/" then
		set selfPath to text 1 thru -2 of selfPath
	end if
	if selfPath ends with ".app" then
		return selfPath & "/Contents/Resources/"
	end if
	return (do shell script "dirname " & quoted form of selfPath) & "/"
end getResourcesDir

on getPython(resourcesDir)
	set bundledPython to resourcesDir & "venv/bin/python"
	try
		do shell script "test -x " & quoted form of bundledPython
		return bundledPython
	end try
	return "python3"
end getPython

on firstLine(t)
	if (count of paragraphs of t) > 1 then
		return paragraph 1 of t
	end if
	return t
end firstLine

on okSourcesFrom(outputText)
	set found to {}
	repeat with aLine in (paragraphs of outputText)
		if aLine starts with okPrefix then
			set end of found to text ((length of okPrefix) + 1) thru -1 of aLine
		end if
	end repeat
	return found
end okSourcesFrom

on moveOneToTrash(srcPath)
	set trashDir to POSIX path of (path to home folder) & ".Trash/"
	set baseName to do shell script "basename " & quoted form of srcPath
	set stem to baseName
	set ext to ""
	if baseName contains "." then
		set AppleScript's text item delimiters to "."
		set parts to text items of baseName
		if (count of parts) > 1 then
			set ext to "." & last item of parts
			set stem to text 1 thru -((length of ext) + 1) of baseName
		end if
		set AppleScript's text item delimiters to ""
	end if
	set destPath to trashDir & baseName
	set idx to 2
	repeat while (do shell script "test -e " & quoted form of destPath & " && echo yes || echo no") is "yes"
		set destPath to trashDir & stem & " " & idx & ext
		set idx to idx + 1
	end repeat
	do shell script "mv " & quoted form of srcPath & " " & quoted form of destPath
end moveOneToTrash

on open droppedItems
	set resourcesDir to getResourcesDir()
	set toolPython to getPython(resourcesDir)
	set toolScript to resourcesDir & toolName
	set argList to ""
	repeat with anItem in droppedItems
		set argList to argList & " " & quoted form of (POSIX path of anItem)
	end repeat
	set cmd to quoted form of toolPython & " " & quoted form of toolScript & " " & reportFlag & argList
	try
		set outputText to do shell script cmd
		display notification firstLine(outputText) with title "PDF 宽度对齐完成" sound name "Glass"
		set okSources to okSourcesFrom(outputText)
		if (count of okSources) > 0 then
			set answer to display dialog "转换完成。是否将 " & (count of okSources) & " 个原始 PDF 移到废纸篓？" & return & return & "生成的新文件会保留在原位置。" buttons {"保留原件", "移到废纸篓"} default button "保留原件" with title "PDF 宽度对齐" with icon note
			if button returned of answer is "移到废纸篓" then
				set movedCount to 0
				repeat with srcPath in okSources
					try
						moveOneToTrash(contents of srcPath)
						set movedCount to movedCount + 1
					end try
				end repeat
				display notification "已将 " & movedCount & " 个原始 PDF 移到废纸篓。" with title "PDF 宽度对齐" sound name "Glass"
			end if
		end if
	on error errMsg number errNum
		display notification firstLine(errMsg) with title "PDF 宽度对齐失败" sound name "Basso"
	end try
end open

on run
	display notification "把 PDF 文件或文件夹拖到本图标上即可；输出后缀为 _对齐宽度。" with title "PDF 宽度对齐"
end run
