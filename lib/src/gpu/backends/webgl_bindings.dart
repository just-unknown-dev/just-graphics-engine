// What the WebGL 2 backend calls in the browser, and no more. The names are
// WebGL's own, and so is their documentation.
// ignore_for_file: public_member_api_docs
import 'dart:js_interop';

import 'package:meta/meta.dart';

/// A canvas off the page, which WebGL draws into.
@internal
@JS('OffscreenCanvas')
extension type OffscreenCanvas._(JSObject _) implements JSObject {
  external factory OffscreenCanvas(int width, int height);
  external int get width;
  external set width(int value);
  external int get height;
  external set height(int value);
  external JSObject? getContext(String type, JSAny? attributes);

  /// Takes the canvas's picture out as an `ImageBitmap`, without a copy.
  external JSObject transferToImageBitmap();
  external void addEventListener(String type, JSFunction listener);
}

/// An event a listener may stop the default action of.
@internal
extension type DomEvent._(JSObject _) implements JSObject {
  external void preventDefault();
}

/// `EXT_clip_control`.
@internal
extension type ClipControl._(JSObject _) implements JSObject {
  external void clipControlEXT(int origin, int depth);
}

/// `WebGL2RenderingContext`.
@internal
extension type Gl._(JSObject _) implements JSObject {
  external JSObject? getExtension(String name);
  external JSAny? getParameter(int name);
  external int getError();

  external JSObject? createBuffer();
  external void bindBuffer(int target, JSObject? buffer);
  external void bindBufferRange(
    int target,
    int index,
    JSObject? buffer,
    int offset,
    int size,
  );
  external void bufferData(int target, JSAny sizeOrData, int usage);
  external void bufferSubData(int target, int offset, JSObject data);
  external void getBufferSubData(int target, int offset, JSObject into);

  external JSObject? createTexture();
  external void deleteTexture(JSObject? texture);
  external void activeTexture(int unit);
  external void bindTexture(int target, JSObject? texture);
  external void texStorage2D(
    int target,
    int levels,
    int format,
    int width,
    int height,
  );
  external void texSubImage2D(
    int target,
    int level,
    int x,
    int y,
    int width,
    int height,
    int format,
    int type,
    JSObject data,
  );
  external void compressedTexSubImage2D(
    int target,
    int level,
    int x,
    int y,
    int width,
    int height,
    int format,
    JSObject data,
  );
  external void pixelStorei(int name, int value);

  external JSObject? createSampler();
  external void bindSampler(int unit, JSObject? sampler);
  external void samplerParameteri(JSObject sampler, int name, int value);
  external void samplerParameterf(JSObject sampler, int name, double value);

  external JSObject? createRenderbuffer();
  external void deleteRenderbuffer(JSObject? buffer);
  external void bindRenderbuffer(int target, JSObject? buffer);
  external void renderbufferStorageMultisample(
    int target,
    int samples,
    int format,
    int width,
    int height,
  );

  external JSObject? createFramebuffer();
  external void deleteFramebuffer(JSObject? framebuffer);
  external void bindFramebuffer(int target, JSObject? framebuffer);
  external void framebufferTexture2D(
    int target,
    int attachment,
    int textureTarget,
    JSObject? texture,
    int level,
  );
  external void framebufferRenderbuffer(
    int target,
    int attachment,
    int renderbufferTarget,
    JSObject? buffer,
  );
  external int checkFramebufferStatus(int target);
  external void invalidateFramebuffer(
    int target,
    JSArray<JSNumber> attachments,
  );
  external void drawBuffers(JSArray<JSNumber> buffers);
  external void readBuffer(int source);
  external void blitFramebuffer(
    int srcX0,
    int srcY0,
    int srcX1,
    int srcY1,
    int dstX0,
    int dstY0,
    int dstX1,
    int dstY1,
    int mask,
    int filter,
  );
  external void readPixels(
    int x,
    int y,
    int width,
    int height,
    int format,
    int type,
    JSObject into,
  );

  external JSObject? createShader(int type);
  external void shaderSource(JSObject shader, String source);
  external void compileShader(JSObject shader);
  external String? getShaderInfoLog(JSObject shader);
  external JSObject? createProgram();
  external void attachShader(JSObject program, JSObject shader);
  external void linkProgram(JSObject program);
  external JSAny? getProgramParameter(JSObject program, int name);
  external String? getProgramInfoLog(JSObject program);
  external void useProgram(JSObject? program);
  external JSObject? getUniformLocation(JSObject program, String name);
  external void uniform1i(JSObject? location, int value);
  external void uniform1f(JSObject? location, double value);
  external int getUniformBlockIndex(JSObject program, String name);
  external void uniformBlockBinding(JSObject program, int block, int binding);

  external void enableVertexAttribArray(int index);
  external void disableVertexAttribArray(int index);
  external void vertexAttribPointer(
    int index,
    int size,
    int type,
    bool normalized,
    int stride,
    int offset,
  );
  external void vertexAttribIPointer(
    int index,
    int size,
    int type,
    int stride,
    int offset,
  );
  external void vertexAttribDivisor(int index, int divisor);

