// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

// The test host of the AUv3 shell (ticket 64), as Logic Pro loads a unit:
// it finds the component, loads it out of process and checks the preset
// parameter and the factory presets, every preset sounding offline with a
// note on each of the MIDI channels 1 to 4, the state round trip with a
// moved control, two instances side by side, the time of realtime blocks
// and the editor's view. One JSON line per check on stdout; the exit code
// is 1 when one fails.
//
//   aud_auv3_host <type> <subtype> <manufacturer> [--presets n]
//     [--editor seconds] [--snapshot <png>] [--tap x,y] [--play seconds]
//     [--graph [--app-group <id>]] [--input] [--inputs] [--ports [--lists]] [--trial]
//
// --trial runs only the checks of a unit of test/trial. Of the instrument: the names of
// its MIDI outputs, a note at every output, other names, and an event at each of its
// cables. Of the music effect: the names of its audio inputs, the level of those that are
// switched on, and the frames after which its note comes back at one of them.
//
// --graph runs only the checks of a graph that changes: the example's editor
// builds a voice while blocks of 128 frames render at the pace of the clock,
// and another instance plays the state without an editor.
//
// --ports runs only the checks of the MIDI outputs behind "MIDI Out" and of the second
// MIDI input, on a unit that has them: the example's editor names the outputs and
// plays at them, and answers what the host sends to the cable of the second input.
// With --lists the host speaks in MIDI event lists, both ways, instead of bytes.
//
// --input runs only the checks of the one audio input, on a music effect (aumf).
//
// --inputs runs only the checks of sixteen audio inputs, on the unit of
// test/host/inputs: as an instrument it has none. As a music effect each is heard at a
// level of its own, all but the first only while they are enabled, and the editor hears
// which are, one of version 6 nothing of it. A project saved with one input plays.
//
// --play renders blocks of 128 frames at the pace of the clock, as a host
// plays live, with a new note every 120 ms over five octaves, and counts
// the gaps: runs of 64 or more silent frames while notes sound.
//
// --tap clicks into the open editor at the fractions x and y of its width
// and height (from the top) and renders a second without notes of the
// host: what sounds came from the editor. The click is a system event:
// the editor's remote view ignores events a host makes for its own
// window. It needs the Accessibility permission of the app responsible
// for the process that starts the host, and takes a snapshot while the
// button is down when --snapshot is given.

import AVFoundation
import AppKit
import CoreAudioKit

func fourCC(_ s: String) -> FourCharCode {
  s.utf8.reduce(0) { ($0 << 8) | FourCharCode($1) }
}

var failed = false

func report(_ check: String, _ ok: Bool, _ fields: [String: Any] = [:]) {
  var all = fields
  all["check"] = check
  all["ok"] = ok
  if !ok { failed = true }
  let data = try! JSONSerialization.data(withJSONObject: all, options: [.sortedKeys])
  print(String(data: data, encoding: .utf8)!)
  fflush(stdout)
}

func wait(_ seconds: Double, until done: () -> Bool) {
  let start = Date()
  while !done() && Date().timeIntervalSince(start) < seconds {
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
  }
}

let arguments = CommandLine.arguments
guard arguments.count >= 4 else {
  print("usage: aud_auv3_host <type> <subtype> <manufacturer> [--presets n] [--editor s]")
  exit(2)
}
func option(_ name: String) -> Double? {
  guard let at = arguments.firstIndex(of: name), at + 1 < arguments.count else { return nil }
  return Double(arguments[at + 1])
}
let presetLimit = Int(option("--presets") ?? 1000)
let editorSeconds = option("--editor") ?? 1
// A PNG of the editor's window, taken after editorSeconds.
let snapshot: String? = arguments.firstIndex(of: "--snapshot").flatMap {
  $0 + 1 < arguments.count ? arguments[$0 + 1] : nil
}
let tap: (Double, Double)? = arguments.firstIndex(of: "--tap").flatMap { at in
  guard at + 1 < arguments.count else { return nil }
  let parts = arguments[at + 1].split(separator: ",").compactMap { Double($0) }
  return parts.count == 2 ? (parts[0], parts[1]) : nil
}
let playSeconds = option("--play")

let description = AudioComponentDescription(
  componentType: fourCC(arguments[1]), componentSubType: fourCC(arguments[2]),
  componentManufacturer: fourCC(arguments[3]), componentFlags: 0, componentFlagsMask: 0)

NSApplication.shared.setActivationPolicy(.accessory)

// .............................................................................
// Find and load

var components: [AVAudioUnitComponent] = []
wait(15) {
  components = AVAudioUnitComponentManager.shared().components(matching: description)
  return !components.isEmpty
}
report("find", !components.isEmpty, ["names": components.map { $0.name }])
if components.isEmpty { exit(1) }

func load() -> (AVAudioUnit?, Double) {
  var unit: AVAudioUnit?
  var done = false
  let start = Date()
  AVAudioUnit.instantiate(with: description, options: .loadOutOfProcess) { au, error in
    unit = au
    done = true
    if let error { print("load error: \(error)") }
  }
  wait(15) { done }
  return (unit, Date().timeIntervalSince(start) * 1000)
}

let (loaded, loadMs) = load()
report("load", loaded != nil, ["ms": loadMs])
guard let unit = loaded else { exit(1) }
let au = unit.auAudioUnit

// .............................................................................
// The changed graph, and the input

// The state of the shell in a full state, as JSON.
func shellState(_ state: [String: Any]?) -> [String: Any] {
  guard let text = state?["aud_state"] as? String,
        let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
  else { return [:] }
  return json
}

func note(_ au: AUAudioUnit, _ pitch: UInt8, on: Bool) {
  au.scheduleMIDIEventBlock?(AUEventSampleTimeImmediate, 0, 3, [on ? 0x90 : 0x80, pitch, on ? 100 : 0])
}

// Renders a note of an instance offline, after one that sets the gates of its
// oscillators.
func take(_ unit: AVAudioUnit) throws -> [Float] {
  unit.auAudioUnit.isRenderingOffline = true
  var samples: [Float] = []
  for round in 0..<2 {
    let renderer = try Renderer([unit], frames: 480)
    note(unit.auAudioUnit, 60, on: true)
    for block in 0..<150 {
      if block == 50 { note(unit.auAudioUnit, 60, on: false) }
      _ = try renderer.render(1, frames: 480)
      if round == 1 {
        let left = renderer.buffer.floatChannelData![0]
        samples.append(contentsOf: UnsafeBufferPointer(start: left, count: 480))
      }
    }
    renderer.close()
  }
  return samples
}

// Renders blocks of 128 frames at the pace of the clock on a thread of its own, as a
// host plays live, and keeps the left channel.
final class Live {
  static let frames = 128
  private let renderer: Renderer
  private let before: (Int64) -> Void
  private let lock = NSLock()
  private let ended = DispatchSemaphore(value: 0)
  private var isOver = false
  // Valid after stop().
  private(set) var samples: [Float] = []
  private(set) var failedBlocks = 0

