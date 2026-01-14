#import "StartWindowControl.h"

#import "NSURL.h"
#import "RecentDocumentTableCellView.h"
#import "LocalizableStrings.h"
#import "ControlConstants.h"
#import "PreferencesPanelControl.h"

NSString*  TaglineTable = @"Taglines";
NSString*  NumTaglines = @"num-taglines";
NSString*  TaglineFormat = @"tagline-%d";

NSString*  fdaPreferencesUrl =
  @"x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles";

// Used for the second step (FDA Verification), switched to Safari for reliability
NSString*  checkFdaPermissionsPath = @"~/Library/Safari";

// Track if we have already shown the success message
NSString* StartupChecksPassedKey = @"StartupChecksPassed";

@interface StartWindowControl (PrivateMethods)

- (void) setTagLineField;
- (void) startScan:(NSInteger)selectedRow sender:(id)sender;

@property (nonatomic, readonly) NSString *appVersionString;

- (void) performStartupChecks;
- (void) showDriveAccessAlert;
- (void) showFdaAlert;
- (void) showSuccessAlert;
- (BOOL) hasFdaPermissions;
- (BOOL) suppressFdaSheetEnabled;
- (void) handleSuppressFdaWarningButton:(id)sender;
- (void) handleEditFdaPreferences;
- (void) promptForRootDriveSelection;
- (void) restorePermission;

@end // @interface StartWindowControl (PrivateMethods)

@implementation StartWindowControl {
    BOOL _driveAccessActive;
}

- (instancetype) initWithMainMenuControl:(MainMenuControl *)mainMenuControlVal {
  if (self = [super initWithWindow: nil]) {
    mainMenuControl = [mainMenuControlVal retain];

    numTagLines = [NSBundle.mainBundle localizedStringForKey: NumTaglines
                                                       value: @"1"
                                                       table: TaglineTable].intValue;

    // Show a random tagline
    tagLineIndex = arc4random_uniform(numTagLines);

    forceReloadOnShow = NO;
    _driveAccessActive = NO;
  }
  return self;
}

- (void) dealloc {
  NSLog(@"StartWindowControl.dealloc");
  [mainMenuControl release];

  [super dealloc];
}

- (NSString *)windowNibName {
  return @"StartWindow";
}

- (void)windowDidLoad {
  [super windowDidLoad];
  
  recentScansView.delegate = self;
  recentScansView.dataSource = self;
  recentScansView.doubleAction = @selector(scanActionAfterDoubleClick:);

  [recentScansView registerForDraggedTypes: NSURL.supportedPasteboardTypes];
  [recentScansView sizeLastColumnToFit];

  [self setTagLineField];
  
  // Step 0: Attempt to restore previous drive access silently
  [self restorePermission];
}


//----------------------------------------------------------------------------
// NSTableSource

- (NSInteger) numberOfRowsInTableView:(NSTableView *)tableView {
  return NSDocumentController.sharedDocumentController.recentDocumentURLs.count + 1;
}

- (NSView *)tableView:(NSTableView *)tableView
   viewForTableColumn:(NSTableColumn *)tableColumn
                  row:(NSInteger)row {
  
  RecentDocumentTableCellView *cellView = [tableView makeViewWithIdentifier: @"RecentScanView"
                                                                      owner: self];

  NSInteger  numRecent = NSDocumentController.sharedDocumentController.recentDocumentURLs.count;

  if (row < numRecent) {
    NSURL *docUrl = NSDocumentController.sharedDocumentController.recentDocumentURLs[row];

    cellView.textField.stringValue =
      [NSFileManager.defaultManager displayNameAtPath: docUrl.path];
    cellView.imageView.image = [NSWorkspace.sharedWorkspace iconForFile: docUrl.path];
    cellView.secondTextField.stringValue = docUrl.path;
  } else {
    NSString  *msg = ((numRecent > 0) ?
                      NSLocalizedString(@"Select Other Folder",
                                        @"Entry in Start window, alongside other options") :
                      NSLocalizedString(@"Select Folder", @"Solitairy entry in Start window"));

    cellView.textField.stringValue = msg;
    cellView.secondTextField.stringValue = LocalizationNotNeeded(@"...");
  }

  return cellView;
}

