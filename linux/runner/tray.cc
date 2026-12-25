#include "tray.h"

#include <gdk-pixbuf/gdk-pixbuf.h>
#include <gio/gio.h>
#include <gtk/gtk.h>
#include <unistd.h>

#include <cstring>
#include <initializer_list>

static const char kItemXml[] =
    "<node><interface name='org.kde.StatusNotifierItem'>"
    "<property name='Category' type='s' access='read'/>"
    "<property name='Id' type='s' access='read'/>"
    "<property name='Title' type='s' access='read'/>"
    "<property name='Status' type='s' access='read'/>"
    "<property name='WindowId' type='i' access='read'/>"
    "<property name='IconName' type='s' access='read'/>"
    "<property name='IconPixmap' type='a(iiay)' access='read'/>"
    "<property name='OverlayIconName' type='s' access='read'/>"
    "<property name='AttentionIconName' type='s' access='read'/>"
    "<property name='ToolTip' type='(sa(iiay)ss)' access='read'/>"
    "<property name='ItemIsMenu' type='b' access='read'/>"
    "<property name='Menu' type='o' access='read'/>"
    "<method name='ContextMenu'><arg name='x' type='i' direction='in'/><arg name='y' type='i' direction='in'/></method>"
    "<method name='Activate'><arg name='x' type='i' direction='in'/><arg name='y' type='i' direction='in'/></method>"
    "<method name='SecondaryActivate'><arg name='x' type='i' direction='in'/><arg name='y' type='i' direction='in'/></method>"
    "<method name='Scroll'><arg name='delta' type='i' direction='in'/><arg name='orientation' type='s' direction='in'/></method>"
    "<signal name='NewTitle'/><signal name='NewIcon'/><signal name='NewToolTip'/>"
    "<signal name='NewStatus'><arg name='status' type='s'/></signal>"
    "</interface></node>";

static const char kMenuXml[] =
    "<node><interface name='com.canonical.dbusmenu'>"
    "<property name='Version' type='u' access='read'/>"
    "<property name='TextDirection' type='s' access='read'/>"
    "<property name='Status' type='s' access='read'/>"
    "<property name='IconThemePath' type='as' access='read'/>"
    "<method name='GetLayout'><arg type='i' direction='in'/><arg type='i' direction='in'/><arg type='as' direction='in'/>"
    "<arg type='u' direction='out'/><arg type='(ia{sv}av)' direction='out'/></method>"
    "<method name='GetGroupProperties'><arg type='ai' direction='in'/><arg type='as' direction='in'/>"
    "<arg type='a(ia{sv})' direction='out'/></method>"
    "<method name='GetProperty'><arg type='i' direction='in'/><arg type='s' direction='in'/><arg type='v' direction='out'/></method>"
    "<method name='Event'><arg type='i' direction='in'/><arg type='s' direction='in'/><arg type='v' direction='in'/><arg type='u' direction='in'/></method>"
    "<method name='EventGroup'><arg type='a(isvu)' direction='in'/><arg type='ai' direction='out'/></method>"
    "<method name='AboutToShow'><arg type='i' direction='in'/><arg type='b' direction='out'/></method>"
    "<method name='AboutToShowGroup'><arg type='ai' direction='in'/><arg type='ai' direction='out'/><arg type='ai' direction='out'/></method>"
    "<signal name='ItemsPropertiesUpdated'><arg type='a(ia{sv})'/><arg type='a(ias)'/></signal>"
    "<signal name='LayoutUpdated'><arg type='u'/><arg type='i'/></signal>"
    "<signal name='ItemActivationRequested'><arg type='i'/><arg type='u'/></signal>"
    "</interface></node>";

enum { kShow = 1, kSeparator = 2, kQuit = 3 };

static struct {
  GDBusConnection* bus = nullptr;
  guint owner = 0, watcher = 0, item_id = 0, menu_id = 0;
  guint revision = 1;
  gboolean shown = FALSE, rtl = FALSE;
  gchar* name = nullptr;
  gchar* title = nullptr;
  gchar* show_label = nullptr;
  gchar* quit_label = nullptr;
  GVariant* pixmap = nullptr;  // a(iiay), kept
  TrayCallback on_activate = nullptr, on_quit = nullptr;
  gpointer user_data = nullptr;
  // The older XEmbed tray (LXDE, i3, Openbox panels…), when no panel takes
  // the StatusNotifierItem within a moment.
  GtkStatusIcon* status_icon = nullptr;
  guint fallback = 0;
} tray;

