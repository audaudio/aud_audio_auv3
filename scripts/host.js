// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

// Builds the example's container app with its AUv3 (scripts/build-plugin.js
// --appex), registers the extension with the system and runs the test host
// test/host/aud_auv3_host.swift on it (ticket 64): the host loads the unit
// out of process as Logic Pro does. With --validate it runs Apple's
// auval as well, with --play it plays live for that many seconds. macOS
// only.
//
//   node scripts/host.js [--sign <identity>] [--presets n] [--validate]
//     [--editor seconds] [--play seconds] [--skip-build] [--app-group <id>]
//   node scripts/host.js --ports --sign <identity> [--validate]
//   node scripts/host.js --inputs --sign <identity> [--validate]
//   node scripts/host.js --trial --sign <identity> [--validate]
//
// --ports does the same with the example as example/plugin/plugin-ports.json configures
// it, with 64 MIDI outputs behind "MIDI Out" and a second MIDI input, and checks these.
//
// --inputs does the same with the unit of test/host/inputs, whose music effect has 16
// audio inputs, each at a level of its own, and checks these.
//
// --trial does the same with the units of test/trial instead of the shell and checks the
// MIDI outputs and cables of the one and the audio inputs of the other. They stay
// registered as "Aud Port Trial" and "Aud Input Trial", so that a host can be looked at
// with them.
//
// --app-group signs the app and its extension for an app group of the team of
// the identity, <team>.<name>, and checks that both read one file there.

'use strict';

const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const {
  root,
  core,
  buildDir,
  readConfig,
  unitsOf,
  build,
  parseArgs,
  trialConfig,
} = require('./build-plugin.js');

const lsregister =
  '/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister';

function option(argv, name, fallback) {
  const at = argv.indexOf(name);
  return at >= 0 && at + 1 < argv.length ? argv[at + 1] : fallback;
}

// Whether a Dart file of the example, of this package or of one it takes from a
// folder next to it is newer than `file`.
function isStale(file) {
  const newest = (directory) =>
    fs
      .readdirSync(directory, { recursive: true })
      .filter((name) => name.endsWith('.dart'))
      .map((name) => fs.statSync(path.join(directory, name)).mtimeMs);
  const configPath = path.join(root, '.dart_tool', 'package_config.json');
  const neighbors = JSON.parse(fs.readFileSync(configPath, 'utf8'))
    .packages.filter((entry) => entry.rootUri.startsWith('../../'))
    .map((entry) => path.join(root, '.dart_tool', entry.rootUri, 'lib'));
  const packages = [path.join(root, 'lib'), path.join(root, 'example', 'lib'), ...neighbors];
  return Math.max(...packages.flatMap(newest)) > fs.statSync(file).mtimeMs;
}

// The container: the example's Flutter app, built again when its code changed.
function exampleApp() {
  const built = path.join(root, 'example', 'build', 'macos', 'Build', 'Products', 'Release', 'aud_audio_auv3_example.app');
  const code = path.join(built, 'Contents', 'Frameworks', 'App.framework', 'Versions', 'A', 'App');
  if (!fs.existsSync(code) || isStale(code)) {
    const result = spawnSync('flutter', ['build', 'macos', '--release'], {
      cwd: path.join(root, 'example'),
      stdio: 'inherit',
    });
    if (result.status !== 0) throw new Error('flutter build macos failed');
  }
  return built;
}

// Gives the app an id of its own per signature. The sandbox keeps a container
// for the id of an extension, and one that another signature opens waits for
// the user to allow it: the unit would not load.
function renameFor(sign, app) {
  if (sign === '-') return;
  const plist = path.join(app, 'Contents', 'Info.plist');
  const buddy = (command) =>
    spawnSync('/usr/libexec/PlistBuddy', ['-c', command, plist], { encoding: 'utf8' }).stdout.trim();
  const id = buddy('Print :CFBundleIdentifier');
  buddy(`Set :CFBundleIdentifier ${id}.s${core.hashOf([sign]).slice(0, 8)}`);
}

// What a run builds and checks: the configuration of the unit, and the name that
// keeps its app apart from those of the other runs.
function variantOf(argv) {
  const configs = path.join(root, 'example', 'plugin');
  if (argv.includes('--trial')) return { name: 'trial', config: trialConfig };
  if (argv.includes('--ports')) {
    return { name: 'ports', config: path.join(configs, 'plugin-ports.json') };
  }
  if (argv.includes('--inputs')) {
    return { name: 'inputs', config: path.join(root, 'test', 'host', 'inputs', 'plugin.json') };
  }
  return { name: '', config: path.join(configs, 'plugin.json') };
}

// Runs Apple's auval on each of `units`; false when one fails.
function validate(units) {
  let isValid = true;
  for (const { type, subtype, manufacturer } of units) {
    const auval = spawnSync('auval', ['-strict', '-v', type, subtype, manufacturer], { encoding: 'utf8' });
    const passed = /AU VALIDATION SUCCEEDED/.test(auval.stdout);
    console.log(JSON.stringify({ check: 'auval', type, subtype, ok: passed }));
    if (passed) continue;
    console.log(auval.stdout.split('\n').filter((line) => /FAIL|ERROR|WARNING/i.test(line)).join('\n'));
    isValid = false;
  }
  return isValid;
}

