# HomeLhub

Un'app per vedere e controllare i propri dispositivi (Android, Windows e Linux) su qualsiasi rete in cui siano raggiungibili: quella di casa, una VPN come [Tailscale](https://tailscale.com) o WireGuard, un server con IP pubblico.

- **Stato:** CPU, RAM, GPU, dischi, temperatura e batteria
- **File:** sfogliare, cercare, vedere in anteprima, caricare e scaricare, anche trascinando; rinominare, spostare, copiare (anche tra dispositivi) ed eliminare con cestino, solo nelle cartelle in cui lo permetti
- **Multimedia:** brano in riproduzione, play/pausa, avanti, indietro e volume
- **Notifiche:** quelle in arrivo su telefoni e PC
- **Aspetto:** dieci palette pronte, ogni colore modificabile in esadecimale con effetto immediato

## Come funziona

Su ogni dispositivo gira un **agent** Python (`agent/`), che risponde solo sugli indirizzi scelti da te, con connessione cifrata e protetta da un token. L'**app** (`app/`, Flutter) si collega agli agent.

## Installare l'app

| Sistema | Come |
|---|---|
| Android | `HomeLhub.apk` dalla pagina Releases |
| Windows | `HomeLhub-Setup.exe` dalla pagina Releases |
| Arch Linux | `cd app/linux/arch && makepkg -si` (serve [Flutter](https://docs.flutter.dev/get-started/install)) |

## Installare l'agent

1. Fai in modo che il dispositivo sia raggiungibile: stessa rete, VPN o IP pubblico.
2. Installa le dipendenze: `pip install -r agent/requirements.txt`. Su Android bastano Termux, Python e Termux:API.
3. Imposta l'avvio automatico come spiegato in [`autostart/README.md`](autostart/README.md).
4. Nell'app scegli **Aggiungi** e inserisci indirizzo e token, che si trova in `agent/agent_config.json`. Lì si scelgono anche le cartelle condivise e quali si possono modificare.

Su Android, per notifiche e controlli multimediali servono anche l'app sul telefono e l'accesso alle notifiche.

**Il token dà accesso a file e notifiche del dispositivo:** non condividerlo e non metterlo su Git.

Guida completa per ogni sistema, compreso il codice QR: [`docs/Installare_agent.md`](docs/Installare_agent.md).

## Documenti

[Descrizione del progetto](docs/Progetto.md) e report di ogni fase in [`docs/`](docs/).
