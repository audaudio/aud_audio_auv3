<!--
@license
Copyright (c) Audanika. All Rights Reserved.

Use of this source code is governed by terms that can be
found in the LICENSE file in the root of this package.
-->

# Von einer geschlossenen Ansicht bleibt nichts

## Motivation

- Der Host schließt die Ansicht einer Unit, wann er will, und der Dart-Code des
  Editors erfährt es nicht. Was der Editor für sich in den Graphen gelegt hatte,
  etwa einen Rekorder, blieb dort und im Zustand der Unit

## Strategie

- `aud_audio_plugin` 1.3 entfernt die vorübergehenden Knoten eines Editors, wenn
  seine Sitzung endet. Die Unit beendet die Sitzung schon mit der Ansicht,
  braucht vom Editor also nichts

## Umsetzung

- Eine Änderung an vorübergehenden Knoten ändert weder `fullState` noch
  `fullStateForDocument`, und Hosts, die sie beobachten, hören nichts. `latency`
  und `tailTime` werden gemeldet, wenn sie sich ändern
- Jede Änderung nimmt denselben Weg zum Main Thread wie bisher, und was bis
  dahin kommt, wird einmal gemeldet

## Ergebnis

- Der Editor des Beispiels hinterlässt einen vorübergehenden Knoten, wenn der
  Test-Host sein Fenster schließt. Der Zustand enthält ihn nicht, und der Editor
  der nächsten Ansicht findet ihn nicht, wohl aber die Knoten, die er dem Klang
  hinzugefügt hat

## Offene Punkte

- Nur unter macOS geprüft; iOS führt denselben Code aus
