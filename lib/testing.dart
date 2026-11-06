/// Helpers for testing code that renders with Flutter GPU: a GPU probe that
/// lets tests skip, waiting for submitted work, pixel readback and tolerant
/// image comparison; and the glTF fixtures of `fixtures.dart` (a glTF
/// writer, a skinned bar and a mannequin).
///
/// Test-only. Nothing here imports `flutter_test`, so depending on this
/// package does not pull test packages into an app.
library;

export 'src/testing/testing.dart';
