#import <AVFAudio/AVFAudio.h>
#import <UIKit/UIKit.h>

@interface AudioOutput : NSObject
- (void)submit:(const float *)samples count:(NSUInteger)count;
@end
