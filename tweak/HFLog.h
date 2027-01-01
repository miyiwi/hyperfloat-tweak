#import <Foundation/Foundation.h>

/// Writes to NSLog and, when enabled, to a small on-screen log panel that can
/// be captured with a normal screenshot (useful without a Mac / syslog).
void HFLog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);

/// NSLog only; never shown on the overlay. Use for verbose dumps.
void HFLogV(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);

/// Queue a log line to be shown on the overlay (must be called with a ready string).
void HFLogOverlay(NSString *line);

/// Create/show the pass-through overlay window. Main thread only.
void HFLogOverlaySetup(void);
