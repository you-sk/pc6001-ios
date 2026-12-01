#import "AudioOutput.h"
#include "PSG.hpp"
#include <atomic>
#include <memory>

@implementation AudioOutput {
    AVAudioEngine *engine;
    AVAudioPlayerNode *player;
    AVAudioFormat *format;
    std::shared_ptr<std::atomic<int>> queued;
    BOOL interrupted, reported;
    CFTimeInterval nextRetry;
}
- (instancetype)init {
    if ((self = [super init])) {
        engine = [AVAudioEngine new];
        player = [AVAudioPlayerNode new];
        format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:SoundChip::sampleRate channels:1];
        [engine attachNode:player];
        [engine connect:player to:engine.mainMixerNode format:format];
        queued = std::make_shared<std::atomic<int>>(0);
        NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
        [nc addObserver:self selector:@selector(interruption:) name:AVAudioSessionInterruptionNotification object:nil];
        [nc addObserver:self selector:@selector(reconfigure:) name:AVAudioEngineConfigurationChangeNotification object:engine];
        [nc addObserver:self selector:@selector(reconfigure:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    }
    return self;
}
- (void)resetOutput {
    [player stop];
    [engine stop];
    queued = std::make_shared<std::atomic<int>>(0);
    nextRetry = 0;
}
- (void)reconfigure:(NSNotification *)note {
    dispatch_async(dispatch_get_main_queue(), ^{ [self resetOutput]; });
}
- (void)interruption:(NSNotification *)note {
    BOOL began = [note.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue] == AVAudioSessionInterruptionTypeBegan;
    dispatch_async(dispatch_get_main_queue(), ^{
        self->interrupted = began;
        [self resetOutput];
    });
}
- (void)submit:(const float *)samples count:(NSUInteger)count {
    if (!count || interrupted || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    if (!engine.running) {
        if (CFAbsoluteTimeGetCurrent() < nextRetry) return;
        nextRetry = CFAbsoluteTimeGetCurrent() + 1;
        AVAudioSession *session = AVAudioSession.sharedInstance;
        NSError *error = nil;
        if (![session setCategory:AVAudioSessionCategoryAmbient error:&error] ||
            ![session setActive:YES error:&error] || ![engine startAndReturnError:&error]) {
            NSLog(@"P6 audio start failed: %@",error);
            return;
        }
    }
    auto pending = queued;
    if (pending->load() >= 5) return;
    AVAudioPCMBuffer *buf = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:(AVAudioFrameCount)count];
    if (!buf) return;
    buf.frameLength = (AVAudioFrameCount)count;
    memcpy(buf.floatChannelData[0], samples, count * sizeof(float));
    ++*pending;
    [player scheduleBuffer:buf completionCallbackType:AVAudioPlayerNodeCompletionDataRendered completionHandler:^(AVAudioPlayerNodeCompletionCallbackType type) {
        --*pending;
    }];
    if (!player.playing && pending->load() >= 2) [player play];
    if (!reported && player.lastRenderTime && [player playerTimeForNodeTime:player.lastRenderTime].sampleTime > 0) {
        reported = YES;
        NSLog(@"P6 PSG rendering on %@", AVAudioSession.sharedInstance.currentRoute.outputs.firstObject.portType);
    }
}
@end
