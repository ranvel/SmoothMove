//
//  AppDelegate.m
//  SmoothMove - Pure CG Implementation
//
//  Window drag detection using pure CoreGraphics APIs
//  Created by ranvel on 2025-10-30.
//

#import "AppDelegate.h"

// ===== HUD Window  =====
#ifdef DEBUG
@implementation HUDWindow
- (instancetype)initWithContentRect:(NSRect)contentRect {
	self = [super initWithContentRect:contentRect
						styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskUtilityWindow | NSWindowStyleMaskHUDWindow
						  backing:NSBackingStoreBuffered
							defer:NO];
	if (self) {
		[self setLevel:NSFloatingWindowLevel];
		[self setCollectionBehavior:NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorStationary];
		[self setFloatingPanel:YES];
		[self setHidesOnDeactivate:NO];
		[self setBackgroundColor:[NSColor colorWithWhite:0.1 alpha:0.9]];
		[self setOpaque:NO];
		[self setTitle:@"🔎 What a drag!"];
	}
	return self;
}
@end
#endif

// MARK: CGEventTap Callback
static CGEventRef eventCallback(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *refcon) {
	AppDelegate *self = (__bridge AppDelegate *)refcon;

	// Handle event tap being disabled
	if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
		CGEventTapEnable(self.eventTap, true);
		return event;
	}

	// Only process if enabled
	if (!self.isEnabled) {
		return event;
	}

	// Check for both mouse and trackpad (untested) drag events
	BOOL isMouseDown = (type == kCGEventLeftMouseDown);
	BOOL isDragEvent = (type == kCGEventLeftMouseDragged || type == kCGEventMouseMoved);
	BOOL isMouseUp = (type == kCGEventLeftMouseUp);

	// For trackpad, check if left button is down during move events
	if (type == kCGEventMouseMoved) {
		CGEventFlags flags = CGEventGetFlags(event);
		if ((flags & NSEventMaskLeftMouseDown) != 0) {
			isDragEvent = YES;
		}
	}

	if (isMouseDown) {
		// ===== Find window using CG APIs =====
		if (self.dragState.windowID == 0) {
			CGPoint mouseLocation = CGEventGetLocation(event);
			#ifdef DEBUG
			NSLog(@"🐭 Mouse down at (%.0f, %.0f) - finding window with CG APIs", mouseLocation.x, mouseLocation.y);
			#endif

			// Get all on-screen windows
			CFArrayRef windowList = CGWindowListCopyWindowInfo(
				kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
				kCGNullWindowID
			);

			if (windowList) {
				CFIndex count = CFArrayGetCount(windowList);
				#ifdef DEBUG
				NSLog(@"   Scanning %ld windows...", count);
				#endif

				// Find window at cursor position - ONLY layer 0 (normal app windows)
				for (CFIndex i = 0; i < count; i++) {
					CFDictionaryRef window = CFArrayGetValueAtIndex(windowList, i);

					// CRITICAL: Check window layer - we only want normal app windows (layer 0)
					CFNumberRef layerRef = CFDictionaryGetValue(window, kCGWindowLayer);
					int layer = 999;
					if (layerRef) {
						CFNumberGetValue(layerRef, kCFNumberIntType, &layer);
					}

					// Skip non-app windows (Dock layer 20, wallpaper layer < 0, etc.)
					if (layer != 0) {
						continue;
					}

					// Get window bounds
					CFDictionaryRef boundsDict = CFDictionaryGetValue(window, kCGWindowBounds);
					CGRect bounds;
					if (CGRectMakeWithDictionaryRepresentation(boundsDict, &bounds)) {
						// Check if mouse is in this window
						if (CGRectContainsPoint(bounds, mouseLocation)) {
							// Get window ID
							CFNumberRef windowIDRef = CFDictionaryGetValue(window, kCGWindowNumber);
							uint32_t winID = 0;
							CFNumberGetValue(windowIDRef, kCFNumberSInt32Type, &winID);

							// Get window owner name for logging
							CFStringRef ownerName = CFDictionaryGetValue(window, kCGWindowOwnerName);
							CFStringRef windowName = CFDictionaryGetValue(window, kCGWindowName);
							char ownerBuffer[256] = "Unknown";
							char nameBuffer[256] = "";
							if (ownerName) {
								CFStringGetCString(ownerName, ownerBuffer, sizeof(ownerBuffer), kCFStringEncodingUTF8);
							}
							if (windowName) {
								CFStringGetCString(windowName, nameBuffer, sizeof(nameBuffer), kCFStringEncodingUTF8);
							}

							#ifdef DEBUG
							NSLog(@"✅ Found layer-0 window %d: %s \"%s\"", winID, ownerBuffer, nameBuffer);
							NSLog(@"   Bounds: (%.0f, %.0f) size %.0fx%.0f",
								  bounds.origin.x, bounds.origin.y, bounds.size.width, bounds.size.height);
							#endif

							// Initialize drag state
							DragState newState;
							newState.startMousePosition = mouseLocation;
							newState.startWindowBounds = bounds;
							newState.windowID = winID;
							newState.isDragging = NO;
							newState.isResizing = NO;  // Will be detected during drag events
							newState.dragStartTime = [NSDate timeIntervalSinceReferenceDate];
							self.dragState = newState;

							// Update HUD
							#ifdef DEBUG
							dispatch_async(dispatch_get_main_queue(), ^{
								[self.statusLabel setStringValue:@"🔽 Mouse down - monitoring for drag..."];
								[self.statusLabel setTextColor:[NSColor yellowColor]];
							});
							#endif

							break; // Found the first layer-0 window, stop searching
						}
					}
				}

				CFRelease(windowList);
			} else {
				#ifdef DEBUG
				NSLog(@"❌ Failed to get window list from CG");
				#endif
			}
		}

	} else if (isDragEvent) {
		// ===== DRAG EVENT: Check if window moved using CG APIs =====
		CGEventFlags flags = CGEventGetFlags(event);
		BOOL leftButtonDown = (type == kCGEventLeftMouseDragged) ||
		((flags & NSEventMaskLeftMouseDown) != 0);

		if (leftButtonDown && self.dragState.windowID != 0) {
			// Get current window bounds by window ID
			CFArrayRef windowList = CGWindowListCopyWindowInfo(
				kCGWindowListOptionIncludingWindow,
				self.dragState.windowID
			);

			if (windowList && CFArrayGetCount(windowList) > 0) {
				CFDictionaryRef window = CFArrayGetValueAtIndex(windowList, 0);
				CFDictionaryRef boundsDict = CFDictionaryGetValue(window, kCGWindowBounds);
				CGRect currentBounds;

				if (CGRectMakeWithDictionaryRepresentation(boundsDict, &currentBounds)) {
					// Calculate how much the window SIZE changed
					CGFloat widthDelta = fabs(currentBounds.size.width - self.dragState.startWindowBounds.size.width);
					CGFloat heightDelta = fabs(currentBounds.size.height - self.dragState.startWindowBounds.size.height);

					// CRITICAL: Detect resize ONCE and flag it for the entire operation
					if (!self.dragState.isResizing && (widthDelta > 2 || heightDelta > 2)) {
						// Window size changed - this is a RESIZE operation!
						DragState newState = self.dragState;
						newState.isResizing = YES;
						self.dragState = newState;

						#ifdef DEBUG
						NSLog(@"📏 RESIZE DETECTED! Size changed by Δw=%.0f, Δh=%.0f - will NOT apply Option flag",
							  widthDelta, heightDelta);
						#endif

						#ifdef DEBUG
						dispatch_async(dispatch_get_main_queue(), ^{
							[self.statusLabel setStringValue:@"📏 Resizing (Option flag disabled)"];
							[self.statusLabel setTextColor:[NSColor orangeColor]];
						});
						#endif
					}

					// If this is a RESIZE operation, skip everything else
					if (self.dragState.isResizing) {
						// Do nothing - no Option flag for resize!
						CFRelease(windowList);
						return event;
					}

					// Not resizing - check if it's a DRAG (window position moved)
					CGFloat windowDeltaX = fabs(currentBounds.origin.x - self.dragState.startWindowBounds.origin.x);
					CGFloat windowDeltaY = fabs(currentBounds.origin.y - self.dragState.startWindowBounds.origin.y);

					// If window moved more than 2 pixels, it's being dragged
					if (windowDeltaX > 2 || windowDeltaY > 2) {
						if (!self.dragState.isDragging) {
							// First detection of actual dragging!
							DragState newState = self.dragState;
							newState.isDragging = YES;
							self.dragState = newState;

							#ifdef DEBUG
							NSLog(@"✅ DRAG CONFIRMED! Window %d moved Δx=%.0f, Δy=%.0f",
								  self.dragState.windowID, windowDeltaX, windowDeltaY);

							// Update HUD
							dispatch_async(dispatch_get_main_queue(), ^{
								[self.statusLabel setStringValue:@"✅ DRAGGING DETECTED! Window is moving!"];
								[self.statusLabel setTextColor:[NSColor greenColor]];
							});
							#endif
						}

						// Apply Option flag NOW that we confirmed it's a drag (not resize)!
						CGEventFlags currentFlags = CGEventGetFlags(event);
						CGEventFlags newFlags = currentFlags | kCGEventFlagMaskAlternate;
						CGEventSetFlags(event, newFlags);

						// Update menu bar icon - debug only
						#ifdef DEBUG
						dispatch_async(dispatch_get_main_queue(), ^{
							self.statusItem.button.title = @"🔥";

							NSString *dragInfo = [NSString stringWithFormat:@"🎯 Dragging! Δx=%.0f, Δy=%.0f",
								windowDeltaX, windowDeltaY];
							[self.statusLabel setStringValue:dragInfo];
						});
						#endif
					}
				}

				CFRelease(windowList);
			}
		}

	} else if (isMouseUp) {
		// ===== MOUSE UP: Clean up drag state =====
		if (self.dragState.isDragging) {
			#ifdef DEBUG
			NSLog(@"🛑 Drag ended");
			#endif

			// Update menu bar icon back to normal
			dispatch_async(dispatch_get_main_queue(), ^{
				self.statusItem.button.title = @"🌊";

				#ifdef DEBUG
				NSTimeInterval dragDuration = [NSDate timeIntervalSinceReferenceDate] - self.dragState.dragStartTime;
				NSString *summary = [NSString stringWithFormat:@"📊 Drag completed! Duration: %.2fs", dragDuration];
				[self.statusLabel setStringValue:summary];
				[self.statusLabel setTextColor:[NSColor cyanColor]];

				// Reset after 2 seconds
				dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
					[self.statusLabel setStringValue:@"🖱️ Ready to detect dragging..."];
					[self.statusLabel setTextColor:[NSColor greenColor]];
				});
				#endif
			});

			// Remove Option flag from the mouse up event
			CGEventFlags currentFlags = CGEventGetFlags(event);
			CGEventFlags newFlags = currentFlags & ~kCGEventFlagMaskAlternate;
			CGEventSetFlags(event, newFlags);
		} else {
			// Click without drag
			#ifdef DEBUG
			dispatch_async(dispatch_get_main_queue(), ^{
				[self.statusLabel setStringValue:@"🖱️ Click without drag"];
				[self.statusLabel setTextColor:[NSColor orangeColor]];

				dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
					[self.statusLabel setStringValue:@"🖱️ Ready to detect dragging..."];
					[self.statusLabel setTextColor:[NSColor greenColor]];
				});
			});
			#endif
		}

		// Clean up drag state
		DragState newState = {};
		self.dragState = newState;
	}

	return event;
}

