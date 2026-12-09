// Folder Grid
// A Home Screen folder whose mini icon grid holds N×N apps, with the icon size,
// icon spacing and floaty folder size Hello Folder's layout page offered.
//
// Mechanism, found by probing SpringBoard on iOS 17:
//  - A folder icon's grid comes from the folder's own list layout,
//    SBIconListFlowLayout, which reports 3×3 on iPhone.
//    SBFolderIconImageView's representedListLayout is that object, and
//    SBFolderIconImageCache draws the icon from it. The Home Screen's own layout
//    is SBIconListFlowExtendedLayout, a subclass, and is left untouched.
//  - The mini icons' cell size and spacing are
//    SBHFolderIconVisualConfiguration's gridCellSize and gridCellSpacing
//    ({13,13} and {3,3} on this device).
//  - The opened "floaty" folder's size is
//    SBHFloatyFolderVisualConfiguration's contentBackgroundSize ({400,400}).
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <os/log.h>

#ifndef APELIN_BUILD_ID
#define APELIN_BUILD_ID "dev"
#endif

static NSString *const kDomain = @"com.apelin.foldergrid";
static NSString *const kProbeDomain = @"com.apelin.foldergrid.probe";

static os_log_t gLog;
#define LOG(fmt, ...) os_log_with_type(gLog, OS_LOG_TYPE_DEFAULT, "[FolderGrid] " fmt, ##__VA_ARGS__)

static void (*pMSHookMessageEx)(Class, SEL, IMP, IMP *);

// <notify.h> is not part of what this target links against, so declare the one
// call used here.
extern uint32_t notify_register_dispatch(const char *name, int *out_token,
	dispatch_queue_t queue, void (^handler)(int));

typedef struct { double width, height; } FGDim;

static BOOL gEnabled = YES;
static BOOL gDebug = NO;
static NSUInteger gGrid = 4;
static double gIconSize = -1;    // -1: the system's value
static double gIconSpacing = -1; // -1: the system's value
static double gFloatyWidth = -1; // -1: the system's value, otherwise points taken off
static double gFloatyHeight = -1;// -1: the system's value, otherwise the new height
static BOOL gAutoFit = YES;      // size the cells so N×N fits the icon exactly
static BOOL gPrefsRead = NO;
static int gNotifyToken = 0;
static Class gFlowLayoutClass;
static NSUInteger gProbeLines;

static NSUInteger (*origCols)(id, SEL, long);
static NSUInteger (*origRows)(id, SEL, long);
static FGDim (*origGridCellSize)(id, SEL);
static FGDim (*origGridCellSpacing)(id, SEL);
static FGDim (*origFloatySize)(id, SEL);

#pragma mark - settings

static BOOL PrefBool(NSString *key, BOOL fallback)
{
	CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
		(__bridge CFStringRef)kDomain);
	BOOL result = fallback;
	if (value) {
		if (CFGetTypeID(value) == CFBooleanGetTypeID()) {
			result = CFBooleanGetValue((CFBooleanRef)value) ? YES : NO;
		} else if (CFGetTypeID(value) == CFNumberGetTypeID()) {
			result = [(__bridge NSNumber *)value boolValue];
		}
		CFRelease(value);
	}
	return result;
}

static BOOL PrefNumber(NSString *key, double *out)
{
	CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
		(__bridge CFStringRef)kDomain);
	if (!value) return NO;
	BOOL present = NO;
	if (CFGetTypeID(value) == CFNumberGetTypeID()) {
		*out = [(__bridge NSNumber *)value doubleValue];
		present = YES;
	} else if (CFGetTypeID(value) == CFStringGetTypeID()) {
		*out = [(__bridge NSString *)value doubleValue];
		present = YES;
	}
	CFRelease(value);
	return present;
}

static void ReadPrefs(void)
{
	gEnabled = PrefBool(@"enabled", YES);
	gDebug = PrefBool(@"debugLog", NO);

	double n = 4;
	if (PrefNumber(@"gridCount", &n)) {
		if (n < 2) n = 2;
		if (n > 8) n = 8;
	}
	gGrid = (NSUInteger)n;

	if (!PrefNumber(@"iconSize", &gIconSize)) gIconSize = -1;
	if (!PrefNumber(@"iconSpacing", &gIconSpacing)) gIconSpacing = -1;
	if (!PrefNumber(@"floatyWidth", &gFloatyWidth)) gFloatyWidth = -1;
	if (!PrefNumber(@"floatyHeight", &gFloatyHeight)) gFloatyHeight = -1;
	gAutoFit = PrefBool(@"autoFit", YES);
	gPrefsRead = YES;
}

static void ProbeReset(void)
{
	CFPreferencesSetAppValue(CFSTR("probe"), CFSTR(""), (__bridge CFStringRef)kProbeDomain);
	CFPreferencesAppSynchronize((__bridge CFStringRef)kProbeDomain);
	gProbeLines = 0;
}

