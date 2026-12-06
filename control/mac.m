// The Mac's side of Woodruff Watch Control (control.c): the pointer, the keys and the text boxes of the Mac it runs
// on, through CGEvent and the Accessibility API, and the program's start. Built for macOS 10.13 (High Sierra).
//
// ANY CHANGE TO THIS FILE, EVEN TO A COMMENT, MAKES THE MAC PRO INSTALL THE HELPER AGAIN AND ASK FOR ITS
// ACCESSIBILITY PERMISSION AGAIN (build.sh fingerprints control/). Change it only when the helper must change.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#include <pthread.h>
#include <string.h>
#include <sys/stat.h>
#include "backend.h"
#include "control.h"

static id awake;

void backend_start(void) {
    // Never napped. It has no window, so macOS would take it for idle and let the phone's moves wait their turn
    // behind whatever is busy (a film playing, say). The Mac itself may still go to sleep.
    awake = [[NSProcessInfo processInfo] beginActivityWithOptions:(NSActivityUserInitiatedAllowingIdleSystemSleep | NSActivityLatencyCritical)
                                                           reason:@"Moving the pointer and typing for the phone"];
    // An app that doesn't answer about its text box is given up on in under half a second (six, left alone): the
    // locked screen is one that doesn't.
    AXUIElementRef all = AXUIElementCreateSystemWide();
    AXUIElementSetMessagingTimeout(all, 0.4f);
    CFRelease(all);
}

void backend_thread(void) {
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
}

int backend_trusted(void) {
    return AXIsProcessTrusted() ? 1 : 0;
}

void backend_prompt(void) {
    @autoreleasepool {
        AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{ (__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES });
    }
}

void backend_where(double *x, double *y) {
    CGEventRef e = CGEventCreate(NULL);
    CGPoint p = e ? CGEventGetLocation(e) : CGPointZero;
    if (e) CFRelease(e);
    *x = p.x;
    *y = p.y;
}

Box backend_screens(void) {
    CGDirectDisplayID ids[16];
    uint32_t n = 0;
    CGRect all = CGRectNull;
    if (CGGetActiveDisplayList(16, ids, &n) == kCGErrorSuccess)
        for (uint32_t i = 0; i < n; i++) all = CGRectUnion(all, CGDisplayBounds(ids[i]));
    if (CGRectIsNull(all)) all = CGDisplayBounds(CGMainDisplayID());
    return (Box){ all.origin.x, all.origin.y, all.size.width, all.size.height };
}

/// [e] sent on its way and released, marked with the modifier keys the phone holds and no others: what macOS
/// itself believes is held can be a key behind, and a Command let go a moment ago would ride on the next key
/// struck. The marks macOS puts on arrow and function keys stay.
static void post(CGEventRef e, unsigned long flags) {
    if (!e) return;
    CGEventFlags own = CGEventGetFlags(e) & (kCGEventFlagMaskSecondaryFn | kCGEventFlagMaskNumericPad | kCGEventFlagMaskNonCoalesced);
    CGEventSetFlags(e, own | (CGEventFlags)flags);
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
}

static CGMouseButton which(int button) {
    return button == 1 ? kCGMouseButtonRight : button == 2 ? kCGMouseButtonCenter : kCGMouseButtonLeft;
}

void backend_pointer(double x, double y, int button, unsigned long flags) {
    static const CGEventType dragged[] = { kCGEventLeftMouseDragged, kCGEventRightMouseDragged, kCGEventOtherMouseDragged };
    CGEventType type = button >= 0 && button < 3 ? dragged[button] : kCGEventMouseMoved;
    post(CGEventCreateMouseEvent(NULL, type, CGPointMake(x, y), which(button)), flags);
}

void backend_button(int button, int down, int count, unsigned long flags) {
    static const CGEventType downs[] = { kCGEventLeftMouseDown, kCGEventRightMouseDown, kCGEventOtherMouseDown };
    static const CGEventType ups[] = { kCGEventLeftMouseUp, kCGEventRightMouseUp, kCGEventOtherMouseUp };
    if (button < 0 || button > 2) return;
    double x, y;
    backend_where(&x, &y);
    CGEventRef e = CGEventCreateMouseEvent(NULL, down ? downs[button] : ups[button], CGPointMake(x, y), which(button));
    if (e) CGEventSetIntegerValueField(e, kCGMouseEventClickState, count < 1 ? 1 : count);
    post(e, flags);
}

