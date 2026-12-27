#include <assert.h>
typedef struct {
    struct {double x, y;} origin;
    struct {double width, height;} size;
} NSRect;
#include "../WindowSizing.h"

int main(void) {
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
