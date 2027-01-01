// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

// A trial unit (aud_auv3_trial.h) for audio inputs: a music effect with sixteen stereo
// inputs, "Input 01" to "Input 16", which writes down
// - which inputs the host enables, whether it tells so through key-value observing, and
//   their format and the name the host gives them
// - what each pull of an input answers, whether audio comes and how loud, and whether an
//   input brings the same as the first
// - the frames between a note the unit sends at "MIDI Out" and the first sound at each
//   input: how late the instrument the host plays with that note comes back
//
// It is silent itself. Its switches are parameters, which a host keeps in its project:
// - Notes: none, one per second or one every four seconds, each a quarter of a second
// - Pull: all inputs, or those that are enabled
// "Level 01" and "Delay 01" and so on show the level of an input in decibels, and the
// frames from the last note to its sound there, -1 before the first.

#include "aud_auv3_trial.h"

#import <AVFoundation/AVFoundation.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <memory>
#include <vector>

namespace {

constexpr int kInputs = 16;
constexpr uint32_t kAllInputs = (1u << kInputs) - 1;

// What is louder is heard: -60 dB.
constexpr float kAudible = 0.001f;

// An input that was this long below it may begin anew.
constexpr double kQuietSeconds = 0.05;

constexpr double kNoteSeconds = 0.25;
constexpr uint8_t kPitch = 60;

enum : AUParameterAddress {
  kNotes = 1,
  kPull = 2,
  kLevel = 100,  // and the further inputs behind it
  kDelay = 200,
};

// What the render thread has to tell.
struct Told {
  enum Kind { kNote, kHeard, kJump, kTransport } kind = kNote;
  int input = 0;
  int64_t frames = 0;
};

// An input; what is not atomic belongs to the render thread.
struct Input {
  std::vector<float> samples;
  int64_t lastLoud = -1'000'000'000;
  int64_t heardNote = -1;
  // Since the last look of the log.
  std::atomic<uint32_t> pulled{0};
  std::atomic<uint32_t> refused{0};
  std::atomic<uint32_t> likeFirst{0};
  std::atomic<uint32_t> flaggedSilent{0};
  std::atomic<uint32_t> ownBuffers{0};
  std::atomic<OSStatus> status{noErr};
  std::atomic<float> peak{0};
  // Since the view looked last: it must not miss a short tone between two looks.
  std::atomic<float> shown{0};
  // For the parameters.
  std::atomic<float> level{0};
  std::atomic<int64_t> delay{-1};
};

// What the render block works on; the unit owns it.
struct State {
  std::array<Input, kInputs> inputs;
  std::atomic<int> notes{1};
  std::atomic<bool> pullsAll{true};
  std::atomic<uint32_t> enabled{0};
  std::atomic<uint32_t> blocks{0};
  std::atomic<uint32_t> minFrames{UINT32_MAX};
  std::atomic<uint32_t> maxFrames{0};
  Ring<Told> told;

  AUMIDIOutputEventBlock output = nil;
  AUMIDIEventListBlock outputList = nil;
  AUHostTransportStateBlock transport = nil;
  double sampleRate = 48000;
  AUAudioFrameCount capacity = 0;
  // The frames rendered so far, and where notes began and will begin.
  int64_t position = 0;
  double sampleTime = -1;
  int64_t untilNote = 0;
  int64_t untilEnd = -1;
  int64_t lastNote = -1;
  int64_t noteBefore = -1;
  bool isMoving = false;

  void send(AUEventSampleTime time, uint8_t status, uint8_t velocity) {
    if (output != nil) {
      const uint8_t bytes[3] = {status, kPitch, velocity};
      output(time, 0, 3, bytes);
    } else if (outputList != nil) {
      MIDIEventList list{};
      list.protocol = kMIDIProtocol_1_0;
      list.numPackets = 1;
      list.packet[0].wordCount = 1;
      list.packet[0].words[0] =
          (0x2u << 28) | (uint32_t{status} << 16) | (uint32_t{kPitch} << 8) | velocity;
      outputList(time, 0, &list);
    }
  }

