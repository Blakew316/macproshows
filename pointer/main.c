// Woodruff Watch Pointer: moves the pointer, clicks, scrolls and types for the phone's trackpad, and reads and fills
// the text box with the focus, on Woodruff Watch's behalf. It's its own small app so that macOS's Accessibility
// permission is given to it once and kept: Woodruff Watch itself changes with every update (and would lose it); this
// is installed again only when this file changes (Sources/PointerLink.swift).
//
// It listens on a socket in ~/Library/Application Support/Woodruff Watch/pointer.sock, one line per command:
//   trusted                 -> "1" or "0" (asks for the permission, once, when it isn't given)
//   move DX DY | scroll DX DY | click RIGHT COUNT | press 1|0 | key CODE | type HEX
//   focus                   -> "none", or HEX(label) HEX(text) SECURE  (HEX: UTF-8 as hex)
//   set HEX                 the focused box's text
// Built for macOS 10.13 (High Sierra): clang, CoreGraphics and ApplicationServices only.
#include <ApplicationServices/ApplicationServices.h>
#include <CoreFoundation/CoreFoundation.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/stat.h>
#include <unistd.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <pwd.h>

static int held = 0;
static int asked = 0;

static CGPoint where(void) {
    CGEventRef e = CGEventCreate(NULL);
    CGPoint p = CGEventGetLocation(e);
    CFRelease(e);
    return p;
}

static CGRect screens(void) {
    CGDirectDisplayID ids[16];
    uint32_t n = 0;
    CGRect all = CGRectNull;
    if (CGGetActiveDisplayList(16, ids, &n) == kCGErrorSuccess)
        for (uint32_t i = 0; i < n; i++) all = CGRectUnion(all, CGDisplayBounds(ids[i]));
    return CGRectIsNull(all) ? CGDisplayBounds(CGMainDisplayID()) : all;
}

static void post(CGEventRef e) { if (e) { CGEventPost(kCGHIDEventTap, e); CFRelease(e); } }

static void move(double dx, double dy) {
    CGRect a = screens();
    CGPoint p = where();
    p.x += dx; p.y += dy;
    if (p.x < a.origin.x) p.x = a.origin.x;
    if (p.y < a.origin.y) p.y = a.origin.y;
    if (p.x > CGRectGetMaxX(a) - 1) p.x = CGRectGetMaxX(a) - 1;
    if (p.y > CGRectGetMaxY(a) - 1) p.y = CGRectGetMaxY(a) - 1;
    post(CGEventCreateMouseEvent(NULL, held ? kCGEventLeftMouseDragged : kCGEventMouseMoved, p, kCGMouseButtonLeft));
}

static void click(int right, int count) {
    CGPoint p = where();
    CGEventType down = right ? kCGEventRightMouseDown : kCGEventLeftMouseDown;
    CGEventType up = right ? kCGEventRightMouseUp : kCGEventLeftMouseUp;
    CGMouseButton b = right ? kCGMouseButtonRight : kCGMouseButtonLeft;
    CGEventType types[2] = { down, up };
    for (int i = 0; i < 2; i++) {
        CGEventRef e = CGEventCreateMouseEvent(NULL, types[i], p, b);
        // count 2: the second click of a double click (the first came as its own click).
        CGEventSetIntegerValueField(e, kCGMouseEventClickState, count < 1 ? 1 : count);
        post(e);
    }
}

static void press(int down) {
    held = down;
    post(CGEventCreateMouseEvent(NULL, down ? kCGEventLeftMouseDown : kCGEventLeftMouseUp, where(), kCGMouseButtonLeft));
}

static void scroll(double dx, double dy) {
    post(CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 2, (int32_t)dy, (int32_t)dx));
}

static void key(int code, CGEventFlags flags) {
    for (int down = 1; down >= 0; down--) {
        CGEventRef e = CGEventCreateKeyboardEvent(NULL, (CGKeyCode)code, down);
        if (flags) CGEventSetFlags(e, flags);
        post(e);
    }
}

static int unhex(const char *h, char *out, size_t cap) {
    size_t n = 0;
    while (h[0] && h[1] && n + 1 < cap) {
        unsigned v;
        if (sscanf(h, "%2x", &v) != 1) break;
        out[n++] = (char)v; h += 2;
    }
    out[n] = 0;
    return (int)n;
}

static void tohex(const char *s, char *out, size_t cap) {
    size_t n = 0;
    for (; *s && n + 3 < cap; s++) { sprintf(out + n, "%02x", (unsigned char)*s); n += 2; }
    out[n] = 0;
}

static void type(const char *utf8) {
    CFStringRef s = CFStringCreateWithCString(NULL, utf8, kCFStringEncodingUTF8);
    if (!s) return;
    CFIndex n = CFStringGetLength(s);
    for (CFIndex i = 0; i < n; i++) {
        UniChar c = CFStringGetCharacterAtIndex(s, i);
        for (int down = 1; down >= 0; down--) {
            CGEventRef e = CGEventCreateKeyboardEvent(NULL, 0, down);
            CGEventKeyboardSetUnicodeString(e, 1, &c);
            post(e);
        }
    }
    CFRelease(s);
}

static AXUIElementRef focused(void) {
    AXUIElementRef sys = AXUIElementCreateSystemWide(), el = NULL;
    CFTypeRef v = NULL;
    if (AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute, &v) == kAXErrorSuccess && v &&
        CFGetTypeID(v) == AXUIElementGetTypeID()) el = (AXUIElementRef)v;
    else if (v) CFRelease(v);
    CFRelease(sys);
    return el;
}

