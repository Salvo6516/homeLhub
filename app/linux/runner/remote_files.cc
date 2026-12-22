#define FUSE_USE_VERSION 31
#define _FILE_OFFSET_BITS 64
#include "remote_files.h"

#include <errno.h>
#include <fcntl.h>
#include <fuse3/fuse.h>
#include <sys/stat.h>
#include <unistd.h>

#include <chrono>
#include <condition_variable>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <thread>

namespace {

struct Item {
  std::string name;
  gint64 size = 0, mtime = 0, gen = 0;
  bool is_dir = false, listed = false, requested = false, failed = false;
  std::map<std::string, gint64> children;
  int fd = -1;
  int opens = 0;
  ~Item() {
    if (fd >= 0) close(fd);
  }
};

std::mutex mutex;
std::condition_variable changed;
std::map<gint64, std::shared_ptr<Item>> items;
RemoteFilesSignal signal_cb = nullptr;
std::string mount_dir;

struct Message {
  const char* what;
  gint64 id, gen;
};

gboolean deliver(gpointer data) {
  auto* m = static_cast<Message*>(data);
  signal_cb(m->what, m->id, m->gen);
  delete m;
  return G_SOURCE_REMOVE;
}

void send(const char* what, gint64 id, gint64 gen) {
  g_idle_add(deliver, new Message{what, id, gen});
}

bool complete(const Item& item) {
  struct stat st;
  return item.fd >= 0 && fstat(item.fd, &st) == 0 && st.st_size >= item.size;
}

// Aspetta che la cartella sia elencata. 0 oppure un errore; il mutex e' preso.
int wait_listed(std::unique_lock<std::mutex>& lock, gint64 id, Item& item) {
  if (item.failed) {  // nuovo tentativo dopo un errore
    item.failed = item.requested = false;
    item.gen++;
  }
  if (!item.requested) {
    item.requested = true;
    send("list", id, item.gen);
  }
  while (!item.listed) {
    if (item.failed) return -EIO;
    if (fuse_interrupted()) return -EINTR;
    changed.wait_for(lock, std::chrono::milliseconds(100));
  }
  return 0;
}

// "/12" e' il contenitore dell'elemento 12, "/12/nome/..." l'elemento e cio' che contiene.
// Attraversare una cartella mai aperta la fa elencare. Ritorna 0 o un errore.
int find(std::unique_lock<std::mutex>& lock, const char* path, gint64* id,
         std::shared_ptr<Item>* out, bool* container) {
  gchar* rest = nullptr;
  *id = g_ascii_strtoll(path + 1, &rest, 10);
  auto it = items.find(*id);
  if (rest == path + 1 || it == items.end()) return -ENOENT;
  *out = it->second;
  *container = *rest == '\0';
  if (*container) return 0;
  g_auto(GStrv) parts = g_strsplit(rest + 1, "/", -1);
  if (*rest != '/' || (*out)->name != parts[0]) return -ENOENT;
  for (gchar** part = parts + 1; *part != nullptr; part++) {
    std::shared_ptr<Item> dir = *out;
    if (!dir->is_dir) return -ENOTDIR;
    if (int error = wait_listed(lock, *id, *dir)) return error;
    auto child = dir->children.find(*part);
    if (child == dir->children.end()) return -ENOENT;
    *id = child->second;
    *out = items[*id];
  }
  return 0;
}

int fs_getattr(const char* path, struct stat* st, struct fuse_file_info*) {
  *st = {};
  st->st_uid = getuid();
  st->st_gid = getgid();
  // Permessi normali: chi copia li riporta sulla copia. Il disco e' comunque in sola lettura
  // e visibile solo a questo utente.
  st->st_mode = S_IFDIR | 0755;
  st->st_nlink = 2;
  if (g_str_equal(path, "/")) return 0;
  std::unique_lock<std::mutex> lock(mutex);
  gint64 id;
  bool container;
  std::shared_ptr<Item> item;
  if (int error = find(lock, path, &id, &item, &container)) return error;
  st->st_mtime = st->st_ctime = st->st_atime = item->mtime;
  if (!container && !item->is_dir) {
    st->st_mode = S_IFREG | 0644;
    st->st_nlink = 1;
    st->st_size = item->size;
    st->st_blocks = (item->size + 511) / 512;
  }
  return 0;
}

int fs_readdir(const char* path, void* buf, fuse_fill_dir_t fill, off_t,
               struct fuse_file_info*, enum fuse_readdir_flags) {
  const auto flags = static_cast<fuse_fill_dir_flags>(0);
  fill(buf, ".", nullptr, 0, flags);
  fill(buf, "..", nullptr, 0, flags);
  if (g_str_equal(path, "/")) return 0;  // l'elenco dei trascinamenti non serve a nessuno
  std::unique_lock<std::mutex> lock(mutex);
  gint64 id;
  bool container;
  std::shared_ptr<Item> item;
  if (int error = find(lock, path, &id, &item, &container)) return error;
  if (container) {
    fill(buf, item->name.c_str(), nullptr, 0, flags);
    return 0;
  }
  if (!item->is_dir) return -ENOTDIR;
  if (int error = wait_listed(lock, id, *item)) return error;
  for (const auto& child : item->children) {
    fill(buf, child.first.c_str(), nullptr, 0, flags);
  }
  return 0;
}

int fs_open(const char* path, struct fuse_file_info* fi) {
  if ((fi->flags & O_ACCMODE) != O_RDONLY) return -EROFS;
  std::unique_lock<std::mutex> lock(mutex);
  gint64 id;
  bool container;
  std::shared_ptr<Item> item;
  if (int error = find(lock, path, &id, &item, &container)) return error;
  if (container || item->is_dir) return -EISDIR;
  item->opens++;
  if (item->failed) {  // nuovo tentativo dopo un errore
    item->failed = item->requested = false;
    item->gen++;
  }
  return 0;
}

int fs_read(const char* path, char* buf, size_t size, off_t offset,
            struct fuse_file_info*) {
  std::unique_lock<std::mutex> lock(mutex);
  gint64 id;
  bool container;
  std::shared_ptr<Item> item;
  if (int error = find(lock, path, &id, &item, &container)) return error;
  if (container || item->is_dir) return -EISDIR;
  if (offset >= item->size) return 0;
  const gint64 end = std::min<gint64>(offset + size, item->size);
  if (!item->requested) {
    item->requested = true;
    send("need", id, item->gen);
  }
  for (;;) {
    if (item->failed) return -EIO;
    struct stat st;
    if (item->fd >= 0 && fstat(item->fd, &st) == 0 && st.st_size >= end) {
      const ssize_t n = pread(item->fd, buf, end - offset, offset);
      return n < 0 ? -errno : static_cast<int>(n);
    }
    if (fuse_interrupted()) return -EINTR;  // chi legge e' stato chiuso
    changed.wait_for(lock, std::chrono::milliseconds(10));  // il file cresce senza avvisare
  }
}

// Un'anteprima legge solo l'inizio: se poi nessuno riapre il file, inutile scaricarlo tutto.
gboolean check_unused(gpointer data) {
  auto* m = static_cast<Message*>(data);
  std::unique_lock<std::mutex> lock(mutex);
  auto it = items.find(m->id);
  if (it != items.end()) {
    Item& item = *it->second;
    if (item.gen == m->gen && item.opens == 0 && item.requested && !complete(item)) {
      item.requested = item.failed = false;
      item.gen++;
      if (item.fd >= 0) close(item.fd);
      item.fd = -1;
      lock.unlock();
      signal_cb("unused", m->id, m->gen);
    }
  }
  delete m;
  return G_SOURCE_REMOVE;
}

int fs_release(const char* path, struct fuse_file_info*) {
  std::unique_lock<std::mutex> lock(mutex);
  gint64 id;
  bool container;
  std::shared_ptr<Item> item;
  if (find(lock, path, &id, &item, &container) != 0) return 0;
  if (--item->opens == 0 && item->requested && !complete(*item)) {
    g_timeout_add_seconds(3, check_unused, new Message{"", id, item->gen});
  }
  return 0;
}

}  // namespace

