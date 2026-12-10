select(2, ...) 'tp.gui.chart'

local tp = require 'tp'
local gui = require 'tp.gui'

-- Two charts, one of each: new, the Sell tab's bars and line by column (below); line, a value over time
-- (the Results tab's Gold; further down).
--
-- Trade Prince (the owner, 2026-11-24, with pictures of Goldwright's two charts: "Let's also add history
-- and best time to post to our sell panel"). A small chart for a panel: bars from the bottom, one
-- for each column; a line over them, through the columns that have a value; a dashed level across;
-- and a thin mark at one column. Drawn with textures and the game's lines (Code, Forever's
-- interface source: Frame:CreateLine with SetStartPoint, SetEndPoint and SetThickness, in
-- SimpleLineAPIDocumentation.lua). Written anew; only the idea of the two charts is Goldwright's.
--
-- chart:draw{n = columns, bars = {...}, lit = {[column] = true}, line = {...}, level = a value on
-- the line's scale, mark = a column, shared = true}. The bars are scaled to the highest of them; the
-- line to its own lowest and highest (with the level), a tenth of the height clear above and below;
-- shared, both on one scale from nothing to the highest of either (0.6.2: gold as bars and net worth
-- as the line, where the line on a scale of its own would read as smaller than the bars). What was
-- drawn is kept in chart.drawn (the bars' heights, the line's points, the level's height), for
-- whoever labels it and for the tests.

-- the palette's (color.lua, chart): gray bars, the lit ones lighter, the line in the accent (2026-11-26;
-- the game's gold line over blue bars before)
local LINE = {tp.color.chart.line()}
local BAR, BAR_LIT = {tp.color.chart.bar()}, {tp.color.chart.bar_lit()}

function M.new(parent)
    local chart = CreateFrame('Frame', nil, parent)
    local back = chart:CreateTexture(nil, 'BACKGROUND')
    back:SetAllPoints()
    gui.texture_color(back, tp.color.chart.back)
    local bars, segments, dashes = {}, {}, {}
    local mark = chart:CreateTexture(nil, 'OVERLAY')
    gui.texture_color(mark, tp.color.chart.mark)
    gui.hairline(mark, 'width')
    mark:Hide()
    local dot = chart:CreateTexture(nil, 'OVERLAY')
    dot:SetColorTexture(LINE[1], LINE[2], LINE[3], 1)
    dot:SetSize(4, 4)
    dot:Hide()

    function chart:draw(spec)
        if spec ~= nil then
            self.spec = spec
        end
        spec = self.spec
        -- (pairs: a bar is made only for a column with a value, so the bars have gaps, and ipairs stopped
        -- at the first: the owner, 2026-11-25, saw the hours chart's bars stay on another item's chart)
        for _, pool in ipairs{bars, segments, dashes} do
            for _, piece in pairs(pool) do piece:Hide() end
        end
        mark:Hide()
        dot:Hide()
        local drawn = {bars = {}, points = {}}
        self.drawn = drawn
        local width, height = self:GetWidth() or 0, self:GetHeight() or 0
        local n = spec and spec.n or 0
        if n < 1 or width <= 0 or height <= 0 then
            return
        end
        local step = width / n
        local most = 0
        for i = 1, n do
            most = max(most, spec.bars and spec.bars[i] or 0, spec.shared and spec.line and spec.line[i] or 0)
        end
        if spec.bars then
            for i = 1, n do
                local value = spec.bars[i]
                if value and value > 0 and most > 0 then
                    local bar = bars[i]
                    if not bar then
                        bar = self:CreateTexture(nil, 'BORDER')
                        bars[i] = bar
                    end
                    local color = spec.lit and spec.lit[i] and BAR_LIT or BAR
                    bar:SetColorTexture(color[1], color[2], color[3], color[4])
                    local bar_height = max(1, value / most * height)
                    bar:ClearAllPoints()
                    bar:SetPoint('BOTTOMLEFT', (i - 1) * step + .5, 0)
                    bar:SetSize(max(1, step - 1), bar_height)
                    bar:Show()
                    drawn.bars[i] = bar_height
                end
            end
        end
        if spec.line then
            local low, high
            for i = 1, n do
                local value = spec.line[i]
                if value then
                    low, high = min(low or value, value), max(high or value, value)
                end
            end
            if low and spec.level then
                low, high = min(low, spec.level), max(high, spec.level)
            end
            if low then
                local pad = height * .1
                local span = high - low
                local function y_of(value)
                    if spec.shared then
                        return most > 0 and value / most * height or 0
                    end
                    return span > 0 and pad + (value - low) / span * (height - 2 * pad) or height / 2
                end
                local last, count = nil, 0
                for i = 1, n do
                    local value = spec.line[i]
                    if value then
                        local x, y = (i - .5) * step, y_of(value)
                        tinsert(drawn.points, {x, y, i})
                        if last then
                            count = count + 1
                            local segment = segments[count]
                            if not segment then
                                segment = self:CreateLine(nil, 'ARTWORK')
                                segment:SetColorTexture(LINE[1], LINE[2], LINE[3], LINE[4])
                                segment:SetThickness(2)
                                segments[count] = segment
                            end
                            segment:SetStartPoint('BOTTOMLEFT', self, last[1], last[2])
                            segment:SetEndPoint('BOTTOMLEFT', self, x, y)
                            segment:Show()
                        end
                        last = {x, y}
                    end
                end
                -- a single value has no line: a dot where it is
                if #drawn.points == 1 then
                    dot:ClearAllPoints()
                    dot:SetPoint('CENTER', self, 'BOTTOMLEFT', drawn.points[1][1], drawn.points[1][2])
                    dot:Show()
                end
                if spec.level then
                    local y = y_of(spec.level)
                    drawn.level = y
                    local at, count_dashes = 0, 0
                    while at < width do
                        count_dashes = count_dashes + 1
                        local dash = dashes[count_dashes]
                        if not dash then
                            dash = self:CreateTexture(nil, 'ARTWORK')
                            gui.texture_color(dash, tp.color.chart.level)
                            dash:SetHeight(1)
                            dashes[count_dashes] = dash
                        end
                        dash:ClearAllPoints()
                        dash:SetPoint('BOTTOMLEFT', at, y)
                        dash:SetWidth(min(6, width - at))
                        dash:Show()
                        at = at + 11
                    end
                end
                drawn.low, drawn.high = low, high
            end
        end
        if spec.mark and spec.mark >= 1 and spec.mark <= n then
            drawn.mark = (spec.mark - .5) * step
            mark:ClearAllPoints()
            mark:SetPoint('BOTTOMLEFT', drawn.mark, 0)
            mark:SetHeight(height)
            mark:Show()
        end
    end
    chart:SetScript('OnSizeChanged', function(self) self:draw() end)
    return chart
end

-- Trade Prince (the owner, 2026-11-26: "The graph on the results tab should also be a line chart not a
-- histogram, again look at how TSM does it"): a value over time as a line, for a panel; the Results tab
-- draws the gold with it. TradeSkillMaster's gold graph was read for its approach only (its LibTSMUI
-- Graph and its dashboard; written anew here, nothing of its code):
--   the x axis is time over the range asked; the value is sampled at steps POINT_GAP apart at least (at
--   most the plot's width / POINT_GAP points), the first and the last always among them; the value at a
--   time is the caller's (core/worth.lua: the last point at or before it);
--   one segment between each two neighbouring points, the game's Line (Code: Forever's FlightMap,
--   FM_FlightPathDataProvider.lua, and EditMode files use CreateLine, SetStartPoint and SetThickness);
--   made once and reused, the extra ones hidden;
--   green when the range ends at or above where it starts, red when below (money made or lost);
--   the y range is the lowest to the highest widened to round steps (1, 2 or 5 times a power of ten, no
--   finer than spec.step), with 3 or 4 grid lines across at least 1.5 label heights apart, their values
--   in a column Y_LABELS wide at the left; under the plot, times (dates) at least 1.5 label widths
--   apart, inside its ends;
--   with the mouse over the plot: the point nearest the cursor's x has a dot, a line down through the
--   plot, and its value over the plot, inside its ends. The mouse is followed in OnUpdate only while it
--   is over the plot, and the dot, line and words are moved only when the nearest point changes
--   (CLAUDE.md, Performance). TradeSkillMaster's zoom by dragging is left out.
--
-- line:draw{from, to, value, low, high, step, x_text, y_text, point_text, empty}
--   from, to      the range, in seconds
--   value(x)      the value at x; nil where there is none (before the record starts): no point there
--   low, high     values the y range holds besides the points drawn (the true lowest and highest, which
--                 a sample can step over)
--   step          the least step between grid lines
--   x_text(x), y_text(y), point_text(x, y)   the words under the plot, at the left, and over a point
--   empty         what the plot says when it has no point
-- What was drawn is kept in line.drawn, for whoever labels it and the tests: points ({px, py, x, y},
-- left to right, in the plot's own pixels from its bottom left), rising, bottom and top (the y range),
-- grid (the grid lines' values), xs (the times under the plot).
-- (the widest amount there, "99999g" with its coin, is about 45 wide: Seen 2026-11-25, 5.7 a letter and
-- 16 a coin at the small size. 56 since 0.10: the Results tab's profit goes under nothing, and a grid line at
-- "-10000g", a sign, five digits and the coin, is about 51)
M.Y_LABELS = 56
M.X_LABELS = 14
M.HOVER_ROOM = 14
M.POINT_GAP = 3
-- the labels' line (gui.font_size.small), and a letter of it (5.7 wide, Seen 2026-11-25 in the owner's
-- screenshots), rounded up: how far apart the grid lines and the dates are kept
LABEL_HEIGHT = 13
LABEL_LETTER = 6
MOST_LINES = 4
MOST_DATES = 7

-- the least of 1, 2 and 5 times a power of ten that is at least x (x > 0)
function M.round_step(x)
    local power = 1
    while power * 10 <= x do
        power = power * 10
    end
    while power > x do
        power = power / 10
    end
    for _, times in ipairs{1, 2, 5, 10} do
        if times * power >= x then
            return times * power
        end
    end
end

-- The y range for values from low to high in a plot height tall: its bottom, top and step, round steps
-- that make 3 or 4 lines (fewer only where the plot is too low for 3 and the values keep to one side of 0), each at
-- least 1.5 label heights apart. least: the least step.
function M.y_range(low, high, height, least)
    local most = max(2, min(MOST_LINES, floor(height / (1.5 * LABEL_HEIGHT)) + 1))
    -- Values on both sides of 0 take 3 lines however low the plot (its bottom, 0 and its top): held to 2, no step fit
    -- and the step below grew until it was infinite, which froze the drawing (Trade Prince 0.11.3: the Results line in a
    -- plot not yet given its height, once a deposit lost before the first sale put the line under 0).
    if low < 0 and high > 0 then
        most = max(most, 3)
    end
    local step = round_step(max(least or 0, (high - low) / (most - 1), high == low and max(1, abs(high) / 10) or 0, 1e-9))
    local bottom, top
    while true do
        bottom, top = floor(low / step) * step, ceil(high / step) * step
        if (top - bottom) / step + 1 <= most + 1e-9 then
            break
        end
        step = round_step(step * 1.001)
    end
    -- 3 lines at least where they fit: one more step over the highest
    while (top - bottom) / step + 1 < min(3, most) - 1e-9 do
        top = top + step
    end
    return bottom, top, step
end

function M.line(parent)
    local chart = CreateFrame('Frame', nil, parent)
    local plot = CreateFrame('Frame', nil, chart)
    plot:SetPoint('TOPLEFT', chart, 'TOPLEFT', Y_LABELS, -HOVER_ROOM)
    plot:SetPoint('BOTTOMRIGHT', chart, 'BOTTOMRIGHT', 0, X_LABELS)
    plot:EnableMouse(true)
    chart.plot = plot
    local segments, rules, y_labels, x_labels = {}, {}, {}, {}
    -- (kept on the chart for the tests: the segments, the grid's lines and its words)
    chart.segments, chart.rules, chart.y_labels, chart.x_labels = segments, rules, y_labels, x_labels
    local function words(justify)
        local label = gui.label(chart, gui.font_size.small)
        gui.text_color(label, tp.color.text.disabled)
        label:SetJustifyH(justify)
        return label
    end
    -- in the plot's middle when it has no point: what would be there
    local nothing = gui.label(plot, gui.font_size.small)
    gui.text_color(nothing, tp.color.text.disabled)
    nothing:SetPoint('LEFT', plot, 'LEFT', gui.GAP, 0)
    nothing:SetPoint('RIGHT', plot, 'RIGHT', -gui.GAP, 0)
    nothing:SetJustifyH('CENTER')
    nothing:SetWordWrap(true)
    chart.empty = nothing
    -- the mouse's point: a line down through the plot, a dot on the point, its value over the plot
    local rule = plot:CreateTexture(nil, 'OVERLAY')
    gui.texture_color(rule, tp.color.text.disabled)
    gui.hairline(rule, 'width')
    rule:Hide()
    local dot = plot:CreateTexture(nil, 'OVERLAY', nil, 1)
    gui.texture_color(dot, tp.color.text.enabled)
    dot:SetSize(5, 5)
    dot:Hide()
    -- a point alone has no segment: a mark in the line's color where it is
    local lone = plot:CreateTexture(nil, 'ARTWORK')
    lone:SetSize(4, 4)
    lone:Hide()
    local value_label = words('CENTER')
    value_label:Hide()
    chart.hover = {rule = rule, dot = dot, text = value_label}
    local hovered, cursor_x

    local function show_point(i)
        local point = chart.drawn.points[i]
        local spec = chart.spec
        rule:ClearAllPoints()
        rule:SetPoint('TOPLEFT', plot, 'TOPLEFT', point[1], 0)
        rule:SetPoint('BOTTOMLEFT', plot, 'BOTTOMLEFT', point[1], 0)
        rule:Show()
        dot:ClearAllPoints()
        dot:SetPoint('CENTER', plot, 'BOTTOMLEFT', point[1], point[2])
        dot:Show()
        value_label:SetText(spec.point_text and spec.point_text(point[3], point[4]) or tostring(point[4]))
        -- over the point, but inside the plot's ends
        local half, width = (value_label:GetStringWidth() or 0) / 2, plot:GetWidth() or 0
        value_label:ClearAllPoints()
        if point[1] - half < 0 then
            value_label:SetPoint('BOTTOMLEFT', plot, 'TOPLEFT', 0, 2)
        elseif point[1] + half > width then
            value_label:SetPoint('BOTTOMRIGHT', plot, 'TOPRIGHT', 0, 2)
        else
            value_label:SetPoint('BOTTOM', plot, 'TOPLEFT', point[1], 2)
        end
        value_label:Show()
    end
    local function hide_point()
        hovered, cursor_x = nil, nil
        rule:Hide()
        dot:Hide()
        value_label:Hide()
    end
    -- the point nearest the mouse's x, while the mouse is over the plot: nothing is touched while the
    -- mouse stays where it was, or near the same point
    local function follow()
        local points = chart.drawn and chart.drawn.points
        if not (points and points[1]) then
            return
        end
        local x = GetCursorPosition() / (plot:GetEffectiveScale() or 1) - (plot:GetLeft() or 0)
        if x == cursor_x then
            return
        end
        cursor_x = x
        -- (the points are in order of x: the last at or left of x, or the one after it if nearer)
        local low, high = 1, #points
        while low < high do
            local middle = ceil((low + high) / 2)
            if points[middle][1] <= x then
                low = middle
            else
                high = middle - 1
            end
        end
        local i = low
        if points[i + 1] and abs(points[i + 1][1] - x) < abs(points[i][1] - x) then
            i = i + 1
        end
        if i ~= hovered then
            hovered = i
            show_point(i)
        end
    end
    plot:SetScript('OnEnter', function()
        plot:SetScript('OnUpdate', follow)
        follow()
    end)
    plot:SetScript('OnLeave', function()
        plot:SetScript('OnUpdate', nil)
        hide_point()
    end)

    function chart:draw(spec)
        if spec ~= nil then
            self.spec = spec
        end
        spec = self.spec
        for _, pool in ipairs{segments, rules, y_labels, x_labels} do
            for _, piece in pairs(pool) do piece:Hide() end
        end
        lone:Hide()
        hide_point()
        local drawn = {points = {}, grid = {}, xs = {}}
        self.drawn = drawn
        local width, height = plot:GetWidth() or 0, plot:GetHeight() or 0
        nothing:SetText('')
        -- (not laid out yet: drawn when it is, OnSizeChanged)
        if not (spec and spec.from and spec.to) or width <= 0 or height <= 0 then
            return
        end
        local from, to = spec.from, max(spec.from, spec.to)
        -- the samples: POINT_GAP apart at least, the first and the last always
        local count = to > from and max(2, floor(width / POINT_GAP) + 1) or 1
        local low, high
        for i = 1, count do
            local x = i == count and to or from + (to - from) * (i - 1) / (count - 1)
            local y = spec.value(x)
            if y then
                tinsert(drawn.points, {count == 1 and width or (x - from) / (to - from) * width, 0, x, y})
                low, high = min(low or y, y), max(high or y, y)
            end
        end
        local points = drawn.points
        if not points[1] then
            nothing:SetText(spec.empty or '')
            return
        end
        low, high = min(low, spec.low or low), max(high, spec.high or high)
        local bottom, top, step = y_range(low, high, height, spec.step)
        drawn.bottom, drawn.top, drawn.step = bottom, top, step
        local function y_of(value)
            return (value - bottom) / (top - bottom) * height
        end
        -- the grid, its values at the left
        local n = 0
        for value = bottom, top + step / 2, step do
            n = n + 1
            local y = y_of(min(value, top))
            tinsert(drawn.grid, value)
            local across = rules[n]
            if not across then
                across = plot:CreateTexture(nil, 'BORDER')
                gui.texture_color(across, tp.color.panel.border)
                gui.hairline(across, 'height')
                rules[n] = across
            end
            across:ClearAllPoints()
            across:SetPoint('BOTTOMLEFT', plot, 'BOTTOMLEFT', 0, y)
            across:SetPoint('BOTTOMRIGHT', plot, 'BOTTOMRIGHT', 0, y)
            across:Show()
            local label = y_labels[n] or words('RIGHT')
            y_labels[n] = label
            label:ClearAllPoints()
            label:SetPoint('RIGHT', plot, 'BOTTOMLEFT', -4, y)
            label:SetText(spec.y_text and spec.y_text(value) or tostring(value))
            label:Show()
        end
        -- the line, in the color of where it ends against where it starts
        drawn.rising = points[#points][4] >= points[1][4]
        local color = drawn.rising and tp.color.green or tp.color.red
        for i, point in ipairs(points) do
            point[2] = y_of(point[4])
            local before = points[i - 1]
            if before then
                local segment = segments[i - 1]
                if not segment then
                    segment = plot:CreateLine(nil, 'ARTWORK')
                    segment:SetThickness(2)
                    segments[i - 1] = segment
                end
                gui.texture_color(segment, color)
                segment:SetStartPoint('BOTTOMLEFT', plot, before[1], before[2])
                segment:SetEndPoint('BOTTOMLEFT', plot, point[1], point[2])
                segment:Show()
            end
        end
        if #points == 1 then
            gui.texture_color(lone, color)
            lone:ClearAllPoints()
            lone:SetPoint('CENTER', plot, 'BOTTOMLEFT', points[1][1], points[1][2])
            lone:Show()
        end
        -- the times under it, as many as stand 1.5 widths apart: the first at the left end, the last at
        -- the right, the others centred under their time
        if count > 1 and spec.x_text then
            local widest = max(#spec.x_text(from), #spec.x_text(to)) * LABEL_LETTER
            local dates = max(2, min(MOST_DATES, floor(width / (1.5 * widest)) + 1))
            for i = 1, dates do
                local x = i == dates and to or from + (to - from) * (i - 1) / (dates - 1)
                tinsert(drawn.xs, x)
                local label = x_labels[i] or words('CENTER')
                x_labels[i] = label
                label:ClearAllPoints()
                if i == 1 then
                    label:SetPoint('TOPLEFT', plot, 'BOTTOMLEFT', 0, -2)
                elseif i == dates then
                    label:SetPoint('TOPRIGHT', plot, 'BOTTOMRIGHT', 0, -2)
                else
                    label:SetPoint('TOP', plot, 'BOTTOMLEFT', (x - from) / (to - from) * width, -2)
                end
                label:SetText(spec.x_text(x))
                label:Show()
            end
        end
    end
    plot:SetScript('OnSizeChanged', function() chart:draw() end)
    return chart
end

-- Trade Prince (2026-12-02; the owner: "give the option to open up the price graph both for our AH and for the
-- Blackwater so the user can compare the price movements of each, overlay with volume if possible"): two houses day by
-- day, for the Deals tab's side panel. Drawn after the dataviz skill's rules: one price scale from nothing for every
-- line (never a second scale on the same plot: what sold a day stands in a plot of its own under the prices, on the
-- same days), a line 2 wide per house in its fixed color (color.lua, chart.normal and chart.neutral), its last value
-- written at its end, the grid hairlines, the words in the inks; with the mouse over a day, that day lit across both
-- plots, a dot on each line, and the day's figures in a tooltip (the caller's). The mouse is followed in OnUpdate only
-- while it is over the chart, and the tooltip and marks move only when the day under it changes (CLAUDE.md,
-- Performance).
--
-- compare:draw{n, series, x_text, y_text, end_text, tip, bars_words, empty}
--   n           columns, the days, the oldest first
--   series      {{prices = {[column] = copper}, sold = {[column] = units}, paid = {[column] = copper}, color = a palette
--               color}, ...}: a price missing is a gap in the line, a day alone a short level stroke; a series without
--               sold draws no bars; paid, what buyers paid a unit that day, a small square in the line's color on the
--               same scale (0.12.0: the owner, 2026-12-08, "Build the recommended changes" of the study of Sold for, where
--               what sellers ask and what buyers pay parted on a falling market and the chart showed only the one)
--   x_text(i)   the day under column i (the first, the middle and the last are written)
--   y_text(v)   a price on the scale's lines; end_text(v), the last price of a line, at its end
--   tip(i)      the day's tooltip: title, then lines ({left, right} or words); nil for none
--   bars_words  the bars' name over their plot ("Sold a day")
--   empty       what the chart says with no price in any series (what sold is drawn under it all the same)
-- What was drawn is kept in compare.drawn, for the panel and the tests: step (a column's width), top (the price
-- scale's top), grid (its lines' values), points[j] ({x, y, column}, the plot's own pixels from its bottom left),
-- paid[j][column] ({x, y}), alone[j][column] (true: a day with no price either side, drawn as a short level stroke),
-- bars[j][column] (heights), bars_top (the bars' scale), ends[j] (the label's y and words), hovered (a column).
M.END_ROOM = 40      -- the right: each line's last value
M.DAY_ROOM = 14      -- under the plots: the days
M.BARS_HEIGHT = 40   -- the bars' plot
M.BARS_GAP = 18      -- between the plots: the bars' name and the top of their scale
M.BAR_MOST = 9       -- a bar's widest
M.PAID_SIZE = 4      -- a day's square of what buyers paid (the line's last day is a dot of 5, a day under the mouse 7)
M.ALONE_WIDTH = 10   -- a day with no price either side: its stroke's widest (six tenths of a column where that is less)
M.DIM = .45          -- the bars of the other days while one is under the mouse
function M.compare(parent)
    local chart = CreateFrame('Frame', nil, parent)
    local plot = CreateFrame('Frame', nil, chart)
    local bars_plot = CreateFrame('Frame', nil, chart)
    chart.plot, chart.bars_plot = plot, bars_plot
    local segments, rules, y_labels, x_labels, bar_pool, end_dots, end_labels, hover_dots = {}, {}, {}, {}, {}, {}, {}, {}
    local paid_pool = {}
    chart.segments, chart.y_labels, chart.x_labels, chart.end_labels = segments, y_labels, x_labels, end_labels
    local function words(owner, justify)
        local label = gui.label(owner or chart, gui.font_size.small)
        gui.text_color(label, tp.color.gray)
        label:SetJustifyH(justify or 'LEFT')
        return label
    end
    local function rule(owner)
        local across = owner:CreateTexture(nil, 'BORDER')
        gui.texture_color(across, tp.color.panel.border)
        gui.hairline(across, 'height')
        return across
    end
    local bars_name, bars_most = words(), words()
    local bars_floor = rule(bars_plot)
    bars_floor:SetPoint('BOTTOMLEFT', bars_plot, 'BOTTOMLEFT', 0, 0)
    bars_floor:SetPoint('BOTTOMRIGHT', bars_plot, 'BOTTOMRIGHT', 0, 0)
    local nothing = gui.label(chart, gui.font_size.small)
    gui.text_color(nothing, tp.color.gray)
    nothing:SetPoint('LEFT', plot, 'LEFT', gui.GAP, 0)
    nothing:SetPoint('RIGHT', plot, 'RIGHT', -gui.GAP, 0)
    nothing:SetJustifyH('CENTER')
    nothing:SetWordWrap(true)
    chart.empty, chart.bars_name, chart.bars_most = nothing, bars_name, bars_most
    -- the day under the mouse: a band across both plots, a dot on each line
    local band = chart:CreateTexture(nil, 'BACKGROUND', nil, 1)
    gui.texture_color(band, tp.color.hover)
    band:Hide()
    local mark = chart:CreateTexture(nil, 'OVERLAY')
    gui.texture_color(mark, tp.color.chart.mark)
    gui.hairline(mark, 'width')
    mark:Hide()
    -- what takes the mouse: the plots, not the ends' room
    local hit = CreateFrame('Frame', nil, chart)
    hit:SetPoint('TOPLEFT', chart, 'TOPLEFT', 0, 0)
    hit:SetPoint('BOTTOMRIGHT', chart, 'BOTTOMRIGHT', -END_ROOM, DAY_ROOM)
    hit:EnableMouse(true)
    hit:EnableMouseWheel(true)
    hit:SetScript('OnMouseWheel', function(_, delta) if chart.spare_wheel then chart.spare_wheel(delta) end end)
    chart.hit = hit

    local function dim(column)
        for _, set in pairs(bar_pool) do
            for i, bar in pairs(set) do
                bar:SetAlpha(column and i ~= column and DIM or 1)
            end
        end
    end
    local function show_day(column)
        local drawn = chart.drawn
        -- (nothing drawn yet: a chart in a folded section of the sheet has no days to light)
        if not drawn.step then
            return
        end
        chart.drawn.hovered = column
        local x = (column - .5) * drawn.step
        band:ClearAllPoints()
        band:SetPoint('TOPLEFT', plot, 'TOPLEFT', (column - 1) * drawn.step, 0)
        band:SetPoint('BOTTOMLEFT', bars_plot:IsShown() and bars_plot or plot, 'BOTTOMLEFT', (column - 1) * drawn.step, 0)
        band:SetWidth(drawn.step)
        band:Show()
        mark:ClearAllPoints()
        mark:SetPoint('TOPLEFT', plot, 'TOPLEFT', x, 0)
        mark:SetPoint('BOTTOMLEFT', bars_plot:IsShown() and bars_plot or plot, 'BOTTOMLEFT', x, 0)
        mark:Show()
        for j, series in ipairs(chart.spec.series) do
            local dot = hover_dots[j]
            local value = series.prices[column]
            if dot and value then
                dot:ClearAllPoints()
                dot:SetPoint('CENTER', plot, 'BOTTOMLEFT', x, drawn.y_of(value))
                dot:Show()
            elseif dot then
                dot:Hide()
            end
        end
        dim(column)
        local title, lines = nil, nil
        if chart.spec.tip then
            title, lines = chart.spec.tip(column)
        end
        if title then
            GameTooltip:SetOwner(hit, 'ANCHOR_LEFT')
            GameTooltip:AddLine(title)
            for _, line in ipairs(lines or {}) do
                if type(line) == 'table' then
                    local lr, lg, lb = tp.color.tip.note()
                    local rr, rg, rb = tp.color.tip.text()
                    GameTooltip:AddDoubleLine(line[1], line[2], lr, lg, lb, rr, rg, rb)
                else
                    local r, g, b = tp.color.tip.note()
                    GameTooltip:AddLine(line, r, g, b, true)
                end
            end
            GameTooltip:Show()
        end
    end
    local function hide_day()
        if chart.drawn then chart.drawn.hovered = nil end
        band:Hide()
        mark:Hide()
        for _, dot in pairs(hover_dots) do dot:Hide() end
        dim(nil)
    end
    chart.show_day, chart.hide_day = show_day, hide_day
    local cursor_x
    local function follow()
        local drawn = chart.drawn
        if not (drawn and drawn.step and drawn.step > 0) then
            return
        end
        local x = GetCursorPosition() / (hit:GetEffectiveScale() or 1) - (hit:GetLeft() or 0)
        if x == cursor_x then
            return
        end
        cursor_x = x
        local column = max(1, min(drawn.n, floor(x / drawn.step) + 1))
        if column ~= drawn.hovered then
            show_day(column)
        end
    end
    hit:SetScript('OnEnter', function()
        cursor_x = nil
        hit:SetScript('OnUpdate', follow)
        follow()
    end)
    hit:SetScript('OnLeave', function()
        hit:SetScript('OnUpdate', nil)
        hide_day()
        GameTooltip:Hide()
    end)

    function chart:draw(spec)
        if spec ~= nil then
            self.spec = spec
        end
        spec = self.spec
        for _, pool in ipairs{segments, rules, y_labels, x_labels, end_dots, end_labels, hover_dots} do
            for _, piece in pairs(pool) do piece:Hide() end
        end
        for _, pool in ipairs{bar_pool, paid_pool} do
            for _, set in pairs(pool) do
                for _, piece in pairs(set) do piece:Hide() end
            end
        end
        hide_day()
        nothing:SetText('')
        bars_name:SetText('')
        bars_most:SetText('')
        local drawn = {points = {}, bars = {}, ends = {}, grid = {}, paid = {}, alone = {}}
        self.drawn = drawn
        local width, height = self:GetWidth() or 0, self:GetHeight() or 0
        local n = spec and spec.n or 0
        if n < 1 or width <= END_ROOM or height <= DAY_ROOM then
            return
        end
        local series = spec.series or {}
        -- the scales: prices from nothing to the dearest; sold from nothing to the most
        local high, most = 0, 0
        for _, one in ipairs(series) do
            for i = 1, n do
                high = max(high, one.prices[i] or 0, one.paid and one.paid[i] or 0)
                most = max(most, one.sold and one.sold[i] or 0)
            end
        end
        local with_bars = most > 0
        local plot_width = width - END_ROOM
        local bottom = DAY_ROOM + (with_bars and BARS_HEIGHT + BARS_GAP or 0)
        plot:ClearAllPoints()
        plot:SetPoint('TOPLEFT', self, 'TOPLEFT', 0, 0)
        plot:SetPoint('BOTTOMRIGHT', self, 'BOTTOMRIGHT', -END_ROOM, bottom)
        bars_plot:ClearAllPoints()
        bars_plot:SetPoint('BOTTOMLEFT', self, 'BOTTOMLEFT', 0, DAY_ROOM)
        bars_plot:SetPoint('BOTTOMRIGHT', self, 'BOTTOMRIGHT', -END_ROOM, DAY_ROOM)
        bars_plot:SetHeight(BARS_HEIGHT)
        if with_bars then bars_plot:Show() else bars_plot:Hide() end
        local plot_height = height - bottom
        local step = plot_width / n
        drawn.step, drawn.n = step, n
        -- no price in any series: words in the plot's place, and what sold still drawn under them (since 2026-12-07 our data
        -- has every item's sales a day, its price a day only where enough are listed: an item never scanned has the bars)
        if high <= 0 then
            nothing:SetText(spec.empty or '')
            if not with_bars then
                return
            end
        end
        local _, top, grid_step = y_range(0, max(high, 1), plot_height)
        drawn.top = high > 0 and top or nil
        local function y_of(value)
            return value / top * plot_height
        end
        drawn.y_of = y_of
        -- the grid, its values at the left over each line
        local count = 0
        for value = 0, high > 0 and top + grid_step / 2 or -1, grid_step do
            count = count + 1
            local y = y_of(min(value, top))
            tinsert(drawn.grid, value)
            local across = rules[count] or rule(plot)
            rules[count] = across
            across:ClearAllPoints()
            across:SetPoint('BOTTOMLEFT', plot, 'BOTTOMLEFT', 0, y)
            across:SetPoint('BOTTOMRIGHT', plot, 'BOTTOMRIGHT', 0, y)
            across:Show()
            local label = y_labels[count] or words(plot)
            y_labels[count] = label
            label:ClearAllPoints()
            -- (over its line, the top one's under it: over it the words stood on the legend above the chart)
            if value + grid_step / 2 > top then
                label:SetPoint('TOPLEFT', plot, 'BOTTOMLEFT', 2, y - 1)
            else
                label:SetPoint('BOTTOMLEFT', plot, 'BOTTOMLEFT', 2, y + 1)
            end
            label:SetText(value == 0 and '0' or spec.y_text and spec.y_text(value) or tostring(value))
            label:Show()
        end
        -- the bars, a group a day, each house's in its color
        local with_sold = {}
        for j, one in ipairs(series) do
            if one.sold then tinsert(with_sold, j) end
        end
        if with_bars then
            local _, bars_top = y_range(0, most, BARS_HEIGHT)
            drawn.bars_top = bars_top
            bars_name:ClearAllPoints()
            bars_name:SetPoint('BOTTOMLEFT', bars_plot, 'TOPLEFT', 0, 3)
            bars_name:SetText(spec.bars_words or '')
            bars_most:ClearAllPoints()
            bars_most:SetPoint('BOTTOMRIGHT', bars_plot, 'TOPRIGHT', 0, 3)
            bars_most:SetText(tostring(bars_top))
            local m = #with_sold
            local each = min(BAR_MOST, max(1, (step * .8 - (m - 1)) / m))
            local group = m * each + (m - 1)
            for k, j in ipairs(with_sold) do
                local one = series[j]
                local set = bar_pool[j] or {}
                bar_pool[j] = set
                drawn.bars[j] = {}
                for i = 1, n do
                    local units = one.sold[i]
                    if units and units > 0 then
                        local bar = set[i]
                        if not bar then
                            bar = bars_plot:CreateTexture(nil, 'ARTWORK')
                            set[i] = bar
                        end
                        gui.texture_color(bar, one.color)
                        local bar_height = max(1, units / bars_top * BARS_HEIGHT)
                        bar:ClearAllPoints()
                        bar:SetPoint('BOTTOMLEFT', bars_plot, 'BOTTOMLEFT', (i - .5) * step - group / 2 + (k - 1) * (each + 1), 0)
                        bar:SetSize(each, bar_height)
                        bar:SetAlpha(1)
                        bar:Show()
                        drawn.bars[j][i] = bar_height
                    end
                end
            end
        end
        -- the lines, a gap where a day has no price; a day alone a short level stroke
        local used = 0
        local function stroke(color, x1, y1, x2, y2)
            used = used + 1
            local segment = segments[used]
            if not segment then
                segment = plot:CreateLine(nil, 'ARTWORK')
                segment:SetThickness(2)
                segments[used] = segment
            end
            gui.texture_color(segment, color)
            segment:SetStartPoint('BOTTOMLEFT', plot, x1, y1)
            segment:SetEndPoint('BOTTOMLEFT', plot, x2, y2)
            segment:Show()
        end
        for j, one in ipairs(series) do
            local points = {}
            drawn.points[j] = points
            local last
            for i = 1, n do
                local value = one.prices[i]
                if value then
                    local x, y = (i - .5) * step, y_of(value)
                    tinsert(points, {x, y, i})
                    if last and last[3] == i - 1 then
                        stroke(one.color, last[1], last[2], x, y)
                    end
                    last = {x, y, i}
                end
            end
            -- a day with no price either side of it: the line across its column, level (2026-12-08, the owner's Wizard's
            -- Hand of Frozen Wrath, whose scans' Dec 02 and Dec 04 set the scale and drew nothing). Not a dot: a square in
            -- the line's color is what buyers paid that day.
            drawn.alone[j] = {}
            for k, point in ipairs(points) do
                local before, after = points[k - 1], points[k + 1]
                if not (before and before[3] == point[3] - 1) and not (after and after[3] == point[3] + 1) then
                    local half = min(ALONE_WIDTH, step * .6) / 2
                    stroke(one.color, point[1] - half, point[2], point[1] + half, point[2])
                    drawn.alone[j][point[3]] = true
                end
            end
            -- the last day with a price: a dot, and its value at the line's end
            if last then
                local dot = end_dots[j]
                if not dot then
                    dot = plot:CreateTexture(nil, 'OVERLAY')
                    dot:SetSize(5, 5)
                    end_dots[j] = dot
                end
                gui.texture_color(dot, one.color)
                dot:ClearAllPoints()
                dot:SetPoint('CENTER', plot, 'BOTTOMLEFT', last[1], last[2])
                dot:Show()
                drawn.ends[j] = {y = last[2], text = spec.end_text and spec.end_text(one.prices[last[3]]) or ''}
            end
            -- what buyers paid each day, a square on the same scale
            if one.paid then
                local set = paid_pool[j] or {}
                paid_pool[j] = set
                drawn.paid[j] = {}
                for i = 1, n do
                    local value = one.paid[i]
                    if value and value > 0 then
                        local square = set[i]
                        if not square then
                            square = plot:CreateTexture(nil, 'OVERLAY')
                            square:SetSize(PAID_SIZE, PAID_SIZE)
                            set[i] = square
                        end
                        gui.texture_color(square, one.color)
                        local x, y = (i - .5) * step, y_of(value)
                        square:ClearAllPoints()
                        square:SetPoint('CENTER', plot, 'BOTTOMLEFT', x, y)
                        square:Show()
                        drawn.paid[j][i] = {x, y}
                    end
                end
            end
            local hover = hover_dots[j]
            if not hover then
                hover = plot:CreateTexture(nil, 'OVERLAY', nil, 1)
                hover:SetSize(7, 7)
                hover_dots[j] = hover
            end
            gui.texture_color(hover, one.color)
            hover:Hide()
        end
        -- the ends' words, kept a line apart where two lines end close
        local order = {}
        for j in pairs(drawn.ends) do tinsert(order, j) end
        sort(order, function(a, b) return drawn.ends[a].y > drawn.ends[b].y end)
        local floor_y = math.huge
        for _, j in ipairs(order) do
            local e = drawn.ends[j]
            e.y = min(e.y, floor_y - LABEL_HEIGHT, plot_height - LABEL_HEIGHT / 2)
            floor_y = e.y
            local label = end_labels[j] or words(plot)
            end_labels[j] = label
            gui.text_color(label, tp.color.text.enabled)
            label:ClearAllPoints()
            label:SetPoint('LEFT', plot, 'BOTTOMRIGHT', 6, max(LABEL_HEIGHT / 2, e.y))
            label:SetText(e.text)
            label:Show()
        end
        -- the days: the first, the middle and the last
        local columns = n >= 3 and {1, ceil(n / 2), n} or n == 2 and {1, 2} or {1}
        for k, i in ipairs(columns) do
            local label = x_labels[k] or words()
            x_labels[k] = label
            label:ClearAllPoints()
            local x = (i - .5) * step
            if i == 1 then
                label:SetPoint('TOPLEFT', self, 'BOTTOMLEFT', 0, DAY_ROOM - 1)
            elseif i == n then
                label:SetPoint('TOPRIGHT', self, 'BOTTOMLEFT', plot_width, DAY_ROOM - 1)
            else
                label:SetPoint('TOP', self, 'BOTTOMLEFT', x, DAY_ROOM - 1)
            end
            label:SetText(spec.x_text and spec.x_text(i) or '')
            label:Show()
        end
    end
    chart:SetScript('OnSizeChanged', function(self) self:draw() end)
    return chart
end
