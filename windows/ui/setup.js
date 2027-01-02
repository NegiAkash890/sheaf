// The model that writes names, the first steps, and Settings.
"use strict";
// The model that comes with Windows, in the engine this window is drawn with. It is to Sheaf here what Apple Intelligence is on a Mac.
const own = {
  state: "none", how: { expectedInputs: [{ type: "text", languages: ["en"] }], expectedOutputs: [{ type: "text", languages: ["en"] }] },
  // Where the engine knows the word but has no model behind it, it never answers. So nobody waits for it longer than this.
  async look() { try { const a = "LanguageModel" in window ? await Promise.race([LanguageModel.availability(this.how).catch(() => LanguageModel.availability()), new Promise(r => setTimeout(r, 5000, "silent"))]) : "unavailable"; this.state = a === "available" ? "ready" : a === "downloadable" || a === "downloading" ? "get" : "none"; } catch { this.state = "none"; } await core.ask("windowModel", { ready: this.state === "ready" }).catch(() => { }); return this.state; },
  async get(told) { const s = await LanguageModel.create({ ...this.how, monitor: m => m.addEventListener("downloadprogress", e => told(e.loaded / (e.total || 1))) }); s.destroy?.(); await this.look(); if (this.state !== "ready") throw new Error("Windows did not get its model ready. Try one of the others."); },
  line: Promise.resolve(),
  write(m) { return this.line = this.line.then(async () => { let s, text; try { s = await LanguageModel.create({ ...this.how, initialPrompts: [{ role: "system", content: m.system }] }); text = await s.prompt(m.user, m.schema ? { responseConstraint: m.schema } : {}); } catch { } finally { s?.destroy?.(); } core.ask("wrote", { n: m.n, text }).catch(() => { }); }); },
};

