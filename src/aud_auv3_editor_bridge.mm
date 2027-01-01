// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

#import "aud_auv3_editor_bridge.h"

#include <atomic>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <mutex>
#include <optional>
#include <unordered_map>
#include <utility>

#include "aud_auv3_editor_api.h"
#include "aud_auv3_shared.hpp"

using namespace aud_auv3;

namespace {

// The version of the shell protocol the bridge speaks (audShellProtocolVersion).
// The editor of a unit ends with its view, which the welcome says by leaving out
// editorStays.
constexpr NSInteger kProtocolVersion = 7;

// What names an output no unit has.
constexpr uint32_t kNoPort = std::numeric_limits<uint32_t>::max();

// The member `key` of `message` if it is an integer from `min` to `max`.
std::optional<int64_t> integerIn(NSDictionary<NSString*, id>* message, NSString* key, int64_t min,
                                 int64_t max) {
  id value = message[key];
  if (![value isKindOfClass:[NSNumber class]]) return std::nullopt;
  const int64_t integer = [value longLongValue];
  if ([value doubleValue] != static_cast<double>(integer)) return std::nullopt;
  if (integer < min || integer > max) return std::nullopt;
  return integer;
}

// Whether `message` names `key`.
bool has(NSDictionary<NSString*, id>* message, NSString* key) {
  return message[key] != nil && message[key] != [NSNull null];
}

// A bridge and the receiver its editor connected.
struct Connection {
  __weak AudAuv3EditorBridge* bridge = nil;
  AudAuv3EditorReceiver receiver = nullptr;
};

std::mutex& registryMutex() {
  static std::mutex mutex;
  return mutex;
}

std::unordered_map<int64_t, Connection>& registry() {
  static std::unordered_map<int64_t, Connection> connections;
  return connections;
}

std::atomic<int64_t> nextInstance{1};

// [any thread] Hands the editor of `instance` the `length` bytes of JSON at
// `text` in memory it frees; nothing without a receiver.
void sendTo(int64_t instance, const void* text, size_t length) {
  char* copy = static_cast<char*>(std::malloc(length + 1));
  std::memcpy(copy, text, length);
  copy[length] = '\0';
  {
    // Called under the lock: once aud_auv3_editor_disconnect() returned, the
    // editor frees its receiver. A receiver only passes the text on.
    std::lock_guard<std::mutex> lock(registryMutex());
    const auto it = registry().find(instance);
    if (it != registry().end() && it->second.receiver != nullptr) {
      it->second.receiver(copy);
      return;
    }
  }
  std::free(copy);
}

}  // namespace

@implementation AudAuv3EditorBridge {
  __weak AudAuv3AudioUnit* _unit;
  int64_t _instance;
  // When the log last heard that the unit refused messages of the editor.
  NSDate* _refusedLogged;
  NSDate* _start;
  NSTimeInterval _helloAfter;
  BOOL _welcomed;
  BOOL _ended;
}

- (instancetype)initWithUnit:(AudAuv3AudioUnit*)unit {
  self = [super init];
  if (self == nil) return nil;
  _unit = unit;
  _instance = nextInstance.fetch_add(1);
  _start = [NSDate date];
  {
    std::lock_guard<std::mutex> lock(registryMutex());
    registry()[_instance].bridge = self;
  }
  [unit addObserver:self forKeyPath:@"presetIndex" options:0 context:nil];
  return self;
}

- (void)dealloc {
  [_unit removeObserver:self forKeyPath:@"presetIndex"];
  std::lock_guard<std::mutex> lock(registryMutex());
  registry().erase(_instance);
}

- (int64_t)instance {
  return _instance;
}

// Hands the editor `message` as JSON text.
- (void)send:(NSDictionary<NSString*, id>*)message {
  NSData* data = [NSJSONSerialization dataWithJSONObject:message options:0 error:nil];
  if (data != nil) sendTo(_instance, data.bytes, data.length);
}

- (NSTimeInterval)helloAfter {
  return _helloAfter;
}

