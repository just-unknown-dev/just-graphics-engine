import 'animation_clip.dart';
import 'model_data.dart';

/// Finds a clip a [ModelClipSet] does not have: loads or bakes it and
/// [ModelClipSet.add]s it — now, or later.
typedef ClipResolver = void Function(String key);

/// A model's clips by key: its own animations by name, and clips added for
/// it from elsewhere — another model file's, bound to this skeleton; a
/// mirrored copy — under keys of their own (`assets/anims/run.glb#Run`).
///
/// A key it has no clip for is handed to [resolver] once; it reads as null
/// until the resolver [add]s that clip. [invalidate] forgets added clips so
/// they are asked for again.
final class ModelClipSet {
  /// The clips of [animations], by name (a later one with the same name
  /// wins).
  ModelClipSet(Iterable<AnimationData> animations)
    : _own = {for (final a in animations) a.name: AnimationClip(a)};

  final Map<String, AnimationClip> _own;
  final Map<String, AnimationClip> _added = {};
  final Set<String> _asked = {};

  /// What finds a key it has no clip for; null to find nothing.
  ClipResolver? resolver;

  /// The clip under [key]: the model's own by name, or one [add]ed; else
  /// null, after asking [resolver] (once per key).
  AnimationClip? operator [](String key) {
    final own = _own[key];
    if (own != null) return own;
    final added = _added[key];
    if (added != null) return added;
    final resolve = resolver;
    if (resolve != null && _asked.add(key)) {
      resolve(key);
      return _added[key];
    }
    return null;
  }

  /// The model's own clips' names.
  Iterable<String> get ownNames => _own.keys;

  /// Every key with a clip: its own names, then added keys.
  Iterable<String> get keys => [..._own.keys, ..._added.keys];

  /// Whether [key] has a clip now, asking no one.
  bool has(String key) => _own.containsKey(key) || _added.containsKey(key);

  /// Whether [key] was handed to the [resolver] and has no clip yet.
  bool isPending(String key) => _asked.contains(key) && !has(key);

  /// Puts [clip] under [key] (a model's own clip keeps its name).
  void add(String key, AnimationClip clip) {
    if (_own.containsKey(key)) return;
    _added[key] = clip;
    _asked.remove(key);
  }

  /// Forgets every added clip, and every key asked for, that [test] holds
  /// for: they are asked for again when next read.
  void invalidate(bool Function(String key) test) {
    _added.removeWhere((key, _) => test(key));
    _asked.removeWhere(test);
  }
}
