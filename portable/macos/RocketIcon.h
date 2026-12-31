// Keep the 20 pt canvas and button hit area, inset the drawing by 10%.
static NSPoint rocketPoint(double x, double y) {
    return NSMakePoint(1 + x * .9, 1 + y * .9);
}
// Keep the body fixed while the jet grows and contracts. Reuse template
// images so the menu bar handles contrast changes without redrawing paths.
static NSImage *rocketImage(int flags, unsigned frame, BOOL reducedMotion) {
    static NSImage *images[5];
    static const int cycle[]={2,3,4,3};
    BOOL on=flags>=0 && (flags & Running);
    int index=on ? (reducedMotion ? 4 : cycle[frame%4]) : (flags>=0 && (flags & Paused) ? 1 : 0);
    if (images[index]) return images[index];
    NSImage *img=[[NSImage alloc] initWithSize:NSMakeSize(20,20)];
    [img lockFocus];
    [[NSColor blackColor] set];
    NSBezierPath *body=[NSBezierPath bezierPath];
    [body moveToPoint:rocketPoint(6.3,9.3)];
    [body curveToPoint:rocketPoint(18.4,18.4) controlPoint1:rocketPoint(9.3,15.7) controlPoint2:rocketPoint(13.9,18.3)];
    [body curveToPoint:rocketPoint(9.3,6.3) controlPoint1:rocketPoint(18.3,13.9) controlPoint2:rocketPoint(15.7,9.3)];
    [body closePath];
    [body appendBezierPathWithOvalInRect:NSMakeRect(12.52-1.6,12.52-1.6,3.2,3.2)];
    [body setWindingRule:1];
    [body setLineWidth:1.3];
    [body setLineJoinStyle:1];
    if (index!=0) [body fill]; else [body stroke];
    NSBezierPath *fins=[NSBezierPath bezierPath];
    [fins moveToPoint:rocketPoint(8.6,13)];
    [fins lineToPoint:rocketPoint(5.9,13)];
    [fins lineToPoint:rocketPoint(2.3,9.6)];
    [fins lineToPoint:rocketPoint(6.4,9.3)];
    [fins moveToPoint:rocketPoint(13,8.6)];
    [fins lineToPoint:rocketPoint(13,5.9)];
    [fins lineToPoint:rocketPoint(9.6,2.3)];
    [fins lineToPoint:rocketPoint(9.3,6.4)];
    if (on) {
        double tip=4.1-1.45*(index-2);
        NSBezierPath *flame=[NSBezierPath bezierPath];
        [flame moveToPoint:rocketPoint(4.2,6.3)];
        [flame curveToPoint:rocketPoint(6.3,4.2) controlPoint1:rocketPoint(5.7,7.1) controlPoint2:rocketPoint(7.1,5.7)];
        [flame lineToPoint:rocketPoint(tip,tip)];
        [flame closePath];
        [flame fill];
    }
    [fins setLineWidth:on ? 1.8 : 1.3];
    [fins setLineJoinStyle:1];
    [fins setLineCapStyle:1];
    [fins stroke];
    [img unlockFocus];
    [img setTemplate:YES];
    images[index]=img;
    return img;
}
