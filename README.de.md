# aud_audio_auv3

[English](README.md) | Deutsch

Audio-Unit-v3-Erweiterung der Audanika Audio Engine über ihrem
Headless-Host.

Die AUv3-Hülle (Ticket 64, Schritt S20) auf macOS und iOS: Eine App
konfiguriert sie mit einer `plugin.json`, einem Graph-Dokument und dessen
Presets und erhält eine Audio-Unit-Erweiterung mit dem Klang der App und
der eigenen Flutter-Oberfläche der App als Editor. Teil der Audanika Audio
Engine; geplant in [aud_audio_pm](https://github.com/audaudio/aud_audio_pm).

## Motivation

Eine App, die ihren Klang über die Engine spielt, will diesen Klang auch
in einem Audio-Unit-Host wie Logic Pro, GarageBand oder Loopy Pro, ohne
die Erweiterung selbst zu schreiben. Dieses Paket ist das AUv3-Format der
Engine: Der formatneutrale Kern - die Engine über dem Headless-Host, die
Konfiguration, Presets, Zustand, MIDI-Events, Transport und das
Shell-Protokoll - kommt aus `aud_audio_plugin`; dieses Paket ergänzt die
`AUAudioUnit`, den Editor innerhalb der Erweiterung und den Build der
statischen Bibliothek, die das Erweiterungs-Target einer App linkt.

## Installation

Das Paket ist nicht auf pub.dev veröffentlicht; es kommt als
Git-Abhängigkeit dazu:

```yaml
dependencies:
  aud_audio_auv3:
    git:
      url: git@github.com:audaudio/aud_audio_auv3.git
      tag_pattern: "{{version}}"
    version: ^0.2.1
```

## Verwendung

Der Editor läuft innerhalb der Erweiterung: Der View-Controller startet
ihn an einem Dart-Einstiegspunkt mit der Instanz seiner Unit, und der
Editor spricht über `AudAuv3Shell` mit `dart:ffi` mit der Unit, im
Shell-Protokoll von `aud_audio_plugin`. Aus `example/lib/main.dart`:

```dart
/// The editor inside the extension: the view controller starts it with
/// the instance of its unit, it talks to the unit with dart:ffi
/// ([AudAuv3Shell]).
@pragma('vm:entry-point')
void auv3EditorMain(List<String> arguments) {
  WidgetsFlutterBinding.ensureInitialized();
  final instance = AudAuv3Shell.instanceOf(arguments);
  if (instance == null) {
    runApp(const _Page(child: Text('No unit')));
    return;
  }
  runApp(_Editor(shell: AudAuv3Shell.connect(instance)));
}
```

Der Editor ändert den Graphen seiner Unit mit den Aufrufen, die eine App für ihren
eigenen Graphen nutzt (`example/lib/graph_check.dart`):

```dart
final messages = shell.messages.asBroadcastStream();
final graph = await AudRemoteGraph.open(
  AudShellGraph.link(messages, shell.send),
);
```

Einen Knoten, den er nur für sich braucht, legt er mit `isTemporary: true` an: Er
steht nicht im `fullState`, der Host erfährt nichts von ihm, und er geht, wenn die
Ansicht schließt, was der Dart-Code des Editors nicht bemerkt.

Eine Unit, deren `plugin.json` danach fragt, hat weitere MIDI-Ausgänge hinter
„MIDI Out“ und einen zweiten MIDI-Eingang. Der Editor fragt seine Begrüßung nach
beidem, benennt die Ausgänge, spielt an einem davon über dessen Nummer und hört den
zweiten Eingang mit der Sample-Position jeder Meldung:

```dart
if (welcome.midiPorts > 0) {
  shell.send(AudShellPortNames(names)); // one for each output
  shell.send(AudShellMidi([0x90, 60, 100], at: position, port: 33));
}
if (message is AudShellRemoteMidi) {
  for (final event in message.events) {
    // event.bytes arrived at the sample position event.at
  }
}
```

Als Musik-Effekt hat eine Unit die Audio-Eingänge, nach denen ihre `plugin.json` fragt,
bis zu sechzehn. Der Editor verbindet sie wie jeden Eingang seines Graphs und hört,
welche davon der Host eingeschaltet hat:

```dart
if (welcome.audioInputs >= 3) {
  // Input 3 is the input bus 2 of the graph.
  graph.transaction((tx) => tx.connect(graph.io, node, fromBus: 2));
}
if (message is AudShellAudioInputs) {
  // message.on: the inputs the host has enabled, from 1
}
```

Das Beispiel (`example/`) ist die Unit „Aud Example" aus den eigenen Knoten des
Graphen, ihre Container-App für macOS und iOS und ein Editor mit ihren Presets
und vier Tasten. Zwei Knöpfe ergänzen eine Stimme im Graphen der Unit und
entfernen sie (`example/lib/voices.dart`); jede Stimme belegt 23 MB, damit die
Unit unter iOS irgendwann eine ablehnt, und der Editor zeigt ihren Grund. Die
Unit wird aus der `plugin.json` des Beispiels gebaut, danach die Container-App
mit Xcode gebaut und installiert:

```bash
node scripts/build-plugin.js --config example/plugin/plugin.json --platform ios
```

Das Projekt nennt kein Team, also `example/ios` unter dem eigenen bauen,
z. B. `xcodebuild … DEVELOPMENT_TEAM=<team>`; ihre App-ID braucht die
Fähigkeit Inter-App Audio. Die Unit spielt dann in einem Audio-Unit-Host.

Mit `example/plugin/plugin-ports.json` statt `plugin.json` enthält dieselbe App
„Aud Example Ports“, mit 64 MIDI-Ausgängen und einem zweiten Eingang. Ihr Editor hat
zwei Knöpfe mehr (`example/lib/ports.dart`): Einer spielt an jedem Ausgang eine Note
je Schlag, jeder eine andere Taste, der andere gibt den Ausgängen neue Namen.

## Grenzen

- macOS (arm64) und iOS, der Simulator eingeschlossen; keine andere
  Plattform
- Das Erweiterungs-Target enthält keinen eigenen Code: Unit, Editor und
  Build kommen aus diesem Paket, Klang und Oberfläche aus der App
- Flutter (BSD-3-Clause) reist in der Erweiterung mit; `flutter build`
  schreibt seine Hinweise und die jedes Dart-Pakets in
  `App.framework/flutter_assets/NOTICES.Z`

- Hosts geben nur einem Musik-Effekt Audio: Mit `inputs` in der `plugin.json`, bis zu
  16, steht die Unit zweimal in der Liste, als Instrument (`aumu`) ohne Eingang und als
  Musik-Effekt (`aumf`) mit allen
- Der erste Eingang ist immer zu hören, die anderen, solange der Host sie eingeschaltet
  hat. Den ersten schalten Hosts ein, ob etwas dorthin geleitet wird oder nicht; nur sein
  Pegel sagt es
- Was ein Host mit den Eingängen tut, liegt bei ihm. Loopy Pro 2.2 bietet alle 16 an, als
  „Bus 1“ bis „Bus 16“ statt mit ihren Namen, und schaltet einen mit seinem Weg ein.
  Logic Pro 13.0 bietet eine Quelle an, „Sidechain“, die am ersten Eingang ankommt
- Ein Instrument, das die Unit spielt, kommt einen Block des Hosts später an einem
  Eingang zurück. In Loopy Pro beginnt es mit diesem Block, wo auch immer die Note in
  ihrem Block lag: Eine Note am Anfang eines Blocks kommt nach genau einem zurück, andere
  bis zu einem Block früher
- Ein Projekt mit dem Graphen einer Unit mit mehreren Eingängen spielt in einer Unit vor
  1.3.0 mit deren eigenem Graphen; der gesicherte bleibt im Projekt
- Ein von einem Editor geänderter Graph steht mit seinem Dokument in `fullState`;
  Units vor 1.1.0 lehnen diesen Zustand ab
- Der Editor endet mit seiner Ansicht; `editorLifetime` aus `plugin.json` wird
  übergangen. Die weiteren MIDI-Ausgänge senden also, solange die Ansicht offen ist,
  und ohne sie hört niemand den zweiten Eingang
- Was ein Host mit den MIDI-Ausgängen tut, liegt bei ihm. Logic Pro 13.0 mischt alle,
  Loopy Pro 2.2 zeigt 64 mit Namen und trennt 32. Den zweiten Eingang bietet keiner
  der beiden an
- Eine Audio Unit kann dem Host den Namen ihres zweiten Eingangs nicht sagen
- 64 Ausgänge und ein zweiter Eingang belegen 2,3 MB Speicher je Instanz

## Dokumentation

- [doc/plugin-bundle.md](doc/plugin-bundle.md): was eine App dem Paket
  übergibt, um eine eigene Audio Unit zu bauen - die `plugin.json`, das
  Graph-Dokument, die Presets und das Erweiterungs-Target
- Die Guides in [doc/guides](doc/guides) und die Blogbeiträge in
  [doc/de/blog](doc/de/blog)
- Die Änderungen je Version in [CHANGELOG.md](CHANGELOG.md)

## Funktionsweise

- Die Unit (`src/aud_auv3_audio_unit.h`): eine `AUAudioUnit` über der
  Engine von `aud_audio_plugin` - Parameter, Werks-Presets, `fullState`
  mit den Einstellungen des Editors, deren Änderung den Host benachrichtigt,
  MIDI und Transport des Hosts, Offline-Rendering, die Noten des Editors
  als MIDI-Ausgang „MIDI Out" und eine Render-Messung alle 2 s im
  Systemprotokoll. Ein weiterer MIDI-Ausgang ist ein virtuelles Kabel mit seiner
  Nummer; `MIDIOutputNames` meldet neue Namen über Key-Value-Observing, auch wenn ein
  Zustand sie brachte. Was an Kabel 1 ankommt, ist der zweite Eingang. Was ein Block
  über den MIDI-Puffer des Hosts hinaus sendet, geht mit dem nächsten hinaus.
- Der Editor (`src/aud_auv3_view_controller.mm`,
  `src/aud_auv3_editor_bridge.h`): Flutter innerhalb der Erweiterung, das
  mit `dart:ffi` (`src/aud_auv3_editor_api.h`) im Shell-Protokoll von
  `aud_audio_plugin` mit der Unit spricht.
- Der Build (`scripts/build-plugin.js`): eine statische Bibliothek je
  Plattform (macOS arm64, iOS, der Simulator), die `Info.plist` der
  Erweiterung und eine xcconfig für das Erweiterungs-Target einer App, das
  keinen eigenen Code enthält.
- Dart (`lib/`): `AudAuv3Shell`, das Ende des Protokolls im Editor.
- Die Versuchs-Units (`test/trial`): kein Teil der Shell, sondern zwei Units in einer
  Erweiterung, die aufschreiben, was ein Host tut. „Aud Port Trial“ ist ein Instrument
  mit 64 benannten MIDI-Ausgängen und zwei virtuellen MIDI-Kabeln. „Aud Input Trial“ ist
  ein Musik-Effekt mit sechzehn Stereo-Eingängen und zeigt, welche davon ein Host
  einschaltet, was er dort liefert und wie viele Frames nach einer Note das Instrument
  zurückkommt, das er damit spielt. Ihre Ansicht hat ihre Schalter und das Protokoll,
  das auch im Unified Log unter `com.example.audAudioAuv3Trial` und in `trial.log` in
  den Dokumenten der Erweiterung steht. `host.js --trial` baut und registriert sie.

## Status

Vor 1.0 - die API kann sich zwischen Minor-Versionen ändern.

## Mitwirken

Tickets laufen über den `gg`-Workflow: siehe den
[Develop Guide](doc/guides/develop-guide.md) und den
[Review Guide](doc/guides/for-ai/ai-review-guide.md). Bauen und testen:

```bash
dart pub get
node scripts/test-native.js
dart test
node scripts/host.js --sign "<identity>" --validate \
  --app-group <team>.com.example.audAudioAuv3Example
```

Mit einer Ad-hoc-Signatur startet die Extension nicht. `--app-group` prüft, dass
App, Editor und Unit unter `shared:` eine Datei lesen; die Gruppe beginnt mit dem
Team der Identität.

`test-native.js` führt die nativen Unit-Tests von `test/native` aus.
`host.js` baut die Container-App des Beispiels mit ihrer Erweiterung für
macOS, registriert sie und startet den Test-Host
`test/host/aud_auv3_host.swift`, der die Unit wie Logic Pro außerhalb des
eigenen Prozesses lädt: Presets, Rendering, Zustand, zwei Instanzen,
Echtzeit-Blöcke, der MIDI-Ausgang und der Editor; `--validate` startet
zusätzlich `auval`, `--play <seconds>` spielt live im Echtzeit-Modus.
`host.js --inputs --sign "<identity>" --validate` nimmt die Unit aus `test/host/inputs`
und prüft, dass jeder von 16 Eingängen an seinem Bus des Graphs ankommt, dass ein vom
Host ausgeschalteter still ist und dass der Editor davon erfährt.
`host.js --ports --sign "<identity>" --validate` tut dasselbe mit „Aud Example
Ports“ und prüft die Ausgänge, ihre Namen, den Zustand und den zweiten Eingang, einmal
in MIDI-Bytes und einmal in MIDI-Ereignislisten. `host.js --trial --sign
"<identity>"` nimmt die Versuchs-Units statt der Shell. Für ein Gerät wird das Beispiel
nach `build-plugin.js --trial --platform ios` für iOS gebaut.

## Lizenz

MIT - siehe [LICENSE](LICENSE).
