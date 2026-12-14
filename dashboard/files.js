/* Fase 4 - token per dispositivo + pannello File. Va caricato PRIMA dello script principale. */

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
  let dev = null, root = "", path = "", roots = [], items = [], loaded = false, note = "";
  const el = () => document.getElementById("files");
  const enc = encodeURIComponent;
  const join = (a, b) => a ? a + "/" + b : b;
  const parts = () => path ? path.split("/") : [];
  const sz = b => b == null ? "" : b < 1024 ? b + " B" : b < 1048576 ? (b / 1024).toFixed(0) + " KB"
    : b < 1073741824 ? (b / 1048576).toFixed(1) + " MB" : (b / 1073741824).toFixed(2) + " GB";

  const style = document.createElement("style");
  style.textContent = `
    #files { margin-top: 16px; }
    .ftable { width: 100%; border-collapse: collapse; font-size: 14px; }
    .ftable td { padding: 7px 6px; border-top: 1px solid var(--line); }
    .ftable td.n { color: var(--muted); text-align: right; white-space: nowrap; font-variant-numeric: tabular-nums; }
    .fbtn, .flink { font: inherit; cursor: pointer; border-radius: 8px; }
    .fbtn { padding: 6px 12px; border: 1px solid var(--line); background: var(--panel); color: var(--ink); }
    .fbtn:hover { border-color: var(--ok); }
    .flink { border: 0; background: none; color: var(--ink); padding: 0; text-align: left; }
    .flink:hover { color: var(--ok); text-decoration: underline; }
    .fbar { display: flex; flex-wrap: wrap; gap: 8px 12px; align-items: center; margin-bottom: 10px; }
    .fbar select { font: inherit; padding: 5px 8px; border-radius: 8px; border: 1px solid var(--line); background: var(--panel); color: var(--ink); }
    .fcrumb { color: var(--muted); font-size: 14px; flex: 1; min-width: 0; }
    .fnote { margin: 10px 0 0; font-size: 13px; color: var(--muted); }
    .fnote.err { color: var(--crit); }
    @media (max-width: 760px) { .ftable .hide-s { display: none; } }`;
  document.head.appendChild(style);

  async function api(url, opts = {}) {
    const r = await fetch(`http://${dev.host}:${PORT}${url}`, { ...opts, headers: { ...Auth.headers(dev.id), ...(opts.headers || {}) } });
    if (!r.ok) {
      let m = r.statusText || "Errore " + r.status;
      try { m = (await r.json()).detail || m; } catch {}
      throw new Error(m);
    }
    return r;
  }

  function draw(err) {
    const p = parts();
    const crumb = [`<button class="flink" onclick="Files.go(-1)">${esc(root)}</button>`]
      .concat(p.map((n, i) => `<button class="flink" onclick="Files.go(${i})">${esc(n)}</button>`)).join(" / ");
    const up = p.length ? `<tr><td colspan="4"><button class="flink" onclick="Files.go(${p.length - 2})">⬆ cartella superiore</button></td></tr>` : "";
    const rows = items.map((f, i) => `<tr>
      <td>${f.is_dir ? `📁 <button class="flink" onclick="Files.open(${i})"><b>${esc(f.name)}</b></button>` : "📄 " + esc(f.name)}</td>
      <td class="n">${sz(f.size)}</td>
      <td class="n hide-s">${new Date(f.modified * 1000).toLocaleString("it-IT", { dateStyle: "short", timeStyle: "short" })}</td>
      <td class="n">${f.is_dir ? "" : `<button class="fbtn" onclick="Files.download(${i})">Scarica</button>`}</td></tr>`).join("");
    const opts = roots.map(r => `<option value="${esc(r.id)}" ${r.id === root ? "selected" : ""}>${esc(r.name)}</option>`).join("");
    const msg = err || note;
    el().innerHTML = `<section class="panel"><h3>File <span>${esc(dev.name)}</span></h3>
      <div class="fbar"><select aria-label="Cartella condivisa" onchange="Files.setRoot(this.value)">${opts}</select>
        <div class="fcrumb">${crumb}</div>
        <button class="fbtn" onclick="document.getElementById('fup').click()">Carica file</button>
        <input id="fup" type="file" multiple hidden onchange="Files.upload(this.files)"></div>
      <table class="ftable"><tbody>${up}${rows || `<tr><td colspan="4" class="fnote">Cartella vuota.</td></tr>`}</tbody></table>
      ${msg ? `<p class="fnote ${err ? "err" : ""}" role="status">${esc(msg)}</p>` : ""}</section>`;
    note = "";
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

  return {
    /* chiamata da render(): si reinizializza solo al cambio di dispositivo o al primo "online" */
    show(d, status) {
      if (!d.agent) { el().innerHTML = ""; dev = null; return; }
      if (!dev || dev.id !== d.id) { dev = d; root = ""; path = ""; roots = []; items = []; loaded = false; el().innerHTML = ""; }
      if (status === "online" && !loaded) { loaded = true; init(); }
    },
    setRoot(r) { root = r; path = ""; list(); },
    open(i) { path = join(path, items[i].name); list(); },
    go(n) { path = n < 0 ? "" : parts().slice(0, n + 1).join("/"); list(); },
    async download(i) {
      const f = items[i];
      try {
        const b = await (await api(`/files/download?root=${enc(root)}&path=${enc(join(path, f.name))}`)).blob();
        const a = document.createElement("a");
        a.href = URL.createObjectURL(b); a.download = f.name; a.click();
        setTimeout(() => URL.revokeObjectURL(a.href), 10000);
      } catch (e) { draw(e.message); }
    },
    async upload(fileList) {
      const done = [];
      for (const f of fileList) {
        const send = ow => api(`/files/upload?root=${enc(root)}&path=${enc(path)}&name=${enc(f.name)}&overwrite=${ow}`, { method: "PUT", body: f });
        try {
          try { await send(false); }
          catch (e) {
            if (!/Esiste gia/.test(e.message) || !confirm(`"${f.name}" esiste già. Sovrascrivere?`)) throw e;
            await send(true);
          }
          done.push(f.name);
        } catch (e) { note = `Caricamento di "${f.name}" non riuscito: ${e.message}`; break; }
      }
      if (done.length && !note) note = `Caricati: ${done.join(", ")}`;
      list();
    },
  };
})();
