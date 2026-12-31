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

È già nell'app, su Android, Windows e Linux:

1. Fai in modo che il dispositivo sia raggiungibile: stessa rete, VPN o IP pubblico.
2. Alla prima apertura scegli **Completa** o **Solo agent**, poi accendi **Condividi** in **Questo dispositivo**. Lì si scelgono anche le cartelle.
3. Sugli altri dispositivi apri **Impostazioni** > **Modifica lista** > **Aggiungi un dispositivo** e inquadra il codice QR, o inserisci i dati a mano.

**Server Linux:** un file solo, `homelhub-agent.pyz`, con un menu nel terminale. Vedi la guida.

**Il token dà accesso a file e notifiche del dispositivo:** non condividerlo e non metterlo su Git.

Guida completa per ogni sistema, compreso il codice QR: [`docs/Installare_agent.md`](docs/Installare_agent.md).

## Documenti

[Descrizione del progetto](docs/Progetto.md) e report di ogni fase in [`docs/`](docs/).