- (void)observeValueForKeyPath:(NSString*)keyPath
                      ofObject:(id)object
                        change:(NSDictionary*)change
                       context:(void*)context {
  AudAuv3AudioUnit* unit = _unit;
  if (!_welcomed || _ended || unit == nil) return;
  [self send:@{@"type" : @"preset", @"instance" : @0, @"index" : @(unit.presetIndex)}];
}

- (void)receive:(NSDictionary<NSString*, id>*)message {
  AudAuv3AudioUnit* unit = _unit;
  if (_ended || unit == nil) return;
  NSString* type = [message[@"type"] isKindOfClass:[NSString class]] ? message[@"type"] : @"";
  if ([type isEqualToString:@"hello"]) {
    _helloAfter = -[_start timeIntervalSinceNow];
    logInfo("The editor of instance " + std::to_string(_instance) + " said hello after " +
            std::to_string(static_cast<int>(_helloAfter * 1000)) + " ms");
    [self welcome:unit];
    NSNumber* version = message[@"version"];
    const int64_t instance = _instance;
    [unit connectEditorOfVersion:[version isKindOfClass:[NSNumber class]] ? version.integerValue : 0
                            send:^(const char* json) {
                              sendTo(instance, json, std::strlen(json));
                            }];
  } else if ([type isEqualToString:@"selectPreset"]) {
    [unit selectPreset:[message[@"index"] integerValue]];
  } else if ([type isEqualToString:@"midi"]) {
    [self play:message on:unit];
  } else if ([type isEqualToString:@"portNames"]) {
    [self namePorts:message[@"names"] of:unit];
  } else if ([type isEqualToString:@"portRetrigger"]) {
    const std::optional<int64_t> port = integerIn(message, @"port", 1, kMaxMidiPorts);
    const std::optional<int64_t> channels = integerIn(message, @"channels", 0, 0xFFFF);
    if (!port || !channels ||
        ![unit setRetriggerOfPort:static_cast<uint32_t>(*port)
                         channels:static_cast<uint16_t>(*channels)]) {
      logError("The editor set how an output strikes again, which was refused");
    }
  } else if ([type isEqualToString:@"graph"]) {
    [unit editorGraph:message];
  } else if ([type isEqualToString:@"settings"]) {
    NSString* settings = message[@"settings"];
    if ([settings isKindOfClass:[NSString class]]) unit.editorSettings = settings;
  }
}

- (void)welcome:(AudAuv3AudioUnit*)unit {
  NSMutableArray* params = [NSMutableArray array];
  for (AUParameter* parameter in unit.parameterTree.allParameters) {
    if ([parameter.identifier isEqualToString:@"preset"]) continue;
    [params addObject:@{
      @"id" : @(parameter.address),
      @"nodeId" : parameter.identifier,
      @"paramId" : parameter.identifier,
      @"node" : @0,
      @"index" : @(params.count),
      @"name" : parameter.displayName ?: @"",
      @"unit" : parameter.unitName ?: @"",
      @"min" : @(parameter.minValue),
      @"max" : @(parameter.maxValue),
      @"default" : @(parameter.value),
      @"value" : @(parameter.value),
      @"logarithmic" : @((parameter.flags & kAudioUnitParameterFlag_DisplayLogarithmic) != 0),
      @"steps" : @0,
    }];
  }
  NSMutableArray* presets = [NSMutableArray array];
  for (AUAudioUnitPreset* preset in unit.factoryPresets) {
    const NSInteger index = preset.number;
    NSString* presetId = index < unit.presetIds.count ? unit.presetIds[index] : @(index).stringValue;
    [presets addObject:@{@"id" : presetId, @"name" : preset.name}];
  }
  [self send:@{
    @"type" : @"welcome",
    @"instance" : @0,
    @"name" : unit.audioUnitName ?: @"",
    @"params" : params,
    @"width" : @0,
    @"height" : @0,
    @"scale" : @1,
    @"version" : @(kProtocolVersion),
    @"presets" : presets,
    @"preset" : @(unit.presetIndex),
    @"settings" : unit.editorSettings,
    @"midiPorts" : @(unit.midiPorts),
    @"mergesSources" : @YES,
    @"hasRemoteInput" : @(unit.hasRemoteInput),
    @"audioInputs" : @(unit.audioInputs),
    @"audioInputsOn" : unit.audioInputsOn,
  }];
  _welcomed = YES;
}