@implementation AppDelegate

// MARK: - Setup & Initialization

- (void)applicationDidFinishLaunching:(NSNotification *)aNotification {
	// Initialize properties
	self.isEnabled = YES;

	// Check for accessibility permissions
	[self checkAccessibilityPermissions];

	// Create menu bar item
	[self setupMenuBar];

	#ifdef DEBUG
	// Setup HUD window
	[self setupHUD];

	// Start HUD monitoring
	[self startMonitoring];
	#endif

	// Start CG event tap
	[self startEventTap];
}

- (void)checkAccessibilityPermissions {
	#ifdef DEBUG
	NSLog(@"🔐 Checking accessibility permissions...");
	#endif

	NSDictionary *options = @{(__bridge id)kAXTrustedCheckOptionPrompt: @YES};
	BOOL accessibilityEnabled = AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);

	if (!accessibilityEnabled) {
		#ifdef DEBUG
		NSLog(@"❌ ACCESSIBILITY PERMISSIONS NOT GRANTED!");
		NSLog(@"   CGEventTap requires accessibility permissions.");
		#endif

		NSAlert *alert = [[NSAlert alloc] init];
		alert.messageText = @"Accessibility Permission Required";
		alert.informativeText = @"SmoothMove needs accessibility permissions to monitor mouse clicks or taps.\n\nPlease grant permission in System Settings -> Privacy & Security -> Accessibility.";
		alert.alertStyle = NSAlertStyleWarning;
		[alert addButtonWithTitle:@"OK"];
		[alert runModal];
	} else {
		#ifdef DEBUG
		NSLog(@"✅ Accessibility permissions granted - CGEventTap ready!");
		#endif
	}
}

