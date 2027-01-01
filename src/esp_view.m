// ESP overlay drawing via CoreGraphics.
// Painted on a high-level UIWindow so it composes over Valorant's Metal layer.

#import "esp_view.h"
#import "config.h"

@implementation VMESPView {
    VMEntity _snap[VM_MAX_PLAYERS];
    int _snapCount;
    VMCamera _camera;
}

- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = NO;
        self.opaque = NO;
        _showBox = YES;
        _showSkeleton = NO;
        _showNames = YES;
        _showDistance = YES;
        _showHealth = YES;
        _showRadar = YES;
    }
    return self;
}

- (void)refreshWithEntities:(const VMEntity *)entities count:(int)count camera:(VMCamera)camera {
    if (count > VM_MAX_PLAYERS) count = VM_MAX_PLAYERS;
    memcpy(_snap, entities, sizeof(VMEntity) * count);
    _snapCount = count;
    _camera = camera;
    [self setNeedsDisplay];
}

static void vmStrokeRect(CGContextRef c, CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    CGContextStrokeRect(c, CGRectMake(x, y, w, h));
}

- (void)drawRect:(CGRect)rect {
    CGContextRef c = UIGraphicsGetCurrentContext();
    if (!c) return;

    UIColor *enemy = [UIColor colorWithRed:0.96 green:0.22 blue:0.22 alpha:1.0];
    UIColor *textc = UIColor.whiteColor;
    UIColor *hpGood = [UIColor colorWithRed:0.20 green:0.90 blue:0.35 alpha:1.0];
    UIColor *hpMid  = [UIColor colorWithRed:0.95 green:0.80 blue:0.10 alpha:1.0];
    UIColor *hpBad  = [UIColor colorWithRed:0.95 green:0.20 blue:0.20 alpha:1.0];

    CGContextSetLineWidth(c, 1.6);
    CGContextSetStrokeColorWithColor(c, enemy.CGColor);

    for (int i = 0; i < _snapCount; i++) {
        VMEntity e = _snap[i];
        if (!e.valid || !e.onScreen) continue;

        CGFloat x = e.boxTopX;
        CGFloat y = e.boxTopY;
        CGFloat w = e.boxBottomX - e.boxTopX;
        CGFloat h = e.boxBottomY - e.boxTopY;
        if (w < 4 || h < 4) continue;

        if (_showBox) {
            CGContextSetStrokeColorWithColor(c, UIColor.blackColor.CGColor);
            CGContextSetLineWidth(c, 2.6);
            vmStrokeRect(c, x, y, w, h);
            CGContextSetStrokeColorWithColor(c, enemy.CGColor);
            CGContextSetLineWidth(c, 1.4);
            vmStrokeRect(c, x, y, w, h);
        }

        if (_showHealth && e.maxHealth > 0) {
            CGFloat ratio = e.health / e.maxHealth;
            if (ratio < 0) ratio = 0; if (ratio > 1) ratio = 1;
            UIColor *hc = ratio > 0.66 ? hpGood : ratio > 0.33 ? hpMid : hpBad;
            CGFloat barW = 3.0;
            CGFloat bx = x - barW - 3;
            CGContextSetFillColorWithColor(c, UIColor.blackColor.CGColor);
            CGContextFillRect(c, CGRectMake(bx - 1, y - 1, barW + 2, h + 2));
            CGContextSetFillColorWithColor(c, hc.CGColor);
            CGFloat fh = h * ratio;
            CGContextFillRect(c, CGRectMake(bx, y + (h - fh), barW, fh));
        }

        if (_showNames || _showDistance) {
            NSMutableString *line = [NSMutableString string];
            if (_showNames && e.name[0]) [line appendFormat:@"%s", e.name];
            if (_showDistance) {
                if (line.length) [line appendString:@" "];
                [line appendFormat:@"%dm", (int)e.distance];
            }
            if (line.length) {
                NSDictionary *attrs = @{
                    NSFontAttributeName: [UIFont systemFontOfSize:11 weight:UIFontWeightBold],
                    NSForegroundColorAttributeName: textc,
                    NSStrokeColorAttributeName: UIColor.blackColor,
                    NSStrokeWidthAttributeName: @(-3.0),
                };
                CGSize sz = [line sizeWithAttributes:attrs];
                CGFloat tx = x + (w - sz.width) * 0.5;
                CGFloat ty = y - sz.height - 2;
                [line drawAtPoint:CGPointMake(tx, ty) withAttributes:attrs];
            }
        }
    }

    if (_showRadar && _camera.valid) {
        CGFloat R = 64;
        CGFloat cx = self.bounds.size.width - R - 16;
        CGFloat cy = R + 40;
        CGContextSetFillColorWithColor(c, [UIColor colorWithWhite:0 alpha:0.35].CGColor);
        CGContextFillEllipseInRect(c, CGRectMake(cx - R, cy - R, 2*R, 2*R));
        CGContextSetStrokeColorWithColor(c, [UIColor colorWithWhite:1 alpha:0.5].CGColor);
        CGContextSetLineWidth(c, 1.0);
        CGContextStrokeEllipseInRect(c, CGRectMake(cx - R, cy - R, 2*R, 2*R));
        float yawRad = _camera.rotation.yaw * (float)M_PI / 180.0f;
        float cs = cosf(yawRad), sn = sinf(yawRad);
        for (int i = 0; i < _snapCount; i++) {
            VMEntity e = _snap[i];
            if (!e.valid) continue;
            float dx = (e.world.x - _camera.location.x) / 100.0f;
            float dy = (e.world.y - _camera.location.y) / 100.0f;
            float rx =  dy * cs - dx * sn;
            float ry =  dy * sn + dx * cs;
            float scale = R / VM_RADAR_RANGE;
            float px = cx + rx * scale;
            float py = cy - ry * scale;
            if (hypotf(px - cx, py - cy) > R) continue;
            CGContextSetFillColorWithColor(c, enemy.CGColor);
            CGContextFillEllipseInRect(c, CGRectMake(px - 2.5, py - 2.5, 5, 5));
        }
        CGContextSetFillColorWithColor(c, UIColor.whiteColor.CGColor);
        CGContextFillEllipseInRect(c, CGRectMake(cx - 2, cy - 2, 4, 4));
    }
}
@end
