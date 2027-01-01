# Changelog

## 1.3.0 - 2027-01-01

### Added

- Add a trial unit for audio inputs
- Put two trial units into one extension
- Show the switches and the log of a trial unit in its view
- Write the log of the trial units into a file as well

### Changed

- Give a music effect up to sixteen stereo audio inputs; a project with the graph of such
a unit plays in an older version with the graph of that one
- Tell the editor which inputs the host has enabled
- Keep the first input as it was, now under the name "Input"
- Say what Loopy Pro and Logic Pro do with the inputs

## 1.2.0 - 2027-01-01

### Changed

- Give a unit named MIDI outputs and a second MIDI input
- Ask for no smaller MIDI buffer than the default
- Give the default names of the outputs two digits

## 1.1.4 - 2026-12-30

### Added

- Add a trial unit for MIDI outputs and cables

### Changed

- Resolve the core with an editor that stays

## 1.1.3 - 2026-12-27

### Changed

- Tell the host nothing of the temporary nodes of an editor

## 1.1.2 - 2026-12-26

## 1.1.1 - 2026-12-26

### Added

- Add and remove voices in the editor of the example
- Show why the unit refused a voice
- Let the editor scroll in a low view

### Changed

- Describe the voices of the example

## 1.1.0 - 2026-12-26

### Changed

- Let an editor change the graph of its unit
- Find content in the container of the app group
- Describe the graph of an editor and the music effect
- Keep a graph that does not load in the project

## 1.0.1 - 2026-12-25

### Changed

- Upgrade the SDK, the dependencies and the DNA
- Raise Android Gradle plugin to 9.1.1, Kotlin 2.4.20
- Describe the Android build versions in the blog

## 1.0.0 - 2026-11-14

### Changed

- Require Flutter 3.50 and Dart 3.14, build the DNA
- Keep the index to repos of this organization

## 0.3.1 - 2026-10-29

### Added

- Add a blog post about the placeholder app IDs

### Changed

- Use com.example IDs in the example

## 0.3.0 - 2026-10-28

### Changed

- Require Dart 3.13 and upgrade the dependencies

- Require Dart 3.13

- Upgrade dna_audanika to ^0.1.0

- Set the identity the DNA layers ask for in dna/_vars.json

- Reformat 1 file with the Dart 3.13 formatter

- Add the blog post of this change, in English and German

- Bring the README to the README template, in English and German

- Upgrade the dependencies published since the first pass

- Lift the lock file to the newest resolvable versions

## 0.2.1 - 2026-10-26

### Changed

- Take the iOS editor's Dart code from the app's Frameworks

## 0.2.0 - 2026-10-26

### Added

- Add the AUv3 shell for macOS and iOS on aud_audio_plugin

### Changed

- Notify state observers of the editor's settings
- Send the editor's notes to the host's MIDI output
- Describe the MIDI output and live play in the README
- Refer to the AUv3's ticket by its number 64
- Keep restored controls untouched and send the preset ids
- Give the example identifiers of its own

## 0.1.1 - 2026-10-24

### Changed

- Resolve the example in a pub workspace

## 0.1.0 - 2026-10-11

### Added

- Add a Flutter editor spike to the AUv3 extension (ticket 24)

- Add AudAuv3Component: the component, channel names and parameter ids of the spike

- Add the engine over the headless host as a static library for iOS

- Add the AUv3 extension with a parameter tree, the render block and a 100 MB ballast

- Show a Flutter editor from one FlutterEngineGroup that follows host automation

- Add the container app that hosts one to four instances and reports the footprint

- Depend on aud_audio_core and aud_audio_graph 0.4.0; drop the template's FFI sample


### Fixed

- Fix the AUv3 editor parameters and the review findings

- Read the success value of aud_auv3_engine_param right: the editor got no parameters

- Fail allocateRenderResources when the engine cannot prepare or start

- Add aud_auv3_engine_param_id and the parameter flags instead of copies

- Stop the meter timer while the editor is hidden and close the sink of the editor

- End a run whose instantiation fails; harden build-engine.js

- Test audParamId with fixed vectors and document it in both READMEs

## 0.0.2 - 2026-10-08

### Added

- Initial boilerplate

### Changed

- Record the gg commit state
- Set up GitHub repo settings and branch rules
- Update dev dependencies
