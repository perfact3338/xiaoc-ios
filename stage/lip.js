/* lip.js: words + their sound -> when the mouth takes which shape. No server, no model: the reading of every character
   gives the shapes, and the sound (loudness, changes, brightness) tells where each character starts. */
(function (root) {
const PY = root.pinyinPro || (typeof require === 'function' ? require('./pinyin.js') : null);
const DIG = '零一二三四五六七八九';
function readNum(s) {                                                    // 12345 -> 一萬二千三百四十五; long ones digit by digit
  if (s.length > 8 || (s.length > 1 && s[0] === '0')) return [...s].map(c => DIG[+c]).join('');
  const four = n => { let o = '', z = false; [1000, 100, 10, 1].forEach((u, i) => { const d = Math.floor(n / u) % 10; if (d) { if (z && o) o += '零'; o += (d === 1 && u === 10 && !o ? '' : DIG[d]) + ['千', '百', '十', ''][i]; z = false; } else z = true; }); return o; };
  const n = +s; if (!n) return '零'; const hi = Math.floor(n / 10000), lo = n % 10000;
  return (hi ? four(hi) + '萬' + (lo && lo < 1000 ? '零' : '') : '') + (lo ? four(lo) : '');
}
const T = {a:'A',o:'o',e:'e',i:'i',u:'u',v:'u',ai:'A i',ei:'e i',ao:'A o',ou:'o u',an:'A r',en:'e r',ang:'A a',eng:'e r',ong:'o u',er:'e r',ia:'i A',ie:'i e',iao:'i A o',iu:'i o u',ian:'i a r',in:'i',iang:'i A a',ing:'i r',iong:'u o',iou:'i o u',ua:'u A',uo:'u o',uai:'u A i',ui:'u e i',uei:'u e i',uan:'u A r',un:'u e r',uen:'u e r',uang:'u A a',ueng:'u e',ve:'u e',van:'u a r',vn:'u i',io:'i o'};
function shapes(py) {
  let [, i, f] = py.match(/^(zh|ch|sh|[bpmfdtnlgkhjqxzcsryw]?)(.*)$/);
  if (i === 'y') f = f[0] === 'u' ? 'v' + f.slice(1) : f[0] === 'i' ? f : 'i' + f;
  if (i === 'w') f = f[0] === 'u' ? f : 'u' + f;
  if (i && 'jqx'.includes(i) && f[0] === 'u') f = 'v' + f.slice(1);
  const o = [];
  if ('bpm'.includes(i) && i) o.push([0, 'x']); else if (i === 'f') o.push([0, 'm']);
  else if (['zh', 'ch', 'sh', 'r'].includes(i)) o.push([0, 's']); else if (i && 'jqxzcs'.includes(i)) o.push([0, 'i']);
  else if (i && 'dtnlgkh'.includes(i)) o.push([0, 'r']);
  const t = o.length ? .22 : 0;
  if (f === 'i' && ['zh', 'ch', 'sh', 'r', 'z', 'c', 's'].includes(i)) { o.push([t, 's']); return o; }
  const k = (T[f] || 'e').split(' '), sp = k.length === 1 ? [0] : k.length === 2 ? ('AeoO'.includes(k[0]) ? [0, .62] : [0, .3]) : [0, .26, .72];
  k.forEach((s, j) => o.push([t + (1 - t) * sp[j], s])); return o;
}
const FIX = {欸:'ei',耶:'ye',喔:'o',哦:'o',了:'le',都:'dou',唷:'yo',啦:'la',嗯:'en',呢:'ne',嘛:'ma',誒:'ei',呃:'e',噢:'o',哇:'wa',囉:'luo'};
/* text -> [{py, pause}] : pause = how strongly the text asks for a stop after this one */
function syllables(text) {
  text = text.replace(/\d+/g, readNum);
  const out = [], han = /[\u3400-\u9fff]/, ps = PY.pinyin(text, { toneType: 'none', type: 'array', v: true }), chars = [...text];
  let w = '';
  const flush = () => { if (!w) return; const g = /^[A-Z]{1,5}$/.test(w) ? [...w].map(() => 'ei') : (w.toLowerCase().match(/[aeiouy]+/g) || ['e']).map(q => ({ a: 'a', e: 'e', i: 'i', o: 'o', u: 'u', y: 'i' })[q[0]]); g.forEach(p => out.push({ py: p, pause: 0 })); w = ''; };
  chars.forEach((c, n) => {
    if (/[A-Za-z]/.test(c)) { w += c; return; } flush();
    if (han.test(c)) out.push({ c, py: FIX[c] || String(ps[n] || 'e').replace(/ü/g, 'v').replace(/[^a-z]/g, '') || 'e', pause: 0 });
    else if (out.length && /[，、,…～~；;：:—]/.test(c)) out[out.length - 1].pause = Math.max(out[out.length - 1].pause, 1);
    else if (out.length && /[。！？!?.\n]/.test(c)) out[out.length - 1].pause = 2;
  });
  flush(); return out;
}
/* ---- sound features, 50 per second ---- */
const N = 512, cosT = new Float32Array(N), sinT = new Float32Array(N), win = new Float32Array(400);
for (let i = 0; i < N; i++) { cosT[i] = Math.cos(2 * Math.PI * i / N); sinT[i] = Math.sin(2 * Math.PI * i / N); } for (let i = 0; i < 400; i++) win[i] = .5 - .5 * Math.cos(2 * Math.PI * i / 399);
function mag(x, at) {
  const re = new Float32Array(N), im = new Float32Array(N); for (let i = 0; i < 400; i++) re[i] = (x[at + i] || 0) * win[i];
  for (let i = 1, j = 0; i < N; i++) { let b = N >> 1; for (; j & b; b >>= 1) j ^= b; j ^= b; if (i < j) { const t = re[i]; re[i] = re[j]; re[j] = t; } }
  for (let l = 2; l <= N; l <<= 1) for (let i = 0; i < N; i += l) for (let j = 0, k = 0; j < l / 2; j++, k += N / l) { const a = i + j, b = a + l / 2, c = cosT[k], s = -sinT[k], r = re[b] * c - im[b] * s, q = re[b] * s + im[b] * c; re[b] = re[a] - r; im[b] = im[a] - q; re[a] += r; im[a] += q; }
  return k => Math.hypot(re[k], im[k]);
}
const ED = [2, 8, 14, 22, 32, 46, 64, 90, 160];
class Sound {                                                            // grows while the audio arrives
  constructor() { this.x = new Float32Array(16000 * 8); this.n = 0; this.rms = []; this.B = []; }
  push(f) { while (this.n + f.length > this.x.length) { const y = new Float32Array(this.x.length * 2); y.set(this.x); this.x = y; } this.x.set(f, this.n); this.n += f.length; while ((this.rms.length) * 320 + 200 <= this.n) this.frame(this.rms.length); }
  frame(i) { const a = i * 320 - 200, x = this.x; let e = 0; for (let k = 0; k < 400; k++) { const v = x[a + k] || 0; e += v * v; } this.rms.push(Math.sqrt(e / 400)); const m = mag(x, Math.max(0, a)), b = []; for (let q = 0; q < 8; q++) { let s = 0; for (let k = ED[q]; k < ED[q + 1]; k++) s += m(k); b.push(Math.log(1e-4 + s / (ED[q + 1] - ED[q]))); } this.B.push(b); }
}
const pct = (a, p) => { const s = [...a].sort((x, y) => x - y); return s[Math.min(s.length - 1, Math.floor(s.length * p))] || 1e-6; };
const OPEN = { A: 1, a: .7, e: .3, o: .15, i: -.8, u: -.8, s: -.5, r: 0, m: 0, x: 0 }, BRI = { i: 1, e: .3, A: 0, a: .1, o: -.8, u: -1, s: .4, r: 0, m: 0, x: 0 };
function align(syl, snd, done, rate) {
  const L = snd.rms.length, K = syl.length; if (!K || L < 4) return null;
  const pk = Math.max(pct(snd.rms, .96), .004), v = snd.rms.map(q => Math.min(1.2, q / pk)), fl = snd.B.map((b, i) => { const p = snd.B[Math.max(0, i - 1)], n = snd.B[Math.min(L - 1, i + 1)]; let s = 0; for (let k = 0; k < 8; k++) s += Math.abs(n[k] - p[k]); return s; });
  const fm = pct(fl, .97), vo = v.map((q, i) => q > .25 ? i : -1).filter(i => i >= 0), z = a => { const q = vo.map(i => a[i]), m = q.reduce((x, y) => x + y, 0) / (q.length || 1), s = Math.sqrt(q.reduce((x, y) => x + (y - m) ** 2, 0) / (q.length || 1)) || 1; return a.map(x => Math.max(-2, Math.min(2, (x - m) / s))); };
  const op = z(snd.B.map(b => b[2] * .5 + b[3] * .7 - b[0] * .9 - b[1] * .3)), br = z(snd.B.map(b => (b[5] + b[6]) * .6 - (b[2] + b[3]) * .5));
  let a0 = v.findIndex(q => q > .09), a1 = L - 1; while (a1 > a0 && v[a1] <= .07) a1--; if (a0 < 0) return null; a1++;
  const silent = v.map(q => q < .075 ? 1 : 0); let sil = 0, run = 0; for (let i = a0; i < a1; i++) { run = silent[i] ? run + 1 : 0; if (run === 5) sil += 5; else if (run > 5) sil++; }
  // speed: measured once all the sound is here, assumed before that
  let mu = done ? (a1 - a0 - sil) / K : (rate || 10.5); mu = Math.max(6, Math.min(20, mu));
  const cs = [0], cl = [0], co = [0], cb = [0]; for (let i = 0; i < L; i++) { cs.push(cs[i] + silent[i]); cl.push(cl[i] + (v[i] > .12 ? 1 : 0)); co.push(co[i] + op[i] * Math.min(1, v[i] * 1.5)); cb.push(cb[i] + br[i] * Math.min(1, v[i] * 1.5)); }
  const sh = syl.map(s => shapes(s.py)), W = a1 - a0, INF = 1e9, D = Math.ceil(mu * 2.7), H = Array.from({ length: K + 1 }, () => new Float64Array(W + 1).fill(INF)), Pp = Array.from({ length: K + 1 }, () => new Int32Array(W + 1)), Pq = Array.from({ length: K + 1 }, () => new Int16Array(W + 1));
  const edge = i => -(fl[i] / fm) * 1.1 + v[i] * 1.0;
  H[0][0] = 0;
  for (let k = 0; k < K; k++) {
    const last = k === K - 1, pre = syl[k].pause, m = mu * (pre || last ? 1.18 : 1), S = sh[k];
    for (let s = 0; s < W; s++) { const h = H[k][s]; if (h >= INF) continue; const A = a0 + s;
      for (let d = 3; d <= D && s + d <= W; d++) {
        const E = A + d, r = (d - m) / (m * .33); let c = r * r * (r > 0 ? .55 : .9) + (cs[E] - cs[Math.min(E, A + 2)]) * .7;
        for (let j = 0; j < S.length; j++) { const p = A + Math.round(S[j][0] * d), q = Math.max(p + 1, A + Math.round((j + 1 < S.length ? S[j + 1][0] : 1) * d)), t = S[j][1], n = q - p; if (OPEN[t]) c -= (co[Math.min(q, L)] - co[p]) / n * OPEN[t] * .55 * (n / d) * 1.6; if (BRI[t]) c -= (cb[Math.min(q, L)] - cb[p]) / n * BRI[t] * .4 * (n / d) * 1.6; }
        const e0 = s + d, put = (e, x, g) => { if (e > W) return; const y = h + x + (e < W ? edge(a0 + e) : 0); if (y < H[k + 1][e]) { H[k + 1][e] = y; Pp[k + 1][e] = s; Pq[k + 1][e] = g; } };
        put(e0, c + (pre === 2 && !last ? 2.2 : pre && !last ? .9 : 0), 0);
        if (!last && (silent[Math.min(L - 1, E)] || silent[Math.min(L - 1, E + 1)])) { let e = E; while (e < a1 && v[e] < .1) e++; const g = e - E; if (g >= 3) put(e - a0, c + (pre ? 0 : 1.6), g); }
      } }
  }
  let k = K, e = W;
  if (!done || H[K][W] >= INF) {                                         // the rest hasn't arrived: take the best place for as many characters as fit
    let best = INF; const cap = done ? 0 : Math.max(0, Math.round(W / mu) - 4); k = 0; for (let q = Math.max(1, cap); q <= K; q++) for (let s = Math.max(1, W - Math.ceil(mu * 1.2)); s <= W; s++) { const y = H[q][s] / q; if (H[q][s] < INF && y + Math.abs(W - s) * .02 < best) { best = y + Math.abs(W - s) * .02; k = q; e = s; } }
    if (!k) return null;
  }
  const seg = new Array(K); let kk = k, ee = e; while (kk > 0) { const s = Pp[kk][ee], g = Pq[kk][ee]; seg[kk - 1] = [a0 + s, a0 + ee - g, g]; ee = s; kk--; }
  for (let q = k, t = a0 + e; q < K; q++) { seg[q] = [t, t + mu, 0]; t += mu * (syl[q].pause ? 1.7 : 1); }
  const F = [[0, 'x']]; seg.forEach(([s, t, g], n) => { sh[n].forEach(([f, c]) => F.push([Math.max(0, (s + f * (t - s) - (c === 'x' && n ? 2.5 : 0)) / 50), c])); if (g >= 3 || n === K - 1) F.push([t / 50, 'x']); });
  F.sort((a, b) => a[0] - b[0]);
  const env = v.map((_, i) => { let s = 0, n = 0; for (let q = Math.max(0, i - 1); q <= Math.min(L - 1, i + 1); q++) { s += v[q]; n++; } return Math.min(1, s / n); });
  return { k: F, v: env, seg, mu, d: snd.n / 16000 };
}
/* how wide the mouth opens: loudness against its own surroundings */
const puffs = v => v.map((x, i) => { let lo = 9, hi = 0; for (let q = Math.max(0, i - 9); q < Math.min(v.length, i + 10); q++) { lo = Math.min(lo, v[q]); hi = Math.max(hi, v[q]); } return Math.max(0, Math.min(1, (.34 + .76 * Math.pow((x - lo) / (hi - lo + .06), .8)) * Math.min(1, x * 2.4 + .05))); });
const api = { shapes, syllables, Sound, align, puffs }; if (typeof module === 'object' && module.exports) module.exports = api; root.Lip = api;
})(typeof window === 'object' ? window : globalThis);
