// SPDX-License-Identifier: AGPL-3.0-only
#import <AppKit/AppKit.h>

// Returns nil when the installed AppKit does not have Liquid Glass.
NSView * _Nullable MBCreateGlassView(NSView * _Nonnull content, CGFloat cornerRadius);
