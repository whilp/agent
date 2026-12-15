// The microphone's samples as 16-bit integers, in blocks, for live.js to send: the AudioContext runs at 16 kHz,
// so the browser resamples.
class Mic extends AudioWorkletProcessor {
  process(inputs) {
    const ch = inputs[0] && inputs[0][0];
    if (ch) {
      const out = new Int16Array(ch.length);
      let peak = 0;
      for (let i = 0; i < ch.length; i++) {
        const v = Math.max(-1, Math.min(1, ch[i]));
        out[i] = v < 0 ? v * 0x8000 : v * 0x7fff;
        peak = Math.max(peak, Math.abs(v));
      }
      this.port.postMessage({ samples: out.buffer, peak }, [out.buffer]);
    }
    return true;
  }
}
registerProcessor("mic", Mic);
