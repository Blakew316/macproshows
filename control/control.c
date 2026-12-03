// Woodruff Watch Control: the phone's hands on the Mac Pro. It moves the pointer, clicks, scrolls, strikes and
// holds keys (the modifier and media keys too), and reads and fills the text box with the focus, on Woodruff
// Watch's behalf. It's its own small app so that macOS's Accessibility permission is given to it once and kept:
// Woodruff Watch itself changes with every update and would lose it. For the same reason it knows only the
// simplest things, a key by its code, a pointer by its pixels: what a key is called and what a phone's command
// means are Woodruff Watch's to know (Sources/Keys.swift, Commands.swift), so they can change without this.
//
// ANY CHANGE TO THIS FILE, EVEN TO A COMMENT, MAKES THE MAC PRO INSTALL THE HELPER AGAIN AND ASK FOR ITS
// ACCESSIBILITY PERMISSION AGAIN (build.sh fingerprints control/). Change it only when the helper must change.
//
// It listens on a socket (~/Library/Application Support/Woodruff Watch/control.sock, see mac.m), a command a line.
// Numbers are decimal, FLAGS the modifier keys as CGEventFlags in hex (shift 20000, control 40000, option 80000,
// command 100000, and 200000 and 800000 as macOS marks arrow and function keys), HEX is UTF-8 written as hex.
//   hello                       -> "control 1"
//   state                       -> "T none", or "T HEX(label) HEX(text) SECURE" for the text box with the focus
//                                  ("-" for nothing). T: 1 with the Accessibility permission, 0 without.
//   prompt                      macOS shows its dialog offering the permission's setting
//   move DX DY | place X Y      the pointer, by so much or to a place (it drags when a button is held)
//   scroll DX DY
//   click BUTTON COUNT          BUTTON 0 left, 1 right, 2 middle; COUNT 2 for the second click of a double click
//   press BUTTON DOWN           held (1) or let go (0)
//   key CODE FLAGS [HEX]        a key struck, with those modifiers and any held; HEX: what it types, whatever
//   keydown ... | keyup ...     the keyboard layout says that key is
//   mods FLAGS                  the modifier keys held from now on (each one's own key goes down or up)
//   aux KEY                     a media key (NX_KEYTYPE_*: sound up 0, down 1, mute 7, play 16, next 17...)
//   set HEX                     the focused box's text
//   reset                       every button and modifier held is let go
// Everything is done whether or not the permission is there: only macOS knows what it will let through.
//
// The commands are here; the Mac itself is behind backend.h (mac.m), so that these can be tested anywhere
// (tests/run.sh). Commands are carried out one at a time, in the order they come, whoever sent them. Looking at
// the focused text box can take a while (another app has to answer), so it has a thread of its own and `state`
// says what was last seen: nothing waits for it.
#include "control.h"
#include "backend.h"
#include <math.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

#define SHIFT 0x20000UL
#define CONTROL 0x40000UL
#define OPTION 0x80000UL
#define COMMAND 0x100000UL
#define FLAGS 0xff0000UL        // every bit that says something about modifier keys
#define LINE 20000              // the longest command (a box's whole text, as hex)
#define BUTTONS 3

// The modifier keys with a key of their own, in the order they're pressed (and the reverse of it, let go).
static const struct { unsigned long flag; int code; } modifier[] = { { CONTROL, 59 }, { OPTION, 58 }, { SHIFT, 56 }, { COMMAND, 55 } };
#define MODIFIERS 4

double control_focus_every = 0.3;

static pthread_mutex_t doing = PTHREAD_MUTEX_INITIALIZER;   // one command at a time
static int held;                        // the mouse buttons held, a bit each
static unsigned long mods;              // the modifier keys held
static double part_x, part_y, part_sx, part_sy;     // the parts of a pixel not yet moved, or scrolled

static pthread_mutex_t seeing = PTHREAD_MUTEX_INITIALIZER;  // `seen` and `asked`
static char seen[9400] = "none";        // the focused text box as last looked at, as `state` says it
static double asked;                    // when `state` was last asked

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}

// MARK: Text

static int digit(char c) {
    return c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : c >= 'A' && c <= 'F' ? c - 'A' + 10 : -1;
}

