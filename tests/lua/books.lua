-- coreader_books.lua: what is asked of the book sites, and what is made of their answers.
package.path = "plugin/coreader.koplugin/?.lua;" .. package.path
local count, failed = 0, 0
local function check(name, ok, got)
    count = count + 1
    if not ok then failed = failed + 1; print("FAIL " .. name .. (got ~= nil and ": " .. tostring(got) or "")) end
end
local B = require("coreader_books")

check("text", B.plain("Pride &amp; <b>Prejudice</b>&#8212;x &#x41;") == "Pride & Prejudice —x A" or B.plain("Pride &amp; <b>Prejudice</b>&#8212;x &#x41;") == "Pride & Prejudice —x A", B.plain("Pride &amp; <b>Prejudice</b>&#8212;x &#x41;"))
for from, to in pairs{ ["Wells, H. G. (Herbert George), 1866-1946"] = "H. G. Wells", ["H. G. Wells"] = "H. G. Wells", ["Wells, H. G"] = "H. G Wells",
    ["Smith, John, b. 1850"] = "John Smith", ["Plato"] = "Plato", ["Twain, Mark, 1835-1910"] = "Mark Twain" } do
    check("person " .. from, B.person(from) == to, B.person(from))
end

local year = tonumber(os.date("%Y")) - 96
check("search Gutenberg", B.searchUrl("gutenberg", "time & machine") == "https://www.gutenberg.org/ebooks/search.opds/?query=time%20%26%20machine")
check("its second page", B.searchUrl("gutenberg", "x", 2):match("&start_index=26$") ~= nil)
local ia = B.searchUrl("archive", 'the "time" -- machine')
check("the Internet Archive is only asked for what is free", ia:find("year%3A%5B1000%20TO%20" .. year .. "%5D", 1, true) and ia:find("NOT%20access-restricted-item%3Atrue", 1, true), ia)
check("and without what would break the question", not ia:find("%22%22", 1, true) and not ia:find("--", 1, true) and B.searchUrl("archive", '"-"') == nil)
check("own library", B.searchUrl("own", "a b/c", 1, "http://nas:8083") == "http://nas:8083/opds/search/a%20b%2Fc" and B.searchUrl("own", "a") == nil)
check("shelves", B.shelfUrl(638) == "https://www.gutenberg.org/ebooks/bookshelf/638.opds" and B.shelfUrl(638, 2):match("%?start_index=26$") ~= nil and B.shelfUrl(nil, 2):match("downloads&start_index=26$") ~= nil)

