// The helper's stand-in for the Mac: see stub.h.
#include "stub.h"
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

char calls[CALLS][200];
int ncalls;
double stub_x = 100, stub_y = 100;
Box stub_box = { 0, 0, 1920, 1080 };
int stub_trusted = 1, stub_set_ok = 1, stub_has_focus = 0, stub_secure = 0;
double stub_focus_delay = 0;
char stub_label[512] = "", stub_text[4096] = "";
FILE *stub_log;
static pthread_mutex_t writing = PTHREAD_MUTEX_INITIALIZER;

static void note(const char *format, ...) {
    va_list a;
    va_start(a, format);
    pthread_mutex_lock(&writing);
    char line[sizeof calls[0]];
    vsnprintf(line, sizeof line, format, a);
    if (ncalls < CALLS) strcpy(calls[ncalls++], line);
    if (stub_log) { fprintf(stub_log, "%s\n", line); fflush(stub_log); }
    pthread_mutex_unlock(&writing);
    va_end(a);
}

void stub_clear(void) {
    pthread_mutex_lock(&writing);
    ncalls = 0;
    pthread_mutex_unlock(&writing);
    stub_x = 100; stub_y = 100;
    stub_box = (Box){ 0, 0, 1920, 1080 };
}

int stub_count(void) {
    pthread_mutex_lock(&writing);
    int n = ncalls;
    pthread_mutex_unlock(&writing);
    return n;
}

void backend_start(void) {}
void backend_thread(void) {}
int backend_trusted(void) { return stub_trusted; }
void backend_prompt(void) { note("prompt"); }
void backend_where(double *x, double *y) { *x = stub_x; *y = stub_y; }
Box backend_screens(void) { return stub_box; }

void backend_pointer(double x, double y, int button, unsigned long flags) {
    stub_x = x; stub_y = y;
    note("pointer %.0f %.0f %d %lx", x, y, button, flags);
}

void backend_button(int button, int down, int count, unsigned long flags) { note("button %d %d %d %lx", button, down, count, flags); }
void backend_scroll(int dx, int dy, unsigned long flags) { note("scroll %d %d %lx", dx, dy, flags); }

void backend_key(int code, int down, unsigned long flags, const unsigned short *chars, int n) {
    char text[100] = "";
    for (int i = 0; i < n && i < 20; i++) sprintf(text + strlen(text), "%s%04x", i ? "," : " ", chars[i]);
    note("key %d %d %lx%s", code, down, flags, text);
}

void backend_aux(int key) { note("aux %d", key); }

int backend_focus(char *label, size_t lcap, char *text, size_t tcap, int *secure) {
    if (stub_focus_delay > 0) usleep((useconds_t)(stub_focus_delay * 1e6));
    if (!stub_has_focus) return 0;
    snprintf(label, lcap, "%s", stub_label);
    snprintf(text, tcap, "%s", stub_text);
    *secure = stub_secure;
    return 1;
}

int backend_set(const char *utf8) { note("set %s", utf8); return stub_set_ok; }