// MARK: - Menu Bar Setup

- (void)setupMenuBar {
	// Create menu bar item
	self.statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];

	// Set icon or text for menu bar
	self.statusItem.button.title = @"🌊";
	self.statusItem.button.toolTip = @"SmoothMove";

	// Create menu
	self.menu = [[NSMenu alloc] init];

	#ifdef DEBUG
	NSMenuItem *methodMenuItem = [[NSMenuItem alloc] initWithTitle:@"Method: Pure CG"
														action:nil
												 keyEquivalent:@""];
	[self.menu addItem:methodMenuItem];

	NSMenuItem *showDebugMenuItem = [[NSMenuItem alloc] initWithTitle:@"Show Debug Window"
														action:@selector(showDebugWindow:)
												 keyEquivalent:@"d"];
	[self.menu addItem:showDebugMenuItem];

	[self.menu addItem:[NSMenuItem separatorItem]];
	#endif

	NSMenuItem *statusMenuItem = [[NSMenuItem alloc] initWithTitle:@"Status: Enabled"
														action:nil
												 keyEquivalent:@""];
	[statusMenuItem setTag:100];
	[self.menu addItem:statusMenuItem];

	[self.menu addItem:[NSMenuItem separatorItem]];

	NSMenuItem *toggleMenuItem = [[NSMenuItem alloc] initWithTitle:@"Disable"
														action:@selector(toggleEnabled:)
												 keyEquivalent:@""];
	[toggleMenuItem setTag:101];
	[self.menu addItem:toggleMenuItem];

	[self.menu addItem:[NSMenuItem separatorItem]];

	[self.menu addItemWithTitle:@"About SmoothMove"
					  action:@selector(showAbout:)
			   keyEquivalent:@""];

	[self.menu addItem:[NSMenuItem separatorItem]];

	[self.menu addItemWithTitle:@"Quit"
					  action:@selector(quit:)
			   keyEquivalent:@"q"];

	self.statusItem.menu = self.menu;
}