  // `before` runs on that thread before each block, with the sample time it starts at.
  init(_ unit: AVAudioUnit, before: @escaping (Int64) -> Void = { _ in }) throws {
    renderer = try Renderer([unit], frames: AVAudioFrameCount(Live.frames), mode: .realtime)
    self.before = before
    samples.reserveCapacity(48000 * 40)
    let thread = Thread { self.run() }
    thread.qualityOfService = .userInteractive
    thread.start()
  }

  private func run() {
    let blockNs = UInt64(Double(Live.frames) / 48000 * 1e9)
    var next = DispatchTime.now().uptimeNanoseconds
    while true {
      lock.lock()
      let over = isOver
      lock.unlock()
      if over { break }
      before(Int64(renderer.engine.manualRenderingSampleTime))
      if !renderer.renderLive(AVAudioFrameCount(Live.frames)) { failedBlocks += 1 }
      let left = renderer.buffer.floatChannelData![0]
      samples.append(contentsOf: UnsafeBufferPointer(start: left, count: Live.frames))
      next += blockNs
      let now = DispatchTime.now().uptimeNanoseconds
      if next > now { usleep(useconds_t((next - now) / 1000)) }
    }
    ended.signal()
  }

  func stop() {
    lock.lock()
    isOver = true
    lock.unlock()
    ended.wait()
    renderer.close()
  }

  // The peak between two frames of what was rendered; -1 beyond it.
  func peak(_ from: Int, _ to: Int) -> Float {
    guard from >= 0, to <= samples.count, from < to else { return -1 }
    return samples[from..<to].map { abs($0) }.max() ?? -1
  }
}

// Restores the state of the unit with other settings of its editor.
func setEditorSettings(_ settings: String) throws {
  var full = au.fullState ?? [:]
  var shell = shellState(full)
  shell["editor"] = settings
  let text = try JSONSerialization.data(withJSONObject: shell)
  full["aud_state"] = String(data: text, encoding: .utf8)!
  au.fullState = full
}

// Shows the editor in a window until it left what it saw as its settings, and
// for `rest` seconds more. Runs `before` and closes the window. Hands `meanwhile` what
// the editor left until then, again and again.
func askEditor(rest: Double, meanwhile: ([String: Any]) -> Void = { _ in },
               before: () -> Void = {}) -> [String: Any] {
  var controller: NSViewController?
  au.requestViewController { controller = $0 }
  wait(10) { controller != nil }
  let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 640, height: 400),
                        styleMask: [.titled], backing: .buffered, defer: false)
  if let controller { window.contentViewController = controller }
  window.orderFrontRegardless()
  var seen: [String: Any] = [:]
  wait(30) {
    let left = shellState(au.fullState)["editor"] as? String ?? ""
    seen = (try? JSONSerialization.jsonObject(with: Data(left.utf8))) as? [String: Any] ?? [:]
    meanwhile(seen)
    return seen["done"] != nil
  }
  wait(rest) { false }
  before()
  window.contentViewController = nil
  window.close()
  return seen
}

func checkGraph() throws {
  // The settings ask the editor for the changes.
  let group = arguments.firstIndex(of: "--app-group").flatMap {
    $0 + 1 < arguments.count ? arguments[$0 + 1] : nil
  } ?? ""
  try setEditorSettings("aud-graph-check:" + group)

  let lock = NSLock()
  var sent: [(time: Int64, pitch: UInt8, on: Bool)] = []
  au.midiOutputEventBlock = { time, _, length, bytes in
    if length == 3 {
      lock.lock()
      sent.append((time, bytes[1], bytes[0] & 0xF0 == 0x90))
      lock.unlock()
    }
    return noErr
  }
  let live = try Live(unit)
  var state: [String: Any]?
  let seen = askEditor(rest: 1.5) {
    live.stop()
    state = au.fullState
  }
  report("graphEditor", seen["done"] != nil && seen["error"] == nil
           && seen["adoptedMs"] != nil && live.failedBlocks == 0, seen)

  // The host's sample times and the graph's positions may start apart; the
  // distances are exact.
  let times = sent.map { $0.time - (sent.first?.time ?? 0) }
  report("timedNotes",
         times == [0, 4800, 9600, 14400] && sent.map { $0.pitch } == [64, 64, 65, 65]
           && sent.map { $0.on } == [true, false, true, false],
         ["times": times, "pitches": sent.map { Int($0.pitch) }])
  // The first note is heard, the one for the host only is not.
  let start = Int(sent.first?.time ?? 0)
  let heard = live.peak(start + 960, start + 4320)
  let unheard = live.peak(start + 10080, start + 14400)
  report("hostOnlyNote", heard > 0.02 && unheard >= 0 && unheard < 1e-4,
         ["heard": heard, "unheard": unheard])
  // The parameter the host shows followed the edit.
  let volume = au.parameterTree?.allParameters.first { $0.identifier == "out_master" }?.value ?? -1
  let nodes = (shellState(state)["document"] as? [String: Any])?["nodes"] as? [[String: Any]] ?? []
  report("hostHears", abs(volume - 0.25) < 1e-6 && nodes.count == 5,
         ["volume": volume, "nodes": nodes.count])

  // What the editor added for itself is not in the state, and the next editor
  // does not find it.
  let during = seen["nodes"] as? [String] ?? []
  wait(1) { false }
  try setEditorSettings("aud-nodes-check")
  let after = askEditor(rest: 0)["nodes"] as? [String] ?? []
  report("temporaryNode",
         during.contains("only-tried") && after.count == 5 && !after.contains("only-tried")
           && !nodes.contains { $0["id"] as? String == "only-tried" },
         ["during": during, "after": after])

  // App, editor and unit see one file, and the state names its place only.
  if !group.isEmpty {
    let assets = (shellState(state)["document"] as? [String: Any])?["assets"] as? [[String: Any]] ?? []
    let path = assets.first?["path"] as? String ?? ""
    report("shared", seen["shared"] as? String == "from the app" && path == "shared:shared-check.txt",
           ["read": seen["shared"] ?? "", "asset": path])
  }

  // Without an editor two other instances play the state, and as this one.
  guard let one = load().0, let two = load().0 else {
    report("graphState", false)
    return
  }
  one.auAudioUnit.fullState = state
  two.auAudioUnit.fullState = one.auAudioUnit.fullState
  wait(1) { false }
  let a = try take(unit)
  let b = try take(one)
  let c = try take(two)
  func apart(_ x: [Float], _ y: [Float]) -> Float {
    zip(x, y).map { abs($0 - $1) }.max() ?? 1
  }
  report("graphState", apart(a, b) == 0 && apart(b, c) == 0 && (b.map { abs($0) }.max() ?? 0) > 0.02,
         ["furthest": max(apart(a, b), apart(b, c)), "schema": shellState(state)["schema"] ?? 0])

  // A graph this version cannot load, like one with a missing file: the rest of
  // the state counts, and the project saved again still has the graph.
  var strange = state ?? [:]
  let known = strange["aud_state"] as? String ?? ""
  let unknown = known.replacingOccurrences(of: "aud.graph.note_map", with: "aud.graph.no_such")
  strange["aud_state"] = unknown
  two.auAudioUnit.fullState = strange
  wait(1) { false }
  let kept = shellState(two.auAudioUnit.fullState)
  let expected = shellState(strange)
  let left = two.auAudioUnit.parameterTree?.allParameters
    .first { $0.identifier == "out_master" }?.value ?? -1
  report("projectKept",
         unknown != known && abs(left - 0.25) < 1e-6
           && NSDictionary(dictionary: kept).isEqual(to: expected),
         ["volume": left])
}

