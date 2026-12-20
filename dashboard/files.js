/* Token per dispositivo + pannello File. Va caricato PRIMA dello script principale. */

const Auth = {
  get(id) { try { return localStorage.getItem("omni.token." + id) || ""; } catch { return ""; } },
  headers(id) { const t = Auth.get(id); return t ? { Authorization: "Bearer " + t } : {}; },
  save(id) {
    const v = document.getElementById("tok").value.trim();
    if (!v) return;
    try { localStorage.setItem("omni.token." + id, v); } catch {}
    location.reload();
  },
  box(d) {
    return `<div class="empty"><b>Serve il token di ${esc(d.name)}</b>
      L'agent ha rifiutato la richiesta. Incolla il token stampato all'avvio dell'agent
      o salvato in <code>agent/agent_config.json</code>.<br><br>
      <input id="tok" type="password" autocomplete="off" spellcheck="false" aria-label="Token"
        style="width:min(360px,80%);padding:8px 10px;border-radius:8px;border:1px solid var(--line);background:var(--bg);color:var(--ink)">
      <button class="fbtn" onclick="Auth.save('${esc(d.id)}')">Salva token</button></div>`;
  },
};

const Files = (() => {
  let dev = null, root = "", path = "", roots = [], items = [], loaded = false, note = "", tid = 0, bound = false;
  const tasks = [];
  const el = () => document.getElementById("files");
  const enc = encodeURIComponent;
  const join = (a, b) => a ? a + "/" + b : b;
  const parts = () => path ? path.split("/") : [];
  const sz = b => b == null ? "" : b < 1024 ? b + " B" : b < 1048576 ? (b / 1024).toFixed(0) + " KB"
    : b < 1073741824 ? (b / 1048576).toFixed(1) + " MB" : (b / 1073741824).toFixed(2) + " GB";

  /* icone: cartella oppure etichetta con l'estensione, colorata per categoria */
  const KINDS = { img: "png jpg jpeg gif webp svg heic bmp avif", vid: "mp4 mkv mov avi webm", aud: "mp3 flac wav ogg m4a opus",
    zip: "zip rar 7z tar gz xz zst bz2", doc: "pdf doc docx odt txt md rtf xls xlsx ods ppt pptx csv epub",
    code: "py js ts html css json sh java c cpp rs go yml yaml toml xml" };
  const KIND_OF = {};
  for (const k in KINDS) KINDS[k].split(" ").forEach(e => KIND_OF[e] = k);
  const icon = f => {
    if (f.is_dir) return `<svg class="fi-dir" viewBox="0 0 24 24" aria-hidden="true"><path fill="currentColor" d="M3 6.5A1.5 1.5 0 0 1 4.5 5H9l2 2h8.5A1.5 1.5 0 0 1 21 8.5v9a1.5 1.5 0 0 1-1.5 1.5h-15A1.5 1.5 0 0 1 3 17.5z"/></svg>`;
    const ext = f.name.includes(".") && !f.name.startsWith(".") ? f.name.split(".").pop().toLowerCase() : "";
    return `<span class="fi k-${KIND_OF[ext] || "x"}" aria-hidden="true">${esc(ext.slice(0, 4).toUpperCase() || "·")}</span>`;
  };

  const style = document.createElement("style");
  style.textContent = `
    #files { margin-top: 16px; }
    #files.drag section.panel { outline: 2px dashed var(--hue); outline-offset: -2px; }
    .ftable { width: 100%; border-collapse: collapse; font-size: 14px; }
    .ftable td { padding: 7px 6px; border-top: 1px solid var(--line); vertical-align: middle; }
    .ftable td.n { color: var(--muted); text-align: right; white-space: nowrap; font-variant-numeric: tabular-nums; }
    .fbtn, .flink { font: inherit; cursor: pointer; border-radius: 12px; }
    .fbtn { padding: 6px 14px; border: 1px solid var(--line); background: rgba(255, 255, 255, .05); color: var(--ink); }
    .fbtn:hover { border-color: var(--hue); color: var(--fg-glow); }
    .flink { border: 0; background: none; color: var(--ink); padding: 0; text-align: left; }
    .flink:hover { color: var(--hue); text-decoration: underline; }
    .fbar { display: flex; flex-wrap: wrap; gap: 8px 12px; align-items: center; margin-bottom: 10px; }
    .fbar select { font: inherit; padding: 6px 30px 6px 14px; border-radius: 12px; border: 1px solid var(--line); color: var(--ink); cursor: pointer;
      appearance: none; -webkit-appearance: none;
      background: rgba(255, 255, 255, .05) url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='10' height='6'%3E%3Cpath d='M1 1l4 4 4-4' fill='none' stroke='%23a8a38b' stroke-width='1.5' stroke-linecap='round'/%3E%3C/svg%3E") no-repeat right 12px center; }
    .fbar select:hover { border-color: var(--hue); color: var(--fg-glow); }
    .fbar select option { background: #2b2826; color: var(--fg-main); }
    .fcrumb { color: var(--muted); font-size: 14px; flex: 1; min-width: 0; }
    .fnote { margin: 10px 0 0; font-size: 13px; color: var(--muted); }
    .fnote.err { color: var(--crit); }
    .fi, .fi-dir { margin-right: 10px; vertical-align: middle; }
    .fi { display: inline-grid; place-items: center; width: 34px; height: 22px; border-radius: 5px; font-size: 10px; font-weight: 600; background: var(--track); color: var(--muted); }
    .fi-dir { width: 34px; height: 22px; color: var(--hue); }
    .k-img, .k-vid, .k-aud { color: var(--hue); }
    .k-zip { color: var(--warn); }
    .k-doc { color: var(--fg-main); }
    .k-code { color: var(--online); }
    #ftrans:empty { display: none; }
    #ftrans { margin-bottom: 14px; padding: 12px 16px; background: rgba(255, 255, 255, .05); border: 1px solid var(--line); border-radius: 16px; }
    .ft + .ft { margin-top: 12px; padding-top: 12px; border-top: 1px solid var(--line); }
    .ft .row { margin: 0 0 6px; }
    .ft.err .row span:first-child { color: var(--crit); }
    @media (max-width: 760px) { .ftable .hide-s { display: none; } }`;
  document.head.appendChild(style);

  async function api(url, opts = {}, D = dev) {
    const r = await fetch(`http://${D.host}:${PORT}${url}`, { ...opts, headers: { ...Auth.headers(D.id), ...(opts.headers || {}) } });
    if (!r.ok) {
      let m = r.statusText || "Errore " + r.status;
      try { m = (await r.json()).detail || m; } catch {}
      throw new Error(m);
    }
    return r;
  }

  /* ---- trasferimenti in corso ---- */
  function drawTrans() {
    const e = document.getElementById("ftrans");
    if (!e) return;
    e.innerHTML = tasks.map(t => {
      const p = t.total ? Math.min(100, t.done / t.total * 100) : 0;
      const right = t.err ? `<button class="flink" onclick="Files.dismiss(${t.id})">chiudi</button>`
        : t.fin ? "completato" : sz(t.done) + (t.total ? " / " + sz(t.total) : "");
      return `<div class="ft ${t.err ? "err" : ""}"><div class="row"><span>${t.kind} · ${esc(t.name)}</span><span class="num">${right}</span></div>
        ${t.err ? `<p class="fnote err">${esc(t.err)}</p>`
          : `<div class="bar" role="progressbar" aria-valuenow="${p.toFixed(0)}" aria-valuemin="0" aria-valuemax="100"><i style="width:${t.fin ? 100 : p}%;background:${t.fin ? "var(--online)" : "var(--hue)"}"></i></div>`}</div>`;
    }).join("");
  }
  const addTask = (kind, name, total) => { const t = { id: ++tid, kind, name, done: 0, total: total || 0, fin: false, err: "" }; tasks.push(t); drawTrans(); return t; };
  const dismiss = id => { const i = tasks.findIndex(t => t.id === id); if (i >= 0) tasks.splice(i, 1); drawTrans(); };
  const finish = t => { t.fin = true; drawTrans(); setTimeout(() => dismiss(t.id), 4000); };
  const fail = (t, m) => { t.err = m; drawTrans(); };

  /* ---- pannello ---- */
  function draw(err) {
    const p = parts();
    const crumb = [`<button class="flink" onclick="Files.go(-1)">${esc(root)}</button>`]
      .concat(p.map((n, i) => `<button class="flink" onclick="Files.go(${i})">${esc(n)}</button>`)).join(" / ");
    const up = p.length ? `<tr><td colspan="4"><button class="flink" onclick="Files.go(${p.length - 2})">⬆ cartella superiore</button></td></tr>` : "";
    const rows = items.map((f, i) => `<tr>
      <td>${icon(f)}${f.is_dir ? `<button class="flink" onclick="Files.open(${i})"><b>${esc(f.name)}</b></button>` : esc(f.name)}</td>
      <td class="n">${sz(f.size)}</td>
      <td class="n hide-s">${new Date(f.modified * 1000).toLocaleString("it-IT", { dateStyle: "short", timeStyle: "short" })}</td>
      <td class="n">${f.is_dir ? "" : `<button class="fbtn" onclick="Files.download(${i})">Scarica</button>`}</td></tr>`).join("");
    const opts = roots.map(r => `<option value="${esc(r.id)}" ${r.id === root ? "selected" : ""}>${esc(r.name)}</option>`).join("");
    const msg = err || note;
    el().innerHTML = `<section class="panel"><h3>File <span>${esc(dev.name)}</span></h3>
      <div class="fbar"><select aria-label="Cartella condivisa" onchange="Files.setRoot(this.value)">${opts}</select>
        <div class="fcrumb">${crumb}</div>
        <button class="fbtn" onclick="Files.refresh()">Aggiorna</button>
        <button class="fbtn" onclick="document.getElementById('fup').click()">Carica file</button>
        <input id="fup" type="file" multiple hidden onchange="Files.pick(this)"></div>
      <div id="ftrans"></div>
      <table class="ftable"><tbody>${up}${rows || `<tr><td colspan="4" class="fnote">Cartella vuota. Trascina qui i file per caricarli.</td></tr>`}</tbody></table>
      ${msg ? `<p class="fnote ${err ? "err" : ""}" role="status">${esc(msg)}</p>` : ""}</section>`;
    note = "";
    drawTrans();
  }

  async function list() {
    try {
      const j = await (await api(`/files/list?root=${enc(root)}&path=${enc(path)}`)).json();
      items = j.items; path = j.path; draw();
    } catch (e) { draw(e.message); }
  }

  async function init() {
    try {
      roots = await (await api("/files/roots")).json();
      root = roots[0] ? roots[0].id : "";
      if (!root) return draw("Nessuna cartella condivisa: aggiungila in agent_config.json.");
      list();
    } catch (e) { loaded = false; el().innerHTML = `<p class="fnote err">File non disponibili: ${esc(e.message)}</p>`; }
  }

  /* ---- upload con avanzamento (XMLHttpRequest: fetch non misura l'invio) ---- */
  function put(D, url, file, t) {
    return new Promise((res, rej) => {
      const x = new XMLHttpRequest();
      x.open("PUT", `http://${D.host}:${PORT}${url}`);
      const h = Auth.headers(D.id);
      for (const k in h) x.setRequestHeader(k, h[k]);
      x.upload.onprogress = e => { if (e.lengthComputable) { t.done = e.loaded; t.total = e.total; drawTrans(); } };
      x.onload = () => {
        if (x.status < 300) return res();
        let m = x.statusText || "Errore " + x.status;
        try { m = JSON.parse(x.responseText).detail || m; } catch {}
        rej(new Error(m));
      };
      x.onerror = () => rej(new Error("Connessione interrotta: il file potrebbe superare il limite di dimensione"));
      x.send(file);
    });
  }

  async function upload(fileList, skippedDirs = 0) {
    const D = dev, R = root, P = path;
    if (skippedDirs) note = skippedDirs === 1 ? "Una cartella ignorata: si caricano solo file." : skippedDirs + " cartelle ignorate: si caricano solo file.";
    const url = (f, ow) => `/files/upload?root=${enc(R)}&path=${enc(P)}&name=${enc(f.name)}&overwrite=${ow}`;
    for (const f of fileList) {
      const t = addTask("Carica", f.name, f.size);
      try {
        try { await put(D, url(f, false), f, t); }
        catch (e) {
          if (!/Esiste gia/.test(e.message) || !confirm(`"${f.name}" esiste già. Sovrascrivere?`)) throw e;
          t.done = 0; drawTrans();
          await put(D, url(f, true), f, t);
        }
        finish(t);
      } catch (e) { fail(t, e.message); }
    }
    if (dev === D) list();
  }

  /* ---- trascinamento: i listener stanno su #files, che il polling non ridisegna ---- */
  function bind() {
    if (bound) return;
    bound = true;
    const e = el(), hasFiles = ev => [...(ev.dataTransfer?.types || [])].includes("Files");
    ["dragenter", "dragover"].forEach(n => e.addEventListener(n, ev => { if (hasFiles(ev)) { ev.preventDefault(); e.classList.add("drag"); } }));
    e.addEventListener("dragleave", ev => { if (!e.contains(ev.relatedTarget)) e.classList.remove("drag"); });
    e.addEventListener("drop", ev => {
      if (!hasFiles(ev)) return;
      ev.preventDefault(); e.classList.remove("drag");
      if (!dev || !root) return;
      const all = [...ev.dataTransfer.items].filter(i => i.kind === "file");
      const files = all.filter(i => !i.webkitGetAsEntry?.()?.isDirectory).map(i => i.getAsFile());
      upload(files, all.length - files.length);
    });
  }

  return {
    /* chiamata da render(): si reinizializza solo al cambio di dispositivo o al primo "online" */
    show(d, status) {
      if (!d.agent) { el().innerHTML = ""; dev = null; return; }
      bind();
      if (!dev || dev.id !== d.id) { dev = d; root = ""; path = ""; roots = []; items = []; loaded = false; el().innerHTML = ""; }
      if (status === "online" && !loaded) { loaded = true; init(); }
    },
    setRoot(r) { root = r; path = ""; list(); },
    open(i) { path = join(path, items[i].name); list(); },
    go(n) { path = n < 0 ? "" : parts().slice(0, n + 1).join("/"); list(); },
    refresh() { list(); },
    dismiss,
    pick(input) { const fl = [...input.files]; input.value = ""; upload(fl); },
    async download(i) {
      const f = items[i], D = dev, t = addTask("Scarica", f.name, f.size);
      try {
        const r = await api(`/files/download?root=${enc(root)}&path=${enc(join(path, f.name))}`, {}, D);
        t.total = +r.headers.get("Content-Length") || f.size || 0;
        const rd = r.body.getReader(), chunks = [];
        for (;;) {
          const { done, value } = await rd.read();
          if (done) break;
          chunks.push(value); t.done += value.length; drawTrans();
        }
        const a = document.createElement("a");
        a.href = URL.createObjectURL(new Blob(chunks)); a.download = f.name; a.click();
        setTimeout(() => URL.revokeObjectURL(a.href), 10000);
        finish(t);
      } catch (e) { fail(t, e.message); }
    },
  };
})();
