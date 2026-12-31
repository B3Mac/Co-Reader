-- Books to be had: what Project Gutenberg, the Internet Archive and the reader's own library (Calibre-Web, or
-- another one with an OPDS catalogue of its kind) answer, and fetching a book from there. Which sites, and how they
-- are asked, follows KindleFetch by william-spongberg (MIT). Library Genesis and Z-Library are left out, and
-- of the Internet Archive only what is out of copyright is asked for.

local M = {}

M.SITES = { gutenberg = "Project Gutenberg", archive = "Internet Archive", own = "Your library" }
M.OPEN = { gutenberg = "https://www.gutenberg.org", archive = "https://archive.org" }
-- books before this year are in the public domain in the United States: 95 years after they came out
function M.freeUntil() return tonumber(os.date("%Y")) - 96 end

-- shelves to look through without searching: a name, and Project Gutenberg's number for it
M.SHELVES = {
    { "Popular now", nil }, { "Science fiction & fantasy", 638 }, { "Adventure", 644 }, { "Crime & mystery", 640 },
    { "Myths & legends", 646 }, { "Short stories", 634 }, { "Classics", 649 }, { "Humour", 641 }, { "Biographies", 643 },
}

------------------------------------------------------------------ text

local ENTITIES = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'", nbsp = " " }
local function utf8char(n)
    if not n or n > 0x10FFFF then return "" end
    if n < 0x80 then return string.char(n) end
    if n < 0x800 then return string.char(0xC0 + math.floor(n / 64), 0x80 + n % 64) end
    if n < 0x10000 then return string.char(0xE0 + math.floor(n / 4096), 0x80 + math.floor(n / 64) % 64, 0x80 + n % 64) end
    return string.char(0xF0 + math.floor(n / 262144), 0x80 + math.floor(n / 4096) % 64, 0x80 + math.floor(n / 64) % 64, 0x80 + n % 64)
end
local function plain(s)
    if type(s) ~= "string" then return nil end
    s = s:gsub("<[^>]*>", " "):gsub("&#x(%x+);", function(h) return utf8char(tonumber(h, 16)) end)
        :gsub("&#(%d+);", function(d) return utf8char(tonumber(d)) end):gsub("&(%a+);", ENTITIES)
        :gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    return s ~= "" and s or nil
end
M.plain = plain

local function encode(s) return (s:gsub("[^%w%-_%.~]", function(c) return string.format("%%%02X", c:byte()) end)) end

-- "Wells, H. G. (Herbert George), 1866-1946" -> "H. G. Wells"
local function person(s)
    s = plain(s)
    if not s then return nil end
    s = s:gsub("%s*%b()", ""):gsub(",%s*%d%d%d%d?%-?%d*%??$", ""):gsub(",%s*[bd]%.%s*%d+$", "")
    local last, first = s:match("^([^,]+),%s*([^,]+)$")
    return first and first .. " " .. last or s
end
M.person = person

------------------------------------------------------------------ asking

