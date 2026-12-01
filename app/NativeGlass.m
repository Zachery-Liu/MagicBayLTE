// SPDX-License-Identifier: AGPL-3.0-only
#import "NativeGlass.h"

#if __has_include(<AppKit/NSGlassEffectView.h>)
#import <AppKit/NSGlassEffectView.h>
#else
// The macOS 15 SDK lacks the declaration. These setters are public AppKit API
// on macOS 26; look up the class at runtime so either SDK can build the app.
@protocol MBGlassContent <NSObject>
- (void)setCornerRadius:(CGFloat)radius;
- (void)setContentView:(NSView *)content;
@end
#endif

NSView *MBCreateGlassView(NSView *content, CGFloat cornerRadius)
{
    if (@available(macOS 26.0, *)) {
#if __has_include(<AppKit/NSGlassEffectView.h>)
        NSGlassEffectView *glass = [[NSGlassEffectView alloc] initWithFrame:NSZeroRect];
        glass.cornerRadius = cornerRadius;
        glass.contentView = content;
        return glass;
#else
        Class glassClass = NSClassFromString(@"NSGlassEffectView");
        if (![glassClass isSubclassOfClass:NSView.class]) {
            return nil;
        }
        NSView<MBGlassContent> *glass = [[glassClass alloc] initWithFrame:NSZeroRect];
        glass.cornerRadius = cornerRadius;
        glass.contentView = content;
        return glass;
#endif
    }
    return nil;
}
