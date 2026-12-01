#if !__has_feature(objc_arc)
#error P6Boot requires Objective-C automatic reference counting
#endif
#import <UIKit/UIKit.h>
#import "AudioOutput.h"
#import <GameController/GameController.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include "Video.hpp"
#include "Tape.hpp"
#include "MonitorBoot.hpp"
#include <algorithm>

@interface Display : UIView
@property(nonatomic, assign) Machine *machine;
@end
@implementation Display
- (NSString *)accessibilityValue {
    bool wide = self.machine->wide();
    if (wide && !(self.machine->crt & 4)) return @"PC-6001mkII グラフィック画面";
    int columns = wide ? 40 : 32;
    const BYTE *text = wide ? self.machine->memory.data()+self.machine->page62()+1024 : self.machine->screen();
    NSMutableArray *lines = [NSMutableArray array];
    for (int row = 0; row < (wide ? 20 : 16); ++row) {
        const BYTE *start = text + columns * row;
        [lines addObject:[[NSString alloc] initWithBytes:start length:columns encoding:NSISOLatin1StringEncoding]];
    }
    return [NSString stringWithFormat:@"%d,%d\n%@", self.machine->memory[0xfda9], self.machine->memory[0xfda8], [lines componentsJoinedByString:@"\n"]];
}
- (void)drawRect:(CGRect)rect {
    static const uint32_t colors[] = {0x102010ff,0x74da62ff,0xffff52ff,0x475cf0ff,0xee4444ff,
                                      0xf8f2e4ff,0x54e3dcff,0xdc54c8ff,0xff983fff,
        0x141414ff,0xffac00ff,0x00ffacff,0xacff00ff,0xac00ffff,0xff00acff,0x00acffff,0xacacacff,
        0x141414ff,0xff0000ff,0x00ff00ff,0xffff00ff,0x0000ffff,0xff00ffff,0x00ffffff,0xffffffff};
    bool wide = self.machine->wide();
    unsigned w = wide ? 320 : 256, h = wide ? 200 : 192;
    NSMutableData *pixels = [NSMutableData dataWithLength:w*h*4];
    uint32_t *out = (uint32_t *)pixels.mutableBytes;
    for (unsigned y=0; y<h; ++y)
        for (unsigned x=0; x<w; ++x)
            *out++ = CFSwapInt32HostToBig(colors[wide ? mkIIPixel(*self.machine,x,y) : videoPixel(*self.machine,x,y)]);
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels);
    CGImageRef image = CGImageCreate(w,h,8,32,w*4,rgb,kCGImageAlphaNoneSkipLast,
                                     provider,NULL,false,kCGRenderingIntentDefault);
    CGContextSetInterpolationQuality(UIGraphicsGetCurrentContext(), kCGInterpolationNone);
    [[UIImage imageWithCGImage:image] drawInRect:self.bounds];
    CGImageRelease(image);
    CGDataProviderRelease(provider);
    CGColorSpaceRelease(rgb);
}
@end

@interface DirectionPad : UIControl
@property(nonatomic, readonly) BYTE directions;
@end
@implementation DirectionPad {
    NSArray<UILabel *> *arrows;
    BYTE _directions;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        NSMutableArray *labels = [NSMutableArray array];
        for (NSString *symbol in @[@"▲", @"▼", @"◀", @"▶"]) {
            UILabel *label = [UILabel new];
            label.text = symbol;
            label.textAlignment = NSTextAlignmentCenter;
            label.layer.cornerRadius = 10;
            label.clipsToBounds = YES;
            [self addSubview:label];
            [labels addObject:label];
        }
        arrows = [labels copy];
        self.isAccessibilityElement = YES;
        self.accessibilityLabel = @"十字キー";
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width / 3;
    const CGPoint cells[] = {{1,0},{1,2},{0,1},{2,1}};
    for (NSUInteger i=0; i<4; i++) {
        arrows[i].frame = CGRectInset(CGRectMake(cells[i].x*w,cells[i].y*w,w,w),1,1);
        arrows[i].backgroundColor = (_directions & (1<<i)) ? UIColor.systemBlueColor : UIColor.secondarySystemFillColor;
    }
}
- (void)track:(UITouch *)touch {
    CGPoint p = [touch locationInView:self];
    CGFloat x = p.x - CGRectGetMidX(self.bounds), y = p.y - CGRectGetMidY(self.bounds);
    BYTE previous = _directions;
    _directions = 0;
    if (CGRectContainsPoint(self.bounds,p) && hypot(x,y) > self.bounds.size.width*0.09) {
        if (fabs(y) > fabs(x)*0.4142) _directions |= y<0 ? 1 : 2;
        if (fabs(x) > fabs(y)*0.4142) _directions |= x<0 ? 4 : 8;
    }
    if (_directions != previous) [self sendActionsForControlEvents:UIControlEventValueChanged];
    [self setNeedsLayout];
}
- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    [self.window endEditing:YES];
    [self track:touch]; return YES;
}
- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event { [self track:touch]; return YES; }
- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event { _directions=0; [self setNeedsLayout]; }
- (void)cancelTrackingWithEvent:(UIEvent *)event { _directions=0; [self setNeedsLayout]; }
@end