-- the address of a search; site: "gutenberg", "archive" or "own". own: the address of the reader's own library
function M.searchUrl(site, query, page, own)
    page = page or 1
    if site == "gutenberg" then
        return M.OPEN.gutenberg .. "/ebooks/search.opds/?query=" .. encode(query) .. (page > 1 and "&start_index=" .. (page - 1) * 25 + 1 or "")
    elseif site == "archive" then
        local words = {}
        for word in query:gsub('[\\"]', " "):gmatch("%S+") do
            if word:find("[%w\128-\255]") then words[#words + 1] = ('(title:"%s" OR creator:"%s")'):format(word, word) end
        end
        if #words == 0 then return nil end
        local q = table.concat(words, " AND ") .. " AND mediatype:texts AND NOT access-restricted-item:true AND format:EPUB AND year:[1000 TO " .. M.freeUntil() .. "]"
        return M.OPEN.archive .. "/advancedsearch.php?q=" .. encode(q) .. "&fl%5B%5D=identifier&fl%5B%5D=title&fl%5B%5D=creator&fl%5B%5D=year&fl%5B%5D=language"
            .. "&sort%5B%5D=downloads%20desc&rows=25&page=" .. page .. "&output=json"
    elseif site == "own" and own then
        return own .. "/opds/search/" .. encode(query)
    end
end
function M.shelfUrl(number, page)
    local from = page and page > 1 and (page - 1) * 25 + 1 or nil
    if not number then return M.OPEN.gutenberg .. "/ebooks/search.opds/?sort_order=downloads" .. (from and "&start_index=" .. from or "") end
    return M.OPEN.gutenberg .. "/ebooks/bookshelf/" .. number .. ".opds" .. (from and "?start_index=" .. from or "")
end
function M.newUrl(own) return own .. "/opds/new" end

------------------------------------------------------------------ what they answer

-- the links of an entry: { rel, type, href, length, title }
local function links(entry)
    local out = {}
    for tag in entry:gmatch("<link(.-)/?>") do
        local function get(name) return plain(tag:match('%s' .. name .. '%s*=%s*"([^"]*)"') or tag:match("%s" .. name .. "%s*=%s*'([^']*)'")) end
        out[#out + 1] = { rel = get("rel") or "", type = get("type") or "", href = get("href"), length = tonumber(get("length")), title = get("title") }
    end
    return out
end

local function absolute(base, href)
    if not href then return nil end
    if href:match("^https?://") then return href end
    if href:sub(1, 1) ~= "/" then return nil end
    return base:match("^(https?://[^/]+)") .. href
end

local BEST = { "%.epub3%.images$", "%.epub%.images$", "%.epub%.noimages$" }

local function gutenbergList(body)
    if not body:find("<feed", 1, true) then return nil end
    local out = {}
    for entry in body:gmatch("<entry>(.-)</entry>") do
        local id = entry:match("<id>https?://www%.gutenberg%.org/ebooks/(%d+)%.opds</id>")
        local title = plain(entry:match("<title>(.-)</title>"))
        if id and title then
            local author = plain(entry:match("<content[^>]*>(.-)</content>"))
            if author and author:match("^%d+ downloads?$") then author = nil end
            out[#out + 1] = { site = "gutenberg", id = id, title = title, author = author and author ~= "Various" and author or nil,
                cover = M.OPEN.gutenberg .. "/cache/epub/" .. id .. "/pg" .. id .. ".cover.medium.jpg" }
        end
    end
    return out, body:find('rel="next"', 1, true) ~= nil or #out >= 25
end

local function archiveList(answer)
    local docs = type(answer) == "table" and type(answer.response) == "table" and answer.response.docs
    if type(docs) ~= "table" then return nil end
    local out, last = {}, M.freeUntil()
    local function first(v) if type(v) == "table" then v = v[1] end return (type(v) == "string" or type(v) == "number") and tostring(v) or nil end
    for _, d in ipairs(docs) do
        local id, title, year = first(d.identifier), plain(first(d.title)), tonumber(first(d.year))
        if id and id:match("^[%w%._%-]+$") and title and year and year <= last then
            out[#out + 1] = { site = "archive", id = id, title = title, author = person(first(d.creator)), year = year, scan = true, cover = M.OPEN.archive .. "/services/img/" .. id }
        end
    end
    return out, #docs >= 25
end

local function ownList(body, own)
    if not body:find("<feed", 1, true) then return nil end
    local out = {}
    for entry in body:gmatch("<entry>(.-)</entry>") do
        local title, epub, cover, size = plain(entry:match("<title>(.-)</title>"))
        for _, l in ipairs(links(entry)) do
            if l.rel:find("/acquisition", 1, true) and l.type:find("epub", 1, true) then epub, size = absolute(own, l.href), l.length end
            if l.rel:find("/image", 1, true) and (not cover or not l.rel:find("thumbnail", 1, true)) then cover = absolute(own, l.href) end
        end
        if title and epub then
            local names = {}
            for name in entry:gmatch("<author>.-<name>(.-)</name>") do names[#names + 1] = plain(name) end
            out[#out + 1] = { site = "own", id = epub:gsub("^.-//[^/]+", ""):gsub("[^%w]+", "-"), title = title, author = names[1], cover = cover, epub = epub, size = size,
                summary = plain(entry:match("<summary[^>]*>(.-)</summary>") or entry:match("<content[^>]*>(.-)</content>")),
                year = tonumber((entry:match("<published>(%d%d%d%d)"))) }
        end
    end
    return out, false
end

-- the books in an answer, and whether there may be more; nil when it is none
function M.list(site, body, decode, own)
    if site == "archive" then return archiveList(decode(body)) end
    if site == "own" then return ownList(body, own) end
    return gutenbergList(body)
end

-- where more is found about a book before it is fetched; nil when all is known
function M.aboutUrl(book)
    if book.epub then return nil end
    if book.site == "gutenberg" then return M.OPEN.gutenberg .. "/ebooks/" .. book.id .. ".opds" end
    if book.site == "archive" then return M.OPEN.archive .. "/metadata/" .. book.id end
end

-- adds epub, size, summary and rights to a book; false when there is no EPUB of it
function M.about(book, body, decode)
    if book.site == "gutenberg" then
        local found = {}
        for entry in body:gmatch("<entry>(.-)</entry>") do
            for _, l in ipairs(links(entry)) do
                if l.href and l.type:find("application/epub+zip", 1, true) then
                    for i, pattern in ipairs(BEST) do if l.href:match(pattern) and not found[i] then found[i] = l end end
                end
            end
            local text = entry:match("Summary:%s*(.-)</p>")
            if text and not book.summary then book.summary = plain((text:gsub("%s*%(This is an automatically generated summary%.%)%s*", ""))) end
            book.rights = book.rights or plain(entry:match("<rights>(.-)</rights>"))
        end
        local best = found[1] or found[2] or found[3]
        if not best then return false end
        book.epub, book.size = absolute(M.OPEN.gutenberg, best.href), best.length
        return true
    elseif book.site == "archive" then
        local answer = decode(body)
        if type(answer) ~= "table" or type(answer.files) ~= "table" then return false end
        for _, f in ipairs(answer.files) do
            if type(f) == "table" and f.format == "EPUB" and type(f.name) == "string" and tostring(f.private) ~= "true" then
                book.epub = M.OPEN.archive .. "/download/" .. book.id .. "/" .. (f.name:gsub("[^/]+", encode))
                book.size = tonumber(f.size)
                break
            end
        end
        local about = type(answer.metadata) == "table" and answer.metadata.description
        if type(about) == "table" then about = about[1] end
        book.summary = book.summary or plain(about)
        return book.epub ~= nil
    end
    return book.epub ~= nil
end

------------------------------------------------------------------ the reader's own library

-- What was typed as its address, without what people add; nil if it is none.
function M.ownAddress(s)
    s = (s or ""):gsub("%s+", "")
    if s == "" then return nil end
    if not s:match("^%a[%w+.-]*:/") then s = "http://" .. s end
    s = s:gsub("^%a+", string.lower):gsub("/+$", ""):gsub("/opds$", "")
    return s:match("^https?://%w[%w.:/_~%%%-]*$")
end

function M.ownConf(text)
    local conf = {}
    for line in ((text or "") .. "\n"):gmatch("([^\n]*)\n") do
        local k, v = line:match("^(%l+)%s*=%s*(.-)%s*$")
        if k then conf[k] = v end
    end
    conf.server = conf.server and conf.server:gsub("/+$", "")
    return conf.server and conf.server ~= "" and conf or nil
end

M.WHY = {
    offline = "Can't be reached. Is Wi-Fi on?", denied = "The name or the password is not right.", none = "It is not there any more.",
    tls = "The connection is not secure.", setup = "The address is not right.", exists = "It is on the Kindle already.",
    notabook = "What came was not a book.", full = "The Kindle's storage is full.", error = "It answered with an error.",
}

return M
