--- The short list of models the agent page's model picker shows first. Edit ROWS to change it: one row
--- per model, in the order shown.
---
--- `id` is what the `model` command takes. The Claude rows use the short names (opus, sonnet, haiku) that
--- cosmic.agent maps to the current Claude ids. The other rows are OpenRouter ids (`vendor/name`) and
--- need OPENROUTER_API_KEY. Check an id against https://openrouter.ai/api/v1/models; the picker also
--- flags an id that the live list does not have.

local record Models
  record Row
    --- Who makes it.
    vendor: string
    --- "small", "mid" or "large".
    tier: string
    --- What the `model` command takes.
    id: string
    --- True where OpenRouter routes it, so that it needs OPENROUTER_API_KEY.
    routed: boolean
  end

  ROWS: {Models.Row}
  --- The label of a row: "Vendor tier".
  label: function(row: Models.Row): string
end

Models.ROWS = {
  { vendor = "Anthropic", tier = "small", id = "haiku", routed = false },
  { vendor = "Anthropic", tier = "mid", id = "sonnet", routed = false },
  { vendor = "Anthropic", tier = "large", id = "opus", routed = false },
  { vendor = "DeepSeek", tier = "small", id = "deepseek/deepseek-chat-v3.1", routed = true },
  { vendor = "DeepSeek", tier = "mid", id = "deepseek/deepseek-v3.2", routed = true },
  { vendor = "DeepSeek", tier = "large", id = "deepseek/deepseek-r1-0528", routed = true },
  { vendor = "Google", tier = "small", id = "google/gemini-2.5-flash-lite", routed = true },
  { vendor = "Google", tier = "mid", id = "google/gemini-3-flash-preview", routed = true },
  { vendor = "Google", tier = "large", id = "google/gemini-3-pro-preview", routed = true },
  { vendor = "Z.ai", tier = "small", id = "z-ai/glm-4.5-air", routed = true },
  { vendor = "Z.ai", tier = "mid", id = "z-ai/glm-4.6", routed = true },
  { vendor = "Z.ai", tier = "large", id = "z-ai/glm-4.7", routed = true },
}

function Models.label(row: Models.Row): string
  return row.vendor .. " " .. row.tier
end

return Models
