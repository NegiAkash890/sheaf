// The way to the core. In the app the window's shell passes lines on; while trying it in a browser, windows/try.py does.
"use strict";
const core = (() => {
  const shell = window.__TAURI__, heard = [];
  const key = new URLSearchParams(location.search).get("key") || "";
  let next = location.pathname.endsWith("panel.html") ? 1e9 : 1;          // two windows, one core: their numbers never meet
  const waiting = new Map(), TICKS = { add: "folder", rename: "fix", moveTo: "fix", move: "organise" };          // what ticks one of the first steps
  const take = line => {
    let m; try { m = JSON.parse(line); } catch { return; }
    if (m.id === undefined) {
      if (m.event === "stopped") { waiting.forEach(w => w.no(new Error("Sheaf stopped."))); waiting.clear(); }
      return heard.forEach(f => f(m));
    }
    const w = waiting.get(m.id); waiting.delete(m.id);
    if (w) m.error === undefined ? w.yes(m.ok) : w.no(new Error(m.error));
  };
  // The page can be quicker than the core when the app starts, so the first question is asked again for a moment.
  const ask1 = async (line, n = 0) => { try { return await shell.core.invoke("ask", { line }); } catch (e) { if (n > 30 || !/state|manage/i.test(String(e))) throw e; await new Promise(r => setTimeout(r, 100)); return ask1(line, n + 1); } };
  const send = shell ? line => ask1(line)
    : async line => { const r = await fetch("ask", { method: "POST", headers: { "X-Sheaf-Key": key }, body: line }); if (!r.ok) throw new Error("Sheaf is not answering."); };
  if (shell) shell.event.listen("said", e => take(e.payload));
  else if (key) (async () => {
    const r = (await fetch("said", { headers: { "X-Sheaf-Key": key } })).body.pipeThrough(new TextDecoderStream()).getReader();
    for (let rest = ""; ;) { const { value, done } = await r.read(); if (done) return; const l = (rest + value).split("\n"); rest = l.pop(); l.filter(Boolean).forEach(take); }
  })();
  return {
    ask: (what, more = {}) => new Promise((yes, no) => { const id = next++; waiting.set(id, { yes: r => { yes(r); const s = TICKS[what]; if (s && typeof stepDone === "function") stepDone(s); }, no }); send(JSON.stringify({ ...more, id, do: what })).catch(e => { waiting.delete(id); no(e); }); }),
    // What only the computer itself can do: choose a folder, open a file, show it in its folder. Files go by number here too.
    host: (what, file, more) => shell ? shell.core.invoke("host", { what, file: file ?? null, more: more ?? null })
      : fetch("host", { method: "POST", headers: { "X-Sheaf-Key": key }, body: JSON.stringify({ what, file, ...more }) }).then(r => r.json()),
    // Folders let go over the window. Only the app hears of them.
    dropped: f => shell && ["enter", "leave", "drop"].forEach(n => shell.event.listen(`tauri://drag-${n}`, e => f(n, e.payload?.paths || []))),
    told: (n, f) => shell && shell.event.listen(n, e => f(e.payload)),
    hear: f => heard.push(f),
  };
})();
