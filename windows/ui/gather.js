// Loose stalks, drawn together into a sheaf as the work goes on, and tied at the end. The Mac app's GatheringSheaf, stalk for stalk.
"use strict";
const gathering = (() => {
  const noise = (i, s) => { const v = Math.sin(i * 127.1 + s * 311.7) * 43758.5453; return v - Math.floor(v); };
  const colors = ["#8FB59F", "#BFD6C6", "#5E9880", "#E4D5A7", "#DDEAE0", "#CDB87A"];
  const make = (n, step) => Array.from({ length: n }, (_, i) => { const k = (i * step) % n / (n - 1) - .5, a = k * 1.28 + (noise(i, 1) - .5) * .05; return { a, ear: 84 + noise(i, 2) * 24 - Math.abs(a) * 18, tail: 50 + noise(i, 3) * 8, x: 18 + noise(i, 5) * 114, y: 20 + (i + .5) / n * 196, turn: (noise(i, 7) - .5) * 5.6, ph: noise(i, 8) * 6.28, side: k * 13, c: colors[Math.floor(noise(i, 4) * 6) % 6] }; });
  const many = make(26, 7), few = make(11, 3), still = matchMedia("(prefers-reduced-motion: reduce)").matches;
  function stalk(g, s, small) {
    g.strokeStyle = g.fillStyle = s.c; g.lineCap = "round"; g.lineWidth = small ? 2.6 : 1.1;
    g.beginPath(); g.moveTo(0, s.tail); g.lineTo(0, -s.ear + 30); g.stroke();
    for (let j = 0; j < 6; j++) for (const d of [-1, 1]) { const y = -s.ear + 31 - j * 5, w = (small ? 2.3 : 1.55) - j * .09; g.save(); g.translate(d * .7, y); g.rotate(d * .5); g.beginPath(); g.ellipse(0, -3.4, w, 3.9, 0, 0, 7); g.fill(); g.restore(); }
    g.beginPath(); g.ellipse(0, -s.ear - 1.5, 1.25, 3.9, 0, 0, 7); g.fill();
    if (small) return;
    g.globalAlpha *= .75; g.lineWidth = .45; g.beginPath(); for (let j = -3; j <= 3; j++) { g.moveTo(j * .6, -s.ear + 4); g.lineTo(j * 2.6, -s.ear - 15 + Math.abs(j) * 2); } g.stroke();
  }
  function draw(g, w, h, p, t, small) {
    const all = small ? few : many, n = all.length, cx = 75, cy = 150, r = devicePixelRatio || 1, k = h / 236;
    g.setTransform(r, 0, 0, r, 0, 0); g.clearRect(0, 0, w, h); g.translate(w / 2, 0); g.scale(k, k); g.translate(-75, 0);
    const near = all.map((_, i) => { const u = Math.min(1, Math.max(0, (p * (n + 4) - i) / 5)); return u * u * (3 - 2 * u); });
    const order = all.map((_, i) => i).sort((a, b) => near[a] !== near[b] ? near[a] - near[b] : Math.abs(all[b].a) - Math.abs(all[a].a));
    for (const i of order) { const s = all[i], v = near[i], q = 1 - v; g.save(); g.globalAlpha = .5 + .5 * v; g.translate(s.x + (cx + s.side - s.x) * v + q * 3 * Math.sin(t * .8 + s.ph), s.y + (cy - s.y) * v + q * 3 * Math.cos(t * .6 + s.ph) - Math.sin(v * Math.PI) * 10); g.rotate(s.turn * q + s.a * v + q * .06 * Math.sin(t * .7 + s.ph)); g.scale(.56 + .44 * v, .56 + .44 * v); stalk(g, s, small); g.restore(); }
    const turns = Math.round(Math.max(0, (p - .8) / .2) * 6); g.lineCap = "round";
    for (let j = 0; j < turns; j++) { const y = cy + 1 + j * 2.2, wd = 8.6 + Math.abs(j - 2.5) * .3; for (const [c, lw] of [["#8C7F5E", 2.5], ["#E3D6AE", 1.75]]) { g.strokeStyle = c; g.lineWidth = lw; g.beginPath(); g.moveTo(cx - wd, y); g.quadraticCurveTo(cx, y + 2.4, cx + wd, y); g.stroke(); } }
    if (p >= .995) for (const d of [-1, 1]) { g.strokeStyle = "#D9CBA3"; g.lineWidth = 1.8; g.beginPath(); g.moveTo(cx + d * 2, cy + 10); g.quadraticCurveTo(cx + d * 20, cy + 15, cx + d * 21, cy + 40); g.stroke(); }
  }
  // A canvas that follows `goal()`, from 0 to 1, for as long as it is on the page.
  return (w, h, goal, small = false) => {
    const e = document.createElement("canvas"), g = e.getContext("2d"), r = devicePixelRatio || 1; e.width = w * r; e.height = h * r; e.style.width = w + "px"; e.style.height = h + "px"; e.setAttribute("aria-hidden", "true");
    let shown = 0, last = 0, seen = false;
    const step = now => {
      if (!e.isConnected) { if (seen) return; return requestAnimationFrame(step); }
      seen = true;
      if (now - last > (small ? 80 : 40)) { const dt = Math.min(.25, (now - last) / 1000), to = Math.min(1, Math.max(0, goal() ?? shown)); last = now; shown = still ? to : shown + (to - shown) * (1 - Math.exp(-dt * 1.6)); if (to === 1 && shown > .996) shown = 1; if (!document.hidden) draw(g, w, h, shown, still ? 0 : now / 1000, small); }
      requestAnimationFrame(step);
    };
    requestAnimationFrame(step); return e;
  };
})();