// Who can write, and getting one: Ollama first when it is not here, then the model, then better names for the books there are.
let writers = null, getting = null; const watching = new Set();
const lookWriters = async () => { const [w, o] = await Promise.all([core.ask("writers"), core.host("ollama").catch(() => ({}))]); writers = { ...w, ollama: !!(o.here || o.running) }; return writers; };
const offersWriter = () => writers && !writers.chosen && !getting && state.collections.length > 0 && !kept.get("plainNames", false) && !isSample;
const tellGetting = (text, done) => { if (!getting) return; Object.assign(getting, { text, done }); watching.forEach(f => f()); working(); };
const putToWork = trying(async model => {
  if (getting) return; const t = { model, text: "Getting ready", done: null }; getting = t; watching.forEach(f => f()); working();
  try {
    if (model === writers.own) { if (own.state !== "ready") await own.get(d => tellGetting("Windows is getting its model", d)); await core.ask("chooseWriter", { model }); }
    else { if (!writers.running) await core.host("getOllama"); const w = await lookWriters(), it = w.writers.find(x => x.model === model); if (!w.running) throw new Error("Ollama did not start. Try again."); if (!it.here) { tellGetting(`Getting ${it.title}`, 0); await core.ask("getWriter", { model }); } else await core.ask("chooseWriter", { model }); }
    kept.set("plainNames", false); await lookWriters();
    if (state.collections.length && !reading) { tellGetting("Writing better names", 0); state = await core.ask("betterNames"); side(); }
    getting = null; say(state.collections.length ? "Your books have better names" : "Ready. New books get their names from it.");
  } catch (e) { getting = null; if (!/^Stopped/.test(e.message)) { t.error = e.message; lastError = e.message; } say(e.message); }
  finally { watching.forEach(f => f()); working(); if (!["organise", "dispatch"].includes(at.to) && !$("dialog.ql")) again(); }
});
// Names that were written stay. New books are named by Sheaf alone.
const noWriter = trying(async () => { await core.ask("chooseWriter", { model: "none" }); kept.set("plainNames", true); await lookWriters(); watching.forEach(f => f()); say("Sheaf names new books by itself"); });
let lastError = ""; const stopGetting = () => { core.host("stopOllama").catch(() => { }); core.ask("stop").catch(() => { }); };
// One line for each who can write, the same in Settings and in Better Names.
function writerRows(small) {
  const box = h(""), draw = () => {
    if (!box.isConnected && box.shown) return watching.delete(draw); box.shown = true;
    const line = (model, title, about, size, here) => { const mine = getting?.model === model; return h(".item", 0, h("", 0, h("b", 0, title), h("small", 0, mine ? getting.text : about), mine && h(`.meter${getting.done === null || getting.done === undefined ? ".idle" : ""}`, { style: "margin-top:6px" }, h("i", { style: getting.done !== null && getting.done !== undefined ? `width:${getting.done * 100}%` : "" }))),
      mine ? [getting.done ? h("span.far.num", 0, `${Math.round(getting.done * 100)}%`) : "", btn("Stop", stopGetting, true, true)] : writers.chosen === model ? [h("span.far", { style: "display:flex;gap:5px;color:var(--link);font-weight:600" }, icon("check", 14), "In use"), btn("Turn Off", noWriter, true, true)] : [h("span.far", 0, here ? "On this PC" : size), (() => { const b = btn(here ? "Use" : "Get", () => { lastError = ""; putToWork(model); }, false, true); b.disabled = !!getting; return b; })()]); };
    if (!writers) return box.replaceChildren("Looking"); const extra = writers.ollama ? 0 : .15, gb = s => `${(parseFloat(s) + extra).toFixed(1)} GB`;
    box.replaceChildren(...[own.state !== "none" && line(writers.own, "Built Into Windows", "The AI that comes with Microsoft Edge. It runs on this PC.", "Windows fetches it", own.state === "ready"), ...writers.writers.map(w => line(w.model, w.title.startsWith("Bigger") ? "Granite" : "Granite Light", w.title.startsWith("Bigger") ? "An open AI from IBM. More specific names." : "Its smaller sibling. Quicker, with simpler names.", gb(w.size), w.here)), lastError && h("p", { style: "margin-top:8px;color:var(--rust-text)" }, lastError)].filter(Boolean));
  };
  watching.add(draw); draw(); lookWriters().then(draw).catch(() => { }); return box;
}
// Two of them name a few files, and the person picks without seeing who wrote what. No file is renamed.
const rivals = () => { const [big, light] = writers.writers, mine = own.state === "ready" && { model: writers.own, title: "Built Into Windows", here: true }, g = { ...big, title: "Granite" }, l = { ...light, title: "Granite Light" }; return mine ? [mine, light.here && !big.here ? l : g] : [g, l]; };
let comparing = null;
const compareNames = d => {
  const [a, b] = rivals(), missing = [a, b].filter(w => !w.here), box = d.querySelector(".sheet"), titles = { [a.model]: a.title, [b.model]: b.title }, face = (t, p, ...k) => box.replaceChildren(h("h2", 0, t), h("p", 0, p), ...k.filter(Boolean)), picks = new Map(); let list = [], n = 0;
  const wait = (t, p) => { const bar = h("i"), m = h(".meter.idle", { style: "margin:16px 0" }, bar); face(t, p, m, h(".acts", 0, btn("Stop", () => { stopGetting(); d.close(); }, true))); return x => { if (x) m.classList.remove("idle"); bar.style.width = `${(x || 0) * 100}%`; }; };
  const one = () => { const c = list[n], opt = o => h(`button.option${picks.get(c.file) === o.by ? ".on" : ""}`, { onclick: () => { picks.set(c.file, o.by); next(); } }, o.name); face("Which name is better?", `${n + 1} of ${list.length}. Who wrote which comes at the end.`, h(".now", 0, h("small", 0, "Now"), h("span", 0, c.name)), opt(c.first), opt(c.second), h(".acts", 0, n > 0 && btn("Back", () => { n--; one(); }, true), btn("No Difference", () => { picks.delete(c.file); next(); }, true))); box.querySelector(".option").focus(); };
  const next = () => { if (++n < list.length) return one(); end(); };
  const end = () => {
    for (const c of list) { const by = picks.get(c.file); if (by) core.ask("suggestName", { file: c.file, name: (c.first.by === by ? c.first : c.second).name }).catch(() => { }); }
    const won = w => [...picks.values()].filter(x => x === w.model).length, even = won(a) === won(b), keep = even ? (writers.chosen === b.model ? b : a) : won(a) > won(b) ? a : b;
    face(even ? "It came out even" : `You like ${keep.title}`, even ? `${keep.title} is the easier one to keep.` : `You picked its name for ${won(keep)} of ${list.length} files.`, h("", 0, list.map(c => { const by = picks.get(c.file); return h(".item", 0, h("", 0, h("b", 0, by ? (c.first.by === by ? c.first : c.second).name : c.name)), h("span.far", 0, titles[by] || "No difference")); })), h("p.note", { style: "margin-top:8px" }, "No file was renamed. Sheaf suggests these names when you organise."), h(".acts", 0, btn(`Use ${keep.title}`, () => { d.close(); putToWork(keep.model); }), btn("Choose Another", () => { d.close(); betterNames(); }, true)));
  };
  (async () => {
    try {
      if (!writers.running) { const t = wait("Getting Ollama", "It runs the models on this PC. The comparison starts by itself."); comparing = t; await core.host("getOllama"); await lookWriters(); }
      for (const w of missing) { comparing = wait(`Getting ${w.title}`, "The comparison starts by itself."); await core.ask("getWriter", { model: w.model, only: true }); }
      comparing = wait("Naming a few of your files", `${a.title} first, then ${b.title}. About a minute.`);
      list = (await core.ask("compareWriters", { one: a.model, two: b.model })).choices; comparing = null; if (!d.isConnected) return;
      if (list.length < 2) return face("Nothing to compare", "Your file names are clear already, or these two agree.", h(".acts", 0, btn("Choose One", () => { d.close(); betterNames(); }), btn("Close", () => d.close(), true)));
      one();
    } catch (e) { comparing = null; if (d.isConnected) face("That did not work", e.message, h(".acts", 0, btn("Try Again", () => compareNames(d)), btn("Close", () => d.close(), true))); }
    finally { lookWriters().catch(() => { }); }
  })();
};
const betterNames = () => { const d = card(writers?.chosen ? "Who should write your names?" : "Make the names better", "So far Sheaf names your books by itself. An AI writes clearer ones, on this PC. It works offline afterwards, and never decides what belongs together.", writerRows()); const last = d.querySelector(".acts .btn"); last.textContent = writers?.chosen ? "Done" : "Not Now"; last.onclick = () => { if (!writers?.chosen && !getting) kept.set("plainNames", true); d.close(); };
  const offer = () => { if (!writers || !d.isConnected || state.files < 2 || isSample) return; const gb = rivals().filter(w => !w.here).reduce((n, w) => n + (parseFloat(w.size) || 0), writers.ollama ? 0 : .15), b = btn(gb ? `Compare Two on My Files, ${gb.toFixed(1)} GB` : "Compare Two on My Files", () => compareNames(d), true); b.disabled = !!getting || reading; b.title = "Each names a few of your files. You pick the names you like, without seeing who wrote them."; last.before(b); };
  writers ? offer() : lookWriters().then(offer).catch(() => { }); };

