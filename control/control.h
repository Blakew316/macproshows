// The helper's commands, apart from the machine they act on (backend.h). See control.c.
//
// ANY CHANGE TO THIS FILE, EVEN TO A COMMENT, MAKES THE MAC PRO INSTALL THE HELPER AGAIN AND ASK FOR ITS
// ACCESSIBILITY PERMISSION AGAIN (build.sh fingerprints control/). Change it only when the helper must change.
#ifndef CONTROL_H
#define CONTROL_H
#include <stddef.h>

/// How often the focused text box is looked at while someone is asking about it, in seconds.
extern double control_focus_every;

/// Starts keeping an eye on the focused text box (for `state`). Once, after backend_start.
void control_start(void);
/// Carries out one command line (no newline). Returns 1 when the command has an answer, written to [reply] (no
/// newline either). Safe from several threads at once: commands are carried out one at a time.
int control_handle(const char *line, char *reply, size_t cap);
/// Lets go of every mouse button and modifier key held.
void control_reset(void);
/// Listens on a Unix socket at [path], each connection on a thread of its own, a command a line. Returns (nonzero)
/// only when it can't listen. Asked to quit (SIGTERM, SIGINT), it lets go of what's held first.
int control_serve(const char *path);
#endif