  external void enable(int capability);
  external void disable(int capability);
  external void viewport(int x, int y, int width, int height);
  external void scissor(int x, int y, int width, int height);
  external void depthMask(bool write);
  external void depthFunc(int function);
  external void cullFace(int face);
  external void frontFace(int winding);
  external void blendFuncSeparate(
    int source,
    int destination,
    int sourceAlpha,
    int destinationAlpha,
  );
  external void clearBufferfv(int buffer, int index, JSObject values);
  external void clearBufferfi(int buffer, int index, double depth, int stencil);

  external void drawArraysInstanced(
    int mode,
    int first,
    int count,
    int instances,
  );
  external void drawElementsInstanced(
    int mode,
    int count,
    int type,
    int offset,
    int instances,
  );

  external JSObject? fenceSync(int condition, int flags);
  external int clientWaitSync(JSObject sync, int flags, int timeout);
  external void deleteSync(JSObject? sync);
  external void flush();
}

/// WebGL's numbers for the calls above.
@internal
abstract final class GlConst {
  static const noError = 0;
  static const contextLost = 0x9242;

  static const arrayBuffer = 0x8892;
  static const elementArrayBuffer = 0x8893;
  static const uniformBuffer = 0x8A11;
  static const staticDraw = 0x88E4;
  static const dynamicDraw = 0x88E8;

  static const texture2D = 0x0DE1;
  static const textureCubeMap = 0x8513;
  static const textureCubeMapPositiveX = 0x8515;
  static const texture0 = 0x84C0;
  static const unpackAlignment = 0x0CF5;
  static const packAlignment = 0x0D05;

  static const textureMagFilter = 0x2800;
  static const textureMinFilter = 0x2801;
  static const textureWrapS = 0x2802;
  static const textureWrapT = 0x2803;
  static const textureMaxAnisotropy = 0x84FE;
  static const maxTextureMaxAnisotropy = 0x84FF;
  static const nearest = 0x2600;
  static const linear = 0x2601;
  static const nearestMipmapNearest = 0x2700;
  static const linearMipmapNearest = 0x2701;
  static const nearestMipmapLinear = 0x2702;
  static const linearMipmapLinear = 0x2703;
  static const repeat = 0x2901;
  static const clampToEdge = 0x812F;
  static const mirroredRepeat = 0x8370;

  static const rgba = 0x1908;
  static const red = 0x1903;
  static const depthStencil = 0x84F9;
  static const unsignedByte = 0x1401;
  static const unsignedShort = 0x1403;
  static const int32 = 0x1404;
  static const unsignedInt = 0x1405;
  static const float = 0x1406;
  static const halfFloat = 0x140B;
  static const unsignedInt248 = 0x84FA;
  static const float32UnsignedInt248Rev = 0x8DAD;

  static const rgba8 = 0x8058;
  static const srgb8Alpha8 = 0x8C43;
  static const rgba16f = 0x881A;
  static const rgba32f = 0x8814;
  static const r32f = 0x822E;
  static const depth24Stencil8 = 0x88F0;
  static const depth32fStencil8 = 0x8CAD;
  static const lowerLeft = 0x8CA1;
  static const zeroToOne = 0x935F;

  static const framebuffer = 0x8D40;
  static const readFramebuffer = 0x8CA8;
  static const drawFramebuffer = 0x8CA9;
  static const renderbuffer = 0x8D41;
  static const colorAttachment0 = 0x8CE0;
  static const depthStencilAttachment = 0x821A;
  static const framebufferComplete = 0x8CD5;
  static const colorBufferBit = 0x4000;
  static const color = 0x1800;

  static const fragmentShader = 0x8B30;
  static const vertexShader = 0x8B31;
  static const linkStatus = 0x8B82;
  static const invalidIndex = 0xFFFFFFFF;

  static const scissorTest = 0x0C11;
  static const depthTest = 0x0B71;
  static const cullFace = 0x0B44;
  static const blend = 0x0BE2;
  static const front = 0x0404;
  static const back = 0x0405;
  static const clockwise = 0x0900;
  static const counterClockwise = 0x0901;
  static const never = 0x0200;
  static const less = 0x0201;
  static const equal = 0x0202;
  static const lessEqual = 0x0203;
  static const greater = 0x0204;
  static const notEqual = 0x0205;
  static const greaterEqual = 0x0206;
  static const always = 0x0207;

  static const zero = 0;
  static const one = 1;
  static const sourceAlpha = 0x0302;
  static const oneMinusSourceAlpha = 0x0303;
  static const destinationColor = 0x0306;

  static const points = 0;
  static const lines = 1;
  static const lineStrip = 3;
  static const triangles = 4;
  static const triangleStrip = 5;

  static const syncGpuCommandsComplete = 0x9117;
  static const timeoutExpired = 0x911B;

  static const maxSamples = 0x8D57;
  static const maxVertexTextureImageUnits = 0x8B4C;
  static const maxCombinedTextureImageUnits = 0x8B4D;
  static const uniformBufferOffsetAlignment = 0x8A34;
}