// The first time: pick a folder, watch it gather, open the first book.
let usual = { folders: [] }, isSample = false;
const firstSteps = trying(async () => {
  usual = await core.host("usual").catch(() => usual); const d = h("dialog#welcome", { "aria-label": "Welcome", oncancel: e => e.preventDefault() }), side1 = h(""), total = () => work.total || state.files; let step = 0;
  const end = () => { kept.set("onboarded", true); d.close(); d.remove(); working(); if (at.to === "overview") again(); }, sheaf = gathering(280, 480, () => step === 0 ? 0 : step === 2 ? 1 : .08 + .9 * work.part), head1 = (t, p) => [h("h1", 0, t), h("p", 0, p)];
  const face = f => h("button.drawer", { title: f.path, onclick: () => start([f.path]) }, h("span.fo", 0, icon({ Downloads: "arrow-down", Desktop: "monitor" }[f.name] || "file-text", 20)), f.name);
  const start = trying(async paths => { let n = 0; for (const path of paths) try { await core.ask("add", { path }); n++; } catch (e) { say(e.message); } if (!n) return; await fresh(); core.ask("watch").catch(() => { }); step = 1; gather(); check(true); });
  const folder = () => side1.replaceChildren(...head1("Which folder is the messiest?", "Sheaf reads it and gathers what belongs together. It only looks. Nothing moves until you say so."), h(".drawers", 0, usual.folders.map(face)), h(".links", 0, link("Another Folder", () => chooseFolders(start)), usual.sample && link("Try a Sample Folder First", trying(() => core.host("sample")))), h(".last", 0, h("span", { style: "display:flex;gap:8px;align-items:center" }, icon("shield-check", 16), "Your files never leave this PC. No account."), link("Not Now", end)));
  const gather = () => {
    const line = h("p"), books = h(".books-in"), hits = h("small", 0, "Names work already. The words inside follow as files are read."), find = h("input", { placeholder: "passport, rent agreement, resume", "aria-label": "Find a file", oninput: trying(async () => { const q = find.value.trim(); if (q.length < 2) return hits.textContent = ""; const { files } = await core.ask("search", { text: q }); hits.replaceChildren(...(files.length ? [link(files[0].name, () => core.host("open", files[0].file))] : ["Nothing yet. More is read every second."])); }) });
    side1.replaceChildren(h("h1", 0, "Gathering your files"), line, books, h(".findnow", 0, h("b", 0, "Need a file now? Find it here"), find, hits), h(".last", 0, usual.sample && !isSample ? link("Look Round a Sample Meanwhile", trying(() => core.host("sample"))) : h("span"), btn("Carry On in Sheaf", end, true)));
    const tick = setInterval(() => { if (!d.isConnected || step !== 1) return clearInterval(tick); line.textContent = work.step === 0 ? "Getting started." : work.step === 2 ? `${count(work.done)} of ${count(total())} read. You can keep using your PC.` : work.step === 4 ? `All ${count(total())} read. Naming your books.` : `All ${count(total())} read. Finding what belongs together.`; const l = state.collections.slice(0, 5); if (books.children.length !== l.length + (l.length < 5)) books.replaceChildren(...l.map(c => book(c, { w: 78 })), ...(l.length < 5 ? [h(".next-book")] : [])); if (!reading && work.ended) { clearInterval(tick); setTimeout(() => { if (d.isConnected) { step = 2; first(); } }, 1400); } }, 200);
  };
  const first = async () => {
    const l = state.collections, c = l[0]; await lookWriters().catch(() => { });
    if (!c) return side1.replaceChildren(...head1("Your files are read", "Nothing here belongs together strongly enough to make a book yet. You can search everything."), h(".last", 0, h("span"), btn("Start Using Sheaf", end)));
    const { files } = await core.ask("collection", { collection: c.id });
    side1.replaceChildren(...head1(l.length === 1 ? "Your first book" : `Your first ${l.length} books`, `${count(state.files - state.loose)} of ${many(state.files, "file")} gathered.${l.length > 1 ? " Here is the biggest one." : ""}`), h("", { style: "display:flex;align-items:center;gap:24px;margin-top:24px" }, book(c, { w: 124, stamped: true }), h("", { style: "display:grid;gap:9px;font-size:15px;min-width:0" }, files.slice(0, 3).map(f => h("span", { style: "overflow:hidden;text-overflow:ellipsis;white-space:nowrap" }, f.name)), files.length > 3 && h("span", { style: "color:var(--soft)" }, `and ${files.length - 3} more`))),
      writers?.chosen || isSample ? "" : h(".green", 0, h("p", 0, "Sheaf chose these names by itself. An AI can write better ones."), btn("Better Names", () => { end(); betterNames(); }, true, true)), h(".last", 0, h("span", 0, "Nothing on your PC has moved."), btn("Show Me Everything", () => { end(); go({ to: "overview" }); }, true), btn("Open This Book", () => { end(); go({ to: "book", id: c.id }); })));
  };
  d.append(sheaf, side1); document.body.append(d); d.showModal(); folder(); d.takeDrop = start; d.startWith = start;
  if (isSample) { const { path } = await core.host("sample"); start([path]); }
});

