/// thermal_filter_engine.dart
///
/// Dart port of the filter engine prototype. Pure Dart, no Flutter-specific
/// imports here (so it's testable standalone) -- you feed it raw pixel data
/// from wherever you get it in the app (camera plugin, `image` package
/// decode, etc.) and get back a processed LumaBuffer ready for either:
///   (a) rendering to screen as a preview, or
///   (b) packing into 1-bit rows for the printer adapter.
///
/// Mirrors thermal_filter_engine.py step-for-step so behavior matches what
/// was already validated on real photos.
library;

import 'dart:math';
import 'dart:typed_data';

/// A single-channel image buffer, values conceptually 0.0-1.0.
class LumaBuffer {
  final int width;
  final int height;
  final Float32List data; // row-major, length == width*height

  LumaBuffer(this.width, this.height, this.data);

  factory LumaBuffer.empty(int width, int height) =>
      LumaBuffer(width, height, Float32List(width * height));

  double at(int x, int y) => data[y * width + x];
  void set(int x, int y, double v) =>
      data[y * width + x] = v.clamp(0.0, 1.0);

  LumaBuffer copy() => LumaBuffer(width, height, Float32List.fromList(data));
}

/// Build a LumaBuffer from interleaved RGB bytes (e.g. decoded from a JPEG),
/// using the same ITU-R BT.601 luma weights as the Python version.
LumaBuffer rgbToLuma(Uint8List rgb, int width, int height) {
  final out = Float32List(width * height);
  for (int i = 0; i < width * height; i++) {
    final r = rgb[i * 3];
    final g = rgb[i * 3 + 1];
    final b = rgb[i * 3 + 2];
    out[i] = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0;
  }
  return LumaBuffer(width, height, out);
}

// ---------------------------------------------------------------------------
// STEP LIBRARY
// Each step: (LumaBuffer input, Map<String, dynamic> params) -> LumaBuffer
// ---------------------------------------------------------------------------

typedef StepFn = LumaBuffer Function(LumaBuffer input, Map<String, dynamic> params);

LumaBuffer stepContrastCurve(LumaBuffer input, Map<String, dynamic> p) {
  final contrast = (p['contrast'] ?? 1.5).toDouble();
  final midpoint = (p['midpoint'] ?? 0.5).toDouble();
  final out = Float32List(input.data.length);
  for (int i = 0; i < input.data.length; i++) {
    final v = (input.data[i] - midpoint) * contrast + midpoint;
    out[i] = v.clamp(0.0, 1.0);
  }
  return LumaBuffer(input.width, input.height, out);
}

LumaBuffer stepInvert(LumaBuffer input, Map<String, dynamic> p) {
  final out = Float32List(input.data.length);
  for (int i = 0; i < input.data.length; i++) {
    out[i] = 1.0 - input.data[i];
  }
  return LumaBuffer(input.width, input.height, out);
}

LumaBuffer stepThreshold(LumaBuffer input, Map<String, dynamic> p) {
  final level = (p['level'] ?? 0.5).toDouble();
  final out = Float32List(input.data.length);
  for (int i = 0; i < input.data.length; i++) {
    out[i] = input.data[i] > level ? 1.0 : 0.0;
  }
  return LumaBuffer(input.width, input.height, out);
}

/// Simple separable box blur (fast, no gaussian kernel weighting -- good
/// enough for pre-smoothing before edge detection).
LumaBuffer stepGaussianBlur(LumaBuffer input, Map<String, dynamic> p) {
  final radius = ((p['radius'] ?? 1.0).toDouble()).round().clamp(1, 20);
  final w = input.width, h = input.height;
  final horiz = Float32List(w * h);

  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      double sum = 0;
      int count = 0;
      for (int dx = -radius; dx <= radius; dx++) {
        final xx = (x + dx).clamp(0, w - 1);
        sum += input.data[y * w + xx];
        count++;
      }
      horiz[y * w + x] = sum / count;
    }
  }

  final out = Float32List(w * h);
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      double sum = 0;
      int count = 0;
      for (int dy = -radius; dy <= radius; dy++) {
        final yy = (y + dy).clamp(0, h - 1);
        sum += horiz[yy * w + x];
        count++;
      }
      out[y * w + x] = sum / count;
    }
  }
  return LumaBuffer(w, h, out);
}

/// Sobel edge magnitude, normalized 0-1, scaled by `strength`.
LumaBuffer stepEdgeDetect(LumaBuffer input, Map<String, dynamic> p) {
  final strength = (p['strength'] ?? 1.0).toDouble();
  final w = input.width, h = input.height;
  final kx = [-1, 0, 1, -2, 0, 2, -1, 0, 1];
  final ky = [-1, -2, -1, 0, 0, 0, 1, 2, 1];

  double sampleClamped(int x, int y) {
    final xx = x.clamp(0, w - 1);
    final yy = y.clamp(0, h - 1);
    return input.data[yy * w + xx];
  }

  final mag = Float32List(w * h);
  double maxMag = 1e-8;
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      double gx = 0, gy = 0;
      int k = 0;
      for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
          final v = sampleClamped(x + dx, y + dy);
          gx += kx[k] * v;
          gy += ky[k] * v;
          k++;
        }
      }
      final m = sqrt(gx * gx + gy * gy);
      mag[y * w + x] = m;
      if (m > maxMag) maxMag = m;
    }
  }
  final out = Float32List(w * h);
  for (int i = 0; i < out.length; i++) {
    out[i] = ((mag[i] / maxMag) * strength).clamp(0.0, 1.0);
  }
  return LumaBuffer(w, h, out);
}