// A MIDI message that left the unit, or that the host sent to it.
struct Midi: Equatable {
  var time: Int64
  var cable: Int
  var bytes: [UInt8]
}

// What `au` sends, each message handed to `take` on the audio thread: as bytes, or for
// a host that takes event lists only.
func listen(_ au: AUAudioUnit, lists: Bool, take: @escaping (Midi) -> Void) {
  guard lists else {
    au.midiOutputEventBlock = { time, cable, length, bytes in
      take(Midi(time: time, cable: Int(cable), bytes: Array(UnsafeBufferPointer(start: bytes, count: length))))
      return noErr
    }
    return
  }
  au.hostMIDIProtocol = ._1_0
  au.midiOutputEventListBlock = { time, cable, list in
    for packet in list.unsafeSequence() {
      // MIDI 1.0 channel voice messages, a word each.
      let word = packet.pointee.words.0
      let status = UInt8(word >> 16 & 0xFF)
      let bytes = [status, UInt8(word >> 8 & 0xFF), UInt8(word & 0xFF)]
      let hasTwoBytes = [0xC0, 0xD0].contains(status & 0xF0)
      take(Midi(time: time, cable: Int(cable), bytes: hasTwoBytes ? Array(bytes.prefix(2)) : bytes))
    }
    return noErr
  }
}

// Sends MIDI 1.0 messages to `au`, as bytes or as event lists.
func sender(_ au: AUAudioUnit, lists: Bool) -> (Int64, UInt8, [UInt8]) -> Void {
  guard lists else {
    let send = au.scheduleMIDIEventBlock!
    return { time, cable, bytes in send(time, cable, bytes.count, bytes) }
  }
  let send = au.scheduleMIDIEventListBlock!
  return { time, cable, bytes in
    let last = bytes.count > 2 ? UInt32(bytes[2]) : 0
    var word = 0x2000_0000 | UInt32(bytes[0]) << 16 | UInt32(bytes[1]) << 8 | last
    var list = MIDIEventList()
    let packet = MIDIEventListInit(&list, ._1_0)
    _ = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, packet, 0, 1, &word)
    _ = send(time, cable, &list)
  }
}

// The messages the host sends to the second input: notes, controllers, the pressure
// and the bends of all 16 channels, each another one.
func remoteMessage(_ i: Int) -> [UInt8] {
  let value = UInt8(i % 128)
  let channel = UInt8(i / 5 % 16)
  switch i % 5 {
  case 0: return [0x90 | channel, UInt8(i / 5 + 20), 100]
  case 1: return [0x80 | channel, UInt8(i / 5 + 20), 0]
  case 2: return [0xB0 | channel, 11, value]
  case 3: return [0xD0 | channel, value]
  default: return [0xE0 | channel, value, 64]
  }
}

// Whether all numbers are one and the same, and this number.
func only(_ numbers: [Int64]) -> (Bool, Int64) {
  (Set(numbers).count == 1, numbers.first ?? -1)
}

func portNames(_ state: [String: Any]?) -> [String]? {
  shellState(state)["ports"] as? [String]
}