void backend_scroll(int dx, int dy, unsigned long flags) {
    post(CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 2, (int32_t)dy, (int32_t)dx), flags);
}

void backend_key(int code, int down, unsigned long flags, const unsigned short *chars, int n) {
    CGEventRef e = CGEventCreateKeyboardEvent(NULL, (CGKeyCode)code, down ? true : false);
    if (e && n > 0) CGEventKeyboardSetUnicodeString(e, (UniCharCount)n, chars);
    post(e, flags);
}

void backend_aux(int key) {
    // The media keys aren't keys with codes: they go as "system defined" events, down and then up.
    @autoreleasepool {
        for (int down = 1; down >= 0; down--) {
            NSEvent *e = [NSEvent otherEventWithType:NSEventTypeSystemDefined location:NSZeroPoint
                                       modifierFlags:(down ? 0xa00 : 0xb00) timestamp:0 windowNumber:0 context:nil
                                             subtype:8 data1:(key << 16) | ((down ? 0xa : 0xb) << 8) data2:-1];
            CGEventRef c = e.CGEvent;
            if (c) CGEventPost(kCGHIDEventTap, c);
        }
    }
}

/// Whatever has the keyboard's focus, in whichever app has it; NULL for nothing. The caller releases it.
static AXUIElementRef focused(void) {
    AXUIElementRef all = AXUIElementCreateSystemWide(), found = NULL;
    CFTypeRef v = NULL;
    if (AXUIElementCopyAttributeValue(all, kAXFocusedUIElementAttribute, &v) == kAXErrorSuccess && v && CFGetTypeID(v) == AXUIElementGetTypeID())
        found = (AXUIElementRef)v;
    else if (v) CFRelease(v);
    CFRelease(all);
    return found;
}

/// One of [e]'s attributes, when it's text, into [out]. Returns 0 (and "") when it isn't there or isn't text.
static int string(AXUIElementRef e, CFStringRef attribute, char *out, size_t cap) {
    CFTypeRef v = NULL;
    out[0] = 0;
    if (AXUIElementCopyAttributeValue(e, attribute, &v) != kAXErrorSuccess || !v) return 0;
    int ok = CFGetTypeID(v) == CFStringGetTypeID() && CFStringGetCString((CFStringRef)v, out, (CFIndex)cap, kCFStringEncodingUTF8);
    if (!ok) out[0] = 0;
    CFRelease(v);
    return ok;
}

int backend_focus(char *label, size_t lcap, char *text, size_t tcap, int *secure) {
    AXUIElementRef e = focused();
    if (!e) return 0;
    char role[64], sub[64];
    string(e, kAXRoleAttribute, role, sizeof role);
    string(e, kAXSubroleAttribute, sub, sizeof sub);
    int box = !strcmp(role, "AXTextField") || !strcmp(role, "AXTextArea") || !strcmp(role, "AXComboBox");
    if (box) {
        *secure = strcmp(sub, "AXSecureTextField") == 0;
        if (!string(e, CFSTR("AXPlaceholderValue"), label, lcap) || !label[0])
            if (!string(e, kAXTitleAttribute, label, lcap) || !label[0])
                string(e, kAXDescriptionAttribute, label, lcap);
        if (*secure || !string(e, kAXValueAttribute, text, tcap)) text[0] = 0;
    }
    CFRelease(e);
    return box;
}

int backend_set(const char *utf8) {
    AXUIElementRef e = focused();
    if (!e) return 1;
    CFStringRef s = CFStringCreateWithCString(NULL, utf8, kCFStringEncodingUTF8);
    int ok = s && AXUIElementSetAttributeValue(e, kAXValueAttribute, s) == kAXErrorSuccess;
    if (s) CFRelease(s);
    CFRelease(e);
    return ok;
}

int main(void) {
    char path[1024];
    @autoreleasepool {
        NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Woodruff Watch"];
        mkdir(dir.fileSystemRepresentation, 0700);
        strlcpy(path, [dir stringByAppendingPathComponent:@"control.sock"].fileSystemRepresentation, sizeof path);
    }
    return control_serve(path);
}
