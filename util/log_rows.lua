select(2, ...) 'tp.util.log_rows'

-- Trade Prince: a log kept as rows. Its first line, the header, names the fields; each line after it is a row of their
-- values in that order, ";" between them, an absent value an empty field and the empty ones at the end left off:
--   #1;time;item_id;quantity;price;verdict;resale;basis;profit;why;percent;sale;rate;daily;name;reason;at_price;...
--   1765200000;9501;1;29900;buy;48902;next;16556;usual;60;61655;0.45;6.8;Runecloth Bag;;12;...
-- The deal log is kept so since 0.12.0 (tabs/deals/deal_log.lua). Until then each of its lines named every field it had
-- ("at_price=12"): those names were 53% of its 7.2 MB, in the owner's saved file of 20 MB that the game reads at every
-- login and writes at every logout, and its 10,883 lines took 3.6 MB as rows (measured 2026-12-08). The owner, 2026-12-08: "do things similarly to
-- simplify, use a proven approach and maybe also improve performance, speed, overhead".
--
-- The old line: the POSITIONAL fields in their order, then "name=value" for each other field it has (core/results.lua,
-- log_line). Saved files from before keep them, so every reader here reads both, in any mix:
--   - a row never holds "=" (a line a row cannot hold exactly stays an old line), so a line with "=" is an old line,
--     and an old line without one has no named field and reads the same either way;
--   - a header starts with "#", a row or an old line with its time, so a header sorts first where a log is put in the
--     order of its times (main.lua, merge_store; tools/collect.lua, merge);
--   - a row is read by the nearest header above it.
-- A field its header lacks is added at the header's end, so a row stays true under every later header of its log.
-- Read back (as_line), a row is the old line it stands for: tools/collect.lua keeps the logs outside the game as old
-- lines, so the files there and the tools that read them (tools/deal_analysis.py, tools/calibrate) never change.
-- Plain Lua without the game's API: tools/collect.lua loads it outside the game.

local find, sub, match, gmatch, concat = string.find, string.sub, string.match, string.gmatch, table.concat

-- the header's first field: the version of this format
M.VERSION = '#1'
-- the fields of an old line before its named ones: the purchase log's (core/results.lua, LOG_FIELDS), then the item's name
M.POSITIONAL = {'time', 'item_id', 'quantity', 'price', 'verdict', 'resale', 'basis', 'profit', 'why', 'percent', 'sale', 'rate', 'daily', 'name'}
local FIXED = #POSITIONAL
-- an old line's positional fields, and where its named ones begin
local FIRST = '^' .. string.rep('([^;]*);', FIXED - 1) .. '([^;]*)()'

-- a line's fields, and how many
local function split(line)
    local parts, n = {}, 0
    for part in gmatch(line .. ';', '([^;]*);') do
        n = n + 1
        parts[n] = part
    end
    return parts, n
end

-- a header: its field names, and the place of each
local function header_of(names)
    local at = {}
    for i, name in ipairs(names) do
        at[name] = i
    end
    return {names = names, at = at}
end

-- the fields a header gained since it had size go again (a line it was grown for stayed an old line)
local function shrink(header, size)
    for i = #header.names, size + 1, -1 do
        header.at[header.names[i]], header.names[i] = nil, nil
    end
end

-- a new log's header: the positional fields alone, the rest added as rows bring them
function M.new_header()
    local names = {}
    for i, name in ipairs(POSITIONAL) do
        names[i] = name
    end
    return header_of(names)
end

function M.is_header(line)
    return type(line) == 'string' and sub(line, 1, 1) == '#'
end

