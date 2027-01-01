// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

// The Audio Unit of the AUv3 shell (ticket 64, plugin-011): the engine of
// aud_audio_plugin with the graph document, presets and node packages an
// app configures in the extension's aud_plugin folder (plugin.json,
// document.json, presets.json), its content found through plugin.json
// `content` around the extension's bundle.
//
// - Parameters: "Preset" (indexed, the stable id of the shell's preset
//   parameter, identifier `preset`), the graph parameters plugin.json
//   lists with their plain ranges (`<node>_<param>`), and the controls
//   (`control_<id>`), which send their control change only once they
//   move. An identifier holds no '.', the tree's delimiter.
// - Presets: the factory presets, in the order of presets.json;
//   currentPreset and "Preset" follow each other.
// - State: fullState carries the shell's state (encodeState) under
//   `aud_state` - the preset id, the parameter values, the moved controls,
//   the editor's settings, the names of the MIDI outputs once one differs
//   from its default and, once an editor changed the graph, its document,
//   never a path.
// - Render: the host's MIDI 1.0 messages, UMP event lists and scheduled
//   parameter changes at their sample offsets, the notes of the editor at
//   the block's start, the host's musical context and transport state as
//   the graph's transport; offline, a block waits for its preset to load.
// - Audio inputs: a plugin with `inputs` is there twice, as an instrument
//   (aumu), which hosts give no audio and which has none of them, and as a music
//   effect (aumf) with as many stereo input buses: "Input", or "Input 01" and so
//   on for more. Input n is the input bus n - 1 of the graph. The first one is
//   pulled always, the others while the host has them enabled; one that is not
//   pulled, or that the host has nothing for, is silence.
// - MIDI output "MIDI Out": the editor's notes reach the host at the frame
//   they reach the graph, or only the host, through the host's MIDI output
//   block, or its MIDI event list block when it sets only that one.
// - Further MIDI outputs: `midiPorts` of plugin.json counts them. An output
//   is the cable of what leaves there, from 1 on behind "MIDI Out". The editor
//   names them; MIDIOutputNames is KVO-observable on the main thread and also
//   changes with a state that holds other names. What a block sends beyond the
//   buffer of the host leaves with the next one, and sounds with it.
// - Tail: that of the graph, also with ports. The hosts looked at render a
//   silent unit with any tail.
// - Second MIDI input: with `remoteInput` in plugin.json the unit has two
//   virtual MIDI cables. What arrives at cable 1 reaches the editor with its
//   sample position, never the graph. A unit cannot tell the host its name.
//
// The extension's principal class (AudAuv3ViewController) creates it.

#import <AudioToolbox/AudioToolbox.h>

NS_ASSUME_NONNULL_BEGIN

// #############################################################################
@interface AudAuv3AudioUnit : AUAudioUnit

// .............................................................................
// [main] An editor of the protocol version `version` shows its view: from now on
// it hears the transport and may use the graph, from version 5 on it hears the
// second MIDI input and what its MIDI lost, and from version 7 on which audio
// inputs the host has enabled. `send` gets each message as JSON
// text, on a thread of the unit, until -disconnectEditor.
- (void)connectEditorOfVersion:(NSInteger)version send:(void (^)(const char* json))send;

// .............................................................................
// [main] The editor went: what it left waiting is dropped, then the notes it
// holds end.
- (void)disconnectEditor;

// .............................................................................
// [main] A message `graph` of the connected editor.
- (void)editorGraph:(NSDictionary<NSString*, id>*)message;

// .............................................................................
// [main] Plays the MIDI 1.0 channel voice messages in `bytes` with the next
// block, or at the sample position `position` of the graph; with `hostOnly`
// they go to the host's MIDI output only, with a `port` from 1 on only to that
// further output, where a `source` plays by its rules (EditorMidi). NO when some
// were refused: the queue is full because no block renders, the time is too far
// ahead, or the unit has no such output.
- (BOOL)playEditorBytes:(NSData*)bytes
                     at:(nullable NSNumber*)position
               hostOnly:(BOOL)hostOnly
                   port:(uint32_t)port
                 source:(nullable NSNumber*)source;

// .............................................................................
// [main] Says on which channels of the output `port` a note on of a tone that
// sounds strikes it again when several sources play it, bit n for channel
// n + 1. NO for an output the unit does not have.
- (BOOL)setRetriggerOfPort:(uint32_t)port channels:(uint16_t)channels;

// .............................................................................
// [main] The editor names the outputs behind "MIDI Out", all of them, the first
// is output 1; a list of another length is refused. A change notifies the
// observers of MIDIOutputNames, fullState and fullStateForDocument once.
- (void)namePorts:(NSArray<NSString*>*)names;

// .............................................................................
// The number of MIDI outputs behind "MIDI Out".
@property(nonatomic, readonly) NSUInteger midiPorts;

// .............................................................................
// Whether the unit has a second MIDI input, at the virtual cable 1.
@property(nonatomic, readonly) BOOL hasRemoteInput;

// .............................................................................
// The number of audio inputs: 0 for the instrument, which no host gives audio.
@property(nonatomic, readonly) NSUInteger audioInputs;

// .............................................................................
// The audio inputs the host has enabled, from 1.
@property(nonatomic, readonly) NSArray<NSNumber*>* audioInputsOn;

// .............................................................................
// [main] The settings of the editor as the editor wrote them; kept with the
// host's project in fullState. A change notifies the observers of fullState
// and fullStateForDocument; settings longer than kMaxEditorSettings bytes
// are refused.
@property(nonatomic, copy) NSString* editorSettings;

// .............................................................................
// The ids of the presets in presets.json, in the order of the factory
// presets.
@property(nonatomic, readonly) NSArray<NSString*>* presetIds;

// .............................................................................
// The index of the preset that plays; KVO-observable on the main thread.
@property(nonatomic, readonly) NSInteger presetIndex;

// .............................................................................
// [main] Chooses the preset at `index`, as the host's preset menu does.
- (void)selectPreset:(NSInteger)index;

@end

NS_ASSUME_NONNULL_END
