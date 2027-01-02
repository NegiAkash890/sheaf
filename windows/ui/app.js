// The window: the linen side, the strip along the top, the way back, folders, reading, and the keys.
"use strict";
let state = { folders: [], collections: [], files: 0, loose: 0 }, at = { to: "overview" }, trail = [], ahead = [], reading = false, turnNo = 0;
const work = { step: null, part: 0, done: 0, total: 0, began: 0, ended: false, tied: false };
const details = $("#beside"), tops = new Map(), key = p => JSON.stringify({ ...p, quiet: undefined }), scroller = () => page.querySelector(".in, .table, .cloth"), within = (a, b) => a === b || b === "shelf" && a === "book";
const dress = () => document.documentElement.classList.toggle("light", kept.get("look", "") === "light");

const go = trying(async (to, same = false) => {
  tops.set(key(at), scroller()?.scrollTop || 0); if (!same && key(to) !== key(at)) { trail.push(at); ahead = []; }
  const stays = to.to === at.to && to.id === at.id && !to.text; at = to; side(); if (!stays) { unchoose(); if (!within(at.to, to.to) || !to.quiet) select(null); }
  const mine = ++turnNo, made = await pages[to.to](to); if (mine !== turnNo || !made) return;
  const all = [made].flat().filter(Boolean), top = all[0].matches(".head, .band") ? all.shift() : ""; page.replaceChildren(top, h(".body", 0, h(".content", 0, all), details)); const s = scroller(); if (s) s.scrollTop = same || to.quiet ? tops.get(key(to)) || 0 : 0;
  if (!to.quiet && document.activeElement?.closest?.("#find") === null) page.focus({ preventScroll: true }); footer();
});
const back = () => { if (trail.length) { ahead.push(at); go(trail.pop(), true); } }, forward = () => { if (ahead.length) { trail.push(at); go(ahead.pop(), true); } };
const again = () => { const { quiet, ...p } = at; return go({ ...p, quiet: true }, true); };
const PLACES = [["Library", "library", "folder"], ["Collections", "shelf", "layers"], ["People", "people", "users"], ["Graph", "graph", "waypoints"], ["Canvas", "canvas", "workflow"], ["Radar", "radar", "calendar-clock"], ["Organise", "organise", "folder-cog"], ["History", "history", "history"]];
const jumps = () => [["Overview", "overview", "layout-grid"], ...PLACES, ["Dispatch", "dispatch", "package"], ["Settings", "settings", "settings"]];

