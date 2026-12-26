import 'model_import_settings.dart' show TextureCompression;

/// How a picture used as a 3-D material's map ships: what an editor saves
/// beside it as `<picture>.import.json` ([sidecarOf]), and cooking a
/// release applies (`cookTexture`). While you work the picture is used as
/// it is.
///
/// A model's own textures go by the model's settings
/// (`ModelImportSettings`).
final class TextureImportSettings {
  /// Settings; the defaults keep every pixel, packed as is best on the
  /// platform a release is for.
  const TextureImportSettings({
    this.maxSize = 0,
    this.compression = TextureCompression.auto,
  });

  /// Reads settings saved by [toJson]; anything missing or wrong keeps its
  /// default. Throws a [FormatException] for a newer format.
  factory TextureImportSettings.fromJson(Map<String, dynamic> json) {
    final version = json['formatVersion'];
    if (version is int && version > formatVersion) {
      throw FormatException(
        'Texture import settings of format $version are newer than this '
        '($formatVersion).',
      );
    }
    final size = json['maxSize'], compression = json['compression'];
    return TextureImportSettings(
      maxSize: size is int && size > 0 ? size : 0,
      compression: TextureCompression.values.firstWhere(
        (c) => c.name == compression,
        orElse: () => TextureCompression.auto,
      ),
    );
  }

  /// The format written; a file of a newer one is refused.
  static const int formatVersion = 1;

  /// Where the settings of the picture at [path] are kept.
  static String sidecarOf(String path) => '$path.import.json';

  /// The widest it may be, in pixels: a larger one is halved until it fits.
  /// 0 for no limit.
  final int maxSize;

  /// How it is packed.
  final TextureCompression compression;

  /// Whether these are the defaults.
  bool get isDefault => this == const TextureImportSettings();

  /// These settings with some changed.
  TextureImportSettings copyWith({
    int? maxSize,
    TextureCompression? compression,
  }) => TextureImportSettings(
    maxSize: maxSize ?? this.maxSize,
    compression: compression ?? this.compression,
  );

  /// The settings as saved.
  Map<String, dynamic> toJson() => {
    'formatVersion': formatVersion,
    'maxSize': maxSize,
    'compression': compression.name,
  };

  @override
  bool operator ==(Object other) =>
      other is TextureImportSettings &&
      other.maxSize == maxSize &&
      other.compression == compression;

  @override
  int get hashCode => Object.hash(maxSize, compression);
}
