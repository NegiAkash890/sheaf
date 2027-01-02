// The pieces every screen is made of: books, sheets, seals, rows, menus, cards, the look at a file, pulling things about.
"use strict";
const $ = s => document.querySelector(s), page = $("#page");
// Everything a file says is put in as text, never as markup.
const put = (e, a, kids) => {
  for (const [k, v] of Object.entries(a || {})) if (v !== undefined) k === "style" || k.includes("-") || e.namespaceURI !== "http://www.w3.org/1999/xhtml" && !k.startsWith("on") ? e.setAttribute(k, v) : k in e ? e[k] = v : e.setAttribute(k, v);
  e.append(...kids.flat(9).filter(k => k !== undefined && k !== null && k !== false && k !== ""));
  return e;
};
const h = (tag, a, ...kids) => { const [what, id] = tag.split("#"), [t, ...cls] = what.split("."), e = document.createElement(t || "div"); if (id) e.id = id; if (cls.length) e.className = cls.join(" "); return put(e, a, kids); };
const svg = (tag, a, ...kids) => put(document.createElementNS("http://www.w3.org/2000/svg", tag), a, kids);
const count = n => n.toLocaleString("en"), many = (n, one, more = one + "s") => `${count(n)} ${n === 1 ? one : more}`;
const day = t => new Date(t * 1000).toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric" });
const ends = n => { const m = /\.([^.]{1,5})$/.exec(n); return m ? m[1] : ""; }, stem = n => n.replace(/\.[^.]{1,8}$/, "");
const size = b => b >= 1e9 ? `${(b / 1e9).toFixed(1)} GB` : b >= 1e6 ? `${(b / 1e6).toFixed(b < 1e7 ? 1 : 0)} MB` : b >= 1000 ? `${Math.round(b / 1e3)} KB` : `${b} bytes`;
const isPicture = n => /^(png|jpe?g|jfif|gif|webp|bmp|svg|ico|avif|heic|tiff?)$/i.test(ends(n)), isFilm = n => /^(mp4|mov|mkv|avi|webm|wmv|m4v)$/i.test(ends(n));
const kept = { get: (k, d) => { try { return JSON.parse(localStorage.getItem(k)) ?? d; } catch { return d; } }, set: (k, v) => { try { localStorage.setItem(k, JSON.stringify(v)); } catch { } } };

function say(text, does, act) {
  clearTimeout(say.t);
  $("#note").replaceChildren(...[text, does && h("button", { onclick: () => { say(""); act(); } }, does)].filter(Boolean));
  if (text) say.t = setTimeout(() => $("#note").replaceChildren(), does ? 9000 : 5000);
}
const trying = f => async (...a) => { try { return await f(...a); } catch (e) { say(e.message || String(e)); } };
const btn = (t, f, line, small) => h(`button.btn${line ? ".line" : ""}${small ? ".small" : ""}`, { onclick: f, type: "button" }, t);
const link = (t, f) => h("button.link", { onclick: f, type: "button" }, t);
const tool = (n, t, f, rust) => h(rust ? "button.tl.rust" : "button.tl", { title: t, "aria-label": t, onclick: f, type: "button" }, icon(n));
const none = (t, p, act) => h(".none", 0, h("h2", 0, t), h("p", 0, p), act);
// The dark band a screen opens with: its name, a line about it, and its controls.
const head = (title, about, acts = [], low) => h(low ? ".head.low" : ".head", 0, h("", 0, typeof title === "string" ? h("h1", 0, title) : title, about && (typeof about === "string" ? h("p", 0, about) : about)), acts.filter(Boolean).length > 0 && h(".acts.wide", 0, acts));
const inkField = (ask, value, on) => h("label.field-ink", 0, icon("search", 15), h("input", { value, placeholder: ask, "aria-label": ask, spellcheck: false, oninput: e => on(e.target.value) }));
const pageField = (ask, value, on) => h("label.field-page", 0, icon("search", 15), h("input", { value, placeholder: ask, "aria-label": ask, spellcheck: false, oninput: e => on(e.target.value) }));
const wordMenu = (t, items) => h("button.word", { onclick: e => menu(e.currentTarget, items()) }, t, icon("chevron-down", 13));
const tabs = (list, now, pick, ink) => h(ink ? ".words" : ".tabs", 0, list.map(([v, t]) => h("button", { "aria-pressed": String(v === now), onclick: () => pick(v) }, t)));