static gchar* icon_path() {
  g_autofree gchar* exe = g_file_read_link("/proc/self/exe", nullptr);
  g_autofree gchar* dir = exe ? g_path_get_dirname(exe) : g_strdup(".");
  return g_build_filename(dir, "data", "flutter_assets", "assets", "app-icon.png", nullptr);
}

// The app's icon (data/flutter_assets/assets/app-icon.png beside the
// program), as ARGB32 in network order, the way the tray wants it.
static GVariant* load_pixmap() {
  g_autofree gchar* path = icon_path();
  GVariantBuilder icons;
  g_variant_builder_init(&icons, G_VARIANT_TYPE("a(iiay)"));
  for (int size : {22, 32, 64}) {
    g_autoptr(GdkPixbuf) pb =
        gdk_pixbuf_new_from_file_at_scale(path, size, size, TRUE, nullptr);
    if (pb == nullptr) continue;
    g_autoptr(GdkPixbuf) rgba = gdk_pixbuf_add_alpha(pb, FALSE, 0, 0, 0);
    const int w = gdk_pixbuf_get_width(rgba), h = gdk_pixbuf_get_height(rgba);
    const int stride = gdk_pixbuf_get_rowstride(rgba);
    const guchar* px = gdk_pixbuf_read_pixels(rgba);
    GByteArray* argb = g_byte_array_sized_new(w * h * 4);
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        const guchar* p = px + y * stride + x * 4;
        const guchar a[4] = {p[3], p[0], p[1], p[2]};
        g_byte_array_append(argb, a, 4);
      }
    }
    GVariant* bytes = g_variant_new_fixed_array(G_VARIANT_TYPE_BYTE, argb->data,
                                                argb->len, 1);
    g_variant_builder_add(&icons, "(ii@ay)", w, h, bytes);
    g_byte_array_unref(argb);
  }
  return g_variant_ref_sink(g_variant_builder_end(&icons));
}

static GVariant* item_get(GDBusConnection*, const gchar*, const gchar*,
                          const gchar*, const gchar* prop, GError**,
                          gpointer) {
  if (g_strcmp0(prop, "Category") == 0) return g_variant_new_string("Communications");
  if (g_strcmp0(prop, "Id") == 0) return g_variant_new_string("hybridsocial");
  if (g_strcmp0(prop, "Title") == 0) return g_variant_new_string(tray.title);
  if (g_strcmp0(prop, "Status") == 0) return g_variant_new_string("Active");
  if (g_strcmp0(prop, "WindowId") == 0) return g_variant_new_int32(0);
  if (g_strcmp0(prop, "IconPixmap") == 0) return g_variant_ref(tray.pixmap);
  if (g_strcmp0(prop, "ToolTip") == 0) {
    return g_variant_new("(s@a(iiay)ss)", "", g_variant_new_array(G_VARIANT_TYPE("(iiay)"), nullptr, 0),
                         tray.title, "");
  }
  if (g_strcmp0(prop, "ItemIsMenu") == 0) return g_variant_new_boolean(FALSE);
  if (g_strcmp0(prop, "Menu") == 0) return g_variant_new_object_path("/MenuBar");
  return g_variant_new_string("");  // the icon names: the picture is IconPixmap
}

static void item_call(GDBusConnection*, const gchar*, const gchar*,
                      const gchar*, const gchar* method, GVariant*,
                      GDBusMethodInvocation* invocation, gpointer) {
  if ((g_strcmp0(method, "Activate") == 0 ||
       g_strcmp0(method, "SecondaryActivate") == 0) &&
      tray.on_activate != nullptr) {
    tray.on_activate(tray.user_data);
  }
  g_dbus_method_invocation_return_value(invocation, nullptr);
}

static GVariant* menu_props(int id) {
  GVariantBuilder b;
  g_variant_builder_init(&b, G_VARIANT_TYPE("a{sv}"));
  if (id == 0) {
    g_variant_builder_add(&b, "{sv}", "children-display", g_variant_new_string("submenu"));
  } else if (id == kSeparator) {
    g_variant_builder_add(&b, "{sv}", "type", g_variant_new_string("separator"));
  } else {
    g_variant_builder_add(&b, "{sv}", "label",
                          g_variant_new_string(id == kShow ? tray.show_label : tray.quit_label));
    g_variant_builder_add(&b, "{sv}", "enabled", g_variant_new_boolean(TRUE));
    g_variant_builder_add(&b, "{sv}", "visible", g_variant_new_boolean(TRUE));
  }
  return g_variant_builder_end(&b);
}

