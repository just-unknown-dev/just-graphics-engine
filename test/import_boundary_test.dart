// Where Flutter GPU, dart:io and the browser's libraries may be imported,
// and what this package may depend on. The web has no Flutter GPU, so every
// public library must compile there without it: only the flutter_gpu backend
// and the test probe import it, neither reached by a web build. And only
// the WebGL 2 backend imports the browser's libraries, which no other
// platform has. fixtures.dart is pure Dart, for tools. And the package
// stands alone: it never imports a game engine (just_game_engine imports
// it).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `import`/`export` directives: the default URI, then any conditional ones.
final _directive = RegExp(
  r"""^\s*(?:import|export)\s+'([^']+)'((?:\s+if\s*\([^)]*\)\s*'[^']+')*)""",
  multiLine: true,
);

/// The conditional URIs of a directive, each with its condition.
final _condition = RegExp(r"if\s*\(([^)]*)\)\s*'([^']+)'");

/// The URI [directive] stands for where [libraries] are the conditions that
/// hold: the first whose condition does, else its default.
String _uri(RegExpMatch directive, Set<String> libraries) {
  for (final m in _condition.allMatches(directive.group(2)!)) {
    if (libraries.contains(m.group(1)!.trim())) return m.group(2)!;
  }
  return directive.group(1)!;
}

/// What holds in a web build, and in a native one.
const _web = {'dart.library.js_interop'};
const _native = {'dart.library.ffi', 'dart.library.io'};

/// Every file of this package [entry] reaches where [libraries] hold (or
/// none does, so only default URIs are followed), with the URIs each one
/// imports.
Map<String, List<String>> _reach(
  String entry, [
  Set<String> libraries = const {},
]) {
  final seen = <String, List<String>>{};
  final queue = [File(entry).absolute.uri];
  final lib = Directory('lib').absolute.uri;
  while (queue.isNotEmpty) {
    final uri = queue.removeLast();
    final path = uri.toFilePath();
    if (seen.containsKey(path)) continue;
    final source = File(path).readAsStringSync();
    final uris = [
      for (final m in _directive.allMatches(source)) _uri(m, libraries),
    ];
    seen[path] = uris;
    for (final u in uris) {
      if (u.startsWith('package:just_graphics_engine/')) {
        queue.add(
          lib.resolve(u.substring('package:just_graphics_engine/'.length)),
        );
      } else if (!u.contains(':')) {
        queue.add(uri.resolve(u));
      }
    }
  }
  return seen;
}

/// Whether [uri] is a library only a browser has.
bool _isBrowsers(String uri) =>
    uri.startsWith('dart:js') ||
    uri == 'dart:ui_web' ||
    uri.startsWith('package:web/');

/// Every Dart file under lib/.
Iterable<File> _libFiles() => Directory('lib')
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart'));

void main() {
  for (final library in [
    'just_graphics_engine',
    'gpu',
    'assets',
    'renderer',
    'testing',
    'fixtures',
  ]) {
    test('$library.dart compiles for the web, without Flutter GPU', () {
      final reached = _reach('lib/$library.dart', _web);
      final offenders = [
        for (final MapEntry(:key, :value) in reached.entries)
          if (value.any(
            (u) => u.startsWith('package:flutter_gpu') || u == 'dart:ffi',
          ))
            key,
      ];
      expect(offenders, isEmpty);
      expect(reached.length, greaterThan(1));
    });

    test(
      "$library.dart compiles natively, without the browser's libraries",
      () {
        for (final MapEntry(:key, :value) in _reach(
          'lib/$library.dart',
          _native,
        ).entries) {
          expect(value.where(_isBrowsers), isEmpty, reason: key);
        }
      },
    );
  }

  test('each platform gets its device: WebGL 2, Flutter GPU, or none', () {
    for (final (libraries, device) in [
      (_web, 'webgl_gpu_device.dart'),
      (_native, 'flutter_gpu_device.dart'),
      (const <String>{}, 'create_gpu_device_stub.dart'),
    ]) {
      final reached = [
        for (final path in _reach(
          'lib/just_graphics_engine.dart',
          libraries,
        ).keys)
          path.replaceAll(r'\', '/').split('/').last,
      ];
      expect(reached, contains(device));
      expect(
        reached.where(
          (f) => const {
            'webgl_gpu_device.dart',
            'flutter_gpu_device.dart',
            'create_gpu_device_stub.dart',
          }.contains(f),
        ),
        [device],
      );
      expect(reached, contains('scene_3d_view.dart'));
    }
  });

  test("only the WebGL 2 backend imports the browser's libraries", () {
    final importers = {
      for (final f in _libFiles())
        for (final m in _directive.allMatches(f.readAsStringSync()))
          if (_isBrowsers(m.group(1)!)) f.path.replaceAll(r'\', '/'),
    };
    expect(importers, {
      'lib/src/gpu/backends/webgl_bindings.dart',
      'lib/src/gpu/backends/webgl_gpu_device.dart',
    });
  });

  test('fixtures.dart reaches only dart: libraries, so `dart run` can '
      'load it', () {
    final reached = _reach('lib/fixtures.dart');
    final imports = {
      for (final uris in reached.values)
        for (final u in uris)
          if (u.contains(':')) u,
    };
    expect(imports.where((u) => !u.startsWith('dart:')), isEmpty);
    expect(imports, isNot(contains('dart:ui')));
  });

  test('only the flutter_gpu backend and the test helpers import it', () {
    final importers = [
      for (final f in _libFiles())
        if (_directive
            .allMatches(f.readAsStringSync())
            .any((m) => m.group(1)!.startsWith('package:flutter_gpu')))
          f.path.replaceAll(r'\', '/'),
    ]..sort();
    expect(importers, [
      'lib/src/gpu/backends/flutter_gpu_device.dart',
      'lib/src/gpu/shader_bundle_loader.dart',
      'lib/src/testing/flutter_gpu_probe.dart',
    ]);
  });

  test('dart:io only in the flutter_gpu backend, flutter_test nowhere', () {
    final io = <String>[], flutterTest = <String>[];
    for (final f in _libFiles()) {
      final path = f.path.replaceAll(r'\', '/');
      for (final m in _directive.allMatches(f.readAsStringSync())) {
        final u = m.group(1)!;
        if (u == 'dart:io') io.add(path);
        if (u.startsWith('package:flutter_test')) flutterTest.add(path);
      }
    }
    expect(io, ['lib/src/gpu/backends/flutter_gpu_device.dart']);
    expect(flutterTest, isEmpty);
  });

  test('the glTF reader and the other assets need no renderer', () {
    for (final f in Directory(
      'lib/src/assets',
    ).listSync(recursive: true).whereType<File>()) {
      for (final m in _directive.allMatches(f.readAsStringSync())) {
        final u = m.group(1)!;
        expect(
          u.contains('/gpu/') ||
              u.contains('/renderer/') ||
              u.startsWith('package:flutter_gpu'),
          isFalse,
          reason: '${f.path} imports $u',
        );
      }
    }
  });

  test('the package never imports a game engine', () {
    for (final f in _libFiles()) {
      for (final m in _directive.allMatches(f.readAsStringSync())) {
        final u = m.group(1)!;
        expect(
          u.startsWith('package:just_game_engine'),
          isFalse,
          reason: '${f.path} imports $u',
        );
      }
    }
    expect(
      File('pubspec.yaml').readAsStringSync(),
      isNot(contains('just_game_engine:')),
    );
  });
}