// Cloth, books, sheets, seals, leaves.
const DARK = new Set([1, 3, 5, 9]);
const bookById = id => state.collections.find(c => c.id === id), clothOf = id => bookById(id)?.cloth ?? 0;
const clothVar = i => `--c:url(look/cloth-${((i % 12) + 12) % 12}.webp)`;
function bookFace(c, w, stamped) {
  const longest = Math.max(4, ...c.name.split(" ").map(s => s.length)), s = Math.max(7.5, Math.min(17, Math.max(9.5, w * .1), w * .59 / (longest * .6)));
  return [h("i"), h("span.inside-cover", 0, h("span.label", { style: `font-size:${s.toFixed(1)}px` }, h("span", 0, c.name || "Name?"), h("small", 0, many(c.files, "file"))), stamped && c.stamp && h("span.stamp", 0, icon("stamp-" + c.stamp, Math.round(w * .38))))];
}
const thick = n => Math.min(.12, .035 + .014 * Math.log2(Math.max(n, 1))).toFixed(3);
function book(c, { w = 132, stamped, open, up } = {}) {
  const e = h(`${open ? "button" : ""}.book${up ? ".up" : ""}${DARK.has(c.cloth % 12) ? ".dark" : ""}`, { style: `${clothVar(c.cloth)};--w:${w}px;--d:${thick(c.files)}`, title: c.about || c.name, onclick: open }, bookFace(c, w, stamped));
  return e;
}
const sheets = (n, { w = 132, open } = {}) => h(open ? "button.sheets" : ".sheets", { style: `--w:${w}px`, onclick: open, title: "Files Sheaf found no company for" }, h("span", 0, "Not in a collection", h("small", 0, many(n, "file"))));
const tiny = i => h("i.tiny", { style: clothVar(i) });
const bookName = (c, n) => h("button.named", { onclick: () => go({ to: "book", id: c.id }), title: `Open ${c.name}` }, tiny(c.cloth ?? clothOf(c.id)), h("span", 0, c.name), n !== undefined && h("small", 0, count(n)));
function seal(name, type, s = 26) {
  const w = name.split(/\s+/).filter(x => /^\p{L}/u.test(x)), letters = w.length ? (w.length > 1 ? w[0][0] + w.at(-1)[0] : w[0][0]).toUpperCase() : "?";
  return h("span.seal", { style: `--s:${s}px${type === "person" ? "" : ";--wax:#E4D5A7"}`, "aria-hidden": "true" }, type === "person" ? letters : icon(type === "place" ? "map-pin" : "package", Math.round(s * .48)));
}
const sealName = (n, s = 26) => h("button.named", { onclick: () => go({ to: "people", type: n.type, id: n.id }), title: `Every file that mentions ${n.name}` }, seal(n.name, n.type, s), h("span", 0, n.name), n.files !== undefined && h("small", 0, count(n.files)));
const leaf = (at, big) => { const t = new Date(at * 1000), past = t < new Date(new Date().toDateString()); return h(`.leaf${big ? ".big" : ""}${past ? ".past" : ""}`, { style: big ? "--w:124px" : undefined }, h("em", 0, t.toLocaleDateString("en-GB", { month: big ? "long" : "short" })), t.getDate()); };

// A picture of itself for a photo or a film, a sheet with its kind for the rest. Pictures are fetched when they come into sight.
const sights = new IntersectionObserver(l => l.forEach(x => { if (x.isIntersecting) { sights.unobserve(x.target); x.target.show(); } }), { rootMargin: "200px" }), thumbs = new Map();
function fileIcon(f, s = 28) {
  const e = h("span.pg", { style: `--s:${s}px` }, (ends(f.name) || "file").toUpperCase().slice(0, 4));
  if (!isPicture(f.name) && !isFilm(f.name)) return e;
  const swap = src => e.replaceWith(h("img.pic", { src, alt: "", draggable: false, style: `--s:${s}px` }));
  if (thumbs.has(f.file)) { const t = thumbs.get(f.file); if (t) queueMicrotask(() => swap(t)); return e; }
  e.show = async () => { const p = await seen(f, 96); thumbs.set(f.file, p?.src || ""); if (p?.src) swap(p.src); };
  sights.observe(e); return e;
}
async function seen(f, width, number = 0) { try { const p = await core.host("picture", f.file, { page: number, width }); return p && p.src ? p : null; } catch { return null; } }