- (void)namePorts:(id)names of:(AudAuv3AudioUnit*)unit {
  BOOL areTexts = [names isKindOfClass:[NSArray class]];
  for (id name in areTexts ? names : @[]) areTexts = areTexts && [name isKindOfClass:[NSString class]];
  if (areTexts) {
    [unit namePorts:names];
  } else {
    logError("The editor's port names are no list of texts");
  }
}

// Plays the bytes of a message `midi`, at its time and on its way.
- (void)play:(NSDictionary<NSString*, id>*)message on:(AudAuv3AudioUnit*)unit {
  NSArray* numbers = message[@"bytes"];
  if (![numbers isKindOfClass:[NSArray class]]) return;
  NSMutableData* bytes = [NSMutableData dataWithCapacity:numbers.count];
  for (NSNumber* number in numbers) {
    if (![number isKindOfClass:[NSNumber class]]) return;
    const uint8_t byte = number.unsignedCharValue;
    [bytes appendBytes:&byte length:1];
  }
  NSNumber* at = [message[@"at"] isKindOfClass:[NSNumber class]] ? message[@"at"] : nil;
  const BOOL hostOnly = [message[@"hostOnly"] isKindOfClass:[NSNumber class]] &&
                        [message[@"hostOnly"] boolValue];
  // What names no output of the unit, or no source, is refused, not played
  // elsewhere.
  const uint32_t port =
      has(message, @"port")
          ? static_cast<uint32_t>(integerIn(message, @"port", 1, kMaxMidiPorts).value_or(kNoPort))
          : 0;
  NSNumber* source =
      has(message, @"source")
          ? @(integerIn(message, @"source", 0, EditorMidi::kSources - 1).value_or(EditorMidi::kSources))
          : nil;
  if ([unit playEditorBytes:bytes at:at hostOnly:hostOnly port:port source:source]) return;
  // Once a second at most; the session of the editor counts them.
  if (_refusedLogged != nil && -_refusedLogged.timeIntervalSinceNow < 1) return;
  _refusedLogged = [NSDate date];
  logError("The unit refuses MIDI of the editor of instance " + std::to_string(_instance));
}

- (void)end {
  if (_ended) return;
  _ended = YES;
  [_unit disconnectEditor];
  std::lock_guard<std::mutex> lock(registryMutex());
  registry().erase(_instance);
}

@end

// #############################################################################
// The C interface (aud_auv3_editor_api.h)

namespace {

AudAuv3EditorBridge* bridgeOf(int64_t instance) {
  std::lock_guard<std::mutex> lock(registryMutex());
  const auto it = registry().find(instance);
  return it != registry().end() ? it->second.bridge : nil;
}

}  // namespace

int32_t aud_auv3_editor_connect(int64_t instance, AudAuv3EditorReceiver receiver) {
  std::lock_guard<std::mutex> lock(registryMutex());
  const auto it = registry().find(instance);
  if (it == registry().end() || it->second.bridge == nil) return -1;
  it->second.receiver = receiver;
  return 0;
}

int32_t aud_auv3_editor_send(int64_t instance, const char* json) {
  if (json == nullptr || bridgeOf(instance) == nil) return -1;
  NSData* data = [NSData dataWithBytes:json length:std::strlen(json)];
  id message = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
  if (![message isKindOfClass:[NSDictionary class]]) return -1;
  // The bridge and the unit are the main thread's; Flutter runs Dart on it.
  void (^deliver)(void) = ^{
    [bridgeOf(instance) receive:message];
  };
  if ([NSThread isMainThread]) {
    deliver();
  } else {
    dispatch_async(dispatch_get_main_queue(), deliver);
  }
  return 0;
}

void aud_auv3_editor_disconnect(int64_t instance) {
  std::lock_guard<std::mutex> lock(registryMutex());
  const auto it = registry().find(instance);
  if (it != registry().end()) it->second.receiver = nullptr;
}

void aud_auv3_editor_free(char* json) { std::free(json); }
