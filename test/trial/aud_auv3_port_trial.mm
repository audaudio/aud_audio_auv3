// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

// An Audio Unit that asks a host questions: an instrument with 64 MIDI outputs
// behind "MIDI Out" and two virtual MIDI cables in, which writes down what the
// host does with them. It is no part of the shell and shares no code with it.
// scripts/build-plugin.js --trial builds it, scripts/host.js --trial puts it into
// the example app, registers it and looks at it.
//
// It is silent. Its switches are parameters, which a host shows in its generic
// view and keeps in its project:
// - Names: other names for all outputs, told through key-value observing
// - Notes: a note per beat at every output, its pitch 35 + the cable
// - Controllers: a CC 1 and a pitch bend per beat at every output
// - Tail: none, or a day
// "Heard Cable" shows the cable of the last event that arrived, from 1.
//
// The log, one line per question of the host and per event:
//   log stream --info --predicate 'subsystem == "com.example.audAudioAuv3PortTrial"'

#include <TargetConditionals.h>

#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreAudioKit/CoreAudioKit.h>
#import <CoreMIDI/CoreMIDI.h>
#import <os/log.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <memory>

namespace {

// The outputs behind "MIDI Out".
constexpr int kOutputs = 64;

constexpr double kDay = 24 * 60 * 60;

enum : AUParameterAddress {
  kNames = 1,
  kNotes = 2,
  kControllers = 3,
  kTail = 4,
  kHeardCable = 5,
};

os_log_t logOf() {
  static os_log_t log = os_log_create("com.example.audAudioAuv3PortTrial", "trial");
  return log;
}

void line(NSString* text) { os_log_info(logOf(), "%{public}@", text); }

// An event on its way from the render thread to the log.
struct Arrived {
  int cable = 0;
  int status = 0;
  int data1 = 0;
  int data2 = 0;
  bool isList = false;
};

// A ring of one writer and one reader; what finds no room is counted.
class Events {
 public:
  void push(const Arrived& event) {
    const uint32_t tail = tail_.load(std::memory_order_relaxed);
    if (tail - head_.load(std::memory_order_acquire) >= slots_.size()) {
      lost_.fetch_add(1, std::memory_order_relaxed);
      return;
    }
    slots_[tail % slots_.size()] = event;
    tail_.store(tail + 1, std::memory_order_release);
  }

  bool pop(Arrived* event) {
    const uint32_t head = head_.load(std::memory_order_relaxed);
    if (head == tail_.load(std::memory_order_acquire)) return false;
    *event = slots_[head % slots_.size()];
    head_.store(head + 1, std::memory_order_release);
    return true;
  }

  uint32_t takeLost() { return lost_.exchange(0, std::memory_order_relaxed); }

 private:
  std::array<Arrived, 512> slots_{};
  std::atomic<uint32_t> head_{0};
  std::atomic<uint32_t> tail_{0};
  std::atomic<uint32_t> lost_{0};
};

// What the render block works on; the unit owns it.
struct State {
  std::atomic<bool> notes{false};
  std::atomic<bool> controllers{false};
  std::atomic<int> heardCable{0};
  std::atomic<uint32_t> blocks{0};
  std::atomic<uint32_t> sent{0};
  Events events;
  AUMIDIOutputEventBlock output = nil;
  AUMIDIEventListBlock outputList = nil;
  AUHostMusicalContextBlock musicalContext = nil;
  double sampleRate = 48000;
  double untilHalf = 0;
  bool isBeat = true;
  bool sounds = false;
  int beat = 0;

  void send(AUEventSampleTime time, int cable, uint8_t status, uint8_t data1,
            uint8_t data2) {
    const uint8_t bytes[3] = {status, data1, data2};
    if (output != nil) {
      output(time, static_cast<uint8_t>(cable), 3, bytes);
    } else if (outputList != nil) {
      MIDIEventList list{};
      list.protocol = kMIDIProtocol_1_0;
      list.numPackets = 1;
      list.packet[0].wordCount = 1;
      list.packet[0].words[0] = (0x2u << 28) | (uint32_t{status} << 16) |
                                (uint32_t{data1} << 8) | data2;
      outputList(time, static_cast<uint8_t>(cable), &list);
    } else {
      return;
    }
    sent.fetch_add(1, std::memory_order_relaxed);
  }

  static uint8_t pitchOf(int cable) { return static_cast<uint8_t>(35 + cable); }