func checkPorts() throws {
  let remoteMessages = 200
  let echoFrames: Int64 = 9600
  let defaults = (1...64).map { String(format: "Port %02d", $0) }
  let given = (1...64).map { $0 == 33 ? "Bässe 🎹" : "Out \($0)" }
  report("portList", au.midiOutputNames == ["MIDI Out"] + defaults && au.virtualMIDICableCount == 2,
         ["outputs": au.midiOutputNames.count, "cables": au.virtualMIDICableCount])
  let unnamed = au.fullState
  report("portStateUnnamed", portNames(unnamed) == nil && unnamed?["aud_state"] is String)

  var told = 0
  let observer = au.observe(\.midiOutputNames) { _, _ in told += 1 }
  defer { observer.invalidate() }

  let lock = NSLock()
  var sent: [Midi] = []
  let lists = arguments.contains("--lists")
  listen(au, lists: lists) { message in
    lock.lock()
    sent.append(message)
    lock.unlock()
  }
  // On the audio thread: a note at "MIDI In" that sets the gate of the oscillator, then,
  // once the last output ended its note, the messages to the second input, one every
  // eighth block, and a note at "MIDI In" among them.
  var remote: [Midi] = []
  var block = 0
  var isRemoteOn = false
  var inNote: Int64 = -1
  let send = sender(au, lists: lists)
  let live = try Live(unit) { start in
    block += 1
    if block == 2 { send(AUEventSampleTimeImmediate, 0, [0x90, 61, 100]) }
    if block == 40 { send(AUEventSampleTimeImmediate, 0, [0x80, 61, 0]) }
    if !isRemoteOn {
      lock.lock()
      isRemoteOn = sent.contains { $0.cable == 64 && $0.bytes[0] & 0xF0 == 0x80 }
      lock.unlock()
    }
    guard isRemoteOn, remote.count < remoteMessages, block % 8 == 0 else { return }
    let offset = Int64(remote.count * 37 % Live.frames)
    let bytes = remoteMessage(remote.count)
    send(AUEventSampleTimeImmediate + offset, 1, bytes)
    remote.append(Midi(time: start + offset, cable: 1, bytes: bytes))
    if remote.count == 100 {
      inNote = start
      send(AUEventSampleTimeImmediate, 0, [0x90, 61, 100])
    }
    if remote.count == 110 { send(AUEventSampleTimeImmediate, 0, [0x80, 61, 0]) }
  }
  try setEditorSettings("aud-port-check")
  let seen = askEditor(rest: 0.5)
  // The view is closed: the notes the editor holds end.
  wait(0.5) { false }
  live.stop()
  let state = au.fullState
  lock.lock()
  let all = sent
  lock.unlock()
  func at(_ cable: Int, _ matches: ([UInt8]) -> Bool) -> [Midi] {
    all.filter { $0.cable == cable && matches($0.bytes) }
  }
  report("portEditor", seen["done"] != nil && seen["error"] == nil && live.failedBlocks == 0
           && seen["midiPorts"] as? Int == 64 && seen["hasRemoteInput"] as? Bool == true
           && seen["mergesSources"] as? Bool == true && seen["editorStays"] as? Bool == false,
         seen.filter { $0.key != "remoteAt" })
  report("portNames", au.midiOutputNames == ["MIDI Out"] + given && told == 1,
         ["told": told, "at33": au.midiOutputNames[33]])

  // Each message at its output and its frame, and nowhere else.
  let first = at(1) { $0 == [0x90, 60, 100] }.first?.time ?? -1
  let inPlace = (1...64).filter { port in
    let channel = UInt8((port - 1) % 16)
    let on = first + Int64(port - 1)
    return at(port) { $0[0] & 0x0F == channel && ($0[1] == 60 || $0[1] == 7 || $0[0] & 0xF0 == 0xD0 || $0 == [0xE0 | channel, 0, 96]) }
      .filter { $0.time < first + 24100 } == [
        Midi(time: on, cable: port, bytes: [0x90 | channel, 60, 100]),
        Midi(time: on, cable: port, bytes: [0xB0 | channel, 7, 100]),
        Midi(time: on, cable: port, bytes: [0xD0 | channel, 50]),
        Midi(time: on, cable: port, bytes: [0xE0 | channel, 0, 96]),
        Midi(time: on + 24000, cable: port, bytes: [0x80 | channel, 60, 0]),
      ]
  }
  report("portNotes", first > 0 && inPlace.count == 64 && at(0) { _ in true }.isEmpty
           && all.allSatisfy { $0.bytes[1] != 99 || $0.bytes[0] & 0xF0 != 0x90 },
         ["outputs": inPlace.count, "has33": inPlace.contains(33), "has64": inPlace.contains(64),
          "atMidiOut": at(0) { _ in true }.count])

  // The second input: each message reached the editor with its position and came back
  // at the frame it named; none played in the graph, and the note at "MIDI In" only there.
  let isEcho = { (bytes: [UInt8]) in remote.contains { $0.bytes == bytes } }
  let firstRemote = remote.first?.time ?? 0
  let echoes = at(1, isEcho).filter { $0.time > firstRemote + echoFrames - 4800 }
  let positions = (seen["remoteAt"] as? [Int] ?? []).map { Int64($0) }
  let isComplete = echoes.map { $0.bytes } == remote.map { $0.bytes } && positions.count == remote.count
  let (isOnTime, late) = only(zip(echoes, remote).map { $0.time - $1.time - echoFrames })
  let (isPlaced, shift) = only(zip(positions, remote).map { $0 - $1.time })
  report("remote", isComplete && isOnTime && late == 0 && isPlaced
           && seen["late"] as? Int == 0 && seen["arrived"] as? Int == remoteMessages
           && seen["remoteLost"] as? Int == 0,
         ["sent": remote.count, "answered": echoes.count, "behind": late, "positionShift": shift])
  let way = zip(at(2, isEcho).filter { $0.time >= firstRemote }, remote).map { $0.time - $1.time }.sorted()
  report("remoteWay", way.count == remoteMessages && (way.last ?? 48000) < echoFrames,
         ["medianFrames": way.isEmpty ? -1 : way[way.count / 2], "longestFrames": way.last ?? -1])
  let note = Int(inNote)
  let silence = live.peak(40 * Live.frames + 24000, note)
  let sound = live.peak(note + 960, note + 4800)
  let end = live.peak(note + 48000, live.samples.count)
  report("remoteSilent", silence >= 0 && silence < 1e-4 && sound > 0.02 && end >= 0 && end < 1e-4,
         ["atTheSecondInput": silence, "atMidiIn": sound, "after": end])

  // One tone of two sources, as the output's rules say: 7 drops the second note on, 8
  // strikes the tone again, 9 was told no sources.
  func tone(_ port: Int) -> [[Int]] {
    let events = at(port) { $0[0] & 0x0F == 2 && $0[1] == 61 && $0[0] & 0xF0 <= 0x90 }
      .filter { $0.time > firstRemote }
    let start = events.first?.time ?? 0
    return events.map { [Int($0.time - start), Int($0.bytes[0] & 0xF0), Int($0.bytes[2])] }
  }
  let tones = [7, 8, 9].map(tone)
  report("portMerge", tones.map { $0.map { [$0[0], $0[1]] } } == [
    [[0, 0x90], [300, 0x80]],
    [[0, 0x90], [100, 0x80], [100, 0x90], [300, 0x80]],
    [[0, 0x90], [100, 0x90], [200, 0x80], [300, 0x80]],
  ], ["tones": tones])

  // 64 outputs take 100 timed controllers each, all within two blocks. The host's buffer
  // has no room for so many: the rest comes with the next blocks, in its order, and
  // counts as late.
  let isRoom = { (bytes: [UInt8]) in bytes[0] & 0xF0 == 0xB0 && bytes[1] == 1 }
  let lastEcho = echoes.last?.time ?? 0
  let rooms = (1...64).map { port in at(port, isRoom).filter { $0.time > lastEcho } }
  let roomStart = rooms.first?.first?.time ?? 0
  let isFull = rooms.allSatisfy { room in
    room.map { $0.bytes[2] } == (0..<100).map { UInt8($0) }
      && zip(room, room.dropFirst()).allSatisfy { $0.time <= $1.time }
  }
  let perBlock = Dictionary(grouping: rooms.joined(), by: { $0.time / Int64(Live.frames) })
  let roomEnd = rooms.joined().map { $0.time }.max() ?? 0
  report("portRoom", isFull && seen["refused"] as? Int == 1
           && (seen["overflowed"] as? Int ?? 0) > 1000,
         ["controllers": rooms.map { $0.count }.reduce(0, +), "refused": seen["refused"] ?? -1,
          "mostPerBlock": perBlock.map { $0.value.count }.max() ?? 0, "frames": roomEnd - roomStart,
          "beyond": seen["overflowed"] ?? -1])

  let held = (0...64).filter { port in
    let notes = at(port) { $0[1] == 70 && $0[0] & 0xF0 <= 0x90 }.map { $0.bytes[0] }
    return notes == [0x90, 0x80]
  }
  report("portHeld", held == [1, 33, 64], ["ended": held])

  // A state without an editor: the names are back, and a host that asked before hears
  // of them once. The state of an instance nobody named brings the defaults back.
  guard let other = load().0?.auAudioUnit else {
    report("portState", false)
    return
  }
  let before = other.midiOutputNames
  var heard = 0
  let otherObserver = other.observe(\.midiOutputNames) { _, _ in heard += 1 }
  defer { otherObserver.invalidate() }
  other.fullState = state
  wait(3) { heard > 0 }
  wait(0.3) { false }
  let after = other.midiOutputNames
  let once = heard
  other.fullState = state
  wait(0.5) { false }
  let again = heard
  let isSaved = portNames(other.fullState) == given
  other.fullState = unnamed
  wait(3) { heard > again }
  report("portState", before == ["MIDI Out"] + defaults && after == ["MIDI Out"] + given && once == 1
           && again == 1 && isSaved && heard == 2 && other.midiOutputNames == ["MIDI Out"] + defaults
           && portNames(other.fullState) == nil,
         ["told": [once, again, heard], "second": after.dropFirst().first ?? ""])

  // Fewer names than outputs, and an empty one: the others keep their default.
  var strange = state ?? [:]
  var shell = shellState(state)
  shell["ports"] = ["A", "", "C"]
  strange["aud_state"] = String(data: try JSONSerialization.data(withJSONObject: shell), encoding: .utf8)!
  other.fullState = strange
  wait(3) { heard > 2 }
  report("portStateShort", other.midiOutputNames == ["MIDI Out", "A", "Port 02", "C"] + defaults.dropFirst(3),
         ["fourth": other.midiOutputNames[4]])
}