gboolean remote_files_mount(RemoteFilesSignal signal, gchar** error) {
  if (!mount_dir.empty()) return TRUE;
  signal_cb = signal;
  // Punti di montaggio vuoti rimasti da chiusure forzate; quelli in uso rifiutano rmdir.
  if (GDir* dir = g_dir_open(g_get_user_runtime_dir(), 0, nullptr)) {
    while (const gchar* name = g_dir_read_name(dir)) {
      if (!g_str_has_prefix(name, "homelhub-")) continue;
      g_autofree gchar* old =
          g_build_filename(g_get_user_runtime_dir(), name, nullptr);
      rmdir(old);
    }
    g_dir_close(dir);
  }
  g_autofree gchar* pattern =
      g_build_filename(g_get_user_runtime_dir(), "homelhub-XXXXXX", nullptr);
  if (g_mkdtemp(pattern) == nullptr) {
    *error = g_strdup_printf("Cartella temporanea: %s", g_strerror(errno));
    return FALSE;
  }
  static struct fuse_operations ops = {};
  ops.getattr = fs_getattr;
  ops.readdir = fs_readdir;
  ops.open = fs_open;
  ops.read = fs_read;
  ops.release = fs_release;
  // auto_unmount: il disco sparisce anche se l'app si chiude male.
  char arg0[] = "homelhub", arg1[] = "-oro,auto_unmount,fsname=homelhub,subtype=homelhub";
  char* argv[] = {arg0, arg1, nullptr};
  struct fuse_args args = FUSE_ARGS_INIT(2, argv);
  struct fuse* fuse = fuse_new(&args, &ops, sizeof(ops), nullptr);
  const bool mounted = fuse != nullptr && fuse_mount(fuse, pattern) == 0;
  fuse_opt_free_args(&args);
  if (!mounted) {
    if (fuse != nullptr) fuse_destroy(fuse);
    rmdir(pattern);
    *error = g_strdup("Disco virtuale non disponibile: serve il pacchetto fuse3");
    return FALSE;
  }
  mount_dir = pattern;
  std::thread([fuse] { fuse_loop_mt(fuse, 0); }).detach();
  return TRUE;
}