  // The beats of a block; they run on while the host is stopped.
  void play(double blockTime, AUAudioFrameCount frames) {
    double tempo = 120;
    if (musicalContext != nil) {
      double told = 0;
      if (musicalContext(&told, nullptr, nullptr, nullptr, nullptr, nullptr) && told > 1) {
        tempo = told;
      }
    }
    while (untilHalf < frames) {
      const auto time = static_cast<AUEventSampleTime>(blockTime + untilHalf);
      if (isBeat) {
        ++beat;
        sounds = notes.load(std::memory_order_relaxed);
        for (int cable = 0; cable <= kOutputs; ++cable) {
          if (controllers.load(std::memory_order_relaxed)) {
            // Each output has a value of its own, which moves with the beats.
            const auto value = static_cast<uint8_t>((cable + beat) % 128);
            send(time, cable, 0xB0, 1, value);
            send(time, cable, 0xE0, 0, value);
          }
          if (sounds) send(time, cable, 0x90, pitchOf(cable), 100);
        }
      } else if (sounds) {
        for (int cable = 0; cable <= kOutputs; ++cable) {
          send(time, cable, 0x80, pitchOf(cable), 0);
        }
        sounds = false;
      }
      isBeat = !isBeat;
      untilHalf += std::max(1.0, sampleRate * 30 / tempo);
    }
    untilHalf -= frames;
  }

  void arrived(const Arrived& event) {
    heardCable.store(event.cable + 1, std::memory_order_relaxed);
    events.push(event);
  }
};

}  // namespace

// #############################################################################
@interface AudAuv3PortTrial : AUAudioUnit
@end

@implementation AudAuv3PortTrial {
  std::unique_ptr<State> _state;
  AUAudioUnitBus* _outputBus;
  AUAudioUnitBusArray* _outputBusArray;
  AUAudioUnitBusArray* _inputBusArray;
  AUParameterTree* _tree;
  NSInteger _names;
  BOOL _hasTail;
  dispatch_source_t _timer;
}

- (instancetype)initWithComponentDescription:(AudioComponentDescription)description
                                     options:(AudioComponentInstantiationOptions)options
                                       error:(NSError**)outError {
  self = [super initWithComponentDescription:description options:options error:outError];
  if (self == nil) return nil;
  _state = std::make_unique<State>();
  _hasTail = YES;
  AVAudioFormat* format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000
                                                                         channels:2];
  _outputBus = [[AUAudioUnitBus alloc] initWithFormat:format error:outError];
  if (_outputBus == nil) return nil;
  _outputBus.maximumChannelCount = 2;
  _outputBusArray = [[AUAudioUnitBusArray alloc] initWithAudioUnit:self
                                                           busType:AUAudioUnitBusTypeOutput
                                                            busses:@[ _outputBus ]];
  _inputBusArray = [[AUAudioUnitBusArray alloc] initWithAudioUnit:self
                                                          busType:AUAudioUnitBusTypeInput
                                                           busses:@[]];
  [self makeParameters];
  [self startTimer];
  line(@"is created");
  return self;
}

- (void)dealloc {
  if (_timer != nil) dispatch_source_cancel(_timer);
}

- (void)makeParameters {
  const AudioUnitParameterOptions flags =
      kAudioUnitParameterFlag_IsReadable | kAudioUnitParameterFlag_IsWritable;
  AUParameter* (^list)(NSString*, NSString*, AUParameterAddress, NSArray<NSString*>*) =
      ^(NSString* identifier, NSString* name, AUParameterAddress address,
        NSArray<NSString*>* values) {
        return [AUParameterTree createParameterWithIdentifier:identifier
                                                         name:name
                                                      address:address
                                                          min:0
                                                          max:values.count - 1
                                                         unit:kAudioUnitParameterUnit_Indexed
                                                     unitName:nil
                                                        flags:flags
                                                 valueStrings:values
                                          dependentParameters:nil];
      };
  AUParameter* tail = list(@"tail", @"Tail", kTail, @[ @"None", @"A day" ]);
  tail.value = 1;
  AUParameter* heard =
      [AUParameterTree createParameterWithIdentifier:@"heard"
                                                name:@"Heard Cable"
                                             address:kHeardCable
                                                 min:0
                                                 max:256
                                                unit:kAudioUnitParameterUnit_Generic
                                            unitName:nil
                                               flags:kAudioUnitParameterFlag_IsReadable |
                                                     kAudioUnitParameterFlag_MeterReadOnly
                                        valueStrings:nil
                                 dependentParameters:nil];
  _tree = [AUParameterTree createTreeWithChildren:@[
    list(@"names", @"Names", kNames, @[ @"Port", @"Node", @"Voice" ]),
    list(@"notes", @"Notes", kNotes, @[ @"Off", @"On" ]),
    list(@"controllers", @"Controllers", kControllers, @[ @"Off", @"On" ]), tail, heard
  ]];
  __weak AudAuv3PortTrial* weakSelf = self;
  State* state = _state.get();
  _tree.implementorValueObserver = ^(AUParameter* parameter, AUValue value) {
    [weakSelf parameter:parameter.address gets:value];
  };
  _tree.implementorValueProvider = ^AUValue(AUParameter* parameter) {
    AudAuv3PortTrial* unit = weakSelf;
    if (unit == nil) return 0;
    switch (parameter.address) {
      case kNames:
        return unit->_names;
      case kNotes:
        return state->notes.load() ? 1 : 0;
      case kControllers:
        return state->controllers.load() ? 1 : 0;
      case kTail:
        return unit->_hasTail ? 1 : 0;
      default:
        return state->heardCable.load();
    }
  };
}

