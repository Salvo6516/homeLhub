/* Pannello Multimedia. Va caricato dopo files.js (usa Auth) e prima dello script principale (PORT esiste quando serve).
   Si aggiorna da solo ogni 2 secondi finche' la pagina del dispositivo e' aperta e il dispositivo e' online.
   Il pannello viene costruito una volta e poi aggiornato sul posto: il cursore del volume non salta mentre lo muovi.
   Titoli e nomi dei lettori arrivano dal dispositivo: si scrivono sempre con textContent, mai con innerHTML. */

const Media = (() => {
  let dev = null, active = false, run = 0, built = false, lastInput = 0;
  const el = () => document.getElementById("media");
  const $ = id => document.getElementById(id);
  const fmt = s => s == null ? "" : Math.floor(s / 60) + ":" + String(Math.floor(s % 60)).padStart(2, "0");
  const svg = d => `<svg viewBox="0 0 24 24" aria-hidden="true"><path fill="currentColor" d="${d}"/></svg>`;
  const ICON = {
    play: svg("M8 5v14l11-7z"),
    pause: svg("M6 5h4v14H6zm8 0h4v14h-4z"),
    prev: svg("M6 6h2v12H6zm3.5 6L18 18V6z"),
    next: svg("M16 6h2v12h-2zM6 18l8.5-6L6 6z"),
    vol: svg("M3 9v6h4l5 5V4L7 9zm13.5 3A4.5 4.5 0 0 0 14 8v8a4.5 4.5 0 0 0 2.5-4zM14 3.2v2.1a7 7 0 0 1 0 13.4v2.1a9 9 0 0 0 0-17.6z"),
  };

  const style = document.createElement("style");
  style.textContent = `
    #media { margin-top: 16px; }
    #media [hidden] { display: none !important; }
    .mtop { display: flex; align-items: center; gap: 18px; flex-wrap: wrap; }
    .mtxt { flex: 1; min-width: 180px; }
    .mtxt b { display: block; font-size: 18px; font-weight: 600; color: var(--fg-glow); overflow-wrap: anywhere; }
    .mtxt small { display: block; margin-top: 3px; color: var(--muted); font-size: 13px; overflow-wrap: anywhere; }
    .mctl { display: flex; align-items: center; gap: 8px; }
    .mbtn { width: 40px; height: 40px; display: grid; place-items: center; padding: 0; cursor: pointer; border-radius: 50%;
      border: 1px solid var(--line); background: rgba(255, 255, 255, .05); color: var(--ink); }
    .mbtn svg { width: 20px; height: 20px; }
    .mbtn:hover:not(:disabled) { border-color: var(--hue); color: var(--fg-glow); }
    .mbtn:disabled { opacity: .35; cursor: default; }
    .mbtn.main { width: 48px; height: 48px; background: color-mix(in srgb, var(--hue) 40%, transparent); border-color: var(--hue); color: var(--fg-glow); }
    .mbtn.main svg { width: 24px; height: 24px; }
    .mbtn[aria-pressed="true"] { color: var(--crit); border-color: var(--crit); }
    #m-prog { margin-top: 16px; }
    #m-prog .row { margin: 6px 0 0; }
    .mvol { display: flex; align-items: center; gap: 12px; margin-top: 16px; }
    .mvol input[type=range] { flex: 1; min-width: 0; accent-color: var(--hue); }
    .mvol .num { width: 42px; text-align: right; color: var(--muted); font-size: 13px; }`;
  document.head.appendChild(style);

  async function call(D, url, opts = {}) {
    const r = await fetch(`http://${D.host}:${PORT}${url}`, {
      ...opts, cache: "no-store", signal: AbortSignal.timeout(4000), headers: Auth.headers(D.id),
    });
    if (!r.ok) {
      let m = r.statusText || "Errore " + r.status;
      try { m = (await r.json()).detail || m; } catch {}
      throw new Error(m);
    }
    return r.json();
  }

  function note(msg, err) {
    const n = $("m-note");
    if (!n) return;
    n.textContent = msg || "";
    n.className = "fnote" + (err ? " err" : "");
    n.hidden = !msg;
  }

  function build() {
    if (built) return;
    built = true;
    el().innerHTML = `<section class="panel"><h3>Multimedia <span id="m-player"></span></h3>
      <div class="mtop">
        <div class="mtxt"><b id="m-title">…</b><small id="m-sub"></small></div>
        <div class="mctl" id="m-ctl">
          <button class="mbtn" id="m-prev" aria-label="Brano precedente">${ICON.prev}</button>
          <button class="mbtn main" id="m-pp" aria-label="Riproduci">${ICON.play}</button>
          <button class="mbtn" id="m-next" aria-label="Brano successivo">${ICON.next}</button>
        </div>
      </div>
      <div id="m-prog" hidden>
        <div class="bar" role="progressbar" aria-label="Avanzamento del brano" aria-valuemin="0" aria-valuemax="100"><i style="width:0%;background:var(--hue)"></i></div>
        <div class="row"><span class="num" id="m-pos"></span><span class="num" id="m-len"></span></div>
      </div>
      <div class="mvol" id="m-volrow" hidden>
        <button class="mbtn" id="m-mute" aria-label="Disattiva audio" aria-pressed="false">${ICON.vol}</button>
        <input type="range" id="m-vol" min="0" max="100" step="1" aria-label="Volume">
        <span class="num" id="m-volv"></span>
      </div>
      <p class="fnote" id="m-note" hidden></p></section>`;
    $("m-prev").onclick = () => send("previous");
    $("m-next").onclick = () => send("next");
    $("m-pp").onclick = () => send("toggle");
    $("m-mute").onclick = () => send("mute");
    const v = $("m-vol");
    v.oninput = () => { lastInput = Date.now(); $("m-volv").textContent = v.value + "%"; };
    v.onchange = () => { lastInput = Date.now(); send("volume", v.value); };
  }

  function update(s) {
    const can = s.can || {};
    const playing = s.state === "playing";
    $("m-title").textContent = s.available ? (s.title || "Senza titolo") : "Nessun lettore attivo";
    $("m-sub").textContent = s.available ? [s.artist, s.album].filter(Boolean).join(" · ") : (s.reason || "");
    $("m-player").textContent = s.player || "";

    const pp = $("m-pp");
    pp.innerHTML = playing ? ICON.pause : ICON.play;
    pp.setAttribute("aria-label", playing ? "Pausa" : "Riproduci");
    pp.disabled = !can.play_pause;
    $("m-prev").disabled = !can.previous;
    $("m-next").disabled = !can.next;
    $("m-ctl").hidden = !(can.play_pause || can.previous || can.next);

    const hasLen = s.available && s.length_s > 0;
    $("m-prog").hidden = !hasLen;
    if (hasLen) {
      const p = Math.max(0, Math.min(100, (s.position_s || 0) / s.length_s * 100));
      const bar = $("m-prog").querySelector(".bar");
      bar.setAttribute("aria-valuenow", p.toFixed(0));
      bar.firstElementChild.style.width = p + "%";
      $("m-pos").textContent = fmt(s.position_s);
      $("m-len").textContent = fmt(s.length_s);
    }

    $("m-volrow").hidden = !can.volume;
    if (can.volume && Date.now() - lastInput > 3000) {   // non toccare il cursore mentre lo si usa
      $("m-vol").value = s.volume_percent ?? 0;
      $("m-volv").textContent = (s.volume_percent ?? 0) + "%";
    }
    $("m-mute").hidden = !can.mute;
    $("m-mute").setAttribute("aria-pressed", s.muted ? "true" : "false");
    $("m-mute").setAttribute("aria-label", s.muted ? "Riattiva audio" : "Disattiva audio");
  }

  async function refresh() {
    const D = dev;
    try {
      const s = await call(D, "/media/status");
      if (D !== dev) return;
      build(); update(s); note("");
    } catch (e) {
      if (D !== dev) return;
      build();
      note(/^(Not Found|Non trovato)$/.test(e.message)
        ? "L'agent di questo dispositivo non ha ancora i controlli multimediali: aggiornalo e riavvialo."
        : "Controlli multimediali non disponibili: " + e.message, true);
    }
  }

  async function send(action, value) {
    const D = dev;
    try {
      await call(D, `/media/command?action=${action}` + (value != null ? `&value=${encodeURIComponent(value)}` : ""), { method: "POST" });
      if (D === dev) { note(""); await refresh(); }
    } catch (e) { if (D === dev) note(e.message, true); }
  }

  function start() {
    active = true;
    const my = ++run;
    (async () => {
      while (my === run) {
        await refresh();
        await new Promise(r => setTimeout(r, 2000));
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
      const want = d.agent && status === "online";
      if (!want) { if (active) stop(); dev = null; return; }
      if (!dev || dev.id !== d.id) { stop(); dev = d; }
      if (!active) start();
    },
  };
})();
