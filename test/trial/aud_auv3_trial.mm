// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

// The log of the trial units, and the principal class of their extension: it makes the
// unit a host asks for and is its view.

#include "aud_auv3_trial.h"

#include <TargetConditionals.h>

#import <CoreAudioKit/CoreAudioKit.h>
#import <os/log.h>

#include <cmath>

namespace {

// A log file longer than this begins anew with the next process.
constexpr unsigned long long kMaxLogBytes = 8'000'000;

constexpr NSUInteger kLastLines = 200;

// The lines are written one after the other, off the threads that have them.
dispatch_queue_t logQueue() {
  static dispatch_queue_t queue = dispatch_queue_create("trial.log", DISPATCH_QUEUE_SERIAL);
  return queue;
}

NSMutableArray<NSString*>* linesOf() {
  static NSMutableArray<NSString*>* lines = [NSMutableArray array];
  return lines;
}

// trial.log in the documents of the extension, at its end.
NSFileHandle* openLog() {
  NSFileManager* files = NSFileManager.defaultManager;
  NSString* folder =
      NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
  [files createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
  NSString* path = [folder stringByAppendingPathComponent:@"trial.log"];
  NSDictionary* attributes = [files attributesOfItemAtPath:path error:nil];
  if (attributes == nil || attributes.fileSize > kMaxLogBytes) {
    [files createFileAtPath:path contents:nil attributes:nil];
  }
  NSFileHandle* file = [NSFileHandle fileHandleForWritingAtPath:path];
  [file seekToEndReturningOffset:nil error:nil];
  return file;
}

}  // namespace

void line(NSString* text) {
  static os_log_t log = os_log_create("com.example.audAudioAuv3Trial", "trial");
  os_log(log, "%{public}@", text);
  NSDate* now = [NSDate date];
  dispatch_async(logQueue(), ^{
    static NSFileHandle* file = openLog();
    static NSDateFormatter* format = [] {
      NSDateFormatter* made = [[NSDateFormatter alloc] init];
      made.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
      made.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
      return made;
    }();
    NSString* full = [NSString stringWithFormat:@"%@ %@", [format stringFromDate:now], text];
    NSData* data = [[full stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
    [file writeData:data error:nil];
    [linesOf() addObject:[full substringFromIndex:11]];
    if (linesOf().count > kLastLines) [linesOf() removeObjectAtIndex:0];
  });
}

NSString* lastLines() {
  __block NSString* all = nil;
  dispatch_sync(logQueue(), ^{
    all = [linesOf() componentsJoinedByString:@"\n"];
  });
  return all;
}

AUParameter* switchParameter(NSString* identifier, NSString* name, AUParameterAddress address,
                             NSArray<NSString*>* values) {
  return [AUParameterTree createParameterWithIdentifier:identifier
                                                   name:name
                                                address:address
                                                    min:0
                                                    max:values.count - 1
                                                   unit:kAudioUnitParameterUnit_Indexed
                                               unitName:nil
                                                  flags:kAudioUnitParameterFlag_IsReadable |
                                                        kAudioUnitParameterFlag_IsWritable
                                           valueStrings:values
                                    dependentParameters:nil];
}

// #############################################################################
// What the view is made of on a Mac and on a device.
#if TARGET_OS_OSX
using Choice = NSSegmentedControl;
using Rows = NSStackView;
using Text = NSTextView;
#else
using Choice = UISegmentedControl;
using Rows = UIStackView;
using Text = UITextView;
#endif

namespace {

#if TARGET_OS_OSX
Choice* choiceOf(NSArray<NSString*>* values, id target, SEL action) {
  return [NSSegmentedControl segmentedControlWithLabels:values
                                           trackingMode:NSSegmentSwitchTrackingSelectOne
                                                 target:target
                                                 action:action];
}
NSInteger chosen(Choice* choice) { return choice.selectedSegment; }
void choose(Choice* choice, NSInteger index) { choice.selectedSegment = index; }
NSView* labelOf(NSString* text) { return [NSTextField labelWithString:text]; }
NSString* textOf(Text* text) { return text.string; }
void setText(Text* text, NSString* to) { text.string = to; }
#else
Choice* choiceOf(NSArray<NSString*>* values, id target, SEL action) {
  Choice* choice = [[UISegmentedControl alloc] initWithItems:values];
  [choice addTarget:target action:action forControlEvents:UIControlEventValueChanged];
  return choice;
}
NSInteger chosen(Choice* choice) { return choice.selectedSegmentIndex; }
void choose(Choice* choice, NSInteger index) { choice.selectedSegmentIndex = index; }
UIView* labelOf(NSString* text) {
  UILabel* label = [[UILabel alloc] init];
  label.text = text;
  return label;
}
NSString* textOf(Text* text) { return text.text; }
void setText(Text* text, NSString* to) { text.text = to; }
#endif

}  // namespace

// The principal class of the extension, under the name its Info.plist has.
@interface AudAuv3ViewController : AUViewController <AUAudioUnitFactory>
@end

@implementation AudAuv3ViewController {
  AUAudioUnit<AudAuv3TrialUnit>* _unit;
  Rows* _rows;
  Text* _text;
  // One for each switch of the unit, its address the tag; nil until the unit is there.
  NSMutableArray<Choice*>* _choices;
  NSTimer* _refresh;
}

- (AUAudioUnit*)createAudioUnitWithComponentDescription:(AudioComponentDescription)description
                                                  error:(NSError**)error {
  Class trial = description.componentType == kAudioUnitType_MusicEffect ? AudAuv3InputTrial.class
                                                                        : AudAuv3PortTrial.class;
  _unit = [[trial alloc] initWithComponentDescription:description options:0 error:error];
  return _unit;
}

- (void)dealloc {
  [_refresh invalidate];
}

#if TARGET_OS_OSX
- (void)loadView {
  self.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 620, 520)];
  _rows = [[NSStackView alloc] initWithFrame:self.view.bounds];
  _rows.orientation = NSUserInterfaceLayoutOrientationVertical;
  _rows.alignment = NSLayoutAttributeLeading;
  NSScrollView* scroll = [NSTextView scrollableTextView];
  _text = scroll.documentView;
  _text.font = [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular];
  [self layOut:scroll];
}
#else
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  _rows = [[UIStackView alloc] initWithFrame:self.view.bounds];
  _rows.axis = UILayoutConstraintAxisVertical;
  _text = [[UITextView alloc] init];
  _text.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
  [self layOut:_text];
}
#endif