// Takes a switch over; also from a project the host restores.
- (void)parameter:(AUParameterAddress)address gets:(AUValue)value {
  const bool isOn = value >= 0.5;
  if (address == kNotes) _state->notes.store(isOn);
  if (address == kControllers) _state->controllers.store(isOn);
  if (address == kTail && isOn != _hasTail) {
    [self willChangeValueForKey:@"tailTime"];
    _hasTail = isOn;
    [self didChangeValueForKey:@"tailTime"];
    line([NSString stringWithFormat:@"tells a tail of %@", isOn ? @"a day" : @"nothing"]);
  }
  const NSInteger names = std::lround(value);
  if (address == kNames && names != _names) {
    [self willChangeValueForKey:@"MIDIOutputNames"];
    _names = names;
    [self didChangeValueForKey:@"MIDIOutputNames"];
    line([NSString stringWithFormat:@"tells new names, the first is %@", [self nameOf:1]]);
  }
}

- (NSString*)nameOf:(int)output {
  NSArray<NSString*>* sets = @[ @"Port", @"Node", @"Voice" ];
  return [NSString stringWithFormat:@"%@ %d", sets[std::clamp<NSInteger>(_names, 0, 2)], output];
}

// .............................................................................
// What a host asks

- (NSArray<NSString*>*)MIDIOutputNames {
  NSMutableArray<NSString*>* names = [NSMutableArray arrayWithObject:@"MIDI Out"];
  for (int output = 1; output <= kOutputs; ++output) [names addObject:[self nameOf:output]];
  line([NSString stringWithFormat:@"is asked for the names of its MIDI outputs: %lu, the second is %@",
                                  static_cast<unsigned long>(names.count), names[1]]);
  return names;
}

- (NSInteger)virtualMIDICableCount {
  line(@"is asked for its virtual MIDI cables: 2");
  return 2;
}

- (NSTimeInterval)tailTime {
  line([NSString stringWithFormat:@"is asked for its tail: %@", _hasTail ? @"a day" : @"none"]);
  return _hasTail ? kDay : 0;
}

- (AUAudioUnitBusArray*)outputBusses {
  return _outputBusArray;
}

- (AUAudioUnitBusArray*)inputBusses {
  return _inputBusArray;
}

- (AUParameterTree*)parameterTree {
  return _tree;
}

- (NSArray<NSNumber*>*)channelCapabilities {
  return @[ @0, @2 ];
}

- (void)setFullState:(NSDictionary<NSString*, id>*)fullState {
  line(@"gets a state");
  [super setFullState:fullState];
}

- (BOOL)allocateRenderResourcesAndReturnError:(NSError**)outError {
  if (![super allocateRenderResourcesAndReturnError:outError]) return NO;
  _state->sampleRate = _outputBus.format.sampleRate;
  _state->output = self.MIDIOutputEventBlock;
  _state->outputList = nil;
  if (_state->output == nil) _state->outputList = self.MIDIOutputEventListBlock;
  _state->musicalContext = self.musicalContextBlock;
  line([NSString stringWithFormat:@"gets render resources; the host takes MIDI: %@",
                                  _state->output != nil       ? @"as bytes"
                                  : _state->outputList != nil ? @"as event lists"
                                                              : @"no"]);
  return YES;
}

- (void)deallocateRenderResources {
  _state->output = nil;
  _state->outputList = nil;
  _state->musicalContext = nil;
  line(@"loses its render resources");
  [super deallocateRenderResources];
}