- (NSDragOperation) tableView:(NSTableView *)tableView
                 validateDrop:(id <NSDraggingInfo>)info
                  proposedRow:(NSInteger)row
        proposedDropOperation:(NSTableViewDropOperation)op {

  NSURL *filePathURL = [NSURL getFileURLFromPasteboard: info.draggingPasteboard];
  //NSLog(@"Drop request with %@", filePathURL);

  if (filePathURL.isDirectory) {
    return NSDragOperationGeneric;
  }

  return NSDragOperationNone;
}

- (BOOL) tableView:(NSTableView *)tableView
        acceptDrop:(id <NSDraggingInfo>)info
               row:(NSInteger)row
     dropOperation:(NSTableViewDropOperation)op {

  NSURL *filePathURL = [NSURL getFileURLFromPasteboard: info.draggingPasteboard];
  //NSLog(@"Accepting drop request with %@", filePathURL);

  [mainMenuControl scanFolder: filePathURL.path];

  return YES;
}

//----------------------------------------------------------------------------

- (IBAction) scanAction:(id)sender {
  [self startScan: recentScansView.selectedRow sender: sender];
}

- (IBAction) scanActionAfterDoubleClick:(id)sender {
  [self startScan: recentScansView.clickedRow sender: sender];
}

- (IBAction) clearRecentScans:(id)sender {
  [NSDocumentController.sharedDocumentController clearRecentDocuments: sender];

  [recentScansView reloadData];
  clearHistoryButton.enabled = false;
}

- (IBAction) helpAction:(id)sender {
  [self.window close];

  [NSApplication.sharedApplication showHelp: sender];
}

- (void) cancelOperation:(id)sender {
  [self.window close];
}

- (void) showWindow:(id)sender {
  // Except when the window is first shown, always reload the data as the number and order of recent
  // documents may have changed.
  if (forceReloadOnShow) {
    [recentScansView reloadData];
  } else {
    forceReloadOnShow = YES;
  }

  clearHistoryButton.enabled =
    NSDocumentController.sharedDocumentController.recentDocumentURLs.count > 0;

  [super showWindow: sender];

  // Initiate the two-step verification process
  [self performStartupChecks];
}

// Invoked because the controller is the delegate for the window.
- (void) windowWillClose:(NSNotification *)notification {
  [NSApp stopModal];
}

- (void) changeTagLine {
  tagLineIndex = (tagLineIndex + 1) % numTagLines;
  [self setTagLineField];
}

@end


@implementation StartWindowControl (PrivateMethods)

- (void) setTagLineField {
  NSString  *tagLineKey = [NSString stringWithFormat: TaglineFormat, tagLineIndex + 1];
  NSString  *localizedTagLine = [NSBundle.mainBundle localizedStringForKey: tagLineKey
                                                                     value: nil
                                                                     table: TaglineTable];
  // Nil-check to avoid problems if tag lines are not properly localized
  if (localizedTagLine != nil) {
    tagLine.stringValue = localizedTagLine;
  }
}

- (void) startScan:(NSInteger)selectedRow sender:(id)sender {
  [self.window close];

  NSDocumentController  *controller = NSDocumentController.sharedDocumentController;

  if (selectedRow >= 0 && selectedRow < controller.recentDocumentURLs.count) {
    // Scan selected folder
    NSURL *docUrl = controller.recentDocumentURLs[selectedRow];

    [mainMenuControl scanFolder: docUrl.path];
  } else {
    // Let user select the folder to scan
    [mainMenuControl scanDirectoryView: sender];
  }
}

- (NSString *)appVersionString {
  return [NSBundle.mainBundle objectForInfoDictionaryKey: @"CFBundleShortVersionString"];
}