static int string(AXUIElementRef e, CFStringRef attr, char *out, size_t cap) {
    CFTypeRef v = NULL;
    out[0] = 0;
    if (AXUIElementCopyAttributeValue(e, attr, &v) != kAXErrorSuccess || !v) return 0;
    int ok = CFGetTypeID(v) == CFStringGetTypeID() && CFStringGetCString((CFStringRef)v, out, (CFIndex)cap, kCFStringEncodingUTF8);
    CFRelease(v);
    return ok;
}

static void focus(char *reply, size_t cap) {
    snprintf(reply, cap, "none");
    AXUIElementRef e = focused();
    if (!e) return;
    char role[64], sub[64], label[512], text[4096], hl[1100], ht[8300];
    string(e, kAXRoleAttribute, role, sizeof role);
    string(e, kAXSubroleAttribute, sub, sizeof sub);
    if (strcmp(role, "AXTextField") && strcmp(role, "AXTextArea") && strcmp(role, "AXComboBox")) { CFRelease(e); return; }
    int secure = strcmp(sub, "AXSecureTextField") == 0;
    if (!string(e, CFSTR("AXPlaceholderValue"), label, sizeof label) || !label[0])
        if (!string(e, kAXTitleAttribute, label, sizeof label) || !label[0])
            string(e, kAXDescriptionAttribute, label, sizeof label);
    if (secure || !string(e, kAXValueAttribute, text, sizeof text)) text[0] = 0;
    tohex(label, hl, sizeof hl);
    tohex(text, ht, sizeof ht);
    snprintf(reply, cap, "%s %s %d", hl[0] ? hl : "-", ht[0] ? ht : "-", secure);
    CFRelease(e);
}

static void set(const char *utf8) {
    AXUIElementRef e = focused();
    if (!e) return;
    CFStringRef s = CFStringCreateWithCString(NULL, utf8, kCFStringEncodingUTF8);
    if (s && AXUIElementSetAttributeValue(e, kAXValueAttribute, s) != kAXErrorSuccess) {
        // Some boxes won't take it that way: everything chosen, then typed over.
        key(0, kCGEventFlagMaskCommand);
        if (utf8[0]) type(utf8); else key(51, 0);
    }
    if (s) CFRelease(s);
    CFRelease(e);
}

static int trusted(void) {
    if (AXIsProcessTrusted()) return 1;
    if (!asked) {
        asked = 1;
        const void *k[] = { kAXTrustedCheckOptionPrompt }, *v[] = { kCFBooleanTrue };
        CFDictionaryRef o = CFDictionaryCreate(NULL, k, v, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        AXIsProcessTrustedWithOptions(o);
        CFRelease(o);
    }
    return 0;
}

static void handle(char *line, int fd) {
    char reply[9000] = "", *arg = strchr(line, ' '), buf[8200];
    if (arg) *arg++ = 0; else arg = "";
    double a = 0, b = 0;
    sscanf(arg, "%lf %lf", &a, &b);
    if (!strcmp(line, "trusted")) snprintf(reply, sizeof reply, "%d", trusted());
    else if (!strcmp(line, "focus")) { if (AXIsProcessTrusted()) focus(reply, sizeof reply); else snprintf(reply, sizeof reply, "none"); }
    else if (!AXIsProcessTrusted()) { trusted(); return; }
    else if (!strcmp(line, "move")) move(a, b);
    else if (!strcmp(line, "scroll")) scroll(a, b);
    else if (!strcmp(line, "click")) click((int)a, (int)b);
    else if (!strcmp(line, "press")) press((int)a);
    else if (!strcmp(line, "key")) key((int)a, 0);
    else if (!strcmp(line, "type")) { unhex(arg, buf, sizeof buf); type(buf); }
    else if (!strcmp(line, "set")) { unhex(arg, buf, sizeof buf); set(buf); }
    if (reply[0]) { strcat(reply, "\n"); write(fd, reply, strlen(reply)); }
}

int main(void) {
    const char *home = getenv("HOME");
    if (!home) home = getpwuid(getuid())->pw_dir;
    char dir[900], path[1000];
    snprintf(dir, sizeof dir, "%s/Library/Application Support/Woodruff Watch", home);
    mkdir(dir, 0700);
    snprintf(path, sizeof path, "%s/pointer.sock", dir);
    unlink(path);
    int s = socket(AF_UNIX, SOCK_STREAM, 0);
    struct sockaddr_un addr;
    memset(&addr, 0, sizeof addr);
    addr.sun_family = AF_UNIX;
    strncpy(addr.sun_path, path, sizeof addr.sun_path - 1);
    if (s < 0 || bind(s, (struct sockaddr *)&addr, sizeof addr) || listen(s, 4)) return 1;
    chmod(path, 0600);
    trusted();
    for (;;) {
        int c = accept(s, NULL, NULL);
        if (c < 0) continue;
        char line[20000];
        size_t n = 0;
        ssize_t got;
        char ch;
        while ((got = read(c, &ch, 1)) == 1) {
            if (ch == '\n') { line[n] = 0; handle(line, c); n = 0; }
            else if (n + 1 < sizeof line) line[n++] = ch;
        }
        close(c);
    }
}
