// The quick panel: the same search over whatever app is in front. Enter opens, Ctrl + Enter shows the file in its folder, Escape goes.
"use strict";
let state = { folders: [], collections: [] }, at = { to: "panel" }, rows = [], now = 0, turn = 0, soon;
const box = $("#ask input"), rest = $("#rest"), standing = $("#standing"), again = () => { }, side = () => { }, fresh = () => { }, beside = () => { };
const go = to => core.host("goto", null, { to }), close = () => core.host("hide").catch(() => { }); $("#ask").prepend(icon("search", 20));
const SCREENS = [["Overview", "overview", "layout-grid"], ["Library", "library", "folder"], ["Collections", "shelf", "layers"], ["People", "people", "users"], ["Graph", "graph", "waypoints"], ["Canvas", "canvas", "workflow"], ["Radar", "radar", "calendar-clock"], ["Organise", "organise", "folder-cog"], ["History", "history", "history"], ["Settings", "settings", "settings"]];
const marks = (t, q) => { const w = q.split(/\s+/).filter(x => x.length > 1).map(x => x.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")); return w.length ? t.split(new RegExp(`(${w.join("|")})`, "gi")).map((x, i) => i % 2 ? h("mark", 0, x) : x) : t; };
const line = (r, i) => h(`button.file${i === now ? ".on" : ""}`, { tabIndex: -1, onclick: () => { now = i; act(); }, onpointerenter: () => { if (now !== i) { now = i; draw(); } } }, r.face(), h(".tx", 0, h("b", 0, r.name), r.small && h("small", 0, r.small)), h(".far", 0, i < 9 && `Ctrl ${i + 1}`));
const asFile = f => ({ f, name: f.name, small: f.passage || f.in, face: () => fileIcon(f, 28), act: () => { core.host("open", f.file).catch(() => { }); core.ask("picked", { text: box.value.trim(), file: f.file }).catch(() => { }); close(); }, show: () => { core.host("show", f.file).catch(() => { }); close(); } });
const asBook = c => ({ c, name: c.name, small: many(c.files, "file"), face: () => tiny(c.cloth), act: () => go({ to: "book", id: c.id }) });
const act = shown => { const r = rows[now]; r && (shown && r.show ? r.show() : r.act()); };
function draw() {
  const q = box.value.trim(), r = rows[now], list = h(".list", 0, !q && h("h3", 0, "Recent"), rows.slice(0, 6).map(line), q && !/^[>@?]/.test(q) && rows.length > 0 && link(`All ${rows.length} results`, () => go({ to: "search", text: q })), q && !rows.length && h("p", { style: "padding:12px;color:var(--soft)" }, "Nothing says that."));
  if (!q) return rest.replaceChildren(list, h(".quiet-side", 0, waiting, h("", { style: "margin-top:auto;display:flex" }, link("Open Sheaf", () => go({ to: "overview" })), h("span", { style: "margin-left:auto" }, tool("settings", "Settings", () => go({ to: "settings" })))))); if (!r) return rest.replaceChildren(list, h(".show"));
  if (r.c) return rest.replaceChildren(list, h(".show", { style: "align-items:center;justify-content:center" }, book(r.c, { w: 150, stamped: true }), h("small", 0, "Press Enter to open it"))); if (!r.f) return rest.replaceChildren(list, h(".show", { style: "align-items:center;justify-content:center" }, h("h2", 0, r.name), h("small", 0, r.small || "Press Enter to go there")));
  const sheet = h(".paper-sheet", 0, r.f.passage ? marks(r.f.passage, q) : ""), where = h("span"), mine = ++turn;
  if (isPicture(r.name)) seen(r.f, 700).then(p => mine === turn && p && sheet.replaceChildren(h("img", { src: p.src, alt: "" }))); else core.ask("file", { file: r.f.file }).then(x => { if (mine !== turn) return; const t = x.text || "", i = t.toLowerCase().indexOf(q.toLowerCase().split(/\s+/)[0]); sheet.replaceChildren(...[marks(t.slice(Math.max(0, i - 160)), q)].flat()); const c = state.collections.find(c => c.name === x.collection); if (c) where.append(h("button.named", { onclick: () => go({ to: "book", id: c.id }) }, tiny(c.cloth), h("span", 0, c.name))); }).catch(() => { });
  rest.replaceChildren(list, h(".show", 0, sheet, h("footer", 0, where, btn("Explorer", () => r.show(), true), btn("Open", () => r.act()))));
}
let waiting = "";
const seek = trying(async () => {
  const q = box.value.trim(), mine = ++turn; now = 0; standing.hidden = !!q; const t = q.slice(1).trim().toLowerCase();
  if (!q) { const o = await core.ask("overview"), { dates } = await core.ask("dates"); if (mine !== turn) return; rows = o.newest.map(asFile); const d = dates.find(d => d.days >= 0 && d.days <= 120); waiting = d ? h("button", { style: "display:flex;gap:12px;align-items:center", onclick: () => go({ to: "radar" }) }, leaf(d.at), h("", 0, h("b", { style: "display:block" }, d.title), h("small", 0, d.days ? `in ${many(d.days, "day")}` : "today"))) : h("p", { style: "color:var(--soft)" }, "Nothing is waiting for you."); }
  else if (q[0] === ">") rows = SCREENS.filter(s => s[0].toLowerCase().includes(t)).map(s => ({ name: s[0], face: () => icon(s[2], 20), act: () => go({ to: s[1] }) }));
  else if (q[0] === "@") rows = state.collections.filter(c => c.name.toLowerCase().includes(t)).map(asBook);
  else if (q[0] === "?") rows = [["rent agreement from last month", "Words, dates, kinds and sizes, as you would say them"], ["“exact words”", "Only files with just these words"], ["photos over 5 MB", "Any kind of file, by size or date"], ["@", "Opens a collection"], [">", "Jumps to a screen"]].map(([a, b]) => ({ name: a, small: b, face: () => icon("search", 20), act: () => { box.value = a; seek(); } }));
  else { const { files } = await core.ask("search", { text: q }); if (mine !== turn) return; rows = [...state.collections.filter(c => q.length > 2 && c.name.toLowerCase().includes(q.toLowerCase())).slice(0, 1).map(asBook), ...files.map(asFile)]; }
  draw();
});
box.oninput = () => { clearTimeout(soon); soon = setTimeout(seek, 70); };
$("#ask").onsubmit = e => { e.preventDefault(); act(); };
addEventListener("keydown", e => { if (e.key === "Escape") { if (box.value) { box.value = ""; seek(); } else close(); } else if (e.key === "ArrowDown" || e.key === "ArrowUp") { e.preventDefault(); now = Math.max(0, Math.min(Math.min(rows.length, 6) - 1, now + (e.key === "ArrowDown" ? 1 : -1))); draw(); } else if (e.ctrlKey && e.key === "Enter") { e.preventDefault(); act(true); } else if (e.ctrlKey && /^[1-9]$/.test(e.key)) { e.preventDefault(); if (rows[e.key - 1]) { now = e.key - 1; act(); } } });
const opened = trying(async () => { state = await core.ask("state"); document.documentElement.classList.toggle("light", kept.get("look", "") === "light"); standing.replaceChildren(...[...state.collections].slice(0, 6).map(c => book(c, { w: 88, open: () => go({ to: "book", id: c.id }) }))); box.value = ""; box.focus(); seek(); });
core.told?.("opened", opened); opened();