// MARK: - About Window

- (void)showAbout:(id)sender {
	if (!self.aboutWindow) {
		// Create about window
		NSRect frame = NSMakeRect(0, 0, 400, 300);
		self.aboutWindow = [[NSWindow alloc] initWithContentRect:frame
													   styleMask:(NSWindowStyleMaskTitled |
																 NSWindowStyleMaskClosable)
														 backing:NSBackingStoreBuffered
														   defer:NO];
		[self.aboutWindow setTitle:@"About SmoothMove"];
		[self.aboutWindow center];

		NSView *contentView = [self.aboutWindow contentView];

		// App Icon/Title
		NSTextField *titleLabel = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 220, 360, 40)];
		[titleLabel setEditable:NO];
		[titleLabel setBordered:NO];
		[titleLabel setBackgroundColor:[NSColor clearColor]];
		[titleLabel setTextColor:[NSColor labelColor]];
		[titleLabel setFont:[NSFont boldSystemFontOfSize:24]];
		[titleLabel setAlignment:NSTextAlignmentCenter];
		[titleLabel setStringValue:@"🌊 SmoothMove"];
		[contentView addSubview:titleLabel];

		// Version
		NSTextField *versionLabel = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 190, 360, 20)];
		[versionLabel setEditable:NO];
		[versionLabel setBordered:NO];
		[versionLabel setBackgroundColor:[NSColor clearColor]];
		[versionLabel setTextColor:[NSColor secondaryLabelColor]];
		[versionLabel setFont:[NSFont systemFontOfSize:12]];
		[versionLabel setAlignment:NSTextAlignmentCenter];
		[versionLabel setStringValue:@"Version 1.0"];
		[contentView addSubview:versionLabel];

		// Description
		NSTextField *descLabel = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 100, 360, 80)];
		[descLabel setEditable:NO];
		[descLabel setBordered:NO];
		[descLabel setBackgroundColor:[NSColor clearColor]];
		[descLabel setTextColor:[NSColor labelColor]];
		[descLabel setFont:[NSFont systemFontOfSize:13]];
		[descLabel setAlignment:NSTextAlignmentCenter];
		[descLabel setStringValue:@"A macOS utility that detects window dragging\nand applies smooth window movement.\n\nUses CoreGraphics APIs for efficient\nand reliable window tracking."];
		[contentView addSubview:descLabel];

		// Copyright
		NSTextField *copyrightLabel = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 60, 360, 30)];
		[copyrightLabel setEditable:NO];
		[copyrightLabel setBordered:NO];
		[copyrightLabel setBackgroundColor:[NSColor clearColor]];
		[copyrightLabel setTextColor:[NSColor secondaryLabelColor]];
		[copyrightLabel setFont:[NSFont systemFontOfSize:11]];
		[copyrightLabel setAlignment:NSTextAlignmentCenter];
		[copyrightLabel setStringValue:@"© 2025 SmoothMove\nCreated by ranvel"];
		[contentView addSubview:copyrightLabel];

		// Close button
		NSButton *closeButton = [[NSButton alloc] initWithFrame:NSMakeRect(150, 20, 100, 30)];
		[closeButton setTitle:@"Close"];
		[closeButton setBezelStyle:NSBezelStyleRounded];
		[closeButton setTarget:self];
		[closeButton setAction:@selector(closeAbout:)];
		[contentView addSubview:closeButton];
	}

	[self.aboutWindow makeKeyAndOrderFront:nil];
	[NSApp activateIgnoringOtherApps:YES];
}