- (void) performStartupChecks {
    // STEP 1: Check Drive Access (Sandbox)
    // If we haven't successfully restored permissions to the drive, ask for them.
    if (!_driveAccessActive) {
        // Reset success flag because we have regression/failure
        [NSUserDefaults.standardUserDefaults setBool:NO forKey:StartupChecksPassedKey];
        [self showDriveAccessAlert];
        return; // Don't check FDA until this is resolved
    }
    
    // STEP 2: Check Full Disk Access (Privacy)
    // We only reach here if we HAVE drive access.
    if (![self hasFdaPermissions]) {
        // Reset success flag because we have regression/failure
        [NSUserDefaults.standardUserDefaults setBool:NO forKey:StartupChecksPassedKey];
        
        if (![self suppressFdaSheetEnabled]) {
            [self showFdaAlert];
        }
        return;
    }
    
    // STEP 3: Setup Complete (Success)
    // All checks passed. If this is the first time (or first time since failure), verify with user.
    if (![NSUserDefaults.standardUserDefaults boolForKey:StartupChecksPassedKey]) {
        [self showSuccessAlert];
    }
}

- (void) showDriveAccessAlert {
    NSAlert *alert = [[[NSAlert alloc] init] autorelease];
    [alert addButtonWithTitle: NSLocalizedString(@"Continue", @"FDA warning sheet")];
    [alert addButtonWithTitle: CANCEL_BUTTON_TITLE];
    
    alert.messageText = NSLocalizedString
        (@"Drive Access Required", @"FDA warning sheet");
    
    alert.informativeText = NSLocalizedString
        (@"GrandPerspective needs access to your drive to verify permissions and scan files. Please select your main drive (e.g. Macintosh HD) in the following prompt.", @"FDA warning sheet");

    [alert beginSheetModalForWindow: self.window completionHandler: ^(NSModalResponse returnCode) {
        if (returnCode == NSAlertFirstButtonReturn) {
            [self promptForRootDriveSelection];
        }
    }];
}

- (void) showFdaAlert {
    NSAlert *alert = [[[NSAlert alloc] init] autorelease];
    
    // Options: Fix it, or Continue anyway
    [alert addButtonWithTitle: NSLocalizedString(@"Edit System Preferences", @"FDA warning sheet")];
    [alert addButtonWithTitle: NSLocalizedString(@"Continue", @"FDA warning sheet")];
    
    alert.messageText = NSLocalizedString
      (@"GrandPerspective seems to lack Full Disk Access permissions",
      @"FDA warning sheet");
    
    alert.informativeText = NSLocalizedString
      (@"This may limit the disk content it can see. To remedy this, you can grant the permissions via the System Preferences.",
       @"FDA warning sheet");

    alert.showsSuppressionButton = YES;
    alert.suppressionButton.target = self;
    alert.suppressionButton.action = @selector(handleSuppressFdaWarningButton:);
    alert.suppressionButton.title = NSLocalizedString(@"Do not show again", @"FDA warning sheet");
    alert.suppressionButton.state = ([self suppressFdaSheetEnabled] ? NSControlStateValueOn : NSControlStateValueOff);

    [alert beginSheetModalForWindow: self.window completionHandler: ^(NSModalResponse returnCode) {
        if (returnCode == NSAlertFirstButtonReturn) {
            [self handleEditFdaPreferences];
        }
    }];
}

- (void) showSuccessAlert {
    NSAlert *successAlert = [[[NSAlert alloc] init] autorelease];
    successAlert.messageText = NSLocalizedString(@"Setup Complete", @"FDA success");
    successAlert.informativeText = NSLocalizedString(@"Full Disk Access is verified.", @"FDA success");
    [successAlert runModal];
    
    // Mark as passed so we don't annoy the user next time
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:StartupChecksPassedKey];
}

- (BOOL) hasFdaPermissions {
  // Verifying TCC/Privacy permissions requires Drive Access to be active first.
  NSString *path = checkFdaPermissionsPath.stringByExpandingTildeInPath;
  NSString *tildeReplacement = [path substringToIndex:
                                path.length - checkFdaPermissionsPath.length + 1];

  NSRange range = [tildeReplacement rangeOfString: @"/Library/Containers"];
  if (range.location != NSNotFound) {
    // Path is sand-boxed. Replace sandbox home path by actual user home.

    NSString *userHome = [tildeReplacement substringToIndex: range.location];
    path = [userHome stringByAppendingPathComponent:
            [checkFdaPermissionsPath substringFromIndex: 2]];
  }

  NSError *error = nil;
  [NSFileManager.defaultManager contentsOfDirectoryAtPath: path error: &error];

  if (error) {
    NSLog(@"FDA permission check using %@ failed, error: %@", path, error);
    return NO;
  }

  NSLog(@"FDA permission check using %@ succeeded", path);
  return YES;
}

