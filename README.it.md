# HomeLhub

*[Read in English](README.md)*

Un'app per vedere e controllare i propri dispositivi (Android, Windows e Linux) su qualsiasi rete in cui siano raggiungibili: quella di casa, una VPN come [Tailscale](https://tailscale.com) o WireGuard, un server con IP pubblico.

![La casa su un PC: quattro dispositivi, ognuno con il suo colore e la sua faccina](images/it/home.png)

<p>
<img src="images/it/phone.png" width="24%" alt="La casa su un telefono">
<img src="images/it/status.png" width="24%" alt="Le misure di un dispositivo e i core della CPU">
<img src="images/it/files.png" width="24%" alt="I file di una cartella condivisa">
<img src="images/it/media.png" width="24%" alt="I comandi della musica">
</p>

- **Stato:** CPU, RAM, GPU, dischi, temperatura e batteria, con una faccina che dice come sta
- **File:** sfogliare, cercare, vedere in anteprima, caricare e scaricare, anche trascinando; rinominare, spostare, copiare (anche tra dispositivi) ed eliminare con cestino, solo nelle cartelle in cui lo permetti
- **Multimedia:** ciò che è in riproduzione, play/pausa, avanti, indietro e volume
- **Notifiche:** quelle in arrivo su telefoni e PC
- **Comandi e terminale:** spegnere, riavviare, lanciare i tuoi comandi, aprire un terminale via SSH
- **Moduli:** le funzioni si aggiungono e si tolgono da un marketplace, e si possono scrivere le proprie
- **Aspetto:** dieci palette pronte, ogni colore modificabile
- **Lingua:** italiano e inglese

## Come funziona

Su ogni dispositivo gira un **agent** Python (`agent/`), che risponde solo sugli indirizzi scelti da te, con connessione cifrata e protetta da un token. L'**app** (`app/`, Flutter) si collega agli agent. Nessun server di mezzo, nessun account.

L'agent è già dentro l'app: la stessa installazione può fare da schermo, da dispositivo condiviso o da entrambi.

## Installare

