// Folder Grid — the Settings pane's principal class.
// Root.plist holds the rows; Preferences reads and writes com.apelin.foldergrid
// and posts com.apelin.foldergrid/changed after a change, which the tweak
// listens for.
#import <Preferences/PSListController.h>

@interface FolderGridRootListController : PSListController
@end

@implementation FolderGridRootListController

- (NSArray *)specifiers
{
	if (_specifiers == nil) {
		_specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
	}
	return _specifiers;
}

@end