- (void)closeAbout:(id)sender {
	[self.aboutWindow close];
}

// MARK: - HUD Window Setup

#ifdef DEBUG
- (void)setupHUD {
	// Create HUD window
	NSRect frame = NSMakeRect(100, 100, 450, 350);
	self.hudWindow = [[HUDWindow alloc] initWithContentRect:frame];

	// Create status label (top section)
	self.statusLabel = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 250, 410, 80)];
	[self.statusLabel setEditable:NO];
	[self.statusLabel setBordered:NO];
	[self.statusLabel setBackgroundColor:[NSColor clearColor]];
	[self.statusLabel setTextColor:[NSColor greenColor]];
	[self.statusLabel setFont:[NSFont boldSystemFontOfSize:14]];
	[self.statusLabel setAlignment:NSTextAlignmentCenter];
	[self.statusLabel setStringValue:@"🖱️ Ready to detect dragging..."];

	// Create info label (main section)
	self.infoLabel = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 20, 410, 220)];
	[self.infoLabel setEditable:NO];
	[self.infoLabel setBordered:NO];
	[self.infoLabel setBackgroundColor:[NSColor clearColor]];
	[self.infoLabel setTextColor:[NSColor whiteColor]];
	[self.infoLabel setFont:[NSFont systemFontOfSize:11]];
	[self.infoLabel setAlignment:NSTextAlignmentLeft];

	[[self.hudWindow contentView] addSubview:self.statusLabel];
	[[self.hudWindow contentView] addSubview:self.infoLabel];
	[self.hudWindow makeKeyAndOrderFront:nil];
}

// MARK: CG Monitoring (HUD Updates)

- (void)startMonitoring {
	// Update timer for HUD display info
	self.updateTimer = [NSTimer scheduledTimerWithTimeInterval:0.5
														target:self
													  selector:@selector(updateCurrentElementInfo)
													  userInfo:nil
													   repeats:YES];
	#ifdef DEBUG
	NSLog(@"✅ HUD update timer started");
	#endif
}

- (void)updateCurrentElementInfo {
	[self updateInfoDisplay];
}