LumaBuffer stepGrain(LumaBuffer input, Map<String, dynamic> p) {
  final amount = (p['amount'] ?? 0.05).toDouble();
  final seed = (p['seed'] ?? 0) as int;
  final rng = Random(seed);
  final out = Float32List(input.data.length);
  for (int i = 0; i < input.data.length; i++) {
    // Box-Muller for approx-gaussian noise, matching numpy's rng.normal use.
    final u1 = rng.nextDouble().clamp(1e-9, 1.0);
    final u2 = rng.nextDouble();
    final z = sqrt(-2.0 * log(u1)) * cos(2 * pi * u2);
    out[i] = (input.data[i] + z * amount).clamp(0.0, 1.0);
  }
  return LumaBuffer(input.width, input.height, out);
}

LumaBuffer stepFloydSteinbergDither(LumaBuffer input, Map<String, dynamic> p) {
  final w = input.width, h = input.height;
  final buf = Float32List.fromList(input.data);
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final idx = y * w + x;
      final old = buf[idx];
      final newVal = old > 0.5 ? 1.0 : 0.0;
      buf[idx] = newVal;
      final err = old - newVal;
      if (x + 1 < w) buf[y * w + (x + 1)] += err * 7 / 16;
      if (y + 1 < h) {
        if (x - 1 >= 0) buf[(y + 1) * w + (x - 1)] += err * 3 / 16;
        buf[(y + 1) * w + x] += err * 5 / 16;
        if (x + 1 < w) buf[(y + 1) * w + (x + 1)] += err * 1 / 16;
      }
    }
  }
  return LumaBuffer(w, h, buf);
}

/// Atkinson: diffuses only 3/4 of the error (6 neighbors x 1/8 each),
/// giving a lighter, crunchier look than Floyd-Steinberg.
LumaBuffer stepAtkinsonDither(LumaBuffer input, Map<String, dynamic> p) {
  final w = input.width, h = input.height;
  final buf = Float32List.fromList(input.data);
  const offsets = [
    [1, 0], [2, 0],
    [-1, 1], [0, 1], [1, 1],
    [0, 2],
  ];
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final idx = y * w + x;
      final old = buf[idx];
      final newVal = old > 0.5 ? 1.0 : 0.0;
      buf[idx] = newVal;
      final err = (old - newVal) / 8.0;
      for (final off in offsets) {
        final nx = x + off[0];
        final ny = y + off[1];
        if (nx >= 0 && nx < w && ny >= 0 && ny < h) {
          buf[ny * w + nx] += err;
        }
      }
    }
  }
  return LumaBuffer(w, h, buf);
}

const List<List<double>> _bayer4x4 = [
  [0 / 16, 8 / 16, 2 / 16, 10 / 16],
  [12 / 16, 4 / 16, 14 / 16, 6 / 16],
  [3 / 16, 11 / 16, 1 / 16, 9 / 16],
  [15 / 16, 7 / 16, 13 / 16, 5 / 16],
];

LumaBuffer stepOrderedDither(LumaBuffer input, Map<String, dynamic> p) {
  final w = input.width, h = input.height;
  final out = Float32List(w * h);
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final threshold = _bayer4x4[y % 4][x % 4];
      out[y * w + x] = input.data[y * w + x] > threshold ? 1.0 : 0.0;
    }
  }
  return LumaBuffer(w, h, out);
}

/// Classic halftone: dot RADIUS per cell scales with cell darkness.
/// Includes the same near-zero-darkness guard added after the Python bug
/// (a stray center pixel otherwise leaks a dot into every "white" cell).
LumaBuffer stepHalftoneDots(LumaBuffer input, Map<String, dynamic> p) {
  final cellSize = (p['cell_size'] ?? 6) as int;
  final w = input.width, h = input.height;
  final out = Float32List(w * h)..fillRange(0, w * h, 1.0);

  for (int cy = 0; cy < h; cy += cellSize) {
    for (int cx = 0; cx < w; cx += cellSize) {
      final cellW = min(cellSize, w - cx);
      final cellH = min(cellSize, h - cy);
      double sum = 0;
      for (int y = 0; y < cellH; y++) {
        for (int x = 0; x < cellW; x++) {
          sum += input.data[(cy + y) * w + (cx + x)];
        }
      }
      final mean = sum / (cellW * cellH);
      final darkness = 1.0 - mean;
      if (darkness < 0.03) continue; // white cell: no dot, avoid center-pixel leak

      final radius = darkness * (cellSize / 2.0);
      final centerY = cellH / 2.0;
      final centerX = cellW / 2.0;
      for (int y = 0; y < cellH; y++) {
        for (int x = 0; x < cellW; x++) {
          final dist = sqrt(pow(y - centerY, 2) + pow(x - centerX, 2));
          if (dist <= radius) {
            out[(cy + y) * w + (cx + x)] = 0.0;
          }
        }
      }
    }
  }
  return LumaBuffer(w, h, out);
}

