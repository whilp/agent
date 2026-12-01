// A fake Anthropic Messages API: a prompt with SELF-EDIT gets one `run` tool call (the snippet in $SNIPPET);
// anything else gets a short text answer.
import http from 'http';
import fs from 'fs';
const port = Number(process.argv[2] || 9999);
const log = (...a) => console.log(new Date().toISOString(), ...a);
http.createServer((req, res) => {
  let body = '';
  req.on('data', (c) => body += c);
  req.on('end', () => {
    let j = {}; try { j = JSON.parse(body); } catch {}
    const msgs = j.messages || [];
    const last = msgs[msgs.length - 1] || {};
    const parts = Array.isArray(last.content) ? last.content : [{ type: 'text', text: String(last.content || '') }];
    const hasResult = parts.some((p) => p.type === 'tool_result');
    const text = parts.filter((p) => p.type === 'text').map((p) => p.text).join(' ');
    const wantsTool = !hasResult && /SELF-EDIT/.test(text);
    log(req.method, req.url, 'stream', !!j.stream, 'msgs', msgs.length, wantsTool ? 'TOOL' : hasResult ? 'after-tool' : 'text');
    const usage = { input_tokens: 10, output_tokens: 5, cache_read_input_tokens: 0, cache_creation_input_tokens: 0 };
    const msg = { id: 'msg_fake', type: 'message', role: 'assistant', model: j.model || 'claude-sonnet-4-5', content: [], stop_reason: null, usage };
    let blocks;
    if (wantsTool) {
      const code = fs.readFileSync(process.env.SNIPPET, 'utf8');
      blocks = [{ type: 'tool_use', id: 'toolu_' + Date.now(), name: 'run', input: { code } }];
    } else {
      blocks = [{ type: 'text', text: hasResult ? 'Done: asked for the restart.' : 'ok' }];
    }
    const stop = wantsTool ? 'tool_use' : 'end_turn';
    if (!j.stream) {
      res.writeHead(200, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ ...msg, content: blocks, stop_reason: stop }));
      return;
    }
    res.writeHead(200, { 'content-type': 'text/event-stream' });
    const ev = (type, data) => res.write(`event: ${type}\ndata: ${JSON.stringify({ type, ...data })}\n\n`);
    ev('message_start', { message: msg });
    blocks.forEach((b, i) => {
      if (b.type === 'text') {
        ev('content_block_start', { index: i, content_block: { type: 'text', text: '' } });
        ev('content_block_delta', { index: i, delta: { type: 'text_delta', text: b.text } });
      } else {
        ev('content_block_start', { index: i, content_block: { type: 'tool_use', id: b.id, name: b.name, input: {} } });
        ev('content_block_delta', { index: i, delta: { type: 'input_json_delta', partial_json: JSON.stringify(b.input) } });
      }
      ev('content_block_stop', { index: i });
    });
    ev('message_delta', { delta: { stop_reason: stop, stop_sequence: null }, usage: { output_tokens: 5 } });
    ev('message_stop', {});
    res.end();
  });
}).listen(port, '127.0.0.1', () => log('fake anthropic on', port));
