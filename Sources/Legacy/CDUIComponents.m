#import "CDUIComponents.h"

NSColor *CDAccentColor(void) {
    return [NSColor colorWithRed:0.980 green:0.176 blue:0.282 alpha:1.0];
}

@implementation CDRedCheckbox {
    BOOL _tracking;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.bordered = NO;
    [self setButtonType:NSButtonTypeSwitch];
    return self;
}

- (BOOL)isOpaque { return NO; }
- (BOOL)acceptsFirstResponder { return YES; }

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas) [self removeTrackingArea:area];
    NSTrackingArea *area = [[NSTrackingArea alloc] initWithRect:self.bounds
        options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
        owner:self userInfo:nil];
    [self addTrackingArea:area];
}

- (void)mouseEntered:(NSEvent *)event { _tracking = YES; self.needsDisplay = YES; }
- (void)mouseExited:(NSEvent *)event { _tracking = NO; self.needsDisplay = NO; }
- (void)mouseDown:(NSEvent *)event {
    self.state = self.state == NSControlStateValueOn ? NSControlStateValueOff : NSControlStateValueOn;
    self.needsDisplay = YES;
    [self sendAction:self.action to:self.target];
}

- (void)drawRect:(NSRect)dirtyRect {
    NSRect b = self.bounds;
    CGFloat side = 15;
    CGFloat y = NSMidY(b) - side / 2.0;
    NSRect box = NSMakeRect(0, y, side, side);
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:box xRadius:4 yRadius:4];
    BOOL on = self.state == NSControlStateValueOn;
    if (on) {
        [CDAccentColor() setFill];
        [path fill];
        // 画白色对勾
        NSBezierPath *check = [NSBezierPath bezierPath];
        [check moveToPoint:NSMakePoint(NSMinX(box) + 3.6, NSMidY(box) - 0.2)];
        [check lineToPoint:NSMakePoint(NSMinX(box) + 6.5, NSMidY(box) - 3.0)];
        [check lineToPoint:NSMakePoint(NSMinX(box) + 11.6, NSMidY(box) + 2.6)];
        check.lineWidth = 1.7;
        check.lineCapStyle = NSLineCapStyleRound;
        check.lineJoinStyle = NSLineJoinStyleRound;
        [[NSColor whiteColor] setStroke];
        [check stroke];
    } else {
        NSColor *fill = _tracking ? [[NSColor labelColor] colorWithAlphaComponent:0.10]
                                  : [[NSColor labelColor] colorWithAlphaComponent:0.05];
        [fill setFill];
        [path fill];
        path.lineWidth = 1.0;
        [[[NSColor labelColor] colorWithAlphaComponent:0.22] setStroke];
        [path stroke];
    }

    NSString *title = self.title ?: @"";
    if (title.length) {
        NSFont *font = self.font ?: [NSFont systemFontOfSize:11.5];
        NSColor *color = self.enabled ? [NSColor labelColor] : [NSColor disabledControlTextColor];
        NSDictionary *attrs = @{NSFontAttributeName: font, NSForegroundColorAttributeName: color};
        NSRect textRect = NSMakeRect(NSMaxX(box) + 7, 0, MAX(0, NSMaxX(b) - side - 9), NSHeight(b));
        NSSize size = [title sizeWithAttributes:attrs];
        NSRect drawRect = textRect;
        drawRect.origin.y = NSMidY(b) - size.height / 2.0;
        drawRect.size.height = size.height;
        [title drawInRect:drawRect withAttributes:attrs];
    }
}

@end

@implementation CDProgressBarView

