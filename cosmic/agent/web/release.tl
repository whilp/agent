--- A server's releases: a tool kept by its digest under the releases directory, with `live` and `previous` links
--- the supervisor starts from, and the request to restart onto it.

local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Fs = require("cosmic.fs")

local record Release
end

--- Keeps `tool` as a release under `dir` (serve --releases) and points `live` at it, `previous` at what `live` was:
--- the release's name (its digest's first 12 digits), or nil and why. The tool must answer `--version`.
function Release.install(dir: string?, tool: string): string?, string
  if dir == nil then
    return nil, "this server keeps no releases (serve --releases): it restarts on the tool it runs"
  end
  local ran, ran_why = Child.run({ tool, "--version" }, { timeout_ns = Clock.seconds(30), stdout = "capture" })
  if ran == nil then return nil, tool .. " did not run: " .. tostring(ran_why) end
  local said = ran.stdout or ""
  local digest = said:match("^cosmic%s+(%x+)")
  if ran.code ~= 0 or digest == nil then
    return nil, tool .. " --version said no digest (code " .. tostring(ran.code) .. "): " .. said:sub(1, 200)
  end
  local id = digest:sub(1, 12)
  local home = dir .. "/" .. id
  local dir_made, dir_why = Fs.mkdirs(home, tonumber("700", 8))
  if dir_made == nil then return nil, tostring(dir_why) end
  -- A release of this digest is the same tool, and may be the one running now, which a write over it would
  -- refuse (text file busy): it is kept as it is. A new one is written beside it and renamed in, so `live` never
  -- names half a file.
  local there, _ = Fs.status(home .. "/cosmic")
  if there == nil or not there.exists then
    local body, read_why = Fs.read(tool)
    if body == nil then return nil, tostring(read_why) end
    local wrote, write_why = Fs.write(home .. "/cosmic.new", body, tonumber("700", 8))
    if wrote == nil then return nil, tostring(write_why) end
    local moved, move_why = Fs.rename(home .. "/cosmic.new", home .. "/cosmic")
    if moved == nil then return nil, tostring(move_why) end
  end
  -- Each link changes by a rename, so the supervisor never reads one half made.
  local function point(name: string, target: string): boolean, string
    local staged = dir .. "/" .. name .. ".new"
    local _, _ = Fs.remove(staged)
    local linked, link_why = Fs.symlink(target, staged)
    if linked == nil then return false, tostring(link_why) end
    local moved, move_why = Fs.rename(staged, dir .. "/" .. name)
    if moved == nil then return false, tostring(move_why) end
    return true, ""
  end
  local was, _ = Fs.readlink(dir .. "/live")
  if was ~= nil and was ~= home .. "/cosmic" then
    local ok, why = point("previous", was)
    if not ok then return nil, "the previous link: " .. why end
  end
  local ok, why = point("live", home .. "/cosmic")
  if not ok then return nil, "the live link: " .. why end
  return id, ""
end
--- Leaves the restart request at `path` (serve --restart-file) for the watcher, which ends the turns, then the
--- server, on `tool` where given (kept under `dir` first, [`Release.install`]): a note of what it did, or nil and why.
function Release.request(path: string?, dir: string?, tool?: string): string?, string
  if path == nil then
    return nil, "this server was started without --restart-file: nothing would start it again"
  end
  local note = "the server restarts once the turns end"
  if tool ~= nil and tool ~= "" then
    local id, why = Release.install(dir, tool)
    if id == nil then return nil, why end
    note = "release " .. id .. " is live; " .. note
  end
  local ok, why = Fs.write(path, "")
  if not ok then return nil, "the restart file: " .. tostring(why) end
  return note, ""
end

return Release