static void Probe(NSString *line)
{
	if (!gDebug || gProbeLines > 300) return;
	gProbeLines++;
	NSMutableString *buf = [NSMutableString string];
	CFPropertyListRef old = CFPreferencesCopyAppValue(CFSTR("probe"),
		(__bridge CFStringRef)kProbeDomain);
	if (old && CFGetTypeID(old) == CFStringGetTypeID()) {
		[buf appendString:(__bridge NSString *)old];
	}
	if (old) CFRelease(old);
	if (buf.length > 20000) [buf setString:@""];
	[buf appendFormat:@"%@\n", line];
	CFPreferencesSetAppValue(CFSTR("probe"), (__bridge CFStringRef)buf,
		(__bridge CFStringRef)kProbeDomain);
	CFPreferencesAppSynchronize((__bridge CFStringRef)kProbeDomain);
}

#pragma mark - the folder's grid

static BOOL IsFolderLayout(id obj)
{
	Class extended = objc_getClass("SBIconListFlowExtendedLayout");
	if (extended && [obj isKindOfClass:extended]) return NO;
	return gFlowLayoutClass && [obj isKindOfClass:gFlowLayoutClass];
}

static NSUInteger HookCols(id self, SEL _cmd, long orientation)
{
	NSUInteger real = origCols(self, _cmd, orientation);
	if (!gPrefsRead) ReadPrefs();
	if (!gEnabled || !IsFolderLayout(self)) return real;
	Probe([NSString stringWithFormat:@"folder grid %lux%lu (system %lux%lu)",
		(unsigned long)gGrid, (unsigned long)gGrid, (unsigned long)real, (unsigned long)real]);
	return gGrid;
}

static NSUInteger HookRows(id self, SEL _cmd, long orientation)
{
	NSUInteger real = origRows(self, _cmd, orientation);
	if (!gPrefsRead) ReadPrefs();
	if (!gEnabled || !IsFolderLayout(self)) return real;
	return gGrid;
}

#pragma mark - mini icon size and spacing

static FGDim HookGridCellSize(id self, SEL _cmd)
{
	FGDim real = origGridCellSize(self, _cmd);
	if (!gPrefsRead) ReadPrefs();
	if (!gEnabled) return real;

	// A size set in the settings always wins; auto fit only fills in when none is
	// set, so moving the size slider is never silently ignored.
	if (gIconSize > 0) {
		double out = gIconSize;
		if (isfinite(out) && out > 0) {
			Probe([NSString stringWithFormat:@"cell size %.2f (system %.2f)", out, real.width]);
			return (FGDim){ out, out };
		}
	}

	// Auto fit: keep the whole grid inside the box the stock 3×3 grid takes, so
	// N×N is centred in the icon instead of overflowing its bottom and right.
	// The box is measured from the unmodified values: 3 cells and 2 gaps.
	if (gAutoFit && gGrid >= 2 && real.width > 0) {
		double spacing = gIconSpacing;
		if (spacing < 0 && origGridCellSpacing) {
			spacing = origGridCellSpacing(self, sel_registerName("gridCellSpacing")).width;
		}
		double sysSpacing = origGridCellSpacing
			? origGridCellSpacing(self, sel_registerName("gridCellSpacing")).width : 3;
		if (!isfinite(spacing) || spacing < 0) spacing = sysSpacing;
		double box = 3.0 * real.width + 2.0 * sysSpacing;
		double cell = (box - (double)(gGrid - 1) * spacing) / (double)gGrid;
		if (!isfinite(cell) || cell < 4) cell = 4;
		if (cell > real.width) cell = real.width;
		Probe([NSString stringWithFormat:@"autofit cell %.2f spacing %.1f (box %.0f, system cell %.2f)",
			cell, spacing, box, real.width]);
		return (FGDim){ cell, cell };
	}

	if (gIconSize <= 0) return real;
	Probe([NSString stringWithFormat:@"cell size %.2f (system %.2f)", gIconSize, real.width]);
	return (FGDim){ gIconSize, gIconSize };
}
static FGDim HookGridCellSpacing(id self, SEL _cmd)
{
	FGDim real = origGridCellSpacing(self, _cmd);
	if (!gPrefsRead) ReadPrefs();
	if (!gEnabled || gIconSpacing < 0) return real;
	double out = gIconSpacing;
	if (!isfinite(out) || out < 0) return real;
	Probe([NSString stringWithFormat:@"cell spacing %.2f (system %.2f)", out, real.width]);
	return (FGDim){ out, out };
}

#pragma mark - floaty folder size

static FGDim HookFloatySize(id self, SEL _cmd)
{
	FGDim real = origFloatySize(self, _cmd);
	if (!gPrefsRead) ReadPrefs();
	if (!gEnabled) return real;
	FGDim out = real;
	// 0 keeps the system size; any other value is the size itself, so it can be
	// both smaller and larger than what the system uses.
	if (gFloatyWidth > 0 && isfinite(gFloatyWidth)) {
		double maxWidth = 480;
		// Never wider than the screen: anything beyond it is clipped anyway.
		CGRect screen = [UIScreen mainScreen].bounds;
		if (screen.size.width > 0 && screen.size.width < maxWidth) maxWidth = screen.size.width;
		out.width = gFloatyWidth;
		if (out.width < 200) out.width = 200;
		if (out.width > maxWidth) out.width = maxWidth;
	}
	if (gFloatyHeight > 0 && isfinite(gFloatyHeight)) {
		out.height = gFloatyHeight;
		if (out.height < 200) out.height = 200;
		if (out.height > 900) out.height = 900;
	}
	if (out.width != real.width || out.height != real.height) {
		Probe([NSString stringWithFormat:@"floaty %.0fx%.0f (system %.0fx%.0f)",
			out.width, out.height, real.width, real.height]);
	}
	return out;
}

