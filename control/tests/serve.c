// The helper's own commands and socket (control.c) as a program anyone can talk to, with the stand-in for the Mac
// (stub.c) writing down what it's asked to do: for the tests of Woodruff Watch and its helper together
// (Tests/HelperTests.swift, which Tests/run.sh builds this for).
//   serve SOCKET LOG [LABEL TEXT]
// It listens on SOCKET and writes each thing the Mac would have been asked to do to LOG, a line each. With LABEL
// and TEXT, a text box with that label and that text has the focus.
#include "../control.h"
#include "stub.h"
#include <stdio.h>
#include <string.h>

int main(int argc, char **argv) {
    if (argc < 3) { fprintf(stderr, "serve SOCKET LOG [LABEL TEXT]\n"); return 2; }
    stub_log = fopen(argv[2], "a");
    if (!stub_log) return 2;
    if (argc >= 5) {
        stub_has_focus = 1;
        snprintf(stub_label, sizeof stub_label, "%s", argv[3]);
        snprintf(stub_text, sizeof stub_text, "%s", argv[4]);
    }
    control_focus_every = 0.02;
    return control_serve(argv[1]);
}