| Sistema | Come |
|---|---|
| Android 10 o successivo | `HomeLhub.apk` dalla pagina Releases |
| Windows | `HomeLhub-Setup.exe` dalla pagina Releases |
| Linux | `HomeLhub-x86_64.AppImage` dalla pagina Releases: rendilo eseguibile e aprilo |
| Arch Linux, compilandola da te | `cd app/linux/arch && makepkg -si` (serve [Flutter](https://docs.flutter.dev/get-started/install)) |
| Server Linux | `homelhub-agent.pyz` dalla pagina Releases: un file solo, con un menu nel terminale |

1. Fai in modo che il dispositivo sia raggiungibile: stessa rete, VPN o IP pubblico.
2. Alla prima apertura scegli **Completa** o **Solo agent**, poi accendi **Condividi** in **Questo dispositivo**. Lì si scelgono anche le cartelle.
3. Sugli altri dispositivi apri **Impostazioni** > **Modifica lista** > **Aggiungi un dispositivo** e inquadra il codice QR, o inserisci i dati a mano.

**Il token e il codice QR danno accesso a file e notifiche del dispositivo:** non condividerli, non fotografarli, non metterli su Git.

La home intera, il disco intero e le cartelle con chiavi e password (`.ssh`, `.gnupg`, la configurazione di HomeLhub) non si possono condividere: scegli cartelle più piccole, come Documenti.

## Guida

<details>
<summary><b>Windows e Linux</b></summary>

1. Installa l'app: `HomeLhub-Setup.exe` su Windows, `cd app/linux/arch && makepkg -si` su Arch. Su ogni altro Linux scarica `HomeLhub-x86_64.AppImage`, poi `chmod +x HomeLhub-x86_64.AppImage` e aprilo.
2. Alla prima apertura scegli **Completa** o **Solo agent**. Chi ha già l'app lo trova in **Impostazioni** > **Questo dispositivo**.
3. Accendi **Condividi**. Resta attivo anche a finestra chiusa.
4. In **Cartelle** scegli cosa condividere e cosa si può modificare.
5. In **Collegamento** trovi codice QR, indirizzo, porta, token e impronta per gli altri dispositivi.

- **Windows, dispositivo offline:** in **Permessi** apri il firewall. Se le notifiche risultano negate: Impostazioni > Privacy e sicurezza > Notifiche.
- **Windows, temperatura CPU:** serve LibreHardwareMonitor avviato come amministratore, con il Remote Web Server attivo.
- **Linux:** per comandare la musica serve `playerctl`. Con **Anche prima di entrare** parte insieme al computer.
- **AppImage, su quali sistemi:** Intel/AMD a 64 bit, dal 2022 in poi circa (Debian 12, Ubuntu 22.04, Mint 21, Fedora 36). Usa GTK 3, OpenGL ES (`libgles2` su Debian e Ubuntu), `fuse3` e, per condividere il dispositivo, Python 3.10 o successivo: sui desktop di solito ci sono già. Se non si apre, prova `./HomeLhub-x86_64.AppImage --appimage-extract-and-run`.
- **AppImage, menu e aggiornamenti:** per trovarla tra le applicazioni accendi **Questo dispositivo** > **Nel menu delle applicazioni**. Per aggiornare sostituisci il file con quello nuovo e aprilo.
- **AppImage, toglierla:** spegni **Condividi** e la voce del menu, poi cancella il file e `~/.local/share/homelhub`, dove l'agent viene copiato per restare acceso quando l'app è chiusa.
- **Configurazione:** `~/.config/homelhub-agent` su Linux, `%APPDATA%\homelhub-agent` su Windows.

</details>

<details>
<summary><b>Android</b></summary>

1. Installa `HomeLhub.apk` e alla prima apertura scegli **Completa** o **Solo agent**. Chi ha già l'app lo trova in **Impostazioni** > **Questo dispositivo**.
2. Accendi **Condividi** e concedi le voci sotto **Permessi**.
3. In **Cartelle** aggiungi quelle da condividere e scegli quali si possono modificare.
4. Apri **Collegamento** e inquadra il codice QR dall'altro dispositivo.

- Se Android nega l'accesso alle notifiche con «impostazione con limitazioni»: Impostazioni > App > HomeLhub > menu in alto > **Consenti impostazioni con limitazioni**.
- Su alcuni telefoni (Xiaomi, Oppo e simili) abilita anche l'avvio automatico dell'app nelle impostazioni della batteria.
- Log: **Registro**.

</details>

<details>
<summary><b>Server Linux</b></summary>

Un file solo, `homelhub-agent.pyz`, con il menu nel terminale. Serve Python 3.10 o successivo e, per l'avvio automatico, systemd.

```sh
curl -fLO https://github.com/Salvo6516/homeLhub/releases/latest/download/homelhub-agent.pyz && python3 homelhub-agent.pyz
```

Oppure dal codice: `python3 agent/package.py` crea `app/build/dist/homelhub-agent.pyz`, da copiare sul server.

- Usa un utente normale, non root. L'agent vede solo ciò che può leggere quell'utente.
- Il menu si riapre con `homelhub-agent`. Se il comando non si trova, esci e rientra, oppure usa `~/.local/bin/homelhub-agent`.
- **Aggiornare:** voce **Aggiorna**, oppure copia il file nuovo e lancialo come la prima volta.
- **Non si collega?** Il menu mostra il comando per aprire la porta se trova `ufw` o `firewalld`. Sui server in affitto controlla anche il firewall del fornitore.
- **ARM a 32 bit:** per lo stato serve `python3-psutil`, dal gestore dei pacchetti.
- **Senza systemd** (es. Alpine): fai partire `homelhub-agent run` dal gestore dei servizi.
- **Lingua:** quella del terminale, oppure quella che chiedi: `homelhub-agent --lang it`.

**Comandi, senza menu**

```sh
homelhub-agent service status              # acceso? all'avvio?
homelhub-agent service start               # anche: stop, auto on|off, linger on|off
homelhub-agent qr                          # indirizzo, token, impronta e codice QR
homelhub-agent config                      # mostra la configurazione
homelhub-agent config listen 192.168.1.10 127.0.0.1
homelhub-agent config tls required         # rifiuta le connessioni in chiaro
homelhub-agent config new-token            # cambia il token
homelhub-agent modules                     # moduli installati e disponibili
homelhub-agent install wake                # installa un modulo; remove lo toglie, con --data anche i suoi dati
homelhub-agent disable media               # lo spegne senza toglierlo; enable lo riaccende
homelhub-agent add CARTELLA|FILE.zip       # aggiunge un modulo tuo; new ne crea uno di esempio
homelhub-agent settings commands           # i comandi tuoi; per aggiungerne uno: add name=Backup run=/percorso/script
homelhub-agent config remote-install on    # permette di installare moduli dall'app, a distanza
homelhub-agent update [FILE]
homelhub-agent uninstall                   # con --purge toglie anche configurazione e token
```

Dopo `config`, `enable` e `disable` applica con `homelhub-agent service resume`.

</details>

<details>
<summary><b>Aggiungere un dispositivo all'app</b></summary>

1. Apri **Impostazioni** > **Modifica lista** > **Aggiungi un dispositivo**.
2. Su Android tocca **Inquadra il codice QR**. Su PC inserisci indirizzo, porta (8000) e token a mano, poi confronta l'impronta mostrata dall'app con quella in **Collegamento** (o del comando `qr`). Il token è in **Collegamento** sul dispositivo da aggiungere, o in **Collega un dispositivo** nel menu di un server.
3. Salva. Il dispositivo deve risultare online.

</details>

<details>
<summary><b>Connessione cifrata</b></summary>

L'agent crea al primo avvio un certificato (`cert.pem` e `key.pem`, accanto alla configurazione) e l'app lo riconosce dall'**impronta**. Se l'impronta cambia, l'app si ferma prima di inviare il token.

| `tls` nella configurazione | Significato |
|---|---|
| `required` | Solo connessioni cifrate. È il valore delle configurazioni nuove. |
| `optional` | Anche in chiaro, per le app non aggiornate. È ciò che vale per le configurazioni di prima, dove la voce manca. |
| `off` | Mai cifrate: solo dietro un proxy che cifra. |

**Dispositivi già installati:** aggiorna l'agent e riavvialo, poi nell'app apri il dispositivo e premi **Attiva**. Quando tutte le app sono passate, chiudi l'accesso in chiaro.

</details>

<details>
<summary><b>Cartelle condivise e permesso di scrittura</b></summary>

Si scelgono in **Cartelle**, nell'app o nel menu del server. Nel file di configurazione sono:

```json
"shared_dirs": {"Download": "/home/nome/Downloads", "Foto": "/home/nome/Immagini"},
"writable_dirs": ["Download"]
```

- **`shared_dirs`:** le cartelle visibili dall'app.
- **`writable_dirs`:** i nomi di quelle modificabili. Le altre sono in sola lettura: niente caricamenti, nuove cartelle, rinomina, spostamento o eliminazione. Se la voce manca, sono tutte in sola lettura.
- Il permesso vale per tutto il contenuto, comprese eventuali cartelle condivise a parte che si trovano al suo interno.
- I file eliminati finiscono in `.homelhub-trash`, dentro la cartella condivisa, e occupano spazio finché non svuoti il cestino dall'app.

</details>

<details>
<summary><b>Comandare i servizi di sistema</b></summary>

Il modulo **Servizi** comanda subito i servizi del tuo utente. Quelli di sistema si vedono sempre, ma per comandarli serve il permesso. Con polkit, per esempio solo per `nginx`, crea `/etc/polkit-1/rules.d/50-homelhub.rules` (al posto di `UTENTE` il tuo):

```js
polkit.addRule(function (action, subject) {
  if (action.id == "org.freedesktop.systemd1.manage-units" && subject.user == "UTENTE" &&
      action.lookup("unit") == "nginx.service") return polkit.Result.YES;
});
```

Chi ha il token dell'agent potrà usare questi pulsanti: concedi solo i servizi che ti servono.

</details>

<details>
<summary><b>Spegnere e riavviare dall'app</b></summary>

Il modulo **Comandi** mostra solo i pulsanti che il sistema permette. Su un PC con una sessione aperta di solito ci sono già. Su un server può servire il permesso, in `/etc/polkit-1/rules.d/51-homelhub-power.rules` (al posto di `UTENTE` il tuo):

```js
polkit.addRule(function (action, subject) {
  if (subject.user == "UTENTE" && ["org.freedesktop.login1.power-off", "org.freedesktop.login1.reboot",
      "org.freedesktop.login1.power-off-multiple-sessions", "org.freedesktop.login1.reboot-multiple-sessions",
      "org.freedesktop.login1.suspend", "org.freedesktop.login1.suspend-multiple-sessions"].indexOf(action.id) >= 0)
    return polkit.Result.YES;
});
```

</details>

<details>
<summary><b>Terminale</b></summary>

Il modulo **Terminale** usa il server SSH del dispositivo, che va acceso a parte:

- **Linux:** `sudo systemctl enable --now sshd`. Su Debian e Ubuntu: `sudo apt install openssh-server`, poi il servizio si chiama `ssh`.
- **Windows:** aggiungi **Server OpenSSH** dalle funzionalità facoltative. Poi, in PowerShell come amministratore: `Start-Service sshd; Set-Service sshd -StartupType Automatic`.

Un server SSH si può raggiungere da tutta la rete, non solo dall'app. Usa una password robusta o, meglio, una chiave, e non aprire la porta verso Internet.

</details>

<details>
<summary><b>Creare un modulo</b></summary>

Un modulo aggiunge una pagina a un dispositivo: tu scrivi in Python cosa mostrare e cosa fare, l'app lo disegna. Anche Stato, File, Media e Notifiche sono fatti così. I tuoi si aggiungono su Linux e Windows.

**Un modulo è un programma:** può fare tutto ciò che può fare l'utente dell'agent, e chi ha il token può usarne i pulsanti. Per questo si aggiunge e si accende solo dal dispositivo.

#### Il primo in un minuto

```sh
homelhub-agent new mio_modulo          # crea un esempio funzionante e dice dove
homelhub-agent enable mio_modulo
homelhub-agent service resume          # riavvia l'agent: serve dopo ogni modifica
```

La pagina compare nell'app entro un minuto. Se non parte, il motivo è in **Moduli** e nel **Registro**.

Il comando `homelhub-agent` c'è sui server e con il pacchetto Arch. Su Windows e con l'AppImage crea la cartella a mano e aggiungila da **Questo dispositivo** > **Moduli**.

#### I due file

`module.json`:

```json
{
  "id": "mio_modulo",
  "name": "Il mio modulo",
  "version": "1.0.0",
  "description": "Cosa fa, in una riga",
  "systems": ["linux", "windows"]
}
```

`id` ha solo lettere minuscole, numeri e `_`, e dà il nome alla cartella.

Facoltativi, per la scheda del modulo nell'app:

| Voce | A cosa serve |
|---|---|
| `author`, `category`, `details` | Autore, categoria (Sistema, File, Multimedia, Rete) e spiegazione |
| `can` | Cosa può fare, un elenco di frasi |
| `needs` | Cosa serve: `[{"program": "docker", "name": "Docker"}]` o `[{"library": "psutil"}]` |
| `provides` | Cosa dà alla pagina iniziale: `stats`, `media`, `notifications` |
| `translations` | Gli stessi testi in altre lingue: `{"en": {"name": "My module", "description": "…"}}` |

Se il sistema non è in `systems`, o manca qualcosa di `needs`, il modulo risulta non adatto e l'app dice perché.

`module.py`:

```python
from homelhub_agent import ui

lights = {"sala": False}


def page():
    return [
        ui.value("Accese", sum(lights.values())),
        *(ui.switch(name, "light_" + name, on) for name, on in lights.items()),
        ui.button("Spegni tutto", "off", confirm="Spegnere tutte le luci?"),
    ]


def off(value, fields):
    for name in lights:
        lights[name] = False
    return "Tutto spento"               # l'app lo mostra


def setup(ctx):
    ctx.page(page, refresh=5)           # secondi tra una lettura e l'altra
    ctx.action("off", off)
    for name in lights:
        ctx.action("light_" + name, lambda value, fields, name=name: lights.update({name: value}))
```

#### I blocchi

| Blocco | Cosa mostra |
|---|---|
| `ui.title(testo)`, `ui.text(testo, mono)` | Un titolo, un paragrafo; `mono=True` tiene le colonne |
| `ui.value(etichetta, valore, unit, detail, level)` | Un numero o una parola in grande |
| `ui.bar(etichetta, percento, detail, level)` | Una barra da 0 a 100 |
| `ui.items([ui.item(titolo, detail, level, buttons)], empty)` | Un elenco, con pulsanti su ogni riga |
| `ui.button(etichetta, azione, value, confirm)` | Un pulsante; `confirm` è la domanda da fare prima |
| `ui.field(id, etichetta, value, hint, secret)` | Un campo di testo |
| `ui.switch(etichetta, azione, on, detail)` | Un interruttore |
| `ui.choice(etichetta, azione, value, options)` | Una scelta tra più valori |

Cinque blocchi più ricchi chiedono i dati ai percorsi del modulo, che stanno sotto `/m/<id>`:

| Blocco | Percorsi da offrire con `ctx.get` e `ctx.post` |
|---|---|
| `ui.stats()` | `GET /stats` |
| `ui.media()` | `GET /status`, `GET /art`, `POST /command` |
| `ui.notifications()` | `GET /list`, e `POST /dismiss` per eliminarle |
| `ui.terminal()` | `GET /ssh` |
| `ui.files()` | Gli stessi del modulo File |

Il formato delle risposte si vede nei moduli del catalogo. Se la pagina non cambia mai, a `ctx.page` si può dare direttamente l'elenco dei blocchi.

`level` può essere `"warn"` o `"bad"`. I blocchi che l'app non conosce vengono ignorati.

#### Le azioni

Un'azione è `funzione(value, fields)`:

- **`value`:** quello del pulsante, `True`/`False` per un interruttore, il valore scelto per una scelta.
- **`fields`:** il testo dei campi della pagina, per id.
- **Risultato:** un testo da mostrare, oppure niente. Poi la pagina si aggiorna da sola.
- **Errore:** `raise ui.Problem("Cosa non va")`.

`value` e `fields` arrivano dalla rete: controllali prima di usarli, e non passarli mai a una shell.

#### Impostazioni solo dal dispositivo

Ciò che non deve poter cambiare chi è collegato va in una pagina a parte:

```python
def setup(ctx):
    ctx.page(page)
    ctx.settings(settings, add=add, remove=remove)    # una pagina come l'altra, con le sue azioni
```

In `module.json` serve `"settings": true`. Si apre con **Imposta**, in **Questo dispositivo** > **Moduli**, dal menu dei server o con `homelhub-agent settings mio_modulo`. Dalla rete non si raggiunge.

Gira in un processo a parte: salva le scelte in `ctx.data` e rileggile dalla pagina normale. L'esempio è il modulo `commands`.

#### Altro

- **File:** `ctx.data` è una cartella solo tua, che resta quando il modulo si aggiorna.
- **Lavori continui:** `ctx.background(funzione)` la fa girare finché l'agent è acceso.
- **Più file:** `from . import altro` importa `altro.py` dalla stessa cartella.
- **Tempi:** la pagina deve rispondere entro 10 secondi, un'azione entro 30. Più richieste possono arrivare insieme.
- **Librerie:** l'agent usa solo quelle già presenti. Se ne manca una, il modulo risulta in errore e gli altri continuano.
- **Lingue:** `language()` da `homelhub_agent.i18n` dice quella di chi sta chiedendo, per esempio `"it"`.

Gli esempi completi sono i moduli del [catalogo](agent/homelhub_agent/catalog): `wake` è il più semplice, `services` e `processes` hanno elenchi con pulsanti.

#### Darlo ad altri

Comprimi la cartella in uno zip. Chi lo riceve lo aggiunge da **Questo dispositivo** > **Moduli** > **Da un file zip**, oppure con `homelhub-agent add file.zip`. Aggiungerlo di nuovo lo aggiorna.

#### Metterlo nel marketplace

Copia la cartella in `agent/homelhub_agent/catalog/` e compila anche le voci facoltative. Per consigliarlo a telefoni, PC o server aggiungi l'id in `profiles.json`. Arriva con la versione successiva dell'app; chi l'ha installato dal marketplace riceve da solo anche gli aggiornamenti.

</details>

## Sviluppo

```sh
cd app && flutter run -d linux                               # l'app, in prova
cd app && flutter analyze && flutter test                    # controlli dell'app
python3 -m venv agent/.venv && agent/.venv/bin/pip install -r agent/requirements.txt
agent/.venv/bin/python -m unittest discover -s agent         # test dell'agent
cd app && flutter test tool/readme_images.dart               # rifà le immagini di questa pagina
WIN=utente@indirizzo bash build.sh                           # APK, AppImage, installer e pacchetto per i server
```

L'installer di Windows si compila su un PC Windows raggiunto via SSH: vedi i commenti in `build.sh`. L'AppImage si compila in Docker, anche da sola: `bash app/linux/appimage/build.sh`.

Nel codice i testi sono in inglese, dentro `tr('...')` nell'app e `t("...")` nell'agent. Quelli italiani stanno in `app/lib/l10n_it.dart`, `agent/homelhub_agent/lang_it.py` e nelle `translations` di ogni `module.json`. Se ne manca uno, i test falliscono.

## Licenza

Copyright (C) 2026-2027 Salvo6516

HomeLhub è software libero, con licenza [GNU GPL](LICENSE) versione 3 o, a tua scelta, successiva. Puoi usarlo, modificarlo e ridistribuirlo; se ne distribuisci una versione modificata, devi darne anche il codice con la stessa licenza. È fornito senza alcuna garanzia.

Permesso aggiuntivo (articolo 7 della GPL): puoi combinare HomeLhub con ML Kit di Google, usata su Android per leggere i codici QR, e distribuire il risultato.

I caratteri in `app/fonts/` hanno la loro licenza, la SIL Open Font License. Quelle delle librerie dell'app sono in **Impostazioni** > **Licenze**.
