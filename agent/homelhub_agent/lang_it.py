"""Italian translations, looked up from the English texts of the code. Same {names} on both sides: see test_i18n.py."""

ITALIAN = {
    "\n  To open the menu again: {command}": "\n  Per riaprire il menu: {command}",
    "\n  {dim}arrows: choose   enter: open   q: back{off}": "\n  {dim}frecce: scegli   invio: apri   q: indietro{off}",
    "\n  {dim}press a key{off}": "\n  {dim}premi un tasto{off}",
    ("\n"
     "(If you cannot see the whole code, make the window at least {height} lines high)"):
        "\n"
        "(Se il codice non si vede intero, ingrandisci la finestra ad almeno {height} righe)",
    "\nFor the QR code: pip install qrcode": "\nPer il codice QR: pip install qrcode",
    "\nIf it does not connect, open the port: {hint}": "\nSe non si collega, apri la porta: {hint}",
    ("\n"
     "Reachable from the Internet: {public}. Whoever has the code gets in from anywhere."):
        "\n"
        "Raggiungibile da Internet: {public}. Chi ha il codice entra da ovunque.",
    ("\n"
     "The window is too narrow for the QR code: make it at least {width} columns wide."):
        "\n"
        "La finestra è stretta per il codice QR: allargala ad almeno {width} colonne.",
    ("\n"
     "You are root: the agent will have permissions on everything. If you can, exit and install it as a normal user."):
        "\n"
        "Sei root: l'agent avrà i permessi su tutto. Se puoi, esci e installalo da un utente normale.",
    "  Still empty.": "  Ancora vuoto.",
    "  {label}:  settings {module} {action} field=value": "  {label}:  settings {module} {action} campo=valore",
    "\"name\" is missing in module.json": "In module.json manca \"name\"",
    "\"tls\" must be one of: {values}": "\"tls\" deve essere uno tra: {values}",
    "\"{key}\" must be a list": "\"{key}\" deve essere un elenco",
    "\"{module}\" is the name of a module of the catalog: choose another one":
        "\"{module}\" è il nome di un modulo del catalogo: scegline un altro",
    "\"{root}\" is read-only: it can be changed only on that device, in the settings of the agent":
        "\"{root}\" è in sola lettura: si può cambiare solo su quel dispositivo, nelle impostazioni dell'agent",
    "(can be changed)": "(modificabile)",
    "A dependency is missing: {why}": "Manca una dipendenza: {why}",
    "A file with this name already exists": "Esiste già un file con questo nome",
    "A folder cannot end up inside itself": "Una cartella non può finire dentro se stessa",
    "A folder or a zip file is needed": "Serve una cartella o un file zip",
    "a homelhub-agent.pyz already copied here; if missing, the latest published version":
        "un homelhub-agent.pyz già copiato qui; se manca, l'ultima versione pubblicata",
    "Access denied: Settings > Privacy & security > Notifications":
        "Accesso negato: Impostazioni > Privacy e sicurezza > Notifiche",
    "Add": "Aggiungi",
    "Add a command": "Aggiungi un comando",
    "Add a folder": "Aggiungi una cartella",
    "Add a module": "Aggiungi un modulo",
    "Add a PC": "Aggiungi un PC",
    "Add from my user": "Aggiungi dal mio utente",
    "Added": "Aggiunto",
    "Address or name": "Indirizzo o nome",
    "address to listen on, in place of the configured one":
        "indirizzo su cui ascoltare, al posto di quello configurato",
    "address to write in the code": "indirizzo da scrivere nel codice",
    "Address: {host}\nPort:    {port}\nToken:   {token}": "Indirizzo: {host}\nPorta:     {port}\nToken:     {token}",
    "adds or updates a module of your own, from a folder or a zip file":
        "aggiunge o aggiorna un modulo proprio, da una cartella o da un file zip",
    "all networks": "tutte le reti",
    "All networks": "Tutte le reti",
    "Allow": "Permetti",
    "Allow changing it": "Permetti di modificarla",
    "allowed for whoever is connected": "permesso a chi è collegato",
    "Already exists: {dest}": "Esiste già: {dest}",
    "An example to start from": "Un esempio da cui partire",
    "An item with this name already exists": "Esiste già un elemento con questo nome",
    "Another address or name": "Un altro indirizzo o nome",
    ("Anyone will be able to knock at {public}. The connection is encrypted and nobody gets in without the code, "
     "but a VPN is safer."):
        "Chiunque potrà bussare a {public}. La connessione è cifrata e senza codice non si entra, ma una VPN è più "
        "sicura.",
    "Ask to confirm": "Chiedi conferma",
    "Automatic start not turned on": "Avvio automatico non attivato",
    "Back": "Indietro",
    "Below 1024 root is needed": "Sotto 1024 serve root",
    "busctl cannot be started: {e}": "busctl non avviabile: {e}",
    "busctl not found (needs systemd)": "busctl non trovato (serve systemd)",
    "can be changed": "si può modificare",
    "Cannot download the update: {e}": "Non riesco a scaricare l'aggiornamento: {e}",
    "Cannot find a published version. Copy the new package here and update from that one: {command} update FILE":
        "Non trovo una versione pubblicata. Copia qui il pacchetto nuovo e aggiorna da quello: {command} update FILE",
    "Cannot find {file}": "Non trovo {file}",
    "Cannot find {source}": "Non trovo {source}",
    "Cannot listen": "Non posso",
    "Change": "Cambia",
    "Change access code": "Cambia codice di accesso",
    "Change the code?": "Cambiare il codice?",
    "Choose the home network or the VPN, if there is one: it is the safest choice.":
        "Scegli la rete di casa o la VPN, se c'è: è la scelta più sicura.",
    "Close": "Chiudi",
    "Close {name}? What is not saved gets lost.": "Chiudere {name}? Ciò che non è salvato va perso.",
    "code and certificate too": "anche codice e certificato",
    "Command": "Comando",
    "command": "comando",
    "Command failed (no active player or volume that cannot be set)":
        "Comando non riuscito (nessun lettore attivo o volume non regolabile)",
    "Command not suitable for this system: {command}": "Comando non adatto a questo sistema: {command}",
    "configuration file": "file di configurazione",
    "Connect a device": "Collega un dispositivo",
    "Content-Length is needed": "Serve Content-Length",
    "Continue": "Continua",
    "Cover no longer available": "Copertina non più disponibile",
    ("Created in {dest}\n"
     "Edit module.py, then turn it on:  homelhub-agent enable {module}\n"
     "After every change restart the agent:  homelhub-agent service resume"):
        "Creato in {dest}\n"
        "Modifica module.py, poi accendilo:  homelhub-agent enable {module}\n"
        "Dopo ogni modifica riavvia l'agent:  homelhub-agent service resume",
    "creates an example module to start from": "crea un modulo di esempio da cui partire",
    "D-Bus monitor ended, trying again": "Monitor D-Bus terminato, riprovo",
    "decided only from here": "si decide solo da qui",
    "deletes its data too": "cancella anche i suoi dati",
    "Disk": "Disco",
    "Do not ask to confirm": "Non chiedere conferma",
    "does not exist": "non esiste",
    "Empty or too large body": "Corpo vuoto o troppo grande",
    "Encrypted connection not": "Connessione cifrata non",
    "Enter to add or remove. You can change your mind at any time, from Modules.":
        "Invio per mettere o togliere. Puoi cambiare idea quando vuoi, da Moduli.",
    "error": "errore",
    "Every entry of \"needs\" wants \"program\" or \"library\"":
        "Ogni voce di \"needs\" vuole \"program\" o \"library\"",
    "Exit": "Esci",
    "Failed": "Non riuscito",
    "failed": "fallito",
    "Failed at {end}, code {code}": "Non riuscito alle {end}, codice {code}",
    "Failed. {e}": "Non riuscito. {e}",
    "Failed. {why}": "Non riuscito. {why}",
    "Failed: the agent is not in the session of whoever uses the PC":
        "Non riuscito: l'agent non è nella sessione di chi usa il PC",
    "Failed: {why}": "Non riuscito: {why}",
    "field=value": "campo=valore",
    "File not found": "File non trovato",
    "File or folder not found": "File o cartella non trovati",
    "File too large": "File troppo grande",
    ("File:       {path}\n"
     "Name:       {name}\n"
     "Addresses:  {listen}\n"
     "Port:       {port}\n"
     "Encryption: {tls}\n"
     "Install modules remotely: {remote}\n"
     "Folders:"):
        "File:      {path}\n"
        "Nome:      {name}\n"
        "Indirizzi: {listen}\n"
        "Porta:     {port}\n"
        "Cifratura: {tls}\n"
        "Installare moduli a distanza: {remote}\n"
        "Cartelle:",
    "Fingerprint:": "Impronta:   ",
    "Finished at {end}": "Finito alle {end}",
    "Folder name not valid on this system": "Nome di cartella non valido su questo sistema",
    "Folders": "Cartelle",
    "For example the path of a script": "Per esempio il percorso di uno script",
    "From a folder or a zip file": "Da una cartella o da un file zip",
    "from the Internet": "da Internet",
    "from the Internet ({n})": "da Internet ({n})",
    "Full path. The Tab key completes it.": "Percorso completo. Il tasto Tab lo completa.",
    "GB free": "GB liberi",
    "HomeLhub agent": "Agent di HomeLhub",
    "HomeLhub agent {version} installed in {folder}": "HomeLhub agent {version} installato in {folder}",
    "HomeLhub agent {version} updated in {folder}": "HomeLhub agent {version} aggiornato in {folder}",
    "if someone saw it who should not have": "se l'ha visto chi non doveva",
    "if the server is behind a router or has a domain": "se il server è dietro un router o ha un dominio",
    "if you put it back you will find code and folders again": "se lo rimetti ritrovi codice e cartelle",
    "Image too large": "Immagine troppo grande",
    "in place of those of the profile": "al posto di quelli del profilo",
    ("In Settings > System > Optional features add OpenSSH Server. Then, in PowerShell as administrator:  "
     "Start-Service sshd; Set-Service sshd -StartupType Automatic"):
        "In Impostazioni > Sistema > Funzionalità facoltative aggiungi Server OpenSSH. Poi, in PowerShell come "
        "amministratore:  Start-Service sshd; Set-Service sshd -StartupType Automatic",
    ("In the app: Settings > Edit list > Add a device. Scan the code or type the data by hand. It gives access to "
     "this server: do not share it."):
        "Nell'app: Impostazioni > Modifica lista > Aggiungi un dispositivo. Inquadra il codice o inserisci i dati a "
        "mano. Dà accesso a questo server: non condividerlo.",
    "In the catalog": "Nel catalogo",
    "Install": "Installa",
    "Installed": "Installati",
    "installs a module of the catalog": "installa un modulo del catalogo",
    "installs the modules of a profile: phone, pc, server": "installa i moduli di un profilo: phone, pc, server",
    "Internal error of the agent": "Errore interno dell'agent",
    "Invalid address: {e}": "Indirizzo non valido: {e}",
    "Invalid folder or file name": "Cartella o nome file non valido",
    "Invalid folder or name": "Cartella o nome non valido",
    "Invalid item": "Elemento non valido",
    "Invalid JSON": "JSON non valido",
    "Invalid name": "Nome non valido",
    "Invalid path": "Percorso non valido",
    "Invalid port": "Porta non valida",
    "Invalid program": "Programma non valido",
    "Invalid request": "Richiesta non valida",
    "It can also be done from a terminal, and then tried again here: sudo {cmd}":
        "Si può fare anche da terminale, e poi riprovare qui: sudo {cmd}",
    "It contains a shared folder: it cannot be moved": "Contiene una cartella condivisa: non si può spostare",
    "It disappears for everyone who uses this server.": "Sparisce per tutti quelli che usano questo server.",
    "It does not answer. {reason}": "Non risponde. {reason}",
    "It does not start: {why}": "Non parte: {why}",
    ("It is a program written by others, or by you: it can read and change everything you can on this device. Turn "
     "it on only if you know where it comes from."):
        "È un programma scritto da altri, o da te: può leggere e modificare tutto ciò che puoi tu su questo "
        "dispositivo. Accendilo solo se sai da dove viene.",
    "It is fine": "Va bene così",
    "It is no longer in the trash": "Non è più nel cestino",
    "It is not a folder": "Non è una cartella",
    "It is not valid": "Non è valido",
    "It wrote nothing.": "Non ha scritto niente.",
    "its data stays": "i suoi dati restano",
    "Its data stays in {kept}": "I suoi dati restano in {kept}",
    "language of the texts; without it, the one of the terminal": "lingua dei testi; senza, quella del terminale",
    "Listening on": "In ascolto",
    "Lock screen": "Blocca schermo",
    "Log": "Registro",
    "Look at the log.": "Guarda il registro.",
    "Looking for a new version…": "Cerco una versione nuova…",
    "MAC address": "Indirizzo MAC",
    "Marketplace": "Marketplace",
    "Memory": "Memoria",
    "Missing libraries: pip install --upgrade -r requirements.txt":
        "Librerie mancanti: pip install --upgrade -r requirements.txt",
    "Missing or wrong token": "Token mancante o errato",
    "Missing value: config {key} VALUE": "Manca il valore: config {key} VALORE",
    "module": "modulo",
    "module.json cannot be read: {e}": "module.json non si legge: {e}",
    "module.json is missing": "Manca module.json",
    "module.json is missing in the zip": "Nello zip manca module.json",
    "module.json needs \"id\": lowercase letters, digits and _, from 2 to 31 characters":
        "In module.json serve \"id\": lettere minuscole, numeri e _, da 2 a 31 caratteri",
    "module.py is missing": "Manca module.py",
    "Modules": "Moduli",
    "Monitor not running": "Monitor non attivo",
    "Name": "Nome",
    "Name not valid on Windows": "Nome non valido su Windows",
    "Name of the service": "Nome del servizio",
    "Needs {n}, which is not here": "Serve {n}, che qui non c'è",
    "Network": "Rete",
    "Network, name and port": "Rete, nome e porta",
    "New note": "Nuovo appunto",
    "New token: the old one will no longer work. {restart} Then update the token in the app: the qr command.":
        "Token nuovo: quello vecchio non funzionerà più. {restart} Poi aggiorna il token nell'app: comando qr.",
    "No": "No",
    "no": "no",
    "No active media player": "Nessun lettore multimediale attivo",
    "No commands yet.": "Ancora nessun comando.",
    "No cover": "Nessuna copertina",
    "no module": "nessun modulo",
    "no network": "nessuna rete",
    "No PCs yet: add one below.": "Ancora nessun PC: aggiungilo qui sotto.",
    "No space left on the device": "Spazio esaurito sul dispositivo",
    "No, go back": "No, torna indietro",
    "none": "nessuno",
    "none shared": "nessuna condivisa",
    "None yet.": "Ancora nessuno.",
    "None yet. They are added only from the device: This device > Modules > Commands > Set up.":
        "Ancora nessuno. Si aggiungono solo dal dispositivo: Questo dispositivo > Moduli > Comandi > Imposta.",
    "None yet: type below which one you want to follow.": "Ancora nessuno: scrivi qui sotto quale vuoi seguire.",
    "not allowed for whoever is connected": "non permesso a chi è collegato",
    "Not found": "Non trovato",
    "Not in the catalog: {unknown}": "Nel catalogo non c'è {unknown}",
    "Not installed. {e}": "Non installato. {e}",
    "not suitable": "non adatto",
    "Not turned on. {e}": "Non acceso. {e}",
    "Notes": "Appunti",
    "Nothing yet.": "Ancora niente.",
    "Notification not deleted: {name} {e}": "Notifica non eliminata: {name} {e}",
    "Now open the menu with: {command}": "Ora apri il menu con: {command}",
    "now {version}": "adesso {version}",
    "off": "spento",
    "Off: nobody can get in.": "Spento: nessuno può entrare.",
    "on": "acceso",
    "On this system the agent is not installed as a service": "Su questo sistema l'agent non si installa come servizio",
    "one of yours, or of others": "uno tuo, o di altri",
    "only from this network ({n})": "solo da questa rete ({n})",
    "Only these can be seen. Choose one to change it.": "Si vedono solo queste. Scegline una per cambiarla.",
    ("Only what you choose can be seen, read-only until you say otherwise. Leave it empty for none: you can add "
     "some later."):
        "Si vede solo quello che scegli, in sola lettura finché non dici altro. Lascia vuoto per nessuna: puoi "
        "aggiungerne dopo.",
    "Operation failed: {why}": "Operazione non riuscita: {why}",
    "other modules to install": "altri moduli da installare",
    "Path of the folder or of the zip file.": "Percorso della cartella o del file zip.",
    "Path outside the shared folder": "Percorso fuori dalla cartella condivisa",
    "Permission denied by the operating system": "Permesso negato dal sistema operativo",
    "Permission denied by the operating system, or file in use": "Permesso negato dal sistema operativo, o file in uso",
    "Permission not granted": "Autorizzazione non concessa",
    "Permission not granted. {by_hand}": "Autorizzazione non concessa. {by_hand}",
    ("Permission to control the system services is needed: how to give it is explained in the HomeLhub guide, in "
     "Controlling system services"):
        "Serve il permesso di comandare i servizi di sistema: come darlo è spiegato nella guida di HomeLhub, in "
        "Comandare i servizi di sistema",
    "Player no longer active": "Lettore non più attivo",
    "playerctl is not installed": "playerctl non installato",
    "Port": "Porta",
    "Possible values: on, off": "Valori possibili: on, off",
    "Possible values: {values}": "Valori possibili: {values}",
    "Preview not available": "Anteprima non disponibile",
    "Processor": "Processore",
    "QR code, address, token": "codice QR, indirizzo, token",
    "Reachable from the Internet": "Raggiungibile da Internet",
    "read-only": "sola lettura",
    "Read-only": "Solo lettura",
    "Remote install": "Installare a distanza",
    "Remove": "Togli",
    "Remove this note?": "Togliere questo appunto?",
    "Remove {name}?": "Togliere {name}?",
    "Remove {n} from the list?": "Togliere {n} dall'elenco?",
    "removes configuration, token and certificate too": "toglie anche configurazione, token e certificato",
    "Restart": "Riavvia",
    "Restart the agent to apply it (with the service: service resume).":
        "Riavvia l'agent per applicarlo (con il servizio: service resume).",
    "Restart the device? It will not answer for a few minutes.":
        "Riavviare il dispositivo? Per qualche minuto non risponderà.",
    "Restart {name}?": "Riavviare {name}?",
    "Restarting": "Si sta riavviando",
    "Restarting the agent…": "Riavvio l'agent…",
    "running": "attivo",
    "Running…": "In corso…",
    "Saved. {restart}": "Salvato. {restart}",
    "Screen locked": "Schermo bloccato",
    "see \"Creating a module\" in the HomeLhub README": "vedi \"Creare un modulo\" nel README di HomeLhub",
    "Service not started": "Servizio non avviato",
    "Service not stopped": "Servizio non fermato",
    "Set up": "Imposta",
    "Shared with whoever has the code, on {c}, port {port}.": "Condiviso con chi ha il codice, su {c}, porta {port}.",
    "sharing": "la condivisione",
    "shows address, token, fingerprint and QR code for the app":
        "mostra indirizzo, token, impronta e codice QR per l'app",
    "shows or changes the configuration": "mostra o cambia la configurazione",
    "Shut down": "Spegni",
    "Shut down the device? You will not be able to turn it back on from here, unless another one can wake it.":
        "Spegnere il dispositivo? Da qui non potrai riaccenderlo, a meno che un altro non sappia svegliarlo.",
    "Shutting down": "Si sta spegnendo",
    "Signal not sent: {why}": "Segnale non inviato: {why}",
    "Signal sent to {name}. It may take a minute to turn on":
        "Segnale mandato a {name}. Può metterci un minuto ad accendersi",
    "Sorted by": "In ordine di",
    "Start": "Avvia",
    "Start with the server": "Avvia con il server",
    "Start {name}?": "Avviare {name}?",
    "starting": "si avvia",
    "Starting…": "Si sta accendendo…",
    "starts it again if it stops (where there is no systemd)": "lo rilancia se si ferma (dove non c'è systemd)",
    "starts the agent": "avvia l'agent",
    "Stop": "Ferma",
    "Stop sharing it": "Non condividerla più",
    "Stop showing {name}? The service stays as it is.": "Non mostrare più {name}? Il servizio resta com'è.",
    "Stop {name}?": "Fermare {name}?",
    "stopped": "fermo",
    "Stopped at {end}": "Fermato alle {end}",
    "stopping": "si ferma",
    "Suspend": "Sospendi",
    "Suspend the device? It will not answer until someone wakes it.":
        "Sospendere il dispositivo? Non risponderà finché qualcuno non lo risveglia.",
    "Suspending it": "Lo sospendo",
    "switching on and automatic start: status, start, stop, auto, linger...":
        "accensione e avvio automatico: status, start, stop, auto, linger...",
    "systemd did not accept the service": "systemd non ha accettato il servizio",
    "systemd does not answer: check again in a while": "systemd non risponde: controlla tra poco",
    "tells whether a folder can be shared": "dice se una cartella si può condividere",
    "The administrator is needed for: {cmd}": "Serve l'amministratore per: {cmd}",
    "The administrator is needed. As root run: {cmd}": "Serve l'amministratore. Come root esegui: {cmd}",
    "The agent does not stop": "L'agent non si ferma",
    "The agent is already here, in {other}. If it is the one of the app it is managed from there: \"This device\"":
        "Qui l'agent c'è già, in {other}. Se è quello dell'app si gestisce da lì: \"Questo dispositivo\"",
    "the agent stays as you leave it": "l'agent resta come lo lasci",
    "The agent will answer on all the networks this device is connected to.":
        "L'agent risponderà su tutte le reti a cui è collegato questo dispositivo.",
    "The code appears when sharing is on.": "Il codice compare quando la condivisione è accesa.",
    "The configuration is in {parent}": "La configurazione è in {parent}",
    "The configuration, with the token, is still there: --purge removes that too.":
        "La configurazione, con il token, è rimasta: --purge toglie anche quella.",
    "The connected devices will no longer see this server. The shared folders are not touched.":
        "I dispositivi collegati non vedranno più questo server. Le cartelle condivise non si toccano.",
    "The destination folder does not exist": "La cartella di destinazione non esiste",
    "The downloaded file does not match the published one: I did not install it":
        "Il file scaricato non corrisponde a quello pubblicato: non l'ho installato",
    "the files stay where they are": "i file restano dove sono",
    "The firewall rule was not created": "La regola del firewall non è stata creata",
    "The folder must be named like the id: {id}": "La cartella deve chiamarsi come l'id: {id}",
    "The HomeLhub app is not sending: check permission and battery.":
        "L'app HomeLhub non sta inviando: controlla permesso e batteria.",
    "The HomeLhub app of the phone did not answer": "L'app HomeLhub del telefono non ha risposto",
    "The id must have from 2 to 31 lowercase letters, digits or _":
        "L'id deve avere da 2 a 31 lettere minuscole, numeri o _",
    "the id: lowercase letters, digits and _": "l'id: lettere minuscole, numeri e _",
    "the installed modules and the ones that can be installed":
        "i moduli installati e quelli che si possono installare",
    "The keys and passwords of this device are in here: share a smaller folder, for example Documents":
        "Qui ci sono le chiavi e le password di questo dispositivo: condividi una cartella più piccola, per esempio "
        "Documenti",
    "The MAC address has twelve digits, for example AA:BB:CC:DD:EE:FF":
        "L'indirizzo MAC ha dodici cifre, per esempio AA:BB:CC:DD:EE:FF",
    ("The MAC address is the one of the network card of the PC. On Windows it is shown by  ipconfig /all  under "
     "Physical Address, on Linux by  ip link.  Wake-on-LAN must be enabled on the PC."):
        "L'indirizzo MAC è quello della scheda di rete del PC. Su Windows si legge con  ipconfig /all  alla voce "
        "Indirizzo fisico, su Linux con  ip link.  Il Wake-on-LAN va abilitato sul PC.",
    "The name you see in the app.": "Il nome che vedi nell'app.",
    "The name you will see in the app.": "Il nome che vedrai nell'app.",
    "The notifications cannot be read: {name} {e}": "Notifiche non leggibili: {name} {e}",
    "The package is incomplete: copy it again": "Il pacchetto è incompleto: copialo di nuovo",
    "The player refused the command": "Il lettore ha rifiutato il comando",
    "The players cannot be read: {e}": "Lettori non leggibili: {e}",
    "The program {cmd} is missing": "Manca il programma {cmd}",
    "The system does not allow closing it": "Il sistema non permette di chiuderlo",
    "The system does not answer": "Il sistema non risponde",
    "The trash is a link: I do not use it": "Il cestino è un collegamento: non lo uso",
    "The trash is managed from its own window": "Il cestino si gestisce dalla sua finestra",
    "The volume cannot be set: {e}": "Volume non regolabile: {e}",
    "The zip is too large to be a module": "Lo zip è troppo grande per essere un modulo",
    "There is no module {module}": "Non c'è un modulo {module}",
    "There is no systemd on this system": "Su questo sistema non c'è systemd",
    "This agent accepts only encrypted connections": "Questo agent accetta solo connessioni cifrate",
    "This agent does not come from the package for servers: it is removed together with the app":
        "Questo agent non viene dal pacchetto per i server: si toglie insieme all'app",
    "This agent does not come from the package for servers: it is updated together with the app":
        "Questo agent non viene dal pacchetto per i server: si aggiorna insieme all'app",
    "This command is no longer there": "Questo comando non c'è più",
    "This device does not allow installing modules remotely":
        "Questo dispositivo non permette di installare moduli a distanza",
    "This device does not allow it": "Questo dispositivo non lo permette",
    "This folder cannot be modified": "Questa cartella non si può modificare",
    "This folder does not exist": "Questa cartella non esiste",
    "This kind of file cannot be copied": "Questo tipo di file non si può copiare",
    "This module is managed only from the device": "Questo modulo si gestisce solo dal dispositivo",
    "This package is for Linux. On Windows and Android the agent is inside the app.":
        "Questo pacchetto è per Linux. Su Windows e Android l'agent è dentro l'app.",
    "This PC is no longer in the list": "Questo PC non è più nell'elenco",
    "This program is already closed": "Questo programma è già chiuso",
    "This service is no longer in the list": "Questo servizio non è più nell'elenco",
    "This system does not use systemd. Start the agent from your own service manager, with: homelhub-agent run":
        "Questo sistema non usa systemd. Fai partire l'agent dal tuo gestore dei servizi, con: homelhub-agent run",
    "those added later too": "anche quelle che si aggiungono dopo",
    "Thumbnails not available: Pillow is missing": "Miniature non disponibili: manca Pillow",
    ("To see and control the player give HomeLhub access to notifications, on this phone: now only the volume can "
     "be set."):
        "Per vedere e controllare il lettore dai a HomeLhub l'accesso alle notifiche, su questo telefono: ora si "
        "regola solo il volume.",
    ("To shut down and restart from here the system asks for an extra permission: the installation guide of the "
     "agent explains it."):
        "Per spegnere e riavviare da qui il sistema chiede un permesso in più: lo spiega la guida all'installazione "
        "dell'agent.",
    "Token missing or too short in {path}": "Token mancante o troppo corto in {path}",
    "Turn off": "Spegni",
    "Turn off or uninstall": "Spegni o disinstalla",
    "Turn on": "Accendi",
    ("Turn on the SSH server with  sudo systemctl enable --now sshd  (on Debian and Ubuntu it is called ssh, and "
     "openssh-server may have to be installed first)."):
        "Accendi il server SSH con  sudo systemctl enable --now sshd  (su Debian e Ubuntu si chiama ssh, e forse va "
        "prima installato openssh-server).",
    "turns a module off": "spegne un modulo",
    "turns a module on": "attiva un modulo",
    "Type a number from 1 to 65535": "Scrivi un numero da 1 a 65535",
    "Type the full path, starting with /": "Scrivi il percorso completo, che comincia con /",
    "Type the name and the command": "Scrivi il nome e il comando",
    "Type the name of a service, for example nginx": "Scrivi il nome di un servizio, per esempio nginx",
    "Type the name of the PC": "Scrivi il nome del PC",
    "Type what to search for": "Scrivi cosa cercare",
    "Uninstall": "Disinstalla",
    "Uninstall and delete the data": "Disinstalla e cancella i dati",
    "Uninstall {name}?": "Disinstallare {name}?",
    "Uninstalled.": "Disinstallato.",
    "uninstalls a module": "disinstalla un modulo",
    "uninstalls the package for servers": "disinstalla il pacchetto per i server",
    "Unknown action": "Azione sconosciuta",
    "Unknown module": "Modulo sconosciuto",
    "Unknown module: {module}. Installed: {names}": "Modulo sconosciuto: {module}. Installati: {names}",
    "Unknown profile: {name}. Available: {profiles}": "Profilo sconosciuto: {name}. Disponibili: {profiles}",
    "Unknown shared folder": "Cartella condivisa sconosciuta",
    "Update": "Aggiorna",
    "Update failed": "Aggiornamento non riuscito",
    "updates the package for servers": "aggiorna il pacchetto per i server",
    "Upload interrupted": "Caricamento interrotto",
    "uploading, renaming, deleting": "caricare, rinominare, eliminare",
    "value between 0 and 100 is needed": "Serve value tra 0 e 100",
    "value in seconds is needed": "Serve value in secondi",
    "Warning: the agent will stop when you leave this session. To avoid it: sudo loginctl enable-linger {getuser}":
        "Attenzione: l'agent si fermerà quando esci da questa sessione. Per evitarlo: sudo loginctl enable-linger "
        "{getuser}",
    "what a module lets you decide only from here, for example your own commands":
        "ciò che un modulo lascia decidere solo da qui, per esempio i comandi propri",
    "What do you want to install?": "Cosa vuoi installare?",
    "What is this server called?": "Come si chiama questo server?",
    "what the agent wrote": "cosa ha scritto l'agent",
    "What whoever connects can see and do.": "Cosa può vedere e fare chi è collegato.",
    "Where can it be reached from?": "Da dove si può raggiungere?",
    "Which folder do you want to share?": "Quale cartella vuoi condividere?",
    ("Whoever has the code of this device can start them, but not read their text or change them. They run with "
     "your permissions, from your personal folder, and cannot ask you questions."):
        "Chi ha il codice di questo dispositivo può avviarli, ma non leggerne il testo né cambiarlo. Girano con i "
        "tuoi permessi, dalla tua cartella personale, e non possono farti domande.",
    ("Whoever has the code of this server will be able to install and remove the marketplace modules, without "
     "coming here."):
        "Chi ha il codice di questo server potrà installare e togliere i moduli del marketplace, senza passare da "
        "qui.",
    "Whoever is already connected will have to change it in the app.": "Chi è già collegato dovrà cambiarla nell'app.",
    "Whoever is already connected will not get in until you give them the new one.":
        "Chi è già collegato non potrà più entrare finché non gli dai quello nuovo.",
    "winsdk is not installed": "winsdk non installato",
    "with all the details, for the app": "con tutti i dettagli, per l'app",
    "With which address does the other device reach this server?":
        "Con quale indirizzo l'altro dispositivo raggiunge questo server?",
    "without a command it opens the menu (Linux)": "senza comando apre il menu (Linux)",
    "Without access to notifications, on this phone, only the volume can be set":
        "Senza l'accesso alle notifiche, su questo telefono, si regola solo il volume",
    "Without https:// and without the port.": "Senza https:// e senza porta.",
    "without the QR code": "senza codice QR",
    "Works only on {systems}": "Funziona solo su {systems}",
    "Write permission denied by the operating system": "Permesso di scrittura negato dal sistema operativo",
    "Write something": "Scrivi qualcosa",
    "writes to agent.log, next to the configuration": "scrive in agent.log, accanto alla configurazione",
    "yes": "sì",
    "Yes": "Sì",
    "Yes, but keep the configuration": "Sì, ma tieni la configurazione",
    "Yes, remove everything": "Sì, togli tutto",
    "You already have the latest version, {version}.": "Hai già l'ultima versione, la {version}.",
    "You do not have permission to read it": "Non hai il permesso di leggerla",
    "You have already installed everything.": "Hai già installato tutto.",
    "Your commands": "I tuoi comandi",
    "{cmd} does not answer": "{cmd} non risponde",
    "{command} already exists and is not from HomeLhub: move it and try again":
        "{command} esiste già e non è di HomeLhub: spostalo e riprova",
    "{dest} already exists and is not from HomeLhub: move it and try again":
        "{dest} esiste già e non è di HomeLhub: spostala e riprova",
    "{file} is not a HomeLhub package": "{file} non è un pacchetto di HomeLhub",
    "{module} is not in the catalog": "Nel catalogo non c'è {module}",
    "{module} is not installed": "{module} non è installato",
    "{module} is not installed. To install it:  homelhub-agent install {module}":
        "{module} non è installato. Per installarlo:  homelhub-agent install {module}",
    "{module} uninstalled.": "{module} disinstallato.",
    "{module}: off. {restart}": "{module}: spento. {restart}",
    "{module}: on. {restart}": "{module}: acceso. {restart}",
    "{name} added": "{name} aggiunto",
    "{name} added, off. To turn it on:  homelhub-agent enable {id}":
        "{name} aggiunto, spento. Per accenderlo:  homelhub-agent enable {id}",
    "{name} cannot be closed from here": "{name} non si può chiudere da qui",
    "{name} closed": "{name} chiuso",
    "{name} has not closed yet: maybe it is asking to save": "{name} non si è ancora chiuso: forse chiede di salvare",
    "{name} has nothing to set up": "{name} non ha niente da impostare",
    "{name} installed": "{name} installato",
    "{name} is already here": "{name} c'è già",
    "{name} is already running": "{name} è già in corso",
    "{name} is not among the services of your user": "{name} non esiste tra i servizi del tuo utente",
    "{name} is not among the system services": "{name} non esiste tra i servizi di sistema",
    "{name} is off: turn it on first": "{name} è spento: prima accendilo",
    "{name} restarted": "{name} riavviato",
    "{name} started": "{name} avviato",
    "{name} stopped": "{name} fermato",
    "{name} updated, off. To turn it on:  homelhub-agent enable {id}":
        "{name} aggiornato, spento. Per accenderlo:  homelhub-agent enable {id}",
    "{name} updated. Restart the agent to use it.": "{name} aggiornato. Riavvia l'agent per usarlo.",
    "{network}, port {port}": "{network}, porta {port}",
}