let allMine = false;          // the shelf shows all of them, not only as many as there is room for
function side() {
  const plan = lastPlan?.folders?.flatMap(f => f.moves).length, tail = { shelf: state.collections.length, organise: plan };
  const line = ([t, to, i], n) => h("button.place", { title: `${t}${n ? `, Ctrl + ${n}` : ""}`, onclick: () => go({ to }), "aria-current": within(at.to, to) ? "page" : undefined }, icon(i, 20), h("span", 0, t), tail[to] > 0 && h("b.num", 0, count(tail[to])));
  $("#places").replaceChildren(h("button.place.home", { title: "Overview, Ctrl + 1", onclick: () => go({ to: "overview" }), "aria-current": at.to === "overview" ? "page" : undefined }, h("img", { src: "look/mark.png", alt: "", width: 26, height: 26 }), h("span", 0, "Sheaf")), ...PLACES.map((p, i) => line(p, i + 2)));
  const own = state.collections.filter(c => c.mine), room = innerHeight > 760 ? 5 : 3, mine = allMine ? own : own.slice(0, room); $("#mine").classList.toggle("all", allMine);
  $("#mine").replaceChildren(h("h3", 0, "Your shelf"), ...(mine.length ? mine.map(c => ontoBook(h("button", { onclick: () => go({ to: "book", id: c.id }), title: `Open ${c.name}` }, tiny(c.cloth), h("span", 0, c.name), h("b.num", 0, count(c.files))), c)) : [h("p", 0, "Collections you make or rename stand here.")]), ...(own.length > room ? [h("button.more", { title: allMine ? "Show fewer of your collections" : "Show all of your collections", onclick: () => { allMine = !allMine; side(); } }, allMine ? "Show Less" : `${own.length - room} More`)] : []));
  const rail = document.body.classList.contains("rail"); $("#sidefoot").replaceChildren(line(["Settings", "settings", "settings"]), h("button.fold-it", { title: rail ? "Show names in the sidebar" : "Shrink the sidebar to icons", "aria-label": rail ? "Show names in the sidebar" : "Shrink the sidebar to icons", onclick: () => { document.body.classList.toggle("rail"); kept.set("rail", !rail); side(); } }, icon(rail ? "panel-left-open" : "panel-left-close", 19)));
  const now = rootNow(), sc = $("#scope"); sc.hidden = !state.folders.length; sc.replaceChildren(h("span", 0, now ? now.name : "All Folders"), icon("chevron-down", 13));
  $("#back").disabled = !trail.length; $("#fwd").disabled = !ahead.length; const c = $("#check"); c.disabled = !state.folders.length || reading; c.classList.toggle("spin", reading); c.classList.toggle("news", state.waiting > 0 && !reading); c.title = state.waiting ? `Read ${many(state.waiting, "new file")}` : "Check for new or changed files"; $("#demo").hidden = !isSample;
}
const scopeMenu = e => menu(e.currentTarget, [state.folders.length > 1 && ["All Folders", () => scopeTo(null), "layers", "", state.scope == null && "now"], state.folders.length > 1 && "-", ...state.folders.map(f => [f.name, () => scopeTo(state.folders.length === 1 ? null : f.id), "folder", "", (state.scope === f.id || state.folders.length === 1) && "now"]), "-", ["Add Folder", add, "folder-plus"], ...state.folders.map(f => [`Remove ${f.name}`, () => letGo(f), "minus"])]);
const scopeTo = trying(async folder => { state = await core.ask("scope", { folder }); lastPlan = null; kept.set("scope", folder); if (at.to === "library" || at.to === "organise") at = { to: at.to }; side(); again(); });
function footer() {
  const hint = (k, t, f) => h("button", { onclick: f }, h("kbd", 0, k), t), file = ["library", "book", "search", "people", "organise", "similar", "shelf"].includes(at.to);
  $("#foot").replaceChildren(h("span", 0, reading ? "" : state.collections.length ? many(state.collections.length, "collection") : many(state.files, "file")), ...[file && hint("Space", "Preview", () => { const f = picked || rowsNow()[0]?.file; f ? look(f) : say("Point at a file, then press Space"); }), hint("Ctrl F", "Search", () => seek("")), !isSample && hint("Ctrl Alt Space", "Quick panel", () => core.host("panel").catch(() => { })), hint("@", "Open", () => seek("@")), hint(">", "Jump", () => seek(">")), hint("?", "Ask", () => seek("?"))].filter(Boolean));
}

