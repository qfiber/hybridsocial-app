#include "my_application.h"

#include <unistd.h>

#include <cstdio>

int main(int argc, char** argv) {
  MyApplication* app = my_application_new();
  const int status = g_application_run(G_APPLICATION(app), argc, argv);
  g_object_unref(app);
  // Flutter destroys its OpenGL context while it is still current, so the
  // driver finishes that in its exit handler, where NVIDIA's crashes. All is
  // shut down by now: leave without the exit handlers.
  fflush(nullptr);
  _exit(status);
}