  // The notes of a block, each at its frame.
  void play(double blockTime, AUAudioFrameCount frames) {
    const int every = notes.load(std::memory_order_relaxed);
    for (int64_t at = 0; at < frames;) {
      if (untilEnd == 0) {
        send(static_cast<AUEventSampleTime>(blockTime) + at, 0x80, 0);
        untilEnd = -1;
      }
      if (untilNote == 0) {
        untilNote = std::llround(sampleRate * (every == 2 ? 4 : 1));
        if (every != 0) {
          send(static_cast<AUEventSampleTime>(blockTime) + at, 0x90, 100);
          untilEnd = std::llround(sampleRate * kNoteSeconds);
          noteBefore = lastNote;
          lastNote = position + at;
          told.push({Told::kNote, 0, lastNote});
        }
      }
      int64_t step = std::min<int64_t>(untilNote, frames - at);
      if (untilEnd > 0) {
        step = std::min(step, untilEnd);
        untilEnd -= step;
      }
      untilNote -= step;
      at += step;
    }
  }

  // Looks at a block that arrived at input `b`.
  void hear(int b, const float* left, const float* right, AUAudioFrameCount frames) {
    Input& input = inputs[b];
    const auto quiet = std::llround(sampleRate * kQuietSeconds);
    float peak = 0;
    for (AUAudioFrameCount i = 0; i < frames; ++i) {
      const float value = std::max(std::abs(left[i]), std::abs(right[i]));
      peak = std::max(peak, value);
      if (value < kAudible) continue;
      const int64_t at = position + i;
      const int64_t note = lastNote <= at ? lastNote : noteBefore;
      if (note >= 0 && note != input.heardNote && at - input.lastLoud > quiet) {
        input.heardNote = note;
        input.delay.store(at - note, std::memory_order_relaxed);
        told.push({Told::kHeard, b, at - note});
      }
      input.lastLoud = at;
    }
    input.level.store(peak, std::memory_order_relaxed);
    for (std::atomic<float>* held : {&input.peak, &input.shown}) {
      if (peak > held->load(std::memory_order_relaxed)) {
        held->store(peak, std::memory_order_relaxed);
      }
    }
  }

  // Pulls the inputs of a block. The buffers are zero before, so that nothing of an
  // earlier block passes for audio.
  void pull(const AudioTimeStamp* timestamp, AUAudioFrameCount frames,
            AURenderPullInputBlock pullInput) {
    const uint32_t wanted =
        pullsAll.load(std::memory_order_relaxed) ? kAllInputs : enabled.load();
    const float* first = nullptr;
    for (int b = 0; b < kInputs; ++b) {
      Input& input = inputs[b];
      if ((wanted >> b & 1) == 0) {
        input.level.store(0, std::memory_order_relaxed);
        continue;
      }
      struct {
        AudioBufferList list;
        AudioBuffer second;
      } buffers;
      AudioBufferList& list = buffers.list;
      list.mNumberBuffers = 2;
      for (UInt32 c = 0; c < 2; ++c) {
        float* mine = input.samples.data() + c * capacity;
        std::memset(mine, 0, frames * sizeof(float));
        list.mBuffers[c] = {1, static_cast<UInt32>(frames * sizeof(float)), mine};
      }
      AudioUnitRenderActionFlags flags = 0;
      const OSStatus status =
          pullInput == nil ? kAudioUnitErr_NoConnection
                           : pullInput(&flags, timestamp, frames, b, &list);
      input.pulled.fetch_add(1, std::memory_order_relaxed);
      input.status.store(status, std::memory_order_relaxed);
      if (status != noErr || list.mBuffers[0].mData == nullptr) {
        input.refused.fetch_add(1, std::memory_order_relaxed);
        input.level.store(0, std::memory_order_relaxed);
        continue;
      }
      if ((flags & kAudioUnitRenderAction_OutputIsSilence) != 0) {
        input.flaggedSilent.fetch_add(1, std::memory_order_relaxed);
      }
      const auto* left = static_cast<const float*>(list.mBuffers[0].mData);
      const auto* right = list.mNumberBuffers > 1 && list.mBuffers[1].mData != nullptr
                              ? static_cast<const float*>(list.mBuffers[1].mData)
                              : left;
      if (left != input.samples.data()) input.ownBuffers.fetch_add(1, std::memory_order_relaxed);
      hear(b, left, right, frames);
      if (b == 0) {
        first = left;
      } else if (first != nullptr && input.level.load(std::memory_order_relaxed) > 0 &&
                 std::memcmp(first, left, frames * sizeof(float)) == 0) {
        input.likeFirst.fetch_add(1, std::memory_order_relaxed);
      }
    }
  }

