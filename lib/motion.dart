// Programmer: Mark Antonov
// Date: 12/03/2026
// description: front camera presence sensor, compares tiny grayscale grids a couple times a second

import 'dart:typed_data';

import 'package:camera/camera.dart';

// percent of grid cells that changed by more than this much (0-255 scale)
const _cellDelta = 25;
const _cols = 32;
const _rows = 24;

// wake thresholds, as percent of the frame that changed
const sensitivityThresholds = <String, double>{'high': 1.5, 'medium': 3, 'low': 6};

class MotionSensor {
  MotionSensor({required this.onMotion, this.onScore});

  final void Function() onMotion;
  final void Function(double score)? onScore;

  double threshold = 3;
  double lastScore = 0;
  String status = 'off';

  CameraController? _cam;
  bool _starting = false;
  Uint8List? _prev;
  int _hits = 0;
  DateTime _lastFrame = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _graceUntil = DateTime.fromMillisecondsSinceEpoch(0);

  bool get running => _cam != null;

  Future<void> start() async {
    if (_cam != null || _starting) return;
    _starting = true;
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) {
        status = 'no camera found';
        return;
      }
      final cam = cams.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => cams.first,
      );
      final c = CameraController(
        cam,
        ResolutionPreset.low,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      await c.initialize();
      await c.startImageStream(_onFrame);
      _cam = c;
      status = 'on (${cam.lensDirection.name} camera)';
    } on CameraException catch (e) {
      status = 'camera error: ${e.code}';
    } catch (e) {
      status = 'camera error: $e';
    } finally {
      _starting = false;
    }
  }

  Future<void> stop() async {
    final c = _cam;
    _cam = null;
    _prev = null;
    status = 'off';
    if (c == null) return;
    try {
      await c.stopImageStream();
    } catch (_) {}
    await c.dispose();
  }

  // the screen going dark or bright changes the room light, so ignore a few seconds after
  void grace([Duration d = const Duration(seconds: 4)]) {
    _graceUntil = DateTime.now().add(d);
    _prev = null;
    _hits = 0;
  }

  void _onFrame(CameraImage img) {
    final now = DateTime.now();
    if (now.difference(_lastFrame).inMilliseconds < 400) return;
    _lastFrame = now;

    final grid = sampleLuma(img.planes.first.bytes, img.planes.first.bytesPerRow, img.width, img.height);
    final prev = _prev;
    _prev = grid;
    if (prev == null) return;

    final score = motionScore(prev, grid);
    lastScore = score;
    onScore?.call(score);
    if (now.isBefore(_graceUntil)) return;
    // two changed frames in a row filters out single-frame sensor noise
    _hits = score > threshold ? _hits + 1 : 0;
    if (_hits >= 2) {
      _hits = 0;
      onMotion();
    }
  }
}

// averages 2x2 pixels at each grid point of the y (brightness) plane
Uint8List sampleLuma(Uint8List y, int stride, int width, int height) {
  final out = Uint8List(_cols * _rows);
  for (var r = 0; r < _rows; r++) {
    final py = ((r + 0.5) * height / _rows).floor().clamp(0, height - 2).toInt();
    for (var c = 0; c < _cols; c++) {
      final px = ((c + 0.5) * width / _cols).floor().clamp(0, width - 2).toInt();
      final i = py * stride + px;
      if (i + stride + 1 >= y.length) continue;
      out[r * _cols + c] = (y[i] + y[i + 1] + y[i + stride] + y[i + stride + 1]) >> 2;
    }
  }
  return out;
}

// percent of cells that changed, after removing the overall brightness shift from auto exposure
double motionScore(Uint8List a, Uint8List b) {
  if (a.length != b.length || a.isEmpty) return 0;
  var ma = 0.0;
  var mb = 0.0;
  for (var i = 0; i < a.length; i++) {
    ma += a[i];
    mb += b[i];
  }
  final shift = (mb - ma) / a.length;
  var changed = 0;
  for (var i = 0; i < a.length; i++) {
    if ((b[i] - a[i] - shift).abs() > _cellDelta) changed++;
  }
  return changed * 100 / a.length;
}
