#include <assert.h>
typedef struct {
    struct {double x, y;} origin;
    struct {double width, height;} size;
} NSRect;
#include "../WindowSizing.h"
#include "../ProxySession.h"

int main(void) {
    int live = Running | Hold | Selected | Smart;
    int idle = Paused | Hold | Selected | Smart;
    assert(proxyFeedback(Running,1,1,1)=='h');
    assert(proxyFeedback(idle,1,1,1)=='h');
    assert(proxyFeedback(Running,1,1,0)=='y');
    assert(proxyFeedback(Running,0,1,1)=='n');
    assert(proxyFeedback(Running,1,0,1)=='n');
    assert(proxyFeedback(Selected,1,1,1)=='a');
    assert(proxyChange(-1,Selected,1,0)==ProxyUnchanged);
    assert(proxyChange(Selected,Running,1,0)==ProxyEnable);
    assert(proxyChange(Running,live,1,1)==ProxyUnchanged);
    for (int i=0; i<20; ++i) {
        assert(proxyChange(live,idle,1,1)==ProxyUnchanged);
        assert(proxyChange(idle,idle,1,1)==ProxyUnchanged);
        assert(proxyChange(idle,live,1,1)==ProxyUnchanged);
    }
    assert(proxyChange(live,Selected,1,1)==ProxyRestore);
    assert(proxyChange(idle,Selected,1,1)==ProxyRestore);
    assert(proxyChange(idle,Selected,1,0)==ProxyUnchanged);
    assert(proxyChange(Selected,Running,0,0)==ProxyUnchanged);
    int udpOnly = Running | NoTCP | Selected;
    assert(proxyChange(Selected,udpOnly,1,0)==ProxyUnchanged);
    assert(proxyChange(live,udpOnly,1,1)==ProxyRestore);
    assert(proxyChange(udpOnly,live,1,0)==ProxyEnable);
    assert(proxyChange(udpOnly,Selected,1,0)==ProxyUnchanged);
    assert(proxyFeedback(udpOnly,1,1,1)=='n');

    double saved=0;
    NSRect frame={{120,70},{1040,740}}, visible={{0,30},{1440,870}};
    assert(sidebarFrame(&frame,visible,1,&saved));
    assert(frame.size.width==420 && frame.origin.x==120 && frame.origin.y==70 && frame.size.height==740);
    assert(sidebarFrame(&frame,visible,1,&saved) && saved==1040);
    assert(sidebarFrame(&frame,visible,0,&saved) && frame.size.width==1040);
    frame.origin.x=1000;
    assert(sidebarFrame(&frame,visible,0,&saved) && frame.origin.x==400);
    NSRect second={{-960,0},{960,820}};
    assert(sidebarFrame(&frame,second,0,&saved) && frame.origin.x==-960 && frame.size.width==960);
    second.size.width=780;
    assert(!sidebarFrame(&frame,second,1,&saved));
}
