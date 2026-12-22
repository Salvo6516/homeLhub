/* Pannello Notifiche (solo telefoni Android). Va caricato dopo files.js (usa Auth) e prima dello script principale.
   Si aggiorna ogni 4 secondi finche' la pagina del dispositivo e' aperta e il dispositivo e' online.
   Testi e nomi delle app arrivano dal telefono: si scrivono sempre con textContent, mai con innerHTML. */

const Notif = (() => {
  let dev = null, active = false, run = 0, built = false;
  const el = () => document.getElementById("notif");
  const $ = id => document.getElementById(id);

  const style = document.createElement("style");
  style.textContent = `
    #notif { margin-top: 16px; }
    #n-list { max-height: 420px; overflow-y: auto; }
    .n-item { padding: 10px 0; border-top: 1px solid var(--line); }
    .n-item:first-child { border-top: 0; padding-top: 0; }
    .n-top { display: flex; justify-content: space-between; gap: 12px; font-size: 12px; color: var(--muted); }
    .n-top b { color: var(--hue); font-weight: 600; }
    .n-title { display: block; margin-top: 3px; font-size: 15px; color: var(--fg-glow); overflow-wrap: anywhere; }
    .n-text { display: block; margin-top: 2px; font-size: 13px; color: var(--muted); overflow-wrap: anywhere; white-space: pre-wrap; }`;
  document.head.appendChild(style);

  const when = ms => {
    const d = new Date(ms), now = new Date();
    const t = d.toLocaleTimeString("it-IT", { hour: "2-digit", minute: "2-digit" });
    return d.toDateString() === now.toDateString() ? t : d.toLocaleDateString("it-IT", { day: "numeric", month: "short" }) + " " + t;
  };

  function build() {
    if (built) return;
    built = true;
    el().innerHTML = `<section class="panel"><h3>Notifiche <span id="n-meta"></span></h3>
      <div id="n-list"></div><p class="fnote" id="n-note" hidden></p></section>`;
  }

  function note(msg, err) {
    const n = $("n-note");
    if (!n) return;
    n.textContent = msg || "";
    n.className = "fnote" + (err ? " err" : "");
    n.hidden = !msg;
  }

  function update(s) {
    const items = Array.isArray(s.items) ? s.items : [];
    $("n-meta").textContent = s.available ? `${items.length} · aggiornate ${s.updated_s_ago} s fa` : "";
    const list = $("n-list");
    list.replaceChildren();
    items.forEach(i => {
      const row = document.createElement("div"); row.className = "n-item";
      const top = document.createElement("div"); top.className = "n-top";
      const app = document.createElement("b"); app.textContent = i.app || "";
      const t = document.createElement("span"); t.textContent = i.time ? when(i.time) : "";
      top.append(app, t);
      const title = document.createElement("span"); title.className = "n-title"; title.textContent = i.title || "";
      row.append(top, title);
      if (i.text) { const x = document.createElement("span"); x.className = "n-text"; x.textContent = i.text; row.append(x); }
      list.append(row);
    });
    note(!s.available ? (s.reason || "Notifiche non disponibili.") : items.length ? "" : "Nessuna notifica.");
  }

  async function refresh() {
    const D = dev;
    try {
      const r = await fetch(`http://${D.host}:${PORT}/notifications`, {
        cache: "no-store", signal: AbortSignal.timeout(4000), headers: Auth.headers(D.id),
      });
      if (D !== dev) return;
      if (r.status === 404) { el().innerHTML = ""; built = false; return; }   // agent senza notifiche: niente pannello
      if (!r.ok) throw new Error("Errore " + r.status);
      const s = await r.json();
      if (D !== dev) return;
      build(); update(s);
    } catch (e) {
      if (D !== dev) return;
      build(); note("Notifiche non disponibili: " + e.message, true);
    }
  }

  function start() {
    active = true;
    const my = ++run;
    (async () => {
      while (my === run) {
        await refresh();
        await new Promise(r => setTimeout(r, 4000));
      }
    })();
  }

  function stop() {
    run++; active = false; built = false;
    const e = el();
    if (e) e.innerHTML = "";
  }

  return {
    /* chiamata da render() a ogni lettura: non fa nulla se e' tutto gia' avviato */
    show(d, status) {
      const want = d.agent && status === "online" && /^android/i.test(d.os || "");
      if (!want) { if (active) stop(); dev = null; return; }
      if (!dev || dev.id !== d.id) { stop(); dev = d; }
      if (!active) start();
    },
  };
})();