  void render(const AudioTimeStamp* timestamp, AUAudioFrameCount frames,
              AURenderPullInputBlock pullInput) {
    // A host that leaves frames out or renders some twice moves its sample time.
    if (sampleTime >= 0 && timestamp->mSampleTime != sampleTime) {
      told.push({Told::kJump, 0, static_cast<int64_t>(timestamp->mSampleTime - sampleTime)});
    }
    sampleTime = timestamp->mSampleTime + frames;
    AUHostTransportStateFlags flags = 0;
    if (transport != nil && transport(&flags, nullptr, nullptr, nullptr)) {
      const bool moves = (flags & AUHostTransportStateMoving) != 0;
      if (moves != isMoving) told.push({Told::kTransport, 0, moves ? 1 : 0});
      isMoving = moves;
    }
    play(timestamp->mSampleTime, frames);
    pull(timestamp, frames, pullInput);
    position += frames;
    blocks.fetch_add(1, std::memory_order_relaxed);
    if (frames < minFrames.load(std::memory_order_relaxed)) minFrames.store(frames);
    if (frames > maxFrames.load(std::memory_order_relaxed)) maxFrames.store(frames);
  }
};

float decibels(float level) { return level > 0 ? std::max(-120.0f, 20 * std::log10(level)) : -120; }

// Inputs as a text, from 1: "1-3, 5", or "none".
NSString* listOf(uint32_t inputs) {
  NSMutableArray<NSString*>* parts = [NSMutableArray array];
  for (int b = 0; b < kInputs; ++b) {
    if ((inputs >> b & 1) == 0) continue;
    int end = b;
    while (end + 1 < kInputs && (inputs >> (end + 1) & 1) != 0) ++end;
    [parts addObject:end > b ? [NSString stringWithFormat:@"%d-%d", b + 1, end + 1]
                             : [NSString stringWithFormat:@"%d", b + 1]];
    b = end;
  }
  return parts.count > 0 ? [parts componentsJoinedByString:@", "] : @"none";
}

}  // namespace

// #############################################################################
@implementation AudAuv3InputTrial {
  std::unique_ptr<State> _state;
  int _number;
  AUAudioUnitBus* _outputBus;
  AUAudioUnitBusArray* _outputBusArray;
  NSArray<AUAudioUnitBus*>* _inputBusses;
  AUAudioUnitBusArray* _inputBusArray;
  AUParameterTree* _tree;
  // What key-value observing told of the inputs, one bit each.
  std::atomic<uint32_t> _toldEnabled;
  std::atomic<bool> _wasAsked;
  NSString* _answers;
  dispatch_source_t _timer;
}

- (instancetype)initWithComponentDescription:(AudioComponentDescription)description
                                     options:(AudioComponentInstantiationOptions)options
                                       error:(NSError**)outError {
  self = [super initWithComponentDescription:description options:options error:outError];
  if (self == nil) return nil;
  static std::atomic<int> count{0};
  _number = ++count;
  _state = std::make_unique<State>();
  _answers = @"";
  AVAudioFormat* format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000
                                                                         channels:2];
  _outputBus = [[AUAudioUnitBus alloc] initWithFormat:format error:outError];
  if (_outputBus == nil) return nil;
  _outputBus.maximumChannelCount = 2;
  _outputBusArray = [[AUAudioUnitBusArray alloc] initWithAudioUnit:self
                                                           busType:AUAudioUnitBusTypeOutput
                                                            busses:@[ _outputBus ]];
  NSMutableArray<AUAudioUnitBus*>* inputs = [NSMutableArray array];
  for (int b = 0; b < kInputs; ++b) {
    AUAudioUnitBus* bus = [[AUAudioUnitBus alloc] initWithFormat:format error:outError];
    if (bus == nil) return nil;
    bus.maximumChannelCount = 2;
    bus.name = [NSString stringWithFormat:@"Input %02d", b + 1];
    [inputs addObject:bus];
  }
  _inputBusses = inputs;
  _inputBusArray = [[AUAudioUnitBusArray alloc] initWithAudioUnit:self
                                                          busType:AUAudioUnitBusTypeInput
                                                           busses:inputs];
  [self makeParameters];
  _toldEnabled.store([self enabledInputs]);
  _state->enabled.store(_toldEnabled.load());
  [self line:@"is created; enabled from the start: %@", listOf(_toldEnabled.load())];
  for (AUAudioUnitBus* bus in _inputBusses) {
    [bus addObserver:self forKeyPath:@"enabled" options:0 context:nullptr];
    [bus addObserver:self forKeyPath:@"name" options:0 context:nullptr];
  }
  [self startTimer];
  return self;
}