-- a header line read back; nil for a line that is not a header of this version
function M.read_header(line)
    if type(line) == 'string' and sub(line, 1, #VERSION + 1) == VERSION .. ';' then
        return header_of((split(sub(line, #VERSION + 2))))
    end
end

function M.header_line(header)
    return VERSION .. ';' .. concat(header.names, ';')
end

-- whether a line is an old one, with named fields
function M.is_old(line)
    return find(line, '=', 1, true) ~= nil
end

-- An old line as a row of header; nil when a row cannot hold it exactly: a value with "=" in it, a named field with an
-- empty value or one named twice (a row tells neither from an absent value). A field the header lacks is added at its
-- end. exact: nil too unless its named fields come in the header's order, so that the row reads back as that very line.
function M.as_row(line, header, exact)
    local values = {match(line, FIRST)}
    local from = values[FIXED + 1]
    local equals = find(line, '=', 1, true)
    if not from or equals and equals < from then
        return
    end
    values[FIXED + 1] = nil
    local names, at = header.names, header.at
    local size, last, at_end = #names, 0, #line + 1
    for i = FIXED, 1, -1 do
        if values[i] ~= '' then
            last = i
            break
        end
    end
    -- each named field right where the one before it ends, to the end of the line: none without a name or a value
    while from < at_end do
        local _, stop, name, value = find(line, '^;([%a_][%w_]*)=([^;=]+)', from)
        local place = stop and at[name]
        if stop and not place then
            place = #names + 1
            names[place], at[name] = name, place
        end
        if not stop or values[place] or exact and place < last then
            shrink(header, size)
            return
        end
        values[place], from = value, stop + 1
        if place > last then
            last = place
        end
    end
    for i = 1, last do
        values[i] = values[i] or ''
    end
    return concat(values, ';', 1, last)
end

-- A row of header as the old line it stands for: the positional fields, then "name=value" for each other value it has,
-- in the header's order
function M.as_line(row, header)
    local parts, n = split(row)
    local out, names = {}, header.names
    for i = 1, FIXED do
        out[i] = parts[i] or ''
    end
    for i = FIXED + 1, n do
        local value = parts[i]
        if value ~= '' then
            out[#out + 1] = (names[i] or ('field' .. i)) .. '=' .. value
        end
    end
    return concat(out, ';')
end

-- The named fields of a log's old lines in one order: each before every field that comes after it in a line, and of
-- those free to come next, the one the newest lines name first. A writer only ever adds a field, where its list has it,
-- so the lines of a log agree on one order (all 30,000 lines of the owner's deal log and of the one kept outside the
-- game did, 2026-12-08); a line that does not stays an old line (convert).
local function field_order(log)
    local order, rank, follows, before = {}, {}, {}, {}
    for i = #log, 1, -1 do
        local line = log[i]
        if type(line) == 'string' and is_old(line) then
            local last
            for name in gmatch(line, ';([%a_][%w_]*)=') do
                if not rank[name] then
                    order[#order + 1] = name
                    rank[name], follows[name], before[name] = #order, {}, 0
                end
                if last and last ~= name and not follows[last][name] then
                    follows[last][name], before[name] = true, before[name] + 1
                end
                last = name
            end
        end
    end
    local names, placed = {}, {}
    while #names < #order do
        local pick, loose
        for _, name in ipairs(order) do
            if not placed[name] then
                loose = loose or name
                if before[name] == 0 then
                    pick = name
                    break
                end
            end
        end
        -- (none free: lines that disagree, and the first named goes next)
        pick = pick or loose
        names[#names + 1], placed[pick] = pick, true
        for name in pairs(follows[pick]) do
            before[name] = before[name] - 1
        end
    end
    return names
end

-- Whether a log is rows under one header, with nothing for convert to do: an old line in it is one a row cannot hold.
-- Asked at every login, so only a look at each line: about 2 ms for 10,000 (measured 2026-12-08).
function M.whole(log)
    if #log == 0 then
        return true
    end
    local header = read_header(log[1])
    if not header then
        return false
    end
    for i = 2, #log do
        local line = log[i]
        if type(line) ~= 'string' or sub(line, 1, 1) == '#' or find(line, '=', 1, true) and as_row(line, header, true) then
            return false
        end
    end
    return true
end

-- A log as rows under one header: the one it has, else one made from the order of its old lines' fields. An old line
-- becomes a row where the row reads back as that very line, byte for byte (as_row, exact: so tools/collect.lua knows a
-- line it kept before), else it stays as it was; a row under another header (two logs joined: main.lua, merge_store) is
-- read by that one and written again under this. Returns the new list, and how many lines became rows and stayed old.
function M.convert(log)
    local header = read_header(log[1])
    if not header then
        local names = new_header().names
        for _, name in ipairs(field_order(log)) do
            names[#names + 1] = name
        end
        header = header_of(names)
    end
    local out, made, kept, above = {false}, 0, 0, header
    for i, line in ipairs(log) do
        if type(line) ~= 'string' then
            -- (nothing a log holds)
        elseif is_header(line) then
            above = i > 1 and read_header(line) or header
        else
            local old = line
            if above ~= header and not is_old(line) then
                old = as_line(line, above)
            end
            if old == line and not is_old(line) then
                -- a row of this header, or an old line with no named field: the same as a row
                out[#out + 1] = line
            else
                local row = as_row(old, header, true)
                if row then
                    out[#out + 1], made = row, made + 1
                else
                    out[#out + 1], kept = old, kept + 1
                end
            end
        end
    end
    out[1] = header_line(header)
    return out, made, kept
end

-- A log read back as old lines, its headers left out: what every reader of the old lines takes (tools/collect.lua)
function M.lines(log)
    local out, above = {}, nil
    for _, line in ipairs(type(log) == 'table' and log or empty) do
        if type(line) ~= 'string' then
            -- (nothing a log holds)
        elseif is_header(line) then
            above = read_header(line)
        elseif above and not is_old(line) then
            out[#out + 1] = as_line(line, above)
        else
            out[#out + 1] = line
        end
    end
    return out
end

-- how many lines a log keeps, its header left out
function M.count(log)
    return #log - (is_header(log[1]) and 1 or 0)
end
