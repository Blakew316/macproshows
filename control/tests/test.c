// The helper's commands (control.c), with a stand-in for the Mac that writes down what it's asked to do (stub.c):
// control/tests/run.sh
#include "../control.h"
#include "stub.h"
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

static int passed, failed;
static const char *current;

#define CHECK(what, words) do { if (what) passed++; else { failed++; printf("  FAILED in \"%s\": %s (test.c:%d)\n", current, words, __LINE__); } } while (0)

/// What the stand-in wrote down, one thing a line.
static const char *written(void) {
    static char all[CALLS * 200];
    all[0] = 0;
    for (int i = 0; i < ncalls; i++) { strcat(all, calls[i]); strcat(all, "\n"); }
    return all;
}

/// The stand-in was asked exactly [want] (one thing a line) since it was last cleared.
#define WROTE(want) do { const char *got = written(); int same = strcmp(got, want) == 0; \
    if (same) passed++; else { failed++; printf("  FAILED in \"%s\" (test.c:%d)\n    got:    %s\n    wanted: %s\n", current, __LINE__, got, want); } } while (0)

static char reply[20000];

/// One command; its answer, "" when it has none.
static const char *say(const char *line) {
    reply[0] = 0;
    if (!control_handle(line, reply, sizeof reply)) reply[0] = 0;
    return reply;
}

static double now(void) {
    struct timeval t;
    gettimeofday(&t, NULL);
    return t.tv_sec + t.tv_usec / 1e6;
}

static void test(const char *name) {
    current = name;
    say("reset");
    stub_clear();
    stub_trusted = 1; stub_set_ok = 1; stub_has_focus = 0; stub_secure = 0; stub_focus_delay = 0;
    printf("     %s\n", name);
}

/// Waits (two seconds at most) until `state` answers [want].
static int state_becomes(const char *want) {
    for (int i = 0; i < 200; i++) {
        if (strcmp(say("state"), want) == 0) return 1;
        usleep(10000);
    }
    return 0;
}

static void pointer(void) {
    test("the pointer moves by what it's told, from where it is");
    say("move 3 4");
    WROTE("pointer 103 104 -1 0\n");

    test("parts of a pixel add up instead of being lost");
    say("move 0.4 0"); say("move 0.4 0");
    WROTE("");
    say("move 0.4 -0.5");
    WROTE("pointer 101 100 -1 0\n");
    say("move 0 -0.6");
    WROTE("pointer 101 100 -1 0\npointer 101 99 -1 0\n");

    test("the pointer stops at the edge of the displays");
    say("move -500 5000");
    WROTE("pointer 0 1079 -1 0\n");
    stub_clear();
    stub_box = (Box){ -1280, 0, 3200, 1080 };
    say("move -5000 0");
    WROTE("pointer -1280 100 -1 0\n");

    test("a move that isn't a number moves nothing");
    say("move nan 4"); say("move inf 1"); say("move"); say("move x y"); say("move 1e300 1"); say("scroll 1 -1e300");
    WROTE("");

    test("the pointer can be put at a place");
    say("place 640 360");
    WROTE("pointer 640 360 -1 0\n");
    say("place 99999 -5");
    WROTE("pointer 640 360 -1 0\npointer 1919 0 -1 0\n");
}

static void buttons(void) {
    test("a click is the button down and up");
    say("click 0 1");
    WROTE("button 0 1 1 0\nbutton 0 0 1 0\n");

    test("a right click, and the second click of a double click");
    say("click 1 1"); say("click 0 2");
    WROTE("button 1 1 1 0\nbutton 1 0 1 0\nbutton 0 1 2 0\nbutton 0 0 2 0\n");

    test("a button that doesn't exist isn't clicked");
    say("click 7 1"); say("click -1 1"); say("press 3 1");
    WROTE("");

    test("the pointer drags while a button is held");
    say("press 0 1"); say("move 5 0"); say("press 0 0"); say("move 5 0");
    WROTE("button 0 1 1 0\npointer 105 100 0 0\nbutton 0 0 1 0\npointer 110 100 -1 0\n");

    test("holding what's held, or letting go of what isn't, does nothing");
    say("press 0 1"); say("press 0 1"); say("press 0 0"); say("press 0 0");
    WROTE("button 0 1 1 0\nbutton 0 0 1 0\n");

    test("scrolling keeps the parts of a pixel too");
    say("scroll 0 0.5"); say("scroll 0 0.25");
    WROTE("");
    say("scroll 3 0.5");
    WROTE("scroll 3 1 0\n");
}

