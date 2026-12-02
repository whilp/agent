--- Decides, for each interpolation of an `html` template, where its
--- value lands (text, a quoted attribute value, a quoted URL), by walking
--- the tree in the order the output is written and feeding the literal
--- text it passes to [`markup`]'s tokenizer. Private to
--- [`cosmic.template`].
---
--- A slot's place must not depend on which branch ran. The arms of an
--- `if` or `with` (counting the arm that is missing when there is no
--- `else`) must leave the markup in the same place, or at boundaries
--- between one tag's attributes, settled by the text after (see markup);
--- the body of a `range` must leave it where it found it (walked a second
--- time, from the join of the two, as the loop runs again), and a range's
--- `else`, which runs in place of the first time round, where the body
--- does. The next slot, or the next time round the loop, is judged from
--- there:
--- `{{if .a}}<b class="{{else}}<i class="{{end}}` is refused at the `{{if}}`
--- rather than guessed at.

local Failure = require("cosmic.failure")
local dialect = require("cosmic.template.dialect")
local markup = require("cosmic.template.markup")
local types = require("cosmic.template.types")

--- `name:line:col: reason`.
local function refuse(name: string, line: integer, col: integer, reason: string): Failure
  return Failure.at(reason, line, col, name)
end

--- The place a walk last gave each interpolation it reached.
local type Marks = mut {types.Node: types.Slot}

--- What a walk of a block from one place found: the place after it, or the
--- refusal, and the place it last gave each interpolation inside it.
local record Outcome
  after?: markup.Place
  why: Failure?
  marks: Marks
end

--- What the walks of one template share: its name, and each block's
--- How two places that `same` found different differ, for a message.
local function difference(a: markup.Place, b: markup.Place): string
--- The place after the `range` `node`, which begins at `from`.
local function range_after(w: Walk, node: types.Node, from: markup.Place, marks: Marks): (markup.Place) | (nil, Failure) -- checked: not_assigned
  local loop: markup.Place = walked
  local function differs(place: markup.Place): Failure
--- The place after the `if` or `with` `node`, whose arms start at `from`.
local function arms_after(w: Walk, node: types.Node, from: markup.Place, marks: Marks): (markup.Place) | (nil, Failure)
--- its interpolations, as taking it again would.
local function block(w: Walk, node: types.Node, from: markup.Place, marks: Marks): (markup.Place) | (nil, Failure)