static GVariant* menu_node(int id) {
  GVariantBuilder children;
  g_variant_builder_init(&children, G_VARIANT_TYPE("av"));
  if (id == 0) {
    for (int child : {kShow, kSeparator, kQuit}) {
      g_variant_builder_add(&children, "v", menu_node(child));
    }
  }
  return g_variant_new("(i@a{sv}av)", id, menu_props(id), &children);
}

static GVariant* menu_get(GDBusConnection*, const gchar*, const gchar*,
                          const gchar*, const gchar* prop, GError**,
                          gpointer) {
  if (g_strcmp0(prop, "Version") == 0) return g_variant_new_uint32(3);
  if (g_strcmp0(prop, "TextDirection") == 0) {
    return g_variant_new_string(tray.rtl ? "rtl" : "ltr");
  }
  if (g_strcmp0(prop, "Status") == 0) return g_variant_new_string("normal");
  return g_variant_new_strv(nullptr, 0);
}

static void menu_clicked(int id) {
  if (id == kShow && tray.on_activate != nullptr) tray.on_activate(tray.user_data);
  if (id == kQuit && tray.on_quit != nullptr) tray.on_quit(tray.user_data);
}

static void menu_call(GDBusConnection*, const gchar*, const gchar*,
                      const gchar*, const gchar* method, GVariant* params,
                      GDBusMethodInvocation* invocation, gpointer) {
  if (g_strcmp0(method, "GetLayout") == 0) {
    gint32 parent = 0;
    g_variant_get_child(params, 0, "i", &parent);
    g_dbus_method_invocation_return_value(
        invocation, g_variant_new("(u@(ia{sv}av))", tray.revision, menu_node(parent)));
  } else if (g_strcmp0(method, "GetGroupProperties") == 0) {
    g_autoptr(GVariant) ids = g_variant_get_child_value(params, 0);
    GVariantBuilder b;
    g_variant_builder_init(&b, G_VARIANT_TYPE("a(ia{sv})"));
    GVariantIter it;
    gint32 id;
    g_variant_iter_init(&it, ids);
    while (g_variant_iter_next(&it, "i", &id)) {
      g_variant_builder_add(&b, "(i@a{sv})", id, menu_props(id));
    }
    g_dbus_method_invocation_return_value(invocation, g_variant_new("(a(ia{sv}))", &b));
  } else if (g_strcmp0(method, "GetProperty") == 0) {
    gint32 id = 0;
    const gchar* name = nullptr;
    g_variant_get(params, "(i&s)", &id, &name);
    g_autoptr(GVariant) props = g_variant_ref_sink(menu_props(id));
    GVariant* v = g_variant_lookup_value(props, name, nullptr);
    if (v == nullptr) v = g_variant_new_string("");
    g_dbus_method_invocation_return_value(invocation, g_variant_new("(v)", v));
  } else if (g_strcmp0(method, "Event") == 0) {
    gint32 id = 0;
    const gchar* event = nullptr;
    g_variant_get_child(params, 0, "i", &id);
    g_variant_get_child(params, 1, "&s", &event);
    g_dbus_method_invocation_return_value(invocation, nullptr);
    if (g_strcmp0(event, "clicked") == 0) menu_clicked(id);
  } else if (g_strcmp0(method, "EventGroup") == 0) {
    g_autoptr(GVariant) events = g_variant_get_child_value(params, 0);
    GVariantIter it;
    gint32 id;
    const gchar* event;
    g_variant_iter_init(&it, events);
    g_dbus_method_invocation_return_value(invocation, g_variant_new("(@ai)", g_variant_new_array(G_VARIANT_TYPE_INT32, nullptr, 0)));
    while (g_variant_iter_next(&it, "(i&svu)", &id, &event, nullptr, nullptr)) {
      if (g_strcmp0(event, "clicked") == 0) menu_clicked(id);
    }
  } else if (g_strcmp0(method, "AboutToShow") == 0) {
    g_dbus_method_invocation_return_value(invocation, g_variant_new("(b)", FALSE));
  } else if (g_strcmp0(method, "AboutToShowGroup") == 0) {
    GVariant* none = g_variant_new_array(G_VARIANT_TYPE_INT32, nullptr, 0);
    GVariant* none2 = g_variant_new_array(G_VARIANT_TYPE_INT32, nullptr, 0);
    g_dbus_method_invocation_return_value(invocation, g_variant_new("(@ai@ai)", none, none2));
  } else {
    g_dbus_method_invocation_return_error(invocation, G_DBUS_ERROR, G_DBUS_ERROR_UNKNOWN_METHOD, "%s", method);
  }
}