- (void)dealloc {
  if (_timer != nil) dispatch_source_cancel(_timer);
  for (AUAudioUnitBus* bus in _inputBusses) {
    [bus removeObserver:self forKeyPath:@"enabled"];
    [bus removeObserver:self forKeyPath:@"name"];
  }
}

// Writes a line with the number of this unit in its process.
- (void)line:(NSString*)format, ... NS_FORMAT_FUNCTION(1, 2) {
  va_list arguments;
  va_start(arguments, format);
  NSString* text = [[NSString alloc] initWithFormat:format arguments:arguments];
  va_end(arguments);
  line([NSString stringWithFormat:@"Inputs %d %@", _number, text]);
}

- (uint32_t)enabledInputs {
  uint32_t enabled = 0;
  for (int b = 0; b < kInputs; ++b) {
    if (_inputBusses[b].enabled) enabled |= 1u << b;
  }
  return enabled;
}

- (void)observeValueForKeyPath:(NSString*)path
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id>*)change
                       context:(void*)context {
  const NSUInteger b = [_inputBusses indexOfObjectIdenticalTo:object];
  if (b == NSNotFound) return;
  if ([path isEqualToString:@"name"]) {
    [self line:@"is told a name for input %lu: %@", b + 1, _inputBusses[b].name];
    return;
  }
  const uint32_t bit = 1u << b;
  const bool isOn = _inputBusses[b].enabled;
  const uint32_t before = isOn ? _toldEnabled.fetch_or(bit) : _toldEnabled.fetch_and(~bit);
  if (((before & bit) != 0) == isOn) return;
  _state->enabled.store(_toldEnabled.load());
  [self line:@"is told that input %lu is %@", b + 1, isOn ? @"on" : @"off"];
}

- (void)makeParameters {
  AUParameter* notes =
      switchParameter(@"notes", @"Notes", kNotes, @[ @"None", @"Every second", @"Every 4 s" ]);
  notes.value = 1;
  NSMutableArray<AUParameter*>* all = [NSMutableArray
      arrayWithObjects:notes, switchParameter(@"pull", @"Pull", kPull, @[ @"All", @"Enabled" ]),
                       nil];
  const AudioUnitParameterOptions flags =
      kAudioUnitParameterFlag_IsReadable | kAudioUnitParameterFlag_MeterReadOnly;
  for (int b = 0; b < kInputs; ++b) {
    AUParameter* level = [AUParameterTree
        createParameterWithIdentifier:[NSString stringWithFormat:@"level%d", b + 1]
                                 name:[NSString stringWithFormat:@"Level %02d", b + 1]
                              address:kLevel + b
                                  min:-120
                                  max:20
                                 unit:kAudioUnitParameterUnit_Decibels
                             unitName:nil
                                flags:flags
                         valueStrings:nil
                  dependentParameters:nil];
    level.value = -120;
    [all addObject:level];
  }
  for (int b = 0; b < kInputs; ++b) {
    AUParameter* delay = [AUParameterTree
        createParameterWithIdentifier:[NSString stringWithFormat:@"delay%d", b + 1]
                                 name:[NSString stringWithFormat:@"Delay %02d", b + 1]
                              address:kDelay + b
                                  min:-1
                                  max:1'000'000
                                 unit:kAudioUnitParameterUnit_SampleFrames
                             unitName:nil
                                flags:flags
                         valueStrings:nil
                  dependentParameters:nil];
    delay.value = -1;
    [all addObject:delay];
  }
  _tree = [AUParameterTree createTreeWithChildren:all];
  State* state = _state.get();
  _tree.implementorValueObserver = ^(AUParameter* parameter, AUValue value) {
    if (parameter.address == kNotes) state->notes.store(std::lround(value));
    if (parameter.address == kPull) state->pullsAll.store(value < 0.5);
  };
  _tree.implementorValueProvider = ^AUValue(AUParameter* parameter) {
    const AUParameterAddress address = parameter.address;
    if (address == kNotes) return state->notes.load();
    if (address == kPull) return state->pullsAll.load() ? 0 : 1;
    if (address >= kDelay) return state->inputs[address - kDelay].delay.load();
    return decibels(state->inputs[address - kLevel].level.load());
  };
}

// .............................................................................
// What a host asks

