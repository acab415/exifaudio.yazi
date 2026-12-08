
local M = {}

local function GetPath(str)
	local sep = ya.target_family() == "windows" and "\\" or "/"
	return str:match("(.*" .. sep .. ")")
end

local function Exiftool(file)
	return Command("exiftool")
		:arg {
			"-a", "-q", "-q", "-S", "-all",
			tostring(file),
		}
		:stdout(Command.PIPED)
		:stderr(Command.NULL)
		:spawn()
end

local function Mediainfo(file, cache_dir)
	return Command("mediainfo")
		:arg {
			"--Output=file://" .. cache_dir .. "mediainfo.txt",
			tostring(file),
		}
		:stdout(Command.PIPED)
		:stderr(Command.NULL)
		:spawn()
end

local function GetLyricsStatus(value)
	if not value or value == "" then
		return "No lyrics"
	end

	if value:match("%[%d%d:%d%d[%.:]%d%d%]") then
		return "Synced"
	end

	return "Unsynced"
end

local function Prettify(metadata)
	local labels = {
		title = "Track Title:",
		artist = "Artist:",
		album = "Album:",
		albumartist = "Album Artist:",
		genre = "Genre:",

		tracknumber = "Track Number:",
		tracktotal = "Track Total:",
		year = "Year:",
		duration = "Duration:",
		composer = "Composer:",
		lyrics = "Lyrics:",

		releasetype = "Release Type:",
		compilation = "Compilation:",
		releasecountry = "Release Country:",
		disc = "CD Number:",
		discnumber = "CD Number:",
		disctotal = "CD Total:",
		label = "Label:",
		language = "Language:",
		media = "Media:",

		filesize = "File Size:",
		filemodifydate = "File Modification Date/Time:",
		filetype = "File Type:",
		audiobitrate = "Bitrate:",
		avgbitrate = "Average Bitrate:",
		bitspersample = "Bits Per Sample:",
		channels = "Channels:",
		audiochannels = "Channels:",
	}

	local tag, value = metadata:match("^([^:]+):%s*(.-)%s*$")

	if not tag then
		return nil, nil
	end

	local normalized = tag:lower():gsub("[%s_%-]", "")

	if normalized == "lyrics" then
		return "Lyrics:", GetLyricsStatus(value)
	end

	local label = labels[normalized]

	if not label or value == "" then
		return nil, nil
	end

	return label, value
end

local function ReadMetadata(child)
	local rows = {}
	local genres = {}
	local genre_index = nil
	local seen = {}

	while true do
		local line, event = child:read_line()

		if event == 1 then
			return nil
		elseif event ~= 0 then
			break
		end

		local title, value = Prettify(line)

		if title and value then
			if title == "Genre:" then
				if not seen["Genre:" .. value] then
					seen["Genre:" .. value] = true
					table.insert(genres, value)
				end

				if not genre_index then
					genre_index = #rows + 1
					table.insert(rows, {
						title = "Genre:",
						value = "",
						group = 2,
					})
				end
			else
				local key = title .. value

				if not seen[key] then
					seen[key] = true

					local technical =
						title == "File Size:"
						or title == "File Modification Date/Time:"
						or title == "File Type:"
						or title == "Bitrate:"
						or title == "Average Bitrate:"
						or title == "Bits Per Sample:"
						or title == "Channels:"

					local group = technical and 3 or 2

					if title == "Track Title:" then
						group = 1
					end

					table.insert(rows, {
						title = title,
						value = value,
						group = group,
					})
				end
			end
		end
	end

	if genre_index then
		rows[genre_index].value = table.concat(genres, "; ")
	end

	local ordered = {}

	for group = 1, 3 do
		for _, item in ipairs(rows) do
			if item.group == group then
				table.insert(ordered, item)
			end
		end
	end

	return ordered
end

local function MakeLines(items, first, last)
	local lines = {}

	for i = first, last do
		local item = items[i]

		if item then
			table.insert(lines, ui.Line {
				ui.Span(item.title .. " "):bold(),
				ui.Span(item.value),
			})
		end
	end

	return ui.Text(lines):wrap(ui.Wrap.YES)
end

function M:peek(job)
	local cache = ya.file_cache(job)

	if not cache then
		return
	end

	local cache_dir = GetPath(tostring(cache))

	local status, child = pcall(Exiftool, job.file.url)

	if not status or child == nil then
		status, child = pcall(Mediainfo, job.file.url, cache_dir)

		if not status or child == nil then
			local error = ui.Line {
				ui.Span("Make sure exiftool or mediainfo is installed and in your PATH")
			}

			local p = ui.Text(error)
				:area(job.area)
				:wrap(ui.Wrap.YES)

			ya.preview_widget(job, { p })
			return
		end
	end

	local metadata = ReadMetadata(child)

	if not metadata then
		return self:fallback_to_builtin()
	end

	-- Cover art occupies the upper half
	local image_height = math.floor(job.area.h / 2)
	local metadata_height = job.area.h - image_height

	local image_area = ui.Rect {
		x = job.area.x,
		y = job.area.y,
		w = job.area.w,
		h = image_height,
	}

	-- Split metadata into two columns, preserving order
	local half = math.ceil(#metadata / 2)
	local left_items = {}
	local right_items = {}

	for i = 1, half do
		table.insert(left_items, metadata[i])
	end

	for i = half + 1, #metadata do
		table.insert(right_items, metadata[i])
	end

	local column_width = math.floor(job.area.w / 2)

	local left_area = ui.Rect {
		x = job.area.x,
		y = job.area.y + image_height,
		w = column_width,
		h = metadata_height,
	}

	local right_area = ui.Rect {
		x = job.area.x + column_width,
		y = job.area.y + image_height,
		w = job.area.w - column_width,
		h = metadata_height,
	}

	local left = MakeLines(left_items, 1, #left_items)
		:area(left_area)

	local right = MakeLines(right_items, 1, #right_items)
		:area(right_area)

	ya.preview_widget(job, { left, right })

	if self:preload(job) == true then
		ya.image_show(cache, image_area)
	end
end

function M:seek(job)
	local h = cx.active.current.hovered

	if h and h.url == job.file.url then
		ya.manager_emit("peek", {
			tostring(math.max(0, cx.active.preview.skip + job.units)),
			only_if = tostring(job.file.url),
		})
	end
end

function M:preload(job)
	local cache = ya.file_cache(job)

	if not cache or fs.cha(cache) then
		return true
	end

	local output = Command("exiftool")
		:arg {
			"-b",
			"-CoverArt",
			"-Picture",
			tostring(job.file.url),
		}
		:stdout(Command.PIPED)
		:stderr(Command.PIPED)
		:output()

	if not output then
		return true, Err("Couldn't extract cover art")
	end

	return fs.write(cache, output.stdout) and true or false
end

return M