static void keys(void) {
    test("a key is struck: down, then up");
    say("key 36 0");
    WROTE("key 36 1 0\nkey 36 0 0\n");

    test("a key struck with Command");
    say("key 8 100000");
    WROTE("key 8 1 100000\nkey 8 0 100000\n");

    test("a key can be held and let go");
    say("keydown 123 a00000"); say("keyup 123 a00000");
    WROTE("key 123 1 a00000\nkey 123 0 a00000\n");

    test("a key can be given the text it types");
    say("key 4 20000 48"); say("key 0 0 c3a9"); say("key 0 0 f09f9880");
    WROTE("key 4 1 20000 0048\nkey 4 0 20000 0048\nkey 0 1 0 00e9\nkey 0 0 0 00e9\nkey 0 1 0 d83d,de00\nkey 0 0 0 d83d,de00\n");

    test("flags that aren't modifier keys are left off");
    say("key 36 ffffffff");
    WROTE("key 36 1 ff0000\nkey 36 0 ff0000\n");

    test("text that isn't whole hex stops where it stops being hex") ;
    say("key 0 0 c3a9zz41"); say("key 0 0 4"); say("key 0 0 4g");
    WROTE("key 0 1 0 00e9\nkey 0 0 0 00e9\nkey 0 1 0\nkey 0 0 0\nkey 0 1 0\nkey 0 0 0\n");

    test("a key code that can't be one isn't struck");
    say("key -1 0"); say("key 70000 0"); say("key"); say("key x");
    WROTE("");

    test("a media key");
    say("aux 16"); say("aux 99"); say("aux -1");
    WROTE("aux 16\n");
}

static void modifiers(void) {
    test("a modifier key held is its own key going down, and marks what follows");
    say("mods 100000");
    say("click 0 1"); say("key 48 0"); say("move 2 0"); say("scroll 0 3");
    WROTE("key 55 1 100000\nbutton 0 1 1 100000\nbutton 0 0 1 100000\nkey 48 1 100000\nkey 48 0 100000\n"
          "pointer 102 100 -1 100000\nscroll 0 3 100000\n");
    stub_clear();
    say("mods 0");
    WROTE("key 55 0 0\n");

    test("only the modifier keys that change are pressed or let go");
    say("mods 100000"); say("mods 120000"); say("mods 20000");
    WROTE("key 55 1 100000\nkey 56 1 120000\nkey 55 0 20000\n");
    stub_clear();
    say("mods 20000");
    WROTE("");

    test("Control, Option, Shift and Command each have their key");
    say("mods 1e0000");
    WROTE("key 59 1 40000\nkey 58 1 c0000\nkey 56 1 e0000\nkey 55 1 1e0000\n");
    stub_clear();
    say("mods 0");
    WROTE("key 55 0 e0000\nkey 56 0 c0000\nkey 58 0 40000\nkey 59 0 0\n");

    test("a key's own modifiers are added to the ones held");
    say("mods 20000"); say("key 8 100000");
    WROTE("key 56 1 20000\nkey 8 1 120000\nkey 8 0 120000\n");

    test("reset lets go of everything held");
    say("press 0 1"); say("press 1 1"); say("mods 180000"); say("move 0.4 0");
    stub_clear();
    say("reset");
    WROTE("button 0 0 1 180000\nbutton 1 0 1 180000\nkey 55 0 80000\nkey 58 0 0\n");
    stub_clear();
    say("move 0.4 0"); say("move 0.4 0");
    WROTE("");
}

