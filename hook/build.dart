import 'package:flutter_gpu_shaders/build.dart';
import 'package:hooks/hooks.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    // Every shader the renderer uses, editor and debug ones included, is in
    // the one `core` bundle (an editor package's own assets are not bundled
    // into an app).
    await buildShaderBundleJson(
      buildInput: input,
      buildOutput: output,
      manifestFileName: 'core.shaderbundle.json',
      // GLSL ES 3.00 on OpenGL ES (Windows through ANGLE, Linux through
      // EGL) and WebGL 2: skinning reads joint palettes with texelFetch.
      glesLanguageVersion: 300,
    );
    // Included by the shaders: an edit to one builds them again.
    output.dependencies
      ..add(input.packageRoot.resolve('shaders/core/clouds.glsl'))
      ..add(input.packageRoot.resolve('shaders/core/focus.glsl'))
      ..add(input.packageRoot.resolve('shaders/core/fog.glsl'))
      ..add(input.packageRoot.resolve('shaders/core/frame.glsl'))
      ..add(input.packageRoot.resolve('shaders/core/instance.glsl'))
      ..add(input.packageRoot.resolve('shaders/core/lighting.glsl'))
      ..add(input.packageRoot.resolve('shaders/core/lights.glsl'))
      ..add(input.packageRoot.resolve('shaders/core/motion.glsl'))
      ..add(input.packageRoot.resolve('shaders/core/scene_depth.glsl'))
      ..add(input.packageRoot.resolve('shaders/core/shadows.glsl'))
      ..add(input.packageRoot.resolve('shaders/core/sky_map.glsl'))
      ..add(input.packageRoot.resolve('shaders/core/srgb.glsl'))
      ..add(input.packageRoot.resolve('shaders/core/surface_rain.glsl'))
      ..add(input.packageRoot.resolve('shaders/core/sway.glsl'))
      ..add(input.packageRoot.resolve('shaders/core/view_space.glsl'))
      ..add(input.packageRoot.resolve('shaders/core/water.glsl'))
      ..add(input.packageRoot.resolve('shaders/core/weather.glsl'));
  });
}
