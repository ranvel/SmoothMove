//
//  AppDelegate.h
//  SmoothMove - Pure CG Implementation
//
//  Uses CGEventTap + CGWindowListCopyWindowInfo for window drag detection
//  Created by ranvel on 2025-10-30.
//

#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>

// Drag state tracking structure
typedef struct {
	CGPoint startMousePosition;      // Initial mouse position
	CGRect startWindowBounds;        // Initial window bounds (x, y, width, height)
	uint32_t windowID;               // CG Window ID
	BOOL isDragging;                 // Actual drag confirmed
	BOOL isResizing;                 // Resize operation detected
	NSTimeInterval dragStartTime;    // Timestamp
} DragState;

// HUD Window for visual feedback
#ifdef DEBUG
@interface HUDWindow : NSPanel
@end
#endif

@interface AppDelegate : NSObject <NSApplicationDelegate>

// ===== Menu Bar =====
@property (strong, nonatomic) NSStatusItem *statusItem;
@property (strong, nonatomic) NSMenu *menu;

// ===== About Window =====
@property (strong, nonatomic) NSWindow *aboutWindow;

// ===== HUD Window =====
#ifdef DEBUG
@property (strong) HUDWindow *hudWindow;
@property (strong) NSTextField *infoLabel;
@property (strong) NSTextField *statusLabel;
@property (assign) NSTimer *updateTimer;
#endif

// ===== Drag State =====
@property (assign) BOOL isEnabled;
@property (assign) DragState dragState;

// ===== CGEventTap =====
@property (assign) CFMachPortRef eventTap;
@property (assign) CFRunLoopSourceRef runLoopSource;

// ===== Methods =====
- (void)toggleEnabled:(id)sender;
- (void)quit:(id)sender;
- (void)startEventTap;
- (void)stopEventTap;

@end
