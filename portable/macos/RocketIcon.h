// Keep the 20 pt canvas and button hit area, inset the drawing by 10%.
static NSPoint rocketPoint(double x, double y) {
    return NSMakePoint(1 + x * .9, 1 + y * .9);
}
static NSImage *rocketImage(BOOL on) {
    static NSImage *images[2];
    int index=on ? 1 : 0;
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
    if (on) [body fill]; else [body stroke];
    NSBezierPath *fins=[NSBezierPath bezierPath];
    [fins moveToPoint:rocketPoint(8.6,13)];
    [fins lineToPoint:rocketPoint(5.9,13)];
    [fins lineToPoint:rocketPoint(2.3,9.6)];
    [fins lineToPoint:rocketPoint(6.4,9.3)];
    [fins moveToPoint:rocketPoint(13,8.6)];
    [fins lineToPoint:rocketPoint(13,5.9)];
    [fins lineToPoint:rocketPoint(9.6,2.3)];
    [fins lineToPoint:rocketPoint(9.3,6.4)];
    [fins moveToPoint:rocketPoint(5.9,5.9)];
    [fins lineToPoint:rocketPoint(2.2,2.2)];
    [fins setLineWidth:on ? 1.8 : 1.3];
    [fins setLineJoinStyle:1];
    [fins setLineCapStyle:1];
    [fins stroke];
    [img unlockFocus];
    [img setTemplate:YES];
    images[index]=img;
    return img;
}
