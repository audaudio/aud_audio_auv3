<!--
@license
Copyright (c) Audanika. All Rights Reserved.

Use of this source code is governed by terms that can be
found in the LICENSE file in the root of this package.
-->

# Im Beispiel Stimmen ergänzen und entfernen

## Motivation

- Ein Editor kann den Graphen seiner Unit ändern, während der Host spielt. Das
  Beispiel zeigte das nur einem Test-Host: Sein Editor änderte den Graphen von
  selbst, wenn die wiederhergestellten Einstellungen es verlangten.
- Was in einem echten Host geschieht - ein Projekt, das gesichert und geöffnet
  wird, ein Widerrufen, eine Extension, der auf einem iPad der Speicher
  ausgeht -, braucht etwas, das ein Mensch drücken kann.

## Strategie

- Zwei Knöpfe im Editor des Beispiels: eine Stimme ergänzen, eine Stimme
  entfernen.
- Den Graphen selbst die Stimmen merken lassen, damit ein wieder geöffnetes
  Projekt die richtige Zahl zeigt.
- Jede Stimme echten Speicher belegen lassen. Ein Oszillator braucht fast
  keinen, und ein Graph aus Oszillatoren kommt der Grenze einer Extension nie
  nahe.

## Eine Stimme

- Ein Oszillator hinter einer Zuordnung, die die Noten des Hosts um ein
  Intervall verschiebt, damit man jede Stimme als eigene hört.
- Daneben hängt ein Delay von einer Minute, mit nichts verbunden: 23 MB, die
  niemand hört.
- Die Knoten tragen Namen mit einer Nummer. Der Editor zählt die Namen, statt
  sich eine Zahl zu merken, die nach einem Widerrufen des Hosts falsch wäre.
- Alle Stimmen zusammen sind so laut wie eine.

## Wenn die Unit ablehnt

- Die Unit hält unter iOS einen Speichervorrat frei und lehnt einen Knoten ab,
  der ihn angreifen würde. Die ganze Änderung wird zurückgenommen, und der Graph
  spielt weiter wie zuvor.
- Der Editor zeigt den Grund, den die Unit nannte, bis zur nächsten Änderung.

## Der Editor

- Er lässt sich jetzt scrollen: Ein Host zeigt ihn vielleicht niedriger, als er
  es braucht.
- Knöpfe und Tasten teilen sich ein Kästchen in einer eigenen Datei.

## Nachweis

- `flutter test` ergänzt auf einem eigenen Graphen sieben Stimmen und entfernt
  sie wieder; die Verbindungen sind wie zuvor. Ein Graph ohne Speicher zeigt
  seinen Grund.
- `host.js` führt denselben Code in der signierten Unit aus, in einem eigenen
  Prozess: Zwei Stimmen kommen und gehen, während der Host rendert.

## Offene Punkte

- Noch ging keiner Unit wirklich der Speicher aus; dafür braucht es ein iPad.
- In Logic Pro und GarageBand hat die Knöpfe noch niemand gedrückt.