- (BOOL)isOpaque { return NO; }
- (void)setValue:(double)value {
    _value = MIN(1.0, MAX(0.0, value));
    self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirtyRect {
    NSRect b = self.bounds;
    CGFloat h = MIN(6.0, NSHeight(b));
    NSRect bar = NSMakeRect(0, NSMidY(b) - h / 2, NSWidth(b), h);
    NSBezierPath *track = [NSBezierPath bezierPathWithRoundedRect:bar xRadius:h / 2 yRadius:h / 2];
    [[[NSColor labelColor] colorWithAlphaComponent:0.10] setFill];
    [track fill];
    CGFloat fillW = bar.size.width * _value;
    if (fillW > 0.5) {
        NSRect fillRect = NSMakeRect(bar.origin.x, bar.origin.y, MAX(h, fillW), h);
        NSBezierPath *fill = [NSBezierPath bezierPathWithRoundedRect:fillRect xRadius:h / 2 yRadius:h / 2];
        [CDAccentColor() setFill];
        [fill fill];
    }
}

@end

@implementation CDToolButton {
    BOOL _hover;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.bordered = NO;
    return self;
}

- (BOOL)isOpaque { return NO; }

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas) [self removeTrackingArea:area];
    NSTrackingArea *area = [[NSTrackingArea alloc] initWithRect:self.bounds
        options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
        owner:self userInfo:nil];
    [self addTrackingArea:area];
}

- (void)mouseEntered:(NSEvent *)event { _hover = YES; self.needsDisplay = YES; }
- (void)mouseExited:(NSEvent *)event { _hover = NO; self.needsDisplay = NO; }

- (void)drawRect:(NSRect)dirtyRect {
    NSRect r = NSInsetRect(self.bounds, 1, 1);
    NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:r xRadius:7 yRadius:7];
    CGFloat alpha = _hover ? 0.12 : 0.07;
    [[[NSColor labelColor] colorWithAlphaComponent:alpha] setFill];
    [bg fill];

    NSString *title = self.title ?: @"";
    NSFont *font = self.font ?: [NSFont systemFontOfSize:11.5];
    NSDictionary *attrs = @{NSFontAttributeName: font,
                            NSForegroundColorAttributeName: self.enabled ? [NSColor labelColor] : [NSColor tertiaryLabelColor]};
    NSSize size = [title sizeWithAttributes:attrs];
    NSRect drawRect = NSMakeRect(NSMidX(self.bounds) - size.width / 2, NSMidY(self.bounds) - size.height / 2, size.width, size.height);
    [title drawInRect:drawRect withAttributes:attrs];
}

@end

@implementation CDCardView

- (BOOL)isOpaque { return NO; }

- (void)drawRect:(NSRect)dirtyRect {
    NSRect r = NSInsetRect(self.bounds, 0.5, 0.5);
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:r xRadius:10 yRadius:10];
    [[NSColor controlBackgroundColor] setFill];
    [path fill];
    path.lineWidth = 1.0;
    [[[NSColor labelColor] colorWithAlphaComponent:0.08] setStroke];
    [path stroke];
}

@end

@implementation CDTrackRowView

- (BOOL)isOpaque { return NO; }

- (void)setProgress:(double)progress {
    _progress = progress;
    self.needsDisplay = YES;
}

- (void)drawBackgroundInRect:(NSRect)dirtyRect {
    NSRect b = self.bounds;
    NSRect r = NSMakeRect(NSMinX(b) + 1, NSMinY(b) + 1, NSWidth(b) - 2, NSHeight(b) - 2);
    if (self.accentRow || self.isSelected) {
        NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:r xRadius:6 yRadius:6];
        [[CDAccentColor() colorWithAlphaComponent:0.09] setFill];
        [path fill];
    } else {
        [super drawBackgroundInRect:dirtyRect];
    }
}

- (void)drawSeparatorInRect:(NSRect)dirtyRect {
    // 不画系统灰色分割线，保持无边框干净列表
}

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    if (_progress > 0 && _progress < 0.999) {
        NSRect b = self.bounds;
        CGFloat w = (NSWidth(b) - 8) * MIN(1.0, MAX(0.0, _progress));
        NSBezierPath *bar = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(4, 1.5, w, 2.5) xRadius:1.2 yRadius:1.2];
        [[CDAccentColor() colorWithAlphaComponent:0.55] setFill];
        [bar fill];
    }
}

@end

@implementation CDBlockAction
- (void)perform {
    if (self.handler) self.handler();
}
+ (NSMenuItem *)itemWithTitle:(NSString *)title action:(void (^)(void))handler {
    CDBlockAction *action = [[CDBlockAction alloc] init];
    action.handler = handler;
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:@selector(perform) keyEquivalent:@""];
    item.target = action;
    item.representedObject = action;
    return item;
}
@end
