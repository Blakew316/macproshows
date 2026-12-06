// What the helper (control.c) needs of the machine it runs on: the Mac (mac.m), or, for the tests, a stand-in that
// only writes down what it was asked (tests/stub.c).
//
// ANY CHANGE TO THIS FILE, EVEN TO A COMMENT, MAKES THE MAC PRO INSTALL THE HELPER AGAIN AND ASK FOR ITS
// ACCESSIBILITY PERMISSION AGAIN (build.sh fingerprints control/). Change it only when the helper must change.
#ifndef BACKEND_H
#define BACKEND_H
#include <stddef.h>

typedef struct { double x, y, w, h; } Box;

/// Once, before anything else.
void backend_start(void);
/// At the start of each thread that carries out commands (the Mac gives it the priority of something the user is
/// waiting on).
void backend_thread(void);
/// Whether macOS's Accessibility permission has been given to this helper.
int backend_trusted(void);
/// Asks macOS to show its dialog offering to open the permission's setting.
void backend_prompt(void);
/// Where the pointer is.
void backend_where(double *x, double *y);
/// All the displays together.
Box backend_screens(void);
/// The pointer moved to x, y. [button]: the mouse button held down as it moves (0 left, 1 right, 2 middle), -1 for
/// none. [flags]: the modifier keys held, as CGEventFlags (as in every [flags] below).
void backend_pointer(double x, double y, int button, unsigned long flags);
/// A mouse button down (1) or up (0); [count]: 1, or 2 for the second click of a double click.
void backend_button(int button, int down, int count, unsigned long flags);
/// Scrolled by so many pixels.
void backend_scroll(int dx, int dy, unsigned long flags);
/// A key down (1) or up (0) by its virtual key code. [chars], when [n] > 0: the UTF-16 it types, whatever the
/// keyboard layout says that key is.
void backend_key(int code, int down, unsigned long flags, const unsigned short *chars, int n);
/// A media key struck: one of NX_KEYTYPE_* (sound up 0, sound down 1, brightness up 2, brightness down 3, mute 7,
/// play 16, next 17, previous 18...).
void backend_aux(int key);
/// The text box with the keyboard's focus, in whatever app has it: its label and its text (UTF-8, cut to fit), and
/// whether it hides what's typed. Returns 0 when no text box has the focus. May take a moment.
int backend_focus(char *label, size_t lcap, char *text, size_t tcap, int *secure);
/// Makes [utf8] the text of whatever has the keyboard's focus. Returns 0 only when something has the focus and
/// wouldn't take it that way (it's then typed in instead): with nothing to fill, there's nothing to do, and 1.
int backend_set(const char *utf8);
#endif