// A card over the page. Closes with Escape, a click beside it, or `close()`.
function card(title, about, body, acts = [], wide) {
  const d = h(wide ? "dialog.wide" : "dialog", { onclose: () => d.remove(), onpointerdown: e => e.target === d && d.close() });
  d.append(h(".sheet", 0, h("h2", 0, title), about && h("p", 0, about), body, h(".acts", 0, acts.map(a => a instanceof Node ? a : btn(a[0], trying(async () => { if (await a[1]() !== false) d.close(); }), a[2])), btn("Close", () => d.close(), true))));
  document.body.append(d); d.showModal(); return d;
}
const sure = (title, about, yes, act) => { const d = card(title, about, null, [[yes, act]]); d.querySelector(".acts .line").textContent = "Cancel"; d.querySelector(".btn").focus(); };
function askName(title, about, value, yes, act) {
  const box = h("input.box", { value, "aria-label": title }), done = async () => { const v = box.value.trim(); if (!v) return false; return act(v); };
  const d = card(title, about, box, [[yes, done]]);
  box.onkeydown = trying(async e => { if (e.key === "Enter") { e.preventDefault(); if (await done() !== false) d.close(); } }); box.select();
}
// A list to pick one thing from, narrowed by typing.
function pick(title, list, act, own) {
  const box = h("input.box", { placeholder: "Type to narrow it down", "aria-label": title }), out = h(".pick"), d = card(title, "", h("", 0, box, out));
  const row = (a, b, f) => h("button.file", { onclick: trying(async () => { d.close(); await f(); }) }, a, b);
  const show = () => {
    const q = box.value.trim().toLowerCase(), some = list.filter(x => x.name.toLowerCase().includes(q)).slice(0, 60);
    out.replaceChildren(...some.map(x => row(x.cloth !== undefined ? tiny(x.cloth) : icon("folder"), [h(".tx", 0, h("b", 0, x.name)), x.files !== undefined && h(".far", 0, count(x.files))], () => act(x))),
      ...(own && q && !list.some(x => x.name.toLowerCase() === q) ? [row(icon("plus"), h(".tx", 0, h("b", 0, `New: ${box.value.trim()}`)), () => own(box.value.trim()))] : []));
  };
  box.oninput = show; box.onkeydown = e => { if (e.key === "Enter") { e.preventDefault(); out.querySelector("button")?.click(); } }; show(); box.focus();
}
// A menu where the click was: [words, what it does, icon, a note, "now" or "rust"].
function menu(at, items) {
  $("#menu")?.remove();
  const m = h(".float#menu", { role: "menu" }, items.filter(Boolean).map(i => i === "-" ? h("hr") : h(i[4] ? `button.${i[4]}` : "button", { role: "menuitem", onclick: () => { m.remove(); i[1](); } }, i[2] && icon(i[2], 16), i[0], i[3] && h("small", 0, i[3]), i[4] === "now" && h("small", 0, icon("check", 14)))));
  ($("dialog[open]") || document.body).append(m);
  const r = at instanceof Element ? at.getBoundingClientRect() : { left: at.clientX, bottom: at.clientY };
  m.style.left = `${Math.max(8, Math.min(r.left, innerWidth - m.offsetWidth - 8))}px`; m.style.top = `${Math.max(8, Math.min(r.bottom + 4, innerHeight - m.offsetHeight - 8))}px`;
  m.querySelector("button")?.focus({ focusVisible: false });
  m.onkeydown = e => { const all = [...m.querySelectorAll("button")], i = all.indexOf(document.activeElement); if (e.key === "ArrowDown") all[(i + 1) % all.length].focus(); else if (e.key === "ArrowUp") all[(i + all.length - 1) % all.length].focus(); else if (e.key === "Escape") m.remove(); else return; e.preventDefault(); e.stopPropagation(); };
}
addEventListener("pointerdown", e => { const m = $("#menu"); if (m && !m.contains(e.target)) m.remove(); }, true);