func checkInput() throws {
  let engine = AVAudioEngine()
  let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
  var frame = 0
  let sine = AVAudioSourceNode(format: format) { _, _, count, list in
    let buffers = UnsafeMutableAudioBufferListPointer(list)
    for i in 0..<Int(count) {
      let value = Float(0.25 * sin(2 * Double.pi * 440 * Double(frame + i) / 48000))
      for buffer in buffers { buffer.mData!.assumingMemoryBound(to: Float.self)[i] = value }
    }
    frame += Int(count)
    return noErr
  }
  engine.attach(sine)
  engine.attach(unit)
  engine.connect(sine, to: unit, format: format)
  engine.connect(unit, to: engine.mainMixerNode, format: format)
  try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 480)
  // The oscillator of the example sounds until its first note.
  try engine.start()
  let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 480)!
  note(au, 60, on: true)
  for _ in 0..<20 { _ = try engine.renderOffline(480, to: buffer) }
  note(au, 60, on: false)
  for _ in 0..<200 { _ = try engine.renderOffline(480, to: buffer) }
  // At half the volume of the example.
  let begin = Int(engine.manualRenderingSampleTime)
  _ = try engine.renderOffline(480, to: buffer)
  let left = buffer.floatChannelData![0]
  var furthest: Float = 0
  for i in 0..<480 {
    let expected = Float(0.125 * sin(2 * Double.pi * 440 * Double(begin + i) / 48000))
    furthest = max(furthest, abs(left[i] - expected))
  }
  engine.stop()
  report("input", au.inputBusses.count == 1 && au.inputBusses[0].name == "Input" && furthest < 1e-4,
         ["furthest": furthest, "inputs": au.inputBusses.count,
          "name": au.inputBusses[0].name ?? ""])
  // The editor hears that the host uses it.
  try setEditorSettings("aud-input-check")
  let seen = askEditor(rest: 0)
  report("inputEditor", seen["audioInputs"] as? Int == 1 && seen["audioInputsOn"] as? [Int] == [1]
           && seen["heard"] as? [[Int]] == [[1]], seen)
}

// A host of the bare unit, which feeds its audio inputs: blocks one after the other as
// fast as they come, each input filled by `feed` with the samples of a frame, null for
// one without audio.
final class InputHost {
  typealias Feed = (_ input: Int, _ frame: Int64) -> (Float, Float)?
  let au: AUAudioUnit
  let frames: AUAudioFrameCount
  private let render: AURenderBlock
  private let output: AVAudioPCMBuffer
  private(set) var position: Int64 = 0
  // The inputs the unit pulled, from 1, and both channels it gave.
  private(set) var pulled: Set<Int> = []
  private(set) var samples: [(Float, Float)] = []
  private(set) var failedBlocks = 0

  // Switches the inputs `on` on, from 1, and the others off.
  init(_ au: AUAudioUnit, on: Set<Int>, frames: AUAudioFrameCount = 480) throws {
    self.au = au
    self.frames = frames
    let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
    au.maximumFramesToRender = frames
    try au.outputBusses[0].setFormat(format)
    for input in 1...au.inputBusses.count {
      let bus = au.inputBusses[input - 1]
      if on.contains(input) { try bus.setFormat(format) }
      bus.isEnabled = on.contains(input)
    }
    try au.allocateRenderResources()
    render = au.renderBlock
    output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
    output.frameLength = frames
  }

  func run(_ blocks: Int, feed: @escaping Feed) {
    for _ in 0..<blocks {
      var flags: AudioUnitRenderActionFlags = []
      var stamp = AudioTimeStamp()
      stamp.mFlags = .sampleTimeValid
      stamp.mSampleTime = Double(position)
      let start = position
      let status = render(&flags, &stamp, frames, 0, output.mutableAudioBufferList) {
        [self] _, _, count, input, list in
        pulled.insert(input + 1)
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        for i in 0..<Int(count) {
          guard let (left, right) = feed(input + 1, start + Int64(i)) else {
            return kAudioUnitErr_NoConnection
          }
          for (c, buffer) in buffers.enumerated() {
            buffer.mData?.assumingMemoryBound(to: Float.self)[i] = c == 0 ? left : right
          }
        }
        return noErr
      }
      if status != noErr { failedBlocks += 1 }
      let (left, right) = (output.floatChannelData![0], output.floatChannelData![1])
      for i in 0..<Int(frames) { samples.append((left[i], right[i])) }
      position += Int64(frames)
    }
  }

  func close() { au.deallocateRenderResources() }
}

func inputNames(_ count: Int) -> [String] {
  (1...count).map { String(format: "Input %02d", $0) }
}