async function main() {
  const argv = process.argv.slice(2);
  const sign = option(argv, '--sign', '-');
  const appGroup = option(argv, '--app-group');
  const variant = variantOf(argv);
  const config = readConfig(variant.config);
  const out = path.join(root, 'build', ['auv3', variant.name].filter(Boolean).join('-'));
  const app = path.join(out, 'example', 'aud_audio_auv3_example.app');
  if (!argv.includes('--skip-build')) {
    core.removePath(app);
    fs.mkdirSync(path.dirname(app), { recursive: true });
    core.run('ditto', [exampleApp(), app]);
    renameFor([variant.name, sign].filter(Boolean).join(' '), app);
    const group = appGroup ? ['--app-group', appGroup] : [];
    const what = variant.name === 'trial' ? ['--trial'] : ['--config', variant.config];
    await build(parseArgs([...what, '--out', out, '--appex', '--app', app, '--sign', sign, ...group]));
  }
  // The app leaves a file for the unit in the folder both share.
  if (appGroup) {
    core.run(path.join(app, 'Contents', 'MacOS', 'aud_audio_auv3_example'), [`--aud-shared-check=${appGroup}`]);
  }
  // The system knows an extension once its app is registered.
  const appex = fs
    .readdirSync(path.join(app, 'Contents', 'PlugIns'))
    .map((name) => path.join(app, 'Contents', 'PlugIns', name))[0];
  core.run(lsregister, ['-f', app]);
  core.run('pluginkit', ['-a', appex]);

  const host = path.join(buildDir, 'aud_auv3_host');
  const source = path.join(root, 'test', 'host', 'aud_auv3_host.swift');
  if (!fs.existsSync(host) || fs.statSync(host).mtimeMs < fs.statSync(source).mtimeMs) {
    fs.mkdirSync(buildDir, { recursive: true });
    core.run('swiftc', ['-O', '-o', host, source]);
  }
  const units = unitsOf(config);
  const { type, subtype, manufacturer } = units[0];
  const checks = (more) => spawnSync(host, more, { stdio: 'inherit' }).status === 0;
  if (variant.name) {
    let passed = checks([type, subtype, manufacturer, `--${variant.name}`]);
    // A host may speak in MIDI event lists instead of bytes.
    if (variant.name === 'ports' && !checks([type, subtype, manufacturer, '--ports', '--lists'])) {
      passed = false;
    }
    // The trial units are two, and the unit with inputs is a music effect as well.
    if (['trial', 'inputs'].includes(variant.name)) {
      for (const unit of units.slice(1)) {
        const more = [unit.type, unit.subtype, unit.manufacturer, `--${variant.name}`];
        if (!checks(more)) passed = false;
      }
    }
    if (argv.includes('--validate') && !validate(units)) passed = false;
    process.exit(passed ? 0 : 1);
  }
  const started = new Date(Date.now() - 1000);
  const args = [type, subtype, manufacturer, '--presets', option(argv, '--presets', '1000'), '--editor', option(argv, '--editor', '1')];
  if (option(argv, '--play')) args.push('--play', option(argv, '--play'));
  const result = spawnSync(host, args, { stdio: 'inherit' });
  let failed = result.status !== 0;
  // The editor changes the graph; the music effect hears its input.
  if (config.auv3.editorEntrypoint && !checks([type, subtype, manufacturer, '--graph', ...(appGroup ? ['--app-group', appGroup] : [])])) {
    failed = true;
  }
  if (units.some((unit) => unit.type === 'aumf') && !checks(['aumf', subtype, manufacturer, '--input'])) failed = true;
  // The editor said hello: its Dart code ran inside the extension and
  // reached the unit through dart:ffi; the unit logs it (info level).
  if (config.auv3.editorEntrypoint) {
    // log takes the local time.
    const two = (n) => String(n).padStart(2, '0');
    const stamp =
      `${started.getFullYear()}-${two(started.getMonth() + 1)}-${two(started.getDate())} ` +
      `${two(started.getHours())}:${two(started.getMinutes())}:${two(started.getSeconds())}`;
    const log = spawnSync(
      '/usr/bin/log',
      ['show', '--info', '--style', 'compact', '--start', stamp, '--predicate', `subsystem == "${config.bundleId}"`],
      { encoding: 'utf8' },
    );
    const hello = log.stdout.split('\n').find((line) => /said hello after/.test(line));
    console.log(JSON.stringify({ check: 'editorHello', ok: Boolean(hello), line: hello?.replace(/^.*\] /, '') ?? '' }));
    if (!hello) failed = true;
  }
  if (argv.includes('--validate') && !validate(units)) failed = true;
  if (failed) process.exit(1);
}

main().catch((error) => {
  console.error(error.message);
  process.exit(1);
});
