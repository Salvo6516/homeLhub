#ifndef RUNNER_REMOTE_FILES_H_
#define RUNNER_REMOTE_FILES_H_

#include <glib.h>

// Disco virtuale (FUSE) in sola lettura: i file remoti sembrano locali, ma i dati si scaricano
// solo quando un programma li legge. Tutte le funzioni si chiamano dal thread principale.

// "need": qualcuno legge il file, va scaricato. "unused": nessuno lo legge piu', si puo' annullare.
// gen distingue i tentativi: le risposte a un tentativo vecchio vengono ignorate.
typedef void (*RemoteFilesSignal)(const char* what, gint64 id, gint64 gen);

// Monta il disco (una volta sola). Ritorna FALSE e un messaggio se non e' possibile.
gboolean remote_files_mount(RemoteFilesSignal signal, gchar** error);

// Aggiunge un file e ne ritorna l'URI file:// (da liberare con g_free).
gchar* remote_files_add(gint64 id, const char* name, gint64 size, gint64 mtime);

// Copia locale, anche ancora in crescita, da cui leggere.
void remote_files_local(gint64 id, gint64 gen, const char* path);
void remote_files_failed(gint64 id, gint64 gen);

#endif  // RUNNER_REMOTE_FILES_H_
