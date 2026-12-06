--- The keys that edit a chat's line, as a shell's line editor (readline) has them: one table for the line of
--- `cosmic agent chat` in a terminal ([`cmd.cosmic.agent.line_edit`]) and the line of the herdr mod, which the layout
--- hands it ([`HerdrView.layout`], `line_keys`). A key is spelled as herdr and GPUI spell a chord ("ctrl-f",
--- "alt-backspace"); an edit is readline's name for what it does. Both lines keep one thing cut (kill-line,
--- unix-line-discard, unix-word-rubout, kill-word, backward-kill-word) for yank to put back.
---
---     assert(LineKeys.KEYS["ctrl-k"] == "kill-line" and LineKeys.EDITS["kill-line"])
--- @public

local record LineKeys
  --- What a key does to the line.
  enum Edit
    "forward-char" "backward-char" "beginning-of-line" "end-of-line" "forward-word" "backward-word"
    "delete-char" "backward-delete-char" "kill-line" "unix-line-discard" "unix-word-rubout" "kill-word"
    "backward-kill-word" "yank" "transpose-chars" "previous-history" "next-history"
  end
  --- Each key and the edit it makes.
  KEYS: {string: Edit}
  --- Each edit, true: the names a key may take.
  EDITS: {string: boolean}
end

LineKeys.KEYS = {
  ["ctrl-f"] = "forward-char",
  ["ctrl-b"] = "backward-char",
  ["ctrl-a"] = "beginning-of-line",
  ["ctrl-e"] = "end-of-line",
  ["alt-f"] = "forward-word",
  ["alt-b"] = "backward-word",
  ["ctrl-d"] = "delete-char",
  ["ctrl-h"] = "backward-delete-char",
  ["ctrl-k"] = "kill-line",
  ["ctrl-u"] = "unix-line-discard",
  ["ctrl-w"] = "unix-word-rubout",
  ["alt-d"] = "kill-word",
  ["alt-backspace"] = "backward-kill-word",
  ["ctrl-y"] = "yank",
  ["ctrl-t"] = "transpose-chars",
  ["ctrl-p"] = "previous-history",
  ["ctrl-n"] = "next-history",
}

local edits: mut {string: boolean} = {}
for _, edit in pairs(LineKeys.KEYS) do
  edits[edit] = true
end
LineKeys.EDITS = edits

return LineKeys