// Folders: any of them, several at once, chosen or dropped, or a whole drive.
const addAll = trying(async paths => { stepDone("folder");
  const w = $("#welcome"); if (w?.takeDrop) return w.takeDrop(paths); let n = 0, why; for (const path of paths) try { await core.ask("add", { path }); n++; } catch (e) { why = e.message; }
  if (!n) return why && say(why); await fresh(); core.ask("watch").catch(() => { }); if (!["library", "overview", "shelf"].includes(at.to)) go({ to: "overview" }); await check();
});
// Every drive and every folder on the computer, several at once.
const chooseFolders = trying(async act => {
  const first = await core.host("look", null, { path: "" }), set = new Map(), left = h(".from"), right = h(".where"), where = h("input.box", { spellcheck: false, "aria-label": "Folder", placeholder: "Type or paste a folder, then Enter" }), bar = h("p", { style: "min-height:20px" });
  const open = trying(async path => {
    const v = await core.host("look", null, { path }); where.value = v.path; left.querySelectorAll("button").forEach(b => b.classList.toggle("on", b.title === v.path));
    right.replaceChildren(...[v.up && h("button.file", { onclick: () => open(v.up) }, icon("chevron-left"), h(".tx", 0, h("b", 0, "Up one folder"))), line({ name: `All of ${v.path.split(/[\\/]/).filter(Boolean).pop() || "it"}`, path: v.path }, true), ...v.folders.map(f => line(f)), !v.folders.length && h("p", { style: "padding:12px;color:var(--soft)" }, "No folders inside this one.")].filter(Boolean)); right.scrollTop = 0;
  });
  const tell = () => { yes.disabled = !set.size; yes.textContent = set.size > 1 ? `Add ${set.size} Folders` : "Add Folder"; bar.textContent = [...set.values()].join(", "); };
  const line = (f, self) => { const box = h("input", { type: "checkbox", checked: set.has(f.path), "aria-label": `Add ${f.name}`, onclick: e => e.stopPropagation(), onchange: e => { e.target.checked ? set.set(f.path, f.name.replace(/^All of /, "")) : set.delete(f.path); tell(); } }), e = h(".file", { tabIndex: 0, role: "button", onclick: () => self ? box.click() : open(f.path), onkeydown: k => { if (k.key === "Enter") self ? box.click() : open(f.path); } }, box, h("span.fo", { style: "zoom:.5" }), h(".tx", 0, h("b", 0, f.name)), !self && icon("chevron-right", 15)); return e; };
  const side2 = (t, l) => l.length > 0 && [h("h3", 0, t), ...l.map(f => h("button", { title: f.path, onclick: () => open(f.path) }, icon(t === "This PC" ? "hard-drive" : "folder", 16), f.name))];
  left.append(...[side2("Yours", [...usual.folders, ...(first.home ? [{ name: "All my folders", path: first.home.path }] : [])]), side2("This PC", first.drives)].flat().filter(Boolean));
  where.onkeydown = e => { if (e.key === "Enter") { e.preventDefault(); open(where.value.trim().replace(/^"|"$/g, "")); } };
  const yes = btn("Add Folder", () => { d.close(); act([...set.keys()]); }), d = card("Add folders", "Tick any folder on this PC, or a whole drive. Click a name to look inside. Nothing is moved.", h(".chooser", 0, left, h("", { style: "flex:1;min-width:0;display:flex;flex-direction:column;gap:8px" }, where, right, bar)), [yes, btn("Use the Windows One", trying(async () => { const { paths } = await core.host("folders"); if (paths?.length) { d.close(); act(paths); } }), true)], true);
  tell(); open(first.home?.path || first.drives[0].path);
});
const add = () => chooseFolders(addAll);
// Which collections of the person's own lose files by it is said before, not found out after.
const letGo = async f => { const { collections: own } = await core.ask("losing", { folder: f.id }).catch(() => ({ collections: [] })), lost = own.length ? ` Collections you made lose these files: ${own.slice(0, 3).map(n => `“${n}”`).join(", ")}${own.length > 3 ? ` and ${own.length - 3} more` : ""}. Adding the folder again does not bring them back.` : ""; sure(`Remove ${f.name} from Sheaf?`, `Its files stay where they are. Sheaf only stops reading them.${lost}`, "Remove", async () => { state = await core.ask("remove", { folder: f.id }); if (state.scope === f.id) state = await core.ask("scope", {}); lastPlan = null; side(); go({ to: at.to === "settings" ? "settings" : "overview" }, true); }); };
const leaveOut = trying(async (root, inside) => { const s = await core.ask("settings"), path = root.path.replace(/\/$/, "") + "/" + inside.join("/"); await core.ask("leaveOut", { folders: [...s.leftOut, path], types: s.types }); go({ to: "library", id: root.id, in: inside.slice(0, -1) }); say(`${inside.at(-1)} is left out. Settings brings it back.`); check(true); });