// A report goes on the clipboard and an empty page opens at GitHub, which sees it only once the person pastes and sends it.
let about = {};
const problem = trying(async () => {
  about = await core.host("about"); const title = h("input.box", { placeholder: "Short title, like “Search stops when I type”", "aria-label": "Title" }), what = h("textarea.box", { rows: 4, placeholder: "What were you doing, and what happened?", "aria-label": "What happened", style: "height:auto;padding:8px 12px" }), out = h("pre.report");
  const text = () => `**${title.value.trim() || "A problem"}**\n\n### What happened\n${what.value.trim() || "(please say what you were doing)"}\n\n### About this PC\n- Sheaf ${about.version} for Windows\n- ${about.system}, ${about.cores} threads\n- Library: ${count(state.files)} files, ${count(state.collections.length)} collections${about.why ? `\n\n### Why the core stopped\n\`\`\`\n${about.why}\n\`\`\`` : ""}`;
  const show = () => out.textContent = text(); title.oninput = what.oninput = show; show();
  const d = card("Report a problem", "Sheaf copies this report and opens GitHub. Paste it there, read it, and submit it. Nothing is sent before that, and none of your files are in it.", h("", { style: "display:grid;gap:12px" }, title, what, h("b", 0, "This is the report"), out), [["Copy and Open GitHub", trying(async () => { await navigator.clipboard.writeText(text()); d.close(); await core.host("issue"); })]], true);
});

