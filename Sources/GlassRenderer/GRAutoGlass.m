#import "GRAutoGlass.h"
#import "GRCatalog.h"
#import <dlfcn.h>

// How IconServices does it (its methods read, and tried with icons made up for it):
// - ISIconStackComposer takes the picture (a "legacy asset") and the appearance it was made for, and gives a
//   CUIMutableNamedIconLayerStack for the appearance asked for, with a report on whether it drew glass.
// - The colours are sorted by a statistical model, those at the picture's edge are the background, and the rest is cut
//   out as one layer, however many colours it has: a colour or gradient, and one Glass layer over it. A shape with its
//   own soft shadow keeps the whole picture, flat, and the cut-out lies over it at opacity 0 for its highlights alone.
// - Dark puts a one-colour shape on the system's dark plate; a white one takes the background's colour or gradient. The
//   plate has no colour of its own in the stack: white, and no appearance, which the renderer draws as System Dark.
//   Any other icon keeps its background, and the stack is marked Dark.
// - It reads 8 bits per channel with 4 channels, or grey with 2; other pictures it leaves flat without a word (X's
//   black icon is an 8-bit grey PNG).
@interface NSObject (GRAutoGlassPrivate)
- (id)initWithLegacyAsset:(CGImageRef)asset assetAppearance:(long)appearance platform:(unsigned long)platform;
- (id)iconStackForSize:(CGSize)size scale:(double)scale desiredAssetAppearance:(long)appearance designGeneration:(long)generation
    returningGenerationReport:(id *)report;
- (BOOL)hasLightingEffects;
- (id)appearance;
@end

/// `image` as the system reads it, in its own colours.
static CGImageRef readable(CGImageRef image) CF_RETURNS_RETAINED {
    CGColorSpaceRef space = CGImageGetColorSpace(image);
    BOOL rgb = space && CGColorSpaceGetModel(space) == kCGColorSpaceModelRGB;
    if (rgb && CGImageGetBitsPerPixel(image) == 32 && CGImageGetBitsPerComponent(image) == 8) return CGImageRetain(image);
    CGColorSpaceRef own = rgb && CGColorSpaceSupportsOutput(space) && !CGColorSpaceUsesExtendedRange(space)
        ? CGColorSpaceRetain(space) : CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, 0, own, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(own);
    if (!ctx) return NULL;
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), image);
    CGImageRef out = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return out;
}

/// The stack for `wanted` (0 light, 1 dark, 2 tintable) from a picture made for `made`.
static id composed(CGImageRef image, long made, long wanted, GRAutoGlassSystem system, NSInteger generation, BOOL *glass) {
    *glass = NO;
    Class composer = NSClassFromString(@"ISIconStackComposer");
    SEL compose = @selector(iconStackForSize:scale:desiredAssetAppearance:designGeneration:returningGenerationReport:);
    if (![composer instancesRespondToSelector:@selector(initWithLegacyAsset:assetAppearance:platform:)] ||
        ![composer instancesRespondToSelector:compose]) return nil;
    id c = [[composer alloc] initWithLegacyAsset:image assetAppearance:made platform:(unsigned long)system];
    id __autoreleasing report = nil;
    CGFloat side = system == GRAutoGlassSystemWatch ? 1088 : 1024;   // the canvas of a layered icon; the picture fills either
    id stack = [c iconStackForSize:CGSizeMake(side, side) scale:1 desiredAssetAppearance:wanted
                  designGeneration:generation == 26 ? 1 : 2 returningGenerationReport:&report];
    *glass = [report respondsToSelector:@selector(hasLightingEffects)] && [report hasLightingEffects];
    return [stack respondsToSelector:@selector(layers)] ? stack : nil;
}

