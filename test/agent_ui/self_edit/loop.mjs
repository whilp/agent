// The self-edit loop as the person sees it (run.sh starts it): a prompt; the session edits, builds and asks to restart on
// the new tool; the OK? line; Enter approves; the server restarts on it; the page shows the change.
import { createRequire } from "module";
const require = createRequire(import.meta.url + "/../" + process.cwd() + "/");
let chromium;
try { ({ chromium } = require("playwright")); } catch { ({ chromium } = createRequire(process.env.NODE_PATH + "/")("playwright")); }
const [url, needle] = process.argv.slice(2);
const b = await chromium.launch();
const p = await b.newPage({ viewport: { width: 1000, height: 800 } });
let T0 = Date.now();
const at = (s) => console.log(`${String(((Date.now() - T0) / 1000).toFixed(2)).padStart(7)} s  ${s}`);
p.on('load', () => at('page load'));
await p.goto(url);
await p.waitForSelector('#link.up', { timeout: 30000 });
await p.exposeFunction('note', (s) => at(s));
await p.evaluate(() => {
  const l = document.getElementById('link');
  new MutationObserver(() => window.note('link ' + l.className)).observe(l, { attributes: true, attributeFilter: ['class'] });
});
await p.click('#text');
T0 = Date.now();
await p.fill('#text', 'SELF-EDIT: make the /restart row say ' + needle + '');
await p.keyboard.press('Enter');
at('prompt sent');
await p.waitForSelector('#ask:not([hidden])', { timeout: 120000 });
at('OK? shows: ' + (await p.textContent('#ask')).replace(/\s+/g, ' ').trim().slice(0, 140));
await p.screenshot({ path: process.env.SHOTS + '/ask.png' });
await p.waitForTimeout(500); // a person reads it
await p.click('#text');
await p.keyboard.press('Enter');
at('approved');
let down = false;
for (const end = Date.now() + 90000; Date.now() < end;) {
  const cls = await p.evaluate(() => document.getElementById('link')?.className).catch(() => null);
  if (cls === 'down') down = true;
  if (down && cls === 'up') break;
  await p.waitForTimeout(50);
}
at('connected again (went down: ' + down + ')');
await p.click('#text');
await p.fill('#text', '');
await p.keyboard.type('/res');
await p.waitForSelector('#slash .item', { timeout: 5000 }).catch(() => {});
await p.waitForTimeout(400);
const rows = await p.textContent('#slash').catch(() => '');
at(`"/res" rows have ${needle}: ${rows.includes(needle)}`);
await p.screenshot({ path: process.env.SHOTS + '/after.png' });
await b.close();
if (!rows.includes(needle)) process.exitCode = 1;