/// The bytes written as hex in [hex], up to the first thing that isn't a pair of hex digits. Always ends with 0.
static void unhex(const char *hex, char *out, size_t cap) {
    size_t n = 0;
    while (n + 1 < cap && digit(hex[0]) >= 0 && digit(hex[1]) >= 0) { out[n++] = (char)(digit(hex[0]) << 4 | digit(hex[1])); hex += 2; }
    out[n] = 0;
}

/// [text] as hex, "-" when it's empty.
static void tohex(const char *text, char *out, size_t cap) {
    size_t n = 0;
    for (; *text && n + 3 <= cap; text++, n += 2) sprintf(out + n, "%02x", (unsigned char)*text);
    if (n == 0) snprintf(out, cap, "-"); else out[n] = 0;
}

/// The character at [*at] in UTF-8, moving [*at] past it; 0 at the end. Bytes that aren't UTF-8 are skipped.
static unsigned character(const char **at) {
    const unsigned char *s = (const unsigned char *)*at;
    while (*s) {
        unsigned c = *s++, more = c < 0x80 ? 0 : (c >> 5) == 6 ? 1 : (c >> 4) == 14 ? 2 : (c >> 3) == 30 ? 3 : 9;
        if (more == 9) continue;
        if (more) c &= 0x3f >> more;
        unsigned i = 0;
        for (; i < more && (s[i] & 0xc0) == 0x80; i++) c = c << 6 | (s[i] & 0x3f);
        if (i < more) continue;
        s += more;
        *at = (const char *)s;
        return c;
    }
    *at = (const char *)s;
    return 0;
}

/// The character [c] as UTF-16 in [out] (room for two). Returns how many units: none for what isn't a character.
static int utf16(unsigned c, unsigned short *out) {
    if (c < 0x10000) { out[0] = (unsigned short)c; return 1; }
    if (c >= 0x110000) return 0;
    c -= 0x10000;
    out[0] = (unsigned short)(0xd800 | c >> 10);
    out[1] = (unsigned short)(0xdc00 | (c & 0x3ff));
    return 2;
}

/// [utf8] as UTF-16, [cap] units at most. Returns how many.
static int units(const char *utf8, unsigned short *out, int cap) {
    int n = 0;
    unsigned c;
    while (n + 2 <= cap && (c = character(&utf8)) != 0) n += utf16(c, out + n);
    return n;
}

// MARK: The pointer

static int dragging(void) {
    for (int b = 0; b < BUTTONS; b++) if (held & 1 << b) return b;
    return -1;
}

static void place(double x, double y) {
    Box a = backend_screens();
    if (x > a.x + a.w - 1) x = a.x + a.w - 1;
    if (y > a.y + a.h - 1) y = a.y + a.h - 1;
    if (x < a.x) x = a.x;
    if (y < a.y) y = a.y;
    backend_pointer(x, y, dragging(), mods);
}

/// The whole pixels in [*part] once [more] is added, the rest kept for next time.
static double whole(double *part, double more) {
    *part += more;
    double n = trunc(*part);
    *part -= n;
    return n;
}

static void move(double dx, double dy) {
    double mx = whole(&part_x, dx), my = whole(&part_y, dy), x, y;
    if (mx == 0 && my == 0) return;
    backend_where(&x, &y);
    place(x + mx, y + my);
}

static void scroll(double dx, double dy) {
    double sx = whole(&part_sx, dx), sy = whole(&part_sy, dy);
    if (sx != 0 || sy != 0) backend_scroll((int)sx, (int)sy, mods);
}

static void press(int button, int down) {
    if (((held >> button) & 1) == down) return;
    held ^= 1 << button;
    backend_button(button, down, 1, mods);
}

// MARK: Keys

static void strike(int code, unsigned long flags, const unsigned short *chars, int n) {
    backend_key(code, 1, flags, chars, n);
    backend_key(code, 0, flags, chars, n);
}

static void hold(unsigned long want) {
    for (int i = 0; i < MODIFIERS; i++)
        if ((want & modifier[i].flag) && !(mods & modifier[i].flag)) { mods |= modifier[i].flag; backend_key(modifier[i].code, 1, mods, NULL, 0); }
    for (int i = MODIFIERS - 1; i >= 0; i--)
        if (!(want & modifier[i].flag) && (mods & modifier[i].flag)) { mods &= ~modifier[i].flag; backend_key(modifier[i].code, 0, mods, NULL, 0); }
    mods = want;
}