/// A composed stack as plain values: names for its groups and layers (it gives none), the gradient in unit points (it
/// comes in canvas points), and the background the renderer draws where the stack leaves it open.
static NSDictionary *values(id stack, NSString *variant, NSDictionary *_Nullable light) {
    NSMutableDictionary *out = [GRStackDictionary(stack) mutableCopy];
    NSArray *size = out[@"size"];
    NSMutableDictionary *fill = [out[@"background"] mutableCopy];
    for (NSString *key in @[@"start", @"end"]) {
        NSArray *p = fill[key];
        if (p) fill[key] = @[@([p[0] doubleValue] / [size[0] doubleValue]), @([p[1] doubleValue] / [size[1] doubleValue])];
    }
    BOOL open = ![stack respondsToSelector:@selector(appearance)] || ![stack appearance];
    if (open && [variant isEqual:@"dark"]) fill = [@{@"name": @"system-dark"} mutableCopy];
    if (open && [variant isEqual:@"tinted"] && light) fill = light[@"background"];   // (Clear and Tinted don't show it)
    if (fill) out[@"background"] = fill;

    NSDictionary *suffix = @{@"light": @"", @"dark": @" Dark", @"tinted": @" Mono"};
    NSMutableArray *groups = [NSMutableArray array];
    NSUInteger count = [out[@"groups"] count];
    [out[@"groups"] enumerateObjectsUsingBlock:^(NSDictionary *group, NSUInteger i, BOOL *stop) {
        BOOL top = i + 1 == count;
        NSMutableDictionary *g = [group mutableCopy];
        g[@"name"] = top ? @"Group" : @"Picture";
        NSMutableArray *layers = [NSMutableArray array];
        for (NSDictionary *layer in group[@"layers"]) {
            NSMutableDictionary *l = [layer mutableCopy];
            l[@"name"] = top ? @"Icon" : @"Picture";
            l[@"artwork"] = [l[@"name"] stringByAppendingString:suffix[variant]];
            [layers addObject:l];
        }
        g[@"layers"] = layers;
        [groups addObject:g];
    }];
    out[@"groups"] = groups;
    return out;
}

@implementation GRAutoGlass {
    NSMutableDictionary<NSString *, id> *_composed;
    NSInteger _generation;
}

- (nullable instancetype)initWithImage:(CGImageRef)image dark:(nullable CGImageRef)dark tinted:(nullable CGImageRef)tinted
                                system:(GRAutoGlassSystem)system generation:(NSInteger)generation {
    if (!(self = [super init])) return nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ dlopen("/System/Library/PrivateFrameworks/IconServices.framework/IconServices", RTLD_NOW); });
    CGImageRef light = readable(image);
    if (!light) return nil;
    BOOL glass = NO, ignored = NO;
    id stack = composed(light, 0, 0, system, generation, &glass);
    if (!glass || !stack) { CGImageRelease(light); return nil; }
    _generation = generation;
    _composed = [NSMutableDictionary dictionaryWithObject:stack forKey:@"light"];
    CGImageRef ownDark = dark ? readable(dark) : NULL, ownTinted = tinted ? readable(tinted) : NULL;
    _composed[@"dark"] = composed(ownDark ?: light, ownDark ? 1 : 0, 1, system, generation, &ignored);
    _composed[@"tinted"] = composed(ownTinted ?: light, ownTinted ? 2 : 0, 2, system, generation, &ignored);
    CGImageRelease(light);
    CGImageRelease(ownDark);
    CGImageRelease(ownTinted);
    NSMutableDictionary *stacks = [NSMutableDictionary dictionary];
    for (NSString *variant in @[@"light", @"dark", @"tinted"]) {
        if (_composed[variant]) stacks[variant] = values(_composed[variant], variant, stacks[@"light"]);
    }
    _stacks = stacks;
    return self;
}

- (nullable CGImageRef)render:(GRGraphicAppearance)appearance pixels:(CGFloat)pixels deviceClass:(NSInteger)deviceClass {
    id stack = _composed[GRAppearanceIsMono(appearance) ? @"tinted" : GRAppearanceIsDark(appearance) ? @"dark" : @"light"];
    return GRRenderStack(stack ?: _composed[@"light"], appearance, pixels, deviceClass, _generation);
}

@end