@interface Console : UIViewController <UITextFieldDelegate, UIDocumentPickerDelegate>
@end
@implementation Console {
    Machine machine;
    MonitorBoot monitor;
    AudioOutput *sound;
    Display *display;
    UITextField *input;
    CADisplayLink *clock;
    CFTimeInterval lastTick;
    double fractionalCycles;
    BOOL verified;
    BOOL manualPages;
    UILabel *tapeLabel;
    UISegmentedControl *mode;
    DirectionPad *directions;
    UIButton *actionA, *actionB;
    BYTE touchMask;
    BOOL stopHeld;
    BYTE previousKeys;
    BYTE pendingDirections;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    sound = [AudioOutput new];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    [self resetOriginal];
    display = [Display new];
    display.machine = &machine;
    display.isAccessibilityElement = YES;
    display.accessibilityLabel = @"P6画面";
    input = [UITextField new];
    input.placeholder = @"BASIC コマンド";
    input.borderStyle = UITextBorderStyleRoundedRect;
    input.autocorrectionType = UITextAutocorrectionTypeNo;
    input.keyboardType = UIKeyboardTypeASCIICapable;
    input.delegate = self;
    UIButton *enter = [UIButton buttonWithType:UIButtonTypeSystem];
    [enter setTitle:@"RETURN" forState:UIControlStateNormal];
    [enter addTarget:self action:@selector(sendLine) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[input, enter]];
    row.spacing = 12;
    UIButton *choose = [UIButton buttonWithType:UIButtonTypeSystem];
    [choose setTitle:@"カセットを選ぶ" forState:UIControlStateNormal];
    [choose addTarget:self action:@selector(chooseTape) forControlEvents:UIControlEventTouchUpInside];
    tapeLabel = [UILabel new];
    tapeLabel.text = @"未装着";
    tapeLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
    UIButton *restart = [UIButton buttonWithType:UIButtonTypeSystem];
    [restart setTitle:@"リセット" forState:UIControlStateNormal];
    [restart addTarget:self action:@selector(confirmReset) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *cassette = [[UIStackView alloc] initWithArrangedSubviews:@[choose,tapeLabel,restart]];
    cassette.spacing = 12;
    mode = [[UISegmentedControl alloc] initWithItems:@[@"キー操作", @"ジョイスティック"]];
    mode.selectedSegmentIndex = 0;
    directions = [DirectionPad new];
    [directions addTarget:self action:@selector(directionChanged) forControlEvents:UIControlEventValueChanged];
    UIView *pad = [UIView new];
    [pad addSubview:directions];
    directions.translatesAutoresizingMaskIntoConstraints = NO;
    actionA = [self actionButton:16];
    actionB = [self actionButton:32];
    [pad addSubview:actionA];
    [pad addSubview:actionB];
    [mode addTarget:self action:@selector(labelButtons) forControlEvents:UIControlEventValueChanged];
    [self labelButtons];
    [NSLayoutConstraint activateConstraints:@[
        [directions.leadingAnchor constraintEqualToAnchor:pad.leadingAnchor],
        [directions.centerYAnchor constraintEqualToAnchor:pad.centerYAnchor],
        [directions.widthAnchor constraintEqualToConstant:144],
        [directions.heightAnchor constraintEqualToAnchor:directions.widthAnchor],
        [actionA.trailingAnchor constraintEqualToAnchor:pad.trailingAnchor],
        [actionA.centerYAnchor constraintEqualToAnchor:pad.centerYAnchor constant:-18],
        [actionB.trailingAnchor constraintEqualToAnchor:actionA.leadingAnchor constant:-6],
        [actionB.centerYAnchor constraintEqualToAnchor:pad.centerYAnchor constant:18]
    ]];
    UIButton *stop = [UIButton buttonWithType:UIButtonTypeSystem];
    [stop setTitle:@"STOP" forState:UIControlStateNormal];
    [stop addTarget:self action:@selector(stopDown) forControlEvents:UIControlEventTouchDown];
    [stop addTarget:self action:@selector(stopUp) forControlEvents:UIControlEventTouchUpInside|UIControlEventTouchUpOutside|UIControlEventTouchCancel];
    UIButton *special = [UIButton buttonWithType:UIButtonTypeSystem];
    [special setTitle:@"P6キー ▾" forState:UIControlStateNormal];
    NSMutableArray<UIMenuElement *> *items = [NSMutableArray array];
    NSArray *names = @[@"PAGE",@"HOME",@"INS",@"DEL",@"ESC",@"TAB",@"F1",@"F2",@"F3",@"F4",@"F5"];
    const BYTE values[] = {0xfe,0x0c,0x12,0x7f,0x1b,0x09,0xf0,0xf1,0xf2,0xf3,0xf4};
    __weak Console *weakSelf = self;
    for (NSUInteger i=0; i<names.count; ++i) {
        BYTE code = values[i], vector = i >= 6 ? 0x14 : 2;
        [items addObject:[UIAction actionWithTitle:names[i] image:nil identifier:nil handler:^(UIAction *action) {
            Console *controller = weakSelf;
            if (controller) controller->machine.keys.emplace_back(code, vector);
        }]];
    }
    special.menu = [UIMenu menuWithChildren:items];
    special.showsMenuAsPrimaryAction = YES;
    UIStackView *p6Keys = [[UIStackView alloc] initWithArrangedSubviews:@[stop,special]];
    p6Keys.distribution = UIStackViewDistributionFillEqually;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[display,row,cassette,mode,p6Keys]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 16;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
        [stack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [stack.topAnchor constraintEqualToAnchor:safe.topAnchor constant:12],
        [display.heightAnchor constraintEqualToAnchor:display.widthAnchor multiplier:0.75]
    ]];
    [self.view addSubview:pad];
    pad.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [pad.leadingAnchor constraintEqualToAnchor:stack.leadingAnchor],
        [pad.trailingAnchor constraintEqualToAnchor:stack.trailingAnchor],
        [pad.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-12],
        [pad.heightAnchor constraintEqualToConstant:144]
    ]];
    clock = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
    clock.preferredFramesPerSecond = 60;
    [clock addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
- (UIButton *)actionButton:(NSInteger)tag {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.tag = tag;
    button.configuration = UIButtonConfiguration.filledButtonConfiguration;
    button.layer.cornerRadius = 31;
    button.clipsToBounds = YES;
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button.widthAnchor constraintEqualToConstant:62].active = YES;
    [button.heightAnchor constraintEqualToConstant:62].active = YES;
    [button addTarget:self action:@selector(down:) forControlEvents:UIControlEventTouchDown|UIControlEventTouchDragEnter];
    [button addTarget:self action:@selector(up:) forControlEvents:UIControlEventTouchUpInside|UIControlEventTouchUpOutside|UIControlEventTouchCancel|UIControlEventTouchDragExit];
    return button;
}
- (void)labelButtons {
    BOOL keys = mode.selectedSegmentIndex == 0;
    for (UIButton *button in @[actionA,actionB]) {
        UIButtonConfiguration *config = button.configuration;
        BOOL first = button == actionA;
        config.title = first ? @"A" : @"B";
        config.subtitle = keys ? (first ? @"SPACE" : @"SHIFT") : nil;
        config.titleAlignment = UIButtonConfigurationTitleAlignmentCenter;
        config.contentInsets = NSDirectionalEdgeInsetsZero;
        button.configuration = config;
    }
}
- (void)resetOriginal {
    machine = Machine();
    for (NSString *name in @[@"BASICROM", @"CGROM60"]) {
        NSData *data = [NSData dataWithContentsOfURL:[NSBundle.mainBundle URLForResource:name withExtension:@"60"]];
        BOOL basic = [name isEqual:@"BASICROM"];
        if (data.length != (basic ? 16384 : 4096)) [NSException raise:@"ROM" format:@"Invalid %@",name];
        [data getBytes:basic ? machine.memory.data() : machine.font.data() length:data.length];
    }
    machine.Reset();
}
- (void)confirmReset {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"PC-6001をリセットしますか？" message:@"入力したプログラムを消去し、ページ数を選び直します。" preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"キャンセル" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"リセット" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [self resetOriginal];
        touchMask = previousKeys = pendingDirections = 0;
        verified = NO;
        manualPages = YES;
        tapeLabel.text = @"未装着";
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)chooseTape {
    [self.view endEditing:YES];
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:@[UTTypeData] asCopy:YES];
    picker.directoryURL = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    NSString *ext = url.pathExtension.lowercaseString;
    NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:nullptr];
    std::vector<BYTE> tape;
    if (!([ext isEqual:@"cas"] || [ext isEqual:@"p6"] || [ext isEqual:@"p6t"]) ||
        !decodeTape((const BYTE *)data.bytes,data.length,[ext isEqual:@"p6t"],tape)) {
        UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"カセットを開けません" message:@"CAS、P6 または P6T v2 を選んでください。" preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    machine.mount(std::move(tape));
    tapeLabel.text = url.lastPathComponent;
}
- (void)down:(UIButton *)b { [input resignFirstResponder]; touchMask |= b.tag; }
- (void)up:(UIButton *)b { touchMask &= ~b.tag; }
- (void)stopDown { stopHeld = YES; [input resignFirstResponder]; machine.keys.emplace_front(0xfa,0x14); }
- (void)stopUp { stopHeld = NO; }
- (void)directionChanged { pendingDirections = directions.directions; }
- (void)updateControls {
    // Some games select the cursor or joystick reader independently of the on-screen layout.
    BYTE movement = directions.directions ?: pendingDirections;
    pendingDirections = 0;
    BYTE k = movement | (mode.selectedSegmentIndex == 0 ? touchMask : 0);
    BYTE j = movement | (mode.selectedSegmentIndex == 1 ? touchMask : 0);
    GCKeyboardInput *keyboard = GCKeyboard.coalescedKeyboard.keyboardInput;
    if (!input.isFirstResponder) {
        const GCKeyCode codes[] = {GCKeyCodeUpArrow,GCKeyCodeDownArrow,GCKeyCodeLeftArrow,GCKeyCodeRightArrow,GCKeyCodeSpacebar,GCKeyCodeLeftShift};
        for (int i=0;i<6;++i) if ([keyboard buttonForKeyCode:codes[i]].pressed) k |= 1<<i;
    }
    GCExtendedGamepad *g = GCController.controllers.firstObject.extendedGamepad;
    if (g.dpad.up.pressed || g.leftThumbstick.up.pressed) j |= 1;
    if (g.dpad.down.pressed || g.leftThumbstick.down.pressed) j |= 2;
    if (g.dpad.left.pressed || g.leftThumbstick.left.pressed) j |= 4;
    if (g.dpad.right.pressed || g.leftThumbstick.right.pressed) j |= 8;
    if (g.buttonA.pressed) j |= 16;
    if (g.buttonB.pressed) j |= 32;
    machine.joyState = j;
    machine.keyState = (stopHeld ? 2 : 0) | ((k&3)<<2) | ((k&4)<<3) | ((k&8)<<1) | ((k&16)<<3) | ((k&32)>>5);
    const BYTE ascii[] = {0x1e,0x1f,0x1d,0x1c,0x20};
    for (int i=0;i<5;++i) if ((k & ~previousKeys) & (1<<i)) machine.keys.push_back(ascii[i]);
    previousKeys=k;
}
- (void)sendLine {
    NSData *line = [input.text dataUsingEncoding:NSASCIIStringEncoding];
    if (!line) return;
    const unsigned char *bytes = (const unsigned char *)line.bytes;
    for (NSUInteger i=0; i<line.length; ++i) machine.keys.push_back(bytes[i]);
    machine.keys.push_back(13);
    input.text = @"";
    [input resignFirstResponder];
}
- (BOOL)textFieldShouldReturn:(UITextField *)field { [self sendLine]; return NO; }
- (void)tick {
    [self updateControls];
    monitor.tick(machine);
    CFTimeInterval now = clock.targetTimestamp;
    double seconds = lastTick ? now-lastTick : 1.0/60;
    lastTick = now;
    if (seconds <= 0 || seconds > 0.1) seconds = 1.0/60;
    double cycles = seconds * Machine::masterClock + fractionalCycles;
    int whole = (int)cycles;
    fractionalCycles = cycles - whole;
    machine.frame(whole);
    [sound submit:machine.audio.data() count:machine.audio.size()];
    const BYTE *screen = machine.screen();
    // Accept the ROM's default page count once the boot question is visible.
    if (!manualPages && !verified && !memcmp(screen, "How Many Pages?", 15)) {
        machine.keys.push_back(13);
        verified = YES;
    }
    [display setNeedsDisplay];
    if (verified && std::search(screen, screen+512, "Ok", "Ok"+2) != screen+512) {
        static BOOL reported = NO;
        if (!reported) {
            reported = YES;
            NSData *snapshot = [NSData dataWithBytes:screen length:512];
            NSURL *dir = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
            [snapshot writeToURL:[dir URLByAppendingPathComponent:@"boot-screen.bin"] atomically:YES];
        }
    }
}
@end

@interface SceneDelegate : UIResponder <UIWindowSceneDelegate>
@property(nonatomic,strong) UIWindow *window;
@end
@implementation SceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = [Console new];
    [self.window makeKeyAndVisible];
}
@end

@interface App : UIResponder <UIApplicationDelegate>
@end
@implementation App
@end
int main(int argc, char **argv) { @autoreleasepool { return UIApplicationMain(argc,argv,nil,NSStringFromClass(App.class)); } }