- (AUInternalRenderBlock)internalRenderBlock {
  State* state = _state.get();
  return ^AUAudioUnitStatus(AudioUnitRenderActionFlags* flags, const AudioTimeStamp* timestamp,
                            AUAudioFrameCount frames, NSInteger, AudioBufferList* output,
                            const AURenderEvent* events, AURenderPullInputBlock) {
    state->blocks.fetch_add(1, std::memory_order_relaxed);
    for (const AURenderEvent* e = events; e != nullptr; e = e->head.next) {
      Arrived event;
      if (e->head.eventType == AURenderEventMIDI) {
        event.cable = e->MIDI.cable;
        event.status = e->MIDI.length > 0 ? e->MIDI.data[0] : 0;
        event.data1 = e->MIDI.length > 1 ? e->MIDI.data[1] : 0;
        event.data2 = e->MIDI.length > 2 ? e->MIDI.data[2] : 0;
        state->arrived(event);
      } else if (e->head.eventType == AURenderEventMIDIEventList) {
        const MIDIEventList& list = e->MIDIEventsList.eventList;
        const uint32_t word = list.numPackets > 0 ? list.packet[0].words[0] : 0;
        event.cable = e->MIDIEventsList.cable;
        event.isList = true;
        event.status = word >> 16 & 0xFF;
        event.data1 = word >> 8 & 0xFF;
        event.data2 = word & 0xFF;
        state->arrived(event);
      }
    }
    state->play(timestamp->mSampleTime, frames);
    for (UInt32 b = 0; b < output->mNumberBuffers; ++b) {
      if (output->mBuffers[b].mData != nullptr) {
        memset(output->mBuffers[b].mData, 0, output->mBuffers[b].mDataByteSize);
      }
    }
    *flags |= kAudioUnitRenderAction_OutputIsSilence;
    return noErr;
  };
}

// .............................................................................
// Writes a summary per second and what arrived.
- (void)startTimer {
  _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
  dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), NSEC_PER_SEC,
                            NSEC_PER_SEC / 10);
  __weak AudAuv3PortTrial* weakSelf = self;
  dispatch_source_set_event_handler(_timer, ^{
    AudAuv3PortTrial* unit = weakSelf;
    if (unit == nil) return;
    State& state = *unit->_state;
    const uint32_t blocks = state.blocks.exchange(0);
    const uint32_t sent = state.sent.exchange(0);
    if (blocks > 0) {
      line([NSString stringWithFormat:@"rendered %u blocks and sent %u MIDI messages in a second",
                                      blocks, sent]);
    }
    Arrived event;
    while (state.events.pop(&event)) {
      line([NSString stringWithFormat:@"MIDI arrived at cable %d%@: %02x %d %d", event.cable,
                                      event.isList ? @" as an event list" : @"", event.status,
                                      event.data1, event.data2]);
    }
    if (const uint32_t lost = state.events.takeLost()) {
      line([NSString stringWithFormat:@"... and %u more", lost]);
    }
  });
  dispatch_resume(_timer);
}

@end

// #############################################################################
// The principal class of the extension, under the name its Info.plist has.
@interface AudAuv3ViewController : AUViewController <AUAudioUnitFactory>
@end

@implementation AudAuv3ViewController

- (AUAudioUnit*)createAudioUnitWithComponentDescription:(AudioComponentDescription)description
                                                  error:(NSError**)error {
  return [[AudAuv3PortTrial alloc] initWithComponentDescription:description options:0 error:error];
}

#if TARGET_OS_OSX
- (void)loadView {
  NSTextField* text = [NSTextField
      wrappingLabelWithString:@"Aud Port Trial. Its switches are its parameters: show them "
                              @"in the view of the controls."];
  self.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 420, 120)];
  text.frame = NSInsetRect(self.view.bounds, 20, 20);
  text.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  [self.view addSubview:text];
  self.preferredContentSize = NSMakeSize(420, 120);
}
#else
- (void)viewDidLoad {
  [super viewDidLoad];
  UILabel* text = [[UILabel alloc] initWithFrame:CGRectInset(self.view.bounds, 20, 20)];
  text.numberOfLines = 0;
  text.text = @"Aud Port Trial. Its switches are its parameters: show them in the view "
              @"of the parameters.";
  text.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self.view addSubview:text];
  self.preferredContentSize = CGSizeMake(420, 120);
}
#endif

@end