// Sixteen inputs, each through a gain of its own: a sixteenth of its number.
func checkInputs() throws {
  let count = 16
  try setEditorSettings("aud-input-check")
  guard description.componentType == kAudioUnitType_MusicEffect else {
    let seen = askEditor(rest: 0)
    report("inputsOfInstrument", au.inputBusses.count == 0 && seen["audioInputs"] as? Int == 0
             && (seen["heard"] as? [[Int]])?.isEmpty == true, seen)
    return
  }
  let names = (0..<au.inputBusses.count).map { au.inputBusses[$0].name ?? "" }
  report("inputNames", names == inputNames(count), ["names": names])

  // Each input sounds in a slot of its own, left louder than right.
  let slot: Int64 = 4800
  let feed: InputHost.Feed = { input, frame in
    (frame % (slot * 16)) / slot == Int64(input - 1) ? (0.8, 0.4) : (0, 0)
  }
  let switchOn = { (on: Set<Int>) in
    for input in 1...count { au.inputBusses[input - 1].isEnabled = on.contains(input) }
    wait(0.3) { false }
  }
  // The largest distance of what came out from a frame on from what should, when only
  // the inputs `on` are heard.
  let distance = { (host: InputHost, from: Int, on: Set<Int>, gainOf: (Int) -> Float) -> Float in
    var furthest: Float = 0
    for frame in from..<host.samples.count {
      let input = frame % Int(slot * 16) / Int(slot) + 1
      let gain = on.contains(input) ? gainOf(input) : 0
      let (left, right) = host.samples[frame]
      furthest = max(furthest, abs(left - 0.8 * gain), abs(right - 0.4 * gain))
    }
    return furthest
  }
  let delivered = { (input: Int) in Float(input) / 16 }
  let round = Int(slot) * 16 / 480
  let all = Set(1...count)
  let host = try InputHost(au, on: all)
  host.run(round, feed: feed)
  let heard = distance(host, 0, all, delivered)
  report("inputBuses", heard < 1e-6 && host.pulled == all && host.failedBlocks == 0,
         ["furthest": heard, "pulled": host.pulled.count, "failed": host.failedBlocks])

  // Two of them, switched while the unit renders on; the host still has audio for all.
  // The first input is heard whether it is on or not.
  switchOn([2, 5])
  let start = host.samples.count
  host.run(round, feed: feed)
  let two = distance(host, start, [1, 2, 5], delivered)
  // None at all.
  switchOn([])
  let silent = host.samples.count
  host.run(round, feed: feed)
  let none = distance(host, silent, [1], delivered)
  report("inputsOff", two < 1e-6 && none < 1e-6 && host.failedBlocks == 0,
         ["twoOn": two, "noneOn": none, "failed": host.failedBlocks])

  // The editor hears what is on with its welcome, once more behind it, and then what
  // the host switched: sixteen switches in a row are one or two messages.
  switchOn([1, 3])
  var step = 0
  let seen = askEditor(rest: 0, meanwhile: { seen in
    let heard = seen["heard"] as? [[Int]] ?? []
    if step == 0 && heard.count == 1 {
      step = 1
      for input in 1...count { au.inputBusses[input - 1].isEnabled = true }
    } else if step == 1 && heard.last?.count == count {
      step = 2
      for input in 1...count { au.inputBusses[input - 1].isEnabled = [2, 5].contains(input) }
    } else if step == 2 && seen["old"] != nil {
      step = 3
      for input in 1...count { au.inputBusses[input - 1].isEnabled = input == 7 }
    }
  })
  let messages = seen["heard"] as? [[Int]] ?? []
  let isAll = messages.contains(Array(1...count))
  report("inputsEditor", seen["version"] as? Int == 7 && seen["audioInputs"] as? Int == count
           && seen["audioInputsOn"] as? [Int] == [1, 3] && messages.first == [1, 3] && isAll
           && messages.last == [2, 5] && messages.count <= 5, seen)
  // An editor of version 6 does not know the message and would end its connection.
  let old = seen["old"] as? [String: Int] ?? [:]
  report("inputsOldEditor", step == 3 && old["inputs"] == 0 && (old["transports"] ?? 0) > 0, old)
  host.close()

  // A project saved while the unit had one input: its graph plays, that input is the
  // first one, and the further ones are there.
  var shell = shellState(au.fullState)
  // A state with a graph.
  shell["schema"] = 2
  shell["document"] = [
    "schema": 1, "name": "one input", "inputChannels": [2], "outputChannels": [2],
    "nodes": ["low", "high"].map { id -> [String: Any] in
      ["id": id, "type": "aud.graph.mixer", "inputChannels": [Int](repeating: 2, count: 8),
       "outputChannels": [2],
       "preset": ["schema": 1, "type": "aud.graph.mixer", "params": ["gain0": 0.5]]]
    },
    "connections": [["from": "graph", "to": "low", "toBus": 0], ["from": "low", "to": "graph"],
                    ["from": "high", "to": "graph"]],
  ] as [String: Any]
  var full = au.fullState ?? [:]
  full["aud_state"] = String(data: try JSONSerialization.data(withJSONObject: shell), encoding: .utf8)!
  au.fullState = full
  wait(0.5) { false }
  let restored = try InputHost(au, on: all)
  // The gains of the restored graph glide to their values in the first blocks.
  restored.run(2 * round, feed: feed)
  let first = distance(restored, round * 480, [1]) { _ in 0.5 }
  restored.close()
  let settled = restored.samples.prefix(Int(slot)).lastIndex { abs($0.0 - 0.4) > 1e-6 } ?? 0
  let document = shellState(au.fullState)["document"] as? [String: Any] ?? [:]
  let channels = document["inputChannels"] as? [Int] ?? []
  report("inputsOldProject", first < 1e-6 && channels == [Int](repeating: 2, count: count),
         ["furthest": first, "inputs": channels.count, "settledAt": settled])
}

func checkInputTrial() throws {
  let names = (0..<au.inputBusses.count).map { au.inputBusses[$0].name ?? "" }
  let atFirst = (0..<au.inputBusses.count).filter { au.inputBusses[$0].isEnabled }.map { $0 + 1 }
  report("trialInputs", names == inputNames(16) && au.midiOutputNames == ["MIDI Out"],
         ["names": names, "enabledAtFirst": atFirst])

  // A tone at input 2, a quiet one at input 1, and at input 5 the note of the unit, which
  // comes back as a tone 1,200 frames later. Input 9 is on and gets nothing.
  let lock = NSLock()
  var notes: [Int64] = []
  au.midiOutputEventBlock = { time, cable, length, bytes in
    if cable == 0 && length == 3 && bytes[0] == 0x90 {
      lock.lock()
      notes.append(time)
      lock.unlock()
    }
    return noErr
  }
  let host = try InputHost(au, on: [1, 2, 5, 9])
  host.run(250) { input, frame in  // 2.5 s
    switch input {
    case 1: return (0.01, 0.01)
    case 2: return (0.1, 0.1)
    case 5:
      lock.lock()
      defer { lock.unlock() }
      let isSounding = notes.contains { frame >= $0 + 1200 && frame < $0 + 6000 }
      return isSounding ? (0.5, 0.5) : (0, 0)
    default: return nil
    }
  }
  wait(1.5) { false }
  let parameters = au.parameterTree?.allParameters ?? []
  let value = { (identifier: String) -> Float in
    parameters.first { $0.identifier == identifier }?.value ?? -1000
  }
  let levels = (1...16).map { value("level\($0)") }
  let delays = (1...16).map { value("delay\($0)") }
  let isLevel = abs(levels[0] + 40) < 0.1 && abs(levels[1] + 20) < 0.1
    && levels.dropFirst(5).allSatisfy { $0 == -120 }
  report("trialLevels", isLevel && host.failedBlocks == 0,
         ["levels": levels, "pulled": host.pulled.sorted(), "failed": host.failedBlocks])
  report("trialDelay", delays[4] == 1200 && notes.count == 3 && delays[8] == -1,
         ["delays": delays, "notes": notes])
  host.close()
}

