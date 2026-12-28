// GRAutoGlass: the Liquid Glass iOS, watchOS and macOS give an app icon that is one flat picture. IconServices takes the
// picture apart when the icon is shown and builds a layer stack for each appearance; this asks it for those stacks.
// Measured on macOS 27.3 (IconServices, CoreUI, IconRendering).
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import "GRGraphicIcon.h"

NS_ASSUME_NONNULL_BEGIN

/// Whose rules: iOS and watchOS take a full square, macOS a rounded rectangle with its margins (it leaves a full square
/// flat and puts any other shape on a grey plate). The values are IconServices' platform bits.
typedef NS_ENUM(NSInteger, GRAutoGlassSystem) {
    GRAutoGlassSystemMac = 1,
    GRAutoGlassSystemPhone = 4,
    GRAutoGlassSystemWatch = 8,
};

@interface GRAutoGlass : NSObject
/// nil when the system keeps the icon flat (a photo, thin lines, several colours on a gradient), or when this macOS has no
/// such API. `dark` and `tinted`: the app's own pictures for those appearances, used as the system uses them.
/// `generation`: 26 or 27.
- (nullable instancetype)initWithImage:(CGImageRef)image dark:(nullable CGImageRef)dark tinted:(nullable CGImageRef)tinted
                                system:(GRAutoGlassSystem)system generation:(NSInteger)generation;
/// The stacks in GRCatalog's format, by icon.json's names of the appearances: light, dark, tinted (Clear and Tinted).
/// A group is named "Group", one below it "Picture"; layers "Icon" and "Picture", with `artwork` the name for the
/// appearance's own picture.
@property (nonatomic, readonly) NSDictionary<NSString *, NSDictionary *> *stacks;
/// The system's own render, the plate filling the image. deviceClass as for GRCatalog's renderStack.
- (nullable CGImageRef)render:(GRGraphicAppearance)appearance pixels:(CGFloat)pixels deviceClass:(NSInteger)deviceClass CF_RETURNS_RETAINED;
@end

NS_ASSUME_NONNULL_END
