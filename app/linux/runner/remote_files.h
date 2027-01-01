#ifndef RUNNER_REMOTE_FILES_H_
#define RUNNER_REMOTE_FILES_H_

#include <glib.h>

#include <string>
#include <vector>

// Read-only virtual disk (FUSE): remote files look local, but the data is downloaded
// only when a program reads it. All the functions are called from the main thread.

// "need": someone reads the file, it must be downloaded. "list": someone opens the folder, it must
// be listed.
// "unused": nobody reads it any more, it can be cancelled.
// gen tells the attempts apart: the answers to an old attempt are ignored.
typedef void (*RemoteFilesSignal)(const char* what, gint64 id, gint64 gen);

// Mounts the disk (only once). Returns FALSE and a message if it is not possible.
gboolean remote_files_mount(RemoteFilesSignal signal, gchar** error);

struct RemoteEntry {
  gint64 id;
  std::string name;
  bool is_dir;
  gint64 size, mtime;
};

// Adds a file or a folder and returns its file:// URI (to free with g_free).
gchar* remote_files_add(const RemoteEntry& entry);

// Content of a folder, in answer to "list".
void remote_files_listing(gint64 id, gint64 gen, const std::vector<RemoteEntry>& entries);

// Local copy, even if still growing, to read from.
void remote_files_local(gint64 id, gint64 gen, const char* path);
void remote_files_failed(gint64 id, gint64 gen);

#endif  // RUNNER_REMOTE_FILES_H_