// The card in the corner while there is work: five steps, and the sheaf that gathers.
const STEPS = ["Looking for files", "Getting ready", "Reading files", "Finding connections", "Naming collections"];
function working() {
  const box = $("#work"), busy = reading && (work.total > 12 || work.step === 2), show = (busy || work.tied || getting) && !$("#welcome"); box.hidden = !show; footer(); if (!show) { box.replaceChildren(); box.mode = ""; return; }
  const small = kept.get("folded", false), mode = (busy || work.tied ? "read" : "get") + small; 
  if (box.mode !== mode) { box.mode = mode; box.className = `float${small ? " pill" : ""}`; const fold = () => { kept.set("folded", !small); working(); }; box.onclick = small ? fold : null;
    box.replaceChildren(gathering(small ? 40 : 150, small ? 46 : 236, () => work.tied ? 1 : busy || reading ? work.part : .2 + .7 * (getting?.done || 0), small), h("span", 0, ""), h("", 0, h("header", 0, h("b"), h("span"), tool("minus", "Fold this away", e => { e.stopPropagation(); fold(); })), h("ol"), h("footer", 0, h("span.num"), h("span.num")))); }
  const title = work.tied ? "All gathered" : busy || reading ? "Reading your files" : "Getting better names", left = work.step === 2 && work.done > 20 ? (Date.now() - work.began) / work.done * (work.total - work.done) / 1000 : 0, [a, b] = box.querySelectorAll("footer span");
  box.querySelector(":scope > span").textContent = work.tied ? title : busy ? STEPS[work.step ?? 0] : getting?.text || ""; box.querySelector("header b").textContent = title; const stop = box.querySelector("header span"); if (work.tied) stop.replaceChildren(); else if (!stop.firstChild) stop.append(btn("Stop", () => reading ? core.ask("stop").catch(() => { }) : stopGetting(), true, true));
  box.querySelector("ol").replaceChildren(...(busy || work.tied || reading ? STEPS.map((t, i) => { const d = work.tied || i < work.step; return h(`li${d ? ".done" : i === work.step ? ".now" : ""}`, 0, h("i", 0, d ? icon("check", 14) : i === work.step ? "•" : ""), t); }) : [h("li.now", 0, getting.text)]));
  a.textContent = work.tied ? `${many(state.collections.length, "collection")} from ${many(state.files, "file")}` : busy && work.step === 2 ? `${count(work.done)} of ${count(work.total)}` : getting?.done ? `${Math.round(getting.done * 100)}%` : ""; b.textContent = left > 50 ? `${many(Math.round(left / 60), "minute")} left` : left > 0 ? "under a minute left" : "";
}
async function check(quiet) {
  if (reading) return; reading = true; Object.assign(work, { step: 0, part: 0, done: 0, total: 0, began: 0, ended: false, tied: false }); side(); working(); if (["overview", "shelf"].includes(at.to) && !state.collections.length) again();
  const began = Date.now(); let r; try { r = await core.ask("check"); } catch (e) { if (quiet !== true) say(e.message); }
  reading = false; work.ended = true; work.part = 1; await fresh(); const news = r && r.new + r.changed + r.gone; if (news) lastPlan = null;
  if (news && Date.now() - began > 8000 && state.collections.length) { work.tied = true; setTimeout(() => { work.tied = false; working(); }, 5000); } working();
  if (r && !work.tied && (news || quiet !== true)) say(r.unread.length ? `${r.unread[0]} could not be read. Its files are as they were.` : news ? [r.new && many(r.new, "new file"), r.changed && `${r.changed} changed`, r.gone && `${r.gone} gone`].filter(Boolean).join(", ") : "Nothing new");
  if ((news || quiet !== true) && !["dispatch", "organise", "settings", "search", "canvas"].includes(at.to) && !chosen.size && !$("dialog, #menu")) again();
}
// The core can stop, over one odd file perhaps. It is started again by itself, but not over and over.
let stoppedAt = 0, awake = false;
const startAgain = async () => {
  const soon = Date.now() - stoppedAt < 60000; stoppedAt = Date.now();
  if (soon) {
    if ($("#stopped")) return;
    const d = card("Sheaf stopped twice", "Your files are fine. If starting again does not help, start fresh: Sheaf reads your folders again into a new library. The collections you made are not in it. The old library is kept beside it.", null, [["Start Again", () => { stoppedAt = 0; startAgain(); }], ["Start Fresh", async () => { try { await core.host("fresh"); location.reload(); } catch (e) { say(e.message || String(e), "Try Again", () => { stoppedAt = Date.now(); startAgain(); }); } }, true], ["Report a Problem", problem, true]], true); d.id = "stopped"; return;
  }
  try { await core.host("again"); await fresh(); if (!awake) return location.reload(); await go(at, true); say("Sheaf stopped and started again. Your files are where they were."); } catch (e) { say(e.message || String(e)); }
};
const fresh = async () => { state = await core.ask("state"); side(); footer(); };
let later, early = 0;
core.hear(m => {
  if (m.event === "looking") work.step = 0;
  if (m.event === "reading") { if (!work.began) work.began = Date.now(); Object.assign(work, { step: 2, done: m.done, total: m.total, part: .05 + .75 * (m.total ? m.done / m.total : 0) }); if (Date.now() - early > 4000) { early = Date.now(); fresh().catch(() => { }); } }
  if (m.event === "sorting") Object.assign(work, { step: 3, part: .84 });
  if (m.event === "naming") { Object.assign(work, { step: 4, part: .9 + .09 * (m.total ? m.done / m.total : 0) }); if (getting) tellGetting(`Writing better names, ${Math.min(m.done + 1, m.total)} of ${m.total}`, m.total ? m.done / m.total : 0); }
  if (comparing && ["getting", "setup", "comparing"].includes(m.event)) comparing(m.done); else if (m.event === "getting") tellGetting(`${getting?.text?.split(",")[0] || "Getting it"}`, m.done); if (m.event === "setup") tellGetting(m.text, m.done);
  if (m.event === "writer") lookWriters().catch(() => { }); if (m.event === "write") own.write(m);
  if (m.event === "changed") { clearTimeout(later); later = setTimeout(() => check(true), 500); }          // Sheaf's own moves come this way too, and then there is nothing new.
  if (m.event === "stopped") { reading = false; getting = null; working(); startAgain(); return; }
  if (["looking", "reading", "sorting", "naming"].includes(m.event)) working();
});
core.dropped?.((what, paths) => { $("#drop").hidden = what !== "enter"; if (what === "drop" && paths.length) addAll([...new Set(paths)]); });
core.told?.("goto", to => { if (to.file) { go({ to: "library", id: undefined }).then(() => select(to.file)); } else go(to); });