/// [utf8] typed a character at a time, as itself (no modifier applies): for a box that wouldn't be filled.
static void type(const char *utf8) {
    unsigned c;
    unsigned short u[2];
    while ((c = character(&utf8)) != 0) {
        int n = utf16(c, u);
        if (c == '\n' || c == '\r') strike(36, 0, NULL, 0);
        else if (c == '\t') strike(48, 0, NULL, 0);
        else if (n) strike(0, 0, u, n);
    }
}

static void set(const char *utf8) {
    if (backend_set(utf8)) return;
    // Some boxes won't take it that way: everything in them chosen, then typed over.
    strike(0, mods | COMMAND, NULL, 0);
    if (utf8[0]) type(utf8); else strike(51, 0, NULL, 0);
}

static void reset(void) {
    for (int b = 0; b < BUTTONS; b++) press(b, 0);
    hold(0);
    part_x = part_y = part_sx = part_sy = 0;
}

void control_reset(void) {
    pthread_mutex_lock(&doing);
    reset();
    pthread_mutex_unlock(&doing);
}

// MARK: The text box with the focus

static void *watch(void *unused) {
    (void)unused;
    for (;;) {
        usleep((useconds_t)(control_focus_every * 1e6));
        pthread_mutex_lock(&seeing);
        int wanted = now() - asked < 3;
        pthread_mutex_unlock(&seeing);
        if (!wanted) continue;
        char label[512] = "", text[4096] = "", hl[1030], ht[8200], line[sizeof seen] = "none";
        int secure = 0;
        if (backend_trusted() && backend_focus(label, sizeof label, text, sizeof text, &secure)) {
            tohex(label, hl, sizeof hl);
            tohex(secure ? "" : text, ht, sizeof ht);
            snprintf(line, sizeof line, "%s %s %d", hl, ht, secure ? 1 : 0);
        }
        pthread_mutex_lock(&seeing);
        memcpy(seen, line, sizeof seen);
        pthread_mutex_unlock(&seeing);
    }
    return NULL;
}

static void started(void) {
    pthread_t t;
    if (pthread_create(&t, NULL, watch, NULL) == 0) pthread_detach(t);
}

void control_start(void) {
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    pthread_once(&once, started);
}

// MARK: Commands

/// The next word of [*at] as a number; 0 (and [*at] left alone) when it isn't one, or is beyond any pixel or key.
static int number(const char **at, double *out) {
    char *end;
    double v = strtod(*at, &end);
    if (end == *at || !isfinite(v) || fabs(v) > 1e9 || (*end && *end != ' ')) return 0;
    *at = end;
    *out = v;
    return 1;
}

/// The next word of [*at] as a whole number from [low] to [high].
static int whole_number(const char **at, int low, int high, int *out) {
    double v;
    const char *was = *at;
    if (!number(at, &v) || v != trunc(v) || v < low || v > high) { *at = was; return 0; }
    *out = (int)v;
    return 1;
}

/// The next word of [*at] as modifier flags (hex); none when there's no word.
static unsigned long flags(const char **at) {
    char *end;
    unsigned long v = strtoul(*at, &end, 16);
    *at = end;
    return v & FLAGS;
}

static void key(const char *args, int down, int up) {
    int code;
    if (!whole_number(&args, 0, 65535, &code)) return;
    unsigned long with = flags(&args) | mods;
    char text[64];
    unsigned short u[20];
    while (*args == ' ') args++;
    unhex(args, text, sizeof text);
    int n = units(text, u, 20);
    if (down) backend_key(code, 1, with, n ? u : NULL, n);
    if (up) backend_key(code, 0, with, n ? u : NULL, n);
}