// Files. A click shows one beside the page, two clicks open it, the circle and Ctrl or Shift choose more. Space looks at it.
const chosen = new Map(); let picked = null, lastRow, over = null;
function row(f, { small, end, says, tick = true, tall } = {}) {
  const e = h(".file", { tabIndex: 0, role: "button", "data-file": f.file, "aria-label": f.name }, tick && h("button.tick", { title: "Choose", tabIndex: -1, onclick: x => { x.stopPropagation(); choose(f, e); } }, icon("check", 12)), fileIcon(f, tall ? 40 : 28), h(".tx", 0, h("b", 0, f.name), small && h("small", 0, small)), says, end && h(".far", 0, end));
  return wire(e, f);
}
function wire(e, f) {
  e.file = f;
  e.onclick = x => x.ctrlKey || x.metaKey ? choose(f, e) : x.shiftKey && lastRow ? chooseTo(e) : select(f);
  e.ondblclick = () => openFile(f); e.onkeydown = x => { if (x.key === "Enter" && x.target === e) openFile(f); };
  e.oncontextmenu = x => { x.preventDefault(); if (!chosen.has(f.file)) unchoose(); fileMenu(x, chosen.size ? [...chosen.values()] : [f]); };
  e.onpointerenter = () => over = f; e.onpointerleave = () => { if (over === f) over = null; };
  if (chosen.has(f.file)) e.classList.add("ticked"); if (picked?.file === f.file) e.classList.add("picked"); return e;
}
const rowsNow = () => [...page.querySelectorAll("[data-file]")];
const openFile = trying(async f => { if (at.to === "search") { stepDone("find"); kept.set("found", kept.get("found", 0) + 1); core.ask("picked", { text: at.text, file: f.file }).catch(() => { }); } await core.host("open", f.file); });
function select(f) { picked = f; rowsNow().forEach(r => r.classList.toggle("picked", r.file.file === f?.file)); beside(f); }
function choose(f, e) { lastRow = e; chosen.has(f.file) ? chosen.delete(f.file) : chosen.set(f.file, f); e.classList.toggle("ticked", chosen.has(f.file)); showChosen(); }
function chooseAll(list) { list.forEach(r => { chosen.set(r.file.file, r.file); r.classList.add("ticked"); }); showChosen(); }
function chooseTo(e) { const all = rowsNow(), [a, b] = [all.indexOf(lastRow), all.indexOf(e)].sort((x, y) => x - y); a < 0 ? choose(e.file, e) : chooseAll(all.slice(a, b + 1)); }
function unchoose() { chosen.clear(); page.querySelectorAll(".ticked").forEach(r => r.classList.remove("ticked")); showChosen(); }
function showChosen() {
  const bar = $("#chosen"), l = [...chosen.values()]; bar.hidden = !l.length;
  if (l.length) bar.replaceChildren(h("b", 0, `${many(l.length, "file")} chosen`), btn("Move to", () => moveTo(l), false, true), btn("Name Files", () => nameFiles(l), true, true), btn("Dispatch", () => sendOff(l), true, true), btn("Recycle Bin", () => toBin(l), true, true), btn("Clear", unchoose, true, true));
}
const moveTo = files => pick(files.length === 1 ? `Move ${files[0].name} to` : `Move ${many(files.length, "file")} to`, state.collections, c => change(`Moved ${files.length === 1 ? files[0].name : many(files.length, "file")} to ${c.name}`, "moveTo", { files: files.map(f => f.file), collection: c.id }),
  name => change(`Made the collection ${name}`, "newCollection", { files: files.map(f => f.file), name }));