- (NSArray<NSString*>*)MIDIOutputNames {
  return @[ @"MIDI Out" ];
}

- (NSTimeInterval)tailTime {
  return kDay;
}

- (AUAudioUnitBusArray*)outputBusses {
  return _outputBusArray;
}

- (AUAudioUnitBusArray*)inputBusses {
  // The base class asks before the unit is ready.
  if (_inputBusArray != nil && _timer != nil && !_wasAsked.exchange(true)) {
    [self line:@"is asked for its inputs: %d", kInputs];
  }
  return _inputBusArray;
}

- (AUParameterTree*)parameterTree {
  return _tree;
}

- (NSArray<NSNumber*>*)channelCapabilities {
  return @[ @2, @2 ];
}

- (BOOL)shouldChangeToFormat:(AVAudioFormat*)format forBus:(AUAudioUnitBus*)bus {
  const BOOL takes = format.channelCount == 2 && [super shouldChangeToFormat:format forBus:bus];
  [self line:@"is asked for %u channels at %.0f Hz at %@ %lu: %@", format.channelCount,
             format.sampleRate, bus.busType == AUAudioUnitBusTypeInput ? @"input" : @"output",
             bus.index + 1, takes ? @"yes" : @"no"];
  return takes;
}

- (void)setFullState:(NSDictionary<NSString*, id>*)fullState {
  [self line:@"gets a state"];
  [super setFullState:fullState];
}

- (BOOL)allocateRenderResourcesAndReturnError:(NSError**)outError {
  if (![super allocateRenderResourcesAndReturnError:outError]) return NO;
  State& state = *_state;
  state.sampleRate = _outputBus.format.sampleRate;
  state.capacity = self.maximumFramesToRender;
  for (Input& input : state.inputs) input.samples.assign(state.capacity * 2, 0);
  state.sampleTime = -1;
  state.output = self.MIDIOutputEventBlock;
  state.outputList = nil;
  if (state.output == nil) state.outputList = self.MIDIOutputEventListBlock;
  state.transport = self.transportStateBlock;
  [self line:@"gets render resources: %.0f Hz, at most %u frames, MIDI %@, named %@ by the host, "
             @"enabled: %@",
             state.sampleRate, state.capacity,
             state.output != nil       ? @"as bytes"
             : state.outputList != nil ? @"as event lists"
                                       : @"not taken",
             self.contextName ?: @"nothing", listOf([self enabledInputs])];
  for (AUAudioUnitBus* bus in _inputBusses) {
    if (!bus.enabled) continue;
    [self line:@"input %lu: %@, %u channels at %.0f Hz, %.4f s old", bus.index + 1, bus.name,
               bus.format.channelCount, bus.format.sampleRate, bus.contextPresentationLatency];
  }
  return YES;
}

- (void)deallocateRenderResources {
  _state->output = nil;
  _state->outputList = nil;
  _state->transport = nil;
  [self line:@"loses its render resources"];
  [super deallocateRenderResources];
}

- (AUInternalRenderBlock)internalRenderBlock {
  State* state = _state.get();
  return ^AUAudioUnitStatus(AudioUnitRenderActionFlags* flags, const AudioTimeStamp* timestamp,
                            AUAudioFrameCount frames, NSInteger, AudioBufferList* output,
                            const AURenderEvent*, AURenderPullInputBlock pullInput) {
    if (frames > state->capacity) return kAudioUnitErr_TooManyFramesToProcess;
    state->render(timestamp, frames, pullInput);
    for (UInt32 b = 0; b < output->mNumberBuffers; ++b) {
      if (output->mBuffers[b].mData != nullptr) {
        std::memset(output->mBuffers[b].mData, 0, output->mBuffers[b].mDataByteSize);
      }
    }
    *flags |= kAudioUnitRenderAction_OutputIsSilence;
    return noErr;
  };
}

// .............................................................................
- (NSString*)report {
  NSMutableString* text = [NSMutableString string];
  const uint32_t enabled = _state->enabled.load();
  for (int b = 0; b < kInputs; ++b) {
    const float level = decibels(_state->inputs[b].shown.exchange(0));
    const int bars = std::clamp(static_cast<int>((level + 60) / 3), 0, 20);
    const int64_t delay = _state->inputs[b].delay.load();
    [text appendFormat:@"Input %02d %@ %@%@ %@\n", b + 1, enabled >> b & 1 ? @"on " : @"off",
                       [@"" stringByPaddingToLength:bars withString:@"|" startingAtIndex:0],
                       [@"" stringByPaddingToLength:20 - bars withString:@"." startingAtIndex:0],
                       delay < 0 ? @""
                                 : [NSString stringWithFormat:@"%lld frames after the note", delay]];
  }
  [text appendString:@"\n"];
  return text;
}

