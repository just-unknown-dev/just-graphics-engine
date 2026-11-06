import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;

import 'gltf/glb.dart';
import 'gltf/gltf_to_model.dart';
import 'model_data.dart';

/// Fetches a file a glTF refers to, by its path relative to the model (the
/// URI the model used, decoded).
typedef ModelFetch = Future<Uint8List> Function(String path);

/// The files the model file [bytes] (`.glb` or `.gltf`) refers to: a
/// `.gltf`'s buffers and images, a `.glb`'s external images. Each once, in
/// the order the file names them, as the paths [loadModelData] asks its
/// fetch for (relative to the model, URI-decoded). Empty for a
/// self-contained file.
///
/// Reads the file's JSON on the calling isolate. Throws a
/// [FormatException] for a malformed file.
List<String> modelFilesOf(Uint8List bytes) => [
  for (final uri in {...externalUris(_jsonOf(bytes))}) Uri.decodeFull(uri),
];

/// The names of the clips the model file [bytes] (`.glb` or `.gltf`) has,
/// in its order, as [loadModelData] names them: an animation's own name,
/// or `animation <index>` for one with none; an animation that moves
/// nothing the loader animates makes no clip. A `.glb`'s bytes may end
/// after its JSON chunk: only the JSON is read.
///
/// Reads on the calling isolate. Throws a [FormatException] for a
/// malformed file.
List<String> modelClipNamesOf(Uint8List bytes) =>
    gltfClipNames(isGlb(bytes) ? glbJson(bytes) : _jsonOf(bytes));

Map<String, dynamic> _jsonOf(Uint8List bytes) {
  if (isGlb(bytes)) return parseGlb(bytes).json;
  final json = jsonDecode(utf8.decode(bytes));
  if (json is! Map<String, dynamic>) {
    throw const FormatException('A glTF file holds a JSON object.');
  }
  return json;
}

/// Reads a glTF model — `.glb` or `.gltf` — into [ModelData].
///
/// The files it refers to ([modelFilesOf]) are fetched with [fetch], all at
/// once; reading the JSON and the accessors, decoding `data:` URIs and
/// building vertices run in a background isolate. Throws
/// [UnsupportedError] for a file this renderer can't show (Draco, meshopt,
/// KTX2), [FormatException] for a malformed one, and [StateError] when it
/// refers to files and no [fetch] was given.
Future<ModelData> loadModelData(
  Uint8List bytes, {
  required String name,
  ModelFetch? fetch,
}) async {
  final paths = fetch == null
      ? const <String>[]
      // A `.glb`'s JSON chunk is small; a `.gltf` may embed megabytes of
      // base64 in its JSON, so it is read in the background.
      : isGlb(bytes)
      ? modelFilesOf(bytes)
      : await compute(modelFilesOf, bytes);
  final fetched = await Future.wait([for (final path in paths) fetch!(path)]);
  return compute(
    _build,
    _Job(bytes, {
      for (var i = 0; i < paths.length; i++) paths[i]: fetched[i],
    }, name),
  );
}

final class _Job {
  const _Job(this.bytes, this.files, this.name);

  final Uint8List bytes;
  final Map<String, Uint8List> files;
  final String name;
}

ModelData _build(_Job job) {
  final name = job.name;
  final Map<String, dynamic> json;
  ByteData? binary;
  if (isGlb(job.bytes)) {
    final parts = parseGlb(job.bytes);
    json = parts.json;
    binary = parts.binary;
  } else {
    json = _jsonOf(job.bytes);
  }

  final uris = <String, Uint8List>{};
  for (final uri in externalUris(json)) {
    uris[uri] =
        job.files[Uri.decodeFull(uri)] ??
        (throw StateError('$name refers to "$uri", and no fetch was given.'));
  }

  final buffers = <ByteData>[];
  for (final buffer
      in (json['buffers'] as List<dynamic>? ?? const [])
          .cast<Map<String, dynamic>>()) {
    final uri = buffer['uri'] as String?;
    if (uri == null) {
      buffers.add(
        binary ?? (throw FormatException('$name: a buffer has no data.')),
      );
    } else if (uri.startsWith('data:')) {
      buffers.add(ByteData.sublistView(decodeDataUri(uri)));
    } else {
      buffers.add(ByteData.sublistView(uris[uri]!));
    }
  }
  return gltfToModel(json, GltfSources(buffers, uris), name: name);
}