function toBin(files) {
  sure(files.length === 1 ? `Put ${files[0].name} in the Recycle Bin?` : `Put ${many(files.length, "file")} in the Recycle Bin?`, "History puts them back, and so does the Recycle Bin itself. Sheaf never deletes a file for good.", "Recycle Bin", async () => {
    const r = await core.ask("trash", { files: files.map(f => f.file) });
    unchoose(); if (files.some(f => f.file === picked?.file)) select(null); await fresh(); again();
    r.trashed ? say(r.problems[0] || `${many(r.trashed, "file")} in the Recycle Bin`, "Undo", () => undo([r.change])) : say(r.problems[0] || "Nothing was put there");
  });
}
const sendOff = trying(async files => { const { path } = await core.host("folder"); if (!path) return; const r = await core.ask("makeDispatch", { name: files.length === 1 ? stem(files[0].name) : "Papers", in: path, files: files.map(f => ({ file: f.file, name: stem(f.name) })) }); say(`${many(r.files, "copy", "copies")} in ${r.path.split("/").slice(-2).join(" › ")}`); });
function fileMenu(e, files) {
  const one = files.length === 1 && files[0], inBook = at.to === "book" && at.id > 0;
  menu(e, [one && ["Open", () => openFile(one), "square-arrow-out-up-right"], one && ["Quick Look", () => look(one), "search", "Space"], one && ["Show in Explorer", trying(() => core.host("show", one.file)), "folder"],
    [files.length === 1 ? "Rename" : "Name Files", () => files.length === 1 ? renameOne(one) : nameFiles(files), "pencil"], one && ["Find Similar", () => go({ to: "similar", id: one.file, text: one.name }), "text-search"],
    files.length === 2 && ["Compare", () => compare(...files), "copy"], ["Move to Collection", () => moveTo(files), "layers"], inBook && ["Take Out", () => change(one ? `Took out ${one.name}` : `Took out ${many(files.length, "file")}`, "moveTo", { files: files.map(f => f.file) }), "minus"],
    inBook && ["Let Sheaf Decide", trying(async () => { await core.ask("letDecide", { files: files.map(f => f.file) }); say("These are sorted again at the next check."); }), "wand-sparkles"], ["Dispatch", () => sendOff(files), "package"], "-", ["Recycle Bin", () => toBin(files), "trash-2", "", "rust"]]);
}
const renameOne = f => askName("Rename", f.name, stem(f.name), "Rename", async name => { const r = await core.ask("renameFiles", { names: [{ file: f.file, name }] }); await fresh(); again(); r.renamed ? say("Renamed 1 file", "Undo", () => undo(r.changes)) : say(r.skipped[0]?.why || "Nothing was renamed"); });

// A change to the collections, with its way back.
const change = trying(async (text, what, more) => {
  const r = await core.ask(what, more); unchoose(); state = r; side(); await again();
  say(text, "Undo", trying(async () => { state = await core.ask("takeBack", { before: r.before }); side(); await again(); say("Undone"); })); return r;
});
const undo = trying(async list => { let n = 0, why; for (const id of list) { const r = await core.ask("undo", { change: id }); n += r.restored; why ||= r.problems[0]; } await fresh(); again(); say(why || (n === 1 ? "1 file back as it was" : `${count(n)} files back as they were`)); });

// Names for files: every one is seen first, and can be changed or left.
const nameFiles = trying(async (files, collection) => {
  say("Looking for names"); const { names } = await core.ask("ideas", { files: files.map(f => f.file), ...(collection && { collection }) }); say("");
  if (!names.length) return say("No names to suggest");
  const lines = names.map(n => ({ ...n, on: n.told, box: h("input.box", { value: n.name, "aria-label": `New name for ${n.old}` }) }));
  lines.forEach(l => l.box.oninput = () => { l.on = true; l.tick.checked = true; });
  card("Name files", "Nothing is renamed until you say so. History puts the old names back.", h(".scrolls", 0, lines.map(l => h(".item", 0, l.tick = h("input", { type: "checkbox", checked: l.on, "aria-label": l.old, onchange: e => l.on = e.target.checked }), h("", 0, h("small", 0, l.old), l.box)))), [["Rename", async () => {
    const r = await core.ask("renameFiles", { names: lines.filter(l => l.on && l.box.value.trim()).map(l => ({ file: l.file, name: l.box.value.trim() })) });
    unchoose(); await fresh(); again(); r.renamed ? say(`Renamed ${many(r.renamed, "file")}${r.skipped.length ? `, ${r.skipped.length} kept their name` : ""}`, "Undo", () => undo(r.changes)) : say(r.skipped[0] ? `${r.skipped[0].name}: ${r.skipped[0].why}` : "Nothing was renamed");
  }]], true);
});

