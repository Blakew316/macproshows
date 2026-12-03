// A stand-in for the Mac in the helper's tests: it writes down each thing it's asked to do (`calls`), and answers
// what the test has set.
#ifndef STUB_H
#define STUB_H
#include "../backend.h"
#include <stdio.h>

#define CALLS 600
extern char calls[CALLS][200];
extern int ncalls;
extern double stub_x, stub_y;
extern Box stub_box;
extern int stub_trusted, stub_set_ok, stub_has_focus, stub_secure;
extern double stub_focus_delay;
extern char stub_label[512], stub_text[4096];
/// When set, each thing written down is also written here, a line each, as it happens (serve.c sets it).
extern FILE *stub_log;

/// Forgets what was written down, and puts the pointer back at 100, 100 on one 1920 by 1080 display.
void stub_clear(void);
/// How many calls have been written down (safe to ask while other threads work).
int stub_count(void);
#endif
