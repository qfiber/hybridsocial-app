#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include <cstring>

#include "flutter/generated_plugin_registrant.h"
#include "tray.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  FlMethodChannel* window_channel;
  GtkWindow* window;
};

// What closing the window does, as chosen in the settings
// (hybridsocial/window, setCloseAction): hide it in the tray, minimize it to
// the taskbar, or quit. The tray only once a panel has taken the icon;
// minimizing until then.
typedef enum { CLOSE_TRAY, CLOSE_MINIMIZE, CLOSE_QUIT } CloseAction;
static CloseAction close_action = CLOSE_TRAY;
static gboolean quitting = FALSE;

// Clicking the tray icon takes the focus from the window first: one that had
// it a moment ago counts as in front.
static gint64 focus_lost_at = 0;

static void show_window(GtkWindow* window) {
  if (!gtk_widget_get_visible(GTK_WIDGET(window))) {
    // On Wayland a hidden window comes back with a new surface, which Flutter
    // only looks for when its view is mapped: map the view after the window.
    GtkWidget* view = gtk_bin_get_child(GTK_BIN(window));
    gtk_widget_hide(view);
    gtk_widget_show(GTK_WIDGET(window));
    gtk_widget_show(view);
    gtk_widget_grab_focus(view);
  }
  gtk_window_deiconify(window);
  gtk_window_present_with_time(window, GDK_CURRENT_TIME);
}

static gboolean window_focus_out_cb(GtkWidget*, GdkEvent*, gpointer) {
  focus_lost_at = g_get_monotonic_time();
  return FALSE;
}

static void tray_activate(gpointer user_data) {
  GtkWindow* window = GTK_WINDOW(user_data);
  const gboolean in_front =
      gtk_widget_get_visible(GTK_WIDGET(window)) &&
      (gtk_window_is_active(window) ||
       g_get_monotonic_time() - focus_lost_at < 400 * G_TIME_SPAN_MILLISECOND);
  if (in_front) {
    gtk_widget_hide(GTK_WIDGET(window));
  } else {
    show_window(window);
  }
}

static void tray_quit(gpointer user_data) {
  quitting = TRUE;
  // As closing it does, so that Flutter shuts down; the app ends with its last
  // window.
  gtk_widget_destroy(GTK_WIDGET(user_data));
}

static gboolean window_delete_cb(GtkWidget* widget, GdkEvent* event,
                                 gpointer user_data) {
  if (quitting || close_action == CLOSE_QUIT) return FALSE;
  if (close_action == CLOSE_TRAY && tray_shown()) {
    gtk_widget_hide(widget);
  } else {
    gtk_window_iconify(GTK_WINDOW(widget));
  }
  return TRUE;
}

static const gchar* string_arg(FlValue* args, const char* key,
                               const gchar* fallback) {
  FlValue* v = fl_value_lookup_string(args, key);
  return v != nullptr && fl_value_get_type(v) == FL_VALUE_TYPE_STRING
             ? fl_value_get_string(v)
             : fallback;
}

static void window_method_cb(FlMethodChannel* channel, FlMethodCall* call,
                             gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  g_autoptr(FlMethodResponse) response = nullptr;
  const gchar* name = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);
  if (strcmp(name, "setCloseAction") == 0 && args != nullptr &&
      fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
    const gchar* action = string_arg(args, "action", "tray");
    close_action = strcmp(action, "quit") == 0       ? CLOSE_QUIT
                   : strcmp(action, "minimize") == 0 ? CLOSE_MINIMIZE
                                                     : CLOSE_TRAY;
    FlValue* rtl = fl_value_lookup_string(args, "rtl");
    if (close_action == CLOSE_TRAY && self->window != nullptr) {
      tray_start(string_arg(args, "title", "HybridSocial"),
                 string_arg(args, "show", "HybridSocial"),
                 string_arg(args, "quit", "Quit"),
                 rtl != nullptr && fl_value_get_type(rtl) == FL_VALUE_TYPE_BOOL &&
                     fl_value_get_bool(rtl),
                 tray_activate, tray_quit, self->window);
    } else {
      tray_stop();
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (strcmp(name, "show") == 0) {
    if (self->window != nullptr) show_window(self->window);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(call, response, nullptr);
}

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  // Started again from the menu: one window, brought back from wherever it is.
  if (self->window != nullptr) {
    show_window(self->window);
    return;
  }

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  gtk_window_set_default_size(window, 1280, 720);

  // If you want to use a header bar, uncomment the following lines.
  // Header bars are commonly used in GNOME based desktop environments and
  // allow additional widgets to be added to the title bar.
  // See https://docs.gtk.org/gtk3/class.HeaderBar.html
  // GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
  // gtk_widget_show(GTK_WIDGET(header_bar));
  // gtk_header_bar_set_show_close_button(header_bar, TRUE);
  // gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));

  gtk_window_set_title(window, "HybridSocial");
  g_signal_connect(window, "delete-event", G_CALLBACK(window_delete_cb),
                   nullptr);
  g_signal_connect(window, "focus-out-event", G_CALLBACK(window_focus_out_cb),
                   nullptr);
  self->window = window;

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->window_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "hybridsocial/window", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->window_channel,
                                            window_method_cb, self, nullptr);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// The browser comes back from signing in by starting the app again with a link.
// With one window only, this copy ends before its Dart code runs, so the link is
// handed to the app that waits for it from here, as DesktopSignIn.handOver does
// (lib/core/desktop_sign_in.dart, which has the same scheme and port).
static void hand_over_link(char** arguments) {
  for (char** a = arguments; *a != nullptr; a++) {
    if (!g_str_has_prefix(*a, APPLICATION_ID ":")) continue;
    g_autoptr(GSocketClient) client = g_socket_client_new();
    g_socket_client_set_enable_proxy(client, FALSE);
    g_socket_client_set_timeout(client, 2);
    g_autoptr(GError) error = nullptr;
    g_autoptr(GSocketConnection) connection = g_socket_client_connect_to_host(
        client, "127.0.0.1", 43823, nullptr, &error);
    // Nobody is signing in: only the window comes back.
    if (connection == nullptr) return;
    g_autofree gchar* line = g_strconcat(*a, "\n", nullptr);
    if (!g_output_stream_write_all(
            g_io_stream_get_output_stream(G_IO_STREAM(connection)), line,
            strlen(line), nullptr, nullptr, &error)) {
      g_warning("Failed to hand over the link: %s", error->message);
    }
    return;
  }
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  if (g_application_get_is_remote(application)) {
    hand_over_link(self->dart_entrypoint_arguments);
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  g_clear_object(&self->window_channel);
  tray_stop();
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_DEFAULT_FLAGS, nullptr));
}
