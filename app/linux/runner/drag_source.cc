#include "drag_source.h"

#include <gtk/gtk.h>

#include "remote_files.h"

// Una sola finestra, una sola istanza: lo stato vive quanto il processo.
static FlMethodChannel* channel = nullptr;
static GdkEvent* press = nullptr;  // pressione del tasto sinistro ancora in corso
static gchar** uris = nullptr;

// GTK avvia un trascinamento solo a partire dall'evento di pressione originale.
static void on_event(GdkEvent* event, gpointer data) {
  if (event->type == GDK_BUTTON_PRESS && event->button.button == 1) {
    g_clear_pointer(&press, gdk_event_free);
    press = gdk_event_copy(event);
  } else if (event->type == GDK_BUTTON_RELEASE && event->button.button == 1) {
    g_clear_pointer(&press, gdk_event_free);
  }
  gtk_main_do_event(event);
}

static void on_drag_data_get(GtkWidget* widget, GdkDragContext* context,
                             GtkSelectionData* selection, guint info,
                             guint time, gpointer data) {
  if (uris != nullptr) gtk_selection_data_set_uris(selection, uris);
}

static void on_drag_end(GtkWidget* widget, GdkDragContext* context,
                        gpointer data) {
  fl_method_channel_invoke_method(channel, "ended", nullptr, nullptr, nullptr,
                                  nullptr);
}

static void on_remote_signal(const char* what, gint64 id, gint64 gen) {
  g_autoptr(FlValue) args = fl_value_new_map();
  fl_value_set_string_take(args, "id", fl_value_new_int(id));
  fl_value_set_string_take(args, "gen", fl_value_new_int(gen));
  fl_method_channel_invoke_method(channel, what, args, nullptr, nullptr, nullptr);
}

static gint64 int_arg(FlValue* map, const char* key) {
  return fl_value_get_int(fl_value_lookup_string(map, key));
}

static const gchar* string_arg(FlValue* map, const char* key) {
  return fl_value_get_string(fl_value_lookup_string(map, key));
}

static RemoteEntry entry_arg(FlValue* f) {
  return {int_arg(f, "id"), string_arg(f, "name"),
          fl_value_get_bool(fl_value_lookup_string(f, "dir")) != FALSE,
          int_arg(f, "size"), int_arg(f, "mtime")};
}

static gboolean start_drag(GtkWidget* view, FlValue* args, gchar** error) {
  if (press == nullptr || args == nullptr ||
      fl_value_get_type(args) != FL_VALUE_TYPE_LIST ||
      fl_value_get_length(args) == 0) {
    return FALSE;
  }
  if (!remote_files_mount(on_remote_signal, error)) return FALSE;
  const size_t n = fl_value_get_length(args);
  g_clear_pointer(&uris, g_strfreev);
  uris = g_new0(gchar*, n + 1);
  for (size_t i = 0; i < n; i++) {
    uris[i] = remote_files_add(entry_arg(fl_value_get_list_value(args, i)));
  }

  GdkEvent* origin = press;
  press = nullptr;
  g_autoptr(GtkTargetList) targets = gtk_target_list_new(nullptr, 0);
  gtk_target_list_add_uri_targets(targets, 0);
  GdkDragContext* context = gtk_drag_begin_with_coordinates(
      view, targets, GDK_ACTION_COPY, 1, origin, -1, -1);
  if (context != nullptr) {
    gtk_drag_set_icon_name(context, n > 1 ? "edit-copy" : "text-x-generic", 0, 0);
  }

  // Da qui il mouse e' di GTK: senza un rilascio Flutter crederebbe il tasto ancora premuto.
  GdkEvent* release = gdk_event_copy(origin);
  release->type = GDK_BUTTON_RELEASE;
  release->button.state |= GDK_BUTTON1_MASK;
  gtk_main_do_event(release);
  gdk_event_free(release);
  gdk_event_free(origin);
  return context != nullptr;
}

static void on_method_call(FlMethodChannel* channel, FlMethodCall* call,
                           gpointer view) {
  const gchar* name = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);
  if (g_str_equal(name, "start")) {
    g_autofree gchar* error = nullptr;
    g_autoptr(FlValue) started =
        fl_value_new_bool(start_drag(GTK_WIDGET(view), args, &error));
    if (error != nullptr) {
      fl_method_call_respond_error(call, "drag", error, nullptr, nullptr);
    } else {
      fl_method_call_respond_success(call, started, nullptr);
    }
  } else if (g_str_equal(name, "local")) {
    remote_files_local(int_arg(args, "id"), int_arg(args, "gen"),
                       string_arg(args, "path"));
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else if (g_str_equal(name, "listing")) {
    FlValue* list = fl_value_lookup_string(args, "items");
    std::vector<RemoteEntry> entries;
    for (size_t i = 0; i < fl_value_get_length(list); i++) {
      entries.push_back(entry_arg(fl_value_get_list_value(list, i)));
    }
    remote_files_listing(int_arg(args, "id"), int_arg(args, "gen"), entries);
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else if (g_str_equal(name, "failed")) {
    remote_files_failed(int_arg(args, "id"), int_arg(args, "gen"));
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
  }
}

void drag_source_register(FlView* view) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "it.homelhub/drag", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, on_method_call, view,
                                            nullptr);
  g_signal_connect(view, "drag-data-get", G_CALLBACK(on_drag_data_get), nullptr);
  g_signal_connect(view, "drag-end", G_CALLBACK(on_drag_end), nullptr);
  gdk_event_handler_set(on_event, nullptr, nullptr);
}