final Map<String, StepFn> stepRegistry = {
  'contrastCurve': stepContrastCurve,
  'invert': stepInvert,
  'threshold': stepThreshold,
  'gaussianBlur': stepGaussianBlur,
  'edgeDetect': stepEdgeDetect,
  'grain': stepGrain,
  'floydSteinbergDither': stepFloydSteinbergDither,
  'atkinsonDither': stepAtkinsonDither,
  'orderedDither': stepOrderedDither,
  'halftoneDots': stepHalftoneDots,
};

// ---------------------------------------------------------------------------
// Recipe: an ordered list of (stepName, params)
// ---------------------------------------------------------------------------

class RecipeStep {
  final String type;
  final Map<String, dynamic> params;
  const RecipeStep(this.type, [this.params = const {}]);
}

class FilterRecipe {
  final String id;
  final String name;
  final List<RecipeStep> steps;
  const FilterRecipe(this.id, this.name, this.steps);

  LumaBuffer run(LumaBuffer input) {
    var buf = input;
    for (final step in steps) {
      final fn = stepRegistry[step.type];
      if (fn == null) throw Exception('Unknown filter step: ${step.type}');
      buf = fn(buf, step.params);
    }
    return buf;
  }
}

// ---------------------------------------------------------------------------
// Preset filters -- same recipes validated in the Python prototype
// ---------------------------------------------------------------------------

final Map<String, FilterRecipe> presetRecipes = {
  'high_contrast': const FilterRecipe('high_contrast', 'High Contrast', [
    RecipeStep('contrastCurve', {'contrast': 2.0, 'midpoint': 0.5}),
    RecipeStep('floydSteinbergDither'),
  ]),
  'soft_contrast': const FilterRecipe('soft_contrast', 'Soft Contrast', [
    RecipeStep('contrastCurve', {'contrast': 1.0, 'midpoint': 0.5}),
    RecipeStep('floydSteinbergDither'),
  ]),
  'newspaper': const FilterRecipe('newspaper', 'Newspaper', [
    RecipeStep('contrastCurve', {'contrast': 1.6, 'midpoint': 0.5}),
    RecipeStep('grain', {'amount': 0.04}),
    RecipeStep('orderedDither'),
  ]),
  'halftone': const FilterRecipe('halftone', 'Halftone', [
    RecipeStep('contrastCurve', {'contrast': 1.3, 'midpoint': 0.5}),
    RecipeStep('halftoneDots', {'cell_size': 6}),
  ]),
  'line_art': const FilterRecipe('line_art', 'Line Art', [
    RecipeStep('gaussianBlur', {'radius': 1.0}),
    RecipeStep('edgeDetect', {'strength': 1.4}),
    RecipeStep('invert'),
    RecipeStep('threshold', {'level': 0.7}),
  ]),
  'threshold': const FilterRecipe('threshold', 'Threshold', [
    RecipeStep('contrastCurve', {'contrast': 1.4, 'midpoint': 0.5}),
    RecipeStep('threshold', {'level': 0.5}),
  ]),
  'posterized': const FilterRecipe('posterized', 'Posterized', [
    RecipeStep('contrastCurve', {'contrast': 1.8, 'midpoint': 0.5}),
    RecipeStep('orderedDither'),
  ]),
  'grainy_film': const FilterRecipe('grainy_film', 'Film-like Monochrome', [
    RecipeStep('contrastCurve', {'contrast': 1.1, 'midpoint': 0.45}),
    RecipeStep('grain', {'amount': 0.08}),
    RecipeStep('floydSteinbergDither'),
  ]),
  'edge_emphasis': const FilterRecipe('edge_emphasis', 'Edge Emphasis', [
    RecipeStep('contrastCurve', {'contrast': 1.3, 'midpoint': 0.5}),
    RecipeStep('edgeDetect', {'strength': 0.8}),
    RecipeStep('floydSteinbergDither'),
  ]),
  'inverted': const FilterRecipe('inverted', 'Inverted', [
    RecipeStep('contrastCurve', {'contrast': 1.4, 'midpoint': 0.5}),
    RecipeStep('floydSteinbergDither'),
    RecipeStep('invert'),
  ]),
  'stippling': const FilterRecipe('stippling', 'Stippling', [
    RecipeStep('contrastCurve', {'contrast': 1.3, 'midpoint': 0.5}),
    RecipeStep('atkinsonDither'),
  ]),
};
