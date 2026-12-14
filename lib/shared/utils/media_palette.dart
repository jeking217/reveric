// 职责: 从本地图片估算主题色，供预览舞台当背景色；结果按路径缓存，取不到时返回 null。
// 关联文件:
//   lib/desktop/features/asset/media_preview.dart
//   lib/desktop/features/production/video_thumb.dart
// 遵循的 Rules:
//   .agents/rules/performance.md

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// 取色只关心整体色调：解码到最长边这么小，避免把整张大图解进内存。
const _sampleEdge = 32;

/// 最近算过的路径，切回上一张时直接命中；超出就丢最旧的。
const _cacheLimit = 96;

final _cache = <String, Future<ui.Color?>>{};

/// 本地图片文件的主色；文件缺失、解码失败或整张图接近黑白时返回 null。
///
/// 同一路径只算一次（并发调用共享同一个 Future），预览里来回切换不重复解码。
Future<ui.Color?> mediaBackdropColor(String filePath) {
  final cached = _cache.remove(filePath);
  if (cached != null) {
    _cache[filePath] = cached;
    return cached;
  }
  final pending = _compute(filePath);
  _cache[filePath] = pending;
  if (_cache.length > _cacheLimit) {
    _cache.remove(_cache.keys.first);
  }
  return pending;
}

Future<ui.Color?> _compute(String filePath) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    final file = File(filePath);
    if (!await file.exists()) {
      return null;
    }
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) {
      return null;
    }
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    // 短边跟着长边等比缩，采样出来的还是这幅画的大色调。
    final longest = math.max(descriptor.width, descriptor.height);
    final scale = longest > _sampleEdge ? _sampleEdge / longest : 1.0;
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (descriptor.width * scale).round()),
      targetHeight: math.max(1, (descriptor.height * scale).round()),
    );
    final frame = await codec.getNextFrame();
    image = frame.image;
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) {
      return null;
    }
    return _dominant(data.buffer.asUint8List());
  } catch (_) {
    // 取色只是装饰，任何失败都退回调用方的默认底色。
    return null;
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}

/// 在 12 个色相桶里挑「饱和度加权像素最多」的那一桶，取桶内加权平均色。
///
/// 近黑、近白与大面积灰底对主题色没有解释力，权重压到最低；整张图都偏灰时
/// 退回全图平均值，至少给一个近似底色，不会突然回到默认背景。
ui.Color? _dominant(Uint8List rgba) {
  final buckets = List.generate(12, (_) => _Bucket());
  final all = _Bucket();
  for (var i = 0; i + 3 < rgba.length; i += 4) {
    if (rgba[i + 3] < 128) {
      continue;
    }
    final r = rgba[i] / 255;
    final g = rgba[i + 1] / 255;
    final b = rgba[i + 2] / 255;
    final max = math.max(r, math.max(g, b));
    final min = math.min(r, math.min(g, b));
    final value = max;
    final saturation = max <= 0 ? 0.0 : (max - min) / max;
    if (value < 0.09 || (value > 0.95 && saturation < 0.08)) {
      continue;
    }
    final weight = 0.2 + saturation * 1.4;
    all.add(r, g, b, weight);
    if (saturation < 0.12) {
      continue;
    }
    final hue = _hue(r, g, b, max, min, saturation);
    buckets[(hue / 30).floor().clamp(0, 11)].add(r, g, b, weight);
  }
  _Bucket? best;
  for (final bucket in buckets) {
    if (bucket.weight > 0 && (best == null || bucket.weight > best.weight)) {
      best = bucket;
    }
  }
  final color = best ?? all;
  if (color.weight <= 0) {
    return null;
  }
  return ui.Color.fromARGB(
    255,
    (color.r / color.weight * 255).round().clamp(0, 255),
    (color.g / color.weight * 255).round().clamp(0, 255),
    (color.b / color.weight * 255).round().clamp(0, 255),
  );
}

/// 色相角（0–360）；饱和度已在上层过滤，这里不再重复判断。
double _hue(double r, double g, double b, double max, double min, double s) {
  if (s <= 0) {
    return 0;
  }
  final delta = max - min;
  final double hue;
  if (max == r) {
    hue = ((g - b) / delta) % 6;
  } else if (max == g) {
    hue = (b - r) / delta + 2;
  } else {
    hue = (r - g) / delta + 4;
  }
  return (hue * 60 + 360) % 360;
}

/// 加权像素累加器：记权重和加权 RGB，最后除权重才是平均色。
class _Bucket {
  double weight = 0;
  double r = 0;
  double g = 0;
  double b = 0;

  void add(double red, double green, double blue, double w) {
    weight += w;
    r += red * w;
    g += green * w;
    b += blue * w;
  }
}
