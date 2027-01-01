<!--
@license
Copyright (c) Audanika. All Rights Reserved.

Use of this source code is governed by terms that can be
found in the LICENSE file in the root of this package.
-->

# Eine Unit mit sechzehn Audio-Eingängen

## Motivation

- Eine Unit hatte einen Audio-Eingang. Wer mehrere Instrumente eines Hosts in einem
  Durchgang aufnehmen will, oder mehrere Mikrofone von einem, braucht für jedes einen
- Die Schnittstelle von Apple lässt es zu, aber niemand hatte einen Host gesehen, der
  einem Musik-Effekt mehr als einen gibt. Es für keinen Host zu bauen, wäre umsonst
  gewesen

## Strategie

- Zuerst die Hosts fragen, mit einer Versuchs-Unit, die kein Teil der Shell ist, und die
  Eingänge nur bauen, wenn einer sie nimmt
- Der Kern, `aud_audio_plugin` 1.9.0, rechnet sechzehn Eingänge schon und sagt dem
  Editor, welche an sind. Die Unit ergänzt die Busse, ihre Namen und die Schalter des
  Hosts
- Eine Unit mit einem Eingang oder keinem bleibt, was sie war

## Die Versuchs-Unit

- „Aud Input Trial“ ist ein Musik-Effekt mit sechzehn Stereo-Eingängen. Sie sendet eine
  Note je Sekunde und schreibt auf, welche Eingänge der Host einschaltet, was an jedem
  ankommt und wie viele Frames nach der Note
- Sie liegt in einer Erweiterung mit der Versuchs-Unit für MIDI-Ausgänge. Der Build nimmt
  jetzt eine Liste von Units, jede mit eigenem Namen und Code
- Beide zeigen ihre Schalter und ihr Protokoll in ihrer Ansicht und schreiben es in eine
  Datei, die ein Rechner von einem Gerät holen kann

## Was die Hosts tun

| | Loopy Pro 2.2 auf einem iPad | Logic Pro 13.0.1 auf einem Mac |
| --- | --- | --- |
| Angebotene Eingänge | alle sechzehn, als „Bus 1“ bis „Bus 16“ | eine Quelle für die ganze Unit |
| `enabled` | der erste immer, die anderen mit ihrem Weg | der erste, immer |
| Ein Instrument, das die Unit spielt | kommt am gewählten Eingang zurück | kommt am ersten Eingang zurück |
| Wie spät | abwechselnd 193 und 321 Frames, bei Blöcken von 256 | 128 Frames, bei Blöcken von 128 |
| Nach Sichern und Öffnen | die Wege sind da | der Weg ist da |

- In beiden dauert der Rückweg einen Block. In Loopy Pro beginnt der Klang mit dem
  nächsten Block, wo auch immer die Note in ihrem Block lag, also ändert sich der Abstand
  mit der Note. In Logic Pro lag jede Note des Versuchs am Anfang eines Blocks, dort ist
  das nicht geklärt

## Die Eingänge der Unit

- `"inputs"` in der `plugin.json` geht bis 16. Die Unit steht als Musik-Effekt mit allen
  in der Liste und als Instrument ohne einen, weil Hosts einem Instrument kein Audio geben
- Eingang n ist der Eingangsbus n - 1 des Graphs. Der erste wird wie bisher für jeden
  Block abgerufen, die anderen, solange der Host sie eingeschaltet hat. Jeder hat eigene
  Puffer; der Rest ist Stille
- Der Host kann ein anderer Prozess sein. Seine Schalter kommen über Key-Value-Observing
  trotzdem an, der Fehler eines Abrufs dagegen geht verloren: Was der Host ablehnt, kommt
  als Stille an
- Der Editor findet `audioInputs` und `audioInputsOn` in seiner Begrüßung und hört mit
  `AudShellAudioInputs`, was der Host geschaltet hat. Ein Editor der Version 6 hört nichts
  davon

## Ergebnis

- `node scripts/host.js --inputs` prüft es außerhalb des eigenen Prozesses: Jeder Eingang
  kommt an seinem Bus mit einem Pegel an, den nur dieser Bus hat, Eingänge werden
  geschaltet, während die Unit rechnet, und ein mit einem Eingang gesichertes Projekt
  spielt mit ihm als erstem von sechzehn
- `auval` besteht für das Instrument und den Musik-Effekt, mit einem Eingang und mit
  sechzehn; die Erweiterung linkt für iOS
- Sechzehn Eingänge belegen je Instanz 0,6 MB mehr als einer, bei 4.096 Frames

## Aktualisierte Abhängigkeiten

- `aud_audio_plugin` 1.9.0: bis zu sechzehn Eingänge in der Konfiguration und in einem
  Renderaufruf, Version 7 des Shell-Protokolls
- `aud_audio_graph` 1.8.0: Ein Dokument darf weniger Eingänge nennen, als der Graph hat

## Offene Punkte

- Die Shell mit sechzehn Eingängen hat noch niemand in einem Host angesehen, nur die
  Versuchs-Unit
- Loopy Pro zeigt die Namen der Eingänge nicht
