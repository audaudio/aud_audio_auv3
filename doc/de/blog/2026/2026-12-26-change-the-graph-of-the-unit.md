<!--
@license
Copyright (c) Audanika. All Rights Reserved.

Use of this source code is governed by terms that can be
found in the LICENSE file in the root of this package.
-->

# Den Graphen der Unit ändern, während der Host spielt

## Motivation

- Der Editor in der Extension konnte den Graphen seiner Unit nicht ändern
- Hosts geben Audio nur an einen Musik-Effekt, und die Unit war nur ein Instrument
- App und Extension hatten keinen gemeinsamen Ort für die Inhalte des Nutzers

## Strategie

- Graph-Sitzung, MIDI mit Zeit und Zustand kommen aus `aud_audio_plugin`
- Dieselbe Unit steht zweimal in der Liste, statt zwei Extensions zu bauen
- Alles wird außerhalb des Host-Prozesses belegt, so wie Logic Pro die Unit lädt

## Was neu ist

- Der Editor öffnet den Graphen mit `AudShellGraph.link` über `AudAuv3Shell`
- Ein geänderter Graph steht in `fullState`. Hosts, die Zustand oder Latenz
  beobachten, erfahren davon
- Mit `inputs` 1 nennt die Extension `aumu` und `aumf` mit einem Subtyp. Der
  Musik-Effekt holt seinen Eingang in vorher angelegte Puffer; das Instrument hört
  Stille
- Die Noten des Editors erreichen den MIDI-Ausgang an ihrem Frame, oder nur ihn
- `shared:` führt in den Container von `appGroup`

## Der Testhost

- Der Editor des Beispiels ändert den Graphen von selbst, wenn die wiederhergestellten
  Einstellungen es verlangen. Ein Klick bräuchte das Recht, den Mac zu steuern
- `--app-group` signiert App und Extension für eine Gruppe des Teams. Die App schreibt
  eine Datei, der Editor liest sie, die Unit nimmt sie als Datei an
- Mit einer Signatur, die nicht ad hoc ist, bekommt der Build eine eigene Bundle-ID:
  Die Sandbox führt einen Container je ID, und einer von einer anderen Signatur
  wartet auf den Nutzer

## Nachweis

- Der Editor baut eine Stimme und ändert den Graphen 200-mal, während 128 Frames im
  Takt der Uhr laufen; die erste Änderung ist nach 8 ms übernommen
- Zwei andere Instanzen spielen den Zustand ohne Editor, Sample für Sample wie die
  erste
- Ein Sinus am Eingang des Musik-Effekts kommt unverändert heraus
- App, Editor und Unit lesen eine Datei, alle in der Sandbox
- `auval -strict` besteht für beide Typen; die Bibliothek übersetzt für iOS und
  dessen Simulator

## Offene Punkte

- Der Speicherbedarf einer und von vier Instanzen auf einem iPad
- Wie Logic Pro und GarageBand den Musik-Effekt zeigen