// What a file shows when looked at: its pages, its picture, its words.
const cells = t => t.split(/\r?\n/).filter(Boolean).slice(0, 300).map(l => { const o = []; let c = "", q = false; for (const x of l) x === '"' ? q = !q : (x === "," || x === "\t" || x === ";" && !l.includes(",")) && !q ? (o.push(c), c = "") : c += x; o.push(c); return o.slice(0, 30); });
async function view(f, into, facts, place) {
  const e = ends(f.name).toLowerCase(), stale = () => into.now !== f.file; into.now = f.file; into.className = "view"; into.scrollTop = 0;
  const wait = setTimeout(() => stale() || into.replaceChildren(h(".card-of", 0, fileIcon(f, 150))), 160), put = (...k) => { clearTimeout(wait); into.replaceChildren(...k); };
  if (e === "pdf") {
    const first = await seen(f, 1400); if (stale()) return;
    if (first) {
      const box = h(".leafs"), one = h("img", { src: first.src, alt: "Page 1" }); facts?.(many(first.pages, "page")); box.append(one);
      one.onload = () => { const shape = `aspect-ratio:${one.naturalWidth}/${one.naturalHeight}`; for (let n = 1; n < Math.min(first.pages, 400); n++) { const p = h("", { style: shape }); p.show = async () => { const s = await seen(f, 1400, n); if (s) p.replaceWith(h("img", { src: s.src, alt: `Page ${n + 1}` })); }; box.append(p); sights.observe(p); } if (place?.page > 1) box.children[place.page - 1]?.scrollIntoView({ block: "start" }); };
      return put(box);
    }
  } else if (isPicture(f.name) || isFilm(f.name)) { const p = await seen(f, 1600); if (stale()) return; if (p) return put(h("img.one", { src: p.src, alt: f.name })); }
  const text = await core.ask("words", { file: f.file }).then(r => r.text.trim(), () => ""); if (stale()) return;
  if (text && (e === "csv" || e === "tsv")) { into.classList.add("plain"); return put(h("table", 0, cells(text).map(r => h("tr", 0, r.map(c => h("td", 0, c)))))); }
  if (text && !isPicture(f.name)) {
    into.classList.add("plain"); const at = place?.line ? text.indexOf(place.line) : -1, m = at >= 0 && h("mark", 0, place.line);
    put(h("pre", 0, m ? [text.slice(0, at), m, text.slice(at + place.line.length)] : text)); m && m.scrollIntoView({ block: "center" }); return;
  }
  const p = e === "pdf" ? null : await seen(f, 1200); if (stale()) return;
  put(p ? h("img.one", { src: p.src, alt: f.name }) : h(".card-of", 0, h("span.pg", 0, (ends(f.name) || "file").toUpperCase().slice(0, 4)), h("", 0, h("h2", 0, f.name), h("p", 0, [f.kind || ends(f.name).toUpperCase(), size(f.size), day(f.at)].filter(Boolean).join(", ")))));
}
// Space: a look at the file under the pointer, as on a Mac. Space closes it, the arrow keys go through the files as they stand.
const look = trying(async f => {
  const all = rowsNow(); let list = all.map(r => r.file), i = list.findIndex(x => x.file === f.file); if (i < 0) { list = [f]; i = 0; }
  const title = h("b"), facts = h("small"), body = h(".view", { tabIndex: 0 });
  const d = h("dialog.ql", { "aria-label": "Quick Look", onclose: () => d.remove(), onpointerdown: e => e.target === d && d.close() }, h("header", 0, h("span", 0, tool("x", "Close", () => d.close())), h("", 0, title, facts), h("span", 0, tool("folder", "Show in Explorer", trying(() => core.host("show", list[i].file))), btn("Open", () => openFile(list[i]), true, true))), body);
  const show = trying(async () => { const n = list[i], about = [size(n.size), day(n.at)]; title.textContent = n.name; facts.textContent = about.join(", "); if (all.length) select(n); all[i]?.scrollIntoView({ block: "nearest" }); await view(n, body, x => facts.textContent = [x, ...about].join(", ")); });
  const across = () => { const y = all[0]?.getBoundingClientRect().top; const n = all.findIndex(r => Math.abs(r.getBoundingClientRect().top - y) > 4); return n < 1 ? 1 : n; };
  d.onkeydown = e => {
    if (e.key !== "Escape") e.stopPropagation();          // or the page below would open it again
    if (e.key === " ") { e.preventDefault(); return d.close(); } if (e.key === "Enter") { e.preventDefault(); return openFile(list[i]); }
    const by = { ArrowRight: 1, ArrowLeft: -1, ArrowDown: across(), ArrowUp: -across() }[e.key]; if (!by) return;
    e.preventDefault(); const to = Math.max(0, Math.min(list.length - 1, i + by)); if (to !== i) { i = to; show(); }
  };
  document.body.append(d); d.showModal(); body.focus();
  const from = all[i]?.getBoundingClientRect(), to = d.getBoundingClientRect();
  if (from && !matchMedia("(prefers-reduced-motion: reduce)").matches) d.animate([{ transform: `translate(${from.left + 30 - to.left - to.width / 2}px,${from.top + from.height / 2 - to.top - to.height / 2}px) scale(.06)`, opacity: .3 }, { transform: "none", opacity: 1 }], { duration: 180, easing: "ease-out" });
  show();
});
// Two files side by side.
const compare = (a, b, ask, places) => { const half = (f, i) => { const v = h(".view"), p = places?.[i]; setTimeout(() => view(f, v, null, p)); return h("", { style: "flex:1;min-width:0;display:flex;flex-direction:column;border-right:1px solid var(--line)" }, h("header", 0, h("", 0, h("b", 0, f.name), h("small", { title: p?.line || "" }, p ? `${p.page > 1 ? `Page ${p.page}: ` : ""}${p.line}` : `${size(f.size)}, ${day(f.at)}`)), h("span", { style: "min-width:0" }, btn("Open", () => openFile(f), true, true)), ask && btn(ask.each[i], () => { d.close(); ask.pick(i); }, false, true)), v); };
  const d = h("dialog.ql", { style: "--wide:1500px", "aria-label": "Compare", onclose: () => d.remove(), onpointerdown: e => e.target === d && d.close() }, ask && h("header", 0, h("", 0, h("b", 0, "Keep which one?"), h("small", 0, ask.same ? "They are identical" : "They are different")), ask.both && btn("Keep Both", () => { d.close(); ask.pick(2); }, true, true), btn("Cancel", () => d.close(), true, true)), h("", { style: "display:flex;flex:1;min-height:0" }, half(a, 0), half(b, 1))); document.body.append(d); d.showModal(); };

