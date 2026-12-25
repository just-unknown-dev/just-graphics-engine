import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:meta/meta.dart';

import 'gpu_device.dart';

/// Whether Flutter's raster thread holds its OpenGL ES context on Android,
/// and so whether a pipeline may be made.
///
/// On OpenGL ES, Flutter GPU makes a pipeline when it is first drawn with:
/// the UI thread sends the work to the raster thread and waits. The raster
/// thread can only do it while its context is current. Android makes that
/// context current when the app's window appears and takes it away with the
/// window, so a first draw before the window is there, or while the app is
/// in the background, waits for good: the app hangs (reproduced on Flutter
/// 3.47.9). Waiting for the first frame to be built is not enough, as it
/// has not been rasterized yet.
///
/// [open] has the raster thread draw one pixel, for which Flutter makes the
/// context current, window or not, and leaves it so. The gate closes when
/// the app is hidden, and opens again by itself once it is back.
@internal
final class GlContextGate with WidgetsBindingObserver {
  /// A gate that [_bind] opens: it completes once the raster thread holds
  /// its context.
  @visibleForTesting
  GlContextGate([this._bind = _drawPixel]);

  /// The app's gate: there is one raster thread, whatever number of devices.
  static final GlContextGate shared = GlContextGate();

  final Future<void> Function() _bind;
  bool _watching = false;
  bool _away = false;
  bool _open = false;
  int _timesHidden = 0;
  Future<void>? _opening;
  Completer<void>? _back;

  /// Whether drawing is safe now. While it is not, asking has the gate
  /// opened as soon as it can be.
  bool get isOpen {
    _watch();
    if (!_open && !_away) open().ignore();
    return _open;
  }

  /// Completes once drawing is safe: at once when it is already, and not
  /// before the app is back when it is in the background.
  Future<void> open() {
    _watch();
    if (_open) return Future.value();
    return _opening ??= _openNow().whenComplete(() => _opening = null);
  }

  Future<void> _openNow() async {
    while (!_open) {
      if (_away) await (_back ??= Completer<void>()).future;
      final hidden = _timesHidden;
      await _bind();
      // Hidden meanwhile, even if back by now: the context may be gone
      // again.
      _open = !_away && hidden == _timesHidden;
    }
  }

  /// Follows the app in and out of the background, from the first time
  /// there is a binding to ask.
  void _watch() {
    if (_watching) return;
    final WidgetsBinding binding;
    try {
      binding = WidgetsBinding.instance;
    } on Object {
      return; // No binding yet: no window either, and nothing hidden.
    }
    _watching = true;
    binding.addObserver(this);
    _away = _isAway(binding.lifecycleState);
  }

  static bool _isAway(ui.AppLifecycleState? state) =>
      state == ui.AppLifecycleState.hidden ||
      state == ui.AppLifecycleState.paused;

  @override
  void didChangeAppLifecycleState(ui.AppLifecycleState state) {
    if (_isAway(state)) {
      if (!_away) _timesHidden++;
      _away = true;
      _open = false;
      return;
    }
    // `detached` says nothing of the window: the app stays as it was.
    if (!_away || state == ui.AppLifecycleState.detached) return;
    _away = false;
    _back?.complete();
    _back = null;
    open().ignore();
  }

  static Future<void> _drawPixel() async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(
      recorder,
    ).drawRect(const ui.Rect.fromLTWH(0, 0, 1, 1), ui.Paint());
    final picture = recorder.endRecording();
    try {
      (await picture.toImage(1, 1)).dispose();
    } finally {
      picture.dispose();
    }
  }
}

/// A device that may be drawn with only while its [gate] is open.
@internal
abstract interface class GatedGpuDevice implements GpuDevice {
  /// What holds drawing back, or null where nothing does.
  GlContextGate? get gate;
}