// Once per second: what changed, what is heard, and the notes that came back.
- (void)startTimer {
  _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
  dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), NSEC_PER_SEC,
                            NSEC_PER_SEC / 10);
  __weak AudAuv3InputTrial* weakSelf = self;
  dispatch_source_set_event_handler(_timer, ^{
    [weakSelf look];
  });
  dispatch_resume(_timer);
}

- (void)look {
  State& state = *_state;
  const uint32_t enabled = [self enabledInputs];
  const uint32_t missed = enabled ^ _toldEnabled.exchange(enabled);
  state.enabled.store(enabled);
  if (missed != 0) {
    [self line:@"finds without being told that these inputs changed: %@; enabled: %@",
               listOf(missed), listOf(enabled)];
  }

  Told told;
  NSMutableArray<NSString*>* heard = [NSMutableArray array];
  int notes = 0;
  while (state.told.pop(&told)) {
    if (told.kind == Told::kNote) ++notes;
    if (told.kind == Told::kHeard) {
      [heard addObject:[NSString stringWithFormat:@"%d after %lld", told.input + 1, told.frames]];
    }
    if (told.kind == Told::kJump) [self line:@"sees the sample time jump by %lld", told.frames];
    if (told.kind == Told::kTransport) {
      [self line:@"sees the transport %@", told.frames != 0 ? @"start" : @"stop"];
    }
  }
  if (const uint32_t lost = state.told.takeLost()) [self line:@"... and %u more", lost];

  const uint32_t blocks = state.blocks.exchange(0);
  const uint32_t least = state.minFrames.exchange(UINT32_MAX);
  const uint32_t most = state.maxFrames.exchange(0);
  NSString* answers = [self takeAnswers];
  if (blocks == 0) answers = @"nothing is rendered";
  if (![answers isEqualToString:_answers]) [self line:@"%@", answers];
  _answers = answers;
  if (blocks == 0) return;

  NSMutableArray<NSString*>* levels = [NSMutableArray array];
  for (int b = 0; b < kInputs; ++b) {
    const float peak = state.inputs[b].peak.exchange(0);
    if (peak < kAudible) continue;
    [levels addObject:[NSString stringWithFormat:@"%d at %.1f dB", b + 1, decibels(peak)]];
  }
  [self line:@"%u blocks of %u to %u frames, %d notes; levels: %@; heard: %@", blocks, least, most,
             notes, levels.count > 0 ? [levels componentsJoinedByString:@", "] : @"none",
             heard.count > 0 ? [heard componentsJoinedByString:@", "] : @"none"];
}

// What the pulls since the last look answered, as one text that changes only with them.
- (NSString*)takeAnswers {
  NSMutableDictionary<NSNumber*, NSNumber*>* byStatus = [NSMutableDictionary dictionary];
  uint32_t silent = 0, own = 0, same = 0;
  for (int b = 0; b < kInputs; ++b) {
    Input& input = _state->inputs[b];
    const uint32_t bit = 1u << b;
    const uint32_t pulled = input.pulled.exchange(0);
    const uint32_t refused = input.refused.exchange(0);
    if (input.flaggedSilent.exchange(0) > 0) silent |= bit;
    if (input.ownBuffers.exchange(0) > 0) own |= bit;
    if (input.likeFirst.exchange(0) > 0) same |= bit;
    if (pulled == 0) continue;
    NSNumber* status = @(refused > 0 ? input.status.load() : noErr);
    byStatus[status] = @(byStatus[status].unsignedIntValue | bit);
  }
  NSMutableArray<NSString*>* parts = [NSMutableArray array];
  for (NSNumber* status in [byStatus.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
    [parts addObject:[NSString stringWithFormat:@"%@ to %@",
                                                status.intValue == noErr ? @"audio" : status,
                                                listOf(byStatus[status].unsignedIntValue)]];
  }
  return [NSString stringWithFormat:@"pulls its inputs, the host answers: %@; says silence at: %@; "
                                    @"its own buffers at: %@; the same as input 1 at: %@",
                                    [parts componentsJoinedByString:@", "], listOf(silent),
                                    listOf(own), listOf(same)];
}

@end