// Search. "@" opens a collection or a person, ">" jumps, "?" says what can be typed.
const boxF = $("#find input"), offers = $("#offers"); let soon, people = [], on = 0;
const seek = t => { boxF.focus(); if (t) { boxF.value = t; boxF.oninput(); } else boxF.select(); }, clearBox = () => { boxF.value = ""; offers.hidden = true; boxF.blur(); };
const ASK = ["rent agreement from last month", "“exact words”", "photos over 5 MB", "invoices from March", "@ opens a collection or a person", "> jumps to a screen"];
function offered(t) {
  const q = t.slice(1).trim().toLowerCase();
  if (t[0] === ">") return [...jumps().map(([n, to, i]) => [icon(i, 17), n, "", () => go({ to })]), [icon("rotate-cw", 17), "Check for Changes", "", () => check()], [icon("folder-plus", 17), "Add Folder", "", add], [icon("wand-sparkles", 17), "Better Names", "", betterNames]].filter(o => o[1].toLowerCase().includes(q)).slice(0, 9);
  if (t[0] === "@") return [...state.collections.filter(c => c.name.toLowerCase().includes(q)).slice(0, 6).map(c => [tiny(c.cloth), c.name, count(c.files), () => go({ to: "book", id: c.id })]), ...people.filter(p => p.name.toLowerCase().includes(q)).slice(0, 4).map(p => [seal(p.name, p.type, 22), p.name, count(p.files), () => go({ to: "people", type: p.type, id: p.id })])];
  if (t[0] === "?") return ASK.map(a => [icon("search", 16), a, "", () => seek(a[0] === "@" || a[0] === ">" ? a[0] : a)]); return [];
}
const drawOffers = () => { const l = offered(boxF.value); offers.hidden = !l.length; on = Math.min(on, Math.max(0, l.length - 1)); offers.replaceChildren(...l.map((o, i) => h(`button.offer${i === on ? ".on" : ""}`, { type: "button", onpointerdown: e => { e.preventDefault(); if (boxF.value[0] !== "?") clearBox(); o[3](); } }, o[0], h("b", 0, o[1]), h("small", 0, o[2])))); return l; };
boxF.oninput = () => { clearTimeout(soon); on = 0; const t = boxF.value.trim(); if (drawOffers().length || /^[>@?]/.test(t)) { if (t[0] === "@" && !people.length) core.ask("names", { type: "person" }).then(r => { people = r.names; drawOffers(); }).catch(() => { }); return; }
  soon = setTimeout(() => { if (t.length > 1) go({ to: "search", text: t, quiet: true }, at.to === "search"); else if (!t && at.to === "search") back(); }, at.to === "search" ? 90 : 220); };
