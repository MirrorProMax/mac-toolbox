-- 把「音乐」App 的播放位置（隔空播放输出）设为「HomePod」
-- 需要在「脚本编辑器」中运行，或用：osascript 设置播放位置为HomePod.applescript

property targetRoom : "HomePod"

tell application "Music"
	-- 先精确匹配；没有则找名称里包含「HomePod」的设备（如「HomePod HomePod」）
	try
		set targetDevice to AirPlay device targetRoom
	on error
		set candidates to (every AirPlay device whose name contains targetRoom)
		if (count of candidates) is 0 then
			set availableNames to name of every AirPlay device
			error "未找到播放位置「" & targetRoom & "」。当前可用设备：「" & (availableNames as string) & "」"
		end if
		set targetDevice to item 1 of candidates
	end try

	set current AirPlay devices to {targetDevice}
	return "播放位置已设为：" & (name of targetDevice)
end tell