G_GNUC_BEGIN_IGNORE_DEPRECATIONS
static void status_item_cb(GtkMenuItem*, gpointer id) { menu_clicked(GPOINTER_TO_INT(id)); }

static void status_activate_cb(GtkStatusIcon*, gpointer) { menu_clicked(kShow); }

static gboolean destroy_later(gpointer menu) {
  gtk_widget_destroy(GTK_WIDGET(menu));
  return G_SOURCE_REMOVE;
}

static void status_menu_closed_cb(GtkMenuShell* menu, gpointer) { g_idle_add(destroy_later, menu); }

static void status_menu_cb(GtkStatusIcon*, guint, guint, gpointer) {
  GtkWidget* menu = gtk_menu_new();
  for (int id : {kShow, kSeparator, kQuit}) {
    GtkWidget* item = id == kSeparator ? gtk_separator_menu_item_new()
                                       : gtk_menu_item_new_with_label(id == kShow ? tray.show_label : tray.quit_label);
    if (id != kSeparator) g_signal_connect(item, "activate", G_CALLBACK(status_item_cb), GINT_TO_POINTER(id));
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);
  }
  gtk_widget_show_all(menu);
  // Gone once closed, after its item has had the click.
  g_signal_connect(menu, "deactivate", G_CALLBACK(status_menu_closed_cb), nullptr);
  gtk_menu_popup_at_pointer(GTK_MENU(menu), nullptr);
}

static void status_icon_start() {
  if (tray.status_icon != nullptr || tray.shown) return;
  g_autofree gchar* path = icon_path();
  g_autoptr(GdkPixbuf) pb = gdk_pixbuf_new_from_file_at_scale(path, 64, 64, TRUE, nullptr);
  tray.status_icon = pb != nullptr ? gtk_status_icon_new_from_pixbuf(pb)
                                   : gtk_status_icon_new_from_icon_name("mail-message-new");
  gtk_status_icon_set_title(tray.status_icon, tray.title);
  gtk_status_icon_set_tooltip_text(tray.status_icon, tray.title);
  g_signal_connect(tray.status_icon, "activate", G_CALLBACK(status_activate_cb), nullptr);
  g_signal_connect(tray.status_icon, "popup-menu", G_CALLBACK(status_menu_cb), nullptr);
}

static void status_icon_stop() {
  if (tray.status_icon == nullptr) return;
  gtk_status_icon_set_visible(tray.status_icon, FALSE);
  g_clear_object(&tray.status_icon);
}

static gboolean status_icon_shown() {
  return tray.status_icon != nullptr && gtk_status_icon_is_embedded(tray.status_icon);
}
G_GNUC_END_IGNORE_DEPRECATIONS

static gboolean fallback_cb(gpointer) {
  tray.fallback = 0;
  if (!tray.shown && tray.owner != 0) status_icon_start();
  return G_SOURCE_REMOVE;
}

static void fallback_soon() {
  if (tray.fallback == 0) tray.fallback = g_timeout_add_seconds(2, fallback_cb, nullptr);
}

static void registered(GObject* source, GAsyncResult* result, gpointer) {
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) reply = g_dbus_connection_call_finish(G_DBUS_CONNECTION(source), result, &error);
  tray.shown = reply != nullptr;
  if (tray.shown) status_icon_stop();
  if (error != nullptr) g_warning("tray: %s", error->message);
}

// The panel's watcher, now or whenever it (re)starts.
static void watcher_appeared(GDBusConnection* bus, const gchar*, const gchar*, gpointer) {
  if (tray.name == nullptr || tray.item_id == 0) return;
  g_dbus_connection_call(bus, "org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher",
                         "org.kde.StatusNotifierWatcher", "RegisterStatusNotifierItem",
                         g_variant_new("(s)", tray.name), nullptr, G_DBUS_CALL_FLAGS_NONE,
                         5000, nullptr, registered, nullptr);
}

