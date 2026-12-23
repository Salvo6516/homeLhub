"""Prova: su questo PC Windows si possono leggere le notifiche delle altre app?

Manda una notifica di test e prova a rileggerla in tre modi. Non modifica nulla e non stampa il
testo delle notifiche: solo nomi delle app e lunghezze, cosi' il risultato si puo' condividere.
"""
import asyncio
import ctypes
import os
import platform
import sqlite3
import subprocess
import sys
import time
from pathlib import Path

TITLE = f"Prova HomeLhub {int(time.time())}"
TOAST = r"""
[void][Windows.UI.Notifications.ToastNotificationManager,Windows.UI.Notifications,ContentType=WindowsRuntime]
[void][Windows.Data.Xml.Dom.XmlDocument,Windows.Data.Xml.Dom,ContentType=WindowsRuntime]
$x = New-Object Windows.Data.Xml.Dom.XmlDocument
$x.LoadXml('<toast><visual><binding template="ToastGeneric"><text>TITOLO</text><text>testo di prova</text></binding></visual></toast>')
$id = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($id).Show((New-Object Windows.UI.Notifications.ToastNotification $x))
"""


def send_test():
    r = subprocess.run(["powershell.exe", "-NoProfile", "-Command", TOAST.replace("TITOLO", TITLE)],
                       capture_output=True, text=True, errors="replace")
    print("   invio notifica di test:", "ok" if r.returncode == 0 and not r.stderr.strip() else r.stderr.strip()[:300])


async def with_api():
    from winrt.windows.ui.notifications import NotificationKinds
    from winrt.windows.ui.notifications.management import UserNotificationListener
    listener = UserNotificationListener.current
    print("   accesso prima della richiesta:", listener.get_access_status().name)
    status = await asyncio.wait_for(listener.request_access_async(), 60)
    print("   accesso dopo la richiesta:", status.name)
    events = []
    try:
        listener.add_notification_changed(lambda *_: events.append(1))
        print("   avvisi in tempo reale: registrati")
    except Exception as e:
        print("   avvisi in tempo reale: NO,", type(e).__name__, e)
    send_test()
    await asyncio.sleep(4)
    found = False
    items = list(await listener.get_notifications_async(NotificationKinds.TOAST))
    print("   notifiche lette:", len(items))
    for n in items[:15]:
        try:
            app = n.app_info.display_info.display_name
        except Exception as e:
            app = f"(nome non leggibile: {type(e).__name__})"
        texts = []
        for b in n.notification.visual.bindings:
            texts += [t.text for t in b.get_text_elements()]
        found = found or TITLE in texts
        print(f"     - {app}: {len(texts)} testi, lunghezze {[len(t) for t in texts]}")
    print("   notifica di test ritrovata:", "SI" if found else "NO", "| avvisi ricevuti:", len(events))
    return found


def with_database():
    path = Path(os.environ["LOCALAPPDATA"], "Microsoft/Windows/Notifications/wpndatabase.db")
    print("   archivio presente:", path.exists())
    db = sqlite3.connect(f"{path.as_uri()}?mode=ro", uri=True, timeout=5)
    try:
        rows = db.execute("SELECT Payload FROM Notification WHERE Type='toast'").fetchall()
    finally:
        db.close()
    found = any(TITLE.encode() in (p if isinstance(p, bytes) else str(p).encode()) for (p,) in rows)
    print("   notifiche nell'archivio:", len(rows), "| notifica di test ritrovata:", "SI" if found else "NO")
    return found


def attempt(name, action):
    print(f"\n{name}")
    try:
        return action()
    except Exception as e:
        print("   ERRORE:", type(e).__name__, e)
        return False


if __name__ == "__main__":
    if platform.system() != "Windows":
        sys.exit("Va eseguito sul PC Windows")
    print("Windows", platform.version(), "| Python", platform.python_version(),
          "| amministratore:", bool(ctypes.windll.shell32.IsUserAnAdmin()))
    api = attempt("1) API ufficiale di Windows", lambda: asyncio.run(with_api()))
    if not api:
        send_test()
        time.sleep(3)
    data = attempt("2) Archivio delle notifiche (sola lettura)", with_database)
    print("\nRISULTATO: API", "SI" if api else "NO", "| archivio", "SI" if data else "NO")