func checkTrial() throws {
  let names = ["MIDI Out"] + (1...64).map { "Port \($0)" }
  report("trialOutputs", au.midiOutputNames == names && au.virtualMIDICableCount == 2,
         ["outputs": au.midiOutputNames.count, "cables": au.virtualMIDICableCount])
  report("trialTail", au.tailTime == 86400, ["seconds": au.tailTime])

  let lock = NSLock()
  var pitches: [Int: Set<UInt8>] = [:]
  au.midiOutputEventBlock = { _, cable, length, bytes in
    if length == 3 && bytes[0] & 0xF0 == 0x90 {
      let pitch = bytes[1]
      lock.lock()
      pitches[Int(cable), default: []].insert(pitch)
      lock.unlock()
    }
    return noErr
  }
  let parameters = au.parameterTree?.allParameters ?? []
  func parameter(_ identifier: String) -> AUParameter? {
    parameters.first { $0.identifier == identifier }
  }
  parameter("notes")?.value = 1
  wait(0.5) { false }
  let renderer = try Renderer([unit], frames: 512, mode: .realtime)
  for _ in 0..<190 {  // 2 s
    _ = renderer.renderLive(512)
    usleep(1000)
  }
  wait(1) { false }
  lock.lock()
  let heard = pitches
  lock.unlock()
  report("trialNotes", heard.count == 65 && heard.allSatisfy { $0.value == [UInt8(35 + $0.key)] },
         ["outputs": heard.count])

  // Whether the new names are told across the process, as a host needs it.
  var told = 0
  let observer = au.observe(\.midiOutputNames) { _, _ in told += 1 }
  parameter("names")?.value = 1
  wait(3) { told > 0 }
  observer.invalidate()
  report("trialNames", au.midiOutputNames.count == 65 && au.midiOutputNames[1] == "Node 1",
         ["told": told, "second": au.midiOutputNames.dropFirst().first ?? ""])

  var cables: [Int] = []
  for cable: UInt8 in 0..<2 {
    au.scheduleMIDIEventBlock?(AUEventSampleTimeImmediate, cable, 3, [0x90, 60, 100])
    for _ in 0..<10 { _ = renderer.renderLive(512) }
    wait(0.5) { false }
    cables.append(Int(parameter("heard")?.value ?? -1) - 1)
  }
  renderer.close()
  report("trialCables", cables == [0, 1], ["heardAt": cables])
}

if arguments.contains("--trial") {
  do {
    if description.componentType == kAudioUnitType_MusicEffect {
      try checkInputTrial()
    } else {
      try checkTrial()
    }
  } catch { report("render", false, ["error": "\(error)"]) }
  exit(failed ? 1 : 0)
}

if ["--graph", "--input", "--inputs", "--ports"].contains(where: arguments.contains) {
  do {
    if arguments.contains("--ports") { try checkPorts() }
    if arguments.contains("--graph") { try checkGraph() }
    if arguments.contains("--input") { try checkInput() }
    if arguments.contains("--inputs") { try checkInputs() }
  } catch {
    report("render", false, ["error": "\(error)"])
  }
  exit(failed ? 1 : 0)
}

// .............................................................................
// Parameters and presets

let tree = au.parameterTree
let parameters = tree?.allParameters ?? []
let presetParameter = parameters.first { $0.identifier == "preset" }
let factory = au.factoryPresets ?? []
report("presets",
       !factory.isEmpty && presetParameter != nil
         && presetParameter?.valueStrings?.count == factory.count,
       ["factory": factory.map { $0.name },
        "parameters": parameters.map { $0.identifier }])

// The MIDI output a host offers as a MIDI source; the host's block takes
// what the unit sends - the editor's notes, none here. The base class names 0 virtual
// cables for a unit with the one input.
report("midiOutput", au.midiOutputNames == ["MIDI Out"] && au.virtualMIDICableCount == 0,
       ["names": au.midiOutputNames, "cables": au.virtualMIDICableCount])
au.midiOutputEventBlock = { _, _, _, _ in noErr }

// .............................................................................
// Offline rendering

final class Renderer {
  let engine = AVAudioEngine()
  let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
  let buffer: AVAudioPCMBuffer

  let units: [AVAudioUnit]

  // The engine sets its units to render offline in the mode .offline, so
  // that a unit's streams wait for the disk; .realtime keeps them live.
  init(_ units: [AVAudioUnit], frames: AVAudioFrameCount,
       mode: AVAudioEngineManualRenderingMode = .offline) throws {
    self.units = units
    for unit in units {
      engine.attach(unit)
      engine.connect(unit, to: engine.mainMixerNode, format: format)
    }
    try engine.enableManualRenderingMode(mode, format: format, maximumFrameCount: frames)
    try engine.start()
    buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: frames)!
  }

  // Renders a block in the mode .realtime.
  func renderLive(_ frames: AVAudioFrameCount) -> Bool {
    var status = noErr
    buffer.frameLength = frames
    return engine.manualRenderingBlock(frames, buffer.mutableAudioBufferList, &status) == .success
  }

  // Stops the engine and gives the units free for another one.
  func close() {
    engine.stop()
    for unit in units { engine.detach(unit) }
  }

  // Renders `blocks` blocks and returns the peak of the left channel.
  func render(_ blocks: Int, frames: AVAudioFrameCount) throws -> Float {
    var peak: Float = 0
    for _ in 0..<blocks {
      _ = try engine.renderOffline(frames, to: buffer)
      let left = buffer.floatChannelData![0]
      for i in 0..<Int(buffer.frameLength) { peak = max(peak, abs(left[i])) }
    }
    return peak
  }
}

func notes(_ au: AUAudioUnit, on: Bool) {
  guard let send = au.scheduleMIDIEventBlock else { return }
  for channel: UInt8 in 0..<4 {
    send(AUEventSampleTimeImmediate, 0, 3, [(on ? 0x90 : 0x80) | channel, 60, on ? 100 : 0])
  }
}

