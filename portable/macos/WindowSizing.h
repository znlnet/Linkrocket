// Dimensions are in screen points. Keep the left edge fixed unless restoring the
// sidebar after a move would put part of the window beyond the current display.
static int sidebarFrame(NSRect *frame, NSRect visible, int compact, double *savedWidth) {
    const double breakpoint = 790;
    if (visible.size.width < breakpoint) return 0;
    double target = 420;
    if (compact) {
        if (frame->size.width >= breakpoint) *savedWidth = frame->size.width;
    } else {
        target = *savedWidth >= breakpoint ? *savedWidth : 1120;
        if (target > visible.size.width) target = visible.size.width;
    }
    double last = visible.origin.x + visible.size.width - target;
    if (frame->origin.x > last) frame->origin.x = last;
    if (frame->origin.x < visible.origin.x) frame->origin.x = visible.origin.x;
    frame->size.width = target;
    return 1;
}
