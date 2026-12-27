// Controller flags from mac_menu.go. Both Running and Paused keep the
// loopback listener. Switching its outbound must not edit macOS settings.
enum { Running = 1, Selected = 2, Legacy = 4, Smart = 8, Paused = 16, Hold = 32 };
enum ProxyChange { ProxyUnchanged, ProxyEnable, ProxyRestore };

static enum ProxyChange proxyChange(int before, int after, int automatic, int applied) {
    int hadPort = before >= 0 && (before & (Running | Paused));
    int hasPort = after >= 0 && (after & (Running | Paused));
    if (!hadPort && hasPort && automatic && !applied) return ProxyEnable;
    if (hadPort && !hasPort && applied) return ProxyRestore;
    return ProxyUnchanged;
}

// Only report a hold when our own HTTP and HTTPS endpoints are effective.
static char proxyFeedback(int flags, int effective, int automatic, int keep) {
    if (flags < 0 || !(flags & (Running | Paused))) return automatic ? 'a' : 'n';
    if (!effective || !automatic) return 'n';
    return keep ? 'h' : 'y';
}
