<!--
@license
Copyright (c) Audanika. All Rights Reserved.

Use of this source code is governed by terms that can be
found in the LICENSE file in the root of this package.
-->

# Eine Unit mit benannten MIDI-Ausgängen

## Motivation

- Eine Unit hatte einen MIDI-Ausgang. Ein Editor, der mehrere Stimmen spielt, konnte
  sie nur alle an eine Spur senden
- Die Versuchs-Unit von 1.1.4 zeigte, dass ein Host mehr kann: Loopy Pro auf einem iPad
  zeigt 64 Ausgänge mit Namen und folgt, wenn ein Name sich ändert
- Was ein Host sendet, konnte nur den Graphen spielen. Ein Editor, den eine Spur spielen
  soll, braucht einen eigenen Eingang

## Strategie

- Der Kern, `aud_audio_plugin` 1.8.0, hält die Namen, die Zeiten, die gehaltenen Noten
  und die Regeln für mehrere Quellen schon. Die Unit ergänzt, was von Apple kommt:
  Kabel, Key-Value-Observing und den MIDI-Puffer des Hosts
- Ein Ausgang ist eine Nummer: Sie ist der Port einer Meldung des Editors und das
  virtuelle Kabel beim Host
- Eine Unit, die nichts davon verlangt, bleibt, was sie war

## Die Ausgänge

- `"midiPorts": 64` in `plugin.json` gibt 64 Ausgänge hinter „MIDI Out“. Der Editor
  benennt sie mit `AudShellPortNames` und spielt an einem mit `AudShellMidi.port`
- `MIDIOutputNames` lässt sich beobachten. Ein Host erfährt einmal je Änderung von neuen
  Namen, auch wenn ein Zustand sie brachte: Manche Hosts fragen nach den Namen, bevor
  sie den Zustand wiederherstellen
- Die Namen stehen in `fullState`, sobald einer von seinem Standard abweicht
- Mehrere Quellen dürfen einen Ausgang spielen: Ein Ton verlässt ihn einmal

## Der zweite Eingang

- `"remoteInput"` in `plugin.json` gibt der Unit zwei virtuelle Kabel hinein. Kabel 0
  spielt den Graphen wie bisher. Was an Kabel 1 ankommt, erreicht den Editor als
  `AudShellRemoteMidi`, mit seiner Sample-Position, und nie den Graphen
- Es geht von einem Thread der Engine direkt an den Dart-Code des Editors. Im Test-Host
  mit Blöcken von 128 Frames ist eine Antwort in der Mitte nach 65 Frames zurück und
  nach höchstens 266

## Der Puffer des Hosts

- Der Host nimmt 341 MIDI-Meldungen je Block und beantwortet jede weitere mit einem
  Fehler, den die Unit nicht las. Mit 64 Ausgängen kann ein voller Schlag darüber
  liegen, und eine Note hätte ihr Ende verloren
- Die Unit bittet jetzt um einen größeren Puffer, und was keinen Platz findet, geht mit
  dem nächsten Block hinaus, in seiner Reihenfolge. 6.400 Controller innerhalb von 100
  Frames kommen alle an, als Bytes binnen 192 Frames, als Ereignislisten binnen 576

## Ergebnis

- `node scripts/host.js --ports` prüft alles außerhalb des eigenen Prozesses, in
  MIDI-Bytes und in MIDI-Ereignislisten; `auval` besteht für das Instrument und den
  Musik-Effekt
- 64 Ausgänge und ein zweiter Eingang belegen 2,3 MB je Instanz. Vier Instanzen belegen
  9 MB mehr als ohne sie
- Die Versuchs-Unit linkt jetzt für iOS: `UIKit` und `CoreGraphics` fehlten in den
  Einstellungen des Builds

## Offene Punkte

- Der Editor endet mit seiner Ansicht, die Ausgänge senden also, solange sie offen ist
- Noch niemand hat die Unit in einem Host angesehen. Logic Pro mischt alle Ausgänge
  einer Unit, und es ist kein Host bekannt, der den zweiten Eingang anbietet
