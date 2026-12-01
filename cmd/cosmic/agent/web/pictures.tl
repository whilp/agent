--- The page's pictures: what the composer uploaded and what a kept session holds, by the SHA-256 of their bytes,
--- the oldest let go past 96 MB; and their routes (an upload, and a picture by its sha).

local Codec = require("cosmic.codec")
local Hash = require("cosmic.hash")
local Html = require("cosmic.html")
local Json = require("cosmic.json")
local Lane = require("cmd.cosmic.agent.web.lane")
local Url = require("cosmic.url")
local View = require("cmd.cosmic.agent.web.view")
local Web = require("cosmic.web")

local id_of = Lane.id_of

local record Pictures
  --- One picture: its media type and its bytes.
  record Picture
    media: string
    data: string
  end

  --- The pictures of one server.
  record Store
    --- Keeps a picture: its sha.
    remember: function(media: string, data: string): string
    --- Keeps the images of a session's messages.
    remember_all: function(messages: {Json.Value})
    get: function(sha: string): Pictures.Picture?
    --- The routes: an upload from the page (`from_page`), and a picture by its sha, read from the session the page
    --- names (`messages_of`) where the store has let it go.
    routes: function(from_page: function(req: Web.Request): boolean, not_from_page: function(what: string): Web.Response,
      messages_of: function(id: integer): {Json.Value}?): {Web.Route}
  end
end

--- The most bytes of pictures kept.
local IMAGE_CACHE <const> = 96 * 1024 * 1024

--- The media type of a picture from its first bytes, or nil where it is none the model takes.
function Pictures.sniff(bytes: string): string?
  if bytes:sub(1, 3) == "\255\216\255" then return "image/jpeg" end
  if bytes:sub(1, 8) == "\137PNG\r\n\26\n" then return "image/png" end
  if bytes:sub(1, 4) == "GIF8" then return "image/gif" end
  if bytes:sub(1, 4) == "RIFF" and bytes:sub(9, 12) == "WEBP" then return "image/webp" end
  return nil
end

--- A store, empty.
function Pictures.new(): Pictures.Store
  -- The pictures of the page, by the SHA-256 of their bytes: what the composer uploaded, and what a kept session holds
  -- (the page asks for it by the sha its events carry). The oldest go when the cache is over IMAGE_CACHE bytes.
  local pictures: mut {string: Pictures.Picture} = {}
  local picture_order: mut {string} = {}
  local picture_bytes = 0
  local function remember_picture(media: string, data: string): string
    local sha = Hash.hex_sha256(data)
    if pictures[sha] == nil then
      pictures[sha] = { media = media, data = data }
      picture_order[#picture_order + 1] = sha
      picture_bytes = picture_bytes + #data
      while picture_bytes > IMAGE_CACHE and #picture_order > 1 do
        local old = table.remove(picture_order, 1)
        local gone = if old ~= nil then pictures[old] else nil end
        if old ~= nil and gone ~= nil then
          picture_bytes = picture_bytes - #gone.data
          pictures[old] = nil
        end
      end
    end
    return sha
  end

  --- The images of a kept session's messages, put in the cache (so the page can ask for them).
  local function remember_pictures(messages: {Json.Value})
    for _, m in ipairs(messages) do
      local message = Json.object_of(m)
      local blocks = if message ~= nil then Json.array_of(message["content"]) else nil end
      for _, b in ipairs(blocks or {}) do
        local block = Json.object_of(b)
        local source = if block ~= nil then Json.object_of(block["source"]) else nil end
        local media = if source ~= nil then Json.string_of(source["media_type"]) else nil end
        local data = if source ~= nil then Json.string_of(source["data"]) else nil end
        if block ~= nil and block["type"] == "image" and media ~= nil and data ~= nil then
          local _ = remember_picture(media, (Codec.unbase64(data)) or "")
        end
      end
    end
  end

  local function routes(from_page: function(req: Web.Request): boolean, not_from_page: function(what: string): Web.Response,
                        messages_of: function(id: integer): {Json.Value}?): {Web.Route}
    return {
      -- A picture for the composer: its bytes as the body, its type from its first bytes. The answer is its sha, which the page makes a chip of.
      Web.post("/ui/image", function(req: Web.Request): Web.Response
        if not from_page(req) then return not_from_page("a picture") end
        local body, _ = req:bytes()
        if body == nil or #body == 0 then return Web.text("no picture came\n", { status = 400 }) end
        local media = Pictures.sniff(body)
        if media == nil then
          return Web.text("that is not a jpeg, png, gif or webp picture\n", { status = 415 })
        end
        local sha = remember_picture(media, body)
        -- Its chip for the composer (View.picture_chip), which names it by its sha.
        return Web.text(Html.raw(View.picture_chip(sha)), { headers = { ["content-type"] = "text/html; charset=utf-8", ["cache-control"] = "no-store" } })
      end),
      Web.get("/ui/img/:sha", function(req: Web.Request): Web.Response
        local sha = req.params["sha"] or ""
        local held = pictures[sha]
        if held == nil then
          -- A kept session's picture, after the server started again: read it from the session the page names.
          local query, _ = req:query()
          local given = if query ~= nil then Url.query_first(query, "s") else nil end
          local id = id_of(given)
          if id ~= nil then
            local loaded = messages_of(id)
            if loaded ~= nil then remember_pictures(loaded) end
            held = pictures[sha]
          end
        end
        if held == nil then return Web.text("no such picture\n", { status = 404 }) end
        return Web.text(held.data, { headers = { ["content-type"] = held.media, ["cache-control"] = "private, max-age=86400, immutable" } })
      end),
    }
  end

  return {
    remember = remember_picture, remember_all = remember_pictures, routes = routes,
    get = function(sha: string): Pictures.Picture? return pictures[sha] end,
  }
end

return Pictures