int control_handle(const char *line, char *reply, size_t cap) {
    while (*line == ' ') line++;
    const char *args = strchr(line, ' ');
    size_t word = args ? (size_t)(args - line) : strlen(line);
    if (!args) args = "";
    #define IS(name) (word == strlen(name) && strncmp(line, name, word) == 0)
    if (IS("hello")) { snprintf(reply, cap, "control 1"); return 1; }
    if (IS("state")) {
        int trusted = backend_trusted();
        pthread_mutex_lock(&seeing);
        asked = now();
        snprintf(reply, cap, "%d %s", trusted ? 1 : 0, trusted ? seen : "none");
        pthread_mutex_unlock(&seeing);
        return 1;
    }
    double a, b;
    int i, j;
    pthread_mutex_lock(&doing);
    if (IS("move")) { if (number(&args, &a) && number(&args, &b)) move(a, b); }
    else if (IS("place")) { if (number(&args, &a) && number(&args, &b)) place(a, b); }
    else if (IS("scroll")) { if (number(&args, &a) && number(&args, &b)) scroll(a, b); }
    else if (IS("click")) {
        if (whole_number(&args, 0, BUTTONS - 1, &i) && whole_number(&args, 1, 3, &j)) { backend_button(i, 1, j, mods); backend_button(i, 0, j, mods); }
    }
    else if (IS("press")) { if (whole_number(&args, 0, BUTTONS - 1, &i) && whole_number(&args, 0, 1, &j)) press(i, j); }
    else if (IS("key")) key(args, 1, 1);
    else if (IS("keydown")) key(args, 1, 0);
    else if (IS("keyup")) key(args, 0, 1);
    else if (IS("mods")) hold(flags(&args));
    else if (IS("aux")) { if (whole_number(&args, 0, 31, &i)) backend_aux(i); }
    else if (IS("set")) {
        char *text = malloc(LINE);
        if (text) { while (*args == ' ') args++; unhex(args, text, LINE); set(text); free(text); }
    }
    else if (IS("reset")) reset();
    else if (IS("prompt")) backend_prompt();
    #undef IS
    pthread_mutex_unlock(&doing);
    return 0;
}

// MARK: The socket

static void *connection(void *arg) {
    int fd = (int)(long)arg;
    char *line = malloc(LINE), *reply = malloc(LINE), in[4096];
    size_t n = 0;
    int skipping = 0;       // inside a line too long to be a command
    ssize_t got;
    backend_thread();
    while (line && reply && (got = read(fd, in, sizeof in)) > 0) {
        for (ssize_t i = 0; i < got; i++) {
            if (in[i] != '\n') {
                if (n + 1 < LINE) line[n++] = in[i]; else skipping = 1;
                continue;
            }
            line[n] = 0;
            if (!skipping && control_handle(line, reply, LINE - 1)) {
                strcat(reply, "\n");
                if (write(fd, reply, strlen(reply)) < 0) goto gone;
            }
            n = 0;
            skipping = 0;
        }
    }
gone:
    free(line);
    free(reply);
    close(fd);
    return NULL;
}

static void *quitting(void *arg) {
    int which;
    sigwait((sigset_t *)arg, &which);
    control_reset();
    _exit(0);
}

int control_serve(const char *path) {
    // Asked to quit, it lets go of what's held first. The asking is heard by a thread that waits for it and by no
    // other, so it's blocked here before any thread is made.
    static sigset_t quit;
    sigemptyset(&quit);
    sigaddset(&quit, SIGTERM);
    sigaddset(&quit, SIGINT);
    pthread_sigmask(SIG_BLOCK, &quit, NULL);
    signal(SIGPIPE, SIG_IGN);
    backend_start();
    control_start();
    pthread_t t;
    if (pthread_create(&t, NULL, quitting, &quit) == 0) pthread_detach(t);

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof addr);
    addr.sun_family = AF_UNIX;
    if (strlen(path) >= sizeof addr.sun_path) return 1;
    strcpy(addr.sun_path, path);
    unlink(path);
    int s = socket(AF_UNIX, SOCK_STREAM, 0);
    if (s < 0 || bind(s, (struct sockaddr *)&addr, sizeof addr) || listen(s, 8)) return 1;
    chmod(path, 0600);
    for (;;) {
        int c = accept(s, NULL, NULL);
        if (c < 0) { usleep(50000); continue; }
        if (pthread_create(&t, NULL, connection, (void *)(long)c) == 0) pthread_detach(t); else close(c);
    }
}