static void insert(const RemoteEntry& e) {
  auto item = std::make_shared<Item>();
  item->name = e.name;
  item->is_dir = e.is_dir;
  item->size = e.size;
  item->mtime = e.mtime;
  items[e.id] = item;
}

gchar* remote_files_add(const RemoteEntry& entry) {
  {
    std::lock_guard<std::mutex> lock(mutex);
    insert(entry);
  }
  g_autofree gchar* path = g_strdup_printf("%s/%" G_GINT64_FORMAT "/%s",
                                           mount_dir.c_str(), entry.id, entry.name.c_str());
  return g_filename_to_uri(path, nullptr, nullptr);
}

void remote_files_listing(gint64 id, gint64 gen, const std::vector<RemoteEntry>& entries) {
  std::lock_guard<std::mutex> lock(mutex);
  auto it = items.find(id);
  if (it == items.end() || it->second->gen != gen || it->second->listed) return;
  for (const auto& e : entries) {
    insert(e);
    it->second->children[e.name] = e.id;
  }
  it->second->listed = true;
  changed.notify_all();
}

void remote_files_local(gint64 id, gint64 gen, const char* path) {
  std::lock_guard<std::mutex> lock(mutex);
  auto it = items.find(id);
  if (it == items.end() || it->second->gen != gen || it->second->fd >= 0) return;
  it->second->fd = open(path, O_RDONLY | O_CLOEXEC);
  if (it->second->fd < 0) it->second->failed = true;
  changed.notify_all();
}

void remote_files_failed(gint64 id, gint64 gen) {
  std::lock_guard<std::mutex> lock(mutex);
  auto it = items.find(id);
  if (it == items.end() || it->second->gen != gen) return;
  Item& item = *it->second;
  item.failed = true;
  if (item.fd >= 0) close(item.fd);
  item.fd = -1;
  changed.notify_all();
}
