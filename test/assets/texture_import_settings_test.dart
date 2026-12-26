// A picture's import settings as they are written, and read back.
import 'package:flutter_test/flutter_test.dart';
import 'package:just_graphics_engine/just_graphics_engine.dart';

void main() {
  test('settings come back as they were written', () {
    const settings = TextureImportSettings(
      maxSize: 1024,
      compression: TextureCompression.etc2,
    );
    expect(TextureImportSettings.fromJson(settings.toJson()), settings);
    expect(settings.isDefault, isFalse);
    expect(settings.copyWith(maxSize: 0).maxSize, 0);
    expect(
      settings.copyWith(maxSize: 0, compression: TextureCompression.auto),
      const TextureImportSettings(),
    );
    expect(const TextureImportSettings().isDefault, isTrue);
    expect(
      TextureImportSettings.fromJson(const TextureImportSettings().toJson()),
      const TextureImportSettings(),
    );
  });

  test('they lie beside the picture', () {
    expect(
      TextureImportSettings.sidecarOf('assets/a/wall.png'),
      'assets/a/wall.png.import.json',
    );
  });
}