#pragma mark - applying a change

static void RefreshFolderIcons(void)
{
	Class cacheClass = objc_getClass("SBFolderIconImageCache");
	if (cacheClass && [cacheClass respondsToSelector:@selector(sharedInstance)]) {
		id cache = ((id (*)(id, SEL))objc_msgSend)(cacheClass, @selector(sharedInstance));
		if ([cache respondsToSelector:@selector(informObserversOfUpdateForAllFolderIcons)]) {
			((void (*)(id, SEL))objc_msgSend)(cache,
				@selector(informObserversOfUpdateForAllFolderIcons));
			LOG("folder icon cache refreshed");
		}
	}
}

static void SettingsChanged(void)
{
	ReadPrefs();
	LOG("settings changed: enabled=%d grid=%lu size=%.1f spacing=%.1f floaty=%.0fx%.0f autofit=%d",
		gEnabled, (unsigned long)gGrid, gIconSize, gIconSpacing, gFloatyWidth, gFloatyHeight,
		gAutoFit);
	ProbeReset();
	Probe([NSString stringWithFormat:@"settings: enabled=%d grid=%lu size=%.1f spacing=%.1f "
		"floatyWidth=%.0f floatyHeight=%.0f autoFit=%d", gEnabled, (unsigned long)gGrid,
		gIconSize, gIconSpacing, gFloatyWidth, gFloatyHeight, gAutoFit]);
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
		dispatch_get_main_queue(), ^{
			ReadPrefs();
			RefreshFolderIcons();
		});
}

#pragma mark - install

static void HookInstance(const char *className, const char *selName, IMP hook, IMP *original)
{
	if (*original) return;
	Class cls = objc_getClass(className);
	if (!cls) return;
	SEL sel = sel_registerName(selName);
	if (!class_respondsToSelector(cls, sel)) return;
	pMSHookMessageEx(cls, sel, hook, original);
}

static void InstallHooks(void)
{
	gFlowLayoutClass = objc_getClass("SBIconListFlowLayout");
	HookInstance("SBIconListFlowLayout", "numberOfColumnsForOrientation:",
		(IMP)HookCols, (IMP *)&origCols);
	HookInstance("SBIconListFlowLayout", "numberOfRowsForOrientation:",
		(IMP)HookRows, (IMP *)&origRows);
	HookInstance("SBHFolderIconVisualConfiguration", "gridCellSize",
		(IMP)HookGridCellSize, (IMP *)&origGridCellSize);
	HookInstance("SBHFolderIconVisualConfiguration", "gridCellSpacing",
		(IMP)HookGridCellSpacing, (IMP *)&origGridCellSpacing);
	HookInstance("SBHFloatyFolderVisualConfiguration", "contentBackgroundSize",
		(IMP)HookFloatySize, (IMP *)&origFloatySize);
	if (gDebug) {
		Probe([NSString stringWithFormat:@"hooks: cols=%d rows=%d size=%d spacing=%d floaty=%d flow=%d",
			origCols != NULL, origRows != NULL, origGridCellSize != NULL,
			origGridCellSpacing != NULL, origFloatySize != NULL, gFlowLayoutClass != NULL]);
	}
}

__attribute__((constructor)) static void FolderGridInit(void)
{
	gLog = os_log_create("com.apelin.foldergrid", "tweak");
	LOG("ApelinLoaded %s", APELIN_BUILD_ID);

	pMSHookMessageEx = dlsym(RTLD_DEFAULT, "MSHookMessageEx");
	if (!pMSHookMessageEx) {
		void *lib = dlopen("/usr/lib/libsubstrate.dylib", RTLD_NOW);
		if (!lib) lib = dlopen("/usr/lib/libhooker.dylib", RTLD_NOW);
		if (lib) pMSHookMessageEx = dlsym(lib, "MSHookMessageEx");
	}
	if (!pMSHookMessageEx) {
		LOG("MSHookMessageEx missing, doing nothing");
		return;
	}

	InstallHooks();
	ReadPrefs();

	// SpringBoardHome finishes loading after this constructor, so try again.
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)),
		dispatch_get_main_queue(), ^{ InstallHooks(); });
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
		dispatch_get_main_queue(), ^{ ReadPrefs(); });

	notify_register_dispatch([kDomain stringByAppendingString:@"/changed"].UTF8String,
		&gNotifyToken, dispatch_get_main_queue(), ^(int token) {
			(void)token;
			SettingsChanged();
		});
}