do {
  let renderer = try Renderer([unit], frames: 512)
  au.isRenderingOffline = true
  for (index, preset) in factory.prefix(presetLimit).enumerated() {
    au.currentPreset = preset
    wait(5) { Int(presetParameter?.value ?? -1) == index }
    notes(au, on: true)
    let peak = try renderer.render(94, frames: 512)  // 1 s
    notes(au, on: false)
    let tail = try renderer.render(94, frames: 512)
    report("preset", peak > 0.001 && peak <= 1.0,
           ["index": index, "name": preset.name, "peak": peak, "afterNoteOff": tail,
            "presetParameter": presetParameter?.value ?? -1])
  }

  // State: a preset, a parameter and a control, saved and restored.
  let graphParameter = parameters.first {
    $0.identifier != "preset" && !$0.identifier.hasPrefix("control_")
  }
  let control = parameters.first { $0.identifier.hasPrefix("control_") }
  let presetIndex = factory.count > 1 ? 1 : 0
  au.currentPreset = factory[presetIndex]
  wait(5) { Int(presetParameter?.value ?? -1) == presetIndex }
  let graphValue = graphParameter.map { $0.minValue + ($0.maxValue - $0.minValue) * 0.37 } ?? 0
  graphParameter?.value = graphValue
  control?.value = 0.8
  // A host's changes reach a unit out of process on a path of their own;
  // a host saves its project long after them.
  wait(1) { false }
  let state = au.fullState ?? [:]
  au.currentPreset = factory[0]
  graphParameter?.value = graphParameter?.minValue ?? 0
  control?.value = 0.1
  wait(1) { false }
  au.fullState = state
  wait(5) { Int(presetParameter?.value ?? -1) == presetIndex }
  let restoredGraph = graphParameter?.value ?? 0
  let restoredControl = control?.value ?? 0
  report("state",
         Int(presetParameter?.value ?? -1) == presetIndex
           && abs(restoredGraph - graphValue) <= max(0.001, abs(graphValue) * 0.001)
           && abs(restoredControl - 0.8) < 0.001
           && state["aud_state"] is String,
         ["preset": presetParameter?.value ?? -1, "graph": restoredGraph,
          "expectedGraph": graphValue, "control": restoredControl,
          "currentPreset": au.currentPreset?.name ?? ""])

  // Realtime: blocks of 128 frames timed.
  renderer.close()
  au.isRenderingOffline = false
  let realtime = try Renderer([unit], frames: 128)
  var worstMs = 0.0
  var totalMs = 0.0
  notes(au, on: true)
  for _ in 0..<375 {  // 1 s
    let start = DispatchTime.now().uptimeNanoseconds
    _ = try realtime.render(1, frames: 128)
    let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    worstMs = max(worstMs, ms)
    totalMs += ms
  }
  notes(au, on: false)
  realtime.close()
  report("realtime", worstMs < 2.67, ["meanMs": totalMs / 375, "maxMs": worstMs,
                                      "budgetMs": 128.0 / 48.0])

  // Live play: blocks at the pace of the clock, a note every 120 ms, on an
  // instance of its own - one out of process may keep rendering offline
  // after the host turned it off.
  if let playSeconds, let player = load().0, let send = player.auAudioUnit.scheduleMIDIEventBlock {
    let live = try Renderer([player], frames: 128, mode: .realtime)
    let blockNs = UInt64(128.0 / 48000.0 * 1e9)
    let blocks = Int(playSeconds * 48000 / 128)
    let noteBlocks = 45  // 120 ms
    var playing: [UInt8] = []
    var gaps = 0
    var silentRun = 0
    var peak: Float = 0
    var failedBlocks = 0
    var next = DispatchTime.now().uptimeNanoseconds
    for b in 0..<blocks {
      if b % noteBlocks == 0 {
        // Each note sounds for four notes' time.
        if playing.count >= 4 { send(AUEventSampleTimeImmediate, 0, 3, [0x80, playing.removeFirst(), 0]) }
        let note = UInt8(36 + (b / noteBlocks * 7) % 60)
        send(AUEventSampleTimeImmediate, 0, 3, [0x90, note, 100])
        playing.append(note)
      }
      if !live.renderLive(128) { failedBlocks += 1 }
      let left = live.buffer.floatChannelData![0]
      for i in 0..<Int(live.buffer.frameLength) {
        let value = abs(left[i])
        peak = max(peak, value)
        if value == 0 {
          silentRun += 1
          if silentRun == 64 && b > noteBlocks { gaps += 1 }
        } else {
          silentRun = 0
        }
      }
      next += blockNs
      let now = DispatchTime.now().uptimeNanoseconds
      if next > now { usleep(useconds_t((next - now) / 1000)) }
    }
    for note in playing { send(AUEventSampleTimeImmediate, 0, 3, [0x80, note, 0]) }
    live.close()
    report("play", gaps == 0 && failedBlocks == 0 && peak > 0.001,
           ["seconds": playSeconds, "gaps": gaps, "failedBlocks": failedBlocks, "peak": peak])
  }
} catch {
  report("render", false, ["error": "\(error)"])
}

// .............................................................................
// Two instances

let (second, _) = load()
if let second {
  do {
    let renderer = try Renderer([second], frames: 512)
    notes(second.auAudioUnit, on: true)
    let peak = try renderer.render(94, frames: 512)
    notes(second.auAudioUnit, on: false)
    renderer.close()
    report("twoInstances", peak > 0.001, ["peak": peak])
  } catch {
    report("twoInstances", false, ["error": "\(error)"])
  }
} else {
  report("twoInstances", false)
}

// A project restored keeps an untouched control untouched: the base class
// sets every parameter of the tree again, which must not move it.
if let second {
  let controlsOf = { (state: [String: Any]?) -> [String: Any] in
    guard let text = state?["aud_state"] as? String,
          let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
    else { return ["missing": true] }
    return json["controls"] as? [String: Any] ?? [:]
  }
  let saved = second.auAudioUnit.fullState
  let before = controlsOf(saved)
  second.auAudioUnit.fullState = saved
  wait(1) { false }
  let after = controlsOf(second.auAudioUnit.fullState)
  report("untouchedControl", before.isEmpty && after.isEmpty,
         ["before": before.count, "after": after.count])
}

// .............................................................................
// Editor

var controller: NSViewController?
var asked = false
au.requestViewController { vc in
  controller = vc
  asked = true
}
wait(10) { asked }
if let controller {
  let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 640, height: 400),
                        styleMask: [.titled], backing: .buffered, defer: false)
  window.contentViewController = controller
  window.orderFrontRegardless()
  wait(editorSeconds) { false }
  var fields: [String: Any] = ["size": "\(controller.preferredContentSize)"]
  var editorOk = true
  if let tap, let renderer = try? Renderer([unit], frames: 512) {
    _ = try? renderer.render(94, frames: 512)  // the host's notes fade
    let silence = (try? renderer.render(20, frames: 512)) ?? -1
    // Quartz counts from the top of the main screen.
    let frame = window.contentLayoutRect
    let origin = window.convertToScreen(frame).origin
    let height = NSScreen.screens.first?.frame.height ?? 0
    let point = CGPoint(
      x: origin.x + frame.width * tap.0,
      y: height - (origin.y + frame.height * (1 - tap.1)))
    let source = CGEventSource(stateID: .hidSystemState)
    func click(_ type: CGEventType) {
      CGEvent(mouseEventSource: source, mouseType: type,
              mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    }
    click(.leftMouseDown)
    wait(0.3) { false }
    if let snapshot {
      let pressed = Process()
      pressed.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
      pressed.arguments = ["-x", "-o", "-l", "\(window.windowNumber)",
                           snapshot.replacingOccurrences(of: ".png", with: "-pressed.png")]
      try? pressed.run()
      pressed.waitUntilExit()
    }
    let peak = (try? renderer.render(94, frames: 512)) ?? -1
    click(.leftMouseUp)
    renderer.close()
    fields["tapPeak"] = peak
    fields["silenceBefore"] = silence
    editorOk = peak > 0.001 && peak > silence * 2
  }
  if let snapshot {
    // The window shows another process's view: only the window server
    // has its pixels.
    let capture = Process()
    capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    capture.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", snapshot]
    try? capture.run()
    capture.waitUntilExit()
    fields["snapshot"] = snapshot
  }
  report("editor", editorOk, fields)
  window.close()
} else {
  report("editor", false)
}

exit(failed ? 1 : 0)