async function settingsScreen() {
  about = await core.host("about").catch(() => ({}));
  const s = await core.ask("settings"), set = trying(async (key, on, then) => { await core.ask("set", { key, on }); then(); }), turn = (key, t, a, then) => h("label.item", 0, h("", 0, h("b", 0, t), h("small", 0, a)), h("input", { type: "checkbox", checked: s[key], onchange: e => set(key, e.target.checked, then) })), mine = (key, d, t, a, then) => h("label.item", 0, h("", 0, h("b", 0, t), h("small", 0, a)), h("input", { type: "checkbox", checked: kept.get(key, d), onchange: e => { kept.set(key, e.target.checked); then(e.target.checked); } }));
  const out = trying(async (folders, types) => { await core.ask("leaveOut", { folders, types }); await again(); check(true); }), part = (t, ...k) => h("section.set", 0, h("h2", 0, t), k), words = p => p.split("/").filter(Boolean).join(" › ");
  const types = h("input.box", { value: s.types.join(" "), placeholder: "exe zip iso", "aria-label": "Kinds of file to leave out", onchange: e => out(s.leftOut, e.target.value.split(/[\s,]+/).filter(Boolean)) });
  return [head("Settings", ""), h(".in", 0, h(".narrow", 0,
    part("Better names", h("p", { style: "color:var(--soft);margin-bottom:4px" }, "An AI on this PC can write clearer names for books and files. It never decides what belongs together."), writerRows(), writers?.chosen && btn("Name Collections Again", trying(async () => { tellGetting("", 0); getting = { model: writers.chosen, text: "Writing better names", done: 0 }; working(); try { state = await core.ask("betterNames"); } finally { getting = null; working(); } go({ to: "shelf" }); }), true)),
    part("Folders", state.folders.map(f => h(".item", 0, h("", 0, h("b", 0, f.name), h("small", 0, words(f.path))), h("span.far", 0, many(f.files, "file")), btn("Remove", () => letGo(f), true, true))), btn("Add Folder", add)),
    part("Left out", s.leftOut.map(p => h(".item", 0, h("", 0, h("b", 0, p.split("/").pop()), h("small", 0, words(p))), btn("Read It Again", () => out(s.leftOut.filter(x => x !== p), s.types), true, true))), h("label", { style: "display:grid;gap:6px;margin-top:12px" }, "Kinds of file to leave out", types), s.skipped > 0 && h("p.note", { style: "margin-top:8px" }, `${many(s.skipped, "software folder")} left alone as well.`)),
    part("Reading", turn("code", "Leave code files alone", "Code, settings files and what programs keep for themselves", check), turn("projects", "Look inside software projects", "Off, Sheaf passes them by", check), turn("detailed", "More, smaller collections", "Off, collections are broader", trying(async () => { state = await core.ask("sortAgain"); side(); say("Sorted again"); })), h("p.note", { style: "margin-top:8px" }, `${s.readsPDF ? "PDFs are read." : "PDFs are known by name only on this PC."} ${s.readsPictures ? "Windows reads the words in pictures." : ""}`), btn("Read Everything Again", () => sure("Read everything again?", "Your collections and names stay. It takes as long as the first time.", "Read Again", async () => { await core.ask("readAgain"); check(); }), true)),
    part("Window", mine("stays", true, "Keep Sheaf in the corner of the taskbar", "Closing the window leaves Sheaf ready for the quick panel, Ctrl + Alt + Space", on => core.host("stay", null, { on })), h(".item", 0, h("", 0, h("b", 0, "Look")), tabs([["", "As Windows"], ["light", "Light"]], kept.get("look", ""), v => { kept.set("look", v); dress(); again(); })), btn("Show the First Steps Again", firstSteps, true), usual.sample && btn("Open the Sample Library", trying(() => core.host("sample")), true)),
    part("Help", h(".item", 0, h("", 0, h("b", 0, "Something is not right"), h("small", 0, "Sheaf writes a report, you read it and send it yourself")), btn("Report a Problem", problem, true, true)), h(".item", 0, h("", 0, h("b", 0, `This is Sheaf ${about.version || ""}`), h("small", 0, about.store ? "New versions come from the Microsoft Store" : "Sheaf never looks for a new version by itself")), btn("See New Versions", trying(() => core.host("news")), true, true))),
    part("What Sheaf learned", s.lessons.length ? [s.lessons.map(l => h(".item", 0, h("", 0, h("b", 0, l.text)), btn("Forget", trying(async () => { await core.ask("forget", { lesson: l.id }); again(); }), true, true))), btn("Forget Everything", () => sure("Forget everything Sheaf learned?", "Your files and collections stay as they are.", "Forget", async () => { await core.ask("forget"); again(); }), true)] : h("p", { style: "color:var(--soft)" }, "Nothing yet. Put two papers of one kind in a collection, and the next one goes there too."))))];
}