- (void) promptForRootDriveSelection {
  NSOpenPanel *openPanel = [NSOpenPanel openPanel];
  [openPanel setCanChooseFiles:NO];
  [openPanel setCanChooseDirectories:YES];
  [openPanel setAllowsMultipleSelection:NO];
  [openPanel setPrompt:NSLocalizedString(@"Select Drive", @"Open panel prompt")];
  [openPanel setMessage:NSLocalizedString(@"Select your main drive (e.g. Macintosh HD)", @"Open panel message")];
  
  // Set directory to /Volumes so the user sees the list of drives
  [openPanel setDirectoryURL:[NSURL fileURLWithPath:@"/Volumes"]];

  [openPanel beginSheetModalForWindow:self.window completionHandler:^(NSInteger result) {
    if (result == NSModalResponseOK) {
      NSURL *selectedUrl = openPanel.URL;
      NSLog(@"User selected URL: %@", selectedUrl.path);

      // 1. Create persistence bookmark
      NSError *error = nil;
      NSData *bookmarkData = [selectedUrl bookmarkDataWithOptions:NSURLBookmarkCreationWithSecurityScope
                           includingResourceValuesForKeys:nil
                                            relativeToURL:nil
                                                    error:&error];
      
      if (bookmarkData) {
          [NSUserDefaults.standardUserDefaults setObject:bookmarkData forKey:@"FdaBookmark"];
          [NSUserDefaults.standardUserDefaults synchronize];
      } else {
          NSLog(@"Failed to create bookmark: %@", error);
      }

      // 2. Activate permissions for this session
      BOOL accessing = [selectedUrl startAccessingSecurityScopedResource];
      if (accessing) {
          _driveAccessActive = YES;
      } else {
          NSLog(@"Failed to access security scoped resource for: %@", selectedUrl);
      }

      // 3. Immediately trigger the next step (FDA Check)
      if (_driveAccessActive) {
          if ([self hasFdaPermissions]) {
              // Both checks passed! Show Success.
              [self showSuccessAlert];
          } else {
              // Drive access good, FDA bad.
              [NSUserDefaults.standardUserDefaults setBool:NO forKey:StartupChecksPassedKey];
              [self showFdaAlert];
          }
      } else {
          // Failed to get drive access
          [NSUserDefaults.standardUserDefaults setBool:NO forKey:StartupChecksPassedKey];
      }
    }
  }];
}

- (void) restorePermission {
    NSData *bookmarkData = [NSUserDefaults.standardUserDefaults objectForKey:@"FdaBookmark"];
    if (!bookmarkData) return;

    NSError *error = nil;
    BOOL isStale = NO;
    NSURL *allowedUrl = [NSURL URLByResolvingBookmarkData:bookmarkData
                                                  options:NSURLBookmarkResolutionWithSecurityScope
                                            relativeToURL:nil
                                      bookmarkDataIsStale:&isStale
                                                    error:&error];

    if (allowedUrl) {
        if ([allowedUrl startAccessingSecurityScopedResource]) {
            NSLog(@"Restored drive access to: %@", allowedUrl.path);
            _driveAccessActive = YES;
        }
    }
}

- (BOOL) suppressFdaSheetEnabled {
  NSUserDefaults  *userDefaults = NSUserDefaults.standardUserDefaults;
  NSString  *suppressVersion = [userDefaults stringForKey: SuppressFdaWarningSheetKey];

  return [suppressVersion isEqualToString: self.appVersionString];
}

- (void) handleSuppressFdaWarningButton:(id)sender {
  NSUserDefaults  *userDefaults = NSUserDefaults.standardUserDefaults;
  if ([sender state] == NSControlStateValueOn) {
    [userDefaults setObject: self.appVersionString forKey: SuppressFdaWarningSheetKey];
  } else {
    [userDefaults removeObjectForKey: SuppressFdaWarningSheetKey];
  }
}

- (void) handleEditFdaPreferences {
  NSURL *url = [NSURL URLWithString: fdaPreferencesUrl];
  [NSWorkspace.sharedWorkspace openURL: url];
}

@end // @interface StartWindowControl (PrivateMethods)
