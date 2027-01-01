// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

// What the trial units share: Audio Units that ask a host questions and write down
// what it does. They are no part of the shell and share no code with it.
// scripts/build-plugin.js --trial puts them into one extension, whose principal class
// (aud_auv3_trial.mm) makes the unit a host asks for; scripts/host.js --trial puts it
// into the example app, registers it and looks at it.
//
// The view of a unit shows its switches, which are parameters, what it reports and the
// last lines of the log. The log goes to the system log:
//   log stream --predicate 'subsystem == "com.example.audAudioAuv3Trial"'
// and into trial.log in the documents of the extension, where a computer fetches it from
// a device.

#pragma once

#import <AudioToolbox/AudioToolbox.h>
#import <Foundation/Foundation.h>

#include <array>
#include <atomic>
#include <cstdint>

// A unit says it can wait a day, so that no host stops it for its silence.
constexpr double kDay = 24 * 60 * 60;

// Writes a line into the log. Not for the render thread.
void line(NSString* text);

// The last lines of the log, each with its time.
NSString* lastLines();

// A parameter with a name for each of its values: a switch in the view.
AUParameter* switchParameter(NSString* identifier, NSString* name, AUParameterAddress address,
                             NSArray<NSString*>* values);

// #############################################################################
// Events on their way from the render thread to the log: a ring of one writer and one
// reader; what finds no room is counted.
template <typename Event>
class Ring {
 public:
  void push(const Event& event) {
    const uint32_t tail = tail_.load(std::memory_order_relaxed);
    if (tail - head_.load(std::memory_order_acquire) >= slots_.size()) {
      lost_.fetch_add(1, std::memory_order_relaxed);
      return;
    }
    slots_[tail % slots_.size()] = event;
    tail_.store(tail + 1, std::memory_order_release);
  }

  bool pop(Event* event) {
    const uint32_t head = head_.load(std::memory_order_relaxed);
    if (head == tail_.load(std::memory_order_acquire)) return false;
    *event = slots_[head % slots_.size()];
    head_.store(head + 1, std::memory_order_release);
    return true;
  }

  uint32_t takeLost() { return lost_.exchange(0, std::memory_order_relaxed); }

 private:
  std::array<Event, 512> slots_{};
  std::atomic<uint32_t> head_{0};
  std::atomic<uint32_t> tail_{0};
  std::atomic<uint32_t> lost_{0};
};

// #############################################################################
@protocol AudAuv3TrialUnit
// What the view shows above the log; empty for nothing.
- (NSString*)report;
@end

// An instrument with 64 MIDI outputs and two MIDI cables in (aud_auv3_port_trial.mm).
@interface AudAuv3PortTrial : AUAudioUnit <AudAuv3TrialUnit>
@end

// A music effect with sixteen audio inputs (aud_auv3_input_trial.mm).
@interface AudAuv3InputTrial : AUAudioUnit <AudAuv3TrialUnit>
@end