static void watcher_vanished(GDBusConnection*, const gchar*, gpointer) {
  tray.shown = FALSE;
  fallback_soon();
}

static void bus_acquired(GDBusConnection* bus, const gchar*, gpointer) {
  tray.bus = G_DBUS_CONNECTION(g_object_ref(bus));
  static const GDBusInterfaceVTable item_vtable = {item_call, item_get, nullptr, {nullptr}};
  static const GDBusInterfaceVTable menu_vtable = {menu_call, menu_get, nullptr, {nullptr}};
  g_autoptr(GDBusNodeInfo) item = g_dbus_node_info_new_for_xml(kItemXml, nullptr);
  g_autoptr(GDBusNodeInfo) menu = g_dbus_node_info_new_for_xml(kMenuXml, nullptr);
  tray.item_id = g_dbus_connection_register_object(bus, "/StatusNotifierItem", item->interfaces[0],
                                                   &item_vtable, nullptr, nullptr, nullptr);
  tray.menu_id = g_dbus_connection_register_object(bus, "/MenuBar", menu->interfaces[0],
                                                   &menu_vtable, nullptr, nullptr, nullptr);
}

static void name_acquired(GDBusConnection* bus, const gchar*, gpointer) {
  if (tray.watcher == 0) {
    tray.watcher = g_bus_watch_name_on_connection(bus, "org.kde.StatusNotifierWatcher",
                                                  G_BUS_NAME_WATCHER_FLAGS_NONE, watcher_appeared,
                                                  watcher_vanished, nullptr, nullptr);
  }
}

void tray_start(const char* title, const char* show_label, const char* quit_label,
                gboolean rtl, TrayCallback on_activate, TrayCallback on_quit,
                gpointer user_data) {
  tray.on_activate = on_activate;
  tray.on_quit = on_quit;
  tray.user_data = user_data;
  if (tray.owner != 0) {
    tray_set_labels(show_label, quit_label, rtl);
    return;
  }
  tray.rtl = rtl;
  g_free(tray.title);
  tray.title = g_strdup(title);
  g_free(tray.show_label);
  tray.show_label = g_strdup(show_label);
  g_free(tray.quit_label);
  tray.quit_label = g_strdup(quit_label);
  if (tray.pixmap == nullptr) tray.pixmap = load_pixmap();
  g_free(tray.name);
  tray.name = g_strdup_printf("org.kde.StatusNotifierItem-%d-1", getpid());
  tray.owner = g_bus_own_name(G_BUS_TYPE_SESSION, tray.name, G_BUS_NAME_OWNER_FLAGS_NONE,
                              bus_acquired, name_acquired, nullptr, nullptr, nullptr);
  fallback_soon();
}

void tray_set_labels(const char* show_label, const char* quit_label, gboolean rtl) {
  if (g_strcmp0(show_label, tray.show_label) == 0 && g_strcmp0(quit_label, tray.quit_label) == 0 && rtl == tray.rtl) return;
  tray.rtl = rtl;
  g_free(tray.show_label);
  tray.show_label = g_strdup(show_label);
  g_free(tray.quit_label);
  tray.quit_label = g_strdup(quit_label);
  tray.revision++;
  if (tray.bus != nullptr && tray.menu_id != 0) {
    g_dbus_connection_emit_signal(tray.bus, nullptr, "/MenuBar", "com.canonical.dbusmenu",
                                  "LayoutUpdated", g_variant_new("(ui)", tray.revision, 0), nullptr);
  }
}

void tray_stop() {
  if (tray.watcher != 0) g_bus_unwatch_name(tray.watcher);
  if (tray.bus != nullptr) {
    if (tray.item_id != 0) g_dbus_connection_unregister_object(tray.bus, tray.item_id);
    if (tray.menu_id != 0) g_dbus_connection_unregister_object(tray.bus, tray.menu_id);
  }
  if (tray.owner != 0) g_bus_unown_name(tray.owner);  // the panel drops the icon
  g_clear_object(&tray.bus);
  if (tray.fallback != 0) g_source_remove(tray.fallback);
  status_icon_stop();
  tray.watcher = tray.item_id = tray.menu_id = tray.owner = tray.fallback = 0;
  tray.shown = FALSE;
}

gboolean tray_shown() { return tray.shown || status_icon_shown(); }
