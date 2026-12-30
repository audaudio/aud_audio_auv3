<!--
@license
Copyright (c) Audanika. All Rights Reserved.

Use of this source code is governed by terms that can be
found in the LICENSE file in the root of this package.
-->

# Eine Unit, die Hosts nach MIDI-Ausgängen fragt

## Motivation

- Eine Unit der Shell hat einen MIDI-Ausgang, „MIDI Out“. Eine Audio Unit darf viele
  nennen, aber was Hosts damit tun, steht nirgends: ob sie jeden als Eingang einer
  Spur zeigen, einem neuen Namen folgen und an ein zweites Kabel senden
- Die Ausgänge zu bauen, bevor jemand hingesehen hat, hieße auf eine Vermutung bauen

## Strategie

- Eine kleine eigene Unit, kein Teil der Shell, die anbietet, was die Shell anbieten
  könnte, und jede Frage des Hosts aufschreibt
- Sie geht den Weg der Shell: dieselbe statische Bibliothek je Plattform, dieselbe
  Extension der Beispiel-App, dieselbe Registrierung

## Die Versuchs-Unit

- `test/trial/aud_auv3_port_trial.mm`: ein Instrument mit „MIDI Out“ und 64
  Ausgängen, zwei virtuellen MIDI-Kabeln hinein und einem Ausklingen von einem Tag
  oder keinem
- Ihre Schalter sind Parameter: andere Namen, eine Note je Schlag an jedem Ausgang,
  Controller, das Ausklingen. Ein Host behält sie mit seinem Projekt
- Neue Namen meldet sie über Key-Value-Observing von `MIDIOutputNames`
- Das Protokoll geht in das Unified Log: jede Frage nach Namen, Kabeln und dem
  Ausklingen, das Kabel jedes Events, die Blöcke je Sekunde

## Wie man hinsieht

- `node scripts/host.js --trial --sign "<identity>"` baut sie in eine Kopie der
  Beispiel-App, registriert sie und prüft sie: die Namen, eine Note an jedem Ausgang,
  neue Namen, ein Event an jedem Kabel
- `node scripts/build-plugin.js --trial --platform ios` setzt sie für das Beispiel
  auf einem Gerät an die Stelle der Shell

## Offene Punkte

- Noch kein Host wurde angesehen. Die Shell bekommt ihre Ausgänge, wenn einer sie
  zeigt
- `midiPorts`, `remoteInput` und `editorLifetime` aus `plugin.json` bedeuten der Unit
  bisher nichts; ihre Begrüßung nennt nichts davon