- (void)updateInfoDisplay {
	NSMutableString *info = [NSMutableString string];

	// Current mouse position
	CGPoint mouseLocation = CGEventGetLocation(CGEventCreate(NULL));
	[info appendFormat:@"📍 Mouse position: (%.0f, %.0f)\n\n", mouseLocation.x, mouseLocation.y];

	// Current drag state
	if (self.dragState.windowID != 0) {
		[info appendFormat:@"🪟 Tracking window ID: %d\n", self.dragState.windowID];
		[info appendFormat:@"   Start bounds: (%.0f, %.0f)\n",
			self.dragState.startWindowBounds.origin.x,
			self.dragState.startWindowBounds.origin.y];
		[info appendFormat:@"   Dragging: %@\n\n", self.dragState.isDragging ? @"YES ✅" : @"NO"];
	} else {
		[info appendString:@"🪟 No window tracked\n\n"];
	}

	// System info
	[info appendString:@"⚙️ Pure CG Implementation\n"];
	[info appendString:@"   - CGWindowListCopyWindowInfo\n"];
	[info appendString:@"   - Layer 0 filtering\n"];
	[info appendString:@"   - Window bounds tracking\n"];

	[self.infoLabel setStringValue:info];
}

- (void)showDebugWindow:(id)sender {
	[self.hudWindow makeKeyAndOrderFront:nil];
}
#endif

// MARK: - CGEventTap

- (void)startEventTap {
	// Create event mask for mouse and trackpad events we want to monitor
	CGEventMask eventMask = (1 << kCGEventLeftMouseDown) |
							(1 << kCGEventLeftMouseDragged) |
							(1 << kCGEventLeftMouseUp) |
							(1 << kCGEventMouseMoved);

	// Create the event tap
	self.eventTap = CGEventTapCreate(kCGSessionEventTap,
									  kCGHeadInsertEventTap,
									  kCGEventTapOptionDefault,
									  eventMask,
									  eventCallback,
									  (__bridge void *)self);

	if (!self.eventTap) {
		#ifdef DEBUG
		NSLog(@"Failed to create event tap");
		#endif
		NSAlert *alert = [[NSAlert alloc] init];
		alert.messageText = @"Failed to create event tap";
		alert.informativeText = @"The app may need to be restarted or accessibility permissions re-granted.";
		alert.alertStyle = NSAlertStyleWarning;
		[alert addButtonWithTitle:@"OK"];
		[alert runModal];
		return;
	}

	#ifdef DEBUG
	NSLog(@"✅ Event tap created successfully - dual detection active");
	#endif

	// Create a run loop source and add to the current run loop
	self.runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, self.eventTap, 0);
	CFRunLoopAddSource(CFRunLoopGetCurrent(), self.runLoopSource, kCFRunLoopCommonModes);

	// Enable the event tap
	CGEventTapEnable(self.eventTap, true);
}

- (void)stopEventTap {
	if (self.eventTap) {
		CGEventTapEnable(self.eventTap, false);
		CFRunLoopRemoveSource(CFRunLoopGetCurrent(), self.runLoopSource, kCFRunLoopCommonModes);
		CFRelease(self.runLoopSource);
		CFRelease(self.eventTap);
		self.eventTap = NULL;
		self.runLoopSource = NULL;
	}
}

// MARK: - Control & Cleanup

- (void)toggleEnabled:(id)sender {
	self.isEnabled = !self.isEnabled;

	NSMenuItem *statusItem = [self.menu itemWithTag:100];
	NSMenuItem *toggleItem = [self.menu itemWithTag:101];

	if (self.isEnabled) {
		statusItem.title = @"Status: Enabled";
		toggleItem.title = @"Disable";
		self.statusItem.button.title = @"🌊";
	} else {
		statusItem.title = @"Status: Disabled";
		toggleItem.title = @"Enable";
		self.statusItem.button.title = @"💤";

		// If we're disabling while dragging, clean up the drag state
		if (self.dragState.isDragging) {
			DragState newState = self.dragState;
			newState.isDragging = NO;
			self.dragState = newState;
		}
	}
}

- (void)quit:(id)sender {
	[self stopEventTap];
	[NSApp terminate:nil];
}

- (void)applicationWillTerminate:(NSNotification *)aNotification {
	[self stopEventTap];

	#ifdef DEBUG
	[self.updateTimer invalidate];
	#endif

	// Clean up drag state
	DragState currentState = {};
	self.dragState = currentState;
}

@end