-- as Project Gutenberg answers (2026-12-31), without the pictures
local feed = [[<?xml version="1.0" encoding="utf-8"?>
<feed xmlns="http://www.w3.org/2005/Atom"><title>Books: time machine</title>
<entry>
<updated>2026-12-31T23:26:19Z</updated>
<id>https://www.gutenberg.org/ebooks/35.opds</id>
<title>The Time Machine</title>
<content type="text">H. G. Wells</content>
<link type="application/atom+xml;profile=opds-catalog" rel="subsection" href="/ebooks/35.opds"/>
</entry>
<entry>
<id>https://www.gutenberg.org/ebooks/subjects/search.opds/?query=time</id>
<title>Subjects</title>
</entry>
<entry>
<id>https://www.gutenberg.org/ebooks/99.opds</id>
<title>Tales &amp; Stories</title>
<content type="text">12 downloads</content>
</entry>
</feed>]]
local list, more = B.list("gutenberg", feed)
check("books, and not subjects", #list == 2 and list[1].id == "35" and list[1].author == "H. G. Wells" and list[2].title == "Tales & Stories" and list[2].author == nil and not more, #list)
check("cover", list[1].cover == "https://www.gutenberg.org/cache/epub/35/pg35.cover.medium.jpg")
check("no catalogue", B.list("gutenberg", "<html>") == nil and B.list("own", "<html>", nil, "http://x") == nil)
local entry = [[<entry><title>The Time Machine</title><content type="xhtml"><div><p>
Summary:
"The Time Machine" is &lt;good&gt;. (This is an automatically generated summary.)
</p></div></content><rights>Public domain in the USA.</rights>
<link type="application/epub+zip" rel="http://opds-spec.org/acquisition" title="EPUB (older)" length="162730" href="https://www.gutenberg.org/ebooks/35.epub.noimages"/>
<link type="application/x-mobipocket-ebook" rel="http://opds-spec.org/acquisition" length="2" href="https://www.gutenberg.org/ebooks/35.kindle.noimages"/>
</entry><entry><title>The Time Machine</title>
<link type="application/epub+zip" rel="http://opds-spec.org/acquisition" title="EPUB3" length="307155" href="https://www.gutenberg.org/ebooks/35.epub3.images"/></entry>]]
local book = list[1]
check("where to ask about it", B.aboutUrl(book) == "https://www.gutenberg.org/ebooks/35.opds")
check("the best file", B.about(book, entry) and book.epub:match("35%.epub3%.images$") and book.size == 307155, book.epub)
check("summary and rights", book.summary == '"The Time Machine" is <good>.' and book.rights == "Public domain in the USA.", book.summary)
check("then there is nothing left to ask", B.aboutUrl(book) == nil)
check("no EPUB", B.about({ site = "gutenberg", id = "1" }, "<entry><title>x</title></entry>") == false)

list = B.list("archive", "", function() return { response = { docs = {
    { identifier = "tm00well", title = "The time machine", creator = { "Wells, H. G. (Herbert George), 1866-1946", "x" }, year = 1922 }, { identifier = "new", title = "New", year = 2019 },
    { identifier = "undated", title = "Undated" }, { identifier = "bad/../id", title = "Bad", year = 1900 }, { identifier = "s", title = "S", year = "1895" } } } } end)
check("only what is out of copyright", #list == 2 and list[1].id == "tm00well" and list[1].author == "H. G. Wells" and list[1].scan and list[2].year == 1895, #list)
check("no nonsense", B.list("archive", "", function() return nil end) == nil)
book = list[1]
check("the file of a scan", B.about(book, "", function() return { metadata = { description = { "<p>Old.</p>" } }, files = { { name = "a.pdf", format = "Text PDF" }, { name = "sub/a b.epub", format = "EPUB", size = "51000" } } } end)
    and book.epub == "https://archive.org/download/tm00well/sub/a%20b.epub" and book.size == 51000 and book.summary == "Old.", book.epub)

local own = [[<feed><entry><title>Project &amp; Dawn</title><author><name>Ann Author</name></author><author><name>Second</name></author><published>2024-05-01T00:00:00+00:00</published><summary>Mine.</summary>
<link type="image/jpeg" href="/opds/cover/7" rel="http://opds-spec.org/image"/><link type="image/jpeg" href="/opds/thumb/7" rel="http://opds-spec.org/image/thumbnail"/>
<link rel="http://opds-spec.org/acquisition" href="/opds/download/7/epub/" length="9000" type="application/epub+zip"/></entry>
<entry><title>Only a PDF</title><link rel="http://opds-spec.org/acquisition" href="/opds/download/8/pdf/" type="application/pdf"/></entry></feed>]]
list = B.list("own", own, nil, "http://nas:8083")
check("own library's books", #list == 1 and list[1].title == "Project & Dawn" and list[1].author == "Ann Author" and list[1].epub == "http://nas:8083/opds/download/7/epub/" and list[1].cover == "http://nas:8083/opds/cover/7" and list[1].year == 2024 and list[1].size == 9000, #list)
check("behind a folder", B.list("own", own, nil, "http://nas/calibre")[1].epub == "http://nas/opds/download/7/epub/")

for from, to in pairs{ ["192.168.1.10:8083"] = "http://192.168.1.10:8083", ["HTTP://nas:8083/opds/"] = "http://nas:8083", ["https://b.example/calibre"] = "https://b.example/calibre" } do
    check("address " .. from, B.ownAddress(from) == to, B.ownAddress(from))
end
check("no address", B.ownAddress("") == nil and B.ownAddress("ftp://x") == nil and B.ownAddress('http://a"b') == nil)
local conf = B.ownConf("server = http://nas:8083/\r\nname = me\npassword = a = b #1\n")
check("kept", conf.server == "http://nas:8083" and conf.name == "me" and conf.password == "a = b #1", conf.password)
check("nothing kept", B.ownConf("") == nil and B.ownConf(nil) == nil)
print(string.format("books: %d checks, %d failed", count, failed))
os.exit(failed == 0 and 0 or 1)