boxF.onblur = () => setTimeout(() => offers.hidden = true, 150); boxF.onfocus = () => { if (/^[>@?]/.test(boxF.value)) drawOffers(); };
boxF.onkeydown = e => { const l = offers.hidden ? [] : offered(boxF.value); if (l.length && (e.key === "ArrowDown" || e.key === "ArrowUp")) { e.preventDefault(); on = (on + (e.key === "ArrowDown" ? 1 : l.length - 1)) % l.length; drawOffers(); } else if (l.length && (e.key === "Enter" || e.key === "Tab")) { e.preventDefault(); const o = l[on], ask = boxF.value[0] === "?"; if (!ask) clearBox(); o[3](); } else if (e.key === "ArrowDown") { e.preventDefault(); rowsNow()[0]?.focus(); } };
$("#find").onsubmit = e => { e.preventDefault(); clearTimeout(soon); const t = boxF.value.trim(); if (t && !/^[>@?]/.test(t)) go({ to: "search", text: t }, at.to === "search"); };
$("#find").prepend(icon("search", 15)); $("#back").append(icon("chevron-left", 18)); $("#back").onclick = back; $("#fwd").append(icon("chevron-right", 18)); $("#fwd").onclick = forward; $("#send").append(icon("package", 17)); $("#send").onclick = () => go({ to: "dispatch" }); $("#check").append(icon("rotate-cw", 17)); $("#check").onclick = () => check(); $("#scope").onclick = scopeMenu;

addEventListener("keydown", e => {
  const field = e.target.matches?.("input, textarea, select"), el = document.activeElement, k = e.key.toLowerCase(), open = $("dialog[open]");
  if (e.ctrlKey && (k === "k" || k === "f") && !open) { e.preventDefault(); seek(""); } else if (e.altKey && e.key === "ArrowLeft") { e.preventDefault(); back(); } else if (e.altKey && e.key === "ArrowRight") { e.preventDefault(); forward(); }
  else if (e.ctrlKey && /^[1-9]$/.test(k) && !open) { e.preventDefault(); go({ to: k === "1" ? "overview" : PLACES[k - 2][1] }); } else if (e.key === "Escape" && el === boxF) { clearBox(); if (at.to === "search") back(); } else if (e.key === "Escape" && !open && chosen.size) unchoose(); else if (e.key === "Escape" && !open && picked) select(null);
  else if (field || open || $("#menu")) return;
  else if (e.key === " ") { const f = over || el?.file || picked; e.preventDefault(); if (f) look(f); } else if (e.ctrlKey && k === "a") { e.preventDefault(); if (rowsNow().some(r => r.querySelector(".tick"))) chooseAll(rowsNow()); }
  else if (e.ctrlKey && k === "z") { $("#note button")?.click(); } else if (e.key === "Delete") { const l = chosen.size ? [...chosen.values()] : picked ? [picked] : []; if (l.length) toBin(l); } else if (e.key === "F2" && (picked || el?.file)) renameOne(picked || el.file); else if (e.key === "F5") { e.preventDefault(); check(); }
  else if (/^Arrow/.test(e.key)) { const all = rowsNow(); if (!all.length) return; const i = all.findIndex(r => r === el || r.file.file === picked?.file), y = all[0].getBoundingClientRect().top, n = all.findIndex(r => Math.abs(r.getBoundingClientRect().top - y) > 4), cols = n < 1 ? 1 : n, by = { ArrowDown: cols, ArrowUp: -cols, ArrowRight: 1, ArrowLeft: -1 }[e.key]; e.preventDefault(); const r = all[i < 0 ? 0 : Math.max(0, Math.min(all.length - 1, i + by))]; over = null; r.focus(); select(r.file); }
});
addEventListener("mouseup", e => { if (e.button === 3) { e.preventDefault(); back(); } if (e.button === 4) { e.preventDefault(); forward(); } });
addEventListener("contextmenu", e => { if (!e.target.matches?.("input")) e.preventDefault(); });
let sized; addEventListener("resize", () => { clearTimeout(sized); sized = setTimeout(() => ["shelf", "book"].includes(at.to) && !$("dialog") && again(), 250); });

(async () => {
  dress(); document.body.classList.toggle("rail", kept.get("rail", false)); usual = await core.host("usual").catch(() => usual); isSample = !!usual.isSample;
  try { await fresh(); } catch { return startAgain(); }          // the library could not be opened, perhaps
  awake = true; const s = kept.get("scope", null); if (s && !isSample && state.folders.some(f => f.id === s)) state = await core.ask("scope", { folder: s }).catch(() => state);
  core.host("stay", null, { on: !isSample && kept.get("stays", true) }).catch(() => { }); await go(at, true); own.look().then(lookWriters).then(() => at.to === "overview" && !reading && again()).catch(() => { });
  if (!state.folders.length) firstSteps(); else { kept.set("onboarded", true); core.ask("watch").catch(() => { }); check(true); }
})();