// Files and books are pulled onto a collection, a chapter or a folder. Made by hand: Windows gives the app only what comes from outside.
let pull;
addEventListener("pointerdown", e => { const r = e.button === 0 && e.target.closest?.("[data-file], [data-move], [data-book]"); if (r && !e.target.closest("input, .tick, dialog")) pull = { r, x: e.clientX, y: e.clientY }; });
addEventListener("pointermove", e => {
  if (!pull) return;
  if (!pull.ghost) {
    if (Math.hypot(e.clientX - pull.x, e.clientY - pull.y) < 7) return;
    const f = pull.r.file; pull.files = f ? (chosen.has(f.file) ? [...chosen.values()] : [f]) : null; pull.move = pull.r.move; pull.book = pull.r.bookOf;
    pull.ghost = h(".ghost", 0, pull.files ? (pull.files.length === 1 ? pull.files[0].name : many(pull.files.length, "file")) : (pull.move || pull.book).name); document.body.append(pull.ghost); document.body.classList.add("pulling");
  }
  pull.ghost.style.transform = `translate(${e.clientX + 12}px,${e.clientY + 8}px)`;
  const t = document.elementFromPoint(e.clientX, e.clientY)?.closest("[data-drop]"), to = t && t.drop && t.drop.takes(pull) ? t : null;
  if (to !== pull.to) { pull.to?.classList.remove("over"); to?.classList.add("over"); pull.to = to; }
});
addEventListener("pointerup", () => {
  const p = pull; pull = null; if (!p || !p.ghost) return;
  p.ghost.remove(); document.body.classList.remove("pulling"); p.to?.classList.remove("over");
  const no = e => { e.stopPropagation(); e.preventDefault(); }; addEventListener("click", no, { capture: true, once: true }); setTimeout(() => removeEventListener("click", no, true), 0);
  if (p.to) p.to.drop.take(p);
});
const takes = (e, drop) => { e.drop = drop; e.setAttribute("data-drop", ""); return e; };
const ontoBook = (e, c) => { e.bookOf = c; e.setAttribute("data-book", c.id); return takes(e, { takes: p => p.files ? !(at.to === "book" && at.id === c.id && e.classList.contains("book")) : p.book && p.book.id !== c.id && p.book.id > 0,
  take: p => p.files ? change(`Moved ${p.files.length === 1 ? p.files[0].name : many(p.files.length, "file")} to ${c.name}`, "moveTo", { files: p.files.map(f => f.file), ...(c.id > 0 && { collection: c.id }) })
    : sure(`Merge ${p.book.name} into ${c.name}?`, "All its files go there. You can undo it.", "Merge", () => merge(p.book, c)) }); };
const merge = (a, b) => { if (at.to === "book" && at.id === a.id) at = { to: "book", id: b.id }; return change(`Merged ${a.name} into ${b.name}`, "merge", { collection: a.id, into: b.id }); };
