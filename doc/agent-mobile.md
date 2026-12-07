# The agent page on an iPhone

[`test/agent_ui/mobile.mjs`] runs after the main playtest (`test/agent_ui/run.sh [shotdir]`). It uses
Chromium with the iPhone SE, 13 and 15 Pro Max screens (and SE and 13 in landscape): touch, pixel
ratio, real touch swipes. Playwright's WebKit does not install in the cloud (its host is blocked).

What it checks: no sideways scroll; tap targets of 44 px or more (palette button, Send, Stop, Latest,
palette rows, folds, settings, kept-session buttons); 16 px text in fields; swipe scroll, the Latest
button, code blocks scrolling inside themselves; the palette by touch; the viewport shrinking (the
keyboard); offline and back with the draft kept; the installable parts of the head and manifest.

iOS behavior it copies, since Chromium does not have it:

- The keyboard: iOS keeps the layout viewport (innerHeight, dvh) and shrinks only `visualViewport`.
  The test gives the page a `visualViewport` that shrinks by itself (`window.__kb(px)`), then checks
  that the line, Send and the "/" rows stay above the keys and the header keeps its height.
- Taps eaten by hover: iOS takes a tap on something whose hover shows more (a `:hover` rule that
  turns an element on) as the hover alone, and sends no click. The test hovers prompts, replies,
  report and group rows, and links, and checks that nothing new shows.

What only a real iPhone shows:

- The real keyboard: iOS pans the page and shrinks only the visual viewport. `fit()` in app.js
  follows `visualViewport`; the test only shrinks the whole viewport.
- Safe-area insets (notch, home indicator): Chromium cannot set `env(safe-area-inset-*)`. The test
  only checks that the CSS uses all four.
- The status bar over the page: it is `black-translucent`, so it is light text; on the light theme
  it is unreadable until iOS reads another style at the next launch.
- Add to Home Screen, the standalone window, the splash (iOS paints `background_color` only; no
  `apple-touch-startup-image` set), momentum and rubber-band scroll, long-press callouts, text
  selection handles, a woken PWA's dead event stream (the page reloads if the stream is not up 3 s
  after it is visible again).

[`test/agent_ui/mobile.mjs`]: ../test/agent_ui/mobile.mjs
