--- The short list of models the agent page's model picker shows first. Edit ROWS to change it: one row
--- per model, in the order shown.
---
--- `id` is what the `model` command takes. The Claude rows use the short names (opus, sonnet, haiku) that
--- cosmic.agent maps to the current Claude ids. The other rows are OpenRouter ids (a maker and a name, as
--- `openai/gpt-6-sol`) and need OPENROUTER_API_KEY. Check an id against https://openrouter.ai/api/v1/models; the picker also
--- flags an id that the live list does not have.
--- @public

local record Models
  record Row
    --- Who makes it.
    vendor: string
    --- "small", "mid" or "large".
    tier: string
    --- The name people use: the picker, the header and the composer say "Luna", not "gpt-6-luna".
    name: string
    --- What the `model` command takes.
    id: string
    --- True where OpenRouter routes it, so that it needs OPENROUTER_API_KEY.
    routed: boolean
  end

  --- The rows the picker shows first, in order.
  ROWS: {Models.Row}
  --- The model a new session gets where none is named and an OpenRouter key is set (else cosmic.agent's default).
  DEFAULT: string
  name_of: function(id: string): string?
  label: function(row: Models.Row): string
end

Models.ROWS = {
  { vendor = "Anthropic", tier = "small", name = "Haiku", id = "haiku", routed = false },
  { vendor = "Anthropic", tier = "mid", name = "Sonnet", id = "sonnet", routed = false },
  { vendor = "Anthropic", tier = "large", name = "Opus", id = "opus", routed = false },
  { vendor = "OpenAI", tier = "small", name = "Luna", id = "openai/gpt-6-luna", routed = true },
  { vendor = "OpenAI", tier = "large", name = "Sol", id = "openai/gpt-6-sol", routed = true },
  { vendor = "Google", tier = "mid", name = "Neon", id = "google/gemini-4-neon", routed = true },
}

Models.DEFAULT = "openai/gpt-6-sol"

--- The friendly name of a curated OpenRouter id ("openai/gpt-6-luna" is "Luna"); nil for any other id.
function Models.name_of(id: string): string?
  for _, row in ipairs(Models.ROWS) do
    if row.routed and row.id == id then return row.name end
  end
  return nil
end

--- The label of a row: "Vendor tier".
function Models.label(row: Models.Row): string
  return row.vendor .. " " .. row.tier
end

return Models