// Puts the rows into the view, `text` as the last, and keeps them up to date.
- (void)layOut:(id)text {
  _text.editable = NO;
  _rows.spacing = 8;
  _rows.translatesAutoresizingMaskIntoConstraints = NO;
  [_rows addArrangedSubview:text];
  [self.view addSubview:_rows];
  [NSLayoutConstraint activateConstraints:@[
    [_rows.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:12],
    [_rows.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-12],
    [_rows.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:12],
    [_rows.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-12],
  ]];
  self.preferredContentSize = CGSizeMake(620, 520);
  __weak AudAuv3ViewController* weakSelf = self;
  _refresh = [NSTimer scheduledTimerWithTimeInterval:0.5
                                             repeats:YES
                                               block:^(NSTimer*) {
                                                 [weakSelf refresh];
                                               }];
}

// A row for each switch of the unit.
- (void)makeChoices {
  _choices = [NSMutableArray array];
  for (AUParameter* parameter in _unit.parameterTree.allParameters) {
    if (parameter.valueStrings == nil) continue;
    Choice* choice = choiceOf(parameter.valueStrings, self, @selector(choose:));
    choice.tag = static_cast<NSInteger>(parameter.address);
    [_choices addObject:choice];
    Rows* row = [[Rows alloc] init];
    row.spacing = 8;
    [row addArrangedSubview:labelOf(parameter.displayName)];
    [row addArrangedSubview:choice];
    [_rows insertArrangedSubview:row atIndex:_choices.count - 1];
  }
}

- (void)choose:(Choice*)choice {
  AUParameter* parameter = [_unit.parameterTree parameterWithAddress:choice.tag];
  line([NSString stringWithFormat:@"%@ is switched to %@ in the view", parameter.displayName,
                                  parameter.valueStrings[chosen(choice)]]);
  parameter.value = chosen(choice);
}

- (void)refresh {
  // The view may be there before its unit.
  if (_unit == nil) return;
  if (_choices == nil) [self makeChoices];
  for (Choice* choice in _choices) {
    const NSInteger value =
        std::lround([_unit.parameterTree parameterWithAddress:choice.tag].value);
    if (chosen(choice) != value) choose(choice, value);
  }
  NSString* all = [NSString stringWithFormat:@"%@%@", [_unit report], lastLines()];
  if ([all isEqualToString:textOf(_text)]) return;
  setText(_text, all);
}

@end