static void boxes(void) {
    test("hello says which helper this is");
    CHECK(strcmp(say("hello"), "control 1") == 0, reply);

    test("state says whether the permission is given, and that no text box has the focus");
    CHECK(state_becomes("1 none"), reply);
    stub_trusted = 0;
    CHECK(strcmp(say("state"), "0 none") == 0, reply);

    test("state describes the text box with the focus, a moment after it gets it");
    stub_has_focus = 1;
    strcpy(stub_label, "Search"); strcpy(stub_text, "the wire");
    CHECK(state_becomes("1 536561726368 7468652077697265 0"), reply);
    strcpy(stub_label, ""); strcpy(stub_text, ""); stub_secure = 1;
    CHECK(state_becomes("1 - - 1"), reply);
    stub_has_focus = 0;
    CHECK(state_becomes("1 none"), reply);

    test("without the permission no text box is looked for");
    stub_has_focus = 1; strcpy(stub_label, "Search"); strcpy(stub_text, "x");
    stub_trusted = 0;
    usleep(100000);
    CHECK(state_becomes("0 none"), reply);

    test("a slow look at the text box holds up neither state nor the pointer");
    stub_has_focus = 1; strcpy(stub_label, "Name"); strcpy(stub_text, "");
    stub_focus_delay = 0.5;
    say("state");
    usleep(150000);                     // the look is under way, and will take half a second
    double began = now();
    say("state"); say("move 3 0"); say("click 0 1");
    double took = now() - began;
    CHECK(took < 0.1, "they waited for the look");
    CHECK(stub_count() == 3, "moved and clicked meanwhile");
    stub_focus_delay = 0;
    CHECK(state_becomes("1 4e616d65 - 0"), reply);

    test("set fills the text box");
    say("set 68692074686572c3a9");
    WROTE("set hi ther\xc3\xa9\n");

    test("a box that won't be filled has everything chosen and typed over");
    stub_set_ok = 0;
    say("set 6f6b0a");
    WROTE("set ok\n\nkey 0 1 100000\nkey 0 0 100000\nkey 0 1 0 006f\nkey 0 0 0 006f\nkey 0 1 0 006b\nkey 0 0 0 006b\nkey 36 1 0\nkey 36 0 0\n");
    stub_clear();
    say("set");
    WROTE("set \nkey 0 1 100000\nkey 0 0 100000\nkey 51 1 0\nkey 51 0 0\n");

    test("prompt asks macOS to offer the permission");
    say("prompt");
    WROTE("prompt\n");

    test("what isn't a command is let pass");
    CHECK(strcmp(say("dance 1 2"), "") == 0, reply);
    CHECK(strcmp(say(""), "") == 0, reply);
    CHECK(strcmp(say("   "), "") == 0, reply);
    WROTE("");
}

static char sock[200];

static void *serve(void *unused) {
    (void)unused;
    control_serve(sock);
    return NULL;
}

static int connected(void) {
    struct sockaddr_un a;
    memset(&a, 0, sizeof a);
    a.sun_family = AF_UNIX;
    strncpy(a.sun_path, sock, sizeof a.sun_path - 1);
    for (int i = 0; i < 200; i++) {
        int s = socket(AF_UNIX, SOCK_STREAM, 0);
        if (connect(s, (struct sockaddr *)&a, sizeof a) == 0) return s;
        close(s);
        usleep(10000);
    }
    return -1;
}

/// [text] sent down [s].
static void put(int s, const char *text) {
    size_t n = strlen(text);
    CHECK(write(s, text, n) == (ssize_t)n, "sent");
}

/// A line read from [s] (two seconds at most); "" when none came.
static const char *heard(int s) {
    static char line[20000];
    size_t n = 0;
    struct timeval wait = { 2, 0 };
    setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &wait, sizeof wait);
    while (n + 1 < sizeof line && read(s, line + n, 1) == 1 && line[n] != '\n') n++;
    line[n] = 0;
    return line;
}

static void lines(void) {
    snprintf(sock, sizeof sock, "/tmp/control-test-%d.sock", (int)getpid());
    pthread_t t;
    pthread_create(&t, NULL, serve, NULL);
    int a = connected(), b = connected();

    test("commands come a line each, and an answer goes to whoever asked");
    CHECK(a >= 0 && b >= 0, "connected");
    stub_clear();
    put(a, "move 3 4\nclick 0 1\nhello\n");
    CHECK(strcmp(heard(a), "control 1") == 0, "the asker is answered");
    WROTE("pointer 103 104 -1 0\nbutton 0 1 1 0\nbutton 0 0 1 0\n");
    put(b, "state\n");
    CHECK(strncmp(heard(b), "1 ", 2) == 0, "and so is the other, on its own connection");

    test("a command cut in two arrives whole");
    put(a, "mo"); usleep(30000); put(a, "ve 1 1\nhello\n");
    heard(a);
    WROTE("pointer 101 101 -1 0\n");

    test("a line too long to be a command is dropped, and the next one is still heard");
    char *big = malloc(300001);
    memset(big, 'a', 299999); big[299999] = '\n'; big[300000] = 0;
    put(a, big);
    free(big);
    put(a, "click 0 1\nhello\n");
    CHECK(strcmp(heard(a), "control 1") == 0, "still answering");
    WROTE("button 0 1 1 0\nbutton 0 0 1 0\n");

    test("one connection waiting doesn't hold up another");
    put(a, "mov");                      // half a command, and then nothing
    put(b, "click 1 1\nhello\n");
    CHECK(strcmp(heard(b), "control 1") == 0, "the other is served");
    WROTE("button 1 1 1 0\nbutton 1 0 1 0\n");
    close(a); close(b);
    unlink(sock);
}

int main(void) {
    setvbuf(stdout, NULL, _IOLBF, 0);
    control_focus_every = 0.02;
    backend_start();
    control_start();
    pointer();
    buttons();
    keys();
    modifiers();
    boxes();
    lines();
    printf("%d checks passed, %d failed\n", passed, failed);
    return failed ? 1 : 0;
}
