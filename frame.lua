select(2, ...) 'tp'

-- Trade Prince (the owner, 2026-11-23, decision 4 on the 0.3 plan): the Sniper and Post tabs read
-- Deals and Sell. Only the label: the tabs keep their names in code, saved settings and /prince commands.
TAB_LABELS = {Sniper = 'Deals', Post = 'Sell'}
-- the words on the Full scan's cover, at most this wide, and the tabs it covers, by their names in code (the cover: below
-- the Full scan button)
SCAN_COVER_WIDTH = 420
SCAN_COVERED = {Search = true, Sniper = true, Post = true, Auctions = true, Bids = true, Professions = true}
-- each tab's mark before its name (2026-12-01, the owner's choice of the mockup's option D: gui.tabs, tab-*.tga)
TAB_MARKS = {Search = 'search', Sniper = 'deals', Post = 'sell', Auctions = 'auctions', Bids = 'bids', Results = 'results',
    Professions = 'professions'}

local gui = require 'tp.gui'
local scan = require 'tp.core.scan'
local search = require 'tp.tabs.search'
local info = require 'tp.util.info'

function event.LOADED()
	for _, v in ipairs(tab_info) do
		tabs:create_tab(TAB_LABELS[v.name] or v.name, TAB_MARKS[v.name]) -- Trade Prince: the label only; the tab keeps its name
	end
	-- the saved position and size are in the window's own scale, so the scale comes first
	account_data.scale = clean_scale(account_data.scale)
	frame:SetScale(account_data.scale)
	restore_window()
	gui.snap_hairlines() -- (one pixel at the window's own scale, now it has it)
	account_data.background_opacity = gui.set_background_opacity(account_data.background_opacity)
	if account_data.fullscreen then
		set_fullscreen(true, true)
	end
	if register_options_panel then
		register_options_panel()
	end
end

-- Forever: the window can be resized from its bottom right corner (double-click the corner for the
-- default size), and it remembers its size and position.
local DEFAULT_WIDTH, DEFAULT_HEIGHT = 1100, 660
local MIN_WIDTH, MIN_HEIGHT = 1000, 549
-- Trade Prince (2026-11-26, the direction: "A title bar: "Trade Prince" at the left, the six tabs beside it
-- as words ... the close cross at the right"): the top is the title bar (gui.title_bar, gui.TITLE_BAR
-- high), and in it, right of the tabs and before the cross, what belongs to every tab: Find upgrades, the
-- prices' age, the gold and the settings gear. A tab's page starts under it (gui.WINDOW_TOP). The bar at
-- the bottom holds Full scan at the left (the scan bar's words in its place while something reads), the
-- footer at the right. (The game's portrait
-- frame, its title strip and toolbar, 56 high, and the tabs under it, until that night; then a row of its
-- own under the title bar, 32 high, with the Watch list, the prices' age, Find upgrades, the gear and Full
-- scan, until the owner's next morning: "with the watchlist gone ... move the remaining elements of that
-- row into the header and footer, I.e. data age and settings into the header and the full scan button
-- into the footer next to the scan progress bar, this way we save a full row of space".)
local TOP_BAR_HEIGHT = gui.WINDOW_TOP
local BOTTOM_BAR_HEIGHT = gui.BOTTOM_BAR

local function max_size()
	local scale = frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
	return max(MIN_WIDTH, UIParent:GetWidth() / scale), max(MIN_HEIGHT, UIParent:GetHeight() / scale)
end

function save_window()
	if account_data.fullscreen then return end
	local window = account_data.window
	window.width, window.height = frame:GetWidth(), frame:GetHeight()
	local point, _, relative_point, x, y = frame:GetPoint(1)
	window.point, window.relative_point, window.x, window.y = point, relative_point, x, y
end

-- the window keeps its top left corner where it is; sizing and scaling then grow it to the right
-- and down only. Sizing from the corner while it hung from another point (it starts out anchored
-- by its left edge) could make the window jump to full screen on a single click.
function M.anchor_top_left()
	local left, top = frame:GetLeft(), frame:GetTop()
	local point, relative, relative_point, x, y = frame:GetPoint(1)
	-- already there: leave it, so a click never moves the window by a rounding error
	if point == 'TOPLEFT' and relative == UIParent and relative_point == 'BOTTOMLEFT' and left and top
		and abs((x or 0) - left) < .5 and abs((y or 0) - top) < .5 then
		return
	end
	if left and top then
		frame:ClearAllPoints()
		frame:SetPoint('TOPLEFT', UIParent, 'BOTTOMLEFT', left, top)
	end
end

MIN_SCALE, MAX_SCALE = .7, 1.5

-- window scale, 70% to 150% (the Scale setting and /prince scale)
function M.clean_scale(scale)
	return bounded(MIN_SCALE, MAX_SCALE, floor((tonumber(scale) or 1) * 20 + .5) / 20)
end

function M.set_window_scale(scale)
	scale = clean_scale(scale)
	anchor_top_left()
	local left, top = frame:GetLeft(), frame:GetTop()
	local old = frame:GetScale()
	frame:SetScale(scale)
	gui.snap_hairlines() -- (a hairline is one pixel at the new scale)
	-- keep the top left corner in place on screen: anchor offsets are in the window's own scale
	if left and top and old and old > 0 then
		frame:ClearAllPoints()
		frame:SetPoint('TOPLEFT', UIParent, 'BOTTOMLEFT', left * old / scale, top * old / scale)
	end
	-- never bigger than the screen at the new scale
	local max_width, max_height = max_size()
	gui.set_size(frame, bounded(MIN_WIDTH, max_width, frame:GetWidth()), bounded(MIN_HEIGHT, max_height, frame:GetHeight()))
	save_window()
	return scale
end

function M.set_fullscreen(enabled, force)
	enabled = enabled and true or false
	if account_data.fullscreen == enabled and not force then return end
	if enabled then
		save_window()
		account_data.fullscreen = true
		local width, height = max_size()
		frame:ClearAllPoints()
		frame:SetPoint('BOTTOMLEFT', UIParent, 'BOTTOMLEFT', 0, 0)
		gui.set_size(frame, width, height)
		frame:SetMovable(false)
		frame:SetResizable(false)
		if resize_grip then resize_grip:Hide() end
	else
		account_data.fullscreen = false
		frame:SetMovable(true)
		frame:SetResizable(true)
		if resize_grip then resize_grip:Show() end
		restore_window()
	end
end

function M.restore_window()
	local window = account_data.window
	local max_width, max_height = max_size()
	local width = bounded(MIN_WIDTH, max_width, window.width or DEFAULT_WIDTH)
	local height = bounded(MIN_HEIGHT, max_height, window.height or DEFAULT_HEIGHT)
	gui.set_size(frame, width, height)
	if window.point then
		frame:ClearAllPoints()
		frame:SetPoint(window.point, UIParent, window.relative_point, window.x, window.y)
	end
end

do
	-- flat (gui.window): the ground, a hairline round it, no game art
	local frame = gui.window('TradePrinceFrame')
	-- Forever: wider, and resizable (see restore_window)
	gui.set_size(frame, DEFAULT_WIDTH, DEFAULT_HEIGHT)
	frame:SetPoint('LEFT', 100, 0)
	frame:SetToplevel(true)
	frame:SetMovable(true)
	frame:SetResizable(true)
	if frame.SetDontSavePosition then frame:SetDontSavePosition(true) end
	frame:EnableMouse(true)
    frame:RegisterForDrag('LeftButton')
    frame:SetScript('OnDragStart', frame.StartMoving)
    frame:SetScript('OnDragStop', function(self)
        self:StopMovingOrSizing()
        save_window()
    end)
	frame:SetClampedToScreen(true)
	-- (its hairlines sized again as it opens: the game's UI scale may have changed while it was closed)
	frame:SetScript('OnShow', function() PlaySound(SOUNDKIT.AUCTION_WINDOW_OPEN); gui.snap_hairlines() end)
	-- Trade Prince: window_closed, not C_AuctionHouse.CloseAuctionHouse: the visit ends only when
	-- no other window (Blizzard's) is using it (core/session.lua)
	frame:SetScript('OnHide', function() PlaySound(SOUNDKIT.AUCTION_WINDOW_CLOSE); window_closed() end)
	gui.close_on_escape(frame) -- Trade Prince: Escape closes it without writing into the game's UISpecialFrames
	-- everything under the top bar; each tab's frame fills it
	-- (inset by the window's margin, gui.EDGE: a tab's rows and tables start and end at its edges)
	frame.body = CreateFrame('Frame', nil, frame)
	frame.body:SetPoint('TOPLEFT', gui.EDGE, -TOP_BAR_HEIGHT)
	frame.body:SetPoint('BOTTOMRIGHT', -gui.EDGE, 0)
	frame.content = CreateFrame('Frame', nil, frame)
	-- (under the two rows of controls every tab has, gui.page_row, or under the first where the tab has one: place_content)
	frame.content:SetPoint('TOPLEFT', frame.body, 'TOPLEFT', 0, -gui.CONTENT_TOP)
	frame.content:SetPoint('BOTTOMRIGHT', frame.body, 'BOTTOMRIGHT', 0, BOTTOM_BAR_HEIGHT)
	frame:Hide()
	M.frame = frame
end
-- The content's top for a tab of rows rows (0.10, item 13: a row with nothing in it closes; tp.tab's rows): under the
-- second row, or under the first. Set as the tab opens (main.lua, on_tab_click); touched only when it changes.
do
	local placed = 2
	function M.place_content(rows)
		rows = rows == 1 and 1 or 2
		if rows == placed then
			return
		end
		placed = rows
		local content = frame.content
		content:ClearAllPoints()
		content:SetPoint('TOPLEFT', frame.body, 'TOPLEFT', 0, -(rows == 1 and gui.CONTENT_TOP_ONE or gui.CONTENT_TOP))
		content:SetPoint('BOTTOMRIGHT', frame.body, 'BOTTOMRIGHT', 0, BOTTOM_BAR_HEIGHT)
	end
end
do
    -- the scan bar (gui.status_bar), at the foot's left at the window's margin, on the foot's middle: its
    -- words while something reads and for a few seconds after, a thin bar under them; else nothing, and
    -- Full scan in its place (below). What a tab puts in the foot goes after it (Clear, the Auctions tab's
    -- line about the selected auction): it keeps its place and size whatever it shows.
    local status_bar = gui.status_bar(frame.content)
    status_bar:SetWidth(265)
    status_bar:SetHeight(14)
    status_bar:SetPoint('LEFT', frame, 'BOTTOMLEFT', gui.EDGE, BOTTOM_BAR_HEIGHT / 2)
    status_bar:update_status(1, 1)
    M.status_bar = status_bar
end
do
	-- the title bar: the name at the left, the tabs beside it (made at LOADED, gui.tabs), the close
	-- cross at the right, a hairline under it all (gui.title_bar)
	-- (the crest in place of the mark and the name since 2026-12-01: brand.CREST; the gold frame round the window the
	-- same day, gui.gold_frame)
	local name, close = gui.title_bar(frame, require('tp.brand').wordmark(), true)
	gui.gold_frame(frame)
	M.window_title = name
	close_button = close
	tabs = gui.tabs(frame, name)
	tabs._on_select = function(id)
		on_tab_click(id)
		update_scan_cover() -- (a tab a Full scan changes is covered at once as it opens; Results never)
	end
	-- (2026-11-30) a tab that cannot be chosen now is not opened (main.lua, tab_usable: away from the auction house
	-- only those that work anywhere): false then; nil closes the open tab
	function M.set_tab(id)
		if id and not tab_usable(id) then
			return false
		end
		tabs:select(id)
		return true
	end
	-- a count on a tab, by the tab's name in code ('Sniper', 'Auctions'): gui.tabs set_count
	function M.set_tab_count(name, count, count_color)
		for i, tab in ipairs(tab_info) do
			if tab.name == name then
				tabs:set_count(i, count, count_color)
			end
		end
	end
end
-- (2026-11-26, the second critique's issue 3: the window's row read as part of each tab's page; a hairline
-- went under it, as under the title bar. With the row gone the title bar's own hairline, gui.title_bar, is
-- the one between what is the window's and each tab's page, whose two rows of controls have no rule
-- between them.)
-- the corner's grip (gui.resize_grip; the footer's words end gui.GRIP_ROOM in from the edge, left of it)
resize_grip = gui.resize_grip(frame, {min_width = MIN_WIDTH, min_height = MIN_HEIGHT, width = DEFAULT_WIDTH,
	height = DEFAULT_HEIGHT, saved = function() save_window() end, anchor = function() anchor_top_left() end})
do
	-- Blizzard UI: in the title bar beside the price sources since 0.10 (item 14: "Blizzard UI answers the first Reddit
	-- thread's loudest complaint and was the quietest thing on screen"), a check button, ticked while the Blizzard window
	-- is shown (on or off: gui.set_kind). Gray words in the foot, left of the version, from the design until then.
	local btn = gui.button(frame, gui.font_size.small)
	btn:SetHeight(gui.CONTROL_HEIGHT)
	btn:SetText('Blizzard UI')
	gui.set_kind(btn, 'check')
	btn:fit()
	function btn:set_lit(on)
		self.lit = on and true or false
		gui.set_selected(self, self.lit)
	end
	btn:SetScript('OnClick',function()
		set_blizzard_frame_shown(not blizzard_frame_shown())
	end)
	gui.hint(btn, function() return blizzard_frame_shown() and 'Hide the Blizzard auction house' or 'Show the Blizzard auction house' end,
		'It opens on top of Trade Prince. Click Trade Prince to bring it back to the front.', function() return away() and gui.note(NEEDS_HOUSE) end)
	btn:SetMotionScriptsWhileDisabled(true)
    blizzard_button = btn
    -- lit while the Blizzard window is shown, so its state is always visible
    function M.update_blizzard_button()
        btn:set_lit(blizzard_frame_shown())
    end
end
do
    -- Full scan: until 0.10 a button at the foot's left where the scan bar is, shown while the bar was idle: while a scan
    -- read, its words and thin bar took this place, and a few seconds after it ended Full scan was back.
    -- (The owner, 2026-11-26: "the full scan button into the footer next to the scan progress bar"; at the right end of
    -- the window's row under the title bar until then. Quiet words that were clicked (gui.link) from that morning, the
    -- coordinator's review of the foot, until 2026-12-01: the beta testers, "the Full scan button should be clearer".
    -- A button as every other, not the accent's: the accent is each tab's own next step, Buy, Post, Start.) As wide as
    -- its longest words, so the foot does not move as its time left counts down.
    -- Since 0.10 (item 14: "A state stood at one corner and its action at the other"; it moves decision 10's Full scan)
    -- the Full scan is the title bar's Scan, the age of the last one, clicked (made with the price sources, below:
    -- full_scan_button). The foot's left holds the scan bar alone, its words while something reads.
    -- Forever: a full scan uses C_AuctionHouse.ReplicateItems, which the server allows once every 15 minutes
    -- (from the last request by any addon, replicate_asked, or our last Full scan, replicate_time: core/scan.lua,
    -- watch_replicate; since 0.10.0)
    local function seconds_until_scan()
        return max(0, max(account_data.replicate_time, account_data.replicate_asked or 0) + scan.REPLICATE_COOLDOWN - time())
    end
    -- Whether Scan can be clicked: not while it cools down (its tip says the time left, its words the age of the last),
    -- while one runs, or away from the auction house. Asked by the window's clock twice a second while the window is open
    -- (no OnUpdate of its own); Enable and Disable redraw only when the state changes (gui.link).
    function M.update_scan_button()
        local btn = full_scan_button
        if not btn then
            return
        end
        if seconds_until_scan() == 0 and not scan.is_full_scan() and not away() then
            btn:Enable()
        else
            btn:Disable()
        end
    end
    -- Scan's mouse-over, after the age of the last (price_status_tip): when it can run, what it does
    function M.scan_tip_lines()
        local seconds = seconds_until_scan()
        local first = seconds > 0 and format('Full scan available again in %d:%02d. Trade Prince waits 15 minutes between Full scans.', floor(seconds / 60), seconds % 60)
            or 'A Full scan records prices of everything on the auction house.'
        if away() then
            return first, gui.note(NEEDS_HOUSE)
        end
        -- (one runs as the house opens unless Settings says not: main.lua, AUCTION_HOUSE_SHOW)
        local on_open = scan_on_open() and 'One runs as you open the auction house (Settings, Full scan on open); a search you start stops it. ' or ''
        -- (with our data in use it is optional; without it, two of them show what sells: core/scan_sales.lua)
        if require('tp.core.price').data_active() then
            return first, gui.note(on_open .. 'Optional: Trade Prince data prices everything.')
        elseif require('tp.core.price').tsm_active() then
            -- (2026-12-02: TSM's prices in use, the public build's: the scans add what TSM lacks)
            return first, gui.note(on_open .. 'TradeSkillMaster prices most items; two Full scans 15 minutes to 2 hours apart add what it lacks, such as gear with an ending.')
        end
        return first, gui.note(on_open .. 'Two of them 15 minutes to 2 hours apart show what sells, which Good, Maybe and Skip go by.')
    end
    -- the title bar's Scan's note, under its source line (price_status_tip): when it can run again, else what it is for
    -- beside the other sources, else that one runs as the house opens
    function M.scan_link_note()
        local seconds = seconds_until_scan()
        if seconds > 0 then
            return format('Full scan available again in %d:%02d.', floor(seconds / 60), seconds % 60)
        elseif away() then
            return gui.note(NEEDS_HOUSE)
        elseif require('tp.core.price').data_active() then
            return gui.note('Optional: Trade Prince data prices everything.')
        elseif require('tp.core.price').tsm_active() then
            return gui.note('TradeSkillMaster prices most items; the scans add what it lacks.')
        end
        return scan_on_open() and gui.note('One runs as you open the auction house.') or nil
    end
    -- Starts a Full scan (PR #37, Dragoy). The button calls this, and so does the auction house opening
    -- with Full scan on open (auto: main.lua); clicked while on cooldown, it says when the next one is
    -- allowed instead of silently doing nothing. (The Deals tab's notice had a Full scan button of its own
    -- until 2026-11-26; it says where this one is now.) follow: the list another addon asked for has come,
    -- read as our own (core/scan.lua, on_others_full_scan; since 0.10.0): nothing is asked, so no cooldown, and it
    -- waits for any search running (as a Deals round, it stops none; a search started stops it, as ours).
    function M.start_full_scan(auto, follow)
        if scan.is_full_scan() or ((auto or follow) and scan.is_scanning()) or away() then
            return
        end
        local seconds = seconds_until_scan()
        if seconds > 0 and not follow then
            if not auto then
                print(format('Full scan is available again in %d:%02d. Trade Prince waits 15 minutes between Full scans.', floor(seconds / 60), seconds % 60))
            end
            return
        end
        local count, shown_percent = 0
        scan.start{
            type = 'list',
            priority = follow and scan.PRIORITY_WATCH or auto and scan.PRIORITY_BACKGROUND or scan.PRIORITY_USER,
            queries = {{blizzard_query = {}}},
            get_all = true,
            follow = follow,
            on_scan_start = function()
                M.full_scan_share, M.full_scan_reading_since = 0, nil
                status_bar:update_status(0, 0)
                -- the server takes several seconds before the list arrives; say
                -- so, or the scan looks stuck
                status_bar:set_text(follow and 'Full scan: reading another addon\'s list...' or 'Full scan: waiting for the auction house...')
                search.clear_selection()
                update_scan_button() -- (faded at once, its time left on it)
                update_scan_cover() -- (the tabs covered at once: the cover, below)
            end,
            -- since launch the answer can take minutes; show how long so far. (Short enough for the scan bar at the
            -- smallest window, 10:00 the longest: 2026-12-01, AddonSim cut "... so far. A search now would stop it."
            -- once a Full scan ran at every opening; a search stopping it the settings and the button's tip say.)
            on_wait = function(seconds)
                if seconds >= 5 then
                    status_bar:set_text(format('Full scan: waiting for the auction house, %d:%02d', floor(seconds / 60), seconds % 60))
                end
            end,
            -- how far the read is, once per pause of the scan (no auction record is
            -- built for a Full scan any more, and the bar was redrawn for every auction)
            on_progress = function(done, total)
                count = done
                if total > 0 then
                    -- (the cover's large bar and its time left: update_scan_cover)
                    M.full_scan_share = done / total
                    if not full_scan_reading_since then M.full_scan_reading_since = GetTime() end
                    status_bar:update_status(done / total, 0)
                    local percent = floor(done / total * 100)
                    if percent ~= shown_percent then
                        shown_percent = percent
                        status_bar:set_text(format('Full scan: reading auctions, %d%%', percent))
                    end
                end
            end,
            -- (its result in the bar for a few seconds: gui.status_bar)
            on_abort = function()
                status_bar:update_status(1, 1)
                status_bar:set_text('Full scan stopped')
                update_scan_button()
                update_scan_cover(true)
            end,
            on_complete = function(result)
                -- nothing more in the chat when the auction house never answered (the scan said why)
                local line = scan.full_scan_summary(result, count)
                status_bar:update_status(1, 1)
                status_bar:set_text(line and 'Full scan: ' .. count_text(count, 'auction') .. ' recorded' or 'Full scan: no answer, nothing recorded')
                update_scan_button()
                update_scan_cover(true)
                if line then
                    print(line)
                    -- (and what its comparison with the last Full scan came to: core/scan_sales.lua)
                    local full = result and result.full
                    local compared = full and require('tp.core.scan_sales').result_line(full.sales, full.sales_why, full.sales_gap, full.sales_house)
                    if compared then
                        print(compared)
                    end
                end
            end,
        }
    end
    -- (the list another addon asked for: registered once every file is loaded, core/scan.lua after this one)
    function event.LOADED()
        scan.on_others_full_scan(function() start_full_scan(nil, true) end)
    end
end
do
    -- Trade Prince (2026-12-01, the owner: "can we have a placeholder 'waiting for full scan to complete' before we show
    -- what's on each panel? Otherwise we get constant flickering of items in the table, etc. ... I would rather we just
    -- block the user out while a scan is running"; then: "I dont want the 'waiting for the Full scan' panel to be over the
    -- tab navigation button, but on each of the screens that are impacted by a full scan, i.e. mainly the tables with
    -- items"): while a Full scan runs, a cover over the page's figures and tables (tp.frame.content) on the tabs whose
    -- items and prices it changes (SCAN_COVERED: all but Results, which is the player's own history). The title bar and
    -- each tab's two rows stay (a search started there stops the Full scan, as it always did). It says what is under way
    -- and how far (the scan bar's own words), takes every click and the wheel, and has one way out, Stop the Full scan.
    -- Shown and taken away by the window's clock (update_scan_cover, twice a second while the window is open; at once
    -- as a Full scan starts and ends, and as a tab is opened), touched only when it changes.
    local cover = CreateFrame('Frame', nil, frame)
    cover:SetPoint('TOPLEFT', frame.content, 'TOPLEFT', 0, 0)
    cover:SetPoint('BOTTOMRIGHT', frame.content, 'BOTTOMRIGHT', 0, 0)
    cover:EnableMouse(true)
    cover:SetScript('OnMouseWheel', function() end)
    if cover.EnableMouseWheel then cover:EnableMouseWheel(true) end
    -- (over the pages, which nest their tables a few levels deep: set as it shows, the window may have been raised)
    cover:SetScript('OnShow', function(self) self:SetFrameLevel(frame:GetFrameLevel() + 60) end)
    local fill = cover:CreateTexture(nil, 'BACKGROUND')
    fill:SetTexture([[Interface\Buttons\WHITE8X8]])
    fill:SetAllPoints()
    fill:SetVertexColor(color.window.background())
    local title = gui.label(cover, gui.font_size.large)
    gui.text_color(title, color.value)
    title:SetPoint('BOTTOM', cover, 'CENTER', 0, gui.GROUP_GAP)
    title:SetText('Full scan under way')
    local words = gui.label(cover, gui.font_size.medium)
    words:SetPoint('TOP', title, 'BOTTOM', 0, -gui.GAP)
    words:SetWidth(SCAN_COVER_WIDTH)
    words:SetWordWrap(true)
    words:SetJustifyH('CENTER')
    words:SetText('Trade Prince is reading every auction on the house, so its prices are right and it learns what sells. The tables come back when it is done.')
    local progress = gui.label(cover, gui.font_size.small)
    gui.text_color(progress, color.label.enabled)
    progress:SetPoint('TOP', words, 'BOTTOM', 0, -gui.GROUP_GAP)
    -- (0.10, item 18: "a large bar with the time left while one runs"): how far the read is, the bar the scan bar's
    -- accent on a control's ground, and the time left from how fast it has gone so far, once a tenth is read
    local track = cover:CreateTexture(nil, 'ARTWORK')
    track:SetTexture([[Interface\Buttons\WHITE8X8]])
    track:SetSize(SCAN_COVER_WIDTH, 8)
    track:SetPoint('TOP', progress, 'BOTTOM', 0, -gui.GAP)
    track:SetVertexColor(color.input.background())
    local filled = cover:CreateTexture(nil, 'OVERLAY')
    filled:SetTexture([[Interface\Buttons\WHITE8X8]])
    filled:SetPoint('TOPLEFT', track, 'TOPLEFT', 0, 0)
    filled:SetPoint('BOTTOMLEFT', track, 'BOTTOMLEFT', 0, 0)
    filled:SetWidth(1)
    filled:SetVertexColor(color.accent.background())
    local left = gui.label(cover, gui.font_size.small)
    gui.text_color(left, color.label.enabled)
    left:SetPoint('TOP', track, 'BOTTOM', 0, -gui.GAP)
    M.scan_cover_bar, M.scan_cover_left = filled, left
    -- "About 3 min left", "Under a minute left"; '' until a tenth is read
    function M.scan_time_left(share, since, now)
        if not (share and since) or share < .1 or share >= 1 then
            return ''
        end
        local left = (now - since) * (1 - share) / share
        return left < 60 and 'Under a minute left' or format('About %s left', count_text(math.ceil(left / 60), 'min', 'min'))
    end
    local stop = gui.button(cover)
    stop:SetText('Stop the Full scan')
    gui.set_size(stop, 150, gui.CONTROL_HEIGHT)
    gui.set_tone(stop, 'undo')
    stop:SetPoint('TOP', left, 'BOTTOM', 0, -gui.GROUP_GAP)
    stop:SetScript('OnClick', function()
        if scan.is_full_scan() then
            scan.abort()
        end
        update_scan_cover(true)
    end)
    gui.hint(stop, 'Stop the Full scan', 'Stops it and shows the tables again. The next Full scan can start 15 minutes after this one began.')
    -- (2026-12-02, the owner: "whenever a scan is ongoing we should put on the screen that "if you download TSM you don't
    -- have to scan" or something similar so we automatically encourage the users to get the TSM data to get the most out
    -- of the Addon") under Stop, while neither TSM's prices nor our data are in use: what TSM's desktop app brings in
    -- place of the wait (with it, no Full scan runs by itself: tp.scan_on_open). In the note's tan, as a note.
    local tsm_tip = gui.label(cover, gui.font_size.small)
    gui.text_color(tsm_tip, color.text.disabled)
    tsm_tip:SetPoint('TOP', stop, 'BOTTOM', 0, -gui.GROUP_GAP)
    tsm_tip:SetWidth(SCAN_COVER_WIDTH)
    tsm_tip:SetWordWrap(true)
    tsm_tip:SetJustifyH('CENTER')
    tsm_tip:SetText('With TradeSkillMaster and its desktop app, Trade Prince has prices and what sells from your first visit, without waiting for Full scans.')
    tsm_tip:Hide()
    cover:Hide()
    M.scan_cover, M.scan_cover_title, M.scan_cover_progress, M.scan_cover_stop = cover, title, progress, stop
    M.scan_cover_words, M.scan_cover_tsm = words, tsm_tip
    -- off: taken away now (a Full scan's end, whose state the scan clears just after its last word)
    local shown, said, drawn_width, drawn_left
    function M.update_scan_cover(off)
        local open = get_tab()
        local on = not off and scan.is_full_scan() and open ~= nil and SCAN_COVERED[open.name] == true
        if on ~= shown then
            shown = on
            if on then
                local price = require 'tp.core.price'
                if price.tsm_active() or price.data_active() then tsm_tip:Hide() else tsm_tip:Show() end
                cover:Show()
            else
                cover:Hide()
            end
        end
        local now = on and (status_bar.drawn_text ~= '' and status_bar.drawn_text or 'Waiting for the auction house...') or nil
        if on and now ~= said then
            said = now
            progress:SetText(now)
        end
        if on then
            local share = full_scan_share or 0
            local width = max(1, floor(SCAN_COVER_WIDTH * share))
            if width ~= drawn_width then
                drawn_width = width
                scan_cover_bar:SetWidth(width)
            end
            local words = scan_time_left(share, full_scan_reading_since, GetTime())
            if words ~= drawn_left then
                drawn_left = words
                scan_cover_left:SetText(words)
            end
        end
    end
end
do
    -- settings (background opacity, scale, default duration, look, tooltip lines), behind
    -- a gear in the top bar. Since 2026-11-26 in the title bar, just before the close cross, a mark as the
    -- cross is (gui.mark_button: no box, gray, white under the mouse and while its popup is open); a box in
    -- the window's row under the title bar until that row went.
    local icon
    local btn = gui.mark_button(frame, function(...) if icon then icon:SetVertexColor(...) end end)
    btn:SetPoint('RIGHT', close_button, 'LEFT', 0, 0)
    icon = btn:CreateTexture(nil, 'ARTWORK')
    icon:SetTexture([[Interface\AddOns\TradePrince\textures\gear.tga]])
    icon:SetSize(14, 14)
    icon:SetPoint('CENTER')
    btn.icon = icon
    btn:set_lit(false)
    gui.hint(btn, 'Settings')
    settings_button = btn

    -- two columns, as in the mockup a tester approved (2026-10-08): Window, Posting,
    -- Buying and General on the left, tooltip lines on the right.
    -- shared builder populates both the AH gear popup and the
    -- Blizzard Options > AddOns > Trade Prince canvas panel so every control stays 100% synced.
    local TOOLTIP_LINES = {
        {'value', 'Value', 'Price from your latest scan', 'The lowest price your latest scan of the item saw.'},
        -- the usual price could only go with Value. Since
        -- build 4 a percent on the Value line, so the saved key stays "usually"
        {'usually', '% of usual', nil, "After Value: Value as a percent of the usual price over the last days, the same number and colors as the Search tab's % of usual column."},
        {'daily', 'Today', "Today's lowest, against the usual", "Today's lowest price, and how it compares with the usual price."},
        {'merchant_sell', 'Vendor sell price', nil, 'What a vendor pays you for it.'},
        {'merchant_buy', 'Vendor buy price', nil, 'What a vendor sells it for, once you have seen it at one.'},
        {'disenchant_value', 'Disenchant value', nil, 'What its disenchant materials are worth.'},
        {'disenchant_distribution', 'Disenchants into', nil, 'Which materials it can give, and how likely each is.'},
        -- the crate lines had no switch
        {'crate', 'Waylaid Crates', 'Cheapest fill price', 'Under a Waylaid Crate: what each bundle it asks for costs, the cheapest in gold, and how many you already have.'},
        -- full stack by default, hold Shift for 1 item
        {'stack', 'Stack prices by default', 'Hold Shift for 1 item', 'Show Vendor, Value and Today prices for the whole stack by default, and hold Shift for 1 item. Off: show 1 item by default and hold Shift for the stack.'},
        {'money_icons', 'Coin icons', 'Gold, silver and copper coins', 'Show prices in tooltips with gold, silver and copper coins instead of text.'},
    }

    local function percent(x) return floor(x * 100 + .5) .. '%' end
    -- (the gear's popup is as high as its longer column needs and its margin under it: POPUP_HEIGHT, worked
    -- out below from the rows build_settings_body lays out; 452 until 2026-11-26, the renderer: about 60
    -- empty under both columns)

    local refresh_views = {}
    local function refresh()
        for _, fn in ipairs(refresh_views) do
            fn()
        end
    end
    M.refresh_settings = refresh

    -- the switches and chat commands both come here, so they behave the same
    function M.set_buy_confirm(on)
        account_data.buy_confirm = on and true or false
        refresh()
    end
    function M.set_buy_default(mode)
        account_data.buy_default = mode == 'stack' and 'stack' or '1'
        refresh()
    end
    function M.set_right_click_post(on)
        account_data.right_click_post = on and true or false
        refresh()
    end
    -- (the player's choice from now on: scan_on_open in main.lua is the default until one is made)
    function M.set_scan_on_open(on)
        account_data.scan_on_open = on and true or false
        refresh()
    end
    -- the minimap button (main.lua)
    function M.set_minimap_button(on)
        account_data.minimap_button = on and true or false
        show_minimap_button()
        refresh()
    end
    -- the Deals tab's sound when it finds a deal (tabs/deals/core.lua, alert)
    function M.set_deal_sound(on)
        account_data.sniper_sound = on and true or false
        refresh()
    end
    function M.set_background_opacity(opacity)
        account_data.background_opacity = gui.set_background_opacity(opacity)
        refresh()
    end
    function M.change_window_scale(scale)
        account_data.scale = set_window_scale(scale)
        refresh()
    end

    local function build_settings_body(parent, top_y, width, pad, column, resize_popup)
        local left_x = pad
        local right_x = width - pad - column

        -- a section's heading: gray words, the label size (the game's gold capitals until 2026-11-26)
        local function section(p, x, y, text)
            local label = gui.label(p, gui.font_size.small)
            label:SetPoint('TOPLEFT', x, y)
            label:SetText(text)
            return label
        end

        local function row(p, x, y, height, name, hint, tip, tip_anchor)
            local r = CreateFrame('Frame', nil, p)
            r:SetPoint('TOPLEFT', x, y)
            gui.set_size(r, column, height)
            r:EnableMouse(true)
            local label = gui.label(r, gui.font_size.medium)
            label:SetText(name)
            gui.text_color(label, color.text.enabled)
            if hint then
                label:SetPoint('TOPLEFT', 0, -3)
                -- the line under a setting's name in the note gray, as on the page of Trade Prince's own
                -- settings (gui/settings.lua; the label gray here until 2026-11-26)
                local small = gui.label(r, gui.font_size.small)
                small:SetPoint('TOPLEFT', label, 'BOTTOMLEFT', 0, -2)
                gui.text_color(small, color.text.disabled)
                small:SetText(hint)
                r.hint = small
            else
                label:SetPoint('LEFT', 0, 0)
            end
            r.label = label
            if tip then
                r.tip_anchor = tip_anchor or 'ANCHOR_RIGHT'
                gui.hint(r, name, tip[1], gui.note(tip[2]))
            end
            return r
        end

        local function stepper(r)
            local plus = gui.button(r, gui.font_size.large)
            gui.set_size(plus, 26, 24)
            plus:SetPoint('RIGHT', 0, 0)
            plus:SetText('+')
            local value = gui.label(r, gui.font_size.medium)
            value:SetWidth(46)
            value:SetJustifyH('CENTER')
            value:SetPoint('RIGHT', plus, 'LEFT', -2, 0)
            gui.text_color(value, color.text.enabled)
            local minus = gui.button(r, gui.font_size.large)
            gui.set_size(minus, 26, 24)
            minus:SetPoint('RIGHT', value, 'LEFT', -2, 0)
            minus:SetText('-')
            return minus, value, plus
        end

        -- a row's few choices: radio buttons at its right end (gui.radio_row), each width wide and saying
        -- on mouse over what the row says
        local function choices(r, name, tip, list, width, get, set)
            for _, choice in ipairs(list) do
                choice.width, choice.title, choice.tip, choice.lines = width, name, tip[1], {gui.note(tip[2])}
            end
            local radios = gui.radio_row(r, list, get, set, r.tip_anchor)
            radios:SetPoint('RIGHT', 0, 0)
            return radios
        end

        -- left column: Window
        section(parent, left_x, top_y, 'Window')
        local opacity_minus, opacity_value, opacity_plus = stepper(row(parent, left_x, top_y - 16, 30, 'Background',
            nil, {'How solid the window is, from 50% to 100%. Text and buttons stay solid.', '/prince opacity'}))
        local scale_minus, scale_value, scale_plus = stepper(row(parent, left_x, top_y - 46, 30, 'Scale',
            nil, {'The size of the whole window, from 70% to 150%.', '/prince scale'}))
        local fullscreen_row = row(parent, left_x, top_y - 76, 30, 'Full screen', nil,
            {'Fills the screen with the Trade Prince window. Turn it off to restore the previous size and position.'})
        local fullscreen_switch = gui.switch(fullscreen_row)
        fullscreen_switch:SetPoint('RIGHT', 0, 0)
        fullscreen_switch.on_click = function()
            set_fullscreen(not account_data.fullscreen)
            refresh_settings()
        end
        opacity_minus:SetScript('OnClick', function() set_background_opacity(account_data.background_opacity - .05) end)
        opacity_plus:SetScript('OnClick', function() set_background_opacity(account_data.background_opacity + .05) end)
        scale_minus:SetScript('OnClick', function() change_window_scale((account_data.scale or 1) - .05) end)
        scale_plus:SetScript('OnClick', function() change_window_scale((account_data.scale or 1) + .05) end)

        -- left column: Posting, Buying and General (POSTING_TOP under the top, its last row ending
        -- POSTING_HEIGHT under its own top: Minimap button's, 272 down and 36 high; Auto Full scan's until 2026-11-30)
        local POSTING_TOP, POSTING_HEIGHT = 114, 338
        local posting = CreateFrame('Frame', nil, parent)
        gui.set_size(posting, column, POSTING_HEIGHT)
        section(posting, 0, 0, 'Posting')
        local length_tip = {'How long new auctions last unless you pick another length on the Sell tab.', '/prince post duration'}
        local length_row = row(posting, 0, -16, 30, 'Default duration', nil, length_tip)
        -- (their words, the game's lengths in hours, are written when shown: util/info.lua loads after this file)
        local length_radios = choices(length_row, 'Default duration', length_tip, {{key = 1, text = ''}, {key = 2, text = ''}, {key = 3, text = ''}}, 50,
            function() return account_data and account_data.post_duration end,
            function(i)
                account_data.post_duration = i
                refresh()
            end)

        -- right-click bag opens Post
        local right_click_row = row(posting, 0, -46, 36, 'Right-click bag to sell', 'Always opens the Sell tab',
            {'Right-clicking an item in your bags switches to the Sell tab and loads it, even from Search or Deals. Shift-click and Alt-click still use the current tab.', '/prince right click post'})
        local right_click_switch = gui.switch(right_click_row)
        right_click_switch:SetPoint('RIGHT', 0, 0)
        right_click_switch.on_click = function()
            set_right_click_post(not account_data.right_click_post)
        end

        -- Buying
        section(posting, 0, -92, 'Buying')
        local confirm_row = row(posting, 0, -108, 36, 'Confirm before buying', 'A second click on Confirm',
            {'Buy first shows the price on a Confirm button, and a second click buys. Off: one click on Buy buys. For trade goods and gear, on the Search and Deals tabs.', '/prince buy confirm'})
        local confirm_switch = gui.switch(confirm_row)
        confirm_switch:SetPoint('RIGHT', 0, 0)
        confirm_switch.on_click = function()
            set_buy_confirm(not account_data.buy_confirm)
        end

        local buy_default_tip = {'How many Buy starts at for a trade good on the Search tab: 1, the safer, or Stack, a full stack or what is for sale. The Deals tab starts at the deal\'s units.', '/prince buy quantity'}
        local buy_default_row = row(posting, 0, -144, 30, 'Default quantity', nil, buy_default_tip)
        local buy_default_radios = choices(buy_default_row, 'Default quantity', buy_default_tip, {{key = '1', text = '1'}, {key = 'stack', text = 'Stack'}}, 62,
            function() return account_data and (account_data.buy_default == 'stack' and 'stack' or '1') end, set_buy_default)

        -- Trade Prince (2026-11-26, the critique's issue 6: the Deals tab's action row was spent on settings):
        -- the Deals tab's Sound, here since (tp.account_data.sniper_sound; tabs/deals/core.lua, alert)
        local sound_row = row(posting, 0, -174, 36, 'Sound when a deal is found', 'One for a burst of finds',
            {'Plays a sound when the Deals tab finds a new deal, one for a burst of them. The game\'s icon on the taskbar flashes either way.'})
        local sound_switch = gui.switch(sound_row)
        sound_switch:SetPoint('RIGHT', 0, 0)
        sound_switch.on_click = function()
            set_deal_sound(not account_data.sniper_sound)
        end

        -- General
        section(posting, 0, -220, 'General')
        local scan_on_open_row = row(posting, 0, -236, 36, 'Full scan on open', 'When the auction house opens',
            {'Starts a Full scan as you open the auction house, at most one every 15 minutes. A search you start stops it.',
                'On by default only while your own scans are your only prices.', '/prince auto scan'})
        local scan_on_open_switch = gui.switch(scan_on_open_row)
        scan_on_open_switch:SetPoint('RIGHT', 0, 0)
        scan_on_open_switch.on_click = function()
            set_scan_on_open(not scan_on_open())
        end
        local minimap_row = row(posting, 0, -272, 36, 'Minimap button', 'Opens the window anywhere',
            {'The crowned coin on the minimap\'s edge: a click opens or closes the window, away from the auction house too; drag it round the edge. Off: /prince, or Trade Prince in the minimap\'s addons button.', '/prince minimap'})
        local minimap_switch = gui.switch(minimap_row)
        minimap_switch:SetPoint('RIGHT', 0, 0)
        minimap_switch.on_click = function()
            set_minimap_button(account_data.minimap_button == false)
        end

        -- right column: tooltip lines (per character; ANCHOR_LEFT keeps hover tooltips inside the window)
        local tooltip_title = section(parent, right_x, top_y, 'Tooltip lines')
        local character_note = gui.label(parent, gui.font_size.small)
        character_note:SetPoint('LEFT', tooltip_title, 'RIGHT', gui.LABEL_GAP, 0)
        gui.text_color(character_note, color.text.disabled)
        character_note:SetText('(this character)')
        local tooltip_switches = {}
        local y = top_y - 16
        -- (the right column's foot is where its last row ends: y, after the loop)
        for i, line in ipairs(TOOLTIP_LINES) do
            local key = line[1]
            local height = line[3] and 36 or 30
            local r = row(parent, right_x, y, height, line[2], line[3], {line[4], '/prince tooltip'}, 'ANCHOR_LEFT')
            y = y - height
            local switch = gui.switch(r)
            switch:SetPoint('RIGHT', 0, 0)
            switch.key = key
            switch.row = r
            switch.on_click = function()
                account_data.tooltip[key] = not account_data.tooltip[key]
                refresh_settings()
            end
            tooltip_switches[i] = switch
        end

        local function refresh_one()
            if not (account_data and character_data) then return end
            local opacity = account_data.background_opacity
            opacity_value:SetText(percent(opacity))
            if opacity > gui.MIN_BACKGROUND_OPACITY + .001 then opacity_minus:Enable() else opacity_minus:Disable() end
            if opacity < .999 then opacity_plus:Enable() else opacity_plus:Disable() end
            local scale = account_data.scale or 1
            scale_value:SetText(percent(scale))
            if scale > MIN_SCALE + .001 then scale_minus:Enable() else scale_minus:Disable() end
            if scale < MAX_SCALE - .001 then scale_plus:Enable() else scale_plus:Disable() end
            for i, b in ipairs(length_radios.buttons) do
                b:SetText(info.duration_hours(i) .. 'h')
            end
            length_radios:light()
            buy_default_radios:light()
            if resize_popup then
                parent:SetHeight(POPUP_HEIGHT)
            end
            posting:ClearAllPoints()
            posting:SetPoint('TOPLEFT', left_x, top_y - POSTING_TOP)
            for _, switch in ipairs(tooltip_switches) do
                switch:SetChecked(account_data.tooltip[switch.key] and true or false)
            end
            confirm_switch:SetChecked(account_data.buy_confirm and true or false)
            right_click_switch:SetChecked(account_data.right_click_post and true or false)
            scan_on_open_switch:SetChecked(scan_on_open())
            minimap_switch:SetChecked(account_data.minimap_button ~= false)
            sound_switch:SetChecked(account_data.sniper_sound and true or false)
            fullscreen_switch:SetChecked(account_data.fullscreen == true)
        end
        tinsert(refresh_views, refresh_one)

        return {
            -- how far under top_y the longer column ends: the left's last row, or the right's
            bottom = max(POSTING_TOP + POSTING_HEIGHT, top_y - y),
            scale_buttons = {scale_minus, scale_plus},
            scale_value = scale_value,
            auction_length_buttons = length_radios.buttons,
            buy_confirm_switch = confirm_switch,
            buy_default_buttons = buy_default_radios.buttons,
            right_click_post_switch = right_click_switch,
            scan_on_open_switch = scan_on_open_switch,
            minimap_switch = minimap_switch,
            sound_switch = sound_switch,
            tooltip_boxes = tooltip_switches,
        }
    end

    -- 1. Auction house Settings gear popup
    local WIDTH, PAD, COLUMN = 600, 14, 271
    local popup = CreateFrame('Frame', nil, frame, 'BackdropTemplate')
    gui.set_menu_style(popup) -- solid: a popup over the window's see-through panels
    popup:SetFrameStrata('DIALOG')
    -- as high as its longer column, the left (392 under the title's 34, with the Minimap button since 2026-11-30),
    -- and PAD under it: 440, its foot about 498 down the window, under the gear at 58 (inside MIN_HEIGHT, 549). Set
    -- once the columns are laid out (below).
    gui.set_size(popup, WIDTH, 1)
    popup:SetPoint('TOPRIGHT', btn, 'BOTTOMRIGHT', 0, -4)
    popup:EnableMouse(true)
    popup:Hide()
    settings_popup = popup

    local title = gui.label(popup, gui.font_size.large)
    title:SetPoint('TOPLEFT', PAD, -10)
    title:SetText('Settings')
    gui.text_color(title, color.text.enabled)
    -- Trade Prince (2026-11-26, the final critique's issue 3: the popup had no way out but a click elsewhere or
    -- the gear again): a close mark at its top right, on the title's middle, as the window's own (gui.close_button,
    -- a mark_button). Escape closes it too, before the window (gui.close_on_escape).
    local close = gui.close_button(popup)
    close:SetPoint('RIGHT', popup, 'TOPRIGHT', -gui.GAP, -10 - gui.TEXT_SIZES.title / 2)
    close:SetScript('OnClick', function() popup:Hide() end)
    gui.hint(close, 'Close')
    M.settings_close = close

    local divider = popup:CreateTexture(nil, 'ARTWORK')
    divider:SetPoint('TOPLEFT', WIDTH / 2, -34)
    divider:SetPoint('BOTTOMLEFT', WIDTH / 2, PAD)
    gui.hairline(divider, 'width')
    gui.texture_color(divider, color.rule)

    local ah_view = build_settings_body(popup, -34, WIDTH, PAD, COLUMN, true)
    M.POPUP_HEIGHT = 34 + ah_view.bottom + PAD
    popup:SetHeight(POPUP_HEIGHT)
    M.scale_buttons = ah_view.scale_buttons
    M.scale_value = ah_view.scale_value
    M.auction_length_buttons = ah_view.auction_length_buttons
    M.buy_confirm_switch = ah_view.buy_confirm_switch
    M.buy_default_buttons = ah_view.buy_default_buttons
    M.right_click_post_switch = ah_view.right_click_post_switch
    M.scan_on_open_switch = ah_view.scan_on_open_switch
    M.minimap_switch = ah_view.minimap_switch
    M.sound_switch = ah_view.sound_switch
    M.tooltip_boxes = ah_view.tooltip_boxes

    -- (the gear white while its popup is open)
    popup:SetScript('OnShow', function()
        refresh()
        btn:set_lit(true)
    end)
    popup:SetScript('OnHide', function()
        btn:set_lit(false)
    end)
    -- a click anywhere else closes it
    pcall(popup.RegisterEvent, popup, 'GLOBAL_MOUSE_DOWN')
    popup:SetScript('OnEvent', function(self)
        if self:IsShown() and not self:IsMouseOver() and not btn:IsMouseOver() then
            self:Hide()
        end
    end)
    btn:SetScript('OnClick', function()
        if popup:IsShown() then popup:Hide() else popup:Show() end
    end)
    gui.owns_popup(btn, popup) -- 'Settings' lay over the popup's first row (after its scripts are set: it hooks them)

    -- 2. Blizzard Options > AddOns > Trade Prince panel
    -- Accessible anywhere in the world via Escape > Options > AddOns > Trade Prince or /prince settings.
    -- Its two Clear buttons ask first, through tp.show_popup (gamepad.lua), as every popup of the addon
    -- does; the definitions are the addon's own (popups, main.lua), never the game's StaticPopupDialogs.
    popups.CLEAR_POST_CONFIRM = {
        text = 'Clear all saved Sell tab prices for this realm and faction?',
        button1 = ACCEPT,
        button2 = CANCEL,
        OnAccept = function()
            clear_post_data()
        end,
    }
    popups.CLEAR_CACHE_CONFIRM = {
        text = 'Clear Trade Prince\'s saved item cache? Names rebuild automatically as you play.', -- Trade Prince: the name
        button1 = ACCEPT,
        button2 = CANCEL,
        OnAccept = function()
            clear_item_cache()
        end,
    }

    local OPT_WIDTH, OPT_PAD, OPT_COLUMN = 632, 16, 286
    local options_panel = CreateFrame('Frame')
    options_panel.name = 'Trade Prince' -- Trade Prince: the fork's name, here and below
    options_panel:Hide()

    local opt_logo = gui.label(options_panel, gui.font_size.large)
    do -- the window's mark and wordmark (brand.lua), the name's middle on the mark's, as in the title bar
        local brand = require 'tp.brand'
        local mark = brand.mark(options_panel)
        mark:SetPoint('TOPLEFT', OPT_PAD, -14 + (brand.MARK_SIZE - gui.TEXT_SIZES.title) / 2)
        opt_logo:SetPoint('LEFT', mark, 'RIGHT', gui.LABEL_GAP, 0)
        options_panel.tp_mark = mark
        brand.wordmark_font(opt_logo, gui.font_size.large)
        opt_logo:SetText(brand.wordmark())
    end

    local opt_version = gui.label(options_panel, gui.font_size.small)
    opt_version:SetPoint('BOTTOMLEFT', opt_logo, 'BOTTOMRIGHT', 8, 2)
    local toc_version = C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata('TradePrince', 'Version') or ''
    opt_version:SetText(gsub(toc_version, '^forever%-', ''))

    local opt_cmd = gui.label(options_panel, gui.font_size.small)
    opt_cmd:SetPoint('TOPRIGHT', options_panel, 'TOPLEFT', OPT_WIDTH - OPT_PAD, -22)
    opt_cmd:SetText('Open anywhere with /prince settings')

    local top_rule = options_panel:CreateTexture(nil, 'ARTWORK')
    top_rule:SetWidth(OPT_WIDTH - OPT_PAD * 2)
    top_rule:SetPoint('TOPLEFT', OPT_PAD, -44)
    gui.hairline(top_rule, 'height')
    gui.texture_color(top_rule, color.rule)

    local opt_divider = options_panel:CreateTexture(nil, 'ARTWORK')
    opt_divider:SetHeight(430)
    gui.hairline(opt_divider, 'width')
    opt_divider:SetPoint('TOPLEFT', OPT_WIDTH / 2, -56)
    gui.texture_color(opt_divider, color.rule)

    local blizz_view = build_settings_body(options_panel, -56, OPT_WIDTH, OPT_PAD, OPT_COLUMN, false)

    local bottom_rule = options_panel:CreateTexture(nil, 'ARTWORK')
    bottom_rule:SetWidth(OPT_WIDTH - OPT_PAD * 2)
    gui.hairline(bottom_rule, 'height')
    bottom_rule:SetPoint('TOPLEFT', OPT_PAD, -496)
    gui.texture_color(bottom_rule, color.rule)

    local keybind_note = gui.label(options_panel, gui.font_size.small)
    keybind_note:SetPoint('TOPLEFT', OPT_PAD, -514)
    keybind_note:SetText('Keys: Options > Keybindings > Trade Prince')

    local clear_cache_btn = gui.button(options_panel, gui.font_size.small)
    gui.set_size(clear_cache_btn, 114, 24)
    clear_cache_btn:SetPoint('TOPRIGHT', options_panel, 'TOPLEFT', OPT_WIDTH - OPT_PAD, -506)
    clear_cache_btn:SetText('Clear item cache')
    clear_cache_btn:SetScript('OnClick', function()
        show_popup('CLEAR_CACHE_CONFIRM')
    end)

    local clear_post_btn = gui.button(options_panel, gui.font_size.small)
    gui.set_size(clear_post_btn, 118, 24)
    clear_post_btn:SetPoint('RIGHT', clear_cache_btn, 'LEFT', -8, 0)
    clear_post_btn:SetText('Clear post prices')
    clear_post_btn:SetScript('OnClick', function()
        show_popup('CLEAR_POST_CONFIRM')
    end)

    -- Help at the page's foot (0.10, item 23: "report a bug, the release's notes and the welcome again had no place"):
    -- the bug report in a box to copy, what is new in this release, and the welcome from its first page
    popups.BUG_REPORT = {
        text = 'Copy this (Ctrl+C), then paste it in a comment on Trade Prince\'s CurseForge page, with what you did just before.',
        button1 = OKAY,
        hasEditBox = true,
        OnShow = function(dialog)
            dialog.editBox:SetText(bug_report_text())
            dialog.editBox:SetFocus()
            dialog.editBox:HighlightText()
        end,
    }
    popups.WHATS_NEW = {text = '%s', button1 = OKAY}
    local help_label = gui.label(options_panel, gui.font_size.small)
    help_label:SetPoint('TOPLEFT', OPT_PAD, -556)
    help_label:SetText('Help')
    local help_buttons = {}
    for i, b in ipairs{
        {'Report a bug', 'Report a bug', 'Shows a report of Trade Prince\'s newest Lua errors to copy, and where to send it. The same as /prince bug.', function() show_popup('BUG_REPORT') end},
        {'What\'s new', 'What\'s new', 'What changed in this release of Trade Prince.', function() show_popup('WHATS_NEW', whats_new_text()) end},
        {'Show the welcome again', 'The welcome', 'The pages shown at the first login: what Trade Prince does and how it knows a price.', function() open_welcome() end},
    } do
        local btn = gui.button(options_panel, gui.font_size.small)
        gui.set_size(btn, 0, 24)
        btn:SetText(b[1])
        if i == 1 then
            btn:SetPoint('LEFT', help_label, 'RIGHT', gui.GROUP_GAP, 0)
        else
            btn:SetPoint('LEFT', help_buttons[i - 1], 'RIGHT', gui.GAP, 0)
        end
        gui.hint(btn, b[2], b[3])
        btn:SetScript('OnClick', b[4])
        help_buttons[i] = btn
    end
    M.options_help_buttons = help_buttons

    options_panel.OnRefresh = function() refresh() end
    options_panel:SetScript('OnShow', function() refresh() end)

    M.options_panel = options_panel
    M.options_view = blizz_view
    M.options_clear_post_button = clear_post_btn
    M.options_clear_cache_button = clear_cache_btn

    local settings_category_id
    function register_options_panel()
        if settings_category_id then return end
        if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
            local category = Settings.RegisterCanvasLayoutCategory(options_panel, 'Trade Prince')
            if category then
                settings_category_id = category.GetID and category:GetID() or category.ID
                Settings.RegisterAddOnCategory(category)
                require('tp.gui.settings').register(category) -- Trade Prince: its own page under this one
            end
        end
    end
    M.register_options_panel = register_options_panel

    function M.open_settings()
        if InCombatLockdown and InCombatLockdown() then
            print('Cannot open Blizzard Options during combat. Try again after combat.')
            return false, 'combat'
        end
        register_options_panel()
        if Settings and Settings.OpenToCategory and settings_category_id then
            Settings.OpenToCategory(settings_category_id)
            return true
        end
        print('Open Escape > Options > AddOns > Trade Prince to change settings.')
        return false, 'unavailable'
    end
end
do
    -- The design's footer, right side: the clicks that work on every list and the version, GROUP_GAP apart (they were
    -- 12 and 14 apart), the version GAP left of the corner's grip. (Blizzard UI stood between them until 0.10: the title
    -- bar's now.)
    local label = gui.label(frame, gui.font_size.small)
    label:SetPoint('RIGHT', frame, 'BOTTOMRIGHT', -gui.GRIP_ROOM, BOTTOM_BAR_HEIGHT / 2)
    label:SetText(require('tp.brand').footer())
    gui.text_color(label, color.text.disabled)
    M.credit_label = label
    local clicks = gui.label(frame, gui.font_size.small)
    clicks:SetPoint('RIGHT', label, 'LEFT', -gui.GROUP_GAP, 0)
    clicks:SetText('Right-click: search item · Shift-click: link')
    gui.text_color(clicks, color.text.disabled)
    M.clicks_label = clicks
    -- 0.10.1 (2026-12-04, the owner at Gadgetzan's house, the sheet saying "Here" over the normal house's prices: "one
    -- must assume Trade Prince thinks we are at a normal AH"): which house Trade Prince takes the open one for, and its
    -- cut, before the clicks, while one is open (update_house_controls); nothing away from it
    local house = gui.label(frame, gui.font_size.small)
    house:SetPoint('RIGHT', clicks, 'LEFT', -gui.GROUP_GAP, 0)
    house:SetText('')
    M.house_label = house
    gui.hint_text(house, 'Auction house', 'Which auction house this is, by where you stand: Booty Bay, Gadgetzan, Everlook and Valanaar have Blackwater AHs, anywhere else a normal one. Its cut counts on what you post here.')
end
-- the foot's house words: "Blackwater AH · 15% cut"; '' while no house is open
function M.house_text()
    local outcomes = require 'tp.core.outcomes'
    if away() or not outcomes.house_is_known() then
        return ''
    end
    local open = outcomes.open_house()
    return color.label.enabled(outcomes.house_words(open)) .. color.gray(' · ' .. outcomes.cut_text(open) .. ' cut')
end
-- Trade Prince (2026-11-30, roadmap 0.7 item 11): what needs the auction house, faded while the window is open away
-- from it (main.lua, open_anywhere) and back as it opens: the tabs that do not work anywhere, Scan (the Full scan) and
-- Blizzard UI, each saying why on mouse over (NEEDS_HOUSE); the foot's clicks without the right-click
-- search. Run as the window opens anywhere, as the house opens and as the window closes, never every frame (Full
-- scan's own clock fades it too: update_scan_button).
function M.update_house_controls()
    local here = not away()
    for i in ipairs(tab_info) do
        tabs:set_usable(i, tab_usable(i), NEEDS_HOUSE)
    end
    if here then blizzard_button:Enable() else blizzard_button:Disable() end
    update_scan_button()
    clicks_label:SetText(here and 'Right-click: search item · Shift-click: link' or 'Shift-click: link')
    house_label:SetText(house_text())
end
do
    -- Trade Prince: the gold this
    -- character has on hand, in the title bar a GAP left of the gear, in coins with white digits
    -- (money.to_string), so what a purchase or a sale did is seen from any tab. "Gold" before it since 0.10 (item 14:
    -- "the purse says it is your gold"; beside the prices' ages it read as one more of them). Written when the game says
    -- the gold changed (PLAYER_MONEY: Code, an event of Forever's, tests/forever_api.lua) and as the window
    -- opens, only when its words change; nothing every frame.
    local money = require 'tp.util.money'
    local label = gui.label(frame, gui.font_size.small)
    label:SetPoint('RIGHT', settings_button, 'LEFT', -gui.GAP, 0)
    label:SetJustifyH('RIGHT')
    M.gold_label = label
    -- (0.11.1: and your other characters' gold, as each last had it, and all of it: core/worth.lua, characters_gold)
    M.gold_hover = gui.hint_text(label, 'Your gold', function()
        local worth, item_facts = require 'tp.core.worth', require 'tp.core.item_facts'
        local all, total = worth.characters_gold()
        if #all < 2 then
            return 'What this character has on hand now.'
        end
        local lines = {'What this character has on hand now. Your characters here:'}
        for _, c in ipairs(all) do
            tinsert(lines, money.to_column(c.gold) .. '  ' .. (c.name or '') .. (c.time < time() - 60 and color.gray(', ' .. item_facts.ago_text(c.time)) or ''))
        end
        tinsert(lines, money.to_column(total) .. '  ' .. color.label.enabled('in all'))
        return table.concat(lines, '\n')
    end)
    local shown
    function M.update_gold()
        local text = color.label.enabled('Gold ') .. money.to_string(GetMoney() or 0, nil, nil, color.text.enabled)
        if text ~= shown then
            shown = text
            label:SetText(text)
        end
    end
    frame:HookScript('OnShow', function() update_gold() end)
    function event.LOADED()
        event_listener('PLAYER_MONEY', function() update_gold() end)
    end
end
do
    -- The design's title bar, right side: how old the prices are that everything is judged by, so a
    -- stale file is seen from any tab: "Prices 54m old" (our data from Pluto). White while it counts as
    -- today's market (market.RECENT_SECONDS), orange after, when the Deals tab says so too and opens
    -- more items (it stayed fresh to 3 hours while the Deals tab's note called the prices old from 2:
    -- the owner's screenshot, 2026-11-25); gray words when there is no data. (Green while fresh until 2026-11-26, the
    -- critique's issue 5: green is for money made.) In the title bar itself since 2026-11-26, a group's gap
    -- left of the gold, in the label size; in the window's row under the title bar until that row went.
    -- Without our data (the public build, 2026-11-29) the prices are the player's own scans', and it says how
    -- long ago the last Full scan was, from the time the Deals tab's notice goes by (replicate_time): "Last Full
    -- scan 3h ago", orange past scan.FULL_SCAN_OLD as that notice is, "No Full scan yet" before the first. (It said
    -- "No Trade Prince data: your own scans only" until then: naming data a public player can never get.)
    -- Since 2026-12-02 (the owner: "update the "Prices x old" thing in the top header to show connected data, i.e. is
    -- TSM synced, is scan data synced, and in the private release case is pluto data synced") every source of prices
    -- that is there, with its age, in the order the price layer asks them: "Data 47m · TSM 1h · Scan 3h". Trade Prince
    -- data only where it is installed (the public build never names it), TSM only where it is loaded, the player's Full
    -- scans always ("Last Full scan 3h ago" and "No Full scan yet" while they are the only source). An age in the accent
    -- while it counts as today's market (under market.RECENT_SECONDS; a Full scan within scan.FULL_SCAN_OLD), in
    -- caution after, a dash in caution for a source that answers nothing. And a click reloads the interface (the
    -- owner: "let's make the data age clickable to reload, i.e. as a /reload shortcut"): the game reads the data files
    -- only when the addons load, TSM's too (Code: TradeSkillMaster_AppHelper.toc lists AppData.lua as a plain file;
    -- ReloadUI is C_UI.Reload, not protected, Forever's UIManagerDocumentation). Loading a newer file without a reload
    -- (spare load-on-demand copies the fetch fills in turn) the owner declined the same day: /reload, as TSM. Its
    -- longest words fit beside the tabs at the smallest window (the test's "title bar: fits"; the tabs' marks give way).
    -- Since 0.10 (item 14: "each source with its age and its click"): each source its own quiet link (gui.link), side by
    -- side in one frame (price_status): Data and TSM reload the interface (decision 25), Scan runs the Full scan (the
    -- foot's button until then: full_scan_button). "No scan yet" where Scan's dash stood.
    local group = CreateFrame('Frame', nil, frame)
    group:SetHeight(gui.CONTROL_HEIGHT)
    group:SetPoint('RIGHT', gold_label, 'LEFT', -gui.GROUP_GAP, 0)
    M.price_status = group
    blizzard_button:SetPoint('RIGHT', group, 'LEFT', -gui.GROUP_GAP, 0)
    -- (0.7, item 15, built in 0.10.0) while the dry run is on (Settings, Buying: core/guard.lua), "Dry run" in caution a
    -- group's gap left of Blizzard UI, so a click that sends nothing is never a surprise; hidden while it is off.
    -- Its words fit beside the tabs at the smallest window, which give their marks way first (fit_title_bar).
    local dry = gui.label(frame, gui.font_size.small)
    dry:SetPoint('RIGHT', blizzard_button, 'LEFT', -gui.GROUP_GAP, 0)
    dry:SetText(color.orange('Dry run'))
    M.dry_run_label = dry
    M.dry_run_hover = gui.hint_text(dry, 'Dry run', 'Buy, bid, post and cancel send nothing: each says in chat what it would have done.',
        gui.note('Settings, Buying, turns it off.'))
    dry:Hide()
    dry_run_hover:Hide()
    function M.update_dry_run()
        if require('tp.core.guard').dry_run_on() then
            dry:Show()
            dry_run_hover:Show()
        else
            dry:Hide()
            dry_run_hover:Hide()
        end
    end
    frame:HookScript('OnShow', function() update_dry_run() end)
    local links = {}
    for _, key in ipairs{'data', 'tsm', 'scan'} do
        local link = gui.link(group, gui.font_size.small)
        link:SetHeight(gui.CONTROL_HEIGHT)
        link:SetMotionScriptsWhileDisabled(true)
        link:Hide()
        link.source = key
        links[key] = link
    end
    M.source_links = links
    M.full_scan_button = links.scan
    -- (the gamepad's name for it: gamepad.lua, top_bar)
    M.scan_button = links.scan
    -- an age in a few characters: "47m", "5h", "3d"
    local function short_age(seconds)
        if seconds < 48 * 3600 then
            return require('tp.core.market').age_text(seconds, true)
        end
        return floor(seconds / 86400) .. 'd'
    end
    -- The sources there, in the price layer's order, each {key, label, age (nil: not known), fresh, why}: why is
    -- market.data()'s or tsm.data()'s reason when it gives no prices ('stale', 'schema', 'other', 'empty')
    function M.price_sources()
        local market, tsm = require 'tp.core.market', require 'tp.core.tsm'
        local list = {}
        local data, why = market.data()
        if data or why and why ~= 'missing' then
            local age = (data or why == 'stale') and market.age() or nil
            tinsert(list, {key = 'data', label = 'Data', age = age, fresh = data ~= nil and age < market.RECENT_SECONDS, why = why})
        end
        local state, tsm_why = tsm.data()
        if state or tsm_why and tsm_why ~= 'missing' then
            local age = tsm_why ~= 'empty' and tsm.age() or nil
            tinsert(list, {key = 'tsm', label = 'TSM', age = age, fresh = state ~= nil and age ~= nil and age < market.RECENT_SECONDS, why = tsm_why})
        end
        local last = account_data.replicate_time
        local ago = last and last > 0 and max(0, time() - last) or nil
        tinsert(list, {key = 'scan', label = 'Scan', age = ago, fresh = ago ~= nil and ago <= scan.FULL_SCAN_OLD})
        return list
    end
    -- (DaylightUI's header: its words tan, the number in the accent, a stale one in caution; 2026-11-30) A source's words,
    -- its name in the link's own color (tan, white under the mouse), its age in the accent or caution: "Data 47m",
    -- "Scan 3h", "No scan yet"; the scans alone, "Last Full scan 3h ago"
    function M.source_text(source, alone)
        if source.key == 'scan' and not source.age then
            return 'No scan yet'
        end
        local paint = source.fresh and color.accent.text or color.orange
        if alone then
            local ago = source.age
            local words = ago > scan.FULL_SCAN_OLD and count_text(floor(ago / 86400), 'day') or require('tp.core.market').age_text(ago, true)
            return 'Last Full scan ' .. paint(words) .. ' ago'
        end
        return source.label .. ' ' .. paint(source.age and short_age(source.age) or '—')
    end
    -- all of them in a line, as the links say them (the window's clock compares it; the tests and the fits read it)
    function M.price_status_text()
        local sources, parts = price_sources(), {}
        for _, source in ipairs(sources) do
            tinsert(parts, source_text(source, #sources == 1))
        end
        return table.concat(parts, ' · ')
    end
    -- the links laid out right to left, each as wide as its words, GROUP_GAP apart; touched only when the words change
    local shown_words = {}
    function M.update_sources()
        local sources = price_sources()
        local on, right, width = {}, nil, 0
        for i = #sources, 1, -1 do
            local source = sources[i]
            local link = links[source.key]
            on[source.key] = true
            local words = source_text(source, #sources == 1)
            if words ~= shown_words[source.key] then
                shown_words[source.key] = words
                link:SetText(words)
                link:fit()
            end
            link:ClearAllPoints()
            if right then
                link:SetPoint('RIGHT', right, 'LEFT', -gui.GROUP_GAP, 0)
                width = width + gui.GROUP_GAP
            else
                link:SetPoint('RIGHT', group, 'RIGHT', 0, 0)
            end
            width = width + (link:GetWidth() or 0)
            link:Show()
            right = link
        end
        for key, link in pairs(links) do
            if not on[key] then
                link:Hide()
                shown_words[key] = nil
            end
        end
        group:SetWidth(max(1, width))
    end
    -- whether a source is read from a file (our data, TSM's): what a /reload reads again; the player's own scans are not
    function M.file_sources()
        return #price_sources() > 1
    end
    -- its mouse over: each source, how old it is and what it is; where prices come from first; the click, with a file
    local SOURCE_WORDS = {
        data = {'Trade Prince data', 'every listing of your house, hour by hour; a newer file every 15 minutes while the game runs.'},
        tsm = {'TradeSkillMaster', 'its prices for this house, which its desktop app brings about every hour.'},
        scan = {'Your Full scans', 'one records every price; two 15 minutes to 2 hours apart show what sells.'},
    }
    local WHY_WORDS = {
        schema = 'a file this version cannot read: update Trade Prince',
        other = 'for another region or ruleset',
        empty = 'no prices for this house yet: run the TradeSkillMaster desktop app',
    }
    -- a source's mouse-over: its name, how old it is and what it is; where prices come from first; when to trust an age.
    -- key: one source's (the link's), else all of them.
    function M.price_status_tip(key)
        local price = require 'tp.core.price'
        local lines = {}
        for _, source in ipairs(price_sources()) do
          if not key or source.key == key then
            local name, what = unpack(SOURCE_WORDS[source.key])
            local state
            if WHY_WORDS[source.why] then
                state = WHY_WORDS[source.why]
            elseif source.age then
                state = (source.key == 'scan' and 'the last ' .. short_age(source.age) .. ' ago' or short_age(source.age) .. ' old')
                    .. (source.why == 'stale' and ', too old to use' or source.key == 'scan' and not source.fresh and ', too old for today' or '')
            else
                state = source.key == 'scan' and 'none yet' or 'how old is not known'
            end
            tinsert(lines, name .. ', ' .. state .. ': ' .. what)
          end
        end
        -- (where prices come from first is the data's and TSM's links' to say; Scan's says it only while the scans are alone)
        local first = price.source_name()
        if key ~= 'scan' or not first then
            tinsert(lines, 'Prices come from ' .. (first == 'data' and 'Trade Prince data' or first == 'tsm' and 'TradeSkillMaster' or 'your own scans')
                .. (first and ' first, then your own scans.' or '.'))
        end
        return table.concat(lines, '\n\n')
    end
    -- (a note under it, 40 words at most in all, a hint's: when an age is too old; that the files are read only at a
    -- /reload is the click's line)
    function M.price_status_note()
        local market = require 'tp.core.market'
        return gui.note('In orange: too old for today\'s market (over ' .. market.age_text(market.RECENT_SECONDS, true) .. '; a Full scan over '
            .. count_text(scan.FULL_SCAN_OLD / 86400, 'day') .. ').')
    end
    -- Data and TSM: what a source is on mouse over, and a click reloads the interface (decision 25: the game reads the
    -- files only at login or /reload). Scan: its age and what a Full scan does, and a click runs one.
    for _, key in ipairs{'data', 'tsm'} do
        local link = links[key]
        link.tip_anchor = 'ANCHOR_BOTTOM'
        gui.hint(link, 'Price sources', function() return price_status_tip(key) end, function() return price_status_note() end)
        link:HookScript('OnEnter', function()
            gui.add_click_hint(GameTooltip, 'Click: /reload, to read the newest files')
            GameTooltip:Show()
        end)
        link:SetScript('OnClick', function() ReloadUI() end)
    end
    links.scan.tip_anchor = 'ANCHOR_BOTTOM'
    -- (40 words at most, a hint's: its age and what it does; then when it can run again, or what runs it by itself; the
    -- source line says how old is too old, and what two of them show)
    gui.hint(links.scan, 'Full scan', function() return price_status_tip('scan') end, function() return scan_link_note() end)
    links.scan:HookScript('OnEnter', function()
        if links.scan:IsEnabled() then
            gui.add_click_hint(GameTooltip, 'Click: run a Full scan now')
            GameTooltip:Show()
        end
    end)
    links.scan:SetScript('OnClick', function() start_full_scan() end)
    -- (drawn as the window opens, below: the price layer's files load after this one)
    -- The window's clock, its one OnUpdate: an OnUpdate runs only while its frame is shown, so nothing of
    -- this runs while the window is closed, and while it is open it returns at once but twice a second.
    -- Then whether Scan can be clicked (update_scan_button: faded or not, redrawn only when that changes; its time left
    -- is in its tip), the end of a scan's result in the foot (status_bar:tick: nothing unless one is shown), and every 30
    -- seconds the prices' ages (touched only when their words change).
    local next_tick, next_age, shown_age = 0, 0
    frame:HookScript('OnUpdate', function()
        local now = GetTime()
        if now < next_tick then return end
        next_tick = now + .5
        update_scan_button()
        update_scan_cover()
        fit_title_bar()
        status_bar:tick(now) -- (the end of a scan's result in the foot)
        if now >= next_age then
            next_age = now + 30
            local text = price_status_text()
            if text ~= shown_age then
                shown_age = text
                update_sources()
            end
        end
    end)
    -- (at once as the window opens: it was closed, so the clock did not run)
    frame:HookScript('OnShow', function()
        next_tick, next_age = 0, 0
    end)
end
-- Trade Prince (2026-12-01): the title bar holds the crest, the seven tabs each with its mark, and at the right Blizzard
-- UI (Find upgrades until 0.10: Search's row 1 now), the prices' sources, the gold, the gear and the cross. At the smallest window, with long counts on the tabs,
-- a large purse and an old Full scan, it can hold them all only without the tabs' marks (measured at the game's widths,
-- tools/render/layout.lua: 1084 of 1000 at the most with them, 958 without; 902 on a usual bar). So the marks give way,
-- the words staying, while the tabs would reach the right side, and come back once there is room for them again.
-- Asked by the window's clock (twice a second while it is open); the tabs are touched only when it changes.
function M.fit_title_bar()
    local last = tabs._tabs[#tabs._tabs]
    local side = dry_run_label:IsShown() and dry_run_label or blizzard_button
    local tabs_end, side_start = last and last:GetRight(), side and side:GetLeft()
    if not (tabs_end and side_start) then
        return
    end
    local room = side_start - tabs_end - gui.GROUP_GAP
    if tabs:marks_shown() and room < 0 then
        tabs:set_marks(false)
    elseif not tabs:marks_shown() and room >= tabs:marks_width() then
        tabs:set_marks(true)
    end
end
-- Find upgrades stood in the title bar from 2026-11-26 (a button again, violet, from 2026-12-01): on Search's row 1 since
-- 0.10 (item 14), made by the Upgrades part (TradePrince_Upgrades, tabs/search/upgrades.lua).
do
    -- the sources' words as the window opens (the clock's next tick redraws them only when they change)
    frame:HookScript('OnShow', function()
        update_sources()
    end)
end
-- Trade Prince (2026-11-26, the final critique's delight: "Sell it" after a buy, gui/buy_bar.lua): whether the
-- Sell tab would open on a Deals purchase of item_id now, and opening it there. The Sell tab already opens by
-- itself on a Deals purchase that reached the bags (tabs/sell/core.lua: waiting_purchase, the newest purchase
-- whose deal named a price, in the bags and not posted since; open_waiting_purchase, at that price): this is the
-- same, at the player's click. Nothing is posted: Post stays the player's click there.
function M.sell_waiting(item_id)
    local entry = require('tp.tabs.sell').waiting_purchase()
    return entry ~= nil and entry.item_id == item_id
end
function M.open_sell(item_id)
    return sell_waiting(item_id) and require('tp.tabs.sell').open_waiting_purchase() or false
end
-- (The Watch list dropdown stood at the left of the window's row under the title bar from 2026-11-25; it
-- went with the watch list and the row, 2026-11-26: the owner, "let's just remove the watchlist
-- entirely".)
do
    -- Trade Prince (2026-11-26, the critique's issue 16: a visit had no end): when the window closes, one
    -- line in the chat if anything happened while it was open: "This visit you bought 8 on the Deals tab
    -- (5 Good) for 46g 84s · posted 12, 81g 20s after the cut if all sell · cancelled 3." Nothing when nothing happened.
    -- It only says; it acts on nothing. From what the addon keeps anyway, since the window opened:
    --   bought     the purchase log (results.bought_since: units, what they cost and the Good units; one the
    --              auction house did not confirm in time is left out, as on the Deals tab's Bought today).
    --              It holds the Deals tab's purchases only, and the line says so
    --   posted     the post log (core/posts.lua: every post asked for, from any window, less one the house refused):
    --              the units, and their buyouts after the auction house cut (outcomes.after_cut: the open house's,
    --              which is let go only after this line), "if all sell": none has sold yet. Until 2026-12-07 it said
    --              "you get about", money not made (the owner, that day: "Lets make sure the information we
    --              communicate to the user is accurate, also in the chat log")
    --   cancelled  the cancels Trade Prince sent that the auction house confirmed while the window was open
    --              (CANCEL_CONFIRMED, main.lua: the game's AUCTION_CANCELED comes for auctions that ran out too)
    -- Amounts in two coins (money.to_short). Worked out once, as the window closes.
    local visit -- {since = time, cancelled = n} from the window's opening to its closing

    -- the units posted since a time and their buyouts in all, from the newest line of the post log back
    -- (time;item;units;buyout for one;duration: results.post_line)
    function M.posted_since(since)
        local log = type(faction_data) == 'table' and faction_data.post_log
        local units, worth = 0, 0
        for i = (type(log) == 'table' and #log or 0), 1, -1 do
            local t, quantity, price = strmatch(tostring(log[i]), '^(%d+);%d+;(%d+);(%d+)')
            t = tonumber(t)
            if t and t < since then
                break
            elseif t then
                units, worth = units + tonumber(quantity), worth + tonumber(quantity) * tonumber(price)
            end
        end
        return units, worth
    end

    -- the line, or nil when nothing happened
    function M.visit_text(bought, cost, good, posted, worth, cancelled)
        local money = require 'tp.util.money'
        local parts = {}
        if bought > 0 then
            tinsert(parts, 'bought ' .. bought .. ' on the Deals tab' .. (good > 0 and ' (' .. good .. ' Good)' or '') .. ' for ' .. money.to_short(cost))
        end
        if posted > 0 then
            tinsert(parts, 'posted ' .. posted .. (worth > 0 and ', ' .. money.to_short(worth) .. ' after the cut if all sell' or ''))
        end
        if cancelled > 0 then
            tinsert(parts, 'cancelled ' .. cancelled)
        end
        if #parts > 0 then
            return 'This visit you ' .. table.concat(parts, ' · ') .. '.'
        end
    end

    function M.visit_end()
        local was = visit
        visit = nil
        if not was then
            return
        end
        local bought, cost, good = require('tp.core.results').bought_since(was.since)
        local posted, worth = posted_since(was.since)
        local line = visit_text(bought, cost, good, posted, require('tp.core.outcomes').after_cut(worth), was.cancelled)
        if line then
            print(line)
        end
        return line
    end

    frame:HookScript('OnShow', function()
        visit = {since = time(), cancelled = 0}
    end)
    frame:HookScript('OnHide', function()
        visit_end()
    end)
    function event.CANCEL_CONFIRMED()
        if visit then
            visit.cancelled = visit.cancelled + 1
        end
    end
end
