#ifndef RUNNER_TRAY_H_
#define RUNNER_TRAY_H_

#include <glib.h>

// The app's icon in the tray beside the clock: a StatusNotifierItem over
// D-Bus, as KDE Plasma, Xfce, Cinnamon, MATE and GNOME with the AppIndicator
// extension show them. Clicking it calls on_activate; its menu has
// show/hide and quit.
typedef void (*TrayCallback)(gpointer user_data);

void tray_start(const char* title, const char* show_label,
                const char* quit_label, gboolean rtl,
                TrayCallback on_activate, TrayCallback on_quit,
                gpointer user_data);

// New words for the menu, in the language just chosen.
void tray_set_labels(const char* show_label, const char* quit_label,
                     gboolean rtl);

void tray_stop();

// Whether a tray took the icon: without one, hiding the window would leave
// no way back to it.
gboolean tray_shown();

#endif  // RUNNER_TRAY_H_
